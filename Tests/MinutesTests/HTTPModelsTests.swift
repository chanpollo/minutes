import XCTest
@testable import Minutes

final class HTTPModelsTests: XCTestCase {
    func testEndpointSecurityAndConsentBeforeTransport() throws {
        let bad = ["http://example.com/v1", "https://user:secret@example.com/v1", "https://example.com/v1?key=secret", "file:///tmp/model"]
        for endpoint in bad { XCTAssertThrowsError(try HTTPModelProfile(endpoint: endpoint, model: "test", allowed: true).validate()) }
        var calls = 0
        let client = HTTPModelClient(transport: { _ in calls += 1; return Data() })
        XCTAssertThrowsError(try client.chat(.init(endpoint: "https://example.com/v1", model: "test"), key: nil, system: "", input: ""))
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(try HTTPModelProfile(endpoint: "http://127.0.0.1:8000/v1").url("chat/completions").absoluteString, "http://127.0.0.1:8000/v1/chat/completions")
    }
    func testSummaryRequestAndModelDiscoveryWithoutModelSelected() throws {
        var seen: URLRequest?
        let client = HTTPModelClient(transport: { request in
            seen = request
            if request.url!.path.hasSuffix("models") { return Data(#"{"data":[{"id":"b"},{"id":"a"}]}"#.utf8) }
            return Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"Synthetic summary"}}]}"#.utf8)
        })
        let profile = HTTPModelProfile(endpoint: "https://example.com/v1", model: "test", allowed: true)
        XCTAssertEqual(try client.chat(profile, key: "synthetic-key", system: "Rules", input: "Synthetic transcript"), "Synthetic summary")
        XCTAssertEqual(seen!.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic-key")
        XCTAssertEqual(seen!.url!.path, "/v1/chat/completions")
        let body = try JSONSerialization.jsonObject(with: seen!.httpBody!) as! [String: Any]
        XCTAssertEqual(body["model"] as? String, "test")
        XCTAssertEqual(try client.models(.init(endpoint: profile.endpoint, allowed: true), key: nil), ["a", "b"])
    }
    func testTruncatedSummaryIsRejected() {
        let client = HTTPModelClient(transport: { _ in Data(#"{"choices":[{"finish_reason":"length","message":{"content":"Partial"}}]}"#.utf8) })
        XCTAssertThrowsError(try client.chat(.init(endpoint: "https://example.com/v1", model: "test", allowed: true), key: nil, system: "", input: ""))
    }
    func testTranscriptionOffsetsAndInvalidTimestamps() throws {
        let data = Data(#"{"segments":[{"start":1,"end":2,"text":"สวัสดี"}]}"#.utf8)
        let lines = try HTTPModelClient.lines(data, offset: 180, duration: 10)
        XCTAssertEqual(lines.first?.start, 181)
        XCTAssertEqual(lines.first?.end, 182)
        XCTAssertThrowsError(try HTTPModelClient.lines(Data(#"{"segments":[{"start":-1,"end":2,"text":"Bad"}]}"#.utf8), offset: 0, duration: 10))
        XCTAssertThrowsError(try HTTPModelClient.lines(Data(#"{"text":"Hello"}"#.utf8), offset: 0, duration: 5, requireSegments: true))
        let coarse = try HTTPModelClient.lines(Data(#"{"text":"Hello"}"#.utf8), offset: 20, duration: 5)
        XCTAssertEqual(coarse.first?.start, 20)
        XCTAssertEqual(coarse.first?.end, 25)
    }
    func testAudioMultipartAndLanguage() throws {
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try Data("synthetic audio fixture".utf8).write(to: wav)
        defer { try? FileManager.default.removeItem(at: wav) }
        var request: URLRequest?
        let client = HTTPModelClient(transport: { request = $0; return Data(#"{"segments":[{"start":0,"end":1,"text":"Fixture"}]}"#.utf8) })
        _ = try client.transcribe(.init(endpoint: "https://example.com/v1", model: "whisper-1", allowed: true), key: nil, wav: wav, language: "th", offset: 0, duration: 2)
        XCTAssertEqual(request?.url?.path, "/v1/audio/transcriptions")
        let body = String(decoding: request!.httpBody!, as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"language\"\r\n\r\nth"))
        XCTAssertTrue(body.contains("verbose_json"))
        XCTAssertFalse(body.contains(wav.lastPathComponent))
    }
    func testConfidentialMeetingCannotUploadAudio() throws {
        let defaults = UserDefaults.standard
        let oldProvider = defaults.object(forKey: "transcriptionProvider")
        let oldProfile = defaults.object(forKey: "httpModel.asr-remote")
        defer {
            if let oldProvider { defaults.set(oldProvider, forKey: "transcriptionProvider") } else { defaults.removeObject(forKey: "transcriptionProvider") }
            if let oldProfile { defaults.set(oldProfile, forKey: "httpModel.asr-remote") } else { defaults.removeObject(forKey: "httpModel.asr-remote") }
        }
        Settings.transcriptionProvider = "remote"
        try HTTPModelProfile(endpoint: "https://example.com/v1", model: "test", allowed: true).save("asr-remote")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertThrowsError(try Transcriber.transcribe(folder: folder, title: "Synthetic", startedAt: Date())) { error in
            XCTAssertTrue(error.localizedDescription.contains("metadata"))
        }
        try Workspace.writeMeta(MeetingMeta(id: UUID().uuidString, title: "Synthetic confidential meeting", startedAt: Date(), confidential: true), to: folder)
        XCTAssertThrowsError(try Transcriber.transcribe(folder: folder, title: "Synthetic", startedAt: Date())) { error in
            XCTAssertTrue(error.localizedDescription.contains("Confidential"))
        }
    }

}

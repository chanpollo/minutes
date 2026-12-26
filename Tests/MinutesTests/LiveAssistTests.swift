import AVFoundation
import XCTest
@testable import Minutes

final class LiveAssistTests: XCTestCase {
    func testQuestionHintsUseRecentSpeechOnly() {
        let question = "กำหนดส่งวันไหนคะ"
        XCTAssertTrue(LiveUpdate.needsReply(question, manual: ""))
        XCTAssertTrue(LiveUpdate.needsReply("", manual: "When"))
        XCTAssertFalse(LiveUpdate.needsReply(question + " วันจันทร์หน้า", manual: ""))
        XCTAssertTrue(LiveUpdate.input(previous: "", speech: question).contains("Potential question"))
        XCTAssertFalse(LiveUpdate.input(previous: question, speech: "รับทราบ").contains("Potential question"))
        XCTAssertTrue(LiveUpdate.input(previous: "", speech: "Is everyone ready?").contains("Potential question"))
    }

    func testManualQuestionAndVerbatimSpeechReplaceModelParaphrase() throws {
        let json = #"{"summary":"Updated","question":"made-up question","reply":"Monday"}"#
        let speech = "ขอถามอีกครั้งค่ะ เราจะส่งรายงานวันไหนคะ"
        XCTAssertEqual(try LiveUpdate(json, speech: speech).question, "เราจะส่งรายงานวันไหนคะ")
        XCTAssertEqual(try LiveUpdate(json, speech: speech, manual: "When?").question, "When?")
        XCTAssertTrue(LiveUpdate.input(previous: "Monday", speech: "", manual: "When?").hasSuffix("When?"))
    }

    func testDraftRequiresNewQuestionAndValidSummary() throws {
        let update = try LiveUpdate(#"{"summary":"Deploy on Monday","question":"Which day?","reply":"Monday"}"#)
        XCTAssertEqual(update.reply, "Monday")
        XCTAssertEqual(update.question, "Which day?")
        XCTAssertEqual(update.summary, "Deploy on Monday")
        XCTAssertEqual(try LiveUpdate(#"{"summary":"รอข้อมูล","question":"","reply":"stray suggestion"}"#).reply, "")
        XCTAssertThrowsError(try LiveUpdate("missing sections"))
        XCTAssertThrowsError(try LiveUpdate(#"{"summary":"","question":"test","reply":"test"}"#))
    }

    func testLiveSnapshotReadsOpenWriterWithoutTouchingIt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("me.wav")
        let clip = dir.appendingPathComponent("clip.wav")
        let writer = try TrackWriter(url: original)
        defer { writer.close() }
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
        buffer.frameLength = 1600
        buffer.floatChannelData![0].update(repeating: 0, count: 1600)
        for _ in 0..<20 { writer.write(buffer) }
        buffer.floatChannelData![0].update(repeating: 0.3, count: 1600)
        for _ in 0..<30 { writer.write(buffer) }
        let before = try Data(contentsOf: original)
        XCTAssertFalse(try LiveAssist.slice(original, from: 0, to: 1, into: clip))
        XCTAssertFalse(try LiveAssist.slice(original, from: 0, to: 1000, into: clip))
        XCTAssertTrue(try LiveAssist.slice(original, from: 2.5, to: 4, into: clip))
        XCTAssertEqual(AudioTracks.seconds(clip), 1.5, accuracy: 0.1)
        XCTAssertEqual(try Data(contentsOf: original), before)
        for _ in 0..<10 { writer.write(buffer) }
        writer.close()
        XCTAssertEqual(AudioTracks.seconds(original), 6, accuracy: 0.1)
    }

    func testConfidentialAndClosedMeetingsBlockLiveRequests() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let context = LiveAssist.Context(folder: dir, id: "fixture")
        var meta = MeetingMeta(id: "fixture", title: "Synthetic", startedAt: Date(), confidential: true)
        for _ in 0..<2 {
            try Workspace.writeMeta(meta, to: dir)
            XCTAssertThrowsError(try context.validate()) { XCTAssertTrue($0.localizedDescription.contains("confidential")) }
            meta.confidential = false
            meta.endedAt = Date()
        }
    }
}

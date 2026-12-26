import XCTest
@testable import Minutes

final class LocalLiveSmokeTests: XCTestCase {
    func testLocalSpeechToReply() throws {
        guard let path = ProcessInfo.processInfo.environment["MINUTES_SYNTHETIC_LIVE_WAV"] else {
            throw XCTSkip("Set MINUTES_SYNTHETIC_LIVE_WAV to a synthetic 16 kHz mono PCM16 WAV with Whisper and qwen2.5:7b installed. Use the Thai report deadline fixture described in this test.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: folder.appendingPathComponent("others.wav"))
        try Workspace.writeMeta(.init(id: "fixture", title: "Synthetic", startedAt: Date()), to: folder)
        let defaults = UserDefaults.standard
        let keys = ["summaryProvider", "summaryLanguage", "speechLanguage", "ollamaModel"]
        let values = keys.map { defaults.object(forKey: $0) }
        defer {
            OllamaEngine.stop()
            for (key, value) in zip(keys, values) { defaults.set(value, forKey: key) }
        }
        Settings.speechLanguage = .thai
        Settings.summaryLanguage = .thai
        SummaryModel.current = SummaryModel(provider: .ollama, name: "qwen2.5:7b")
        let context = LiveAssist.Context(folder: folder, id: "fixture")
        guard context.model.rawValue == "ollama:qwen2.5:7b" else { XCTFail("Local model missing"); return }
        let value = try XCTUnwrap(LiveAssist.update(context: context, from: 0, to: 60, previous: "", cancel: .init()))
        print("Synthetic live output", value)
        // The speaker agrees to send the report next Monday, then asks for the date again.
        XCTAssertTrue(value.summary.contains("จันทร์"))
        XCTAssertFalse(["ยังไม่", "ไม่ได้ยืนยัน", "ไม่ชัดเจน"].contains(where: value.summary.contains))
        XCTAssertTrue(value.question.contains("วันไหน"))
        XCTAssertTrue(value.reply.contains("จันทร์"))
    }
}

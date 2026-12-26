import XCTest
@testable import Minutes

final class LiveRoleSmokeTests: XCTestCase {
    func testRoles() throws {
        guard let path = ProcessInfo.processInfo.environment["MINUTES_SYNTHETIC_ROLE_DIR"] else { throw XCTSkip("Synthetic audio fixtures required") }
        let defaults = UserDefaults.standard
        let keys = ["summaryProvider","summaryLanguage","speechLanguage","ollamaModel"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            OllamaEngine.stop()
            for (key,value) in zip(keys,saved) { defaults.set(value, forKey: key) }
        }
        Settings.speechLanguage = .thai
        Settings.summaryLanguage = .thai
        SummaryModel.current = SummaryModel(provider: .ollama, name: "qwen2.5:7b")
        for mode in [LiveMode.interview, .presentation] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: folder) }
            try FileManager.default.copyItem(at: URL(fileURLWithPath: path + "/" + mode.rawValue + ".wav"), to: folder.appendingPathComponent("others.wav"))
            try Workspace.writeMeta(.init(id: "fixture", title: "Synthetic", startedAt: Date()), to: folder)
            let context = LiveAssist.Context(folder: folder, id: "fixture")
            guard context.model.rawValue == "ollama:qwen2.5:7b" else { XCTFail("Local model missing"); return }
            let reference = mode == .interview ? "สัมภาษณ์นักพัฒนาระบบ ถามวิธีวัดผล" : "ผลทดสอบระบบใหม่รองรับ 850 คำขอต่อวินาที"
            let value = try XCTUnwrap(LiveAssist.update(context: context, from: 0, to: 60, previous: "", mode: mode, reference: reference, cancel: .init()))
            print("Synthetic role", mode, value)
            XCTAssertFalse(value.reply.isEmpty)
            if mode == .presentation { XCTAssertTrue(value.reply.contains("850")) }
            else {
                XCTAssertTrue(LiveUpdate.isQuestion(value.reply))
                XCTAssertLessThanOrEqual(value.reply.filter { $0 == "?" }.count, 1)
            }
        }
    }
}

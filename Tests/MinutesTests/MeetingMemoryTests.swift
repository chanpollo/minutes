import XCTest
@testable import Minutes

final class MeetingMemoryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var folder: URL { root.appendingPathComponent("meeting") }
    private var memory: URL { root.appendingPathComponent("memory") }
    private var summary: URL { folder.appendingPathComponent("summary.md") }
    private let meta = MeetingMeta(id: UUID().uuidString, title: "Demo", startedAt: Date(), endedAt: Date())
    private var copy: URL { memory.appendingPathComponent("Minutes-\(meta.id).md") }

    override func setUpWithError() throws {
        for url in [folder, memory] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try Workspace.writeMeta(meta, to: folder)
        try "Decision A".write(to: summary, atomically: true, encoding: .utf8)
        try "Private".write(to: folder.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testOnlySummaryUpdatesInPlace() throws {
        try MeetingMemory.save(summary, id: meta.id, destination: "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        try MeetingMemory.save(summary, id: meta.id, destination: memory.path)
        XCTAssertTrue(try String(contentsOf: copy).hasSuffix("Decision A"))
        try "Decision B".write(to: summary, atomically: true, encoding: .utf8)
        try MeetingMemory.save(summary, id: meta.id, destination: memory.path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: memory.path), [copy.lastPathComponent])
        XCTAssertEqual(try String(contentsOf: copy), "<!-- Minutes \(meta.id) -->\nDecision B")
    }

    func testConsentToSummarizeNeverOverridesConfidentiality() throws {
        try Workspace.updateMeta(folder) { $0.confidential = true; $0.sentAnyway = true }
        try MeetingMemory.save(summary, id: meta.id, destination: memory.path)
        try Workspace.updateMeta(folder) { $0.confidential = nil; $0.sentAnyway = nil; $0.endedAt = nil }
        try MeetingMemory.save(summary, id: meta.id, destination: memory.path)
        try Workspace.writeMeta(meta, to: folder)
        try MeetingMemory.save(folder.appendingPathComponent("transcript.md"), id: meta.id, destination: memory.path)
        try MeetingMemory.save(summary, id: "../other", destination: memory.path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: memory.path), [])
    }

    func testForeignFilesAndLinksAreProtected() throws {
        try "External".write(to: copy, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try MeetingMemory.save(summary, id: meta.id, destination: memory.path))
        XCTAssertEqual(try String(contentsOf: copy), "External")
        try FileManager.default.createSymbolicLink(at: memory.appendingPathComponent("MEMORY.md"), withDestinationURL: summary)
        let files = try MeetingMemory.sources(memory.path, excluding: "") { [(self.folder, self.meta)] }
        XCTAssertEqual(files.map(\.file), [copy])
        XCTAssertThrowsError(try files.first?.load())
    }

    func testRoundTripRequiresCurrentNonConfidentialSource() throws {
        try MeetingMemory.save(summary, id: meta.id, destination: memory.path)
        func list(_ id: String = "") throws -> [MeetingMemory.Source] {
            try MeetingMemory.sources(memory.path, excluding: id) {
                Workspace.readMeta(self.folder).map { [(self.folder, $0)] } ?? []
            }
        }
        XCTAssertTrue(try list(meta.id).isEmpty)
        let source = try XCTUnwrap(list().first)
        XCTAssertTrue(source.label.contains("Demo"))
        XCTAssertEqual(try source.load(), "Decision A")
        try Workspace.updateMeta(folder) { $0.confidential = true }
        XCTAssertFalse(source.available)
        XCTAssertThrowsError(try source.load())
        XCTAssertTrue(try list().isEmpty)
        try FileManager.default.removeItem(at: folder)
        XCTAssertTrue(try list().isEmpty)
    }

    func testVaultPickerReadsOnlySelectedTopLevelNote() throws {
        let subfolder = memory.appendingPathComponent("archive")
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
        for name in ["Project A.md", "Project B.md", ".private.md", "private.txt", "archive/Hidden.md"] {
            try name.write(to: memory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let notes = try MeetingMemory.sources(memory.path, excluding: "")
        XCTAssertEqual(notes.map(\.label), ["Project A.md", "Project B.md"])
        XCTAssertEqual(try notes[1].load(), "Project B.md")
        try FileManager.default.removeItem(at: notes[1].file)
        try FileManager.default.createSymbolicLink(at: notes[1].file, withDestinationURL: summary)
        XCTAssertThrowsError(try notes[1].load())
        XCTAssertThrowsError(try MeetingMemory.sources(folder.path, excluding: ""))
    }

    func testReferenceNumbersStayOutOfSpokenNotes() {
        XCTAssertEqual(MeetingMemory.groundedNotes("Rate 735", memory: "735", speech: "Rate?", previous: ""), "Rate?")
        XCTAssertEqual(MeetingMemory.groundedNotes("Rate 735", memory: "735", speech: "We measured 735", previous: ""), "Rate 735")
    }

    func testExternalContextIsBoundedAndSeparateFromSpeech() throws {
        XCTAssertTrue(try MeetingMemory.sources("", excluding: "").isEmpty)
        XCTAssertTrue(try MeetingMemory.sources(memory.path, excluding: "").isEmpty)
        let reference = String(repeating: "abc ", count: 600) + "secret"
        try reference.write(to: memory.appendingPathComponent("MEMORY.md"), atomically: true, encoding: .utf8)
        let background = try XCTUnwrap(MeetingMemory.sources(memory.path, excluding: "").first).load()
        XCTAssertEqual(background.count, 2000)
        XCTAssertFalse(background.contains("secret"))
        for mode in LiveMode.allCases {
            XCTAssertFalse(LiveUpdate.input(previous: "", speech: "Hi", mode: mode).contains(background))
            let input = LiveUpdate.input(previous: "", speech: "Hi", mode: mode, memory: background)
            XCTAssertTrue(input.contains(background))
            XCTAssertTrue(input.hasSuffix("NEW speech:\nHi"))
        }
    }
}

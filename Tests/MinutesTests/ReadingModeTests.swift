import AppKit
import Combine
import XCTest
@testable import Minutes

final class ReadingModeTests: XCTestCase {
    func testReadingUsesTheWindowWidth() {
        let column: CGFloat = 1512
        let normal = PageMetrics.inset(column: column, fullWidth: false)
        let reading = PageMetrics.inset(column: column, fullWidth: true)
        XCTAssertEqual(column - normal * 2, 760)
        XCTAssertGreaterThan(column - reading * 2, column * 0.9)
        XCTAssertGreaterThan(reading, 0)
    }

    func testReadingKeepsCommentAnchorsAndUsesLargerText() throws {
        for style in [InlineText.Style.heading, .summary, .transcript] {
            let markdown = "Review the **launch** checklist"
            let normal = InlineText.attributed(markdown, style: style)
            let reading = InlineText.attributed(markdown, style: style, reading: true)
            XCTAssertEqual(normal.string, reading.string)
            let font = try XCTUnwrap(normal.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            let larger = try XCTUnwrap(reading.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            XCTAssertGreaterThan(larger.pointSize, font.pointSize)
            XCTAssertTrue(normal === InlineText.attributed(markdown, style: style))
        }
    }

    @MainActor
    func testReadingTemporarilyHidesPanelsAndKeepsTheSelectedTab() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("Meeting")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Workspace.writeMeta(MeetingMeta(id: "one", title: "Review", startedAt: Date()), to: folder)
        let defaults = UserDefaults.standard
        let name = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: name)
        defaults.setVolatileDomain(original.merging([
            "workspacePath": root.path, "notesSidebarHidden": false, "notesAsideHidden": true
        ]) { _, new in new }, forName: name)
        defer { defaults.setVolatileDomain(original, forName: name) }
        let store = NotesStore()
        var changes: [Bool] = []
        store.onReadingChange = { changes.append($0) }
        store.toggleReading()
        XCTAssertFalse(store.isReading)

        let ready = expectation(description: "Meeting loaded")
        let observer = store.$page.compactMap { $0 }.first().sink { _ in ready.fulfill() }
        defer { observer.cancel() }
        store.open(selecting: "one")
        defer { store.close() }
        await fulfillment(of: [ready], timeout: 3)
        store.toggleReading()
        XCTAssertTrue(store.sidebarHidden && store.asideHidden)
        store.tab = .transcript
        store.toggleReading()
        XCTAssertFalse(store.sidebarHidden)
        XCTAssertTrue(store.asideHidden)
        XCTAssertEqual(store.tab, .transcript)

        store.toggleReading()
        store.focusSearch()
        XCTAssertFalse(store.isReading)
        XCTAssertTrue(store.searchRequested && !store.sidebarHidden)
        XCTAssertTrue(store.asideHidden)
        XCTAssertEqual(changes, [true, false, true, false])
    }
}

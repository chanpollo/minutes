import AppKit
import XCTest
@testable import Minutes

final class LiveAssistWindowTests: XCTestCase {
    @MainActor
    func testAutomaticPanelDoesNotTakeFocusOrReopenOnMeetingChanges() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let recording = try Recording(appName: "Meeting", bundleID: nil, title: "Test", attendees: nil,
                                      autoStop: true, mode: .voice, staging: folder)
        let previous = UserDefaults.standard.object(forKey: "summaryProvider")
        let assist = LiveAssistWindow()
        defer {
            assist.close()
            UserDefaults.standard.set(previous, forKey: "summaryProvider")
            try? FileManager.default.removeItem(at: folder)
        }
        Settings.summaryProvider = .off
        assist.show(recording, automatic: true)
        XCTAssertNil(assist.window)
        Settings.summaryProvider = .claude
        assist.show(recording, automatic: true)
        let panel = try XCTUnwrap(assist.window)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(panel.level, .floating)
        XCTAssertTrue(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertLessThan(panel.frame.height, 300)
        assist.show(recording, automatic: true)
        XCTAssertTrue(panel === assist.window)
        try recording.retitle("Private", attendees: nil, confidential: true)
        assist.closeIfPrivate()
        XCTAssertNil(assist.window)
        assist.show(recording, automatic: true)
        XCTAssertNil(assist.window)
        try recording.retitle("Test", attendees: nil, confidential: false)
        assist.show(recording, automatic: true)
        XCTAssertNotNil(assist.window)
        assist.close()
        XCTAssertNil(assist.window)
        XCTAssertNil(Workspace.readMeta(recording.folder)?.endedAt)
    }
}

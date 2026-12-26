import AppKit
import XCTest
@testable import Minutes

final class MenuBarMenuTests: XCTestCase {
    @MainActor
    func testRecordingHeaderSurvivesMenuRebuilds() async throws {
        _ = NSApplication.shared
        let bar = MenuBarMenu()
        // AppKit can release the old items after the recording action rebuilds the menu.
        var previous: NSMenuItem? = autoreleasepool {
            bar.rebuild(recording: false, canDownloadModels: false, shortcut: .default, mode: .voice)
            let waiting = bar.menu.items.first
            bar.status = { .recording(label: "Meeting · Voice · 0:01", mode: .voice, levels: { (0.7, 0.3) }) }
            bar.rebuild(recording: true, canDownloadModels: false, shortcut: .default, mode: .voice)
            bar.rebuild(recording: true, canDownloadModels: false, shortcut: .default, mode: .voice, muted: true)
            return waiting
        }
        XCTAssertNotNil(previous)
        previous = nil

        let item = try XCTUnwrap(bar.menu.items.first)
        let header = try XCTUnwrap(item.view)
        XCTAssertTrue(header.enclosingMenuItem === item)
        XCTAssertEqual(bar.menu.items.dropFirst().first?.title, "Stop Recording")
        XCTAssertEqual(bar.menu.item(withTitle: "Mute Microphone")?.state, .on)
        XCTAssertNotNil(bar.menu.item(withTitle: "Live Assist…"))
        bar.rebuild(recording: false, canDownloadModels: false, shortcut: .default, mode: .voice)
        XCTAssertNil(bar.menu.item(withTitle: "Live Assist…"))
    }

    @MainActor
    func testFirstOpenFitsBothMetersAndShrinksAgainWhenIdle() async throws {
        _ = NSApplication.shared
        let bar = MenuBarMenu()
        bar.rebuild(recording: false, canDownloadModels: false, shortcut: .default, mode: .voice)
        let idleHeight = try XCTUnwrap(bar.menu.items.first?.view).frame.height
        XCTAssertGreaterThan(idleHeight, 0)

        bar.status = { .recording(label: "Meeting · Voice · 0:00", mode: .voice, levels: { (0, 0) }) }
        bar.rebuild(recording: true, canDownloadModels: false, shortcut: .default, mode: .voice)
        let recordingHeight = try XCTUnwrap(bar.menu.items.first?.view).frame.height
        XCTAssertGreaterThan(recordingHeight, idleHeight)

        bar.status = { .waiting(label: "Waiting for a meeting") }
        bar.rebuild(recording: false, canDownloadModels: false, shortcut: .default, mode: .voice)
        XCTAssertEqual(bar.menu.items.first?.view?.frame.height, idleHeight)
    }
}

import XCTest
import Sparkle
@testable import Minutes

final class AppUpdaterTests: XCTestCase {
    func testBackgroundCheckWaitsForIdleAndRechecksBeforeOfferingAnUpdate() throws {
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        let item = try XCTUnwrap(SUAppcastItem(dictionary: ["title": "Test", "sparkle:version": "24",
            "enclosure": ["url": "https://example.com/update.dmg", "sparkle:version": "24"]]))
        let gate = AppUpdater()
        var busy = true
        gate.isBusy = { busy }
        XCTAssertTrue(gate.responds(to: #selector(SPUUpdaterDelegate.updater(_:mayPerform:))))
        XCTAssertTrue(gate.responds(to: #selector(SPUUpdaterDelegate.updater(_:shouldProceedWithUpdate:updateCheck:))))
        XCTAssertThrowsError(try gate.updater(controller.updater, mayPerform: .updatesInBackground))
        busy = false
        XCTAssertNoThrow(try gate.updater(controller.updater, mayPerform: .updatesInBackground))
        busy = true
        XCTAssertThrowsError(try gate.updater(controller.updater, shouldProceedWithUpdate: item, updateCheck: .updatesInBackground))
        busy = false
        XCTAssertNoThrow(try gate.updater(controller.updater, shouldProceedWithUpdate: item, updateCheck: .updatesInBackground))
    }

    func testInstallationWaitsForActiveWorkAndResumesWhenIdle() {
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        let item = SUAppcastItem(dictionary: ["title": "Test", "sparkle:version": "22",
            "enclosure": ["url": "https://example.com/update.dmg", "sparkle:version": "22"]])!
        let gate = AppUpdater()
        var busy = true
        var installed = false
        gate.isBusy = { busy }
        let resumed = expectation(description: "Installation resumes after active work finishes")
        XCTAssertTrue(gate.updater(controller.updater, shouldPostponeRelaunchForUpdate: item, untilInvokingBlock: {
            XCTAssertFalse(busy)
            installed = true
            resumed.fulfill()
        }))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertFalse(installed, "Must not install while a meeting task is active")
            busy = false
        }
        wait(for: [resumed], timeout: 3)
        XCTAssertFalse(gate.updater(controller.updater, shouldPostponeRelaunchForUpdate: item, untilInvokingBlock: {
            XCTFail("An idle updater should proceed directly without retaining the callback")
        }))
    }
}

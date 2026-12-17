import AVFoundation
import XCTest
@testable import Minutes

final class MicrophoneCaptureTests: XCTestCase {
    private final class Input: MicrophoneInput {
        let notificationObject: AnyObject = NSObject()
        private let lock = NSLock()
        private var count = 0
        private var fail = false
        private var receive: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?
        var onStart: (() -> Void)?
        var starts: Int { lock.withLock { count } }
        var failNext: Bool { get { lock.withLock { fail } } set { lock.withLock { fail = newValue } } }
        func start(receive: @escaping (AVAudioPCMBuffer, AVAudioTime) -> Void) throws {
            let failed = lock.withLock {
                count += 1
                if fail { fail = false; return true }
                self.receive = receive
                return false
            }
            if failed { throw NSError(domain: "Synthetic microphone failure", code: 1) }
            onStart?()
        }
        func stop() { lock.withLock { receive = nil } }
        func send() {
            let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 128)!
            buffer.frameLength = 128
            buffer.floatChannelData![0].update(repeating: 0.25, count: 128)
            let callback = lock.withLock { receive }
            callback?(buffer, AVAudioTime(sampleTime: 0, atRate: 16_000))
        }
    }
    private func file() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav") }
    private func settle() {
        let settled = expectation(description: "Pending configuration events settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { settled.fulfill() }
        wait(for: [settled], timeout: 2)
    }
    func testConfigurationStormRestartsOnlyOnceWithoutReentrancy() throws {
        let input = Input(), center = NotificationCenter()
        let mic = MicCapture(input: input, notifications: center)
        let url = file(); defer { mic.stop(); try? FileManager.default.removeItem(at: url) }
        input.onStart = { center.post(name: .AVAudioEngineConfigurationChange, object: input.notificationObject) }
        try mic.start(writingTo: url, origin: 0)
        for _ in 0..<10 { center.post(name: .AVAudioEngineConfigurationChange, object: input.notificationObject) }
        settle()
        XCTAssertEqual(input.starts, 2, "Configuration events emitted by our restart must not trigger more restarts")
    }
    func testStopCancelsPendingRestart() throws {
        let input = Input(), center = NotificationCenter()
        let mic = MicCapture(input: input, notifications: center)
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        try mic.start(writingTo: url, origin: 0)
        center.post(name: .AVAudioEngineConfigurationChange, object: input.notificationObject)
        mic.stop()
        settle()
        XCTAssertEqual(input.starts, 1)
    }
    func testRecoveryFailureReportsOnceAndPreservesCapturedAudio() throws {
        let input = Input(), center = NotificationCenter()
        let mic = MicCapture(input: input, notifications: center)
        let url = file(); defer { mic.stop(); try? FileManager.default.removeItem(at: url) }
        let failed = expectation(description: "Capture failure surfaced")
        failed.assertForOverFulfill = true
        mic.onFailure = { _ in XCTAssertTrue(Thread.isMainThread); failed.fulfill() }
        try mic.start(writingTo: url, origin: 0)
        input.send(); input.failNext = true
        center.post(name: .AVAudioEngineConfigurationChange, object: input.notificationObject)
        wait(for: [failed], timeout: 2)
        for _ in 0..<5 { center.post(name: .AVAudioEngineConfigurationChange, object: input.notificationObject) }
        settle()
        XCTAssertEqual(input.starts, 2)
        XCTAssertGreaterThan(try AVAudioFile(forReading: url).length, 0)
    }
    func testMuteDropsOnlyRecordingBuffersAndKeepsInputRunning() throws {
        let input = Input()
        let capture = MicCapture(input: input)
        let url = file(); defer { capture.stop(); try? FileManager.default.removeItem(at: url) }
        try capture.start(writingTo: url, origin: 0)
        capture.muted = true; input.send()
        capture.muted = false; input.send()
        capture.stop()
        XCTAssertEqual(input.starts, 1)
        XCTAssertEqual(try AVAudioFile(forReading: url).length, 128)
    }
    func testFailedStartCanBeRetriedWithANewFile() throws {
        let input = Input()
        let mic = MicCapture(input: input)
        let first = file(), second = file()
        defer { mic.stop(); try? FileManager.default.removeItem(at: first); try? FileManager.default.removeItem(at: second) }
        input.failNext = true
        XCTAssertThrowsError(try mic.start(writingTo: first, origin: 0))
        try mic.start(writingTo: second, origin: 0)
        input.send(); mic.stop()
        XCTAssertGreaterThan(try AVAudioFile(forReading: second).length, 0)
    }
}

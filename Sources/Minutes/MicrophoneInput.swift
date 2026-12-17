import AVFoundation

protocol MicrophoneInput: AnyObject {
    var notificationObject: AnyObject { get }
    func start(receive: @escaping (AVAudioPCMBuffer, AVAudioTime) -> Void) throws
    func stop()
}

/// The call app owns echo cancellation. Minutes only observes the raw input.
final class RawMicrophoneInput: MicrophoneInput {
    private let engine = AVAudioEngine()
    private var hasTap = false
    var notificationObject: AnyObject { engine }

    func start(receive: @escaping (AVAudioPCMBuffer, AVAudioTime) -> Void) throws {
        stop()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "Minutes", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "No microphone available or microphone access denied"])
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: receive)
        hasTap = true
        engine.prepare()
        do { try engine.start() }
        catch { stop(); throw error }
    }

    func stop() {
        engine.stop()
        if hasTap { engine.inputNode.removeTap(onBus: 0); hasTap = false }
    }
}

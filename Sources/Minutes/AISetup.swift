import AppKit
import AVFoundation
import SwiftUI

enum PersonalDictionary {
    static func speechHint(_ source: String, language: String, reference: String = "") -> String? {
        if let custom = prompt(source) { return custom }
        guard language == "th" else { return nil }
        // Only fixed terms go to the command line. Slide notes may contain private text.
        let technical = ["นักพัฒนา", "โปรแกรม", "ซอฟต์แวร์", "ฐานข้อมูล", "เซิร์ฟเวอร์", "ทดสอบระบบ", "backend", "frontend", "software", "developer", "server", "database", "api", "devops"]
        let lower = reference.lowercased()
        return technical.contains(where: { lower.contains($0) }) ? "การประชุมภาษาไทย ระบบค้นหา แคช เซิร์ฟเวอร์ ประสิทธิภาพ เร็วขึ้น ฐานข้อมูล API ทีมพัฒนา" : nil
    }

    static func prompt(_ source: String) -> String? {
        var seen = Set<String>()
        var result = ""
        for part in source.split(whereSeparator: { $0.isNewline || $0 == "," }) {
            let term = part.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !term.isEmpty, term.utf8.count <= 80, !term.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  seen.insert(term.lowercased()).inserted else { continue }
            guard result.utf8.count + term.utf8.count + 1 <= 400 else { break }
            result += " " + term
        }
        return result.isEmpty ? nil : "Meeting vocabulary" + result
    }
}

@MainActor
final class AISetupWindow: NSObject, NSWindowDelegate {
    static let shared = AISetupWindow()
    static var shouldOffer: Bool {
        let prefs = UserDefaults.standard
        guard !prefs.bool(forKey: "setupCompleted"), prefs.object(forKey: "summaryProvider") == nil,
              prefs.object(forKey: "summaryModel") == nil else { return false }
        return prefs.object(forKey: "recordMode") == nil || Summarizer.claudePath() == nil
    }
    var recording = { false }
    var openLibrary: (() -> Void)?
    private var window: NSWindow?
    private var setup: SetupState?

    func show(first: Bool = false) {
        if window == nil {
            if first { Settings.summaryProvider = .off }
            let state = SetupState()
            setup = state
            let view = SetupView(state: state, first: first)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Minutes · AI Setup"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func stopTest() { setup?.stopMeter() }

    func finish() {
        UserDefaults.standard.set(true, forKey: "setupCompleted")
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        setup?.cancel()
        setup?.stopMeter()
        setup = nil
        window = nil
    }
}

@MainActor
final class SetupState: ObservableObject {
    typealias Provider = SummaryModel.Provider
    @Published var attempt: BrowserAI.Attempt?
    @Published var url: URL?
    @Published var code = ""
    @Published var working = false
    @Published var message = ""
    @Published var selected = Settings.summaryProvider
    @Published var welcome = false
    @Published var level: Double = 0
    @Published var mic = ""
    @Published var listening = false
    private var input: RawMicrophoneInput?
    private var peak: Double = 0
    private var meterID = UUID()
    private var listener: DriveSync.Loopback?
    private var expiry: Task<Void, Never>?
    private var cancelRequest: Summarizer.ClaudeCancel?
    private var operation = UUID()

    func cancel() {
        operation = UUID()
        expiry?.cancel()
        listener?.cancel()
        listener = nil
        cancelRequest?.cancel()
        cancelRequest = nil
        attempt = nil
        code = ""
        url = nil
        working = false
        message = ""
    }

    func select(_ provider: Settings.SummaryProvider) {
        cancel()
        selected = provider
        let settings = SettingsWindowController.shared.model
        settings.provider = provider
        if provider == .off { settings.autoSummarise = false }
        settings.refreshEngines()
        message = provider == .off ? "Transcript only. Connect an AI later in Settings." : "Selected " + SummaryModel.current.label
    }

    func connect(_ provider: Provider) {
        cancel()
        let pending = BrowserAI.begin(provider)
        attempt = pending
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(600))
            guard !Task.isCancelled else { return }
            self?.cancel()
            self?.message = "Link expired. Start a new sign-in."
        }
        if provider == .openrouter {
            open(pending.link())
            return
        }
        let loopback = DriveSync.Loopback(state: pending.state, callbackPath: "/auth/callback", returnQuery: true)
        listener = loopback
        loopback.start(timeout: 600) { [weak self] port in
            DispatchQueue.main.async {
                guard self?.attempt?.state == pending.state else { return }
                self?.open(pending.link(redirect: "http://127.0.0.1:\(port)/auth/callback"))
            }
        } completion: { [weak self, weak loopback] result in
            DispatchQueue.main.async {
                guard let self, self.attempt?.state == pending.state, let loopback else { return }
                switch result {
                case .success(let query): self.exchange(query, redirect: "http://127.0.0.1:\(loopback.port)/auth/callback")
                case .failure: self.cancel(); self.message = "Couldn’t receive the browser reply. Please retry."
                }
            }
        }
    }

    func open(_ link: URL) {
        url = link
        message = NSWorkspace.shared.open(link) ? "" : "Copy the link into your browser."
    }

    func exchange(_ result: String, redirect: String = "") {
        guard let pending = attempt, !working else { return }
        working = true
        message = "Verifying your account…"
        code = ""
        let cancel = Summarizer.ClaudeCancel()
        cancelRequest = cancel
        Task {
            do {
                let account = try await Task.detached {
                    try pending.exchange(result, redirect: redirect, client: HTTPModelClient(cancel: cancel))
                }.value
                guard attempt?.state == pending.state else { return }
                try BrowserAI.save(account, for: pending.provider)
                select(Settings.SummaryProvider(pending.provider))
                NSApp.activate(ignoringOtherApps: true)
                message = "Connected to " + pending.provider.name
                if pending.provider == .chatgpt && !UserDefaults.standard.bool(forKey: "chatGPTWelcome") { welcome = true }
            } catch {
                guard attempt?.state == pending.state else { return }
                self.cancel()
                message = (error as? HTTPModelError)?.message ?? "Sign-in failed. Please retry."
            }
        }
    }

    func downloadOffline() {
        cancel()
        let id = operation
        working = true
        message = "Downloading Qwen 2.5 3B to this Mac…"
        let stop = Summarizer.ClaudeCancel()
        cancelRequest = stop
        Task {
            do {
                try await Task.detached {
                    let url = try OllamaEngine.base().appendingPathComponent("api/pull")
                    var req = URLRequest(url: url, timeoutInterval: 3600)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.httpBody = try JSONSerialization.data(withJSONObject: ["model": "qwen2.5:3b", "stream": false])
                    _ = try HTTPModelClient(cancel: stop).send(req)
                }.value
                guard operation == id else { return }
                guard OllamaEngine.installed().contains("qwen2.5:3b") else { throw BrowserAI.loginError }
                SummaryModel.remember(.init(provider: .ollama, name: "qwen2.5:3b"))
                select(.ollama)
            } catch {
                guard operation == id else { return }
                cancel()
                message = "Download failed. Check Ollama and retry."
            }
        }
    }

    func stopMeter() {
        meterID = UUID()
        input?.stop()
        input = nil
        level = 0
        listening = false
    }

    func testMic() {
        guard !listening, !AISetupWindow.shared.recording() else { mic = "Finish recording first."; return }
        listening = true
        let id = meterID
        mic = "Allow microphone access to test."
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard meterID == id else { return }
            guard allowed, !AISetupWindow.shared.recording() else {
                stopMeter()
                mic = allowed ? "Finish recording first." : "Allow Minutes in System Settings → Privacy & Security → Microphone."
                return
            }
            let tap = RawMicrophoneInput()
            input = tap
            peak = 0
            mic = "Speak for five seconds. No audio is saved."
            do {
                try tap.start { [weak self] buffer, _ in
                    guard let samples = buffer.floatChannelData?[0] else { return }
                    let value = UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)).reduce(Float(0)) { max($0, abs($1)) }
                    DispatchQueue.main.async {
                        guard let self, self.meterID == id else { return }
                        self.level = min(1, Double(value) * 6)
                        self.peak = max(self.peak, Double(value))
                    }
                }
                try await Task.sleep(for: .seconds(5))
                guard meterID == id else { return }
                mic = peak > 0.01 ? "Microphone signal detected." : "Very quiet. Check your input device or mute switch."
            } catch { mic = "Microphone unavailable. Check your input device." }
            stopMeter()
        }
    }
}

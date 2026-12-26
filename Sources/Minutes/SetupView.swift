import AppKit
import AVFoundation
import SwiftUI

struct SetupView: View {
    @ObservedObject var state: SetupState
    let first: Bool
    @AppStorage("personalDictionary") private var terms = ""
    @State private var consent = false
    @State private var automatic = Settings.autoSummarise
    @State private var speech = ""
    @State private var screen = ScreenRecorder.hasPermission()
    @State private var ready = [SummaryModel.Provider]()
    @State private var hasOllama = false
    @State private var retry = false
    @State private var micAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "waveform.circle.fill").font(.system(size: 44)).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(first ? "Welcome to Minutes" : "AI & recording setup").font(.title.bold())
                    Text("Record and transcribe on this Mac. Choose where to summarise.").foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(22)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Meeting summaries").font(.headline)
                    if state.attempt != nil {
                        signIn
                    } else {
                        choices
                    }
                    if !state.message.isEmpty {
                        Text(state.message).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if state.selected != .off && state.attempt == nil {
                        Toggle("Summarise automatically after recording, except confidential meetings", isOn: $automatic)
                            .onChange(of: automatic) { SettingsWindowController.shared.model.autoSummarise = automatic }
                    }
                    Divider()
                    recording
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Personal dictionary").font(.headline)
                        TextField("Names and terms, e.g. Jira, Kubernetes, rollback", text: $terms, axis: .vertical)
                            .lineLimit(2...4).textFieldStyle(.roundedBorder)
                        Text("Separate terms with commas. Local Whisper uses the first 400 bytes as spelling hints.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Advanced settings…") {
                    AISetupWindow.shared.finish()
                    SettingsWindowController.shared.show(pane: .summary)
                }
                Spacer()
                if first {
                    Button("Skip for now") {
                        state.select(.off)
                        finish()
                    }
                }
                Button(first ? "Open Minutes" : "Done") {
                    finish()
                }.buttonStyle(.borderedProminent).disabled(state.attempt != nil || state.working)
            }.padding(16)
        }
        .frame(width: 610, height: 610)
        .onAppear { refresh() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            speech = ModelStore.shared.statusText ?? (ModelStore.missing.isEmpty ? "Speech models ready" : "Speech models missing")
            retry = !ModelStore.shared.isDownloading && !ModelStore.missing.isEmpty
            screen = ScreenRecorder.hasPermission()
            micAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        }
        .onChange(of: state.selected) {
            automatic = Settings.autoSummarise
            refresh()
        }
        .alert("Your ChatGPT plan is connected", isPresented: $state.welcome) {
            Button("Continue") { UserDefaults.standard.set(true, forKey: "chatGPTWelcome") }
        } message: { Text("Eligible requests use your ChatGPT plan or credits. Manage usage in ChatGPT settings.") }
    }

    private func finish() {
        AISetupWindow.shared.finish()
        if first {
            if !screen { Settings.recordMode = .voice }
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            }
            AISetupWindow.shared.openLibrary?()
        }
    }

    private func refresh() {
        hasOllama = OllamaEngine.path() != nil
        ready = [.claude, .codex, .agy, .ollama].filter {
            $0 == .claude ? SettingsModel.claudeStatus() == .signedIn : SummaryModel.unavailable($0) == nil
        }
        speech = ModelStore.shared.statusText ?? (ModelStore.missing.isEmpty ? "Speech models ready" : "Preparing speech models…")
    }

    @ViewBuilder private var choices: some View {
        if !ready.isEmpty {
            HStack {
                Text("Detected").foregroundStyle(.secondary)
                ForEach(ready, id: \.rawValue) { engine in
                    Button("Use " + engine.name) { state.select(.init(engine)) }
                }
            }
        }
        Text("Cloud summaries send the transcript and meeting context to your provider. ChatGPT uses eligible plan usage or credits. OpenRouter uses your credits and routes requests to model providers.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Toggle("Allow sending this information for cloud summaries", isOn: $consent)
        HStack {
            ForEach([SummaryModel.Provider.chatgpt, .openrouter], id: \.rawValue) { provider in
                if BrowserAI.models(provider).isEmpty {
                    Button("Continue with " + provider.name) { state.connect(provider) }
                        .disabled(!consent || state.working)
                } else {
                    Button((state.selected.engine == provider ? "✓ " : "Use ") + provider.name) {
                        state.select(.init(provider))
                    }
                    Button("Disconnect") {
                        BrowserAI.disconnect(provider)
                        state.select(state.selected.engine == provider ? .off : state.selected)
                    }.help("Disconnect " + provider.name + " on this Mac")
                }
            }
        }
        HStack {
            Button("Transcript only") { state.select(.off) }
            if !hasOllama {
                Link("Get Ollama for offline AI ↗", destination: URL(string: "https://ollama.com/download/mac")!)
                Button("Check again") { refresh() }
            } else if !ready.contains(.ollama) {
                if state.working {
                    Button("Cancel download") { state.cancel() }
                } else {
                    Button("Download offline AI · 1.9 GB") { state.downloadOffline() }
                }
            }
        }
        if !first || state.selected != .off {
            Text("Current selection · " + (state.selected.engine?.name ?? "Transcript only")).font(.caption)
        }
    }

    @ViewBuilder private var signIn: some View {
        if let pending = state.attempt {
            Text(pending.provider == .openrouter
                 ? "Approve access in your browser, then paste the one-time code here. It expires in 10 minutes."
                 : "Approve ChatGPT plan usage in your browser. This window will update automatically.")
            if pending.provider == .openrouter {
                HStack {
                    SecureField("Authorization code", text: $state.code)
                        .onSubmit { state.exchange(state.code) }
                    Button("Paste") { state.code = NSPasteboard.general.string(forType: .string) ?? "" }
                    Button("Connect") { state.exchange(state.code) }
                        .buttonStyle(.borderedProminent).disabled(state.code.isEmpty || state.working)
                }
            }
            HStack {
                if let link = state.url {
                    Button("Open browser again") { state.open(link) }
                    Button("Copy link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link.absoluteString, forType: .string)
                    }
                }
                Button("New link") { state.connect(pending.provider) }
                Button("Cancel") { state.cancel() }
            }
        }
    }

    @ViewBuilder private var recording: some View {
        HStack {
            Text("Recording").font(.headline)
            Spacer()
            Text(speech).font(.callout).foregroundStyle(.secondary)
            if retry { Button("Retry") { ModelStore.shared.start() } }
        }
        HStack {
            Button(state.listening ? "Stop test" : "Test microphone") {
                if state.listening { state.stopMeter(); state.mic = "" } else { state.testMic() }
            }
            if micAllowed { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Microphone allowed") }
            if !screen { Button("Allow screen capture") { ScreenRecorder.requestPermission() } }
            else { Label("Screen capture allowed", systemImage: "checkmark.circle").foregroundStyle(.secondary) }
        }
        if !screen && first { Text("Voice recording works without screen capture.").font(.caption).foregroundStyle(.secondary) }
        if state.listening { ProgressView(value: state.level) }
        if !state.mic.isEmpty { Text(state.mic).font(.callout).foregroundStyle(.secondary) }
    }
}

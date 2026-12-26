import AppKit
import SwiftUI

final class LiveAssistWindow: NSObject, NSWindowDelegate {
    private(set) var window: NSPanel?
    private var model: LiveAssistModel?

    func show(_ recording: Recording, automatic: Bool = false) {
        if let window {
            if !automatic { window.makeKeyAndOrderFront(nil) }
            return
        }
        guard !automatic || Settings.summaryProvider != .off else { return }
        let state = LiveAssistModel(recording)
        if automatic {
            do { try state.context.checkMeeting() } catch { return }
        }

        // A call may be full screen. Show once without taking keyboard focus from it.
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 246),
            styleMask: [.nonactivatingPanel, .titled, .closable, .resizable],
            backing: .buffered, defer: false)
        panel.title = "Minutes · Live Assist"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.sharingType = .none
        panel.delegate = self
        panel.contentViewController = NSHostingController(rootView: LiveAssistView(model: state, openSetup: { [weak self] in
            self?.close()
            Task { @MainActor in AISetupWindow.shared.show() }
        }, dismiss: { [weak self] in self?.close() }, resize: { [weak self] in self?.resizePanel() }))
        panel.setContentSize(NSSize(width: 400, height: state.memoryFolder.isEmpty ? 246 : 310))
        window = panel
        model = state
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.maxX - panel.frame.width - 18, y: area.minY + 18))
        }
        if automatic {
            let destination = panel.frame
            let slide = !Motion.reduceMotion
            if slide { panel.setFrame(destination.offsetBy(dx: 0, dy: -12), display: false) }
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            Motion.run(Motion.appearDuration) { _ in
                panel.animator().alphaValue = 1
                if slide { panel.animator().setFrame(destination, display: true) }
            }
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func resizePanel() {
        guard let panel = window, let model else { return }
        let old = panel.frame
        let height: CGFloat = model.enabled ? 470 : (model.mode == .meeting ? 246 : 338) + (model.memoryFolder.isEmpty ? 0 : 64)
        panel.setContentSize(NSSize(width: max(model.enabled ? 420 : 400, old.width), height: height))
        var frame = panel.frame
        frame.origin = NSPoint(x: old.maxX - frame.width, y: old.minY)
        panel.setFrame(panel.constrainFrameRect(frame, to: panel.screen), display: true)
    }

    func closeIfPrivate() {
        guard let model else { return }
        do { try model.context.checkMeeting() } catch { close() }
    }

    func close() { window?.close() }
    func windowWillClose(_ notification: Notification) {
        model?.stop()
        model = nil
        window = nil
    }
}

private final class LiveAssistModel: ObservableObject {
    let context: LiveAssist.Context
    let origin: Date
    @Published var mode: LiveMode = .meeting
    let memoryFolder = MeetingMemory.path
    @Published var sources = [MeetingMemory.Source]()
    @Published var selectedMemory: MeetingMemory.Source?
    @Published var memoryHint = "Loading memory list…"

    func listMemory() async {
        guard !memoryFolder.isEmpty, memoryFolder == MeetingMemory.path else { return }
        let files = await Task.detached(priority: .utility) { [memoryFolder, context] in
            try? MeetingMemory.sources(memoryFolder, excluding: context.id)
        }.value
        guard !Task.isCancelled else { return }
        await MainActor.run {
            sources = files ?? []
            memoryHint = files == nil ? "Check the folder in AI Setup." : sources.isEmpty
                ? "No available .md notes in this folder."
                : "Share up to 2,000 characters with this model."
        }
    }
    private var memory = ""
    @Published var reference = ""
    @Published var output: LiveUpdate?
    @Published var enabled = false
    @Published var busy = false
    @Published var question = ""
    @Published var status = ""
    @Published var lastTime: Int?
    private var cursor: Double = 0
    private var timer: Timer?
    private var request: Summarizer.ClaudeCancel?

    init(_ recording: Recording) {
        context = .init(folder: recording.folder, id: recording.id)
        origin = recording.audioStartedAt ?? recording.startedAt
    }

    func start() {
        guard Settings.summaryProvider != .off else { status = "Choose a provider in AI Setup, then reopen Live Assist."; return }
        do { try context.validate() }
        catch { status = error.localizedDescription; return }
        if let selectedMemory {
            guard memoryFolder == MeetingMemory.path,
                  let text = try? selectedMemory.load(), !text.isEmpty else {
                status = "Cannot read the selected note. Choose another or turn Memory off."
                return
            }
            memory = text
        }
        enabled = true
        refresh()
    }

    func stop() {
        enabled = false
        busy = false
        timer?.invalidate()
        request?.cancel()
        request = nil
        output = nil
        reference = ""
        memory = ""
        selectedMemory = nil
        question = ""
        cursor = 0
        lastTime = nil
    }

    func suggest() {
        refresh(manual: String(question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600)), immediate: true)
    }

    func refresh(manual: String = "", immediate: Bool = false) {
        guard enabled, !busy else { return }
        if let selectedMemory, memoryFolder != MeetingMemory.path || !selectedMemory.available {
            stop()
            status = "Memory changed. Reopen Live Assist."
            return
        }
        timer?.invalidate()
        let end = max(0, Date().timeIntervalSince(origin) - 0.4)
        guard end - cursor >= 2 || !manual.isEmpty || (immediate && end >= 1) else {
            status = "Waiting for more speech…"
            schedule(after: 3)
            return
        }
        let from = max(0, end - 60, immediate && manual.isEmpty ? min(cursor - 1, end - 20) : cursor - 1)
        let cancel = Summarizer.ClaudeCancel()
        request = cancel
        busy = true
        status = "Listening and updating…"
        let notes = output?.summary ?? ""
        DispatchQueue.global(qos: .utility).async { [weak self, context, mode, reference, memory, selectedMemory, memoryFolder] in
            let result = Result { try LiveAssist.update(context: context, from: from, to: end, previous: notes, manual: manual, mode: mode, reference: reference, memory: memory, source: selectedMemory, memoryFolder: memoryFolder, cancel: cancel) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request === cancel, !cancel.isCancelled else { return }
                self.busy = false
                self.request = nil
                switch result {
                case .success(let update):
                    self.cursor = end
                    if let update {
                        self.output = update
                        if !manual.isEmpty { self.question = "" }
                        self.lastTime = Int(end)
                        self.status = "Listening · updates automatically"
                    } else {
                        self.status = "Waiting for speech…"
                    }
                    self.schedule(after: mode.interval)
                case .failure:
                    self.stop()
                    self.status = "Live Assist paused. Check meeting privacy, local speech models and AI sign-in. Recording continues."
                }
            }
        }
    }

    private func schedule(after seconds: TimeInterval) {
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.refresh() }
    }
}

private struct LiveAssistView: View {
    @ObservedObject var model: LiveAssistModel
    let openSetup: () -> Void
    let dismiss: () -> Void
    let resize: () -> Void
    private var heading: String {
        switch model.mode {
        case .interview: return "Next question or reply"
        case .presentation: return "Answer to audience"
        case .meeting: return "Suggested reply"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: model.enabled ? 14 : 8) {
            HStack {
                Label(model.enabled ? model.mode.rawValue : "Get live notes and replies", systemImage: "waveform")
                    .font(.headline).foregroundStyle(.primary)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                if let seconds = model.lastTime { Text(String(format: "Through %d:%02d", seconds / 60, seconds % 60)).monospacedDigit() }
            }
            Text(Settings.summaryProvider == .off ? "Choose a provider in AI Setup" : model.context.model.label)
                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            if !model.enabled {
                if !model.memoryFolder.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Picker("Memory", selection: $model.selectedMemory) {
                            Text("Off").tag(nil as MeetingMemory.Source?)
                            ForEach(model.sources, id: \.self) { source in
                                Text(source.label).tag(Optional(source))
                            }
                        }.disabled(model.sources.isEmpty).help(model.memoryFolder)
                        Text(model.memoryHint).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Picker("My role", selection: $model.mode) {
                    ForEach(LiveMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }.labelsHidden().pickerStyle(.segmented)
                    .onChange(of: model.mode) { _, _ in
                        model.reference = ""
                        resize()
                    }
                if model.mode != .meeting {
                    Text(model.mode == .interview ? "Get a follow-up or answer a candidate’s question." : "Answer audience questions using your slide notes.")
                        .font(.callout)
                    TextField(model.mode == .interview ? "Optional role and interview topics" : "Paste slide facts or figures (optional)",
                              text: $model.reference, axis: .vertical)
                        .lineLimit(2...3).textFieldStyle(.roundedBorder)
                        .onChange(of: model.reference) { _, value in
                            if value.count > 2000 { model.reference = String(value.prefix(2000)) }
                        }
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: model.enabled ? 12 : 6) {
                    if let update = model.output {
                        Label(heading, systemImage: "bubble.left.and.text.bubble.right").font(.headline)
                        if !update.question.isEmpty { Text(update.question).foregroundStyle(.secondary) }
                        Text(update.reply.isEmpty ? "No draft yet. Type a question below." : update.reply)
                            .textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                        Label(model.selectedMemory != nil ? "Live summary · Memory on" : "Live summary", systemImage: "list.bullet").font(.headline)
                        Text(update.summary).textSelection(.enabled)
                    } else if !model.enabled {
                        Text("Starting shares recent transcript text and notes with this model. Checks resume \(Int(model.mode.interval))s after each reply. Fees may apply.")
                        Text("Screen sharing may show your drafts.").foregroundStyle(.secondary)
                    } else {
                        Text("The first summary appears after speech is detected.")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.enabled {
                TextField(model.mode == .interview ? "Type the candidate’s question" : "Type a question or use the latest speech", text: $model.question)
                    .textFieldStyle(.roundedBorder).disabled(model.busy)
                    .onSubmit { model.suggest() }
            }
            if !model.status.isEmpty {
                Text(model.status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if model.enabled {
                    Button("Stop assist", action: dismiss)
                    Spacer()
                    Button("Suggest now") { model.suggest() }.disabled(model.busy).buttonStyle(.borderedProminent)
                } else {
                    Button("Not now", action: dismiss)
                    Button("AI Setup…", action: openSetup).buttonStyle(.link)
                    Spacer()
                    Button("Start Live Assist") {
                        model.start()
                        resize()
                    }.buttonStyle(.borderedProminent).disabled(Settings.summaryProvider == .off)
                }
            }
        }.task { await model.listMemory() }.padding(16).frame(minWidth: 385, minHeight: model.enabled ? 360 : model.mode == .meeting ? 238 : 330)
    }
}

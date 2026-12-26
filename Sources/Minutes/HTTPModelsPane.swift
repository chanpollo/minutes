import SwiftUI

struct HTTPModelsPane: View {
    @ObservedObject var model: SettingsModel
    @State private var selected = "summary-api"
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Transcription", selection: $model.transcriptionProvider) {
                Text("Local · Whisper").tag("local")
                Text("API").tag("api")
                Text("Remote server").tag("remote")
            }
            Text("Select the summary provider in the Summary pane. Configure each destination separately below.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("Connection", selection: $selected) {
                Text("Summary · API").tag("summary-api")
                Text("Summary · Remote").tag("summary-remote")
                Text("Transcription · API").tag("asr-api")
                Text("Transcription · Remote").tag("asr-remote")
            }
            HTTPProfileEditor(id: selected, onSaved: { model.refreshEngines(); model.summaryModel = SummaryModel.current })
                .id(selected)
                .frame(height: 440, alignment: .top)
        }
    }
}
private struct HTTPProfileEditor: View {
    let id: String
    let onSaved: () -> Void
    @State private var profile: HTTPModelProfile
    @State private var key = ""
    @State private var message = ""
    @State private var models: [String] = []
    @State private var busy = false
    init(id: String, onSaved: @escaping () -> Void) {
        self.id = id; self.onSaved = onSaved
        _profile = State(initialValue: HTTPModelProfile.load(id))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Base URL (include /v1 when required)", text: $profile.endpoint)
                .onChange(of: profile.endpoint) { _, _ in profile.allowed = false; key = ""; models = [] }
            TextField("Model ID", text: $profile.model)
            SecureField("API key (blank keeps the saved key for this URL)", text: $key)
            Text("Keys are stored in Keychain and tied to this exact URL. Use HTTPS; localhost HTTP is supported. API usage may incur provider charges.")
                .font(.caption).foregroundStyle(.secondary)
            if id.hasPrefix("asr-") {
                Toggle("Request timestamped segments (verbose_json)", isOn: $profile.timestamped)
                Text("Turn off for models that only support JSON text. Those results use chunk-level timestamps. Timestamped ASR can use local speaker separation when its models are installed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle(id.hasPrefix("asr-") ? "Allow audio uploads to this endpoint" : "Allow transcripts and meeting context to this endpoint", isOn: $profile.allowed)
            HStack {
                Button("Save Connection") { save() }.disabled(busy)
                Button("Load Models") {
                    guard save() else { return }
                    busy = true
                    let saved = profile, id = id
                    Task {
                        let result = await Task.detached {
                            Result { try HTTPModelClient().models(saved, key: saved.key(id)) }
                        }.value
                        busy = false
                        switch result {
                        case .success(let found): models = found; message = "Found \(found.count) models."
                        case .failure(let error): message = error.localizedDescription
                        }
                    }
                }.disabled(busy)
                Button("Delete Saved Key") { profile.deleteKey(id); key = ""; message = "Saved key deleted for this URL." }.disabled(busy)
            }
            if !models.isEmpty {
                Picker("Available models", selection: $profile.model) {
                    Text(profile.model.isEmpty ? "Choose a model" : profile.model).tag(profile.model)
                    ForEach(models.filter { $0 != profile.model }, id: \.self) { Text($0).tag($0) }
                }
            }
            Text(message).font(.caption).textSelection(.enabled)
        }.textFieldStyle(.roundedBorder)
    }
    @discardableResult private func save() -> Bool {
        do {
            _ = try profile.url("models")
            if !key.isEmpty { try profile.saveKey(key, id: id); key = "" }
            try profile.save(id); onSaved(); message = "Connection saved. No meeting data was sent."
            return true
        } catch { message = error.localizedDescription; return false }
    }
}

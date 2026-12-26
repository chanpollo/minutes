import Foundation
import CryptoKit
import Security

struct HTTPModelProfile: Codable, Equatable {
    var endpoint = ""
    var model = ""
    var allowed = false
    var timestamped = true

    static func load(_ id: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: "httpModel." + id),
              let value = try? JSONDecoder().decode(Self.self, from: data) else {
            return Self(endpoint: id.hasSuffix("api") ? "https://api.openai.com/v1" : "http://127.0.0.1:8000/v1",
                        model: id.hasPrefix("asr-") ? "whisper-1" : "")
        }
        return value
    }
    func save(_ id: String) throws { UserDefaults.standard.set(try JSONEncoder().encode(self), forKey: "httpModel." + id) }
    func url(_ resource: String) throws -> URL {
        guard let parts = URLComponents(string: endpoint), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)) else {
            throw HTTPModelError(message: "Use an HTTPS base URL, or HTTP on localhost. Do not put credentials or query parameters in the URL.")
        }
        guard let base = parts.url else { throw HTTPModelError(message: "Invalid endpoint URL") }
        return base.appendingPathComponent(resource)
    }
    func validate(requireModel: Bool = true) throws {
        _ = try url("models")
        guard allowed else { throw HTTPModelError(message: "Enable sending data to this endpoint in API & Remote settings first.") }
        guard !requireModel || !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw HTTPModelError(message: "Enter a model ID in API & Remote settings.") }
    }
    private func service(_ id: String) -> String {
        let hash = SHA256.hash(data: Data(endpoint.utf8)).map { String(format: "%02x", $0) }.joined()
        return "com.enta1234.minutes.http." + id + "." + hash
    }
    func key(_ id: String) -> String? { DriveSync.Keychain(service: service(id)).read() }
    func saveKey(_ key: String, id: String) throws {
        // Update in place, so a failed write does not remove an existing key.
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(id), kSecAttrAccount as String: "refresh-token"]
        let value = Data(key.utf8)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: value] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query; item[kSecValueData as String] = value
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw HTTPModelError(message: "Could not save the API key in Keychain (\(status)).") }
    }
    func deleteKey(_ id: String) { DriveSync.Keychain(service: service(id)).delete() }
}
struct HTTPModelError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class HTTPModelClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    typealias Transport = (URLRequest) throws -> Data
    private let transport: Transport?
    private let cancel: Summarizer.ClaudeCancel?
    init(transport: Transport? = nil, cancel: Summarizer.ClaudeCancel? = nil) { self.transport = transport; self.cancel = cancel }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func request(_ profile: HTTPModelProfile, resource: String, key: String?, contentType: String? = nil, body: Data? = nil) throws -> Data {
        try profile.validate(requireModel: resource != "models")
        guard cancel?.isCancelled != true else { throw HTTPModelError(message: "Model request cancelled.") }
        guard key?.contains(where: { $0.isNewline }) != true else { throw HTTPModelError(message: "API key must not contain line breaks.") }
        var request = URLRequest(url: try profile.url(resource)); request.httpMethod = body == nil ? "GET" : "POST"
        request.timeoutInterval = 1200
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key, !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        request.httpBody = body
        return try send(request)
    }
    func send(_ request: URLRequest) throws -> Data {
        guard cancel?.isCancelled != true else { throw HTTPModelError(message: "Request cancelled.") }
        if let transport { return try transport(request) }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var data: Data?; var status = 0 }
        let box = Box()
        let task = session.dataTask(with: request) { data, response, _ in
            box.data = data; box.status = (response as? HTTPURLResponse)?.statusCode ?? 0; done.signal()
        }
        cancel?.attach { task.cancel() }
        task.resume()
        guard done.wait(timeout: .now() + request.timeoutInterval + 5) == .success else { task.cancel(); throw HTTPModelError(message: "Model request timed out.") }
        guard (200..<300).contains(box.status), let data = box.data else {
            // Provider error bodies may echo meeting content or secrets.
            throw HTTPModelError(message: box.status == 0 ? "Cannot connect to the model endpoint." : "Model endpoint returned HTTP \(box.status). Check endpoint, credentials and model support.")
        }
        return data
    }
    func chat(_ profile: HTTPModelProfile, key: String?, system: String, input: String, model: String? = nil) throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["model": model ?? profile.model, "stream": false,
            "messages": [["role": "system", "content": system], ["role": "user", "content": input]]])
        let data = try request(profile, resource: "chat/completions", key: key, contentType: "application/json", body: body)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (json["choices"] as? [[String: Any]])?.first,
              choice["finish_reason"] as? String != "length",
              let content = (choice["message"] as? [String: Any])?["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw HTTPModelError(message: "The model returned an empty, truncated or unsupported summary response.")
        }
        return content
    }
    func models(_ profile: HTTPModelProfile, key: String?) throws -> [String] {
        let data = try request(profile, resource: "models", key: key)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], let items = json["data"] as? [[String: Any]] else { throw HTTPModelError(message: "Unsupported model-list response.") }
        return items.compactMap { $0["id"] as? String }.sorted()
    }
    func transcribe(_ profile: HTTPModelProfile, key: String?, wav: URL, language: String, offset: Double, duration: Double) throws -> [TranscriptCleaner.Line] {
        let audio = try Data(contentsOf: wav)
        guard audio.count < 24_000_000 else { throw HTTPModelError(message: "Audio chunk exceeds the upload limit.") }
        let boundary = UUID().uuidString
        var body = Data()
        func text(_ value: String) { body.append(Data(value.utf8)) }
        var fields = [("model", profile.model), ("response_format", profile.timestamped ? "verbose_json" : "json")]
        if language != "auto" { fields.append(("language", language)) }
        for (name, value) in fields { text("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n") }
        text("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(audio); text("\r\n--\(boundary)--\r\n")
        let data = try request(profile, resource: "audio/transcriptions", key: key, contentType: "multipart/form-data; boundary=\(boundary)", body: body)
        return try Self.lines(data, offset: offset, duration: duration, requireSegments: profile.timestamped)
    }
    static func lines(_ data: Data, offset: Double, duration: Double, requireSegments: Bool = false) throws -> [TranscriptCleaner.Line] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw HTTPModelError(message: "Unsupported transcription response.") }
        if requireSegments, !(json["segments"] is [[String: Any]]) || ((json["segments"] as? [[String: Any]])?.isEmpty == true && !(json["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            throw HTTPModelError(message: "This model did not return timestamped segments. Turn off timestamped segments to use JSON text with chunk-level timestamps.")
        }
        if let segments = json["segments"] as? [[String: Any]] {
            return try segments.map { segment in
                guard let start = segment["start"] as? Double, let end = segment["end"] as? Double,
                      start.isFinite, end.isFinite, start >= 0, end >= start, end <= duration + 1,
                      let text = segment["text"] as? String else { throw HTTPModelError(message: "Invalid transcription segment timestamps.") }
                return TranscriptCleaner.Line(start: start + offset, end: min(end, duration) + offset, text: text)
            }.sorted { $0.start < $1.start }
        }
        guard let text = json["text"] as? String else { throw HTTPModelError(message: "Transcription response has no text.") }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [.init(start: offset, end: offset + duration, text: text)]
    }
}

import Foundation
import Security

enum BrowserAI {
    typealias Provider = SummaryModel.Provider
    typealias JSON = [String: Any]
    static let api = "https://api.openai.com/v1"
    static let router = "https://openrouter.ai/api/v1"
    static let issuer = "https://auth.openai.com"
    static let tokenURL = issuer + "/api/accounts/oauth/token"
    static let loginError = HTTPModelError(message: "Sign-in failed or expired. Start a new sign-in.")
    static let gate = NSLock()

    struct Attempt {
        let provider: Provider
        let verifier = DriveSync.PKCE.verifier()
        let state = DriveSync.PKCE.verifier()
        let nonce = DriveSync.PKCE.verifier()
        let expiry = Date().addingTimeInterval(600)
        let host: String
        let previous: Registration?

        func link(redirect: String = "") -> URL {
            let gpt = provider == .chatgpt
            var url = URLComponents(string: gpt ? issuer + "/api/accounts/authorize" : "https://openrouter.ai/auth")!
            var fields = ["code_challenge": DriveSync.PKCE.challenge(for: verifier), "code_challenge_method": "S256"]
            if gpt {
                fields["client_id"] = previous?.client ?? "dynamic_agent_client"
                if previous == nil { fields["agent_name_hint"] = "Minutes" }
                fields["state"] = state
                fields["nonce"] = nonce
                fields["ext_agent_host_id"] = host
                fields["response_type"] = "code"
                fields["redirect_uri"] = redirect
                fields["resource"] = api
                fields["scope"] = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
            } else {
                fields["key_label"] = "Minutes"
            }
            url.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
            return url.url!
        }

        func exchange(_ result: String, redirect: String = "", client: HTTPModelClient = HTTPModelClient()) throws -> Account {
            guard Date() < expiry else { throw loginError }
            if provider == .openrouter {
                let code = result.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !code.isEmpty, code.count <= 4096, !code.contains(where: \.isWhitespace),
                      !code.contains("://"), !code.hasPrefix("sk-") else { throw loginError }
                let body = try JSONSerialization.data(withJSONObject: ["code": code, "code_verifier": verifier, "code_challenge_method": "S256"])
                let response = try json(client, router + "/auth/keys", body: body)
                guard let key = response["key"] as? String, !key.isEmpty else { throw loginError }
                return Account(access: key, models: ["openrouter/auto"])
            }
            guard provider == .chatgpt, let parts = URLComponents(string: result), parts.path == "/auth/callback",
                  let items = parts.queryItems, Set(items.map(\.name)).count == items.count else { throw loginError }
            let args = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
            guard args["state"] == state, args["error"] == nil, let code = args["code"], !code.isEmpty,
                  let id = args["client_id"] ?? previous?.client, !id.isEmpty, id != "dynamic_agent_client",
                  previous == nil || previous?.client == id else { throw loginError }
            let response = try form(client, ["grant_type": "authorization_code", "client_id": id, "code": code,
                                              "code_verifier": verifier, "resource": api, "redirect_uri": redirect])
            guard let token = response["id_token"] as? String else { throw loginError }
            let keys = try json(client, issuer + "/.well-known/jwks.json")
            let subject = try verify(token, keys: keys, audience: id, nonce: nonce)
            guard previous == nil || previous?.subject == subject else { throw loginError }
            var account = try session(response, registration: Registration(client: id, subject: subject))
            let catalog = try json(client, api + "/models", bearer: account.access)
            account.models = (catalog["models"] as? [JSON] ?? []).compactMap {
                $0["visibility"] as? String == "list" ? $0["slug"] as? String : nil
            }.filter { !$0.isEmpty }
            guard !account.models.isEmpty else { throw HTTPModelError(message: "No models are available for this ChatGPT plan.") }
            return account
        }
    }

    struct Registration: Codable { let client: String; let subject: String }
    struct Account: Codable {
        var access: String
        var models: [String]
        var registration: Registration?
        var refresh: String?
        var expires: Date?
    }

    private static func vault(_ provider: Provider) -> HTTPModelProfile {
        HTTPModelProfile(endpoint: provider == .chatgpt ? api : router)
    }
    private static func storeKey(_ provider: Provider) -> String { "signin-" + provider.rawValue }
    static func models(_ provider: Provider) -> [String] {
        UserDefaults.standard.stringArray(forKey: storeKey(provider)) ?? []
    }
    static func begin(_ provider: Provider) -> Attempt {
        let defaults = UserDefaults.standard
        let host = defaults.string(forKey: "aiDevice") ?? "urn:uuid:" + UUID().uuidString.lowercased()
        defaults.set(host, forKey: "aiDevice")
        let registration = provider == .chatgpt ? defaults.data(forKey: "aiRegistration").flatMap {
            try? JSONDecoder().decode(Registration.self, from: $0)
        } : nil
        return Attempt(provider: provider, host: host, previous: registration)
    }
    static func save(_ account: Account, for provider: Provider) throws {
        try gate.withLock {
            try persist(account, provider)
            if let registration = account.registration {
                UserDefaults.standard.set(try JSONEncoder().encode(registration), forKey: "aiRegistration")
            }
            UserDefaults.standard.set(account.models, forKey: storeKey(provider))
        }
    }
    private static func persist(_ account: Account, _ provider: Provider) throws {
        let value = String(decoding: try JSONEncoder().encode(account), as: UTF8.self)
        try vault(provider).saveKey(value, id: storeKey(provider))
    }
    static func disconnect(_ provider: Provider) {
        gate.withLock {
            UserDefaults.standard.removeObject(forKey: storeKey(provider))
            let key = storeKey(provider)
            let profile = vault(provider)
            let saved = profile.key(key)
            profile.deleteKey(key)
            if let saved, let account = try? JSONDecoder().decode(Account.self, from: Data(saved.utf8)),
               let refresh = account.refresh, let id = account.registration?.client {
                DispatchQueue.global().async {
                    _ = try? HTTPModelClient().send(formRequest(issuer + "/api/accounts/oauth/revoke",
                        ["client_id": id, "token": refresh, "token_type_hint": "refresh_token"]))
                }
            }
        }
    }

    private static func session(_ json: JSON, registration: Registration, previous: Account? = nil) throws -> Account {
        if previous == nil || json["scope"] != nil {
            guard (json["scope"] as? String)?.split(separator: " ").contains("chatgpt.tokens.use.direct") == true else {
                throw HTTPModelError(message: "ChatGPT plan usage was not granted. Enable it in ChatGPT or choose another option.")
            }
        }
        guard let access = json["access_token"] as? String, !access.isEmpty,
              let refresh = json["refresh_token"] as? String ?? previous?.refresh, !refresh.isEmpty,
              let seconds = json["expires_in"] as? Double, seconds > 0 else { throw loginError }
        return Account(access: access, models: previous?.models ?? [], registration: registration,
                       refresh: refresh, expires: Date().addingTimeInterval(seconds))
    }

    static func run(_ model: SummaryModel, system: String, input: String, cancel: Summarizer.ClaudeCancel?) throws -> String {
        let provider = model.provider
        let client = HTTPModelClient(cancel: cancel)
        let access = try gate.withLock {
            guard models(provider).contains(model.name), let value = vault(provider).key(storeKey(provider)),
                  let saved = try? JSONDecoder().decode(Account.self, from: Data(value.utf8)), saved.models.contains(model.name) else {
                throw loginError
            }
            guard let registration = saved.registration, let token = saved.refresh,
                  let expiry = saved.expires, expiry.timeIntervalSinceNow < 90 else { return saved.access }
            let data = try form(HTTPModelClient(), ["grant_type": "refresh_token", "client_id": registration.client,
                                                   "refresh_token": token, "resource": api])
            let updated = try session(data, registration: registration, previous: saved)
            try persist(updated, provider)
            return updated.access
        }
        if provider == .openrouter {
            let profile = HTTPModelProfile(endpoint: router, model: model.name, allowed: true)
            return try client.chat(profile, key: access, system: system, input: input)
        }
        var request = URLRequest(url: URL(string: api + "/responses")!, timeoutInterval: 1200)
        request.httpMethod = "POST"
        request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model.name, "instructions": system,
            "input": [["role": "user", "content": input]], "stream": true, "store": false])
        return try responseText(client.send(request))
    }

    static func responseText(_ data: Data) throws -> String {
        var text = ""
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) where line.hasPrefix("data:") {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? JSON else { break }
            switch event["type"] as? String {
            case "response.output_text.delta": text += event["delta"] as? String ?? ""
            case "response.completed" where !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty: return text
            case "response.incomplete", "response.failed", "error": throw HTTPModelError(message: "ChatGPT could not complete the summary. Check your plan and try again.")
            default: continue
            }
        }
        throw HTTPModelError(message: "Incomplete ChatGPT response. Please retry.")
    }

    static func formRequest(_ url: String, _ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 25)
        var parts = URLComponents()
        parts.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpMethod = "POST"
        request.httpBody = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        return request
    }
    private static func form(_ client: HTTPModelClient, _ fields: [String: String]) throws -> JSON {
        guard let json = try JSONSerialization.jsonObject(with: client.send(formRequest(tokenURL, fields))) as? JSON else { throw loginError }
        return json
    }
    private static func json(_ client: HTTPModelClient, _ url: String, bearer: String? = nil, body: Data? = nil) throws -> JSON {
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 25)
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        guard let json = try JSONSerialization.jsonObject(with: client.send(request)) as? JSON else { throw loginError }
        return json
    }
}

import XCTest
import Security
@testable import Minutes

final class BrowserAITests: XCTestCase {
    func testOpenRouterManualCodeIsBoundToAttempt() throws {
        let attempt = BrowserAI.Attempt(provider: .openrouter, host: "", previous: nil)
        let link = attempt.link()
        XCTAssertEqual(link.host, "openrouter.ai")
        XCTAssertFalse(link.absoluteString.contains("callback_url"))
        XCTAssertFalse(link.absoluteString.contains(attempt.verifier))
        XCTAssertTrue(link.absoluteString.contains(DriveSync.PKCE.challenge(for: attempt.verifier)))
        let client = HTTPModelClient(transport: { request in
            XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/auth/keys")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            let json = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
            XCTAssertEqual(json, ["code": "test-code", "code_verifier": attempt.verifier, "code_challenge_method": "S256"])
            return Data(#"{"key":"fixture"}"#.utf8)
        })
        let account = try attempt.exchange(" test-code\n", client: client)
        XCTAssertEqual(account.access, "fixture")
        XCTAssertEqual(account.models, ["openrouter/auto"])
        XCTAssertThrowsError(try attempt.exchange("sk-wrong", client: client))
        XCTAssertThrowsError(try attempt.exchange("https://example.org", client: client))
    }

    func testChatGPTChecksCallbackBeforeSending() throws {
        let pending = BrowserAI.Attempt(provider: .chatgpt, host: "test", previous: .init(client: "registered", subject: "one"))
        let link = pending.link(redirect: "http://127.0.0.1:8765/auth/callback")
        XCTAssertEqual(link.host, "auth.openai.com")
        XCTAssertFalse(link.absoluteString.contains("agent_name_hint"))
        let never = HTTPModelClient(transport: { _ in XCTFail("Unexpected request"); return Data() })
        for query in ["state=old&code=test","state=\(pending.state)&error=access_denied&code=test",
                      "state=\(pending.state)&code=test&client_id=other", "state=\(pending.state)&code=a&code=b"] {
            XCTAssertThrowsError(try pending.exchange("/auth/callback?" + query, client: never))
        }
    }

    func testChatGPTVerifiesIssuerSignatureAudienceNonceAndConsent() throws {
        let attributes = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048] as CFDictionary
        let key = try XCTUnwrap(SecKeyCreateRandomKey(attributes, nil))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(key))
        let der = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil) as Data?)
        // The test key has a 2048-bit modulus with a leading sign byte and the standard exponent.
        XCTAssertEqual(der.count, 270)
        let enc = DriveSync.PKCE.base64URL
        let keys = ["keys": [["kid": "fixture", "alg": "RS256", "use": "sig", "kty": "RSA",
                              "n": enc(der.subdata(in: 9..<265)), "e": enc(der.suffix(3))]]]
        let attempt = BrowserAI.Attempt(provider: .chatgpt, host: "test", previous: nil)
        let claims: BrowserAI.JSON = ["iss": BrowserAI.issuer, "aud": "test-id", "nonce": attempt.nonce,
                                      "sub": "test-user", "exp": Date().timeIntervalSince1970 + 500]
        let message = enc(Data(#"{"alg":"RS256","kid":"fixture"}"#.utf8)) + "." + enc(try JSONSerialization.data(withJSONObject: claims))
        let signature = try XCTUnwrap(SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(message.utf8) as CFData, nil) as Data?)
        let token = message + "." + enc(signature)
        XCTAssertThrowsError(try BrowserAI.verify(token, keys: keys, audience: "other", nonce: attempt.nonce))
        XCTAssertThrowsError(try BrowserAI.verify(token, keys: keys, audience: "test-id", nonce: "other"))
        var grant = false
        let client = HTTPModelClient(transport: { req in
            switch req.url?.path {
            case "/api/accounts/oauth/token":
                return try JSONSerialization.data(withJSONObject: ["id_token": token, "access_token": "a", "refresh_token": "r",
                        "expires_in": 3600, "scope": grant ? "openid chatgpt.tokens.use.direct" : "openid"])
            case "/.well-known/jwks.json": return try JSONSerialization.data(withJSONObject: keys)
            case "/v1/models":
                XCTAssertTrue(grant)
                XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer a")
                return Data(#"{"models":[{"visibility":"list","slug":"selected"},{"visibility":"hidden","slug":"hidden"}]}"#.utf8)
            default: XCTFail("Unexpected request"); return Data()
            }
        })
        let callback = "/auth/callback?state=\(attempt.state)&code=fixture&client_id=test-id"
        XCTAssertThrowsError(try attempt.exchange(callback, client: client))
        grant = true
        let account = try attempt.exchange(callback, client: client)
        XCTAssertEqual(account.registration?.subject, "test-user")
        XCTAssertEqual(account.models, ["selected"])
    }

    func testIncompleteStreamNeverBecomesSummary() throws {
        let text = "data: {\"type\":\"response.output_text.delta\",\"delta\":\"สรุป\"}\r\n\r\n"
        XCTAssertThrowsError(try BrowserAI.responseText(Data(text.utf8)))
        XCTAssertEqual(try BrowserAI.responseText(Data((text + "data: {\"type\":\"response.completed\"}\n").utf8)), "สรุป")
    }

    func testTermsAreBoundedAndOptional() {
        let file = URL(fileURLWithPath: "/tmp/synthetic")
        let plain = Transcriber.whisperArgs(audio: file, output: file, language: "th", vad: false)
        let terms = Transcriber.whisperArgs(audio: file, output: file, language: "th", vad: false, vocabulary: "API,\napi, นาที, rollback")
        XCTAssertEqual(terms, plain + ["--prompt", "Meeting vocabulary API นาที rollback", "--carry-initial-prompt"])
        XCTAssertNil(PersonalDictionary.prompt("  \n, "))
        XCTAssertLessThanOrEqual(PersonalDictionary.prompt((0...150).map { "ไทย\($0)" }.joined(separator: ","))!.utf8.count, 418)
    }
}

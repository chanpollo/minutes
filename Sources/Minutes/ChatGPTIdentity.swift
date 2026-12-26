import Foundation
import Security

extension BrowserAI {
    private static func decode(_ value: String) throws -> Data {
        let base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4)) else { throw loginError }
        return data
    }

    // SecKey expects an RSA public key in PKCS#1 format. Only import the key from the pinned issuer's JWKS.
    private static func rsaKey(_ key: JSON) throws -> SecKey {
        func element(_ tag: UInt8, _ data: Data) throws -> Data {
            guard data.count < 65536 else { throw loginError }
            let length: [UInt8] = data.count < 128 ? [UInt8(data.count)] :
                data.count < 256 ? [0x81, UInt8(data.count)] : [0x82, UInt8(data.count >> 8), UInt8(data.count & 255)]
            return Data([tag] + length) + data
        }
        func integer(_ value: String) throws -> Data {
            let bytes = try decode(value)
            guard let first = bytes.first else { throw loginError }
            return try element(2, first >= 128 ? Data([0]) + bytes : bytes)
        }
        guard let n = key["n"] as? String, let e = key["e"] as? String else { throw loginError }
        let der = try element(0x30, integer(n) + integer(e))
        let options = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let rsa = SecKeyCreateWithData(der as CFData, options, nil) else { throw loginError }
        return rsa
    }

    static func verify(_ token: String, keys: JSON, audience: String, nonce: String) throws -> String {
        let parts = token.components(separatedBy: ".")
        guard parts.count == 3, let header = try JSONSerialization.jsonObject(with: decode(parts[0])) as? JSON,
              header["alg"] as? String == "RS256", let kid = header["kid"] as? String,
              let key = (keys["keys"] as? [JSON])?.first(where: {
                  $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" &&
                  $0["alg"] as? String == "RS256" && $0["use"] as? String == "sig"
              }), SecKeyVerifySignature(try rsaKey(key), .rsaSignatureMessagePKCS1v15SHA256,
                    Data((parts[0] + "." + parts[1]).utf8) as CFData, try decode(parts[2]) as CFData, nil),
              let claims = try JSONSerialization.jsonObject(with: decode(parts[1])) as? JSON,
              claims["iss"] as? String == issuer, claims["nonce"] as? String == nonce,
              claims["aud"] as? String == audience || claims["aud"] as? [String] == [audience],
              let expiry = claims["exp"] as? Double, expiry > Date().timeIntervalSince1970,
              let subject = claims["sub"] as? String, !subject.isEmpty else { throw loginError }
        return subject
    }
}

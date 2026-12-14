import CryptoKit
import Foundation

enum ProviderCredentialFingerprint {
    static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func endpointFingerprint(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return "url:\(sha256(url.absoluteString))"
        }

        let userPart = components.percentEncodedUser
        let passwordPart = components.percentEncodedPassword
        let queryPart = components.percentEncodedQuery
        let fragmentPart = components.percentEncodedFragment

        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil

        let safeBase = components.string ?? ""
        var segments = [safeBase]
        if userPart != nil || passwordPart != nil {
            let userDigest = userPart.map { "u:\(sha256($0))" } ?? "u:none"
            let passwordDigest = passwordPart.map { "p:\(sha256($0))" } ?? "p:none"
            segments.append("userinfo:\(sha256("\(userDigest)|\(passwordDigest)"))")
        }
        if let queryPart {
            segments.append("query:\(sha256(queryPart))")
        }
        if let fragmentPart {
            segments.append("fragment:\(sha256(fragmentPart))")
        }
        return segments.joined(separator: ";")
    }

    static func apiKeyFingerprint(_ apiKey: String?) -> String {
        guard let apiKey, !apiKey.isEmpty else {
            return "api-key:none"
        }
        return "api-key:\(sha256(apiKey))"
    }

    static func headersFingerprint(_ headers: [String: String]) -> String {
        guard !headers.isEmpty else {
            return "headers:none"
        }
        let canonical = headers
            .sorted { lhs, rhs in
                let lhsLower = lhs.key.lowercased()
                let rhsLower = rhs.key.lowercased()
                if lhsLower != rhsLower {
                    return lhsLower < rhsLower
                }
                return lhs.key < rhs.key
            }
            .map { "\(sha256($0.key)):\(sha256($0.value))" }
            .joined(separator: ",")
        return "headers:\(sha256(canonical))"
    }
}

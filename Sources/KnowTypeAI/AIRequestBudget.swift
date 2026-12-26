import CryptoKit
import Foundation
import KnowTypeCore
import KnowTypeProviders

public enum AIRequestBudget {
    public static var recommendationLogicalPayload: Int { ProviderRequestBudget.recommendationLogicalPayload }
    public static var recommendationHTTPBody: Int { ProviderRequestBudget.recommendationHTTPBody }
    public static var digestEvents: Int { ProviderRequestBudget.digestEvents }
    public static var digestEnvironmentProjection: Int { ProviderRequestBudget.digestEnvironmentProjection }
    public static var digestLogicalPayload: Int { ProviderRequestBudget.digestLogicalPayload }
    public static var digestHTTPBody: Int { ProviderRequestBudget.digestHTTPBody }
    public static var generated: Int { ProviderRequestBudget.generated }
    public static var userNotes: Int { ProviderRequestBudget.userNotes }
    public static var correction: Int { ProviderRequestBudget.correction }
    public static var lexical: Int { ProviderRequestBudget.lexical }
    public static var feedback: Int { ProviderRequestBudget.feedback }
    public static var rawInput: Int { ProviderRequestBudget.rawInput }
    public static var preedit: Int { ProviderRequestBudget.preedit }
    public static var lockedPrefix: Int { ProviderRequestBudget.lockedPrefix }
    public static var precedingContext: Int { ProviderRequestBudget.precedingContext }

    public static func fingerprint(for request: LLMRequest) throws -> String {
        let data = try ProviderRequestBudget.encodedPayload(for: request)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func truncatedToUTF8Bytes(
        _ text: String,
        maxBytes: Int,
        ellipsis: String = "..."
    ) -> String {
        guard maxBytes > 0 else { return "" }
        if text.utf8.count <= maxBytes {
            return text
        }
        let ellipsisBytes = ellipsis.utf8.count
        if ellipsisBytes > 0, maxBytes > ellipsisBytes {
            let contentLimit = maxBytes - ellipsisBytes
            var result = ""
            var usedBytes = 0
            for character in text {
                let charBytes = character.utf8.count
                guard usedBytes + charBytes <= contentLimit else {
                    break
                }
                result.append(character)
                usedBytes += charBytes
            }
            if !result.isEmpty {
                return result + ellipsis
            }
        }
        var fallback = ""
        var usedBytes = 0
        for character in text {
            let charBytes = character.utf8.count
            guard usedBytes + charBytes <= maxBytes else {
                break
            }
            fallback.append(character)
            usedBytes += charBytes
        }
        return fallback
    }
}

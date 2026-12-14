import CryptoKit
import Foundation
import KnowTypeCore
import KnowTypeProviders

public enum AIRequestBudget {
    public static let recommendationLogicalPayload = 32 * 1_024
    public static let recommendationHTTPBody = 64 * 1_024
    public static let digestEvents = 48 * 1_024
    public static let digestEnvironmentProjection = 8 * 1_024
    public static let digestLogicalPayload = 64 * 1_024
    public static let digestHTTPBody = 96 * 1_024
    public static let generated = 4 * 1_024
    public static let userNotes = 4 * 1_024
    public static let correction = 4 * 1_024
    public static let lexical = 6 * 1_024
    public static let feedback = 4 * 1_024
    public static let rawInput = 4 * 1_024
    public static let lockedPrefix = 4 * 1_024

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

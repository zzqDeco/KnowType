import Foundation
import KnowTypeCore

enum StructuredOutputMode: Equatable, Sendable {
    case jsonSchema
    case jsonObject
    case promptOnly
}

enum LLMOutputContract {
    static func maxOutputTokens(for request: LLMRequest) -> Int {
        let candidateCount = max(1, request.maxCandidates)
        switch request.task {
        case .contextDigest:
            return 4_096
        case .correction:
            return min(1_536, max(512, 384 + candidateCount * 128))
        case .continuation:
            let computed: Int
            switch request.lengthLevel ?? .medium {
            case .short:
                computed = 256 + candidateCount * 96
            case .medium:
                computed = 384 + candidateCount * 192
            case .long:
                computed = 640 + candidateCount * 384
            }
            return min(2_048, max(352, computed))
        }
    }

    static func schemaName(for task: LLMTask) -> String {
        switch task {
        case .contextDigest:
            return "knowtype_context_digest_response"
        case .correction:
            return "knowtype_correction_response"
        case .continuation:
            return "knowtype_continuation_response"
        }
    }

    static func schemaDescription(for task: LLMTask) -> String {
        switch task {
        case .contextDigest:
            return "A local KnowType context digest markdown document."
        case .continuation:
            return "KnowType continuation candidates. With a locked prefix, text is suffix-only; without one, text is a full commit-ready recommendation informed by raw input and context."
        case .correction:
            return "KnowType correction candidates."
        }
    }

    static func jsonSchema(for task: LLMTask) -> [String: Any] {
        switch task {
        case .contextDigest:
            return [
                "type": "object",
                "additionalProperties": false,
                "properties": [
                    "markdown": [
                        "type": "string",
                        "description": "Exactly one markdown candidate for the ENV.md generated section, without document title, markers, or User Notes."
                    ]
                ],
                "required": ["markdown"]
            ]
        case .continuation:
            return [
                "type": "object",
                "additionalProperties": false,
                "properties": [
                    "candidates": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "additionalProperties": false,
                            "properties": [
                                "text": [
                                    "type": "string",
                                    "description": "If lockedPrefix is present, only the suffix after lockedPrefix. If lockedPrefix is absent, a full commit-ready recommendation informed by rawInput and context."
                                ],
                                "confidence": [
                                    "type": "number",
                                    "description": "A confidence score between 0 and 1."
                                ],
                                "reason": [
                                    "type": "string",
                                    "description": "A short reason for diagnostics."
                                ]
                            ],
                            "required": ["text", "confidence", "reason"]
                        ]
                    ]
                ],
                "required": ["candidates"]
            ]
        case .correction:
            return [
                "type": "object",
                "additionalProperties": false,
                "properties": [
                    "candidates": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "additionalProperties": false,
                            "properties": [
                                "text": [
                                    "type": "string",
                                    "description": "Candidate text."
                                ],
                                "confidence": [
                                    "type": "number",
                                    "description": "A confidence score between 0 and 1."
                                ],
                                "reason": [
                                    "type": "string",
                                    "description": "A short reason for diagnostics."
                                ]
                            ],
                            "required": ["text", "confidence", "reason"]
                        ]
                    ]
                ],
                "required": ["candidates"]
            ]
        }
    }

    static func openAIChatResponseFormat(for task: LLMTask) -> [String: Any] {
        [
            "type": "json_schema",
            "json_schema": [
                "name": schemaName(for: task),
                "description": schemaDescription(for: task),
                "strict": true,
                "schema": jsonSchema(for: task)
            ]
        ]
    }

    static func openAIResponsesTextFormat(for task: LLMTask) -> [String: Any] {
        [
            "type": "json_schema",
            "name": schemaName(for: task),
            "description": schemaDescription(for: task),
            "strict": true,
            "schema": jsonSchema(for: task)
        ]
    }

    static func geminiResponseSchema(for task: LLMTask) -> [String: Any] {
        strippingAdditionalProperties(jsonSchema(for: task)) as? [String: Any] ?? [:]
    }

    static func anthropicOutputConfig(for task: LLMTask) -> [String: Any] {
        [
            "format": [
                "type": "json_schema",
                "schema": jsonSchema(for: task)
            ]
        ]
    }

    static func legacyJSONModeResponseFormat() -> [String: Any] {
        ["type": "json_object"]
    }

    private static func strippingAdditionalProperties(_ value: Any) -> Any {
        if let dictionary = value as? [String: Any] {
            var sanitized: [String: Any] = [:]
            sanitized.reserveCapacity(dictionary.count)
            for (key, nested) in dictionary where key != "additionalProperties" {
                sanitized[key] = strippingAdditionalProperties(nested)
            }
            return sanitized
        }
        if let array = value as? [Any] {
            return array.map(strippingAdditionalProperties)
        }
        return value
    }
}

actor StructuredOutputCapabilityCache {
    static let shared = StructuredOutputCapabilityCache()

    private var unsupportedKeys: [String: StructuredOutputMode] = [:]

    func fallbackMode(for key: String) -> StructuredOutputMode? {
        unsupportedKeys[key]
    }

    func markUnsupported(_ key: String, mode: StructuredOutputMode) {
        unsupportedKeys[key] = mode
    }

    func reset() {
        unsupportedKeys.removeAll()
    }
}

public enum ProviderRuntimeCapabilityState {
    public static func reset() async {
        await StructuredOutputCapabilityCache.shared.reset()
        await ThinkingDisableCapabilityCache.shared.reset()
        await TemperatureCapabilityCache.shared.reset()
    }
}

enum AnthropicSamplingPolicy {
    static func shouldSendLowTemperatureByDefault(for baseURL: URL) -> Bool {
        guard let host = baseURL.host(percentEncoded: false)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased(),
              !host.isEmpty else {
            return false
        }
        return host != "anthropic.com" && !host.hasSuffix(".anthropic.com")
    }
}

actor TemperatureCapabilityCache {
    static let shared = TemperatureCapabilityCache()

    private var unsupportedKeys: Set<String> = []

    func isUnsupported(for key: String) -> Bool {
        unsupportedKeys.contains(key)
    }

    func markUnsupported(_ key: String) {
        unsupportedKeys.insert(key)
    }

    func reset() {
        unsupportedKeys.removeAll()
    }
}

enum TemperatureFallback {
    static let unsupportedDiagnostic = "temperature_unsupported"
    static let unsupportedCachedDiagnostic = "temperature_unsupported_cached"

    static func isTemperatureUnsupported(_ error: Error) -> Bool {
        guard case .httpStatus(let status, let body) = error as? ProviderError,
              status == 400 || status == 422 else {
            return false
        }
        let lowercased = body.lowercased()
        guard lowercased.contains("temperature") else {
            return false
        }
        return StructuredOutputFallback.hasCapabilityFailureMarker(lowercased)
            || (lowercased.contains("only") && lowercased.contains("allowed"))
    }
}

enum ProviderThinkingPolicy {
    static func shouldDisableThinkingByDefault(for baseURL: URL) -> Bool {
        guard let host = baseURL.host(percentEncoded: false)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased(),
              !host.isEmpty else {
            return false
        }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.first == "ark" else {
            return false
        }
        return host.hasSuffix(".volces.com")
            || host.hasSuffix(".volcengine.com")
            || host.hasSuffix(".bytepluses.com")
    }

    static var disabledPayload: [String: Any] {
        ["type": "disabled"]
    }
}

actor ThinkingDisableCapabilityCache {
    static let shared = ThinkingDisableCapabilityCache()

    private var unsupportedKeys: Set<String> = []

    func isUnsupported(for key: String) -> Bool {
        unsupportedKeys.contains(key)
    }

    func markUnsupported(_ key: String) {
        unsupportedKeys.insert(key)
    }

    func reset() {
        unsupportedKeys.removeAll()
    }
}

enum ThinkingDisableFallback {
    static let unsupportedDiagnostic = "thinking_disable_unsupported"
    static let unsupportedCachedDiagnostic = "thinking_disable_unsupported_cached"

    static func isThinkingDisableUnsupported(_ error: Error) -> Bool {
        guard case .httpStatus(let status, let body) = error as? ProviderError,
              status == 400 || status == 422 else {
            return false
        }
        let lowercased = body.lowercased()
        guard lowercased.contains("thinking") else {
            return false
        }
        return StructuredOutputFallback.hasCapabilityFailureMarker(lowercased)
    }
}

struct ProviderCapabilityAttempt: Sendable {
    let outputMode: StructuredOutputMode
    let disableThinking: Bool
    let includeAnthropicLowTemperature: Bool
    let diagnostics: [String]
}

enum ProviderCapabilityFallbackExecutor {
    static func execute(
        providerName: String,
        configuration: ProviderConfiguration,
        model: String,
        onUnhandledError: (@Sendable (Error) async -> Void)? = nil,
        operation: (ProviderCapabilityAttempt) async throws -> LLMResponse
    ) async throws -> LLMResponse {
        let cacheKey = StructuredOutputFallback.capabilityKey(
            providerName: providerName,
            configuration: configuration,
            model: model
        )
        var outputMode = await StructuredOutputCapabilityCache.shared.fallbackMode(for: cacheKey) ?? .jsonSchema
        let defaultDisableThinking = ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: configuration.baseURL
        )
        let thinkingDisableCachedUnsupported: Bool
        if defaultDisableThinking {
            thinkingDisableCachedUnsupported = await ThinkingDisableCapabilityCache.shared.isUnsupported(
                for: cacheKey
            )
        } else {
            thinkingDisableCachedUnsupported = false
        }
        var disableThinking = defaultDisableThinking && !thinkingDisableCachedUnsupported

        let defaultAnthropicLowTemperature = providerName == "anthropic_messages"
            && AnthropicSamplingPolicy.shouldSendLowTemperatureByDefault(for: configuration.baseURL)
        let temperatureCachedUnsupported: Bool
        if defaultAnthropicLowTemperature {
            temperatureCachedUnsupported = await TemperatureCapabilityCache.shared.isUnsupported(
                for: cacheKey
            )
        } else {
            temperatureCachedUnsupported = false
        }
        var includeAnthropicLowTemperature = defaultAnthropicLowTemperature && !temperatureCachedUnsupported

        var structuredDiagnostic: String? = outputMode == .jsonSchema
            ? nil
            : StructuredOutputFallback.unsupportedCachedDiagnostic
        var thinkingDiagnostic: String? = thinkingDisableCachedUnsupported
            ? ThinkingDisableFallback.unsupportedCachedDiagnostic
            : nil
        var temperatureDiagnostic: String? = temperatureCachedUnsupported
            ? TemperatureFallback.unsupportedCachedDiagnostic
            : nil

        while true {
            let diagnostics = [structuredDiagnostic, thinkingDiagnostic, temperatureDiagnostic].compactMap { $0 }
            let attempt = ProviderCapabilityAttempt(
                outputMode: outputMode,
                disableThinking: disableThinking,
                includeAnthropicLowTemperature: includeAnthropicLowTemperature,
                diagnostics: diagnostics
            )
            do {
                return try await operation(attempt)
            } catch {
                if disableThinking && ThinkingDisableFallback.isThinkingDisableUnsupported(error) {
                    await ThinkingDisableCapabilityCache.shared.markUnsupported(cacheKey)
                    disableThinking = false
                    thinkingDiagnostic = ThinkingDisableFallback.unsupportedDiagnostic
                    continue
                }
                if includeAnthropicLowTemperature && TemperatureFallback.isTemperatureUnsupported(error) {
                    await TemperatureCapabilityCache.shared.markUnsupported(cacheKey)
                    includeAnthropicLowTemperature = false
                    temperatureDiagnostic = TemperatureFallback.unsupportedDiagnostic
                    continue
                }
                if let nextMode = StructuredOutputFallback.nextFallbackMode(
                    after: outputMode,
                    from: error,
                    providerName: providerName
                ) {
                    await StructuredOutputCapabilityCache.shared.markUnsupported(cacheKey, mode: nextMode)
                    outputMode = nextMode
                    structuredDiagnostic = StructuredOutputFallback.unsupportedDiagnostic
                    continue
                }
                await onUnhandledError?(error)
                throw error
            }
        }
    }
}

enum StructuredOutputFallback {
    typealias Mode = StructuredOutputMode

    static let unsupportedDiagnostic = "structured_schema_unsupported"
    static let unsupportedCachedDiagnostic = "structured_schema_unsupported_cached"

    static func capabilityKey(
        providerName: String,
        configuration: ProviderConfiguration,
        model: String
    ) -> String {
        [
            providerName,
            ProviderCredentialFingerprint.endpointFingerprint(configuration.baseURL),
            model,
            ProviderCredentialFingerprint.apiKeyFingerprint(configuration.apiKey),
            ProviderCredentialFingerprint.headersFingerprint(configuration.headers)
        ]
        .joined(separator: "|")
    }

    static func isStructuredSchemaUnsupported(_ error: Error, providerName: String) -> Bool {
        fallbackMode(for: error, providerName: providerName) != nil
    }

    static func fallbackMode(for error: Error, providerName: String) -> StructuredOutputMode? {
        nextFallbackMode(after: .jsonSchema, from: error, providerName: providerName)
    }

    static func nextFallbackMode(
        after currentMode: StructuredOutputMode,
        from error: Error,
        providerName: String
    ) -> StructuredOutputMode? {
        guard currentMode != .promptOnly else {
            return nil
        }
        guard case .httpStatus(let status, let body) = error as? ProviderError,
              status == 400 || status == 422 else {
            return nil
        }
        let lowercased = body.lowercased()
        guard hasStructuredOutputMarker(lowercased, providerName: providerName),
              hasCapabilityFailureMarker(lowercased) else {
            return nil
        }
        switch currentMode {
        case .promptOnly:
            return nil
        case .jsonObject:
            return .promptOnly
        case .jsonSchema:
            if providerName == "anthropic_messages" {
                return .promptOnly
            }
            return hasPromptOnlyFallbackMarker(lowercased, providerName: providerName)
                ? .promptOnly
                : .jsonObject
        }
    }

    private static func hasStructuredOutputMarker(
        _ lowercased: String,
        providerName: String
    ) -> Bool {
        if lowercased.contains("json_schema")
            || lowercased.contains("json_object")
            || lowercased.contains("response_format")
            || lowercased.contains("responseformat")
            || lowercased.contains("response_schema")
            || lowercased.contains("responseschema")
            || lowercased.contains("response_mime_type")
            || lowercased.contains("responsemimetype")
            || lowercased.contains("additionalproperties")
            || lowercased.contains("output_config")
            || lowercased.contains("outputconfig") {
            return true
        }
        if providerName == "openai_responses" {
            return lowercased.contains("text.format")
                || lowercased.contains("'text'")
                || lowercased.contains("\"text\"")
        }
        return false
    }

    static func hasCapabilityFailureMarker(_ lowercased: String) -> Bool {
        lowercased.contains("unsupported")
            || lowercased.contains("not supported")
            || lowercased.contains("unknown field")
            || lowercased.contains("unknown name")
            || lowercased.contains("cannot find field")
            || lowercased.contains("unknown parameter")
            || lowercased.contains("unrecognized field")
            || lowercased.contains("unrecognized request argument")
            || lowercased.contains("invalid parameter")
            || lowercased.contains("invalid_parameter")
            || lowercased.contains("invalidparameter")
            || lowercased.contains("unexpected field")
            || lowercased.contains("extra inputs are not permitted")
            || lowercased.contains("extra_forbidden")
    }

    private static func hasPromptOnlyFallbackMarker(
        _ lowercased: String,
        providerName: String
    ) -> Bool {
        guard providerName == "openai_responses" else {
            return false
        }
        return (
            lowercased.contains("'text'")
                || lowercased.contains("\"text\"")
                || lowercased.contains("text.format")
        )
            && !lowercased.contains("json_schema")
            && !lowercased.contains("json_object")
            && !lowercased.contains("response_format")
            && !lowercased.contains("responseformat")
            && !lowercased.contains("response_schema")
            && !lowercased.contains("responseschema")
    }
}

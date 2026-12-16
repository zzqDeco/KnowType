import Foundation
import KnowTypeCore

public struct OpenAIChatProvider: LLMProvider {
    public let providerName = "openai_chat"
    private let configuration: ProviderConfiguration
    private let httpClient: any HTTPClient
    private let modelDiscovery: any ProviderModelDiscovering

    public init(
        configuration: ProviderConfiguration,
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        modelDiscovery: (any ProviderModelDiscovering)? = nil
    ) {
        self.configuration = configuration
        self.httpClient = httpClient
        self.modelDiscovery = modelDiscovery ?? OpenAICompatibleModelDiscovery(httpClient: httpClient)
    }

    public func complete(_ request: LLMRequest) async throws -> LLMResponse {
        _ = try ProviderRequestBudget.encodedPayload(for: request)
        let model = try await modelDiscovery.resolvedModel(for: configuration)
        let cacheKey = StructuredOutputFallback.capabilityKey(
            providerName: providerName,
            configuration: configuration,
            model: model
        )
        var outputMode = await StructuredOutputCapabilityCache.shared.fallbackMode(for: cacheKey) ?? .jsonSchema
        let defaultDisableThinking = ProviderThinkingPolicy.shouldDisableThinkingByDefault(for: configuration.baseURL)
        let thinkingDisableCachedUnsupported: Bool
        if defaultDisableThinking {
            thinkingDisableCachedUnsupported = await ThinkingDisableCapabilityCache.shared.isUnsupported(for: cacheKey)
        } else {
            thinkingDisableCachedUnsupported = false
        }
        var disableThinking = defaultDisableThinking && !thinkingDisableCachedUnsupported
        var structuredDiagnostic: String? = outputMode == .jsonSchema
            ? nil
            : StructuredOutputFallback.unsupportedCachedDiagnostic
        var thinkingDiagnostic: String? = thinkingDisableCachedUnsupported
            ? ThinkingDisableFallback.unsupportedCachedDiagnostic
            : nil

        while true {
            let diagnostics = [structuredDiagnostic, thinkingDiagnostic].compactMap { $0 }
            do {
                return try await complete(
                    request,
                    model: model,
                    outputMode: outputMode,
                    disableThinking: disableThinking,
                    diagnostics: diagnostics
                )
            } catch {
                if disableThinking && ThinkingDisableFallback.isThinkingDisableUnsupported(error) {
                    await ThinkingDisableCapabilityCache.shared.markUnsupported(cacheKey)
                    disableThinking = false
                    thinkingDiagnostic = ThinkingDisableFallback.unsupportedDiagnostic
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
                if OpenAICompatibleModelDiscovery.shouldInvalidateDiscoveredModel(for: error) {
                    await modelDiscovery.invalidateCachedModel(for: configuration)
                }
                throw error
            }
        }
    }

    private func complete(
        _ request: LLMRequest,
        model: String,
        outputMode: StructuredOutputMode,
        disableThinking: Bool,
        diagnostics: [String] = []
    ) async throws -> LLMResponse {
        var urlRequest = URLRequest(url: try configuration.endpoint(path: "/v1/chat/completions"))
        applyCommonHeaders(&urlRequest, configuration: configuration)
        if let apiKey = configuration.apiKey, !apiKey.isEmpty {
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let userPayload = try PromptBuilder.userPayload(for: request)

        var body: [String: Any] = [
            "model": model,
            "stream": false,
            "temperature": 0.2,
            "max_tokens": LLMOutputContract.maxOutputTokens(for: request),
            "messages": [
                ["role": "system", "content": PromptBuilder.systemPrompt(for: request.task)],
                ["role": "user", "content": userPayload]
            ]
        ]
        if disableThinking {
            body["thinking"] = ProviderThinkingPolicy.disabledPayload
        }
        switch outputMode {
        case .jsonSchema:
            body["response_format"] = LLMOutputContract.openAIChatResponseFormat(for: request.task)
        case .jsonObject:
            body["response_format"] = LLMOutputContract.legacyJSONModeResponseFormat()
        case .promptOnly:
            break
        }
        urlRequest.httpBody = try jsonData(body, task: request.task)

        let (data, response) = try await httpClient.data(for: urlRequest)
        try validateHTTPResponse(response, data: data)
        let raw = try decodeJSONObject(from: data)
        guard let content = ResponseNormalizer.string(at: ["choices", "0", "message", "content"], in: raw) else {
            throw ProviderError.invalidResponse("missing choices[0].message.content")
        }
        return try StructuredResponseNormalizer.normalizeText(
            content,
            task: request.task,
            diagnostics: diagnostics
        )
    }
}

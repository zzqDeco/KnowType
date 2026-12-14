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
        var diagnostics: [String] = outputMode == .jsonSchema
            ? []
            : [StructuredOutputFallback.unsupportedCachedDiagnostic]

        while true {
            do {
                return try await complete(
                    request,
                    model: model,
                    outputMode: outputMode,
                    diagnostics: diagnostics
                )
            } catch {
                if let nextMode = StructuredOutputFallback.nextFallbackMode(
                    after: outputMode,
                    from: error,
                    providerName: providerName
                ) {
                    await StructuredOutputCapabilityCache.shared.markUnsupported(cacheKey, mode: nextMode)
                    outputMode = nextMode
                    diagnostics = [StructuredOutputFallback.unsupportedDiagnostic]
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

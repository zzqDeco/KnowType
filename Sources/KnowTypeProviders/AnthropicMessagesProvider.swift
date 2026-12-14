import Foundation
import KnowTypeCore

public struct AnthropicMessagesProvider: LLMProvider {
    public let providerName = "anthropic_messages"
    private let configuration: ProviderConfiguration
    private let httpClient: any HTTPClient

    public init(configuration: ProviderConfiguration, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.configuration = configuration
        self.httpClient = httpClient
    }

    public func complete(_ request: LLMRequest) async throws -> LLMResponse {
        let cacheKey = StructuredOutputFallback.capabilityKey(
            providerName: providerName,
            configuration: configuration,
            model: configuration.model
        )
        if await StructuredOutputCapabilityCache.shared.fallbackMode(for: cacheKey) != nil {
            return try await complete(
                request,
                structuredOutput: false,
                diagnostics: [StructuredOutputFallback.unsupportedCachedDiagnostic]
            )
        }

        do {
            return try await complete(request, structuredOutput: true)
        } catch {
            guard let fallbackMode = StructuredOutputFallback.nextFallbackMode(
                after: .jsonSchema,
                from: error,
                providerName: providerName
            ) else {
                throw error
            }
            await StructuredOutputCapabilityCache.shared.markUnsupported(cacheKey, mode: fallbackMode)
            return try await complete(
                request,
                structuredOutput: false,
                diagnostics: [StructuredOutputFallback.unsupportedDiagnostic]
            )
        }
    }

    private func complete(
        _ request: LLMRequest,
        structuredOutput: Bool,
        diagnostics: [String] = []
    ) async throws -> LLMResponse {
        let urlRequest = try makeRequest(for: request, structuredOutput: structuredOutput)

        let (data, response) = try await httpClient.data(for: urlRequest)
        try validateHTTPResponse(response, data: data)
        let raw = try decodeJSONObject(from: data)
        let content = try Self.extractResponseText(from: raw)
        return try StructuredResponseNormalizer.normalizeText(
            content,
            task: request.task,
            diagnostics: diagnostics
        )
    }

    private func makeRequest(
        for request: LLMRequest,
        structuredOutput: Bool
    ) throws -> URLRequest {
        var urlRequest = URLRequest(url: try configuration.endpoint(path: "/v1/messages"))
        applyCommonHeaders(&urlRequest, configuration: configuration)
        if let apiKey = configuration.apiKey, !apiKey.isEmpty {
            urlRequest.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        }
        if urlRequest.value(forHTTPHeaderField: "anthropic-version") == nil {
            urlRequest.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        let userPayload = try PromptBuilder.userPayload(for: request)

        var body: [String: Any] = [
            "model": configuration.model,
            "system": PromptBuilder.systemPrompt(for: request.task),
            "max_tokens": LLMOutputContract.maxOutputTokens(for: request),
            "messages": [
                ["role": "user", "content": userPayload]
            ]
        ]
        if structuredOutput {
            body["output_config"] = LLMOutputContract.anthropicOutputConfig(for: request.task)
        }
        urlRequest.httpBody = try jsonData(body, task: request.task)
        return urlRequest
    }

    private static func extractResponseText(from raw: Any) throws -> String {
        guard let root = raw as? [String: Any],
              let blocks = root["content"] as? [Any] else {
            throw ProviderError.invalidResponse("missing content array")
        }

        var textParts: [String] = []
        for rawBlock in blocks {
            guard let block = rawBlock as? [String: Any],
                  block["type"] as? String == "text" else {
                continue
            }
            if let text = block["text"] as? String {
                textParts.append(text)
            }
        }
        guard !textParts.isEmpty else {
            throw ProviderError.invalidResponse("missing text content block")
        }
        return textParts.joined()
    }
}

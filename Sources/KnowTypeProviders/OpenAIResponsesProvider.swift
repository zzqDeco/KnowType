import Foundation
import KnowTypeCore

public struct OpenAIResponsesProvider: LLMProvider {
    public let providerName = "openai_responses"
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
        var urlRequest = URLRequest(url: try configuration.endpoint(path: "/v1/responses"))
        applyCommonHeaders(&urlRequest, configuration: configuration)
        if let apiKey = configuration.apiKey, !apiKey.isEmpty {
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let userPayload = try PromptBuilder.userPayload(for: request)
        var body: [String: Any] = [
            "model": model,
            "instructions": PromptBuilder.systemPrompt(for: request.task),
            "input": userPayload,
            "temperature": 0.2,
            "max_output_tokens": LLMOutputContract.maxOutputTokens(for: request)
        ]
        if disableThinking {
            body["thinking"] = ProviderThinkingPolicy.disabledPayload
        }
        switch outputMode {
        case .jsonSchema:
            body["text"] = [
                "format": LLMOutputContract.openAIResponsesTextFormat(for: request.task)
            ]
        case .jsonObject:
            body["text"] = [
                "format": LLMOutputContract.legacyJSONModeResponseFormat()
            ]
        case .promptOnly:
            break
        }
        urlRequest.httpBody = try jsonData(body, task: request.task)

        let (data, response) = try await httpClient.data(for: urlRequest)
        try validateHTTPResponse(response, data: data)
        let raw = try decodeJSONObject(from: data)
        let outputText = try extractCompletedOutputText(from: raw)
        return try StructuredResponseNormalizer.normalizeText(
            outputText,
            task: request.task,
            diagnostics: diagnostics
        )
    }

    private func extractCompletedOutputText(from raw: Any) throws -> String {
        guard let response = raw as? [String: Any] else {
            throw ProviderError.invalidResponse("response is not an object")
        }

        if let status = response["status"] as? String, status != "completed" {
            if status == "incomplete" {
                let reason = ResponseNormalizer.string(
                    at: ["incomplete_details", "reason"],
                    in: response
                )
                let suffix = reason.map { ": \($0)" } ?? ""
                throw ProviderError.invalidResponse("response incomplete\(suffix)")
            }
            throw ProviderError.invalidResponse("response status is \(status)")
        }
        if let incompleteDetails = response["incomplete_details"],
           !(incompleteDetails is NSNull) {
            throw ProviderError.invalidResponse("response incomplete")
        }

        if let rawOutput = response["output"], !(rawOutput is NSNull) {
            guard let output = rawOutput as? [Any] else {
                throw ProviderError.invalidResponse("output is not an array")
            }

            var textParts: [String] = []
            for rawItem in output {
                guard let item = rawItem as? [String: Any],
                      item["type"] as? String == "message" else {
                    continue
                }
                if let status = item["status"] as? String, status != "completed" {
                    throw ProviderError.invalidResponse("output message status is \(status)")
                }
                guard let content = item["content"] as? [Any] else {
                    throw ProviderError.invalidResponse("message content is not an array")
                }
                for rawContentItem in content {
                    guard let contentItem = rawContentItem as? [String: Any],
                          let type = contentItem["type"] as? String else {
                        throw ProviderError.invalidResponse("message content item is invalid")
                    }
                    if type == "refusal" {
                        throw ProviderError.invalidResponse("response contained a refusal")
                    }
                    guard type == "output_text" else {
                        continue
                    }
                    guard let text = contentItem["text"] as? String else {
                        throw ProviderError.invalidResponse("output_text item is missing text")
                    }
                    textParts.append(text)
                }
            }

            guard !textParts.isEmpty else {
                throw ProviderError.invalidResponse("missing output message text")
            }
            return textParts.joined()
        }

        // Some compatible proxies expose the SDK convenience field directly.
        if let outputText = response["output_text"] as? String {
            return outputText
        }
        throw ProviderError.invalidResponse("missing output message text")
    }
}

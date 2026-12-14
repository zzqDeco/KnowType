import Foundation
import KnowTypeCore

public struct GeminiNativeProvider: LLMProvider {
    public let providerName = "gemini_native"
    private let configuration: ProviderConfiguration
    private let httpClient: any HTTPClient

    private static let allowedModelSegmentCharacters = CharacterSet.urlPathAllowed
        .subtracting(CharacterSet(charactersIn: "/?:@#%"))

    public init(configuration: ProviderConfiguration, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.configuration = configuration
        self.httpClient = httpClient
    }

    public func complete(_ request: LLMRequest) async throws -> LLMResponse {
        let sanitizedModel = try Self.sanitizedModelIdentifier(configuration.model)
        let cacheKey = StructuredOutputFallback.capabilityKey(
            providerName: providerName,
            configuration: configuration,
            model: sanitizedModel
        )
        if await StructuredOutputCapabilityCache.shared.fallbackMode(for: cacheKey) != nil {
            return try await complete(
                request,
                sanitizedModel: sanitizedModel,
                structuredOutput: false,
                diagnostics: [StructuredOutputFallback.unsupportedCachedDiagnostic]
            )
        }

        do {
            return try await complete(
                request,
                sanitizedModel: sanitizedModel,
                structuredOutput: true
            )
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
                sanitizedModel: sanitizedModel,
                structuredOutput: false,
                diagnostics: [StructuredOutputFallback.unsupportedDiagnostic]
            )
        }
    }

    private func complete(
        _ request: LLMRequest,
        sanitizedModel: String,
        structuredOutput: Bool,
        diagnostics: [String] = []
    ) async throws -> LLMResponse {
        let endpointURL = try configuration.endpoint(
            path: "/v1beta/models/\(sanitizedModel):generateContent"
        )
        var urlRequest = URLRequest(url: endpointURL)
        applyCommonHeaders(&urlRequest, configuration: configuration)
        if let apiKey = configuration.apiKey, !apiKey.isEmpty {
            urlRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        }

        let userPayload = try PromptBuilder.userPayload(for: request)
        var generationConfig: [String: Any] = [
            "temperature": 0.2,
            "maxOutputTokens": LLMOutputContract.maxOutputTokens(for: request),
            "responseMimeType": "application/json"
        ]
        if structuredOutput {
            generationConfig["responseSchema"] = LLMOutputContract.geminiResponseSchema(for: request.task)
        }
        urlRequest.httpBody = try jsonData([
            "systemInstruction": [
                "parts": [
                    ["text": PromptBuilder.systemPrompt(for: request.task)]
                ]
            ],
            "generationConfig": generationConfig,
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": userPayload]]
                ]
            ]
        ], task: request.task)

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

    static func sanitizedModelIdentifier(_ rawModel: String) throws -> String {
        var normalized = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("models/") {
            normalized.removeFirst("models/".count)
            normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !normalized.isEmpty,
              normalized != ".",
              normalized != ".." else {
            throw ProviderError.invalidResponse("invalid Gemini model identifier")
        }
        let segments = normalized.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.allSatisfy({ $0 != "." && $0 != ".." }) else {
            throw ProviderError.invalidResponse("invalid Gemini model identifier")
        }
        guard let encoded = normalized.addingPercentEncoding(withAllowedCharacters: allowedModelSegmentCharacters),
              !encoded.isEmpty else {
            throw ProviderError.invalidResponse("invalid Gemini model identifier")
        }
        return encoded
    }

    private static func extractResponseText(from raw: Any) throws -> String {
        guard let root = raw as? [String: Any],
              let candidates = root["candidates"] as? [Any],
              let firstCandidate = candidates.first as? [String: Any],
              let contentObject = firstCandidate["content"] as? [String: Any],
              let parts = contentObject["parts"] as? [Any] else {
            throw ProviderError.invalidResponse("missing candidates[0].content.parts")
        }

        var textParts: [String] = []
        for rawPart in parts {
            guard let part = rawPart as? [String: Any] else {
                continue
            }
            if let thought = part["thought"],
               JSONValueTyping.booleanValue(thought) == true {
                continue
            }
            if let text = part["text"] as? String {
                textParts.append(text)
            }
        }
        guard !textParts.isEmpty else {
            throw ProviderError.invalidResponse("missing candidates[0].content.parts text")
        }
        return textParts.joined()
    }
}

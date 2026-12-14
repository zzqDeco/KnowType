import Foundation

public protocol ProviderModelDiscovering: Sendable {
    func resolvedModel(for configuration: ProviderConfiguration) async throws -> String
    func invalidateCachedModel(for configuration: ProviderConfiguration) async
}

public extension ProviderModelDiscovering {
    func invalidateCachedModel(for configuration: ProviderConfiguration) async {}
}

public actor OpenAICompatibleModelDiscovery: ProviderModelDiscovering {
    public static let defaultCacheTTL: TimeInterval = 300

    private struct CachedModel {
        var modelID: String
        var cachedAt: Date
    }

    private let httpClient: any HTTPClient
    private let cacheTTL: TimeInterval
    private let now: @Sendable () -> Date
    private var cache: [String: CachedModel] = [:]

    public init(
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        cacheTTL: TimeInterval = OpenAICompatibleModelDiscovery.defaultCacheTTL
    ) {
        self.init(httpClient: httpClient, cacheTTL: cacheTTL, now: Date.init)
    }

    init(
        httpClient: any HTTPClient,
        cacheTTL: TimeInterval = OpenAICompatibleModelDiscovery.defaultCacheTTL,
        now: @escaping @Sendable () -> Date
    ) {
        self.httpClient = httpClient
        self.cacheTTL = cacheTTL.isFinite && cacheTTL >= 0 ? cacheTTL : Self.defaultCacheTTL
        self.now = now
    }

    public func resolvedModel(for configuration: ProviderConfiguration) async throws -> String {
        let trimmedModel = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.requiresDiscovery(trimmedModel) else {
            return trimmedModel
        }
        guard Self.allowsModelDiscovery(for: configuration.baseURL) else {
            throw ProviderError.invalidResponse("model is required for remote OpenAI-compatible providers")
        }

        let key = Self.cacheKey(for: configuration)
        let currentTime = now()
        if let cached = cache[key] {
            let elapsed = currentTime.timeIntervalSince(cached.cachedAt)
            if elapsed >= 0, elapsed < cacheTTL {
                return cached.modelID
            }
            cache.removeValue(forKey: key)
        }

        let discovered = try await discoverPreferredModelID(configuration: configuration)
        cache[key] = CachedModel(modelID: discovered, cachedAt: now())
        return discovered
    }

    public func invalidateCachedModel(for configuration: ProviderConfiguration) async {
        cache.removeValue(forKey: Self.cacheKey(for: configuration))
    }

    static func shouldInvalidateDiscoveredModel(for error: Error) -> Bool {
        guard case .httpStatus(let status, let body) = error as? ProviderError else {
            return false
        }
        if status == 404 {
            return true
        }
        guard status == 400 || status == 422 else {
            return false
        }
        let lowercased = body.lowercased()
        if lowercased.contains("model_not_found")
            || lowercased.contains("model not found")
            || lowercased.contains("unknown model")
            || lowercased.contains("no such model")
            || lowercased.contains("invalid model")
            || lowercased.contains("unsupported model")
            || lowercased.contains("model is not loaded")
            || lowercased.contains("model not loaded") {
            return true
        }
        return lowercased.contains("model")
            && (lowercased.contains("does not exist") || lowercased.contains("not loaded"))
    }

    public static func requiresDiscovery(_ model: String) -> Bool {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return true
        }

        let lowercased = trimmed.lowercased()
        return lowercased == "<model>"
            || lowercased == "<model-id>"
            || lowercased == "{{model}}"
            || lowercased == "{{model_id}}"
            || lowercased == "placeholder"
            || lowercased == "replace-me"
            || lowercased == "replace_me"
            || lowercased == "your-model-id"
            || lowercased == "your_model_id"
            || lowercased == "todo"
    }

    public static func allowsModelDiscovery(for baseURL: URL) -> Bool {
        guard let host = baseURL.host(percentEncoded: false)?.lowercased() else {
            return false
        }
        return host == "localhost"
            || host == "127.0.0.1"
            || host == "::1"
            || host.hasSuffix(".local")
    }

    private func discoverPreferredModelID(configuration: ProviderConfiguration) async throws -> String {
        var request = URLRequest(url: try configuration.endpoint(path: "/v1/models"))
        request.timeoutInterval = sanitizedTimeoutSeconds(configuration.timeoutSeconds)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (key, value) in configuration.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let apiKey = configuration.apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await httpClient.data(for: request)
        try validateHTTPResponse(response, data: data)

        let raw = try decodeJSONObject(from: data)
        guard let object = raw as? [String: Any],
              let models = object["data"] as? [[String: Any]] else {
            throw ProviderError.invalidResponse("missing models data")
        }

        let modelIDs = models.compactMap { model -> String? in
            guard let id = model["id"] as? String else {
                return nil
            }
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        guard !modelIDs.isEmpty else {
            throw ProviderError.invalidResponse("empty models data")
        }

        guard let modelID = modelIDs.first(where: Self.isLikelyCompletionModel) else {
            throw ProviderError.invalidResponse("no completion-capable models data")
        }
        return modelID
    }

    private static func isLikelyCompletionModel(_ modelID: String) -> Bool {
        let lowercased = modelID.lowercased()
        let unsupportedFragments = [
            "dall-e",
            "embedding",
            "gpt-image",
            "image",
            "moderation",
            "tts",
            "whisper"
        ]
        guard unsupportedFragments.allSatisfy({ !lowercased.contains($0) }) else {
            return false
        }

        let tokens = lowercased.split { character in
            !character.isLetter && !character.isNumber
        }
        return !tokens.contains("embed")
    }

    static func cacheKey(for configuration: ProviderConfiguration) -> String {
        ProviderCredentialFingerprint.sha256(
            [
                configuration.kind.rawValue,
                ProviderCredentialFingerprint.endpointFingerprint(configuration.baseURL),
                ProviderCredentialFingerprint.apiKeyFingerprint(configuration.apiKey),
                ProviderCredentialFingerprint.headersFingerprint(configuration.headers)
            ]
            .joined(separator: "\n")
        )
    }
}

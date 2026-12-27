import Foundation
import KnowTypeCore

public enum ProviderKind: String, Codable, Sendable, Equatable, CaseIterable {
    case openAIChat = "openai_chat"
    case openAIResponses = "openai_responses"
    case anthropicMessages = "anthropic_messages"
    case geminiNative = "gemini_native"
    case ollamaNative = "ollama_native"
    case customHTTP = "custom_http"
}

public struct ProviderRequestBudgetError: Error, Codable, Sendable, Equatable, LocalizedError {
    public var task: LLMTask
    public var component: String
    public var byteCount: Int
    public var limit: Int

    public init(task: LLMTask, component: String, byteCount: Int, limit: Int) {
        self.task = task
        self.component = component
        self.byteCount = byteCount
        self.limit = limit
    }

    public var errorDescription: String? {
        "Provider request budget exceeded for \(task.rawValue) (\(component): \(byteCount) bytes > \(limit) byte limit)"
    }
}

public struct ProviderRateLimitError: Error, Sendable, Equatable, LocalizedError {
    public var statusCode: Int
    public var retryAfterSeconds: TimeInterval?
    public var bodyByteCount: Int

    public init(statusCode: Int = 429, retryAfterSeconds: TimeInterval?, bodyByteCount: Int) {
        self.statusCode = statusCode
        self.retryAfterSeconds = retryAfterSeconds
        self.bodyByteCount = bodyByteCount
    }

    public var errorDescription: String? {
        if let retryAfterSeconds, retryAfterSeconds.isFinite, retryAfterSeconds >= 0 {
            return "Provider rate limited (HTTP \(statusCode), retry after \(Int(retryAfterSeconds.rounded(.up)))s)"
        }
        return "Provider rate limited (HTTP \(statusCode))"
    }
}

public enum ProviderRequestBudget {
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
    public static let preedit = 4 * 1_024
    public static let lockedPrefix = 4 * 1_024
    public static let precedingContext = 2 * 1_024

    public static func encodedPayload(for request: LLMRequest) throws -> Data {
        try validate(request)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(request)
        let limit = request.task == .contextDigest ? digestLogicalPayload : recommendationLogicalPayload
        guard data.count <= limit else {
            throw ProviderRequestBudgetError(task: request.task, component: "logical_payload", byteCount: data.count, limit: limit)
        }
        return data
    }

    public static func validate(_ request: LLMRequest) throws {
        if request.task != .contextDigest {
            try check(request.rawInput, component: "raw_input", limit: rawInput, task: request.task)
            try check(request.preedit, component: "preedit", limit: preedit, task: request.task)
            try check(request.lockedPrefix, component: "locked_prefix", limit: lockedPrefix, task: request.task)
            try check(request.precedingContext, component: "preceding_context", limit: precedingContext, task: request.task)
        } else {
            try check(request.rawInput, component: "digest_events", limit: digestEvents, task: request.task)
        }
        for (name, value) in request.contextDocuments {
            let limit: Int
            switch name {
            case "ENV.md": limit = digestEnvironmentProjection
            case "CORRECTION.md": limit = correction
            case "LEXICAL_PROFILE.md": limit = lexical
            case "AI_FEEDBACK.md": limit = feedback
            default: continue
            }
            try check(value, component: name, limit: limit, task: request.task)
            if name == "ENV.md" { try validateEnvironmentProjection(value, task: request.task) }
        }
    }

    public static func validateHTTPBody(_ data: Data, task: LLMTask) throws {
        let limit = task == .contextDigest ? digestHTTPBody : recommendationHTTPBody
        guard data.count <= limit else {
            throw ProviderRequestBudgetError(task: task, component: "http_body", byteCount: data.count, limit: limit)
        }
    }

    private static func check(_ value: String?, component: String, limit: Int, task: LLMTask) throws {
        guard let value else { return }
        let count = Data(value.utf8).count
        guard count <= limit else {
            throw ProviderRequestBudgetError(task: task, component: component, byteCount: count, limit: limit)
        }
    }

    private static func validateEnvironmentProjection(_ value: String, task: LLMTask) throws {
        let startMarker = "<!-- KNOWTYPE:BEGIN GENERATED -->"
        let endMarker = "<!-- KNOWTYPE:END GENERATED -->"
        let notesHeading = "## User Notes"
        if let start = value.range(of: startMarker),
           let end = value.range(of: endMarker, range: start.upperBound..<value.endIndex) {
            let body = environmentBody(
                value[start.upperBound..<end.lowerBound],
                dropLeadingSeparator: true,
                dropTrailingSeparator: true
            )
            try check(body, component: "generated", limit: generated, task: task)
        }
        if let notes = value.range(of: notesHeading) {
            let body = environmentBody(
                value[notes.upperBound...],
                dropLeadingSeparator: true,
                dropTrailingSeparator: false
            )
            try check(body, component: "user_notes", limit: userNotes, task: task)
        }
    }

    private static func environmentBody(
        _ value: Substring,
        dropLeadingSeparator: Bool,
        dropTrailingSeparator: Bool
    ) -> String {
        var body = String(value)
        if dropLeadingSeparator {
            if body.hasPrefix("\r\n") {
                body.removeFirst()
            } else if body.hasPrefix("\n") {
                body.removeFirst()
            }
        }
        if dropTrailingSeparator {
            if body.hasSuffix("\r\n") {
                body.removeLast()
            } else if body.hasSuffix("\n") {
                body.removeLast()
            }
        }
        return body
    }
}

public struct ProviderConfiguration: Codable, Sendable, Equatable {
    public var kind: ProviderKind
    public var baseURL: URL
    public var apiKey: String?
    public var model: String
    public var timeoutSeconds: TimeInterval
    public var headers: [String: String]
    public var customBodyTemplate: String?
    public var customResponsePath: String?

    public init(
        kind: ProviderKind,
        baseURL: URL,
        apiKey: String? = nil,
        model: String,
        timeoutSeconds: TimeInterval = 20,
        headers: [String: String] = [:],
        customBodyTemplate: String? = nil,
        customResponsePath: String? = nil
    ) {
        self.kind = kind
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.timeoutSeconds = timeoutSeconds
        self.headers = headers
        self.customBodyTemplate = customBodyTemplate
        self.customResponsePath = customResponsePath
    }

    func endpoint(path: String) throws -> URL {
        guard let validatedBaseURL = ProviderEndpointURLPolicy.validatedHTTPURL(baseURL.absoluteURL.absoluteString),
              var components = URLComponents(url: validatedBaseURL, resolvingAgainstBaseURL: true),
              components.scheme?.isEmpty == false,
              components.host?.isEmpty == false else {
            throw ProviderError.invalidResponse("invalid provider base URL")
        }
        var basePath = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var suffix = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard Self.isValidPercentEncodedPathFragment(suffix) else {
            throw ProviderError.invalidResponse("invalid provider endpoint path")
        }

        let baseLastSegment = basePath.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init)
        let suffixFirstSegment = suffix.split(separator: "/", omittingEmptySubsequences: false).first.map(String.init)
        if let baseLastSegment,
           let suffixFirstSegment,
           !baseLastSegment.isEmpty,
           !suffixFirstSegment.isEmpty,
           Self.shouldDeduplicatePathPrefix(
               baseLastSegment: baseLastSegment,
               suffixFirstSegment: suffixFirstSegment
           ) {
            if suffix == suffixFirstSegment {
                suffix = ""
            } else if suffix.hasPrefix("\(suffixFirstSegment)/") {
                suffix.removeFirst(suffixFirstSegment.count + 1)
            }
        }

        if !suffix.isEmpty {
            basePath = basePath.isEmpty ? suffix : "\(basePath)/\(suffix)"
        }
        components.percentEncodedPath = basePath.isEmpty ? "/" : "/\(basePath)"
        guard let url = components.url,
              ProviderEndpointURLPolicy.validatedHTTPURL(url.absoluteString) != nil else {
            throw ProviderError.invalidResponse("could not construct provider endpoint URL")
        }
        return url
    }

    private static func isValidPercentEncodedPathFragment(_ value: String) -> Bool {
        let allowed = CharacterSet.urlPathAllowed
        let scalars = Array(value.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "%" {
                guard index + 2 < scalars.count,
                      isHexDigit(scalars[index + 1]),
                      isHexDigit(scalars[index + 2]) else {
                    return false
                }
                index += 3
                continue
            }
            guard allowed.contains(scalar) else {
                return false
            }
            index += 1
        }
        return true
    }

    private static func isHexDigit(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x30...0x39, 0x41...0x46, 0x61...0x66:
            return true
        default:
            return false
        }
    }

    private static func shouldDeduplicatePathPrefix(
        baseLastSegment: String,
        suffixFirstSegment: String
    ) -> Bool {
        let normalizedBase = baseLastSegment.lowercased()
        let normalizedSuffix = suffixFirstSegment.lowercased()
        if normalizedBase == "api" && normalizedSuffix == "api" {
            return true
        }
        return isAPIVersionSegment(normalizedBase) && isAPIVersionSegment(normalizedSuffix)
    }

    static func isAPIVersionSegment(_ segment: String) -> Bool {
        let scalars = Array(segment.lowercased().unicodeScalars)
        guard scalars.count >= 2, scalars[0] == "v" else {
            return false
        }
        var index = 1
        while index < scalars.count, isASCIIDigit(scalars[index]) {
            index += 1
        }
        guard index > 1 else {
            return false
        }
        if index == scalars.count {
            return true
        }
        let remainder = String(String.UnicodeScalarView(scalars[index...]))
        if remainder.hasPrefix("alpha") {
            return remainder.dropFirst("alpha".count).unicodeScalars.allSatisfy(isASCIIDigit)
        }
        if remainder.hasPrefix("beta") {
            return remainder.dropFirst("beta".count).unicodeScalars.allSatisfy(isASCIIDigit)
        }
        return false
    }

    private static func isASCIIDigit(_ scalar: UnicodeScalar) -> Bool {
        (0x30...0x39).contains(scalar.value)
    }
}

public enum ProviderError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case invalidResponse(String)
    case httpStatus(Int, String)
    case missingAPIKey
    case invalidTemplate(String)

    public var description: String {
        switch self {
        case .invalidResponse(let message):
            return "Invalid provider response: \(message)"
        case .httpStatus(let status, let body):
            return "Provider returned HTTP \(status): \(body)"
        case .missingAPIKey:
            return "Provider requires an API key"
        case .invalidTemplate(let message):
            return "Invalid custom HTTP template: \(message)"
        }
    }

    public var errorDescription: String? {
        description
    }
}

public enum ProviderFactory {
    public static func makeProvider(
        configuration: ProviderConfiguration,
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) throws -> any LLMProvider {
        switch configuration.kind {
        case .openAIChat:
            return OpenAIChatProvider(configuration: configuration, httpClient: httpClient)
        case .openAIResponses:
            return OpenAIResponsesProvider(configuration: configuration, httpClient: httpClient)
        case .anthropicMessages:
            return AnthropicMessagesProvider(configuration: configuration, httpClient: httpClient)
        case .geminiNative:
            return GeminiNativeProvider(configuration: configuration, httpClient: httpClient)
        case .ollamaNative:
            return OllamaNativeProvider(configuration: configuration, httpClient: httpClient)
        case .customHTTP:
            return CustomHTTPProvider(configuration: configuration, httpClient: httpClient)
        }
    }
}

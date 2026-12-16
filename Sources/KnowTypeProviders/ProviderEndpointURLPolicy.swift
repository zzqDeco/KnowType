import Foundation

public enum ProviderEndpointURLPolicy {
    public static func validatedHTTPURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.host?.isEmpty == false,
              components.user == nil,
              components.password == nil,
              components.fragment == nil else {
            return nil
        }
        if let port = components.port, !(1...65_535).contains(port) {
            return nil
        }
        components.scheme = scheme
        return components.url
    }

    public static func isAllowedRuntimeURL(_ url: URL) -> Bool {
        validatedHTTPURL(url.absoluteString) != nil
    }

    public static func privacySafeSummary(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return "<invalid endpoint>"
        }
        let redactedQuery = components.percentEncodedQuery?.isEmpty == false
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        guard let summary = components.string else {
            return "<invalid endpoint>"
        }
        return redactedQuery ? "\(summary) [query redacted]" : summary
    }

    public static func privacySafeSummary(rawValue: String?) -> String {
        guard let trimmed = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let url = URL(string: trimmed) else {
            return "<invalid endpoint>"
        }
        return privacySafeSummary(url)
    }
}

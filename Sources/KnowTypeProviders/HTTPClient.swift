import Foundation
import KnowTypeCore

public protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

final class SameOriginRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static func isSameOriginRedirect(
        from sourceURL: URL,
        to targetURL: URL
    ) -> Bool {
        guard let sourceComponents = URLComponents(url: sourceURL, resolvingAgainstBaseURL: true),
              let targetComponents = URLComponents(url: targetURL, resolvingAgainstBaseURL: true),
              targetComponents.user == nil,
              targetComponents.password == nil,
              let sourceScheme = sourceComponents.scheme?.lowercased(),
              let targetScheme = targetComponents.scheme?.lowercased(),
              (sourceScheme == "http" || sourceScheme == "https"),
              (targetScheme == "http" || targetScheme == "https"),
              let sourceHost = sourceComponents.host?.lowercased(),
              let targetHost = targetComponents.host?.lowercased(),
              !sourceHost.isEmpty,
              sourceHost == targetHost else {
            return false
        }

        let sourcePort = sourceComponents.port ?? (sourceScheme == "https" ? 443 : 80)
        let targetPort = targetComponents.port ?? (targetScheme == "https" ? 443 : 80)

        if sourceScheme == targetScheme {
            return sourcePort == targetPort
        }
        // Allow http -> https upgrade on the same host (default 80 -> 443 or same explicit port).
        if sourceScheme == "http" && targetScheme == "https" {
            return (sourcePort == 80 && targetPort == 443) || sourcePort == targetPort
        }
        return false
    }

    private struct RedirectState {
        weak var task: URLSessionTask?
        var count: Int
    }

    static let maximumRedirectCount = 2
    private let lock = NSLock()
    private var redirectStates: [Int: RedirectState] = [:]

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url,
              let responseURL = response.url else {
            completionHandler(nil)
            return
        }
        guard Self.isSameOriginRedirect(from: responseURL, to: targetURL) else {
            completionHandler(nil)
            return
        }
        if let originalURL = task.originalRequest?.url,
           !Self.isSameOriginRedirect(from: originalURL, to: targetURL) {
            completionHandler(nil)
            return
        }
        let taskID = task.taskIdentifier
        let allowed: Bool = lock.withLock {
            // Reap finished tasks so redirect state never leaks even when URLSession.data(for:)
            // does not deliver didCompleteWithError to the session delegate.
            redirectStates = redirectStates.filter { $0.value.task != nil }
            let current: Int
            if let existing = redirectStates[taskID], existing.task === task {
                current = existing.count
            } else {
                current = 0
            }
            guard current < Self.maximumRedirectCount else {
                return false
            }
            redirectStates[taskID] = RedirectState(task: task, count: current + 1)
            return true
        }
        completionHandler(allowed ? request : nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        _ = lock.withLock {
            redirectStates.removeValue(forKey: task.taskIdentifier)
        }
    }
}

public struct URLSessionHTTPClient: HTTPClient {
    static let resourceTimeoutSeconds: TimeInterval = 120
    static let sharedSession: URLSession = makeSession()

    private static let embeddedURLRegex = try! NSRegularExpression(
        pattern: #"https?://[^\s"'<>)\]]+"#,
        options: [.caseInsensitive]
    )

    private let session: URLSession

    public init() {
        self.session = Self.sharedSession
    }

    init(session: URLSession) {
        self.session = session
    }

    static func makeSession(
        configuration baseConfiguration: URLSessionConfiguration = .ephemeral
    ) -> URLSession {
        let configuration = (baseConfiguration.copy() as? URLSessionConfiguration) ?? .ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = resourceTimeoutSeconds
        return URLSession(
            configuration: configuration,
            delegate: SameOriginRedirectSessionDelegate(),
            delegateQueue: nil
        )
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.sanitizedTransportError(error)
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ProviderError.invalidResponse("missing HTTPURLResponse")
        }
        return (data, httpResponse)
    }

    static func sanitizedTransportError(_ error: Error) -> Error {
        if error is CancellationError {
            return error
        }
        if let urlError = error as? URLError {
            let scrubbed = sanitizedUserInfo(urlError.errorUserInfo, depth: 0)
            return URLError(urlError.code, userInfo: scrubbed)
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            let scrubbed = sanitizedUserInfo(nsError.userInfo, depth: 0)
            return NSError(domain: nsError.domain, code: nsError.code, userInfo: scrubbed)
        }
        if containsScrubbableContent(in: nsError.userInfo, depth: 0) {
            return sanitizedNSError(nsError, depth: 0)
        }
        return error
    }

    private static let maximumScrubDepth = 5

    private static func containsScrubbableContent(in userInfo: [String: Any], depth: Int) -> Bool {
        guard !userInfo.isEmpty else {
            return false
        }
        guard depth <= maximumScrubDepth else {
            return true
        }
        for (key, value) in userInfo {
            if key == NSUnderlyingErrorKey
                || key == NSMultipleUnderlyingErrorsKey
                || key == NSURLErrorFailingURLErrorKey
                || key == "NSErrorFailingURLKey"
                || key == NSURLErrorFailingURLStringErrorKey
                || key == "NSErrorFailingURLStringKey" {
                return true
            }
            if containsScrubbableValue(value, depth: depth) {
                return true
            }
        }
        return false
    }

    private static func containsScrubbableValue(_ value: Any, depth: Int) -> Bool {
        if value is URL || value is URLRequest || value is URLSessionTask || value is NSError {
            return true
        }
        if let text = value as? String {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            return embeddedURLRegex.firstMatch(in: text, options: [], range: range) != nil
        }
        if let dictionary = value as? [String: Any] {
            return containsScrubbableContent(in: dictionary, depth: depth + 1)
        }
        if let array = value as? [Any] {
            guard !array.isEmpty else {
                return false
            }
            guard depth < maximumScrubDepth else {
                return true
            }
            return array.contains { containsScrubbableValue($0, depth: depth + 1) }
        }
        return false
    }

    private static func sanitizedUserInfo(
        _ userInfo: [String: Any],
        depth: Int,
        inheritedRawURLStrings: [String] = []
    ) -> [String: Any] {
        guard depth <= maximumScrubDepth else {
            return [:]
        }
        var rawURLStrings = inheritedRawURLStrings
        for key in [
            NSURLErrorFailingURLStringErrorKey,
            "NSErrorFailingURLStringKey"
        ] {
            if let value = userInfo[key] as? String {
                rawURLStrings.append(value)
            }
        }
        for key in [
            NSURLErrorFailingURLErrorKey,
            "NSErrorFailingURLKey"
        ] {
            if let value = userInfo[key] as? URL {
                rawURLStrings.append(value.absoluteString)
            }
        }

        var result: [String: Any] = [:]
        result.reserveCapacity(userInfo.count)
        for (key, value) in userInfo {
            switch key {
            case NSURLErrorFailingURLErrorKey, "NSErrorFailingURLKey":
                if let url = value as? URL {
                    result[key] = sanitizedURL(url)
                }
            case NSURLErrorFailingURLStringErrorKey, "NSErrorFailingURLStringKey":
                if let rawString = value as? String {
                    result[key] = sanitizedURLString(rawString)
                }
            case NSUnderlyingErrorKey:
                if let underlying = value as? NSError {
                    result[key] = sanitizedNSError(underlying, depth: depth + 1)
                }
            case NSMultipleUnderlyingErrorsKey:
                if let underlyingList = value as? [NSError] {
                    result[key] = underlyingList.map { sanitizedNSError($0, depth: depth + 1) }
                }
            default:
                result[key] = sanitizedUserInfoValue(
                    value,
                    rawURLStrings: rawURLStrings,
                    depth: depth
                )
            }
        }
        return result
    }

    private static func sanitizedUserInfoValue(
        _ value: Any,
        rawURLStrings: [String],
        depth: Int
    ) -> Any {
        if let url = value as? URL {
            return sanitizedURL(url)
        }
        if let text = value as? String {
            return scrubSensitiveURLs(in: text, rawURLStrings: rawURLStrings)
        }
        if value is URLRequest {
            return "<redacted URLRequest>"
        }
        if value is URLSessionTask {
            return "<redacted URLSessionTask>"
        }
        if let nestedError = value as? NSError {
            return sanitizedNSError(nestedError, depth: depth + 1)
        }
        if let dictionary = value as? [String: Any] {
            return sanitizedUserInfo(
                dictionary,
                depth: depth + 1,
                inheritedRawURLStrings: rawURLStrings
            )
        }
        if let array = value as? [Any] {
            guard depth < maximumScrubDepth else {
                return [Any]()
            }
            return array.map {
                sanitizedUserInfoValue($0, rawURLStrings: rawURLStrings, depth: depth + 1)
            }
        }
        return value
    }

    private static func sanitizedNSError(_ error: NSError, depth: Int) -> NSError {
        let scrubbed = sanitizedUserInfo(error.userInfo, depth: depth)
        return NSError(domain: error.domain, code: error.code, userInfo: scrubbed)
    }

    private static func sanitizedURL(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return URL(string: "https://redacted.invalid")!
        }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        return components.url ?? URL(string: "https://redacted.invalid")!
    }

    private static func sanitizedURLString(_ raw: String) -> String {
        if let url = URL(string: raw) {
            return ProviderEndpointURLPolicy.privacySafeSummary(url)
        }
        return "<invalid endpoint>"
    }

    private static func scrubSensitiveURLs(in text: String, rawURLStrings: [String]) -> String {
        var sanitized = text
        for rawURL in rawURLStrings where !rawURL.isEmpty {
            if sanitized.contains(rawURL) {
                sanitized = sanitized.replacingOccurrences(
                    of: rawURL,
                    with: sanitizedURLString(rawURL)
                )
            }
        }
        let matches = embeddedURLRegex.matches(
            in: sanitized,
            options: [],
            range: NSRange(sanitized.startIndex..<sanitized.endIndex, in: sanitized)
        )
        guard !matches.isEmpty else {
            return sanitized
        }
        var output = sanitized
        for match in matches.reversed() {
            guard let range = Range(match.range, in: output) else {
                continue
            }
            let candidate = String(output[range])
            guard let url = URL(string: candidate),
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
                  components.user != nil
                    || components.password != nil
                    || components.percentEncodedQuery != nil
                    || components.fragment != nil else {
                continue
            }
            output.replaceSubrange(range, with: ProviderEndpointURLPolicy.privacySafeSummary(url))
        }
        return output
    }
}

let maximumHTTPErrorBodyByteCount = 8 * 1_024

func sanitizedTimeoutSeconds(_ value: TimeInterval) -> TimeInterval {
    guard value.isFinite, value > 0 else {
        return 20
    }
    return min(value, URLSessionHTTPClient.resourceTimeoutSeconds)
}

func isValidHTTPHeaderName(_ name: String) -> Bool {
    guard !name.isEmpty else {
        return false
    }
    return name.unicodeScalars.allSatisfy { scalar in
        scalar.value > 0x20
            && scalar.value < 0x7F
            && scalar != ":"
    }
}

func isValidHTTPHeaderValue(_ value: String) -> Bool {
    !value.unicodeScalars.contains { scalar in
        scalar == "\r" || scalar == "\n" || scalar.value == 0x00
    }
}

func applyValidatedHeaders(_ headers: [String: String], to request: inout URLRequest) {
    for (rawKey, value) in headers {
        guard !rawKey.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0.value == 0x00 }) else {
            continue
        }
        let key = rawKey.trimmingCharacters(in: .whitespaces)
        guard isValidHTTPHeaderName(key), isValidHTTPHeaderValue(value) else {
            continue
        }
        request.setValue(value, forHTTPHeaderField: key)
    }
}

func applyCommonHeaders(_ request: inout URLRequest, configuration: ProviderConfiguration) {
    request.timeoutInterval = sanitizedTimeoutSeconds(configuration.timeoutSeconds)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    applyValidatedHeaders(configuration.headers, to: &request)
}

func validateHTTPResponse(_ response: HTTPURLResponse, data: Data) throws {
    guard (200..<300).contains(response.statusCode) else {
        if response.statusCode == 429 {
            throw ProviderRateLimitError(
                retryAfterSeconds: retryAfterSeconds(
                    headerValue: response.value(forHTTPHeaderField: "Retry-After"),
                    responseBody: data
                ),
                bodyByteCount: data.count
            )
        }
        let body = truncatedErrorBody(from: data, maxBytes: maximumHTTPErrorBodyByteCount)
        throw ProviderError.httpStatus(response.statusCode, body)
    }
}

func truncatedErrorBody(from data: Data, maxBytes: Int = maximumHTTPErrorBodyByteCount) -> String {
    guard !data.isEmpty, maxBytes > 0 else {
        return ""
    }
    let slice: Data
    if data.count <= maxBytes {
        slice = data
    } else {
        let prefix = data.prefix(maxBytes)
        let boundary = validUTF8PrefixLength(in: prefix)
        slice = prefix.prefix(boundary)
    }
    return String(decoding: slice, as: UTF8.self)
}

private func validUTF8PrefixLength(in data: Data) -> Int {
    guard !data.isEmpty else {
        return 0
    }
    let count = data.count
    var leadIndex = count - 1
    var inspected = 0
    while leadIndex > 0 && (data[data.index(data.startIndex, offsetBy: leadIndex)] & 0xC0) == 0x80 && inspected < 3 {
        leadIndex -= 1
        inspected += 1
    }

    let leadByte = data[data.index(data.startIndex, offsetBy: leadIndex)]
    let expectedLength: Int
    if (leadByte & 0x80) == 0x00 {
        expectedLength = 1
    } else if (leadByte & 0xE0) == 0xC0 {
        expectedLength = 2
    } else if (leadByte & 0xF0) == 0xE0 {
        expectedLength = 3
    } else if (leadByte & 0xF8) == 0xF0 {
        expectedLength = 4
    } else {
        return leadIndex
    }

    let available = count - leadIndex
    return available >= expectedLength ? count : leadIndex
}

func decodeJSONObject(from data: Data) throws -> Any {
    do {
        return try JSONSerialization.jsonObject(with: data)
    } catch {
        throw ProviderError.invalidResponse("response body is not valid JSON")
    }
}

func jsonData(_ object: Any, task: LLMTask? = nil) throws -> Data {
    let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    if let task { try ProviderRequestBudget.validateHTTPBody(data, task: task) }
    return data
}

func retryAfterSeconds(from value: String?, now: Date = Date()) -> TimeInterval? {
    guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
    if let seconds = TimeInterval(value) {
        return normalizedRetryAfterHeaderSeconds(seconds)
    }
    guard let date = HTTPDateFormatter.date(from: value, now: now) else { return nil }
    let delay = date.timeIntervalSince(now)
    guard delay.isFinite else { return nil }
    return normalizedRetryAfterHeaderSeconds(max(0, delay))
}

func retryAfterSeconds(
    headerValue: String?,
    responseBody: Data,
    now: Date = Date()
) -> TimeInterval? {
    if let headerDelay = retryAfterSeconds(from: headerValue, now: now) {
        return headerDelay
    }
    return retryAfterSeconds(fromRateLimitResponseBody: responseBody, now: now)
}

private func normalizedRetryAfterHeaderSeconds(_ value: TimeInterval?) -> TimeInterval? {
    guard let value, value.isFinite, value >= 0 else { return nil }
    return min(max(value, 1), 30 * 60)
}

private func retryAfterSeconds(
    fromRateLimitResponseBody data: Data,
    now: Date
) -> TimeInterval? {
    let maximumRateLimitErrorBodyByteCount = 64 * 1_024
    guard !data.isEmpty, data.count <= maximumRateLimitErrorBodyByteCount,
          let object = try? JSONSerialization.jsonObject(with: data) else {
        return nil
    }

    let durationKeys = ["reset_seconds", "retry_after_seconds", "retry_after"]
    for key in durationKeys {
        if let value = finiteNumericValue(for: key, in: object) {
            return normalizedRetryAfterHeaderSeconds(value)
        }
    }
    guard let resetTime = finiteNumericValue(for: "reset_time", in: object) else {
        return nil
    }
    let delay = resetTime - now.timeIntervalSince1970
    guard delay.isFinite, delay > 0 else { return nil }
    return normalizedRetryAfterHeaderSeconds(delay)
}

private func finiteNumericValue(for key: String, in root: Any) -> TimeInterval? {
    var remainingNodeCount = 256

    func search(_ value: Any, depth: Int) -> TimeInterval? {
        guard depth <= 8, remainingNodeCount > 0 else { return nil }
        remainingNodeCount -= 1
        if let dictionary = value as? [String: Any] {
            if let candidate = dictionary[key],
               let numericValue = JSONValueTyping.finiteDouble(candidate),
               numericValue >= 0 {
                return numericValue
            }
            for nestedKey in dictionary.keys.sorted() {
                guard let nested = dictionary[nestedKey] else { continue }
                if let result = search(nested, depth: depth + 1) { return result }
            }
        } else if let array = value as? [Any] {
            for nested in array {
                if let result = search(nested, depth: depth + 1) { return result }
            }
        }
        return nil
    }

    return search(root, depth: 0)
}

private enum HTTPDateFormatter {
    private static let rfc850Weekdays = [
        "Monday,", "Tuesday,", "Wednesday,", "Thursday,", "Friday,", "Saturday,", "Sunday,"
    ]

    static func date(from value: String, now: Date) -> Date? {
        if let date = parse(value, format: "EEE, dd MMM yyyy HH:mm:ss z") {
            return date
        }
        if let date = rfc850Date(from: value, now: now) {
            return date
        }
        return parse(value, format: "EEE MMM d HH:mm:ss yyyy")
    }

    private static func rfc850Date(from value: String, now: Date) -> Date? {
        let fields = value.split(separator: " ", omittingEmptySubsequences: false)
        guard fields.count == 4,
              rfc850Weekdays.contains(String(fields[0])) else {
            return nil
        }
        let dateFields = fields[1].split(separator: "-", omittingEmptySubsequences: false)
        guard dateFields.count == 3,
              dateFields[2].count == 2,
              let yearSuffix = Int(dateFields[2]),
              (0...99).contains(yearSuffix) else {
            return nil
        }

        let calendar = utcGregorianCalendar()
        let nowYear = calendar.component(.year, from: now)
        let currentCentury = nowYear - nowYear % 100
        let candidateYears = [currentCentury - 100, currentCentury, currentCentury + 100]
            .map { $0 + yearSuffix }
        let candidates = candidateYears.compactMap { year in
            let expanded = "\(dateFields[0])-\(dateFields[1])-\(year) \(fields[2]) \(fields[3])"
            return parse(expanded, format: "dd-MMM-yyyy HH:mm:ss z")
        }
        guard let futureLimit = calendar.date(byAdding: .year, value: 50, to: now) else {
            return nil
        }
        if let future = candidates.filter({ $0 >= now }).min(), future <= futureLimit {
            return future
        }
        return candidates.filter { $0 < now }.max()
    }

    private static func parse(_ value: String, format: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = utcGregorianCalendar()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = format
        formatter.isLenient = false
        return formatter.date(from: value)
    }

    private static func utcGregorianCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}

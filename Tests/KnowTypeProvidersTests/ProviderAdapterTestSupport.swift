import Foundation
import XCTest
import KnowTypeCore
@testable import KnowTypeProviders

actor MockHTTPClient: HTTPClient {
    private let dataValue: Data
    private let statusCode: Int
    private let headers: [String: String]
    private var captured: URLRequest?

    init(json: String, statusCode: Int = 200, headers: [String: String] = [:]) {
        self.dataValue = Data(json.utf8)
        self.statusCode = statusCode
        self.headers = headers
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        captured = request
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.com")!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: headers
        )!
        return (dataValue, response)
    }

    func capturedRequest() -> URLRequest? {
        captured
    }
}

actor SequencedMockHTTPClient: HTTPClient {
    private struct Stub {
        var data: Data
        var statusCode: Int
    }

    private var stubs: [Stub]
    private var captured: [URLRequest] = []

    init(responses: [(json: String, statusCode: Int)]) {
        self.stubs = responses.map { response in
            Stub(data: Data(response.json.utf8), statusCode: response.statusCode)
        }
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        captured.append(request)
        guard !stubs.isEmpty else {
            throw ProviderError.invalidResponse("missing mock response")
        }
        let stub = stubs.removeFirst()
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.com")!,
            statusCode: stub.statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
        return (stub.data, response)
    }

    func capturedRequests() -> [URLRequest] {
        captured
    }
}

final class CountingModelDiscovery: ProviderModelDiscovering, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0

    func resolvedModel(for configuration: ProviderConfiguration) async throws -> String {
        lock.withLock { calls += 1 }
        return "model"
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }
}

func requestBodyObject(
    _ request: URLRequest?,
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> [String: Any] {
    let body = try XCTUnwrap(request?.httpBody, file: file, line: line)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any], file: file, line: line)
}

extension XCTestCase {
    static func containsKey(_ target: String, in value: Any) -> Bool {
        if let dictionary = value as? [String: Any] {
            if dictionary[target] != nil {
                return true
            }
            return dictionary.values.contains { containsKey(target, in: $0) }
        }
        if let array = value as? [Any] {
            return array.contains { containsKey(target, in: $0) }
        }
        return false
    }
}

func utcDate(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    components.second = second
    return calendar.date(from: components)!
}


final class MutableTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var currentDate: Date

    init(now: Date) {
        self.currentDate = now
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return currentDate
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        currentDate = currentDate.addingTimeInterval(seconds)
        lock.unlock()
    }
}

final class MockRedirectURLProtocol: URLProtocol {
    private final class CounterBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func increment() {
            lock.lock()
            value += 1
            lock.unlock()
        }

        func reset() {
            lock.lock()
            value = 0
            lock.unlock()
        }
    }

    private static let counter = CounterBox()

    static var requestCount: Int {
        counter.count
    }

    static func reset() {
        counter.reset()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.counter.increment()

        let url = request.url ?? URL(string: "https://origin.example/v1/chat")!
        let response = HTTPURLResponse(
            url: url,
            statusCode: 302,
            httpVersion: nil,
            headerFields: ["Location": "https://redirect-target.example/steal"]
        )!
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: "https://redirect-target.example/steal")!), redirectResponse: response)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class MockConfigurableRedirectURLProtocol: URLProtocol {
    enum Step: Sendable {
        case redirect(statusCode: Int, location: URL)
        case ok(body: Data)
    }

    private final class StateBox: @unchecked Sendable {
        private let lock = NSLock()
        private var steps: [Step] = []
        private var index = 0

        func configure(_ steps: [Step]) {
            lock.lock()
            self.steps = steps
            self.index = 0
            lock.unlock()
        }

        func nextStep() -> Step {
            lock.lock()
            defer { lock.unlock() }
            let current = index < steps.count ? steps[index] : .ok(body: Data())
            index += 1
            return current
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return index
        }
    }

    private static let state = StateBox()

    static var requestCount: Int {
        state.count
    }

    static func configure(steps: [Step]) {
        state.configure(steps)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let url = request.url ?? URL(string: "https://origin.example/v1/chat")!
        switch Self.state.nextStep() {
        case .redirect(let statusCode, let location):
            let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: ["Location": location.absoluteString]
            )!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: location), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .ok(let body):
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

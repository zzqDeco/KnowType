import Foundation
import XCTest
import KnowTypeCore
@testable import KnowTypeProviders

private let liveSmokeEnabledVariable = "KNOWTYPE_PROVIDER_LIVE_SMOKE"
private let liveSmokeBaseURLVariable = "KNOWTYPE_PROVIDER_LIVE_BASE_URL"
private let liveSmokeAPIKeyVariable = "KNOWTYPE_PROVIDER_LIVE_API_KEY"
private let liveSmokeModelVariable = "KNOWTYPE_PROVIDER_LIVE_MODEL"
private let liveSmokeProviderTimeoutSeconds: TimeInterval = 12
private let expectedRuntimeBudgetSeconds: TimeInterval = 10

private actor LiveRecordingHTTPClient: HTTPClient {
    private var requestedPaths: [String] = []

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if let path = request.url?.path {
            requestedPaths.append(path)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ProviderError.invalidResponse("missing HTTPURLResponse")
        }
        return (data, httpResponse)
    }

    func paths() -> [String] {
        requestedPaths
    }
}

private actor FixtureRecordingHTTPClient: HTTPClient {
    private var requestedPaths: [String] = []
    private let fallbackURL = URL(string: "http://127.0.0.1:18080/v1")!

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if let path = request.url?.path {
            requestedPaths.append(path)
        }

        guard request.url?.path == "/v1/chat/completions" else {
            throw ProviderError.invalidResponse("unexpected fixture request path: \(request.url?.path ?? "<nil>")")
        }

        let content = #"{"candidates":[{"text":"还可以继续优化","confidence":0.9,"reason":"fixture"}]}"#
        let escaped = content.replacingOccurrences(of: "\"", with: "\\\"")
        let data = Data(#"{"choices":[{"message":{"content":"\#(escaped)"}}]}"#.utf8)
        let response = HTTPURLResponse(
            url: request.url ?? fallbackURL,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )!
        return (data, response)
    }

    func paths() -> [String] {
        requestedPaths
    }
}

private struct ThrowingContinuationProvider: LLMProvider {
    let providerName = "throwing-provider"

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        throw ProviderError.httpStatus(503, "provider unavailable")
    }
}

private struct LiveSmokeConfiguration: Equatable {
    var baseURL: URL
    var apiKey: String?
    var model: String?
}

private enum LiveSmokeConfigurationResolver {
    enum Resolution: Equatable {
        case ready(LiveSmokeConfiguration)
        case skip(String)
    }

    static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        requireModel: Bool
    ) -> Resolution {
        guard trimmed(environment[liveSmokeEnabledVariable]) == "1" else {
            return .skip("Set \(liveSmokeEnabledVariable)=1 to run live provider smoke tests.")
        }
        guard let rawBaseURL = trimmed(environment[liveSmokeBaseURLVariable]),
              let baseURL = URL(string: rawBaseURL),
              ProviderEndpointURLPolicy.isAllowedRuntimeURL(baseURL) else {
            return .skip("Set \(liveSmokeBaseURLVariable)=<http(s)-endpoint-url> to run live provider smoke tests.")
        }
        let model = trimmed(environment[liveSmokeModelVariable])
        if requireModel, model == nil {
            return .skip("Set \(liveSmokeModelVariable)=<model-id> to run continuation live smoke tests.")
        }
        let apiKey = trimmed(environment[liveSmokeAPIKeyVariable])
        return .ready(
            LiveSmokeConfiguration(
                baseURL: baseURL,
                apiKey: apiKey,
                model: model
            )
        )
    }

    private static func trimmed(_ value: String?) -> String? {
        guard let value else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

final class ProviderLiveSmokeTests: XCTestCase {
    func testLiveSmokeConfigurationSkipsWhenUnsetWithoutHardcodedCredentialsOrDiskReads() {
        XCTAssertEqual(
            LiveSmokeConfigurationResolver.resolve(environment: [:], requireModel: false),
            .skip("Set \(liveSmokeEnabledVariable)=1 to run live provider smoke tests.")
        )
        XCTAssertEqual(
            LiveSmokeConfigurationResolver.resolve(
                environment: [liveSmokeEnabledVariable: "1"],
                requireModel: false
            ),
            .skip("Set \(liveSmokeBaseURLVariable)=<http(s)-endpoint-url> to run live provider smoke tests.")
        )
        XCTAssertEqual(
            LiveSmokeConfigurationResolver.resolve(
                environment: [
                    liveSmokeEnabledVariable: "1",
                    liveSmokeBaseURLVariable: "http://127.0.0.1:18080/v1"
                ],
                requireModel: true
            ),
            .skip("Set \(liveSmokeModelVariable)=<model-id> to run continuation live smoke tests.")
        )
    }

    func testLiveSmokeConfigurationUsesExplicitEnvironmentVariablesOnly() {
        let resolution = LiveSmokeConfigurationResolver.resolve(
            environment: [
                liveSmokeEnabledVariable: "1",
                liveSmokeBaseURLVariable: " https://example.invalid/v1 \n",
                liveSmokeModelVariable: " test-model ",
                liveSmokeAPIKeyVariable: " test-token "
            ],
            requireModel: true
        )

        XCTAssertEqual(
            resolution,
            .ready(
                LiveSmokeConfiguration(
                    baseURL: URL(string: "https://example.invalid/v1")!,
                    apiKey: "test-token",
                    model: "test-model"
                )
            )
        )
    }

    func testLiveSmokeConfigurationAllowsOptionalAPIKeyWhenOmitted() {
        let resolution = LiveSmokeConfigurationResolver.resolve(
            environment: [
                liveSmokeEnabledVariable: "1",
                liveSmokeBaseURLVariable: "http://127.0.0.1:18080/v1"
            ],
            requireModel: false
        )

        XCTAssertEqual(
            resolution,
            .ready(
                LiveSmokeConfiguration(
                    baseURL: URL(string: "http://127.0.0.1:18080/v1")!,
                    apiKey: nil,
                    model: nil
                )
            )
        )
    }

    func testContinuationLiveSmokeConfigurationUsesExplicitModelAndSkipsDiscovery() async throws {
        let client = FixtureRecordingHTTPClient()
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "http://127.0.0.1:18080/v1")!,
                apiKey: nil,
                model: "fixture-model",
                timeoutSeconds: liveSmokeProviderTimeoutSeconds
            ),
            httpClient: client
        )

        _ = try await provider.complete(
            LLMRequest(
                task: .continuation,
                lockedPrefix: "我觉得这个方案",
                rawInput: "wojuedezhegefangan",
                locale: .zhCN,
                maxCandidates: 2,
                lengthLevel: .short
            )
        )

        let paths = await client.paths()
        XCTAssertEqual(paths, ["/v1/chat/completions"])
    }

    func testLocalOpenAICompatibleModelDiscoveryLiveSmoke() async throws {
        let smokeConfig = try requireLiveSmokeConfiguration(requireModel: false)
        let discovery = OpenAICompatibleModelDiscovery()

        let model = try await discovery.resolvedModel(
            for: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: smokeConfig.baseURL,
                apiKey: smokeConfig.apiKey,
                model: "",
                timeoutSeconds: liveSmokeProviderTimeoutSeconds
            )
        )

        XCTAssertFalse(model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func testLocalOpenAICompatibleContinuationLiveSmoke() async throws {
        let smokeConfig = try requireLiveSmokeConfiguration(requireModel: true)
        let model = try XCTUnwrap(smokeConfig.model)
        let client = LiveRecordingHTTPClient()
        let lockedPrefix = "我觉得这个方案"
        let request = LLMRequest(
            task: .continuation,
            lockedPrefix: lockedPrefix,
            rawInput: "wojuedezhegefangan",
            locale: .zhCN,
            maxCandidates: 2,
            lengthLevel: .short
        )
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: smokeConfig.baseURL,
                apiKey: smokeConfig.apiKey,
                model: model,
                timeoutSeconds: liveSmokeProviderTimeoutSeconds
            ),
            httpClient: client
        )

        let startedAt = Date()
        let response: LLMResponse
        do {
            response = try await provider.complete(request)
        } catch let error as URLError where error.code == .timedOut {
            XCTFail("transport timeout: model=\(model) did not respond within \(liveSmokeProviderTimeoutSeconds)s. Error: \(error)")
            return
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorTimedOut {
                XCTFail("transport timeout: model=\(model) did not respond within \(liveSmokeProviderTimeoutSeconds)s. Error: \(error)")
            } else {
                XCTFail("provider failure before live smoke could validate runtime budget: model=\(model). Error: \(error)")
            }
            return
        }
        let elapsedSeconds = Date().timeIntervalSince(startedAt)
        let paths = await client.paths()
        let sanitized = response.candidates.compactMap { candidate in
            PrefixContinuationEngine.sanitizeContinuation(candidate.text, lockedPrefix: lockedPrefix)
        }

        XCTAssertEqual(
            paths,
            ["/v1/chat/completions"],
            "continuation live smoke must use explicit model \(model) and skip /v1/models discovery"
        )
        XCTAssertLessThanOrEqual(
            elapsedSeconds,
            expectedRuntimeBudgetSeconds,
            "runtime budget exceeded: model=\(model) returned in \(elapsedSeconds)s, slower than KnowType's \(expectedRuntimeBudgetSeconds)s AI runtime hard timeout."
        )
        XCTAssertFalse(response.candidates.isEmpty, "invalid continuation: model=\(model) provider returned no candidates")
        XCTAssertFalse(sanitized.isEmpty, "invalid continuation: model=\(model) provider candidates did not pass the locked-prefix sanitizer")
        XCTAssertTrue(
            sanitized.allSatisfy { !$0.hasPrefix(lockedPrefix) },
            "invalid continuation: model=\(model) sanitized suffix must not repeat lockedPrefix"
        )
    }

    func testProviderFailureDoesNotReturnLocalFallbackContinuation() async {
        let prefix = LockedPrefix(
            text: "This approach",
            rawInput: "this approach",
            candidateID: "provider-failure-smoke"
        )

        let fallbackCandidates = await PrefixContinuationEngine().continuations(
            for: prefix,
            lengthLevel: .short,
            maxCandidates: 2
        )
        let failedProviderCandidates = await PrefixContinuationEngine(provider: ThrowingContinuationProvider()).continuations(
            for: prefix,
            lengthLevel: .short,
            maxCandidates: 2
        )

        XCTAssertFalse(fallbackCandidates.isEmpty)
        XCTAssertTrue(failedProviderCandidates.isEmpty)
    }

    private func requireLiveSmokeConfiguration(
        requireModel: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> LiveSmokeConfiguration {
        switch LiveSmokeConfigurationResolver.resolve(requireModel: requireModel) {
        case .ready(let configuration):
            return configuration
        case .skip(let message):
            throw XCTSkip(message, file: file, line: line)
        }
    }
}

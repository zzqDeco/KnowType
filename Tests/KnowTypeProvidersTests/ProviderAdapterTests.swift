import Foundation
import XCTest
import KnowTypeCore
@testable import KnowTypeProviders

private actor MockHTTPClient: HTTPClient {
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

private actor SequencedMockHTTPClient: HTTPClient {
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

private final class CountingModelDiscovery: ProviderModelDiscovering, @unchecked Sendable {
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

private func requestBodyObject(
    _ request: URLRequest?,
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> [String: Any] {
    let body = try XCTUnwrap(request?.httpBody, file: file, line: line)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any], file: file, line: line)
}

private func utcDate(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) -> Date {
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

final class ProviderAdapterTests: XCTestCase {
    private let llmRequest = LLMRequest(
        task: .continuation,
        lockedPrefix: "我觉得这个方案",
        rawInput: "wo jue de zhege fagnan",
        locale: .zhCN,
        maxCandidates: 3,
        lengthLevel: .medium
    )

    func testProviderRateLimitErrorPreservesInitializerAndPublicVarSemantics() {
        var error = ProviderRateLimitError(statusCode: 429, retryAfterSeconds: 901, bodyByteCount: 7)

        XCTAssertEqual(error.retryAfterSeconds, 901)
        error.retryAfterSeconds = -1
        XCTAssertEqual(error.retryAfterSeconds, -1)
        error.retryAfterSeconds = Double.infinity
        XCTAssertEqual(error.retryAfterSeconds, Double.infinity)

        let nanError = ProviderRateLimitError(retryAfterSeconds: Double.nan, bodyByteCount: 0)
        XCTAssertTrue(nanError.retryAfterSeconds?.isNaN == true)
    }

    func testRetryAfterDelaySecondsAcceptsFiniteNonNegativeValuesAndNormalizesBounds() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertEqual(retryAfterSeconds(from: "42", now: now), 42)
        XCTAssertEqual(retryAfterSeconds(from: "0", now: now), 1)
        XCTAssertEqual(retryAfterSeconds(from: "0.5", now: now), 1)
        XCTAssertEqual(retryAfterSeconds(from: "1", now: now), 1)
        XCTAssertEqual(retryAfterSeconds(from: "14.999", now: now), 14.999)
        XCTAssertEqual(retryAfterSeconds(from: "15", now: now), 15)
        XCTAssertEqual(retryAfterSeconds(from: "900", now: now), 900)
        XCTAssertEqual(retryAfterSeconds(from: "1800", now: now), 1_800)
        XCTAssertEqual(retryAfterSeconds(from: "1801", now: now), 1_800)
        XCTAssertEqual(retryAfterSeconds(from: "306000", now: now), 1_800)
        XCTAssertEqual(retryAfterSeconds(from: "700000", now: now), 1_800)

        for value in [
            "-1",
            String(Double.nan),
            String(Double.infinity),
            String(-Double.infinity),
            "not-a-delay"
        ] {
            XCTAssertNil(retryAfterSeconds(from: value, now: now), "Expected invalid Retry-After value to be ignored: \(value)")
        }
    }

    func testRetryAfterAcceptsAllHTTPDateFormatsWithFixedNow() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let values = [
            "Tue, 14 Nov 2023 22:14:20 GMT",
            "Tuesday, 14-Nov-23 22:14:20 GMT",
            "Tue Nov 14 22:14:20 2023"
        ]

        for value in values {
            XCTAssertEqual(retryAfterSeconds(from: value, now: now), 60, "Failed to parse HTTP-date: \(value)")
        }
    }

    func testRetryAfterRFC850UsesInjectedNowAtFiftyYearBoundary() {
        let now = utcDate(year: 2020, month: 1, day: 1)

        XCTAssertEqual(
            retryAfterSeconds(from: "Wednesday, 01-Jan-70 00:00:00 GMT", now: now),
            30 * 60
        )
        XCTAssertEqual(
            retryAfterSeconds(from: "Thursday, 01-Jan-70 00:00:01 GMT", now: now),
            1
        )
    }

    func testRetryAfterRFC850Resolves99And00AcrossCenturyFromInjectedNow() {
        let now = utcDate(year: 2098, month: 1, day: 1)

        XCTAssertEqual(
            retryAfterSeconds(from: "Thursday, 01-Jan-99 00:00:00 GMT", now: now),
            30 * 60
        )
        XCTAssertEqual(
            retryAfterSeconds(from: "Friday, 01-Jan-00 00:00:00 GMT", now: now),
            30 * 60
        )
    }

    func testRetryAfterHTTPDatesNormalizePastNearAndFarValuesToBounds() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let cases = [
            ("Tue, 14 Nov 2023 22:13:19 GMT", 1.0),
            ("Tue, 14 Nov 2023 22:13:20 GMT", 1.0),
            ("Tue, 14 Nov 2023 22:13:34 GMT", 14.0),
            ("Tue, 14 Nov 2023 22:13:35 GMT", 15.0),
            ("Tue, 14 Nov 2023 22:28:20 GMT", 900.0),
            ("Tue, 14 Nov 2023 22:43:20 GMT", 1_800.0),
            ("Tue, 14 Nov 2023 22:43:21 GMT", 1_800.0)
        ]

        for (value, expected) in cases {
            XCTAssertEqual(retryAfterSeconds(from: value, now: now), expected, "Unexpected normalized delay for \(value)")
        }
    }

    func test429PropagatesBoundedRetryAfterThroughProviderError() async throws {
        let body = #"{"error":"rate limited"}"#
        let client = MockHTTPClient(
            json: body,
            statusCode: 429,
            headers: ["Retry-After": "901"]
        )
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "https://api.example.com")!,
                model: "model"
            ),
            httpClient: client
        )

        do {
            _ = try await provider.complete(llmRequest)
            XCTFail("Expected a 429 response to throw ProviderRateLimitError")
        } catch let error as ProviderRateLimitError {
            XCTAssertEqual(error.statusCode, 429)
            XCTAssertEqual(error.retryAfterSeconds, 901)
            XCTAssertTrue(error.retryAfterSeconds?.isFinite == true)
            XCTAssertEqual(error.bodyByteCount, Data(body.utf8).count)
        } catch {
            XCTFail("Expected ProviderRateLimitError, got \(error)")
        }
    }

    func test429MissingOrInvalidRetryAfterKeepsNilForGateFallback() async throws {
        let body = #"{"error":"rate limited"}"#
        let headerCases: [[String: String]] = [
            [:],
            ["Retry-After": "-1"],
            ["Retry-After": "NaN"],
            ["Retry-After": "not-a-delay"]
        ]

        for headers in headerCases {
            let client = MockHTTPClient(json: body, statusCode: 429, headers: headers)
            let provider = OpenAIChatProvider(
                configuration: ProviderConfiguration(
                    kind: .openAIChat,
                    baseURL: URL(string: "https://api.example.com")!,
                    model: "model"
                ),
                httpClient: client
            )

            do {
                _ = try await provider.complete(llmRequest)
                XCTFail("Expected a 429 response to throw ProviderRateLimitError")
            } catch let error as ProviderRateLimitError {
                XCTAssertNil(error.retryAfterSeconds, "Expected no cooldown hint for headers: \(headers)")
            } catch {
                XCTFail("Expected ProviderRateLimitError, got \(error)")
            }
        }
    }

    func test429HeaderTakesPrecedenceOverStructuredBodyHint() {
        let body = Data(#"{"error":{"reset_seconds":306000}}"#.utf8)

        XCTAssertEqual(
            retryAfterSeconds(
                headerValue: "42",
                responseBody: body,
                now: Date(timeIntervalSince1970: 1_700_000_000)
            ),
            42
        )
    }

    func test429StructuredBodyProvidesBoundedGenericRecoveryHints() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let cases: [(String, TimeInterval)] = [
            (#"{"error":{"reset_seconds":0}}"#, 1),
            (#"{"error":{"reset_seconds":45}}"#, 45),
            (#"{"error":{"retry_after_seconds":1800}}"#, 1_800),
            (#"{"error":{"reset_seconds":306000}}"#, 1_800),
            (#"{"error":{"retry_after_seconds":3600}}"#, 1_800),
            (#"{"retry_after":7200}"#, 1_800),
            (#"{"error":{"reset_time":1700030000}}"#, 1_800),
            (#"{"error":{"reset_seconds":9999999}}"#, 1_800)
        ]

        for (body, expected) in cases {
            XCTAssertEqual(
                retryAfterSeconds(
                    headerValue: "invalid-header",
                    responseBody: Data(body.utf8),
                    now: now
                ),
                expected
            )
        }
    }

    func test429PastAndCurrentResetTimeDoNotProduceHints() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        for resetTime in [1_699_999_999, 1_700_000_000] {
            let body = Data(#"{"error":{"reset_time":\#(resetTime)}}"#.utf8)
            XCTAssertNil(
                retryAfterSeconds(
                    headerValue: nil,
                    responseBody: body,
                    now: now
                )
            )
        }
    }

    func test429MalformedOversizedAndNonnumericBodiesDoNotProduceHints() {
        let oversized = Data(repeating: 0x20, count: 64 * 1_024 + 1)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let cases = [
            Data("not-json".utf8),
            Data(#"{"error":{"reset_seconds":"306000"}}"#.utf8),
            Data(#"{"error":{"reset_seconds":true}}"#.utf8),
            oversized
        ]

        for body in cases {
            XCTAssertNil(
                retryAfterSeconds(
                    headerValue: nil,
                    responseBody: body,
                    now: now
                )
            )
        }
    }

    func testPromptBuilderUsesContinuationSpecificSuffixPrompt() {
        let continuation = PromptBuilder.systemPrompt(for: .continuation)
        let correction = PromptBuilder.systemPrompt(for: .correction)
        let contextDigest = PromptBuilder.systemPrompt(for: .contextDigest)

        XCTAssertTrue(continuation.contains("suffix generator"))
        XCTAssertTrue(continuation.contains("lockedPrefix"))
        XCTAssertTrue(continuation.contains("rawInput"))
        XCTAssertTrue(continuation.contains("Unconfirmed input-method candidates are not user intent"))
        XCTAssertTrue(continuation.contains("Empty candidates are allowed only"))
        XCTAssertTrue(continuation.contains("complete commit-ready recommendation"))
        XCTAssertTrue(continuation.contains("same language and intent"))
        XCTAssertTrue(continuation.contains(#"lockedPrefix="我觉得这个方案" text="还可以再细化一下。""#))
        XCTAssertTrue(continuation.contains(#"lockedPrefix=null rawInput="this approach""#))
        XCTAssertFalse(continuation.contains("candidateHints"))
        XCTAssertFalse(continuation.contains("highlighted hint"))
        XCTAssertFalse(continuation.contains("first hint"))
        XCTAssertFalse(continuation.contains("useful Chinese recommendation"))
        XCTAssertFalse(continuation.contains("Chinese continuation"))
        XCTAssertFalse(correction.contains("suffix generator"))
        XCTAssertFalse(contextDigest.contains("suffix only"))
    }

    func testOpenAIChatMapsRequestAndParsesCandidates() async throws {
        let content = #"{"candidates":[{"text":"还有进一步优化空间","confidence":0.9}]}"#
        let client = MockHTTPClient(json: #"{"choices":[{"message":{"content":"\#(content.replacingOccurrences(of: "\"", with: "\\\""))"}}]}"#)
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "https://api.example.com")!,
                apiKey: "key",
                model: "model"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let request = await client.capturedRequest()

        XCTAssertEqual(request?.url?.absoluteString, "https://api.example.com/v1/chat/completions")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Authorization"), "Bearer key")
        let bodyObject = try requestBodyObject(request)
        let responseFormat = try XCTUnwrap(bodyObject["response_format"] as? [String: Any])
        XCTAssertEqual(responseFormat["type"] as? String, "json_schema")
        let jsonSchema = try XCTUnwrap(responseFormat["json_schema"] as? [String: Any])
        XCTAssertEqual(jsonSchema["strict"] as? Bool, true)
        let messages = try XCTUnwrap(bodyObject["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["content"] as? String, PromptBuilder.systemPrompt(for: .continuation))
        XCTAssertEqual(response.candidates.first?.text, "还有进一步优化空间")
    }

    func testOpenAIChatFallsBackToJSONModeWhenStructuredOutputIsUnsupported() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let content = #"{"candidates":[{"text":"还有进一步优化空间","confidence":0.9,"reason":"ok"}]}"#
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"error":{"message":"response_format json_schema is unsupported"}}"#, statusCode: 400),
            (json: #"{"choices":[{"message":{"content":"\#(content.replacingOccurrences(of: "\"", with: "\\\""))"}}]}"#, statusCode: 200)
        ])
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "https://fallback-chat.example.com")!,
                apiKey: "key",
                model: "fallback-model"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let requests = await client.capturedRequests()

        XCTAssertEqual(requests.count, 2)
        let firstBody = try requestBodyObject(requests[0])
        let firstFormat = try XCTUnwrap(firstBody["response_format"] as? [String: Any])
        XCTAssertEqual(firstFormat["type"] as? String, "json_schema")
        let secondBody = try requestBodyObject(requests[1])
        let secondFormat = try XCTUnwrap(secondBody["response_format"] as? [String: Any])
        XCTAssertEqual(secondFormat["type"] as? String, "json_object")
        XCTAssertEqual(response.diagnostics, ["structured_schema_unsupported"])
        XCTAssertEqual(response.candidates.first?.text, "还有进一步优化空间")
    }

    func testStructuredFallbackClassifierRequiresSchemaSpecificError() {
        XCTAssertFalse(StructuredOutputFallback.isStructuredSchemaUnsupported(
            ProviderError.httpStatus(400, #"{"error":{"message":"unsupported model: model-x"}}"#),
            providerName: "openai_chat"
        ))
        XCTAssertEqual(
            StructuredOutputFallback.fallbackMode(
                for: ProviderError.httpStatus(
                    400,
                    #"{"error":{"message":"response_format json_schema is unsupported"}}"#
                ),
                providerName: "openai_chat"
            ),
            .jsonObject
        )
        XCTAssertEqual(
            StructuredOutputFallback.nextFallbackMode(
                after: .jsonObject,
                from: ProviderError.httpStatus(
                    400,
                    #"{"error":{"message":"response_format json_object is not supported"}}"#
                ),
                providerName: "openai_chat"
            ),
            .promptOnly
        )
        XCTAssertNil(
            StructuredOutputFallback.nextFallbackMode(
                after: .promptOnly,
                from: ProviderError.httpStatus(
                    400,
                    #"{"error":{"message":"response_format json_object is not supported"}}"#
                ),
                providerName: "openai_chat"
            )
        )
        XCTAssertEqual(
            StructuredOutputFallback.fallbackMode(
                for: ProviderError.httpStatus(
                    400,
                    #"{"error":{"message":"Unknown parameter: 'text'"}}"#
                ),
                providerName: "openai_responses"
            ),
            .promptOnly
        )
        XCTAssertEqual(
            StructuredOutputFallback.fallbackMode(
                for: ProviderError.httpStatus(
                    400,
                    #"{"error":{"message":"Unknown parameter: 'text.format'"}}"#
                ),
                providerName: "openai_responses"
            ),
            .promptOnly
        )
        for nonResponsesProvider in ["openai_chat", "gemini_native", "anthropic_messages"] {
            XCTAssertNil(
                StructuredOutputFallback.fallbackMode(
                    for: ProviderError.httpStatus(
                        400,
                        #"{"error":{"message":"Unknown parameter: 'text'"}}"#
                    ),
                    providerName: nonResponsesProvider
                ),
                "text marker must only match openai_responses, not \(nonResponsesProvider)"
            )
        }
        XCTAssertEqual(
            StructuredOutputFallback.fallbackMode(
                for: ProviderError.httpStatus(
                    400,
                    #"{"error":{"message":"Invalid JSON payload received. Unknown name \"additionalProperties\" at 'generation_config.response_schema': Cannot find field."}}"#
                ),
                providerName: "gemini_native"
            ),
            .jsonObject
        )
        XCTAssertEqual(
            StructuredOutputFallback.fallbackMode(
                for: ProviderError.httpStatus(
                    400,
                    #"{"error":{"message":"output_config: Extra inputs are not permitted"}}"#
                ),
                providerName: "anthropic_messages"
            ),
            .promptOnly
        )
    }

    func testStructuredFallbackCapabilityKeyIsScopedByAuthContext() {
        let baseConfiguration = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "https://capability.example.com")!,
            apiKey: "key-a",
            model: "model",
            headers: ["X-Tenant": "tenant-a"]
        )
        var differentKey = baseConfiguration
        differentKey.apiKey = "key-b"
        var differentHeader = baseConfiguration
        differentHeader.headers = ["X-Tenant": "tenant-b"]

        let baseKey = StructuredOutputFallback.capabilityKey(
            providerName: "openai_chat",
            configuration: baseConfiguration,
            model: "model"
        )
        let keyScoped = StructuredOutputFallback.capabilityKey(
            providerName: "openai_chat",
            configuration: differentKey,
            model: "model"
        )
        let headerScoped = StructuredOutputFallback.capabilityKey(
            providerName: "openai_chat",
            configuration: differentHeader,
            model: "model"
        )

        XCTAssertNotEqual(baseKey, keyScoped)
        XCTAssertNotEqual(baseKey, headerScoped)
        XCTAssertFalse(baseKey.contains("key-a"))
        XCTAssertFalse(baseKey.contains("tenant-a"))
    }

    func testOpenAIResponsesTraversesReasoningMessagesAndOutputTextItems() async throws {
        let client = MockHTTPClient(json: #"""
        {
          "status": "completed",
          "output": [
            {"type": "reasoning", "summary": []},
            {
              "type": "message",
              "status": "completed",
              "content": [
                {"type": "output_text", "text": "{\"candidates\":["},
                {"type": "output_text", "text": "{\"text\":\"still needs more validation\"},"}
              ]
            },
            {
              "type": "message",
              "status": "completed",
              "content": [
                {"type": "output_text", "text": "{\"text\":\"then verify the rollout\"}]}"}
              ]
            }
          ]
        }
        """#)
        let provider = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "https://api.example.com")!,
                apiKey: "key",
                model: "model"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let request = await client.capturedRequest()
        let bodyObject = try requestBodyObject(request)
        let text = try XCTUnwrap(bodyObject["text"] as? [String: Any])
        let format = try XCTUnwrap(text["format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        XCTAssertEqual(format["strict"] as? Bool, true)
        XCTAssertEqual(bodyObject["instructions"] as? String, PromptBuilder.systemPrompt(for: .continuation))
        XCTAssertEqual(
            response.candidates.map(\.text),
            ["still needs more validation", "then verify the rollout"]
        )
    }

    func testOpenAIResponsesRejectsRefusalEvenAfterOutputText() async throws {
        let client = MockHTTPClient(json: #"""
        {
          "status": "completed",
          "output": [{
            "type": "message",
            "status": "completed",
            "content": [
              {"type": "output_text", "text": "{\"candidates\":[{\"text\":\"partial\"}]}"},
              {"type": "refusal", "refusal": "not available"}
            ]
          }]
        }
        """#)
        let provider = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "https://api.example.com")!,
                apiKey: "key",
                model: "model"
            ),
            httpClient: client
        )

        do {
            _ = try await provider.complete(llmRequest)
            XCTFail("Expected refusal to be rejected")
        } catch {
            XCTAssertEqual(
                error as? ProviderError,
                .invalidResponse("response contained a refusal")
            )
        }
    }

    func testOpenAIResponsesRejectsIncompleteBeforeParsingPartialStructuredOutput() async throws {
        let client = MockHTTPClient(json: #"""
        {
          "status": "incomplete",
          "incomplete_details": {"reason": "max_output_tokens"},
          "output": [{
            "type": "message",
            "status": "incomplete",
            "content": [{
              "type": "output_text",
              "text": "{\"candidates\":[{\"text\":\"parseable but incomplete\"}]}"
            }]
          }]
        }
        """#)
        let provider = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "https://api.example.com")!,
                apiKey: "key",
                model: "model"
            ),
            httpClient: client
        )

        do {
            _ = try await provider.complete(llmRequest)
            XCTFail("Expected incomplete response to be rejected")
        } catch {
            XCTAssertEqual(
                error as? ProviderError,
                .invalidResponse("response incomplete: max_output_tokens")
            )
        }
    }

    func testOpenAIResponsesToleratesEmptyIncompleteDetailsWhenCompleted() async throws {
        let payloads = [
            #"""
            {
              "status": "completed",
              "incomplete_details": {},
              "output": [{
                "type": "message",
                "status": "completed",
                "content": [{
                  "type": "output_text",
                  "text": "{\"candidates\":[{\"text\":\"可以继续推进\"}]}"
                }]
              }]
            }
            """#,
            #"""
            {
              "status": "completed",
              "incomplete_details": {"reason": null},
              "output_text": "{\"candidates\":[{\"text\":\"可以继续推进\"}]}"
            }
            """#,
            #"""
            {
              "status": "completed",
              "incomplete_details": {"reason": "  "},
              "output_text": "{\"candidates\":[{\"text\":\"可以继续推进\"}]}"
            }
            """#
        ]

        for payload in payloads {
            let client = MockHTTPClient(json: payload)
            let provider = OpenAIResponsesProvider(
                configuration: ProviderConfiguration(
                    kind: .openAIResponses,
                    baseURL: URL(string: "https://api.example.com")!,
                    apiKey: "key",
                    model: "model"
                ),
                httpClient: client
            )

            let response = try await provider.complete(llmRequest)
            XCTAssertEqual(response.candidates.first?.text, "可以继续推进")
        }

        let nonEmptyReasonClient = MockHTTPClient(json: #"""
        {
          "status": "completed",
          "incomplete_details": {"reason": "max_output_tokens"},
          "output_text": "{\"candidates\":[{\"text\":\"截断内容\"}]}"
        }
        """#)
        let rejectingProvider = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "https://api.example.com")!,
                apiKey: "key",
                model: "model"
            ),
            httpClient: nonEmptyReasonClient
        )
        do {
            _ = try await rejectingProvider.complete(llmRequest)
            XCTFail("Expected non-empty incomplete_details.reason to be rejected")
        } catch {
            XCTAssertEqual(
                error as? ProviderError,
                .invalidResponse("response incomplete: max_output_tokens")
            )
        }
    }

    func testOpenAIResponsesFallsBackToJSONModeWhenSchemaFormatIsUnsupported() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"error":{"message":"text.format json_schema is unsupported"}}"#, statusCode: 400),
            (json: #"{"output_text":"{\"candidates\":[{\"text\":\"fallback response\"}]}"}"#, statusCode: 200)
        ])
        let provider = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "https://responses-json-fallback.example.com")!,
                apiKey: "key",
                model: "model"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let requests = await client.capturedRequests()
        let retryBody = try requestBodyObject(requests[1])
        let text = try XCTUnwrap(retryBody["text"] as? [String: Any])
        let format = try XCTUnwrap(text["format"] as? [String: Any])

        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(format["type"] as? String, "json_object")
        XCTAssertEqual(response.diagnostics, ["structured_schema_unsupported"])
        XCTAssertEqual(response.candidates.first?.text, "fallback response")
    }

    func testOpenAIResponsesFallsBackToPromptOnlyWhenTextFieldIsUnsupported() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"error":{"message":"Unknown parameter: 'text'"}}"#, statusCode: 400),
            (json: #"{"output_text":"{\"candidates\":[{\"text\":\"prompt only fallback\"}]}"}"#, statusCode: 200)
        ])
        let provider = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "https://responses-prompt-fallback.example.com")!,
                apiKey: "key",
                model: "model"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let requests = await client.capturedRequests()
        let firstBody = try requestBodyObject(requests[0])
        let retryBody = try requestBodyObject(requests[1])

        XCTAssertEqual(requests.count, 2)
        XCTAssertNotNil(firstBody["text"] as? [String: Any])
        XCTAssertNil(retryBody["text"])
        XCTAssertEqual(response.diagnostics, ["structured_schema_unsupported"])
        XCTAssertEqual(response.candidates.first?.text, "prompt only fallback")
    }

    func testStructuredResponseNormalizerRejectsNonSchemaCandidateOutput() throws {
        let valid = #"{"candidates":[{"text":"继续推进","confidence":0.9,"reason":"ok"}]}"#
        let response = try StructuredResponseNormalizer.normalizeText(valid, task: .continuation)
        XCTAssertEqual(response.candidates.first?.text, "继续推进")

        XCTAssertThrowsError(
            try StructuredResponseNormalizer.normalizeText("继续推进", task: .continuation)
        ) { error in
            XCTAssertEqual(error as? ProviderError, .invalidResponse("structured_decode_error: invalid JSON object"))
        }
        XCTAssertThrowsError(
            try StructuredResponseNormalizer.normalizeText(#"{"text":"继续推进"}"#, task: .continuation)
        ) { error in
            XCTAssertEqual(error as? ProviderError, .invalidResponse("structured_decode_error: missing candidates"))
        }
        XCTAssertThrowsError(
            try StructuredResponseNormalizer.normalizeText(
                #"{"candidates":[{"text":123,"confidence":0.9,"reason":"bad"}]}"#,
                task: .continuation
            )
        ) { error in
            XCTAssertEqual(error as? ProviderError, .invalidResponse("structured_decode_error: candidate text is missing or not a string"))
        }
        XCTAssertThrowsError(
            try StructuredResponseNormalizer.normalizeText(
                #"{"candidates":[{"text":"继续推进","confidence":true}]}"#,
                task: .continuation
            )
        ) { error in
            XCTAssertEqual(error as? ProviderError, .invalidResponse("structured_decode_error: candidate confidence is not a number"))
        }
        XCTAssertThrowsError(
            try StructuredResponseNormalizer.normalizeText(
                #"{"candidates":[{"text":"继续推进","reason":42}]}"#,
                task: .continuation
            )
        ) { error in
            XCTAssertEqual(error as? ProviderError, .invalidResponse("structured_decode_error: candidate reason is not a string"))
        }
    }

    func testStructuredResponseNormalizerUnwrapsMarkdownCodeFencesAndToleratesExtraKeys() throws {
        let fencedCandidates = """
        ```json
        {"candidates":[{"text":"继续推进","confidence":0.9,"reason":"ok","extra_field":"ignored"}],"meta":{"model":"x"}}
        ```
        """
        let response = try StructuredResponseNormalizer.normalizeText(fencedCandidates, task: .continuation)
        XCTAssertEqual(response.candidates.count, 1)
        XCTAssertEqual(response.candidates.first?.text, "继续推进")
        XCTAssertEqual(response.candidates.first?.confidence, 0.9)
        XCTAssertEqual(response.candidates.first?.reason, "ok")

        let plainFence = """
        ```
        {"candidates":[{"text":"下一步计划"}]}
        ```
        """
        let plainResponse = try StructuredResponseNormalizer.normalizeText(plainFence, task: .continuation)
        XCTAssertEqual(plainResponse.candidates.first?.text, "下一步计划")

        let crlfDigestFence = "```JSON\r\n{\"markdown\":\"## Global Style\\n- Concise.\",\"notes\":\"extra\"}\r\n```"
        let digestResponse = try StructuredResponseNormalizer.normalizeText(crlfDigestFence, task: .contextDigest)
        XCTAssertEqual(digestResponse.candidates.first?.text, "## Global Style\n- Concise.")

        let singleLineFence = #"```json {"candidates":[{"text":"单行围栏"}]} ```"#
        let singleLineResponse = try StructuredResponseNormalizer.normalizeText(singleLineFence, task: .continuation)
        XCTAssertEqual(singleLineResponse.candidates.first?.text, "单行围栏")

        XCTAssertThrowsError(
            try StructuredResponseNormalizer.normalizeText("```json\n\n```", task: .continuation)
        ) { error in
            XCTAssertEqual(error as? ProviderError, .invalidResponse("structured_decode_error: empty text content"))
        }
    }

    func testStructuredResponseNormalizerParsesContextDigestMarkdownObject() throws {
        let response = try StructuredResponseNormalizer.normalizeText(
            "{\"markdown\":\"## Global Style\\n- Concise.\"}",
            task: .contextDigest
        )

        XCTAssertEqual(response.candidates.first?.text, "## Global Style\n- Concise.")
    }

    func testGeminiRequestIncludesStructuredResponseSchema() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let content = #"{"candidates":[{"text":"继续推进","confidence":0.9,"reason":"ok"}]}"#
        let escaped = content.replacingOccurrences(of: "\"", with: "\\\"")
        let client = MockHTTPClient(json: #"{"candidates":[{"content":{"parts":[{"text":"\#(escaped)"}]}}]}"#)
        let provider = GeminiNativeProvider(
            configuration: ProviderConfiguration(
                kind: .geminiNative,
                baseURL: URL(string: "https://generativelanguage.googleapis.com?tenant=knowtype")!,
                apiKey: "key",
                model: "gemini-test"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let request = await client.capturedRequest()
        let bodyObject = try requestBodyObject(request)
        let generationConfig = try XCTUnwrap(bodyObject["generationConfig"] as? [String: Any])
        let responseSchema = try XCTUnwrap(generationConfig["responseSchema"] as? [String: Any])
        let systemInstruction = try XCTUnwrap(bodyObject["systemInstruction"] as? [String: Any])
        let systemParts = try XCTUnwrap(systemInstruction["parts"] as? [[String: Any]])
        let contents = try XCTUnwrap(bodyObject["contents"] as? [[String: Any]])
        let parts = try XCTUnwrap(contents.first?["parts"] as? [[String: Any]])
        let userText = try XCTUnwrap(parts.first?["text"] as? String)
        let requestURL = try XCTUnwrap(request?.url)
        let components = try XCTUnwrap(URLComponents(url: requestURL, resolvingAgainstBaseURL: false))

        XCTAssertEqual(request?.value(forHTTPHeaderField: "x-goog-api-key"), "key")
        XCTAssertEqual(generationConfig["responseMimeType"] as? String, "application/json")
        XCTAssertEqual(
            generationConfig["maxOutputTokens"] as? Int,
            LLMOutputContract.maxOutputTokens(for: llmRequest)
        )
        XCTAssertNil(responseSchema["additionalProperties"])
        XCTAssertFalse(Self.containsKey("additionalProperties", in: responseSchema))
        XCTAssertEqual(systemParts.first?["text"] as? String, PromptBuilder.systemPrompt(for: .continuation))
        XCTAssertEqual(userText, try PromptBuilder.userPayload(for: llmRequest))
        XCTAssertEqual(components.path, "/v1beta/models/gemini-test:generateContent")
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            }),
            ["tenant": "knowtype"]
        )
        XCTAssertEqual(response.candidates.first?.text, "继续推进")
    }

    func testAnthropicRequestIncludesStructuredOutputConfig() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let content = #"{"candidates":[{"text":"继续推进","confidence":0.9,"reason":"ok"}]}"#
        let escaped = content.replacingOccurrences(of: "\"", with: "\\\"")
        let client = MockHTTPClient(json: #"{"content":[{"type":"text","text":"\#(escaped)"}]}"#)
        let provider = AnthropicMessagesProvider(
            configuration: ProviderConfiguration(
                kind: .anthropicMessages,
                baseURL: URL(string: "https://api.anthropic.com")!,
                apiKey: "key",
                model: "claude-test"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let request = await client.capturedRequest()
        let bodyObject = try requestBodyObject(request)
        let outputConfig = try XCTUnwrap(bodyObject["output_config"] as? [String: Any])
        let format = try XCTUnwrap(outputConfig["format"] as? [String: Any])

        XCTAssertEqual(Set(format.keys), ["type", "schema"])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        XCTAssertNotNil(format["schema"] as? [String: Any])
        XCTAssertNil(format["name"])
        XCTAssertNil(format["description"])
        XCTAssertNil(format["strict"])
        XCTAssertEqual(
            bodyObject["max_tokens"] as? Int,
            LLMOutputContract.maxOutputTokens(for: llmRequest)
        )
        XCTAssertEqual(bodyObject["system"] as? String, PromptBuilder.systemPrompt(for: .continuation))
        XCTAssertNil(bodyObject["temperature"])
        XCTAssertNil(bodyObject["top_p"])
        XCTAssertNil(bodyObject["top_k"])
        XCTAssertEqual(response.candidates.first?.text, "继续推进")
    }

    func testAnthropicDiagnosticUsesSamplingFreeCompletionRequestBuilder() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let content = #"{"candidates":[{"text":" continues safely","confidence":0.9,"reason":"ok"}]}"#
        let escaped = content.replacingOccurrences(of: "\"", with: "\\\"")
        let client = MockHTTPClient(json: #"{"content":[{"type":"text","text":"\#(escaped)"}]}"#)
        let configuration = ProviderConfiguration(
            kind: .anthropicMessages,
            baseURL: URL(string: "https://api.anthropic.com")!,
            apiKey: "key",
            model: "claude-haiku-4-5-20251001"
        )
        let diagnostic = ProviderConnectionDiagnostic(providerBuilder: { configuration in
            AnthropicMessagesProvider(configuration: configuration, httpClient: client)
        })

        _ = try await diagnostic.test(configuration: configuration)
        let bodyObject = try requestBodyObject(await client.capturedRequest())

        XCTAssertNil(bodyObject["temperature"])
        XCTAssertNil(bodyObject["top_p"])
        XCTAssertNil(bodyObject["top_k"])
        XCTAssertNotNil(bodyObject["output_config"])
    }

    func testOpenAICompatibleBaseURLMayIncludeV1() async throws {
        let content = #"{"candidates":[{"text":"还有进一步优化空间"}]}"#
        let client = MockHTTPClient(json: #"{"choices":[{"message":{"content":"\#(content.replacingOccurrences(of: "\"", with: "\\\""))"}}]}"#)
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "https://api.example.com/v1")!,
                model: "model"
            ),
            httpClient: client
        )

        _ = try await provider.complete(llmRequest)
        let request = await client.capturedRequest()

        XCTAssertEqual(request?.url?.absoluteString, "https://api.example.com/v1/chat/completions")
    }

    func testOpenAICompatibleBaseURLPreservesQueryAfterEndpointPath() async throws {
        let content = #"{"candidates":[{"text":"query-compatible"}]}"#
        let client = MockHTTPClient(json: #"{"choices":[{"message":{"content":"\#(content.replacingOccurrences(of: "\"", with: "\\\""))"}}]}"#)
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "https://proxy.example.com/v1?tenant=knowtype")!,
                model: "model"
            ),
            httpClient: client
        )

        _ = try await provider.complete(llmRequest)
        let request = await client.capturedRequest()

        XCTAssertEqual(
            request?.url?.absoluteString,
            "https://proxy.example.com/v1/chat/completions?tenant=knowtype"
        )
    }

    func testPlainTextContextDigestPreservesFullMarkdownAsOneCandidate() throws {
        let markdown = """
        ## Global Style
        - Uses concise text.

        ## App Habits
        - TextEdit: writes short notes.
        """

        let response = try ResponseNormalizer.normalizeText(markdown, preservePlainText: true)

        XCTAssertEqual(response.candidates.count, 1)
        XCTAssertEqual(response.candidates.first?.text, markdown)
    }

    func testOpenAIChatDiscoversBlankModelBeforeCompletion() async throws {
        let content = #"{"candidates":[{"text":"本地模型返回的续写"}]}"#
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"object":"list","data":[{"id":"local-model-a"},{"id":"local-model-b"}]}"#, statusCode: 200),
            (json: #"{"choices":[{"message":{"content":"\#(content.replacingOccurrences(of: "\"", with: "\\\""))"}}]}"#, statusCode: 200)
        ])
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "http://localhost:8000/v1")!,
                apiKey: "local-key",
                model: " \n ",
                headers: ["X-Local-Runtime": "1"]
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let requests = await client.capturedRequests()

        XCTAssertEqual(response.candidates.first?.text, "本地模型返回的续写")
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.first?.httpMethod, "GET")
        XCTAssertEqual(requests.first?.url?.absoluteString, "http://localhost:8000/v1/models")
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer local-key")
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "X-Local-Runtime"), "1")
        XCTAssertEqual(requests.last?.url?.absoluteString, "http://localhost:8000/v1/chat/completions")
        let body = try XCTUnwrap(requests.last?.httpBody)
        let bodyObject = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(bodyObject["model"] as? String, "local-model-a")
    }

    func testOpenAIChatDiscoverySkipsClearlyNonCompletionModels() async throws {
        let content = #"{"candidates":[{"text":"completion model response"}]}"#
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"data":[{"id":"gpt-image-2"},{"id":"text-embedding-3-small"},{"id":"nomic-embed-text"},{"id":"mxbai-embed-large"},{"id":"local-chat-model"}]}"#, statusCode: 200),
            (json: #"{"choices":[{"message":{"content":"\#(content.replacingOccurrences(of: "\"", with: "\\\""))"}}]}"#, statusCode: 200)
        ])
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "http://localhost:8000/v1")!,
                model: ""
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let requests = await client.capturedRequests()
        let body = try XCTUnwrap(requests.last?.httpBody)
        let bodyObject = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])

        XCTAssertEqual(response.candidates.first?.text, "completion model response")
        XCTAssertEqual(bodyObject["model"] as? String, "local-chat-model")
    }

    func testOpenAIModelDiscoveryAllowsEmbedSubstringInCompletionModelName() async throws {
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"data":[{"id":"embedded-chat-model"},{"id":"local-chat-model"}]}"#, statusCode: 200)
        ])
        let discovery = OpenAICompatibleModelDiscovery(httpClient: client)

        let model = try await discovery.resolvedModel(
            for: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "http://localhost:8000")!,
                model: ""
            )
        )

        XCTAssertEqual(model, "embedded-chat-model")
    }

    func testOpenAIChatDiscoveryNormalizesTrailingV1BaseURL() async throws {
        let content = #"{"candidates":[{"text":"local continuation"}]}"#
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"object":"list","data":[{"id":"local-model"}]}"#, statusCode: 200),
            (json: #"{"choices":[{"message":{"content":"\#(content.replacingOccurrences(of: "\"", with: "\\\""))"}}]}"#, statusCode: 200)
        ])
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "http://localhost:8000/v1/")!,
                model: ""
            ),
            httpClient: client
        )

        _ = try await provider.complete(llmRequest)
        let requests = await client.capturedRequests()

        XCTAssertEqual(requests.compactMap { $0.url?.absoluteString }, [
            "http://localhost:8000/v1/models",
            "http://localhost:8000/v1/chat/completions"
        ])
    }

    func testOpenAIResponsesDiscoversPlaceholderModelBeforeCompletion() async throws {
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"data":[{"id":"responses-local-model"}]}"#, statusCode: 200),
            (json: #"{"output_text":"{\"candidates\":[{\"text\":\"response continuation\"}]}"}"#, statusCode: 200)
        ])
        let provider = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "http://localhost:8000")!,
                model: "<model-id>"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let requests = await client.capturedRequests()

        XCTAssertEqual(response.candidates.first?.text, "response continuation")
        XCTAssertEqual(requests.compactMap { $0.url?.path }, ["/v1/models", "/v1/responses"])
        let body = try XCTUnwrap(requests.last?.httpBody)
        let bodyObject = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(bodyObject["model"] as? String, "responses-local-model")
    }

    func testOpenAIModelDiscoveryRejectsRemoteBlankModel() async throws {
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"data":[{"id":"should-not-be-used"}]}"#, statusCode: 200)
        ])
        let discovery = OpenAICompatibleModelDiscovery(httpClient: client)

        do {
            _ = try await discovery.resolvedModel(
                for: ProviderConfiguration(
                    kind: .openAIChat,
                    baseURL: URL(string: "https://api.openai.com")!,
                    apiKey: "remote-key",
                    model: " \n "
                )
            )
            XCTFail("Expected remote blank model discovery to be rejected")
        } catch {
            XCTAssertEqual(
                error as? ProviderError,
                .invalidResponse("model is required for remote OpenAI-compatible providers")
            )
        }

        let requests = await client.capturedRequests()
        XCTAssertTrue(requests.isEmpty)
    }

    func testOpenAIModelDiscoveryCacheIsScopedByAPIKey() async throws {
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"data":[{"id":"model-for-key-a"}]}"#, statusCode: 200),
            (json: #"{"data":[{"id":"model-for-key-b"}]}"#, statusCode: 200)
        ])
        let discovery = OpenAICompatibleModelDiscovery(httpClient: client)
        let baseConfiguration = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "http://localhost:8000")!,
            model: ""
        )

        var keyAConfiguration = baseConfiguration
        keyAConfiguration.apiKey = "key-a"
        var keyBConfiguration = baseConfiguration
        keyBConfiguration.apiKey = "key-b"

        let first = try await discovery.resolvedModel(for: keyAConfiguration)
        let second = try await discovery.resolvedModel(for: keyBConfiguration)
        let cachedFirst = try await discovery.resolvedModel(for: keyAConfiguration)
        let requests = await client.capturedRequests()

        XCTAssertEqual(first, "model-for-key-a")
        XCTAssertEqual(second, "model-for-key-b")
        XCTAssertEqual(cachedFirst, "model-for-key-a")
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.map { $0.value(forHTTPHeaderField: "Authorization") }, [
            "Bearer key-a",
            "Bearer key-b"
        ])
    }

    func testOpenAIModelDiscoveryThrowsForEmptyModelList() async throws {
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"object":"list","data":[]}"#, statusCode: 200)
        ])
        let discovery = OpenAICompatibleModelDiscovery(httpClient: client)

        do {
            _ = try await discovery.resolvedModel(
                for: ProviderConfiguration(
                    kind: .openAIChat,
                    baseURL: URL(string: "http://localhost:8000")!,
                    model: ""
                )
            )
            XCTFail("Expected empty model discovery to throw")
        } catch {
            XCTAssertEqual(error as? ProviderError, .invalidResponse("empty models data"))
        }
    }

    func testOpenAIModelDiscoveryThrowsWhenOnlyNonCompletionModelsExist() async throws {
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"data":[{"id":"gpt-image-2"},{"id":"text-embedding-3-small"},{"id":"nomic-embed-text"},{"id":"mxbai-embed-large"}]}"#, statusCode: 200)
        ])
        let discovery = OpenAICompatibleModelDiscovery(httpClient: client)

        do {
            _ = try await discovery.resolvedModel(
                for: ProviderConfiguration(
                    kind: .openAIChat,
                    baseURL: URL(string: "http://localhost:8000")!,
                    model: ""
                )
            )
            XCTFail("Expected non-completion model discovery to throw")
        } catch {
            XCTAssertEqual(error as? ProviderError, .invalidResponse("no completion-capable models data"))
        }
    }

    func testOpenAIModelDiscoveryThrowsForHTTPError() async throws {
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"error":"model list unavailable"}"#, statusCode: 503)
        ])
        let discovery = OpenAICompatibleModelDiscovery(httpClient: client)

        do {
            _ = try await discovery.resolvedModel(
                for: ProviderConfiguration(
                    kind: .openAIChat,
                    baseURL: URL(string: "http://localhost:8000")!,
                    model: "{{model}}"
                )
            )
            XCTFail("Expected HTTP model discovery failure to throw")
        } catch {
            XCTAssertEqual(error as? ProviderError, .httpStatus(503, #"{"error":"model list unavailable"}"#))
        }
    }

    func testOpenAIProviderRequestThrowsForInvalidModelDiscoveryJSON() async throws {
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"data":"not a model array"}"#, statusCode: 200)
        ])
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "http://localhost:8000")!,
                model: "placeholder"
            ),
            httpClient: client
        )

        do {
            _ = try await provider.complete(llmRequest)
            XCTFail("Expected invalid discovery JSON to throw before completion")
        } catch {
            XCTAssertEqual(error as? ProviderError, .invalidResponse("missing models data"))
        }

        let requests = await client.capturedRequests()
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.url?.path, "/v1/models")
    }

    func testAnthropicMessagesUsesNativeHeadersAndDeduplicatesV1BasePath() async throws {
        let client = MockHTTPClient(json: #"{"content":[{"type":"text","text":"{\"candidates\":[{\"text\":\"could be simplified further\"}]}"}]}"#)
        let provider = AnthropicMessagesProvider(
            configuration: ProviderConfiguration(
                kind: .anthropicMessages,
                baseURL: URL(string: "https://api.anthropic.com/v1")!,
                apiKey: "anthropic-key",
                model: "claude"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let request = await client.capturedRequest()

        XCTAssertEqual(request?.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "x-api-key"), "anthropic-key")
        XCTAssertEqual(response.candidates.first?.text, "could be simplified further")
    }

    func testGeminiNativeMapsGenerateContentEndpoint() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let client = MockHTTPClient(json: #"{"candidates":[{"content":{"parts":[{"text":"{\"candidates\":[{\"text\":\"需要先验证核心假设\"}]}"}]}}]}"#)
        let provider = GeminiNativeProvider(
            configuration: ProviderConfiguration(
                kind: .geminiNative,
                baseURL: URL(string: "https://generativelanguage.googleapis.com")!,
                apiKey: "gemini-key",
                model: "gemini-pro"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let request = await client.capturedRequest()

        XCTAssertEqual(request?.url?.path, "/v1beta/models/gemini-pro:generateContent")
        XCTAssertNil(request?.url?.query)
        XCTAssertEqual(request?.value(forHTTPHeaderField: "x-goog-api-key"), "gemini-key")
        XCTAssertEqual(response.candidates.first?.text, "需要先验证核心假设")
    }

    func testOllamaNativeParsesMessageContent() async throws {
        let client = MockHTTPClient(json: #"{"message":{"role":"assistant","content":"{\"candidates\":[{\"text\":\"may introduce extra complexity\"}]}"},"done":true}"#)
        let provider = OllamaNativeProvider(
            configuration: ProviderConfiguration(
                kind: .ollamaNative,
                baseURL: URL(string: "http://localhost:11434")!,
                model: "llama"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let request = await client.capturedRequest()
        let bodyObject = try requestBodyObject(request)
        let messages = try XCTUnwrap(bodyObject["messages"] as? [[String: Any]])

        XCTAssertEqual(request?.url?.absoluteString, "http://localhost:11434/api/chat")
        XCTAssertEqual(bodyObject["format"] as? String, "json")
        XCTAssertEqual(messages.first?["content"] as? String, PromptBuilder.systemPrompt(for: .continuation))
        XCTAssertEqual(response.candidates.first?.text, "may introduce extra complexity")
    }

    func testCustomHTTPTemplateAndResponsePath() async throws {
        let client = MockHTTPClient(json: #"{"result":{"items":[{"text":"核心假设还需要进一步验证"}]}}"#)
        let provider = CustomHTTPProvider(
            configuration: ProviderConfiguration(
                kind: .customHTTP,
                baseURL: URL(string: "https://custom.example/infer")!,
                apiKey: "custom-key",
                model: "custom",
                customBodyTemplate: #"{"task":"{{task}}","prefix":"{{locked_prefix}}","n":{{max_candidates}}}"#,
                customResponsePath: "result.items"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let request = await client.capturedRequest()
        let body = String(data: request?.httpBody ?? Data(), encoding: .utf8)

        XCTAssertEqual(body, #"{"task":"continuation","prefix":"我觉得这个方案","n":3}"#)
        XCTAssertEqual(response.candidates.first?.text, "核心假设还需要进一步验证")
    }

    func testCustomHTTPTemplateDoesNotRescanReplacementTextAndIsDeterministic() async throws {
        let responseJSON = #"{"candidates":[{"text":"继续"}]}"#
        let client = SequencedMockHTTPClient(responses: [
            (json: responseJSON, statusCode: 200),
            (json: responseJSON, statusCode: 200)
        ])
        let provider = CustomHTTPProvider(
            configuration: ProviderConfiguration(
                kind: .customHTTP,
                baseURL: URL(string: "https://custom.example/infer")!,
                model: "custom",
                customBodyTemplate: #"{"raw":"{{raw_input}}","prefix":"{{locked_prefix}}","request":{{request_json}}}"#,
                customResponsePath: "candidates"
            ),
            httpClient: client
        )
        var firstDocuments: [String: String] = [:]
        firstDocuments["B.md"] = "second"
        firstDocuments["A.md"] = "first"
        var secondDocuments: [String: String] = [:]
        secondDocuments["A.md"] = "first"
        secondDocuments["B.md"] = "second"
        let rawInput = "literal {{task}} {{locale}} {{request_json}}"
        let lockedPrefix = "prefix {{raw_input}}"

        for documents in [firstDocuments, secondDocuments] {
            _ = try await provider.complete(
                LLMRequest(
                    task: .continuation,
                    lockedPrefix: lockedPrefix,
                    rawInput: rawInput,
                    locale: .mixed,
                    contextDocuments: documents
                )
            )
        }

        let requests = await client.capturedRequests()
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].httpBody, requests[1].httpBody)
        let bodyObject = try requestBodyObject(requests[0])
        let embeddedRequest = try XCTUnwrap(bodyObject["request"] as? [String: Any])
        XCTAssertEqual(bodyObject["raw"] as? String, rawInput)
        XCTAssertEqual(bodyObject["prefix"] as? String, lockedPrefix)
        XCTAssertEqual(embeddedRequest["rawInput"] as? String, rawInput)
        XCTAssertEqual(embeddedRequest["lockedPrefix"] as? String, lockedPrefix)
    }

    func testCustomHTTPTemplateRejectsUnknownAndUnclosedPlaceholders() async throws {
        for (template, expectedError) in [
            (#"{"value":"{{unknown}}"}"#, ProviderError.invalidTemplate("unknown placeholder: unknown")),
            (#"{"value":"{{raw_input"}"#, ProviderError.invalidTemplate("unclosed placeholder"))
        ] {
            let client = MockHTTPClient(json: #"{"candidates":[]}"#)
            let provider = CustomHTTPProvider(
                configuration: ProviderConfiguration(
                    kind: .customHTTP,
                    baseURL: URL(string: "https://custom.example/infer")!,
                    model: "custom",
                    customBodyTemplate: template,
                    customResponsePath: "candidates"
                ),
                httpClient: client
            )

            do {
                _ = try await provider.complete(llmRequest)
                XCTFail("Expected invalid template to be rejected")
            } catch {
                XCTAssertEqual(error as? ProviderError, expectedError)
            }
            let capturedRequest = await client.capturedRequest()
            XCTAssertNil(capturedRequest)
        }
    }

    func testAdapterRejectsLogicalBudgetBeforeTransport() async throws {
        let client = MockHTTPClient(json: #"{"candidates":[{"text":"should not send"}]}"#)
        let provider = CustomHTTPProvider(
            configuration: ProviderConfiguration(
                kind: .customHTTP,
                baseURL: URL(string: "https://custom.example/infer")!,
                model: "custom",
                customBodyTemplate: "{}"
            ),
            httpClient: client
        )

        do {
            _ = try await provider.complete(
                LLMRequest(task: .continuation, rawInput: String(repeating: "界", count: 4_097))
            )
            XCTFail("expected local budget rejection")
        } catch let error as ProviderRequestBudgetError {
            XCTAssertEqual(error.component, "raw_input")
        }
        let capturedRequest = await client.capturedRequest()
        XCTAssertNil(capturedRequest)
    }

    func testOpenAIAdaptersRejectLogicalBudgetBeforeModelDiscoveryOrHTTP() async throws {
        let environment = """
        # KnowType Environment

        <!-- KNOWTYPE:BEGIN GENERATED -->
        \(String(repeating: "g", count: 3_500))
        <!-- KNOWTYPE:END GENERATED -->

        ## User Notes
        \(String(repeating: "u", count: 3_500))
        """
        let oversized = LLMRequest(
            task: .continuation,
            lockedPrefix: String(repeating: "l", count: 4_000),
            rawInput: String(repeating: "r", count: 4_000),
            appContext: String(repeating: "a", count: 4_000),
            contextDocuments: [
                "ENV.md": environment,
                "CORRECTION.md": String(repeating: "c", count: 4_000),
                "LEXICAL_PROFILE.md": String(repeating: "x", count: 6_000),
                "AI_FEEDBACK.md": String(repeating: "f", count: 4_000)
            ]
        )
        let chatClient = MockHTTPClient(json: #"{"choices":[]}"#)
        let chatDiscovery = CountingModelDiscovery()
        let chat = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "https://api.example.com")!,
                model: "model"
            ),
            httpClient: chatClient,
            modelDiscovery: chatDiscovery
        )
        do {
            _ = try await chat.complete(oversized)
            XCTFail("expected local budget rejection")
        } catch let error as ProviderRequestBudgetError {
            XCTAssertEqual(error.component, "logical_payload")
        }
        XCTAssertEqual(chatDiscovery.callCount, 0)
        let chatRequest = await chatClient.capturedRequest()
        XCTAssertNil(chatRequest)

        let responsesClient = MockHTTPClient(json: #"{"output":[]}"#)
        let responsesDiscovery = CountingModelDiscovery()
        let responses = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "https://api.example.com")!,
                model: "model"
            ),
            httpClient: responsesClient,
            modelDiscovery: responsesDiscovery
        )
        do {
            _ = try await responses.complete(oversized)
            XCTFail("expected local budget rejection")
        } catch let error as ProviderRequestBudgetError {
            XCTAssertEqual(error.component, "logical_payload")
        }
        XCTAssertEqual(responsesDiscovery.callCount, 0)
        let responsesRequest = await responsesClient.capturedRequest()
        XCTAssertNil(responsesRequest)
    }

    // MARK: - Batch 2 Regression Tests

    func testJSONValueTypingDistinguishesBooleansFromZeroAndOneOnDarwin() throws {
        let json = #"{"zero":0,"one":1,"oneFloat":1.0,"frac":0.5,"neg":-1,"trueVal":true,"falseVal":false,"str":"1","nullVal":null}"#
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])

        XCTAssertFalse(JSONValueTyping.isBoolean(raw["zero"]!))
        XCTAssertFalse(JSONValueTyping.isBoolean(raw["one"]!))
        XCTAssertFalse(JSONValueTyping.isBoolean(raw["oneFloat"]!))
        XCTAssertFalse(JSONValueTyping.isBoolean(raw["frac"]!))
        XCTAssertFalse(JSONValueTyping.isBoolean(raw["neg"]!))
        XCTAssertTrue(JSONValueTyping.isBoolean(raw["trueVal"]!))
        XCTAssertTrue(JSONValueTyping.isBoolean(raw["falseVal"]!))
        XCTAssertFalse(JSONValueTyping.isBoolean(raw["str"]!))
        XCTAssertFalse(JSONValueTyping.isBoolean(raw["nullVal"]!))

        XCTAssertEqual(JSONValueTyping.booleanValue(raw["trueVal"]!), true)
        XCTAssertEqual(JSONValueTyping.booleanValue(raw["falseVal"]!), false)
        XCTAssertNil(JSONValueTyping.booleanValue(raw["zero"]!))
        XCTAssertNil(JSONValueTyping.booleanValue(raw["one"]!))
        XCTAssertNil(JSONValueTyping.booleanValue(raw["oneFloat"]!))

        XCTAssertEqual(JSONValueTyping.finiteDouble(raw["zero"]!), 0.0)
        XCTAssertEqual(JSONValueTyping.finiteDouble(raw["one"]!), 1.0)
        XCTAssertEqual(JSONValueTyping.finiteDouble(raw["oneFloat"]!), 1.0)
        XCTAssertEqual(JSONValueTyping.finiteDouble(raw["frac"]!), 0.5)
        XCTAssertEqual(JSONValueTyping.finiteDouble(raw["neg"]!), -1.0)
        XCTAssertNil(JSONValueTyping.finiteDouble(raw["trueVal"]!))
        XCTAssertNil(JSONValueTyping.finiteDouble(raw["falseVal"]!))
        XCTAssertNil(JSONValueTyping.finiteDouble(raw["str"]!))
        XCTAssertNil(JSONValueTyping.finiteDouble(raw["nullVal"]!))
        XCTAssertNil(JSONValueTyping.finiteDouble(Double.nan))
        XCTAssertNil(JSONValueTyping.finiteDouble(Double.infinity))
    }

    func testStructuredResponseNormalizerHandlesZeroOneNullAndRejectsBooleanConfidence() throws {
        let valid = #"""
        {"candidates":[
          {"text":"zero","confidence":0,"reason":null},
          {"text":"one","confidence":1,"reason":"ok"},
          {"text":"oneFloat","confidence":1.0,"reason":"float"},
          {"text":"nullConf","confidence":null,"reason":null}
        ]}
        """#
        let response = try StructuredResponseNormalizer.normalizeText(valid, task: .continuation)
        XCTAssertEqual(response.candidates.count, 4)
        XCTAssertEqual(response.candidates[0], LLMCandidate(text: "zero", confidence: 0.0, reason: nil))
        XCTAssertEqual(response.candidates[1], LLMCandidate(text: "one", confidence: 1.0, reason: "ok"))
        XCTAssertEqual(response.candidates[2], LLMCandidate(text: "oneFloat", confidence: 1.0, reason: "float"))
        XCTAssertEqual(response.candidates[3], LLMCandidate(text: "nullConf", confidence: nil, reason: nil))

        for badBool in ["true", "false"] {
            XCTAssertThrowsError(
                try StructuredResponseNormalizer.normalizeText(
                    #"{"candidates":[{"text":"bad","confidence":\#(badBool),"reason":"x"}]}"#,
                    task: .continuation
                )
            ) { error in
                XCTAssertEqual(
                    error as? ProviderError,
                    .invalidResponse("structured_decode_error: candidate confidence is not a number")
                )
            }
        }
    }

    func testResponseNormalizerRejectsBooleanConfidenceAndPreservesTrailingTokens() throws {
        let raw = try JSONSerialization.jsonObject(
            with: Data(#"{"candidates":[{"text":"a","confidence":0},{"text":"b","confidence":1},{"text":"c","confidence":true}]}"#.utf8)
        )
        let parsed = try XCTUnwrap(ResponseNormalizer.candidates(from: raw))
        XCTAssertEqual(parsed[0].confidence, 0.0)
        XCTAssertEqual(parsed[1].confidence, 1.0)
        XCTAssertNil(parsed[2].confidence)

        let plain = """
        1. P99
        - (MVP)
        2、HTTP/2.
        * 3.14 seconds
        (4) -5 degrees
        2026 roadmap
        """
        let normalized = try ResponseNormalizer.normalizeText(plain)
        XCTAssertEqual(
            normalized.candidates.map(\.text),
            ["P99", "(MVP)", "HTTP/2.", "3.14 seconds", "-5 degrees", "2026 roadmap"]
        )
    }

    func test429StructuredBodyAcceptsZeroAndOneWhileRejectingBooleans() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        for value in ["0", "1", "1.0"] {
            let body = Data(#"{"error":{"reset_seconds":\#(value)}}"#.utf8)
            XCTAssertEqual(
                retryAfterSeconds(headerValue: nil, responseBody: body, now: now),
                1,
                "Numeric reset_seconds=\(value) must not be misclassified as Bool"
            )
        }
        for value in ["true", "false"] {
            let body = Data(#"{"error":{"reset_seconds":\#(value)}}"#.utf8)
            XCTAssertNil(
                retryAfterSeconds(headerValue: nil, responseBody: body, now: now),
                "Boolean reset_seconds=\(value) must be rejected"
            )
        }
    }

    func testLLMOutputContractSchemasAndDynamicMaxOutputTokens() {
        for task in [LLMTask.contextDigest, .correction, .continuation] {
            let geminiSchema = LLMOutputContract.geminiResponseSchema(for: task)
            XCTAssertFalse(
                Self.containsKey("additionalProperties", in: geminiSchema),
                "Gemini schema for \(task) must recursively strip additionalProperties"
            )
            let anthropicConfig = LLMOutputContract.anthropicOutputConfig(for: task)
            let format = anthropicConfig["format"] as? [String: Any]
            XCTAssertEqual(format.map { Set($0.keys) }, ["type", "schema"])
            XCTAssertEqual(format?["type"] as? String, "json_schema")
        }

        XCTAssertEqual(
            LLMOutputContract.maxOutputTokens(for: LLMRequest(task: .contextDigest, maxCandidates: 1)),
            4_096
        )

        let corr1 = LLMOutputContract.maxOutputTokens(for: LLMRequest(task: .correction, maxCandidates: 1))
        let corr3 = LLMOutputContract.maxOutputTokens(for: LLMRequest(task: .correction, maxCandidates: 3))
        let corr20 = LLMOutputContract.maxOutputTokens(for: LLMRequest(task: .correction, maxCandidates: 20))
        XCTAssertEqual(corr1, 512)
        XCTAssertGreaterThan(corr3, corr1)
        XCTAssertEqual(corr20, 1_536)

        let contShort1 = LLMOutputContract.maxOutputTokens(for: LLMRequest(task: .continuation, maxCandidates: 1, lengthLevel: .short))
        let contShort3 = LLMOutputContract.maxOutputTokens(for: LLMRequest(task: .continuation, maxCandidates: 3, lengthLevel: .short))
        let contMed3 = LLMOutputContract.maxOutputTokens(for: LLMRequest(task: .continuation, maxCandidates: 3, lengthLevel: .medium))
        let contLong3 = LLMOutputContract.maxOutputTokens(for: LLMRequest(task: .continuation, maxCandidates: 3, lengthLevel: .long))
        let contLong10 = LLMOutputContract.maxOutputTokens(for: LLMRequest(task: .continuation, maxCandidates: 10, lengthLevel: .long))
        XCTAssertEqual(contShort1, 352)
        XCTAssertLessThan(contShort3, contMed3)
        XCTAssertLessThan(contMed3, contLong3)
        XCTAssertEqual(contLong10, 2_048)
    }

    func testStructuredFallbackCapabilityKeyHashesURLQueryAndUserInfo() {
        let configA = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "https://user:secretpass@proxy.example.com/v1?api_key=token-a")!,
            apiKey: "key",
            model: "model"
        )
        let configB = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "https://user:secretpass@proxy.example.com/v1?api_key=token-b")!,
            apiKey: "key",
            model: "model"
        )
        let configC = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "https://other:secretpass@proxy.example.com/v1?api_key=token-a")!,
            apiKey: "key",
            model: "model"
        )

        let keyA = StructuredOutputFallback.capabilityKey(providerName: "openai_chat", configuration: configA, model: "model")
        let keyB = StructuredOutputFallback.capabilityKey(providerName: "openai_chat", configuration: configB, model: "model")
        let keyC = StructuredOutputFallback.capabilityKey(providerName: "openai_chat", configuration: configC, model: "model")

        XCTAssertNotEqual(keyA, keyB)
        XCTAssertNotEqual(keyA, keyC)
        XCTAssertFalse(keyA.contains("secretpass"))
        XCTAssertFalse(keyA.contains("token-a"))
        XCTAssertFalse(keyA.contains("user:"))
    }

    func testGeminiSanitizesModelPrefixEncodesSlashDeduplicatesV1BetaAndRejectsTraversal() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let content = #"{"candidates":[{"text":"ok"}]}"#
        let escaped = content.replacingOccurrences(of: "\"", with: "\\\"")
        let okJSON = #"{"candidates":[{"content":{"parts":[{"text":"\#(escaped)"}]}}]}"#

        let client1 = MockHTTPClient(json: okJSON)
        let prefixed = GeminiNativeProvider(
            configuration: ProviderConfiguration(
                kind: .geminiNative,
                baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta")!,
                apiKey: "gem-key",
                model: "  models/gemini-2.5-flash \n"
            ),
            httpClient: client1
        )
        _ = try await prefixed.complete(llmRequest)
        let req1 = await client1.capturedRequest()
        XCTAssertEqual(req1?.url?.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent")

        let client2 = MockHTTPClient(json: okJSON)
        let slashed = GeminiNativeProvider(
            configuration: ProviderConfiguration(
                kind: .geminiNative,
                baseURL: URL(string: "https://proxy.example.com/gemini/v1beta/")!,
                apiKey: "gem-key",
                model: "org/custom-model"
            ),
            httpClient: client2
        )
        _ = try await slashed.complete(llmRequest)
        let req2 = await client2.capturedRequest()
        XCTAssertEqual(req2?.url?.absoluteString, "https://proxy.example.com/gemini/v1beta/models/org%2Fcustom-model:generateContent")

        for invalidModel in ["", "   ", "models/", ".", "..", "models/.", "models/..", "../secret", "a/../b"] {
            let badClient = MockHTTPClient(json: okJSON)
            let badProvider = GeminiNativeProvider(
                configuration: ProviderConfiguration(
                    kind: .geminiNative,
                    baseURL: URL(string: "https://generativelanguage.googleapis.com")!,
                    apiKey: "gem-key",
                    model: invalidModel
                ),
                httpClient: badClient
            )
            do {
                _ = try await badProvider.complete(llmRequest)
                XCTFail("Expected invalid Gemini model '\(invalidModel)' to throw")
            } catch let error as ProviderError {
                XCTAssertEqual(error, .invalidResponse("invalid Gemini model identifier"))
            }
            let captured = await badClient.capturedRequest()
            XCTAssertNil(captured)
        }
    }

    func testGeminiSkipsThoughtPartsAndConcatenatesMultipleTextParts() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let client = MockHTTPClient(json: #"""
        {
          "candidates": [{
            "content": {
              "parts": [
                {"thought": true, "text": "internal chain of thought"},
                {"text": "{\"candidates\":["},
                {"thought": false, "text": "{\"text\":\"final suffix\",\"confidence\":0.8}]}"}
              ]
            }
          }]
        }
        """#)
        let provider = GeminiNativeProvider(
            configuration: ProviderConfiguration(
                kind: .geminiNative,
                baseURL: URL(string: "https://generativelanguage.googleapis.com")!,
                apiKey: "gem-key",
                model: "gemini-2.5-pro"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        XCTAssertEqual(response.candidates.first?.text, "final suffix")
        XCTAssertEqual(response.candidates.first?.confidence, 0.8)

        let thoughtOnlyClient = MockHTTPClient(json: #"{"candidates":[{"content":{"parts":[{"thought":true,"text":"only thinking"}]}}]}"#)
        let thoughtOnlyProvider = GeminiNativeProvider(
            configuration: ProviderConfiguration(
                kind: .geminiNative,
                baseURL: URL(string: "https://generativelanguage.googleapis.com")!,
                apiKey: "gem-key",
                model: "gemini-2.5-pro"
            ),
            httpClient: thoughtOnlyClient
        )
        do {
            _ = try await thoughtOnlyProvider.complete(llmRequest)
            XCTFail("Expected thought-only response to throw")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .invalidResponse("missing candidates[0].content.parts text"))
        }
    }

    func testGeminiFallsBackOnUnknownNameErrorAndIgnoresTextParameterError() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let ok = #"{"candidates":[{"content":{"parts":[{"text":"{\"candidates\":[{\"text\":\"fallback ok\"}]}"}]}}]}"#
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"error":{"message":"Invalid JSON payload received. Unknown name \"additionalProperties\" at 'generation_config.response_schema': Cannot find field."}}"#, statusCode: 400),
            (json: ok, statusCode: 200)
        ])
        let provider = GeminiNativeProvider(
            configuration: ProviderConfiguration(
                kind: .geminiNative,
                baseURL: URL(string: "https://gemini-fallback.example.com")!,
                apiKey: "key",
                model: "gemini-legacy"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        let requests = await client.capturedRequests()
        XCTAssertEqual(requests.count, 2)
        let secondGenConfig = try XCTUnwrap((try requestBodyObject(requests[1]))["generationConfig"] as? [String: Any])
        XCTAssertNil(secondGenConfig["responseSchema"])
        XCTAssertEqual(secondGenConfig["responseMimeType"] as? String, "application/json")
        XCTAssertEqual(response.diagnostics, ["structured_schema_unsupported"])
        XCTAssertEqual(response.candidates.first?.text, "fallback ok")

        let textErrClient = SequencedMockHTTPClient(responses: [
            (json: #"{"error":{"message":"Unknown parameter: 'text'"}}"#, statusCode: 400)
        ])
        let textErrProvider = GeminiNativeProvider(
            configuration: ProviderConfiguration(
                kind: .geminiNative,
                baseURL: URL(string: "https://gemini-no-text-fallback.example.com")!,
                apiKey: "key",
                model: "gemini-text"
            ),
            httpClient: textErrClient
        )
        do {
            _ = try await textErrProvider.complete(llmRequest)
            XCTFail("Expected Gemini to not trigger fallback on 'text' parameter error")
        } catch let error as ProviderError {
            guard case .httpStatus(400, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        let textErrRequests = await textErrClient.capturedRequests()
        XCTAssertEqual(textErrRequests.count, 1)
    }

    func testAnthropicSkipsThinkingBlocksAndConcatenatesTextBlocks() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let client = MockHTTPClient(json: #"""
        {
          "content": [
            {"type": "thinking", "thinking": "let me think..."},
            {"type": "redacted_thinking", "data": "opaque"},
            {"type": "text", "text": "{\"candidates\":["},
            {"type": "text", "text": "{\"text\":\"anthropic answer\",\"confidence\":0.95}]}"}
          ]
        }
        """#)
        let provider = AnthropicMessagesProvider(
            configuration: ProviderConfiguration(
                kind: .anthropicMessages,
                baseURL: URL(string: "https://api.anthropic.com")!,
                apiKey: "key",
                model: "claude-sonnet-4-5"
            ),
            httpClient: client
        )

        let response = try await provider.complete(llmRequest)
        XCTAssertEqual(response.candidates.first?.text, "anthropic answer")
        XCTAssertEqual(response.candidates.first?.confidence, 0.95)

        let noTextClient = MockHTTPClient(json: #"{"content":[{"type":"thinking","thinking":"only thinking"}]}"#)
        let noTextProvider = AnthropicMessagesProvider(
            configuration: ProviderConfiguration(
                kind: .anthropicMessages,
                baseURL: URL(string: "https://api.anthropic.com")!,
                apiKey: "key",
                model: "claude-sonnet-4-5"
            ),
            httpClient: noTextClient
        )
        do {
            _ = try await noTextProvider.complete(llmRequest)
            XCTFail("Expected thinking-only response to throw")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .invalidResponse("missing text content block"))
        }
    }

    func testOpenAIChatCascadesThreeTiersAndCachesPromptOnly() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let content = #"{"candidates":[{"text":"tier 3 ok"}]}"#
        let escaped = content.replacingOccurrences(of: "\"", with: "\\\"")
        let okJSON = #"{"choices":[{"message":{"content":"\#(escaped)"}}]}"#
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"error":{"message":"response_format json_schema is unsupported"}}"#, statusCode: 400),
            (json: #"{"error":{"message":"response_format json_object is not supported"}}"#, statusCode: 400),
            (json: okJSON, statusCode: 200),
            (json: okJSON, statusCode: 200)
        ])
        let provider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "https://chat-3tier.example.com")!,
                apiKey: "key",
                model: "legacy-chat"
            ),
            httpClient: client
        )

        let first = try await provider.complete(llmRequest)
        let second = try await provider.complete(llmRequest)
        let requests = await client.capturedRequests()

        XCTAssertEqual(requests.count, 4)
        XCTAssertEqual(((try requestBodyObject(requests[0]))["response_format"] as? [String: Any])?["type"] as? String, "json_schema")
        XCTAssertEqual(((try requestBodyObject(requests[1]))["response_format"] as? [String: Any])?["type"] as? String, "json_object")
        XCTAssertNil((try requestBodyObject(requests[2]))["response_format"])
        XCTAssertNil((try requestBodyObject(requests[3]))["response_format"])
        XCTAssertEqual(first.diagnostics, ["structured_schema_unsupported"])
        XCTAssertEqual(second.diagnostics, ["structured_schema_unsupported_cached"])
        XCTAssertEqual(first.candidates.first?.text, "tier 3 ok")
    }

    func testOpenAIResponsesCascadesThreeTiersAndHandlesNullOutput() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let okNullOutput = #"{"status":"completed","output":null,"output_text":"{\"candidates\":[{\"text\":\"from output_text\"}]}"}"#
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"error":{"message":"text.format json_schema is unsupported"}}"#, statusCode: 400),
            (json: #"{"error":{"message":"text.format json_object is not supported"}}"#, statusCode: 400),
            (json: okNullOutput, statusCode: 200),
            (json: okNullOutput, statusCode: 200)
        ])
        let provider = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "https://responses-3tier.example.com")!,
                apiKey: "key",
                model: "legacy-responses"
            ),
            httpClient: client
        )

        let first = try await provider.complete(llmRequest)
        let second = try await provider.complete(llmRequest)
        let requests = await client.capturedRequests()

        XCTAssertEqual(requests.count, 4)
        let r0Format = ((try requestBodyObject(requests[0]))["text"] as? [String: Any])?["format"] as? [String: Any]
        let r1Format = ((try requestBodyObject(requests[1]))["text"] as? [String: Any])?["format"] as? [String: Any]
        XCTAssertEqual(r0Format?["type"] as? String, "json_schema")
        XCTAssertEqual(r1Format?["type"] as? String, "json_object")
        XCTAssertNil((try requestBodyObject(requests[2]))["text"])
        XCTAssertNil((try requestBodyObject(requests[3]))["text"])
        XCTAssertEqual(first.candidates.first?.text, "from output_text")
        XCTAssertEqual(second.diagnostics, ["structured_schema_unsupported_cached"])
    }

    func testAllFiveNativeProvidersUseDynamic4096MaxTokensForContextDigest() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let digestRequest = LLMRequest(task: .contextDigest, rawInput: "events")
        let digestJSON = ###"{"markdown":"## Style\n- Brief"}"###
        let escaped = digestJSON.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")

        let chatClient = MockHTTPClient(json: #"{"choices":[{"message":{"content":"\#(escaped)"}}]}"#)
        _ = try await OpenAIChatProvider(
            configuration: ProviderConfiguration(kind: .openAIChat, baseURL: URL(string: "https://a.example")!, model: "m"),
            httpClient: chatClient
        ).complete(digestRequest)
        let chatReq = await chatClient.capturedRequest()
        XCTAssertEqual((try requestBodyObject(chatReq))["max_tokens"] as? Int, 4_096)

        let respClient = MockHTTPClient(json: #"{"output_text":"\#(escaped)"}"#)
        _ = try await OpenAIResponsesProvider(
            configuration: ProviderConfiguration(kind: .openAIResponses, baseURL: URL(string: "https://b.example")!, model: "m"),
            httpClient: respClient
        ).complete(digestRequest)
        let respReq = await respClient.capturedRequest()
        XCTAssertEqual((try requestBodyObject(respReq))["max_output_tokens"] as? Int, 4_096)

        let anthClient = MockHTTPClient(json: #"{"content":[{"type":"text","text":"\#(escaped)"}]}"#)
        _ = try await AnthropicMessagesProvider(
            configuration: ProviderConfiguration(kind: .anthropicMessages, baseURL: URL(string: "https://c.example")!, model: "m"),
            httpClient: anthClient
        ).complete(digestRequest)
        let anthReq = await anthClient.capturedRequest()
        XCTAssertEqual((try requestBodyObject(anthReq))["max_tokens"] as? Int, 4_096)

        let gemClient = MockHTTPClient(json: #"{"candidates":[{"content":{"parts":[{"text":"\#(escaped)"}]}}]}"#)
        _ = try await GeminiNativeProvider(
            configuration: ProviderConfiguration(kind: .geminiNative, baseURL: URL(string: "https://d.example")!, model: "m"),
            httpClient: gemClient
        ).complete(digestRequest)
        let gemReq = await gemClient.capturedRequest()
        let gemGenConfig = try XCTUnwrap((try requestBodyObject(gemReq))["generationConfig"] as? [String: Any])
        XCTAssertEqual(gemGenConfig["maxOutputTokens"] as? Int, 4_096)

        let ollamaClient = MockHTTPClient(json: #"{"message":{"role":"assistant","content":"\#(escaped)"}}"#)
        _ = try await OllamaNativeProvider(
            configuration: ProviderConfiguration(kind: .ollamaNative, baseURL: URL(string: "http://localhost:11434/api")!, model: "m"),
            httpClient: ollamaClient
        ).complete(digestRequest)
        let ollamaReq = await ollamaClient.capturedRequest()
        XCTAssertEqual(ollamaReq?.url?.absoluteString, "http://localhost:11434/api/chat")
        let ollamaOptions = try XCTUnwrap((try requestBodyObject(ollamaReq))["options"] as? [String: Any])
        XCTAssertEqual(ollamaOptions["num_predict"] as? Int, 4_096)
    }

    func testAllSixAdaptersAndModelDiscoveryMapHTTP200NonJSONToInvalidResponse() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let htmlClient = MockHTTPClient(json: "<html><body>bad gateway</body></html>", statusCode: 200)
        let providers: [any LLMProvider] = [
            OpenAIChatProvider(configuration: ProviderConfiguration(kind: .openAIChat, baseURL: URL(string: "https://e.example")!, model: "m"), httpClient: htmlClient),
            OpenAIResponsesProvider(configuration: ProviderConfiguration(kind: .openAIResponses, baseURL: URL(string: "https://e.example")!, model: "m"), httpClient: htmlClient),
            AnthropicMessagesProvider(configuration: ProviderConfiguration(kind: .anthropicMessages, baseURL: URL(string: "https://e.example")!, model: "m"), httpClient: htmlClient),
            GeminiNativeProvider(configuration: ProviderConfiguration(kind: .geminiNative, baseURL: URL(string: "https://e.example")!, model: "m"), httpClient: htmlClient),
            OllamaNativeProvider(configuration: ProviderConfiguration(kind: .ollamaNative, baseURL: URL(string: "http://localhost:11434")!, model: "m"), httpClient: htmlClient),
            CustomHTTPProvider(configuration: ProviderConfiguration(kind: .customHTTP, baseURL: URL(string: "https://e.example/infer")!, model: "m"), httpClient: htmlClient)
        ]

        for provider in providers {
            do {
                _ = try await provider.complete(llmRequest)
                XCTFail("Expected \(provider.providerName) to throw ProviderError.invalidResponse for non-JSON HTTP 200")
            } catch let error as ProviderError {
                XCTAssertEqual(error, .invalidResponse("response body is not valid JSON"), provider.providerName)
            }
        }

        let discovery = OpenAICompatibleModelDiscovery(httpClient: htmlClient)
        do {
            _ = try await discovery.resolvedModel(
                for: ProviderConfiguration(kind: .openAIChat, baseURL: URL(string: "http://localhost:8000")!, model: "")
            )
            XCTFail("Expected model discovery to throw ProviderError.invalidResponse for non-JSON HTTP 200")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .invalidResponse("response body is not valid JSON"))
        }
    }

    func testCustomHTTPThrowsOnMissingExplicitPathAndExtractsContextDigestMarkdown() async throws {
        let missingPathClient = MockHTTPClient(json: #"{"candidates":[{"text":"should not be used"}]}"#)
        let missingPathProvider = CustomHTTPProvider(
            configuration: ProviderConfiguration(
                kind: .customHTTP,
                baseURL: URL(string: "https://custom.example/infer")!,
                model: "custom",
                customResponsePath: "result.items"
            ),
            httpClient: missingPathClient
        )
        do {
            _ = try await missingPathProvider.complete(llmRequest)
            XCTFail("Expected missing explicit customResponsePath to throw")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .invalidResponse("missing response value at path: result.items"))
        }

        let digestRequest = LLMRequest(task: .contextDigest, rawInput: "events")
        let plainMarkdownClient = MockHTTPClient(json: ###"{"result":{"md":"## Global Style\n- Concise."}}"###)
        let plainMarkdownProvider = CustomHTTPProvider(
            configuration: ProviderConfiguration(
                kind: .customHTTP,
                baseURL: URL(string: "https://custom.example/digest")!,
                model: "custom",
                customResponsePath: "result.md"
            ),
            httpClient: plainMarkdownClient
        )
        let plainResp = try await plainMarkdownProvider.complete(digestRequest)
        XCTAssertEqual(plainResp.candidates.first?.text, "## Global Style\n- Concise.")

        let jsonInStringClient = MockHTTPClient(json: ###"{"result":{"md":"{\"markdown\":\"## From JSON\"}"}}"###)
        let jsonInStringProvider = CustomHTTPProvider(
            configuration: ProviderConfiguration(
                kind: .customHTTP,
                baseURL: URL(string: "https://custom.example/digest")!,
                model: "custom",
                customResponsePath: "result.md"
            ),
            httpClient: jsonInStringClient
        )
        let jsonResp = try await jsonInStringProvider.complete(digestRequest)
        XCTAssertEqual(jsonResp.candidates.first?.text, "## From JSON")

        let invalidJSONInStringClient = MockHTTPClient(json: #"{"result":{"md":"{\"wrong\":\"field\"}"}}"#)
        let invalidJSONInStringProvider = CustomHTTPProvider(
            configuration: ProviderConfiguration(
                kind: .customHTTP,
                baseURL: URL(string: "https://custom.example/digest")!,
                model: "custom",
                customResponsePath: "result.md"
            ),
            httpClient: invalidJSONInStringClient
        )
        do {
            _ = try await invalidJSONInStringProvider.complete(digestRequest)
            XCTFail("Expected invalid JSON-in-string schema for contextDigest to throw")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .invalidResponse("structured_decode_error: missing markdown"))
        }
    }

    func testURLSessionHTTPClientAllowsBoundedSameOriginRedirectsAndBlocksCrossOrigin() async throws {
        XCTAssertTrue(
            SameOriginRedirectSessionDelegate.isSameOriginRedirect(
                from: URL(string: "https://api.example.com/v1/chat")!,
                to: URL(string: "https://api.example.com/v1/chat/")!
            )
        )
        XCTAssertTrue(
            SameOriginRedirectSessionDelegate.isSameOriginRedirect(
                from: URL(string: "http://127.0.0.1:8317/v1/chat")!,
                to: URL(string: "http://127.0.0.1:8317/v2/chat")!
            )
        )
        XCTAssertTrue(
            SameOriginRedirectSessionDelegate.isSameOriginRedirect(
                from: URL(string: "http://api.example.com/v1/chat")!,
                to: URL(string: "https://api.example.com/v1/chat")!
            )
        )
        XCTAssertFalse(
            SameOriginRedirectSessionDelegate.isSameOriginRedirect(
                from: URL(string: "https://api.example.com/v1/chat")!,
                to: URL(string: "http://api.example.com/v1/chat")!
            )
        )
        XCTAssertFalse(
            SameOriginRedirectSessionDelegate.isSameOriginRedirect(
                from: URL(string: "http://127.0.0.1:8317/v1/chat")!,
                to: URL(string: "http://127.0.0.1:9999/v1/chat")!
            )
        )
        XCTAssertFalse(
            SameOriginRedirectSessionDelegate.isSameOriginRedirect(
                from: URL(string: "https://api.example.com/v1/chat")!,
                to: URL(string: "https://other.example.com/v1/chat")!
            )
        )

        // Two same-origin redirects succeed and hit final 200.
        MockConfigurableRedirectURLProtocol.configure(steps: [
            .redirect(statusCode: 307, location: URL(string: "https://origin.example/v1/chat/")!),
            .redirect(statusCode: 308, location: URL(string: "https://origin.example/v2/chat")!),
            .ok(body: Data(#"{"ok":true}"#.utf8))
        ])
        let sameOriginConfig = URLSessionConfiguration.ephemeral
        sameOriginConfig.protocolClasses = [MockConfigurableRedirectURLProtocol.self]
        let sameOriginSession = URLSessionHTTPClient.makeSession(configuration: sameOriginConfig)
        defer { sameOriginSession.invalidateAndCancel() }
        let sameOriginClient = URLSessionHTTPClient(session: sameOriginSession)

        let (_, okResponse) = try await sameOriginClient.data(
            for: URLRequest(url: URL(string: "https://origin.example/v1/chat")!)
        )
        XCTAssertEqual(okResponse.statusCode, 200)
        XCTAssertEqual(MockConfigurableRedirectURLProtocol.requestCount, 3)

        // Third same-origin redirect stops at the 2-redirect cap.
        MockConfigurableRedirectURLProtocol.configure(steps: [
            .redirect(statusCode: 307, location: URL(string: "https://origin.example/hop1")!),
            .redirect(statusCode: 307, location: URL(string: "https://origin.example/hop2")!),
            .redirect(statusCode: 307, location: URL(string: "https://origin.example/hop3")!),
            .ok(body: Data(#"{"ok":true}"#.utf8))
        ])
        let (_, cappedResponse) = try await sameOriginClient.data(
            for: URLRequest(url: URL(string: "https://origin.example/start")!)
        )
        XCTAssertEqual(cappedResponse.statusCode, 307)
        XCTAssertEqual(MockConfigurableRedirectURLProtocol.requestCount, 3)

        // http -> https upgrade on same host succeeds.
        MockConfigurableRedirectURLProtocol.configure(steps: [
            .redirect(statusCode: 308, location: URL(string: "https://origin.example/v1/chat")!),
            .ok(body: Data(#"{"upgraded":true}"#.utf8))
        ])
        let (_, upgradedResponse) = try await sameOriginClient.data(
            for: URLRequest(url: URL(string: "http://origin.example/v1/chat")!)
        )
        XCTAssertEqual(upgradedResponse.statusCode, 200)
        XCTAssertEqual(MockConfigurableRedirectURLProtocol.requestCount, 2)

        // https -> http downgrade on same host is blocked.
        MockConfigurableRedirectURLProtocol.configure(steps: [
            .redirect(statusCode: 302, location: URL(string: "http://origin.example/v1/chat")!),
            .ok(body: Data(#"{"downgraded":true}"#.utf8))
        ])
        let (_, downgradedResponse) = try await sameOriginClient.data(
            for: URLRequest(url: URL(string: "https://origin.example/v1/chat")!)
        )
        XCTAssertEqual(downgradedResponse.statusCode, 302)
        XCTAssertEqual(MockConfigurableRedirectURLProtocol.requestCount, 1)
    }

    func testURLSessionHTTPClientUsesEphemeralConfigBlocksRedirectsAndScrubsErrors() async throws {
        let sharedConfig = URLSessionHTTPClient.sharedSession.configuration
        XCTAssertFalse(sharedConfig.httpShouldSetCookies)
        XCTAssertEqual(sharedConfig.httpCookieAcceptPolicy, .never)
        XCTAssertNil(sharedConfig.httpCookieStorage)
        XCTAssertNil(sharedConfig.urlCache)
        XCTAssertEqual(sharedConfig.timeoutIntervalForResource, 120)

        MockRedirectURLProtocol.reset()
        let protoConfig = URLSessionConfiguration.ephemeral
        protoConfig.protocolClasses = [MockRedirectURLProtocol.self]
        let session = URLSessionHTTPClient.makeSession(configuration: protoConfig)
        defer { session.invalidateAndCancel() }
        let client = URLSessionHTTPClient(session: session)

        var req = URLRequest(url: URL(string: "https://origin.example/v1/chat")!)
        req.setValue("Bearer top-secret", forHTTPHeaderField: "Authorization")
        let (_, response) = try await client.data(for: req)

        XCTAssertEqual(response.statusCode, 302)
        XCTAssertEqual(MockRedirectURLProtocol.requestCount, 1)

        let secretURL = URL(string: "https://alice:hunter2@api.example.com/v1/models?key=TOPSECRET#frag")!
        let nestedError = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [
                NSURLErrorFailingURLErrorKey: secretURL,
                NSURLErrorFailingURLStringErrorKey: secretURL.absoluteString,
                NSLocalizedDescriptionKey: "Timeout talking to \(secretURL.absoluteString)"
            ]
        )
        let originalError = URLError(
            .timedOut,
            userInfo: [
                NSURLErrorFailingURLErrorKey: secretURL,
                NSURLErrorFailingURLStringErrorKey: secretURL.absoluteString,
                NSLocalizedDescriptionKey: "Failed request \(secretURL.absoluteString)",
                NSUnderlyingErrorKey: nestedError
            ]
        )

        let scrubbed = URLSessionHTTPClient.sanitizedTransportError(originalError)
        let scrubbedURLError = try XCTUnwrap(scrubbed as? URLError)
        XCTAssertEqual(scrubbedURLError.code, .timedOut)
        XCTAssertEqual(scrubbedURLError.failingURL?.absoluteString, "https://api.example.com/v1/models")
        let rendered = String(describing: scrubbedURLError)
        XCTAssertFalse(rendered.contains("TOPSECRET"))
        XCTAssertFalse(rendered.contains("hunter2"))
        XCTAssertFalse(rendered.contains("alice:"))
    }

    func testErrorBodyTruncationTimeoutSanitizationAndLocalizedErrors() {
        let prefix = String(repeating: "a", count: 8_190)
        let oversized = Data((prefix + "中尾部内容").utf8)
        let response = HTTPURLResponse(
            url: URL(string: "https://api.example.com")!,
            statusCode: 500,
            httpVersion: nil,
            headerFields: nil
        )!

        XCTAssertThrowsError(try validateHTTPResponse(response, data: oversized)) { error in
            guard case .httpStatus(500, let body) = error as? ProviderError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(Data(body.utf8).count, 8_190)
            XCTAssertEqual(body, prefix)
        }

        XCTAssertEqual(sanitizedTimeoutSeconds(Double.nan), 20)
        XCTAssertEqual(sanitizedTimeoutSeconds(Double.infinity), 20)
        XCTAssertEqual(sanitizedTimeoutSeconds(-Double.infinity), 20)
        XCTAssertEqual(sanitizedTimeoutSeconds(0), 20)
        XCTAssertEqual(sanitizedTimeoutSeconds(-5), 20)
        XCTAssertEqual(sanitizedTimeoutSeconds(12.5), 12.5)
        XCTAssertEqual(sanitizedTimeoutSeconds(999), 120)

        let rateLimitErr = ProviderRateLimitError(retryAfterSeconds: 30, bodyByteCount: 10)
        XCTAssertTrue(rateLimitErr.localizedDescription.contains("429"))
        XCTAssertTrue(rateLimitErr.localizedDescription.contains("30"))
        let nanRateLimitErr = ProviderRateLimitError(retryAfterSeconds: .nan, bodyByteCount: 0)
        XCTAssertTrue(nanRateLimitErr.localizedDescription.contains("429"))

        let budgetErr = ProviderRequestBudgetError(task: .continuation, component: "raw_input", byteCount: 5_000, limit: 4_096)
        XCTAssertTrue(budgetErr.localizedDescription.contains("raw_input"))
        XCTAssertTrue(budgetErr.localizedDescription.contains("5000"))
    }

    func testEndpointURLResolutionDeduplicationPercentEncodingAndPortValidation() throws {
        let relativeBase = try XCTUnwrap(URL(string: "/v1", relativeTo: URL(string: "https://api.example.com")!))
        let config = ProviderConfiguration(kind: .openAIChat, baseURL: relativeBase, model: "m")
        XCTAssertEqual(
            try config.endpoint(path: "/v1/chat/completions").absoluteString,
            "https://api.example.com/v1/chat/completions"
        )

        let geminiConfig = ProviderConfiguration(
            kind: .geminiNative,
            baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/")!,
            model: "m"
        )
        XCTAssertEqual(
            try geminiConfig.endpoint(path: "/v1beta/models/org%2Fmodel:generateContent").absoluteString,
            "https://generativelanguage.googleapis.com/v1beta/models/org%2Fmodel:generateContent"
        )

        let malformedConfig = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "/relative-without-host")!,
            model: "m"
        )
        XCTAssertThrowsError(try malformedConfig.endpoint(path: "/v1/chat/completions")) { error in
            XCTAssertEqual(error as? ProviderError, .invalidResponse("invalid provider base URL"))
        }

        XCTAssertNil(ProviderEndpointURLPolicy.validatedHTTPURL("https://example.com:0/v1"))
        XCTAssertNil(ProviderEndpointURLPolicy.validatedHTTPURL("https://example.com:65536/v1"))
        XCTAssertNotNil(ProviderEndpointURLPolicy.validatedHTTPURL("https://example.com:1/v1"))
        XCTAssertNotNil(ProviderEndpointURLPolicy.validatedHTTPURL("https://example.com:65535/v1"))
    }

    func testOpenAIModelDiscoverySHA256CacheKeyTTLAndInvalidation() async throws {
        await StructuredOutputCapabilityCache.shared.reset()
        let configA = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "http://localhost:8000/v1?token=secret-q")!,
            apiKey: "secret-key",
            model: "",
            headers: ["X-Secret": "header-secret"]
        )
        let configB = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "http://localhost:8000/v1?token=other-q")!,
            apiKey: "secret-key",
            model: "",
            headers: ["X-Secret": "header-secret"]
        )
        let keyA = OpenAICompatibleModelDiscovery.cacheKey(for: configA)
        let keyB = OpenAICompatibleModelDiscovery.cacheKey(for: configB)
        XCTAssertEqual(keyA.count, 64)
        XCTAssertNotEqual(keyA, keyB)
        XCTAssertFalse(keyA.contains("secret-key"))
        XCTAssertFalse(keyA.contains("header-secret"))
        XCTAssertFalse(keyA.contains("secret-q"))

        let clock = MutableTestClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let ttlClient = SequencedMockHTTPClient(responses: [
            (json: #"{"data":[{"id":"model-v1"}]}"#, statusCode: 200),
            (json: #"{"data":[{"id":"model-v2"}]}"#, statusCode: 200)
        ])
        let discovery = OpenAICompatibleModelDiscovery(
            httpClient: ttlClient,
            cacheTTL: 300,
            now: { clock.now }
        )
        let localConfig = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "http://localhost:8000/v1")!,
            model: ""
        )
        let firstModel = try await discovery.resolvedModel(for: localConfig)
        XCTAssertEqual(firstModel, "model-v1")
        clock.advance(by: 299)
        let cachedModel = try await discovery.resolvedModel(for: localConfig)
        XCTAssertEqual(cachedModel, "model-v1")
        let callsBeforeExpiry = await ttlClient.capturedRequests().count
        XCTAssertEqual(callsBeforeExpiry, 1)
        clock.advance(by: 1)
        let refreshedModel = try await discovery.resolvedModel(for: localConfig)
        XCTAssertEqual(refreshedModel, "model-v2")
        let callsAfterExpiry = await ttlClient.capturedRequests().count
        XCTAssertEqual(callsAfterExpiry, 2)

        // Verify 404 invalidates discovered model cache without amplifying retries.
        let okContent = #"{"candidates":[{"text":"fresh model ok"}]}"#
        let escapedOK = okContent.replacingOccurrences(of: "\"", with: "\\\"")
        let invClient = SequencedMockHTTPClient(responses: [
            (json: #"{"data":[{"id":"stale-model"}]}"#, statusCode: 200),
            (json: #"{"error":{"message":"model stale-model not found"}}"#, statusCode: 404),
            (json: #"{"data":[{"id":"fresh-model"}]}"#, statusCode: 200),
            (json: #"{"choices":[{"message":{"content":"\#(escapedOK)"}}]}"#, statusCode: 200)
        ])
        let sharedDiscovery = OpenAICompatibleModelDiscovery(httpClient: invClient)
        let provider = OpenAIChatProvider(
            configuration: localConfig,
            httpClient: invClient,
            modelDiscovery: sharedDiscovery
        )

        do {
            _ = try await provider.complete(llmRequest)
            XCTFail("Expected 404 to be rethrown without retry amplification")
        } catch let error as ProviderError {
            guard case .httpStatus(404, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        let callsAfter404 = await invClient.capturedRequests().count
        XCTAssertEqual(callsAfter404, 2)

        let recovered = try await provider.complete(llmRequest)
        XCTAssertEqual(recovered.candidates.first?.text, "fresh model ok")
        let finalRequests = await invClient.capturedRequests()
        XCTAssertEqual(finalRequests.count, 4)
        XCTAssertEqual(try requestBodyObject(finalRequests[3])["model"] as? String, "fresh-model")

        XCTAssertTrue(OpenAICompatibleModelDiscovery.shouldInvalidateDiscoveredModel(
            for: ProviderError.httpStatus(400, #"{"error":{"code":"model_not_found"}}"#)
        ))
        XCTAssertFalse(OpenAICompatibleModelDiscovery.shouldInvalidateDiscoveredModel(
            for: ProviderError.httpStatus(500, #"{"error":"internal error"}"#)
        ))
    }

    private static func containsKey(_ target: String, in value: Any) -> Bool {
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

    func testEndpointURLResolutionHandlesVersionedBasePaths() throws {
        let arkStandard = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/v3")!,
            model: "deepseek-v4.1-flash"
        )
        XCTAssertEqual(
            try arkStandard.endpoint(path: "/v1/chat/completions").absoluteString,
            "https://ark.cn-beijing.volces.com/api/v3/chat/completions"
        )
        XCTAssertEqual(
            try arkStandard.endpoint(path: "/v1/responses").absoluteString,
            "https://ark.cn-beijing.volces.com/api/v3/responses"
        )
        XCTAssertEqual(
            try arkStandard.endpoint(path: "/v1/models").absoluteString,
            "https://ark.cn-beijing.volces.com/api/v3/models"
        )

        let arkPlanOpenAI = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/plan/v3/")!,
            model: "deepseek-v4.1-flash"
        )
        XCTAssertEqual(
            try arkPlanOpenAI.endpoint(path: "/v1/chat/completions").absoluteString,
            "https://ark.cn-beijing.volces.com/api/plan/v3/chat/completions"
        )

        let arkPlanAnthropic = ProviderConfiguration(
            kind: .anthropicMessages,
            baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/plan")!,
            model: "deepseek-v4.1-flash"
        )
        XCTAssertEqual(
            try arkPlanAnthropic.endpoint(path: "/v1/messages").absoluteString,
            "https://ark.cn-beijing.volces.com/api/plan/v1/messages"
        )

        let zhipuConfig = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "https://open.bigmodel.cn/api/paas/v4")!,
            model: "glm-4-flash"
        )
        XCTAssertEqual(
            try zhipuConfig.endpoint(path: "/v1/chat/completions").absoluteString,
            "https://open.bigmodel.cn/api/paas/v4/chat/completions"
        )

        let geminiV1Config = ProviderConfiguration(
            kind: .geminiNative,
            baseURL: URL(string: "https://generativelanguage.googleapis.com/v1")!,
            model: "gemini-3.5-flash"
        )
        XCTAssertEqual(
            try geminiV1Config.endpoint(path: "/v1beta/models/gemini-3.5-flash:generateContent").absoluteString,
            "https://generativelanguage.googleapis.com/v1/models/gemini-3.5-flash:generateContent"
        )

        let apiProxyConfig = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "https://proxy.example.com/api")!,
            model: "m"
        )
        XCTAssertEqual(
            try apiProxyConfig.endpoint(path: "/v1/chat/completions").absoluteString,
            "https://proxy.example.com/api/v1/chat/completions"
        )

        let nonVersionPrefixConfig = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "https://proxy.example.com/v1-proxy")!,
            model: "m"
        )
        XCTAssertEqual(
            try nonVersionPrefixConfig.endpoint(path: "/v1/chat/completions").absoluteString,
            "https://proxy.example.com/v1-proxy/v1/chat/completions"
        )

        let ollamaConfig = ProviderConfiguration(
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434/api")!,
            model: "llama3.2"
        )
        XCTAssertEqual(
            try ollamaConfig.endpoint(path: "/api/chat").absoluteString,
            "http://localhost:11434/api/chat"
        )
    }

    func testProviderThinkingPolicyMatchesOnlyVolcengineArkHosts() {
        XCTAssertTrue(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "https://ark.cn-beijing.volces.com/api/plan")!
        ))
        XCTAssertTrue(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "https://ark.cn-shanghai.volces.com/api/v3")!
        ))
        XCTAssertTrue(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "https://ark.cn-beijing.volcengine.com/api/v3")!
        ))
        XCTAssertTrue(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "https://ark.ap-southeast.bytepluses.com/api/v3")!
        ))
        XCTAssertTrue(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "https://ark.cn-beijing.volces.com./api/v3")!
        ))

        XCTAssertFalse(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "https://api.openai.com/v1")!
        ))
        XCTAssertFalse(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "https://api.anthropic.com")!
        ))
        XCTAssertFalse(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "http://127.0.0.1:8317/v1")!
        ))
        XCTAssertFalse(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "https://volces.com/api/v3")!
        ))
        XCTAssertFalse(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "https://ark.fake-volces.com/api/v3")!
        ))
        XCTAssertFalse(ProviderThinkingPolicy.shouldDisableThinkingByDefault(
            for: URL(string: "https://ark.evil.com/api/v3")!
        ))
    }

    func testVolcengineArkAdaptersSendDisabledThinkingAndResolveVersionedURLs() async throws {
        await ProviderRuntimeCapabilityState.reset()
        let request = LLMRequest(task: .continuation, lockedPrefix: "今天天气真", locale: .zhCN, maxCandidates: 1)

        let chatClient = MockHTTPClient(json: #"{"choices":[{"message":{"content":"{\"candidates\":[{\"text\":\"好\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}}]}"#)
        let chatProvider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/plan/v3")!,
                apiKey: "ark-key",
                model: "deepseek-v4.1-flash"
            ),
            httpClient: chatClient
        )
        let chatResponse = try await chatProvider.complete(request)
        XCTAssertEqual(chatResponse.candidates.first?.text, "好")
        let chatURLRequest = await chatClient.capturedRequest()
        XCTAssertEqual(chatURLRequest?.url?.absoluteString, "https://ark.cn-beijing.volces.com/api/plan/v3/chat/completions")
        let chatBody = try requestBodyObject(chatURLRequest)
        let chatThinking = try XCTUnwrap(chatBody["thinking"] as? [String: Any])
        XCTAssertEqual(chatThinking["type"] as? String, "disabled")

        let responsesClient = MockHTTPClient(json: #"{"status":"completed","output":[{"type":"message","status":"completed","content":[{"type":"output_text","text":"{\"candidates\":[{\"text\":\"不错\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}]}]}"#)
        let responsesProvider = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/v3")!,
                apiKey: "ark-key",
                model: "deepseek-v4.1-flash"
            ),
            httpClient: responsesClient
        )
        let responsesResult = try await responsesProvider.complete(request)
        XCTAssertEqual(responsesResult.candidates.first?.text, "不错")
        let responsesURLRequest = await responsesClient.capturedRequest()
        XCTAssertEqual(responsesURLRequest?.url?.absoluteString, "https://ark.cn-beijing.volces.com/api/v3/responses")
        let responsesBody = try requestBodyObject(responsesURLRequest)
        let responsesThinking = try XCTUnwrap(responsesBody["thinking"] as? [String: Any])
        XCTAssertEqual(responsesThinking["type"] as? String, "disabled")

        let anthropicClient = MockHTTPClient(json: #"{"content":[{"type":"text","text":"{\"candidates\":[{\"text\":\"晴朗\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}]}"#)
        let anthropicProvider = AnthropicMessagesProvider(
            configuration: ProviderConfiguration(
                kind: .anthropicMessages,
                baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/plan")!,
                apiKey: "ark-key",
                model: "deepseek-v4.1-flash"
            ),
            httpClient: anthropicClient
        )
        let anthropicResult = try await anthropicProvider.complete(request)
        XCTAssertEqual(anthropicResult.candidates.first?.text, "晴朗")
        let anthropicURLRequest = await anthropicClient.capturedRequest()
        XCTAssertEqual(anthropicURLRequest?.url?.absoluteString, "https://ark.cn-beijing.volces.com/api/plan/v1/messages")
        let anthropicBody = try requestBodyObject(anthropicURLRequest)
        let anthropicThinking = try XCTUnwrap(anthropicBody["thinking"] as? [String: Any])
        XCTAssertEqual(anthropicThinking["type"] as? String, "disabled")

        let standardOpenAIClient = MockHTTPClient(json: #"{"choices":[{"message":{"content":"{\"candidates\":[{\"text\":\"好\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}}]}"#)
        let standardOpenAIProvider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com/v1")!,
                apiKey: "oa-key",
                model: "gpt-4.1-mini"
            ),
            httpClient: standardOpenAIClient
        )
        _ = try await standardOpenAIProvider.complete(request)
        let standardBody = try requestBodyObject(await standardOpenAIClient.capturedRequest())
        XCTAssertNil(standardBody["thinking"])

        let standardAnthropicClient = MockHTTPClient(json: #"{"content":[{"type":"text","text":"{\"candidates\":[{\"text\":\"好\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}]}"#)
        let standardAnthropicProvider = AnthropicMessagesProvider(
            configuration: ProviderConfiguration(
                kind: .anthropicMessages,
                baseURL: URL(string: "https://api.anthropic.com")!,
                apiKey: "ant-key",
                model: "claude-haiku-4-5-20251001"
            ),
            httpClient: standardAnthropicClient
        )
        _ = try await standardAnthropicProvider.complete(request)
        let standardAnthropicBody = try requestBodyObject(await standardAnthropicClient.capturedRequest())
        XCTAssertNil(standardAnthropicBody["thinking"])
    }

    func testVolcengineArkThinkingDisableFallsBackAndCachesUnsupportedModel() async throws {
        await ProviderRuntimeCapabilityState.reset()
        let request = LLMRequest(task: .continuation, lockedPrefix: "今天天气真", locale: .zhCN, maxCandidates: 1)
        let arkThinkingError = #"{"error":{"code":"InvalidParameter","message":"thinking.type `disabled` is not supported by this model","param":"","type":"BadRequest"}}"#

        // Anthropic Messages fallback + cache
        let anthClient = SequencedMockHTTPClient(responses: [
            (json: arkThinkingError, statusCode: 400),
            (json: #"{"content":[{"type":"text","text":"{\"candidates\":[{\"text\":\"好\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}]}"#, statusCode: 200),
            (json: #"{"content":[{"type":"text","text":"{\"candidates\":[{\"text\":\"不错\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}]}"#, statusCode: 200)
        ])
        let anthProvider = AnthropicMessagesProvider(
            configuration: ProviderConfiguration(
                kind: .anthropicMessages,
                baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/plan")!,
                apiKey: "ark-key",
                model: "glm-5.3"
            ),
            httpClient: anthClient
        )
        let anthFirst = try await anthProvider.complete(request)
        XCTAssertEqual(anthFirst.candidates.first?.text, "好")
        XCTAssertEqual(anthFirst.diagnostics, ["thinking_disable_unsupported"])

        let anthSecond = try await anthProvider.complete(request)
        XCTAssertEqual(anthSecond.candidates.first?.text, "不错")
        XCTAssertEqual(anthSecond.diagnostics, ["thinking_disable_unsupported_cached"])

        let anthRequests = await anthClient.capturedRequests()
        XCTAssertEqual(anthRequests.count, 3)
        XCTAssertNotNil(try requestBodyObject(anthRequests[0])["thinking"])
        XCTAssertNil(try requestBodyObject(anthRequests[1])["thinking"])
        XCTAssertNil(try requestBodyObject(anthRequests[2])["thinking"])

        // OpenAI Chat combined thinking + structured-output fallback
        let chatClient = SequencedMockHTTPClient(responses: [
            (json: arkThinkingError, statusCode: 400),
            (json: #"{"error":{"message":"response_format json_schema is unsupported"}}"#, statusCode: 400),
            (json: #"{"choices":[{"message":{"content":"{\"candidates\":[{\"text\":\"好\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}}]}"#, statusCode: 200),
            (json: #"{"choices":[{"message":{"content":"{\"candidates\":[{\"text\":\"晴朗\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}}]}"#, statusCode: 200)
        ])
        let chatProvider = OpenAIChatProvider(
            configuration: ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/plan/v3")!,
                apiKey: "ark-key",
                model: "glm-5.3"
            ),
            httpClient: chatClient
        )
        let chatFirst = try await chatProvider.complete(request)
        XCTAssertEqual(chatFirst.candidates.first?.text, "好")
        XCTAssertEqual(chatFirst.diagnostics, ["structured_schema_unsupported", "thinking_disable_unsupported"])

        let chatSecond = try await chatProvider.complete(request)
        XCTAssertEqual(chatSecond.candidates.first?.text, "晴朗")
        XCTAssertEqual(chatSecond.diagnostics, ["structured_schema_unsupported_cached", "thinking_disable_unsupported_cached"])

        let chatRequests = await chatClient.capturedRequests()
        XCTAssertEqual(chatRequests.count, 4)
        XCTAssertNotNil(try requestBodyObject(chatRequests[0])["thinking"])
        XCTAssertNil(try requestBodyObject(chatRequests[1])["thinking"])
        XCTAssertNil(try requestBodyObject(chatRequests[2])["thinking"])
        XCTAssertNil(try requestBodyObject(chatRequests[3])["thinking"])

        // OpenAI Responses fallback + cache
        let respClient = SequencedMockHTTPClient(responses: [
            (json: arkThinkingError, statusCode: 400),
            (json: #"{"status":"completed","output":[{"type":"message","status":"completed","content":[{"type":"output_text","text":"{\"candidates\":[{\"text\":\"温暖\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}]}]}"#, statusCode: 200)
        ])
        let respProvider = OpenAIResponsesProvider(
            configuration: ProviderConfiguration(
                kind: .openAIResponses,
                baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/v3")!,
                apiKey: "ark-key",
                model: "glm-5.3"
            ),
            httpClient: respClient
        )
        let respFirst = try await respProvider.complete(request)
        XCTAssertEqual(respFirst.candidates.first?.text, "温暖")
        XCTAssertEqual(respFirst.diagnostics, ["thinking_disable_unsupported"])

        // Non-thinking errors must not trigger thinking-disable fallback
        XCTAssertFalse(ThinkingDisableFallback.isThinkingDisableUnsupported(
            ProviderError.httpStatus(400, #"{"error":{"code":"InvalidParameter","message":"`temperature` only 0.6 is allowed for this model"}}"#)
        ))
        XCTAssertFalse(ThinkingDisableFallback.isThinkingDisableUnsupported(
            ProviderError.httpStatus(401, #"{"error":{"message":"thinking unauthorized"}}"#)
        ))

        // ProviderRuntimeCapabilityState.reset() clears thinking-disable cache
        await ProviderRuntimeCapabilityState.reset()
        let postResetClient = MockHTTPClient(json: #"{"content":[{"type":"text","text":"{\"candidates\":[{\"text\":\"好\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}]}"#)
        let postResetProvider = AnthropicMessagesProvider(
            configuration: ProviderConfiguration(
                kind: .anthropicMessages,
                baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/plan")!,
                apiKey: "ark-key",
                model: "glm-5.3"
            ),
            httpClient: postResetClient
        )
        let postResetResponse = try await postResetProvider.complete(request)
        XCTAssertEqual(postResetResponse.diagnostics, [])
        let postResetRequest = await postResetClient.capturedRequest()
        XCTAssertNotNil(try requestBodyObject(postResetRequest)["thinking"])
    }
}

private final class MutableTestClock: @unchecked Sendable {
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

private final class MockRedirectURLProtocol: URLProtocol {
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

private final class MockConfigurableRedirectURLProtocol: URLProtocol {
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

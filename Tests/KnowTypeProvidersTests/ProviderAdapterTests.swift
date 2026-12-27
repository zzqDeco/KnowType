import Foundation
import XCTest
import KnowTypeCore
@testable import KnowTypeProviders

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
        let contextDigest = PromptBuilder.systemPrompt(for: .contextDigest)

        XCTAssertTrue(continuation.contains("suffix generator"))
        XCTAssertTrue(continuation.contains("lockedPrefix"))
        XCTAssertTrue(continuation.contains("precedingContext"))
        XCTAssertTrue(continuation.contains("rawInput"))
        XCTAssertTrue(continuation.contains("preedit"))
        XCTAssertTrue(continuation.contains("candidateHints"))
        XCTAssertTrue(continuation.contains("Unconfirmed input-method candidates are not user intent"))
        XCTAssertTrue(continuation.contains("do not repeat precedingContext"))
        XCTAssertTrue(continuation.contains("Empty candidates are allowed only"))
        XCTAssertTrue(continuation.contains("complete commit-ready recommendation"))
        XCTAssertTrue(continuation.contains("same language and intent"))
        XCTAssertTrue(continuation.contains(#"lockedPrefix="我觉得这个方案" text="还可以再细化一下。""#))
        XCTAssertTrue(continuation.contains(#"lockedPrefix=null rawInput="this approach""#))
        XCTAssertFalse(continuation.contains("highlighted hint"))
        XCTAssertFalse(continuation.contains("first hint"))
        XCTAssertFalse(continuation.contains("useful Chinese recommendation"))
        XCTAssertFalse(continuation.contains("Chinese continuation"))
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

    func testOllamaNativeSendsOptionalBearerTokenAndRespectsExplicitAuthorizationHeader() async throws {
        let json = #"{"message":{"role":"assistant","content":"{\"candidates\":[{\"text\":\"可以继续\"}]}"},"done":true}"#

        // 1. No apiKey -> no Authorization header.
        let unauthClient = MockHTTPClient(json: json)
        let unauthProvider = OllamaNativeProvider(
            configuration: ProviderConfiguration(
                kind: .ollamaNative,
                baseURL: URL(string: "http://localhost:11434")!,
                apiKey: nil,
                model: "llama3.2"
            ),
            httpClient: unauthClient
        )
        _ = try await unauthProvider.complete(llmRequest)
        let unauthRequest = await unauthClient.capturedRequest()
        XCTAssertNil(unauthRequest?.value(forHTTPHeaderField: "Authorization"))

        // 2. Non-empty apiKey -> Authorization: Bearer <key>.
        let authClient = MockHTTPClient(json: json)
        let authProvider = OllamaNativeProvider(
            configuration: ProviderConfiguration(
                kind: .ollamaNative,
                baseURL: URL(string: "https://ollama.example.com")!,
                apiKey: "  ollama-secret  ",
                model: "llama3.2"
            ),
            httpClient: authClient
        )
        _ = try await authProvider.complete(llmRequest)
        let authRequest = await authClient.capturedRequest()
        XCTAssertEqual(authRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer ollama-secret")

        // 3. Explicit Authorization header takes precedence over apiKey.
        let customAuthClient = MockHTTPClient(json: json)
        let customAuthProvider = OllamaNativeProvider(
            configuration: ProviderConfiguration(
                kind: .ollamaNative,
                baseURL: URL(string: "https://ollama.example.com")!,
                apiKey: "ollama-secret",
                model: "llama3.2",
                headers: ["Authorization": "Basic dXNlcjpwYXNz"]
            ),
            httpClient: customAuthClient
        )
        _ = try await customAuthProvider.complete(llmRequest)
        let customAuthRequest = await customAuthClient.capturedRequest()
        XCTAssertEqual(customAuthRequest?.value(forHTTPHeaderField: "Authorization"), "Basic dXNlcjpwYXNz")
    }

    func testProviderConfigurationEndpointAndCustomHTTPEnforceHTTPURLPolicy() async throws {
        let rejectedURLs = [
            "file:///etc/passwd",
            "ftp://example.com/v1",
            "https://user:pass@example.com/v1",
            "https://example.com/v1#frag",
            "https://example.com:0/v1",
            "https://example.com:65536/v1"
        ]

        for rawURL in rejectedURLs {
            let url = try XCTUnwrap(URL(string: rawURL))
            let config = ProviderConfiguration(kind: .openAIChat, baseURL: url, model: "model")
            XCTAssertThrowsError(try config.endpoint(path: "/v1/chat/completions"), rawURL) { error in
                XCTAssertEqual(error as? ProviderError, .invalidResponse("invalid provider base URL"))
            }

            let client = MockHTTPClient(json: #"{"candidates":[{"text":"nope"}]}"#)
            let customProvider = CustomHTTPProvider(
                configuration: ProviderConfiguration(kind: .customHTTP, baseURL: url, model: "custom"),
                httpClient: client
            )
            do {
                _ = try await customProvider.complete(llmRequest)
                XCTFail("Expected CustomHTTPProvider to reject \(rawURL)")
            } catch {
                XCTAssertEqual(error as? ProviderError, .invalidResponse("invalid provider base URL"))
            }
            let captured = await client.capturedRequest()
            XCTAssertNil(captured)
        }
    }

    func testApplyCommonHeadersRejectsCRLFAndNULHeaderNamesAndValues() {
        var request = URLRequest(url: URL(string: "https://api.example.com/v1/chat/completions")!)
        let configuration = ProviderConfiguration(
            kind: .openAIChat,
            baseURL: URL(string: "https://api.example.com")!,
            model: "model",
            headers: [
                "X-Safe": "ok",
                "X-CRLF-Value": "good\r\nX-Injected: evil",
                "X-LF-Value": "line1\nline2",
                "X-NUL-Value": "abc\0def",
                "X-Bad\r\nName": "value",
                "X-Colon:Name": "value",
                "   ": "blank-key"
            ]
        )

        applyCommonHeaders(&request, configuration: configuration)

        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Safe"), "ok")
        XCTAssertNil(request.value(forHTTPHeaderField: "X-CRLF-Value"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-LF-Value"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-NUL-Value"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Bad\r\nName"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Injected"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Colon:Name"))
    }

}

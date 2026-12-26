import Foundation
import XCTest
import KnowTypeCore
@testable import KnowTypeProviders

final class ProviderAdapterRegressionTests: XCTestCase {
    private let llmRequest = LLMRequest(
        task: .continuation,
        lockedPrefix: "我觉得这个方案",
        rawInput: "wo jue de zhege fagnan",
        locale: .zhCN,
        maxCandidates: 3,
        lengthLevel: .medium
    )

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
        let anthropicTemperature = try XCTUnwrap(anthropicBody["temperature"] as? Double)
        XCTAssertEqual(anthropicTemperature, 0.2, accuracy: 0.0001)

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
        XCTAssertNil(standardAnthropicBody["temperature"])
    }

    func testNonOfficialAnthropicGatewayTemperatureFallsBackAndCachesUnsupportedModel() async throws {
        await ProviderRuntimeCapabilityState.reset()
        let request = LLMRequest(task: .continuation, lockedPrefix: "今天天气真", locale: .zhCN, maxCandidates: 1)
        let temperatureError = #"{"error":{"code":"InvalidParameter","message":"`temperature` only 0.6 is allowed for this model","type":"BadRequest"}}"#
        let successJSON = #"{"content":[{"type":"text","text":"{\"candidates\":[{\"text\":\"晴朗\",\"confidence\":0.9,\"reason\":\"ok\"}]}"}]}"#
        let client = SequencedMockHTTPClient(responses: [
            (json: temperatureError, statusCode: 400),
            (json: successJSON, statusCode: 200),
            (json: successJSON, statusCode: 200)
        ])
        let configuration = ProviderConfiguration(
            kind: .anthropicMessages,
            baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/plan")!,
            apiKey: "ark-key",
            model: "temp-restricted-model"
        )
        let provider = AnthropicMessagesProvider(configuration: configuration, httpClient: client)

        let first = try await provider.complete(request)
        XCTAssertEqual(first.candidates.first?.text, "晴朗")
        XCTAssertEqual(first.diagnostics, ["temperature_unsupported"])

        let second = try await provider.complete(request)
        XCTAssertEqual(second.candidates.first?.text, "晴朗")
        XCTAssertEqual(second.diagnostics, ["temperature_unsupported_cached"])

        let requests = await client.capturedRequests()
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(try XCTUnwrap(try requestBodyObject(requests[0])["temperature"] as? Double), 0.2, accuracy: 0.0001)
        XCTAssertNil(try requestBodyObject(requests[1])["temperature"])
        XCTAssertNil(try requestBodyObject(requests[2])["temperature"])

        await ProviderRuntimeCapabilityState.reset()
        let postResetClient = MockHTTPClient(json: successJSON)
        let postResetProvider = AnthropicMessagesProvider(configuration: configuration, httpClient: postResetClient)
        let third = try await postResetProvider.complete(request)
        XCTAssertEqual(third.diagnostics, [])
        let postResetBody = try requestBodyObject(await postResetClient.capturedRequest())
        XCTAssertEqual(try XCTUnwrap(postResetBody["temperature"] as? Double), 0.2, accuracy: 0.0001)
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

    func testProviderRequestBudgetHandlesEmptyAndSingleCharCRLFEnvironmentSections() throws {
        func makeRequest(env: String) -> LLMRequest {
            LLMRequest(
                task: .continuation,
                lockedPrefix: "测试",
                rawInput: "ceshi",
                locale: .mixed,
                contextDocuments: ["ENV.md": env]
            )
        }

        let validCases = [
            "<!-- KNOWTYPE:BEGIN GENERATED -->\r\n<!-- KNOWTYPE:END GENERATED -->\r\n## User Notes\r\n",
            "<!-- KNOWTYPE:BEGIN GENERATED -->\r\nx\r\n<!-- KNOWTYPE:END GENERATED -->\r\n## User Notes\r\ny",
            "<!-- KNOWTYPE:BEGIN GENERATED -->\r\n\r\n<!-- KNOWTYPE:END GENERATED -->\r\n## User Notes\r\n\r\n",
            "<!-- KNOWTYPE:BEGIN GENERATED -->\r\n" + String(repeating: "a", count: 4_096) + "\r\n<!-- KNOWTYPE:END GENERATED -->\r\n## User Notes\r\n" + String(repeating: "b", count: 3_000)
        ]
        for env in validCases {
            XCTAssertNoThrow(try ProviderRequestBudget.validate(makeRequest(env: env)))
        }

        let overGenerated = "<!-- KNOWTYPE:BEGIN GENERATED -->\r\n"
            + String(repeating: "a", count: 4_097)
            + "\r\n<!-- KNOWTYPE:END GENERATED -->"
        XCTAssertThrowsError(try ProviderRequestBudget.validate(makeRequest(env: overGenerated))) { error in
            XCTAssertEqual((error as? ProviderRequestBudgetError)?.component, "generated")
            XCTAssertEqual((error as? ProviderRequestBudgetError)?.byteCount, 4_097)
        }

        let overNotes = "## User Notes\r\n" + String(repeating: "b", count: 4_097)
        XCTAssertThrowsError(try ProviderRequestBudget.validate(makeRequest(env: overNotes))) { error in
            XCTAssertEqual((error as? ProviderRequestBudgetError)?.component, "user_notes")
            XCTAssertEqual((error as? ProviderRequestBudgetError)?.byteCount, 4_097)
        }
    }

    func testStructuredResponseNormalizerUnwrapsCRLFFencesWithEmptyAndPlainBodies() throws {
        XCTAssertEqual(StructuredResponseNormalizer.unwrapMarkdownCodeFence("```json\r\n\r\n```"), "")
        XCTAssertEqual(StructuredResponseNormalizer.unwrapMarkdownCodeFence("```json\r\nplain\r\n```"), "plain")
        XCTAssertThrowsError(
            try StructuredResponseNormalizer.normalizeText("```json\r\n\r\n```", task: .continuation)
        ) { error in
            XCTAssertEqual(
                error as? ProviderError,
                .invalidResponse("structured_decode_error: empty text content")
            )
        }
        let mixed = try StructuredResponseNormalizer.normalizeText(
            "```json\r\n{\"candidates\":[{\"text\":\"ok\"}]}\n```",
            task: .continuation
        )
        XCTAssertEqual(mixed.candidates.first?.text, "ok")
    }

    func testSanitizedTransportErrorScrubsNestedCollectionsTasksAndNonURLErrorDomains() throws {
        let secretURL = URL(string: "https://alice:hunter2@api.example.com/v1/models?key=TOPSECRET#frag")!
        var secretRequest = URLRequest(url: secretURL)
        secretRequest.setValue("Bearer SUPERSECRET", forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: secretRequest)

        let deep: [String: Any] = ["a": ["b": ["c": ["d": ["e": ["f": secretURL]]]]]]
        let urlError = URLError(
            .cannotConnectToHost,
            userInfo: [
                "items": [secretURL, "embedded \(secretURL.absoluteString)", secretRequest, task],
                "meta": ["url": secretURL, "req": secretRequest],
                "deep": deep
            ]
        )
        let scrubbedURL = try XCTUnwrap(URLSessionHTTPClient.sanitizedTransportError(urlError) as? URLError)
        let renderedURL = String(describing: scrubbedURL)
        XCTAssertFalse(renderedURL.contains("TOPSECRET"))
        XCTAssertFalse(renderedURL.contains("hunter2"))
        XCTAssertFalse(renderedURL.contains("SUPERSECRET"))
        let items = try XCTUnwrap(scrubbedURL.errorUserInfo["items"] as? [Any])
        XCTAssertEqual(items[2] as? String, "<redacted URLRequest>")
        XCTAssertEqual(items[3] as? String, "<redacted URLSessionTask>")

        let underlying = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSURLErrorFailingURLErrorKey: secretURL]
        )
        let nonURLDomain = NSError(
            domain: "CFNetworkCustomDomain",
            code: 7,
            userInfo: [
                NSUnderlyingErrorKey: underlying,
                "endpoint": secretURL
            ]
        )
        let scrubbedNonURL = URLSessionHTTPClient.sanitizedTransportError(nonURLDomain) as NSError
        XCTAssertEqual(scrubbedNonURL.domain, "CFNetworkCustomDomain")
        XCTAssertFalse(String(describing: scrubbedNonURL).contains("TOPSECRET"))

        let plain = NSError(
            domain: "PlainCustomDomain",
            code: 9,
            userInfo: [NSLocalizedDescriptionKey: "plain failure"]
        )
        let unchanged = URLSessionHTTPClient.sanitizedTransportError(plain) as NSError
        XCTAssertTrue(unchanged === plain)

        var invalidUTF8Body = Data("error: ".utf8)
        invalidUTF8Body.append(contentsOf: [0xFF, 0xFE])
        invalidUTF8Body.append(contentsOf: " response_schema unsupported".utf8)
        let decoded = truncatedErrorBody(from: invalidUTF8Body)
        XCTAssertTrue(decoded.contains("error:"))
        XCTAssertTrue(decoded.contains("response_schema unsupported"))
    }

    func testGeminiFallsBackFromJSONSchemaToJSONObjectToPromptOnlyAndCaches() async throws {
        await ProviderRuntimeCapabilityState.reset()
        let ok = #"{"candidates":[{"content":{"parts":[{"text":"{\"candidates\":[{\"text\":\"gemma ok\"}]}"}]}}]}"#
        let client = SequencedMockHTTPClient(responses: [
            (json: #"{"error":{"message":"response_schema is not supported"}}"#, statusCode: 400),
            (json: #"{"error":{"message":"Unsupported response_mime_type: application/json"}}"#, statusCode: 400),
            (json: ok, statusCode: 200),
            (json: ok, statusCode: 200)
        ])
        let provider = GeminiNativeProvider(
            configuration: ProviderConfiguration(
                kind: .geminiNative,
                baseURL: URL(string: "https://gemini-prompt-only.example.com")!,
                apiKey: "key",
                model: "gemma-3-27b-it"
            ),
            httpClient: client
        )

        let first = try await provider.complete(llmRequest)
        XCTAssertEqual(first.candidates.first?.text, "gemma ok")
        XCTAssertEqual(first.diagnostics, ["structured_schema_unsupported"])

        let second = try await provider.complete(llmRequest)
        XCTAssertEqual(second.candidates.first?.text, "gemma ok")
        XCTAssertEqual(second.diagnostics, ["structured_schema_unsupported_cached"])

        let requests = await client.capturedRequests()
        XCTAssertEqual(requests.count, 4)

        let gen0 = try XCTUnwrap((try requestBodyObject(requests[0]))["generationConfig"] as? [String: Any])
        XCTAssertNotNil(gen0["responseSchema"])
        XCTAssertEqual(gen0["responseMimeType"] as? String, "application/json")

        let gen1 = try XCTUnwrap((try requestBodyObject(requests[1]))["generationConfig"] as? [String: Any])
        XCTAssertNil(gen1["responseSchema"])
        XCTAssertEqual(gen1["responseMimeType"] as? String, "application/json")

        let gen2 = try XCTUnwrap((try requestBodyObject(requests[2]))["generationConfig"] as? [String: Any])
        XCTAssertNil(gen2["responseSchema"])
        XCTAssertNil(gen2["responseMimeType"])

        let gen3 = try XCTUnwrap((try requestBodyObject(requests[3]))["generationConfig"] as? [String: Any])
        XCTAssertNil(gen3["responseSchema"])
        XCTAssertNil(gen3["responseMimeType"])

        XCTAssertEqual(
            StructuredOutputFallback.nextFallbackMode(
                after: .jsonObject,
                from: ProviderError.httpStatus(400, #"{"error":{"message":"Unknown name \"responseMimeType\""}}"#),
                providerName: "gemini_native"
            ),
            .promptOnly
        )
    }
}

import Foundation
import XCTest
@testable import KnowTypeAI
import KnowTypeCore
import KnowTypeProviders

final class AIRecommendationRuntimeTests: XCTestCase {
    func testDefaultHardTimeoutIsTenSeconds() {
        XCTAssertEqual(AIRecommendationRuntime.Defaults.hardTimeoutMilliseconds, 10_000)
    }

    func testDefaultDebounceIsThreeHundredFiftyMilliseconds() {
        XCTAssertEqual(AIRecommendationRuntime.Defaults.debounceMilliseconds, 0)
    }

    func testDiagnosticFormatterPreservesPrefixLength() {
        let fields = OSLogAIRecommendationDiagnosticSink.fields(
            for: AIRecommendationDiagnosticEvent(
                stage: .skippedPrefixTooShort,
                rawLength: 5,
                rawRevision: 7,
                prefixLength: 2,
                providerName: "spark"
            )
        )
        let line = InputDebugDiagnostics.formatLine(category: .ai, fields: fields)

        XCTAssertTrue(line.contains("rawLength=5"))
        XCTAssertTrue(line.contains("rawRevision=7"))
        XCTAssertTrue(line.contains("prefixLength=2"))
        XCTAssertTrue(line.contains("provider=spark"))
    }

    func testLazyDefaultCanDisableProviderDebounceForInputMethodFactoryPath() async {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "这个方案可以继续推进。", confidence: 0.8)
        ]))
        let loader = SequencedProviderLoader([provider])
        let diagnosticSink = RecordingDiagnosticSink()
        let runtime = LazyDefaultAIRecommendationRuntime(
            providerLoader: { loader.load() },
            diagnosticSink: diagnosticSink,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )

        let state = await runtime.recommendation(
            for: AIRecommendationRequest(rawInput: "zhegefangan", compositionID: 1)
        )

        guard case .ready = state else {
            return XCTFail("expected ready AI recommendation")
        }
        XCTAssertEqual(loader.count, 1)
        let providerRequestCount = await provider.requests.count
        XCTAssertEqual(providerRequestCount, 1)
        XCTAssertFalse(diagnosticSink.events.contains { $0.stage == .debounceStart })
        XCTAssertFalse(diagnosticSink.events.contains { $0.stage == .debounceEnd })
    }

    func testLazyDefaultRecommendationRetriesProviderLoadAfterMissingProvider() async {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "这个方案可以继续推进。", confidence: 0.8)
        ]))
        let loader = SequencedProviderLoader([nil, provider])
        let providerAvailability = AIRecommendationProviderAvailabilityState()
        let runtime = LazyDefaultAIRecommendationRuntime(
            providerLoader: { loader.load() },
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            providerAvailability: providerAvailability,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(rawInput: "zhegefangan", compositionID: 1)

        XCTAssertEqual(providerAvailability.providerAvailability, .unknown)
        let first = await runtime.recommendation(for: request)
        XCTAssertEqual(providerAvailability.providerAvailability, .unavailable)
        let second = await runtime.recommendation(for: request)
        XCTAssertEqual(providerAvailability.providerAvailability, .available)

        guard case .unavailable(let reason) = first else {
            return XCTFail("expected missing provider on first request")
        }
        XCTAssertEqual(reason, "AI 未配置")
        guard case .ready(let candidate) = second else {
            return XCTFail("expected provider to be loaded on second request")
        }
        XCTAssertEqual(candidate.displayText, "这个方案可以继续推进。")
        XCTAssertEqual(loader.count, 2)
        let providerRequestCount = await provider.requests.count
        XCTAssertEqual(providerRequestCount, 1)
    }

    func testLegacyProviderLoaderDefaultSharesGateAcrossRuntimes() async {
        let provider = ControlledLegacySharedGateLLMProvider(
            providerName: "legacy-shared-gate-\(UUID().uuidString)"
        )
        let firstDocuments = temporaryRecommendationDocumentStores()
        let secondDocuments = temporaryRecommendationDocumentStores()
        let firstRuntime = LazyDefaultAIRecommendationRuntime(
            providerLoader: { provider },
            environmentStore: firstDocuments.environment,
            correctionStore: firstDocuments.correction,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceMilliseconds: 0
        )
        let secondRuntime = LazyDefaultAIRecommendationRuntime(
            providerLoader: { provider },
            environmentStore: secondDocuments.environment,
            correctionStore: secondDocuments.correction,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceMilliseconds: 0
        )
        let request = AIRecommendationRequest(rawInput: "legacysharedgate", compositionID: 1)
        let firstRequestStarts = await provider.firstRequestStartStream()
        let firstTaskCompletions = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )

        let firstTask = Task {
            let state = await firstRuntime.recommendation(for: request)
            firstTaskCompletions.continuation.yield(())
            firstTaskCompletions.continuation.finish()
            return state
        }
        let startResult = await waitForLegacyProviderStart(
            providerStarts: firstRequestStarts,
            firstTaskCompletions: firstTaskCompletions.stream,
            timeoutNanoseconds: 5_000_000_000
        )
        switch startResult {
        case .started:
            break
        case .firstTaskCompleted:
            let state = await firstTask.value
            await provider.releaseAllRequests()
            firstTask.cancel()
            _ = await firstTask.value
            XCTFail("first legacy request completed before provider start: \(state)")
            return
        case .timedOut:
            await provider.releaseAllRequests()
            firstTask.cancel()
            let state = await firstTask.value
            XCTFail("timed out waiting for first legacy provider start: \(state)")
            return
        }
        let firstRequestIsBlocked = await provider.isFirstRequestBlocked
        XCTAssertTrue(firstRequestIsBlocked)

        let secondTask = Task {
            await secondRuntime.recommendation(for: request)
        }
        let secondState = await secondTask.value
        let requestCountWhileFirstIsInFlight = await provider.requestCount

        XCTAssertEqual(secondState, .idle)
        XCTAssertEqual(requestCountWhileFirstIsInFlight, 1)

        await provider.releaseAllRequests()
        let firstState = await firstTask.value
        let finalRequestCount = await provider.requestCount

        guard case .ready(let candidate) = firstState else {
            return XCTFail("expected the admitted legacy request to complete")
        }
        XCTAssertEqual(candidate.displayText, "shared gate completed")
        XCTAssertEqual(finalRequestCount, 1)
    }

    func testTriggerPolicyAllowsThreeCharacterRawInputWithoutLockedPrefix() {
        let policy = AIRecommendationTriggerPolicy.default

        XCTAssertTrue(policy.decision(rawInput: "api", lockedPrefix: nil).isEligible)
        XCTAssertTrue(policy.decision(rawInput: "json", lockedPrefix: nil).isEligible)
        XCTAssertTrue(policy.decision(rawInput: "zhege", lockedPrefix: nil).isEligible)
        XCTAssertTrue(policy.decision(rawInput: "nihao", lockedPrefix: nil).isEligible)
    }

    func testTriggerPolicyRejectsOneOrTwoCharacterRawInputWithoutLockedPrefix() {
        let policy = AIRecommendationTriggerPolicy.default

        XCTAssertEqual(
            policy.decision(rawInput: "n", lockedPrefix: nil),
            .rejected(.rawTooShort)
        )
        XCTAssertEqual(
            policy.decision(rawInput: "ni", lockedPrefix: nil),
            .rejected(.rawTooShort)
        )
        XCTAssertEqual(
            policy.decision(rawInput: " \n", lockedPrefix: nil),
            .rejected(.rawTooShort)
        )
    }

    func testTriggerPolicyKeepsLockedPrefixThresholdStrict() {
        let policy = AIRecommendationTriggerPolicy.default

        XCTAssertEqual(
            policy.decision(rawInput: "wo", lockedPrefix: "我"),
            .rejected(.prefixTooShort)
        )
        XCTAssertTrue(policy.decision(rawInput: "nihao", lockedPrefix: "你好").isEligible)
        XCTAssertTrue(policy.decision(rawInput: "approach", lockedPrefix: "prefix").isEligible)
    }

    func testLegacyTraditionalCandidateDoesNotUseFirstCandidateHint() {
        let request = AIRecommendationRequest(
            rawInput: "zhegefangan",
            candidateHints: [
                AICandidateHint(text: "这个方案", nativeIndex: 0, pageNumber: 0)
            ],
            compositionID: 1
        )

        XCTAssertEqual(request.traditionalCandidate.text, "")
        XCTAssertEqual(request.traditionalCandidate.source, "raw-input")
    }

    func testRecommendationWithoutLockedPrefixIgnoresCandidateHints() async {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "这个方案还可以再细化一下。", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "zhege fangan",
            lockedPrefix: nil,
            candidateHints: [
                AICandidateHint(text: "这个方案", nativeIndex: 0, pageNumber: 0, isHighlighted: true),
                AICandidateHint(text: "这个方向", nativeIndex: 1, pageNumber: 0)
            ],
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)
        let requests = await provider.requests

        guard case .ready(let candidate) = state else {
            return XCTFail("expected ready AI recommendation")
        }
        XCTAssertEqual(candidate.prefixText, "")
        XCTAssertNil(candidate.continuationText)
        XCTAssertEqual(candidate.displayText, "这个方案还可以再细化一下。")
        XCTAssertEqual(requests.first?.lockedPrefix, nil)
        XCTAssertEqual(requests.first?.candidateHints.map(\.text), ["这个方案", "这个方向"])
        XCTAssertEqual(requests.first?.candidateHints.first?.isHighlighted, true)
    }

    func testRecommendationCacheIgnoresCandidateHints() async {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "这个方案还可以再细化一下。", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )

        _ = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "zhegefangan",
                candidateHints: [AICandidateHint(text: "这个方案", nativeIndex: 0, pageNumber: 0)],
                compositionID: 1
            )
        )
        _ = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "zhegefangan",
                candidateHints: [AICandidateHint(text: "这个方向", nativeIndex: 0, pageNumber: 1)],
                compositionID: 1
            )
        )
        _ = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "zhegefangan",
                candidateHints: [AICandidateHint(text: "这个方向", nativeIndex: 0, pageNumber: 1)],
                compositionID: 1
            )
        )

        let requests = await provider.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.first?.candidateHints.map(\.text), ["这个方案"])
        XCTAssertEqual(requests.last?.candidateHints.map(\.text), ["这个方向"])
    }

    func testRecommendationDropsCandidateHintsBeforeProviderRequest() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "这个方案还可以再细化一下。", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "zhege url",
            lockedPrefix: nil,
            candidateHints: [
                AICandidateHint(text: "这个方案", nativeIndex: 0, pageNumber: 0),
                AICandidateHint(text: "API_KEY=sk-abcdefghijklmnopqrstuvwxyz", nativeIndex: 1, pageNumber: 0)
            ],
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)
        let requests = await provider.requests

        guard case .ready(let candidate) = state else {
            return XCTFail("expected ready recommendation")
        }
        XCTAssertEqual(candidate.displayText, "这个方案还可以再细化一下。")
        XCTAssertEqual(requests.first?.candidateHints.map(\.text), ["这个方案"])
        XCTAssertFalse(diagnosticSink.events.contains {
            $0.stage == .skippedProtectedText && $0.reason == "secret_hint_filtered"
        })
    }

    func testRecommendationDoesNotDisableForTechnicalTokensOrAppContext() async {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "can be handled naturally", confidence: 0.82)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "ijustworks",
            lockedPrefix: nil,
            candidateHints: [
                AICandidateHint(text: "InputMethodKit", nativeIndex: 0, pageNumber: 0),
                AICandidateHint(text: "iOS", nativeIndex: 1, pageNumber: 0)
            ],
            appBundleID: "com.apple.dt.Xcode",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)
        let requests = await provider.requests

        guard case .ready(let candidate) = state else {
            return XCTFail("expected provider-backed recommendation")
        }
        XCTAssertEqual(candidate.displayText, "can be handled naturally")
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.rawInput, "ijustworks")
        XCTAssertEqual(requests.first?.candidateHints.map(\.text), ["InputMethodKit", "iOS"])
    }

    func testRecommendationCallsProviderForThreeCharacterRawInputWithoutLockedPrefix() async {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "API latency 可以继续优化。", confidence: 0.82)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "api",
            lockedPrefix: nil,
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)
        let requests = await provider.requests

        guard case .ready(let candidate) = state else {
            return XCTFail("expected provider-backed recommendation")
        }
        XCTAssertEqual(candidate.displayText, "API latency 可以继续优化。")
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.rawInput, "api")
        XCTAssertEqual(requests.first?.candidateHints, [])
    }

    func testRecommendationSkipsTwoCharacterRawInputWithRawTooShortReason() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "你好", confidence: 0.82)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "ni",
            lockedPrefix: nil,
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)
        let requests = await provider.requests

        XCTAssertEqual(state, .ineligible(reason: "AI 无推荐"))
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .skippedPrefixTooShort && $0.reason == "raw_too_short"
        })
    }

    func testShortLockedPrefixDoesNotUseCandidateHintsToBypassCloudThreshold() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "还可以继续推进。", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "wo",
            lockedPrefix: "我",
            candidateHints: [
                AICandidateHint(text: "我觉得这个方案", nativeIndex: 0, pageNumber: 0)
            ],
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)
        let requests = await provider.requests

        XCTAssertEqual(state, .ineligible(reason: "AI 无推荐"))
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .skippedPrefixTooShort && $0.reason == "prefix_too_short"
        })
    }

    func testLockedPrefixWhitespaceIsPreservedInRecommendationDisplayText() async {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "我觉得这个方案还可以再细化一下。", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "wo juede",
            lockedPrefix: "  我觉得这个方案 ",
            candidateHints: [
                AICandidateHint(text: "我觉得这个方案", nativeIndex: 0, pageNumber: 0)
            ],
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)

        guard case .ready(let candidate) = state else {
            return XCTFail("expected ready AI recommendation")
        }
        XCTAssertEqual(candidate.prefixText, "  我觉得这个方案 ")
        XCTAssertEqual(candidate.continuationText, "还可以再细化一下。")
        XCTAssertEqual(candidate.displayText, "  我觉得这个方案 还可以再细化一下。")
    }

    func testRecommendationRepairPreservesPunctuationAndFinalDisplayText() async {
        let cases: [(
            name: String,
            prefix: String,
            providerText: String,
            continuation: String,
            displayText: String
        )] = [
            ("English comma", "I think", "I think, therefore I am", ", therefore I am", "I think, therefore I am"),
            ("Chinese comma", "我觉得这个方案", "我觉得这个方案，还有空间", "，还有空间", "我觉得这个方案，还有空间"),
            ("period", "This works", "This works. Next step.", ". Next step.", "This works. Next step."),
            ("semicolon", "The result", "The result; however", "; however", "The result; however"),
            ("colon", "结论", "结论：可以推进", "：可以推进", "结论：可以推进"),
            ("exact duplicate", "I think,", "I think,, therefore I am", " therefore I am", "I think, therefore I am"),
            ("suffix only", "I think", ", therefore I am", ", therefore I am", "I think, therefore I am"),
            ("leading space after comma", "However,", " I think", " I think", "However, I think"),
            ("leading space after English word", "KnowType", " is fast", " is fast", "KnowType is fast")
        ]

        for testCase in cases {
            let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
                LLMCandidate(text: testCase.providerText, confidence: 0.88)
            ]))
            let runtime = AIRecommendationRuntime(
                provider: provider,
                debounceMilliseconds: 0,
                requestGate: ProviderRequestGate()
            )
            let request = AIRecommendationRequest(
                rawInput: "continuation",
                lockedPrefix: testCase.prefix,
                appBundleID: "com.apple.TextEdit",
                compositionID: 1
            )

            let state = await runtime.recommendation(for: request)

            guard case .ready(let candidate) = state else {
                XCTFail("expected ready AI recommendation: \(testCase.name)")
                continue
            }
            XCTAssertEqual(candidate.prefixText, testCase.prefix, testCase.name)
            XCTAssertEqual(candidate.continuationText, testCase.continuation, testCase.name)
            XCTAssertEqual(candidate.displayText, testCase.displayText, testCase.name)
        }
    }

    func testRecommendationRepairCanReturnPunctuationOnlySuffix() async {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "我觉得这个方案，", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "continuation",
            lockedPrefix: "我觉得这个方案",
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)

        guard case .ready(let candidate) = state else {
            return XCTFail("expected punctuation-only ready recommendation")
        }
        XCTAssertEqual(candidate.continuationText, "，")
        XCTAssertEqual(candidate.displayText, "我觉得这个方案，")
    }

    func testRecommendationRejectsRepeatedPrefixWithOnlyVisualSeparators() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "我觉得这个方案 | ｜", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "continuation",
            lockedPrefix: "我觉得这个方案",
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)

        XCTAssertEqual(state, .ineligible(reason: "AI 无推荐"))
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .sanitizeEmpty && $0.reason == "no_usable_suffix"
        })
    }

    func testRecommendationRejectsPunctuationPrefixedRepeatWithOrWithoutProtocolSeparator() async {
        for providerText in [
            "| ，我觉得这个方案还有问题",
            "，我觉得这个方案还有问题"
        ] {
            let diagnosticSink = RecordingDiagnosticSink()
            let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
                LLMCandidate(text: providerText, confidence: 0.88)
            ]))
            let runtime = AIRecommendationRuntime(
                provider: provider,
                debounceMilliseconds: 0,
                diagnosticSink: diagnosticSink,
                requestGate: ProviderRequestGate()
            )
            let request = AIRecommendationRequest(
                rawInput: "continuation",
                lockedPrefix: "我觉得这个方案",
                appBundleID: "com.apple.TextEdit",
                compositionID: 1
            )

            let state = await runtime.recommendation(for: request)

            XCTAssertEqual(state, .ineligible(reason: "AI 无推荐"), providerText)
            XCTAssertTrue(diagnosticSink.events.contains {
                $0.stage == .sanitizeEmpty && $0.reason == "still_repeats_prefix"
            }, providerText)
        }
    }

    func testRecommendationDiagnosticsRecordSuccessAndCacheHit() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "继续推进", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "nihao",
            traditionalCandidate: CorrectionCandidate(
                text: "你好",
                source: "traditional",
                confidence: 1,
                correctionLevel: .contextual
            ),
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        _ = await runtime.recommendation(for: request)
        _ = await runtime.recommendation(for: request)

        let stages = diagnosticSink.events.map(\.stage)
        XCTAssertTrue(stages.contains(.contextLoaded))
        XCTAssertTrue(stages.contains(.cacheMiss))
        XCTAssertTrue(stages.contains(.providerRequestStart))
        XCTAssertTrue(stages.contains(.providerResponse))
        XCTAssertTrue(stages.contains(.ready))
        XCTAssertTrue(stages.contains(.cacheHit))
        XCTAssertTrue(diagnosticSink.events.allSatisfy { $0.requestID == request.requestID })
        XCTAssertTrue(diagnosticSink.events.allSatisfy { $0.rawLength == "nihao".count })
        XCTAssertTrue(diagnosticSink.events.allSatisfy { $0.prefixLength == "你好".count })
    }

    func testRecommendationSkipsSingleHanPrefixBeforeProviderRequest() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "继续推进", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "wo",
            traditionalCandidate: CorrectionCandidate(
                text: "我",
                source: "traditional",
                confidence: 1,
                correctionLevel: .contextual
            ),
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)
        let requests = await provider.requests

        XCTAssertEqual(state, .ineligible(reason: "AI 无推荐"))
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .skippedPrefixTooShort && $0.reason == "prefix_too_short"
        })
    }

    func testRecommendationCancellationDuringDebounceRecordsNewInputReason() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "API latency 可以继续优化。", confidence: 0.82)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 200,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "api",
            lockedPrefix: nil,
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let task = Task {
            await runtime.recommendation(for: request)
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
        task.cancel()

        let state = await task.value
        let requests = await provider.requests

        XCTAssertEqual(state, .idle)
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .debounceStart && $0.reason == "waiting_for_idle"
        })
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .cancelled && $0.reason == "debounce_cancelled_by_new_input"
        })
    }

    func testProviderCancellationErrorDoesNotEnterCooldownOrUnavailable() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = FailingLLMProvider(error: CancellationError())
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = cancellableRecommendationRequest()

        let first = await runtime.recommendation(for: request)
        let second = await runtime.recommendation(for: request)
        let requestCount = await provider.requestCount

        XCTAssertEqual(first, .idle)
        XCTAssertEqual(second, .idle)
        XCTAssertEqual(requestCount, 2)
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .cancelled && $0.reason == "task_cancelled"
        })
        XCTAssertFalse(diagnosticSink.events.contains { $0.stage == .providerError })
        XCTAssertFalse(diagnosticSink.events.contains { $0.stage == .cooldownActive })
    }

    func testProviderURLErrorCancelledDoesNotEnterCooldownOrUnavailable() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = FailingLLMProvider(error: URLError(.cancelled))
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = cancellableRecommendationRequest()

        let first = await runtime.recommendation(for: request)
        let second = await runtime.recommendation(for: request)
        let requestCount = await provider.requestCount

        XCTAssertEqual(first, .idle)
        XCTAssertEqual(second, .idle)
        XCTAssertEqual(requestCount, 2)
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .cancelled && $0.reason == "transport_cancelled"
        })
        XCTAssertFalse(diagnosticSink.events.contains { $0.stage == .providerError })
        XCTAssertFalse(diagnosticSink.events.contains { $0.stage == .cooldownActive })
    }

    func testRecommendationDiagnosticsRecordStructuredSchemaFallback() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = RecordingLLMProvider(response: LLMResponse(
            candidates: [LLMCandidate(text: "继续推进", confidence: 0.88)],
            diagnostics: ["structured_schema_unsupported"]
        ))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "nihao",
            traditionalCandidate: CorrectionCandidate(
                text: "你好",
                source: "traditional",
                confidence: 1,
                correctionLevel: .contextual
            ),
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        _ = await runtime.recommendation(for: request)

        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .structuredSchemaRequest })
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .structuredSchemaUnsupported && $0.reason == "structured_schema_unsupported"
        })
    }

    func testRecommendationDiagnosticsRecordStructuredDecodeErrors() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = FailingLLMProvider(error: ProviderError.invalidResponse("structured_decode_error: missing candidates"))
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "nihao",
            traditionalCandidate: CorrectionCandidate(
                text: "你好",
                source: "traditional",
                confidence: 1,
                correctionLevel: .contextual
            ),
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)

        XCTAssertEqual(state, .unavailable(reason: "AI 暂不可用"))
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .structuredDecodeError
                && $0.reason == "structured_decode_error: missing candidates"
        })
    }

    func testRecommendationDiagnosticsRecordSanitizerRejectReason() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "你好", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "nihao",
            traditionalCandidate: CorrectionCandidate(
                text: "你好",
                source: "traditional",
                confidence: 1,
                correctionLevel: .contextual
            ),
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)

        XCTAssertEqual(state, .ineligible(reason: "AI 无推荐"))
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .sanitizeReject && $0.reason == "sanitize_reject_same_as_prefix"
        })
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .sanitizeEmpty && $0.reason == "same_as_prefix"
        })
    }

    func testRecommendationReadsContextDocumentsAndCachesResult() async throws {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let environmentURL = directory.appendingPathComponent("ENV.md")
        let correctionURL = directory.appendingPathComponent("CORRECTION.md")
        try """
        # KnowType Environment

        <!-- KNOWTYPE:BEGIN GENERATED -->
        ## Global Style
        - Prefer concise Chinese.
        <!-- KNOWTYPE:END GENERATED -->

        ## User Notes
        """.write(to: environmentURL, atomically: true, encoding: .utf8)
        try """
        # KnowType Correction Instructions

        - Preserve API tokens.
        """.write(to: correctionURL, atomically: true, encoding: .utf8)

        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "继续推进", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: EnvironmentDocumentStore(fileURL: environmentURL),
            correctionStore: CorrectionInstructionStore(fileURL: correctionURL),
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "nihao",
            traditionalCandidate: CorrectionCandidate(
                text: "你好",
                source: "traditional",
                confidence: 1,
                correctionLevel: .contextual
            ),
            appBundleID: "com.apple.TextEdit",
            locale: .zhCN,
            compositionID: 1
        )

        let first = await runtime.recommendation(for: request)
        let second = await runtime.recommendation(for: request)
        let requests = await provider.requests

        guard case .ready(let firstCandidate) = first,
              case .ready(let secondCandidate) = second else {
            return XCTFail("expected ready AI recommendations")
        }
        XCTAssertEqual(firstCandidate.displayText, "你好继续推进")
        XCTAssertEqual(secondCandidate.displayText, "你好继续推进")
        XCTAssertEqual(requests.count, 1)
        let providerRequest = try XCTUnwrap(requests.first)
        XCTAssertEqual(providerRequest.task, .continuation)
        XCTAssertEqual(providerRequest.lockedPrefix, "你好")
        XCTAssertEqual(providerRequest.contextDocuments["ENV.md"]?.contains("Prefer concise Chinese"), true)
        XCTAssertEqual(providerRequest.contextDocuments["CORRECTION.md"]?.contains("Preserve API tokens"), true)
    }

    func testRecommendationCacheIncludesRawInput() async {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "继续推进", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let candidate = CorrectionCandidate(
            text: "你好",
            source: "traditional",
            confidence: 1,
            correctionLevel: .contextual
        )

        _ = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "nihao",
                traditionalCandidate: candidate,
                compositionID: 1
            )
        )
        _ = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "ni hao",
                traditionalCandidate: candidate,
                compositionID: 2
            )
        )
        let requests = await provider.requests

        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.map(\.rawInput), ["nihao", "ni hao"])
    }

    func testRecommendationIncludesLexicalProfileAndCacheKey() async throws {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "继续推进", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let candidate = CorrectionCandidate(
            text: "你好",
            source: "traditional",
            confidence: 1,
            correctionLevel: .contextual
        )
        let builder = LexicalContextBuilder()
        let firstLexical = try! XCTUnwrap(builder.snapshot(rimeCandidates: ["你好"], recentCommits: ["请同步这个方案"]))
        let secondLexical = try! XCTUnwrap(builder.snapshot(rimeCandidates: ["你好"], recentCommits: ["这个方向可以继续"]))

        _ = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "nihao",
                traditionalCandidate: candidate,
                compositionID: 1,
                lexicalContext: firstLexical
            )
        )
        _ = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "nihao",
                traditionalCandidate: candidate,
                compositionID: 1,
                lexicalContext: firstLexical
            )
        )
        _ = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "nihao",
                traditionalCandidate: candidate,
                compositionID: 1,
                lexicalContext: secondLexical
            )
        )
        let requests = await provider.requests

        XCTAssertEqual(requests.count, 2)
        let firstRequest = try XCTUnwrap(requests.first)
        let secondRequest = try XCTUnwrap(requests.dropFirst().first)
        XCTAssertTrue(firstRequest.contextDocuments["LEXICAL_PROFILE.md"]?.contains("请同步这个方案") == true)
        XCTAssertTrue(secondRequest.contextDocuments["LEXICAL_PROFILE.md"]?.contains("这个方向可以继续") == true)
        XCTAssertNotEqual(firstLexical.sha256, secondLexical.sha256)
    }

    func testRecommendationIncludesFeedbackContextAndCacheKey() async throws {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "继续推进", confidence: 0.88)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let candidate = CorrectionCandidate(
            text: "你好",
            source: "traditional",
            confidence: 1,
            correctionLevel: .contextual
        )
        let firstFeedback = AIAcceptedFeedbackContextSnapshot(
            summary: AIAcceptedFeedbackSummary(
                historyHash: "feedback-a",
                feedbackCount: 1,
                strongCount: 1,
                avoidTerms: ["冗长表达"],
                styleAdjustments: ["Prefer shorter AI continuations when context is ambiguous."],
                replacementPatterns: [],
                sourceSummary: ["accepted-ai-feedback-summary: records=1 strong=1 history=feedback"]
            )
        )
        let secondFeedback = AIAcceptedFeedbackContextSnapshot(
            summary: AIAcceptedFeedbackSummary(
                historyHash: "feedback-b",
                feedbackCount: 1,
                strongCount: 1,
                avoidTerms: ["机械复述"],
                styleAdjustments: ["Avoid confidently completing with phrases the user tends to delete soon after accepting."],
                replacementPatterns: [],
                sourceSummary: ["accepted-ai-feedback-summary: records=1 strong=1 history=feedback"]
            )
        )

        let firstState = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "nihao",
                traditionalCandidate: candidate,
                compositionID: 1,
                feedbackContext: firstFeedback
            )
        )
        _ = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "nihao",
                traditionalCandidate: candidate,
                compositionID: 1,
                feedbackContext: firstFeedback
            )
        )
        let secondState = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "nihao",
                traditionalCandidate: candidate,
                compositionID: 1,
                feedbackContext: secondFeedback
            )
        )

        let requests = await provider.requests
        XCTAssertEqual(requests.count, 2)
        let firstRequest = try XCTUnwrap(requests.first)
        let secondRequest = try XCTUnwrap(requests.dropFirst().first)
        XCTAssertTrue(firstRequest.contextDocuments["AI_FEEDBACK.md"]?.contains("冗长表达") == true)
        XCTAssertTrue(secondRequest.contextDocuments["AI_FEEDBACK.md"]?.contains("机械复述") == true)
        XCTAssertNotEqual(firstFeedback.sha256, secondFeedback.sha256)
        guard case .ready(let firstCandidate) = firstState,
              case .ready(let secondCandidate) = secondState else {
            return XCTFail("expected both feedback recommendations to be ready")
        }
        XCTAssertTrue(firstCandidate.contextVersion.contains(String(firstFeedback.sha256.prefix(12))))
        XCTAssertTrue(secondCandidate.contextVersion.contains(String(secondFeedback.sha256.prefix(12))))
        XCTAssertNotEqual(firstCandidate.contextVersion, secondCandidate.contextVersion)
    }

    func testLexicalProfileRetainsTechnicalTokensWhileIgnoringRimeCandidatesAndProtectedInputs() throws {
        let snapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                rimeCandidates: ["当前候选", "API", "JSON"],
                recentCommits: ["请同步这个方案"],
                selectionHistory: [
                    "snake_case",
                    "Swift",
                    "FastAPI",
                    "https://example.com/private",
                    "/Users/zq/project",
                    "sk-abcdefghijklmnopqrstuvwxyz123456"
                ]
            )
        )

        XCTAssertTrue(snapshot.markdown.contains("请同步这个方案"))
        XCTAssertFalse(snapshot.terms.contains { $0.text == "当前候选" })
        XCTAssertFalse(snapshot.terms.contains { $0.text == "API" })
        XCTAssertFalse(snapshot.terms.contains { $0.text == "JSON" })
        XCTAssertTrue(snapshot.terms.contains { $0.text == "snake_case" })
        XCTAssertTrue(snapshot.terms.contains { $0.text == "Swift" })
        XCTAssertTrue(snapshot.terms.contains { $0.text == "FastAPI" })
        XCTAssertFalse(snapshot.terms.contains { $0.text.contains("example.com") })
        XCTAssertFalse(snapshot.terms.contains { $0.text.contains("/Users") })
        XCTAssertFalse(snapshot.terms.contains { $0.text.contains("sk-") })
    }

    func testSecretLikeInputDoesNotCallProvider() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: " should not be used")
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "API_KEY=sk-abcdefghijklmnopqrstuvwxyz",
            traditionalCandidate: CorrectionCandidate(
                text: "API_KEY=sk-abcdefghijklmnopqrstuvwxyz",
                source: "raw",
                confidence: 1,
                correctionLevel: .none
            ),
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)
        let requests = await provider.requests

        XCTAssertEqual(state, .ineligible(reason: "AI 已禁用"))
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .skippedProtectedText && $0.reason == "secret_like_text"
        })
    }

    func testRepeatedProviderFailuresEnterCooldownAfterThreshold() async {
        let provider = FailingLLMProvider(error: ProviderError.httpStatus(503, "unavailable"))
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "nihao",
            traditionalCandidate: CorrectionCandidate(
                text: "你好",
                source: "traditional",
                confidence: 1,
                correctionLevel: .contextual
            ),
            compositionID: 1
        )

        // First 3 consecutive 5xx failures reach the retryable threshold and enter 15s cooldown.
        let first = await runtime.recommendation(for: request)
        let second = await runtime.recommendation(for: request)
        let third = await runtime.recommendation(for: request)
        // Fourth call is short-circuited by gate cooldown without invoking provider.
        let fourth = await runtime.recommendation(for: request)
        let requestCount = await provider.requestCount

        XCTAssertEqual(first, .unavailable(reason: "AI 暂不可用"))
        XCTAssertEqual(second, .unavailable(reason: "AI 暂不可用"))
        XCTAssertEqual(third, .unavailable(reason: "AI 暂不可用"))
        XCTAssertEqual(fourth, .unavailable(reason: "AI 暂不可用"))
        XCTAssertEqual(requestCount, 3)
    }

    func testSharedProviderFailureIsRecordedOnceAcrossThreeConcurrentCallers() async throws {
        let clock = RecommendationGateClock()
        let provider = BlockingFailureLLMProvider(failures: [
            ProviderError.httpStatus(503, "first failure"),
            ProviderError.httpStatus(500, "second failure"),
            ProviderError.httpStatus(502, "third failure")
        ])
        let diagnosticSink = AwaitableRecommendationDiagnosticSink()
        let gate = ProviderRequestGate(now: clock.now)
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: gate
        )
        let request = AIRecommendationRequest(rawInput: "nihao", compositionID: 1)

        let callers = (0..<3).map { _ in
            Task { await runtime.recommendation(for: request) }
        }
        await waitForProviderRequestStarts(
            diagnosticSink.providerRequestStarts,
            count: callers.count
        )
        await provider.releaseFirstRequest()

        var states: [AIRecommendationState] = []
        for caller in callers {
            states.append(await caller.value)
        }

        XCTAssertTrue(
            states.allSatisfy { $0 == .unavailable(reason: "AI 暂不可用") }
        )
        let firstAttemptRequestCount = await provider.requestCount
        XCTAssertEqual(firstAttemptRequestCount, 1)
        // 3 concurrent coalesced callers count as 1 physical failure, below threshold 3 -> no cooldown yet!
        let deadlineAfterFirst = await gate.cooldownDeadline(
            providerIdentity: provider.providerName,
            generation: 0
        )
        XCTAssertNil(deadlineAfterFirst)

        // Two more sequential failures reach threshold 3 and enter 15s cooldown.
        _ = await runtime.recommendation(
            for: AIRecommendationRequest(rawInput: "nihaomore", compositionID: 2)
        )
        let deadlineAfterSecond = await gate.cooldownDeadline(
            providerIdentity: provider.providerName,
            generation: 0
        )
        XCTAssertNil(deadlineAfterSecond)

        _ = await runtime.recommendation(
            for: AIRecommendationRequest(rawInput: "nihaothird", compositionID: 3)
        )
        let finalRequestCount = await provider.requestCount
        XCTAssertEqual(finalRequestCount, 3)
        let deadlineAfterThird = await gate.cooldownDeadline(
            providerIdentity: provider.providerName,
            generation: 0
        )
        let unwrappedDeadlineAfterThird = try XCTUnwrap(deadlineAfterThird)
        XCTAssertEqual(unwrappedDeadlineAfterThird.timeIntervalSince(clock.now()), 15, accuracy: 0.001)
    }

    func testSharedRateLimitFailureKeepsShortGateRetryAfter() async throws {
        let clock = RecommendationGateClock()
        let initialNow = clock.date
        let provider = BlockingFailureLLMProvider(failures: [
            ProviderRateLimitError(retryAfterSeconds: 1, bodyByteCount: 1)
        ])
        let diagnosticSink = AwaitableRecommendationDiagnosticSink()
        let gate = ProviderRequestGate(now: clock.now)
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: gate
        )
        let request = AIRecommendationRequest(rawInput: "nihao", compositionID: 1)

        let callers = (0..<3).map { _ in
            Task { await runtime.recommendation(for: request) }
        }
        await waitForProviderRequestStarts(
            diagnosticSink.providerRequestStarts,
            count: callers.count
        )
        await provider.releaseFirstRequest()

        for caller in callers {
            let state = await caller.value
            XCTAssertEqual(state, .unavailable(reason: "AI 暂不可用"))
        }

        let requestCount = await provider.requestCount
        XCTAssertEqual(requestCount, 1)
        let deadline = await gate.cooldownDeadline(
            providerIdentity: provider.providerName,
            generation: 0
        )
        let gateDeadline = try XCTUnwrap(deadline)
        XCTAssertEqual(gateDeadline.timeIntervalSince(initialNow), 1, accuracy: 0.001)
    }

    func testEmptyRecommendationDoesNotEnterCooldown() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = QueuedLLMProvider(responses: [
            LLMResponse(candidates: []),
            LLMResponse(candidates: [
                LLMCandidate(text: "继续推进", confidence: 0.9)
            ])
        ])
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            diagnosticSink: diagnosticSink,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: "nihao",
            traditionalCandidate: CorrectionCandidate(
                text: "你好",
                source: "traditional",
                confidence: 1,
                correctionLevel: .contextual
            ),
            compositionID: 1
        )

        let first = await runtime.recommendation(for: request)
        let second = await runtime.recommendation(for: request)
        let requestCount = await provider.requestCount

        XCTAssertEqual(first, .ineligible(reason: "AI 无推荐"))
        guard case .ready(let candidate) = second else {
            return XCTFail("expected second recommendation to bypass cooldown")
        }
        XCTAssertEqual(candidate.displayText, "你好继续推进")
        XCTAssertEqual(requestCount, 2)
        let sanitizeEmptyEvents = diagnosticSink.events.filter { $0.stage == .sanitizeEmpty }
        XCTAssertEqual(sanitizeEmptyEvents.count, 1)
        XCTAssertEqual(sanitizeEmptyEvents.first?.candidateCount, 0)
        XCTAssertEqual(sanitizeEmptyEvents.first?.acceptedCount, 0)
    }

    func testHardTimeoutReturnsWithoutWaitingForCancellationResistantProvider() async throws {
        let diagnosticSink = RecordingDiagnosticSink()
        let provider = SlowCancellationResistantLLMProvider()
        let gate = ProviderRequestGate()
        // Seed 2 prior timeouts so this 3rd timeout reaches threshold 3 and triggers cooldown.
        for _ in 0..<2 {
            await gate.recordFailure(
                providerIdentity: provider.providerName,
                generation: 0,
                failure: TimeoutError()
            )
        }
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            hardTimeoutMilliseconds: 20,
            diagnosticSink: diagnosticSink,
            requestGate: gate
        )
        let request = AIRecommendationRequest(
            rawInput: "nihao",
            traditionalCandidate: CorrectionCandidate(
                text: "你好",
                source: "traditional",
                confidence: 1,
                correctionLevel: .contextual
            ),
            compositionID: 1
        )
        let start = Date()

        let state = await runtime.recommendation(for: request)
        let requestCount = await provider.requestCount

        XCTAssertEqual(state, .unavailable(reason: "AI 请求超时"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
        XCTAssertEqual(requestCount, 1)
        let timeoutEvent = diagnosticSink.events.first { $0.stage == .timeout }
        XCTAssertEqual(timeoutEvent?.reason, "hard_timeout")
        XCTAssertNotNil(timeoutEvent?.elapsedMilliseconds)

        do {
            _ = try await gate.execute(providerIdentity: provider.providerName, generation: 0) { 1 }
            XCTFail("timed-out transport must retain the shared gate lease")
        } catch ProviderRequestGateError.busy {
            // Expected while the cancellation-resistant transport is still running.
        }

        let providerDeadline = Date().addingTimeInterval(2)
        while !(await provider.isFinished), Date() < providerDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let providerDidFinish = await provider.isFinished
        XCTAssertTrue(providerDidFinish)

        var observedCooldown = false
        let gateDeadline = Date().addingTimeInterval(2)
        while !observedCooldown, Date() < gateDeadline {
            do {
                _ = try await gate.execute(providerIdentity: provider.providerName, generation: 0) { 2 }
                XCTFail("late provider success must not clear the caller timeout cooldown")
                break
            } catch ProviderRequestGateError.busy {
                try await Task.sleep(nanoseconds: 20_000_000)
            } catch ProviderRequestGateError.cooldown {
                observedCooldown = true
            }
        }
        XCTAssertTrue(observedCooldown)

        await gate.invalidate(providerIdentity: provider.providerName, generation: 0)
        let value = try await gate.execute(providerIdentity: provider.providerName, generation: 1) { 3 }
        XCTAssertEqual(value, 3)
    }

    func testSingleFlightTimeoutIsRecordedOnceByAttemptOwner() async throws {
        let fixedNow = Date()
        let provider = SlowCancellationResistantLLMProvider()
        let gate = ProviderRequestGate(now: { fixedNow })
        // Seed 2 prior timeouts so the single-flight attempt reaches threshold 3 -> 15s (not 30s).
        for _ in 0..<2 {
            await gate.recordFailure(
                providerIdentity: provider.providerName,
                generation: 0,
                failure: TimeoutError()
            )
        }
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            hardTimeoutMilliseconds: 100,
            requestGate: gate
        )
        let request = AIRecommendationRequest(
            rawInput: "nihao",
            traditionalCandidate: CorrectionCandidate(
                text: "你好",
                source: "traditional",
                confidence: 1,
                correctionLevel: .contextual
            ),
            compositionID: 1
        )

        let owner = Task { await runtime.recommendation(for: request) }
        let startDeadline = Date().addingTimeInterval(2)
        while Date() < startDeadline {
            if await provider.requestCount > 0 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let startedRequestCount = await provider.requestCount
        XCTAssertEqual(startedRequestCount, 1)
        let waiter = Task { await runtime.recommendation(for: request) }
        let ownerState = await owner.value
        let waiterState = await waiter.value

        XCTAssertEqual(ownerState, .unavailable(reason: "AI 请求超时"))
        XCTAssertEqual(waiterState, .unavailable(reason: "AI 请求超时"))
        let requestCount = await provider.requestCount
        XCTAssertEqual(requestCount, 1)
        let deadline = await gate.cooldownDeadline(
            providerIdentity: provider.providerName,
            generation: 0
        )
        let cooldownDeadline = try XCTUnwrap(deadline)
        XCTAssertEqual(cooldownDeadline.timeIntervalSince(fixedNow), 15, accuracy: 0.001)

        let finishDeadline = Date().addingTimeInterval(2)
        while !(await provider.isFinished), Date() < finishDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let providerFinished = await provider.isFinished
        XCTAssertTrue(providerFinished)
    }

    func testOversizedRawInputSkipsProviderWithoutRecordingFailure() async {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "不应发送", confidence: 0.9)
        ]))
        let runtime = AIRecommendationRuntime(
            provider: provider,
            debounceMilliseconds: 0,
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(
            rawInput: String(repeating: "界", count: 4_097),
            compositionID: 1
        )

        let state = await runtime.recommendation(for: request)

        XCTAssertEqual(state, .ineligible(reason: "AI 输入过长"))
        let requests = await provider.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testEnvironmentProjectionBudgetCountsBodiesWithoutCanonicalSeparators() throws {
        func environment(generated: String, userNotes: String) -> String {
            """
            # KnowType Environment

            <!-- KNOWTYPE:BEGIN GENERATED -->
            \(generated)
            <!-- KNOWTYPE:END GENERATED -->

            ## User Notes
            \(userNotes)
            """
        }

        let exactGenerated = LLMRequest(
            task: .continuation,
            rawInput: "abc",
            contextDocuments: [
                "ENV.md": environment(
                    generated: String(repeating: "g", count: 4 * 1_024),
                    userNotes: ""
                )
            ]
        )
        XCTAssertNoThrow(try ProviderRequestBudget.validate(exactGenerated))

        let oversizedGenerated = LLMRequest(
            task: .continuation,
            rawInput: "abc",
            contextDocuments: [
                "ENV.md": environment(
                    generated: String(repeating: "g", count: 4 * 1_024 + 1),
                    userNotes: ""
                )
            ]
        )
        XCTAssertThrowsError(try ProviderRequestBudget.validate(oversizedGenerated)) { error in
            XCTAssertEqual((error as? ProviderRequestBudgetError)?.component, "generated")
            XCTAssertEqual((error as? ProviderRequestBudgetError)?.byteCount, 4 * 1_024 + 1)
        }

        let exactUserNotes = LLMRequest(
            task: .continuation,
            rawInput: "abc",
            contextDocuments: [
                "ENV.md": environment(
                    generated: "generated",
                    userNotes: String(repeating: "u", count: 4 * 1_024)
                )
            ]
        )
        XCTAssertNoThrow(try ProviderRequestBudget.validate(exactUserNotes))

        let oversizedUserNotes = LLMRequest(
            task: .continuation,
            rawInput: "abc",
            contextDocuments: [
                "ENV.md": environment(
                    generated: "generated",
                    userNotes: String(repeating: "u", count: 4 * 1_024 + 1)
                )
            ]
        )
        XCTAssertThrowsError(try ProviderRequestBudget.validate(oversizedUserNotes)) { error in
            XCTAssertEqual((error as? ProviderRequestBudgetError)?.component, "user_notes")
            XCTAssertEqual((error as? ProviderRequestBudgetError)?.byteCount, 4 * 1_024 + 1)
        }
    }

    func testDocumentStoresCreateDefaultsAndPreserveUserNotes() throws {
        let directory = temporaryDirectory()
        let environmentStore = EnvironmentDocumentStore(
            fileURL: directory.appendingPathComponent("ENV.md")
        )
        let correctionStore = CorrectionInstructionStore(
            fileURL: directory.appendingPathComponent("CORRECTION.md")
        )

        let environment = try environmentStore.loadSnapshot()
        let correction = try correctionStore.loadSnapshot()

        XCTAssertTrue(environment.content.contains("## User Notes"))
        XCTAssertTrue(correction.content.contains("临近键"))

        let updated = try environmentStore.replaceGeneratedSection(with: "## Global Style\n- Test style.")
        XCTAssertTrue(updated.content.contains("## Global Style\n- Test style."))
        XCTAssertTrue(updated.content.contains("## User Notes"))
    }

    func testCorrectionStoreTruncatesContentOverFourKiBFailOpen() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let correctionURL = directory.appendingPathComponent("CORRECTION.md")
        try Data(repeating: 0x61, count: 4 * 1_024 + 100).write(to: correctionURL)
        let store = CorrectionInstructionStore(fileURL: correctionURL)

        let snapshot = try store.loadSnapshot()
        XCTAssertLessThanOrEqual(Data(snapshot.content.utf8).count, AIRequestBudget.correction)
        XCTAssertFalse(snapshot.content.isEmpty)
    }

    func testCorrectionStoreSetsPrivatePermissionsOnCreateWithoutChmodOnRead() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let correctionURL = directory.appendingPathComponent("CORRECTION.md")
        let store = CorrectionInstructionStore(fileURL: correctionURL)

        _ = try store.loadSnapshot()
        var permissions = try FileManager.default.attributesOfItem(
            atPath: correctionURL.path
        )[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)

        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: correctionURL.path
        )
        _ = try store.loadSnapshot()
        permissions = try FileManager.default.attributesOfItem(
            atPath: correctionURL.path
        )[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o644)
    }

    func testEnvironmentReplacementPreservesExistingContentWhenMarkersAreMissing() {
        let current = """
        # KnowType Environment

        ## User Notes
        - Keep this manual note.
        """

        let updated = EnvironmentDocumentStore.replacingGeneratedSection(
            in: current,
            with: "## Global Style\n- Learned style."
        )

        XCTAssertTrue(updated.contains("## Global Style\n- Learned style."))
        XCTAssertTrue(updated.contains("## User Notes"))
        XCTAssertTrue(updated.contains("- Keep this manual note."))
    }

    func testEnvironmentReplacementRepairsDuplicateGeneratedMarkers() {
        let current = """
        # KnowType Environment

        <!-- KNOWTYPE:BEGIN GENERATED -->
        ## Global Style
        - Old generated section.
        <!-- KNOWTYPE:END GENERATED -->

        # KnowType Environment

        <!-- KNOWTYPE:BEGIN GENERATED -->
        ## Global Style
        - Duplicate generated section.
        <!-- KNOWTYPE:END GENERATED -->

        ## User Notes
        - Keep this manual note.
        """

        let updated = EnvironmentDocumentStore.replacingGeneratedSection(
            in: current,
            with: "## Global Style\n- Learned style."
        )

        XCTAssertEqual(updated.components(separatedBy: EnvironmentDocumentStore.generatedStart).count - 1, 1)
        XCTAssertEqual(updated.components(separatedBy: EnvironmentDocumentStore.generatedEnd).count - 1, 1)
        XCTAssertTrue(updated.contains("## Global Style\n- Learned style."))
        XCTAssertFalse(updated.contains("Duplicate generated section"))
        XCTAssertTrue(updated.contains("## User Notes"))
        XCTAssertTrue(updated.contains("- Keep this manual note."))
    }

    func testEnvironmentRepairPreservesUnmatchedDuplicateBeginAndStandaloneEnd() {
        let current = """
        # KnowType Environment

        <!-- KNOWTYPE:BEGIN GENERATED -->
        ## Global Style
        - Old generated section.
        <!-- KNOWTYPE:END GENERATED -->

        ## User Notes
        - The next line is literal documentation.
        <!-- KNOWTYPE:END GENERATED -->
        <!-- KNOWTYPE:BEGIN GENERATED -->
        - A literal paired marker block in notes must be preserved.
        <!-- KNOWTYPE:END GENERATED -->
        <!-- KNOWTYPE:BEGIN GENERATED -->
        - Keep this unmatched marker and everything after it.
        - Keep this manual note.
        """

        let repaired = EnvironmentDocumentStore.repairingGeneratedSectionMarkers(in: current)

        XCTAssertTrue(repaired.contains("- The next line is literal documentation."))
        XCTAssertTrue(repaired.contains("<!-- KNOWTYPE:END GENERATED -->"))
        XCTAssertTrue(repaired.contains("- A literal paired marker block in notes must be preserved."))
        XCTAssertTrue(repaired.contains("- Keep this unmatched marker and everything after it."))
        XCTAssertTrue(repaired.contains("- Keep this manual note."))
    }

    func testEnvironmentLoadNormalizesDuplicateGeneratedMarkersFailOpenAndDigestPersistsCleanly() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let environmentURL = directory.appendingPathComponent("ENV.md")
        let polluted = """
        # KnowType Environment

        <!-- KNOWTYPE:BEGIN GENERATED -->
        ## Global Style
        - Keep generated.
        <!-- KNOWTYPE:END GENERATED -->

        <!-- KNOWTYPE:BEGIN GENERATED -->
        ## Global Style
        - Remove duplicate.
        <!-- KNOWTYPE:END GENERATED -->

        ## User Notes
        - Keep user note.
        """
        try Data(polluted.utf8).write(to: environmentURL, options: .atomic)

        let store = EnvironmentDocumentStore(fileURL: environmentURL)
        let snapshot = try store.loadSnapshot()
        XCTAssertEqual(snapshot.content.components(separatedBy: EnvironmentDocumentStore.generatedStart).count - 1, 1)
        XCTAssertEqual(snapshot.content.components(separatedBy: EnvironmentDocumentStore.generatedEnd).count - 1, 1)
        XCTAssertFalse(snapshot.content.contains("Remove duplicate"))
        XCTAssertTrue(snapshot.content.contains("- Keep user note."))

        let updated = try store.replaceGeneratedSection(with: "## Global Style\n- Fresh digest.")
        let diskContent = try String(contentsOf: environmentURL, encoding: .utf8)
        XCTAssertEqual(updated.content, diskContent)
        XCTAssertTrue(diskContent.contains("- Keep user note."))
    }

    func testEnvironmentLoadSucceedsFailOpenInReadOnlyDirectory() throws {
        let fileManager = FileManager.default
        let directory = temporaryDirectory()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? fileManager.removeItem(at: directory)
        }
        let environmentURL = directory.appendingPathComponent("ENV.md")
        let polluted = """
        <!-- KNOWTYPE:BEGIN GENERATED -->
        ## Global Style
        - Keep generated.
        <!-- KNOWTYPE:END GENERATED -->

        ## User Notes
        - Keep user note.
        """
        try Data(polluted.utf8).write(to: environmentURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)

        let store = EnvironmentDocumentStore(fileURL: environmentURL)
        let snapshot = try store.loadSnapshot()
        XCTAssertTrue(snapshot.content.contains("- Keep generated."))
        XCTAssertTrue(snapshot.content.contains("- Keep user note."))
        let diskContent = try String(contentsOf: environmentURL, encoding: .utf8)
        XCTAssertEqual(diskContent, polluted)
    }

    func testCorruptGatePersistenceFailsOpenResetsCacheAndServesRecommendationImmediately() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let gateStateURL = directory.appendingPathComponent("gate.json")
        try Data("corrupt-gate-state".utf8).write(to: gateStateURL)
        let clock = RecommendationGateClock()
        let gateProbe = ProviderRequestGateTestProbe()
        let gate = ProviderRequestGate(
            now: clock.now,
            persistenceURL: gateStateURL,
            testProbe: gateProbe
        )
        let environmentURL = directory.appendingPathComponent("ENV.md")
        let correctionURL = directory.appendingPathComponent("CORRECTION.md")
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "恢复成功", confidence: 0.9)
        ]))
        let diagnostics = RecordingDiagnosticSink()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: EnvironmentDocumentStore(fileURL: environmentURL),
            correctionStore: CorrectionInstructionStore(fileURL: correctionURL),
            debounceMilliseconds: 0,
            diagnosticSink: diagnostics,
            requestGate: gate
        )
        let sensitiveInput = "failopen-recommendation-private-input"
        let request = AIRecommendationRequest(rawInput: sensitiveInput, compositionID: 42)

        let state = await runtime.recommendation(for: request)

        guard case .ready(let candidate) = state else {
            return XCTFail("corrupt gate cache must fail open and serve recommendation immediately, got \(state)")
        }
        XCTAssertEqual(candidate.displayText, "恢复成功")
        let providerRequests = await provider.requests
        XCTAssertEqual(providerRequests.count, 1)
        XCTAssertEqual(gateProbe.persistenceResetCount, 1)
        XCTAssertEqual(gateProbe.admittedAttemptCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: gateStateURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: environmentURL.path))
        XCTAssertFalse(String(describing: diagnostics.events).contains(sensitiveInput))
    }

    func testJoinOnlyInsertsSpaceBetweenHanAndASCIIAlphanumeric() {
        XCTAssertEqual(AIRecommendationRuntime.join(prefix: "你好", continuation: "API"), "你好 API")
        XCTAssertEqual(AIRecommendationRuntime.join(prefix: "测试", continuation: "123"), "测试 123")
        XCTAssertEqual(AIRecommendationRuntime.join(prefix: "KnowType", continuation: "s"), "KnowTypes")
        XCTAssertEqual(AIRecommendationRuntime.join(prefix: "hello", continuation: "world"), "helloworld")
        XCTAssertEqual(AIRecommendationRuntime.join(prefix: "v1", continuation: "alpha"), "v1alpha")
        XCTAssertEqual(AIRecommendationRuntime.join(prefix: "KnowType ", continuation: "API"), "KnowType API")
        XCTAssertEqual(AIRecommendationRuntime.join(prefix: "你好", continuation: "世界"), "你好世界")
    }

    func testAIRequestBudgetMatchesProviderRequestBudgetSingleSourceOfTruth() {
        XCTAssertEqual(AIRequestBudget.recommendationLogicalPayload, ProviderRequestBudget.recommendationLogicalPayload)
        XCTAssertEqual(AIRequestBudget.recommendationHTTPBody, ProviderRequestBudget.recommendationHTTPBody)
        XCTAssertEqual(AIRequestBudget.digestEvents, ProviderRequestBudget.digestEvents)
        XCTAssertEqual(AIRequestBudget.digestEnvironmentProjection, ProviderRequestBudget.digestEnvironmentProjection)
        XCTAssertEqual(AIRequestBudget.digestLogicalPayload, ProviderRequestBudget.digestLogicalPayload)
        XCTAssertEqual(AIRequestBudget.digestHTTPBody, ProviderRequestBudget.digestHTTPBody)
        XCTAssertEqual(AIRequestBudget.generated, ProviderRequestBudget.generated)
        XCTAssertEqual(AIRequestBudget.userNotes, ProviderRequestBudget.userNotes)
        XCTAssertEqual(AIRequestBudget.correction, ProviderRequestBudget.correction)
        XCTAssertEqual(AIRequestBudget.lexical, ProviderRequestBudget.lexical)
        XCTAssertEqual(AIRequestBudget.feedback, ProviderRequestBudget.feedback)
        XCTAssertEqual(AIRequestBudget.rawInput, ProviderRequestBudget.rawInput)
        XCTAssertEqual(AIRequestBudget.lockedPrefix, ProviderRequestBudget.lockedPrefix)
    }

    func testWithTimeoutAlwaysResumesContinuationOnceAcrossRaces() async throws {
        // 1. onTimeout claims timeout and returns false -> operation completion must still resume continuation.
        let gate1 = AsyncStream<Void>.makeStream()
        let valueWhenClaimedFalse = try await withTimeout(
            nanoseconds: 5_000_000,
            onTimeout: { claim in
                XCTAssertTrue(claim())
                gate1.continuation.yield()
                gate1.continuation.finish()
                return false
            },
            operation: {
                for await _ in gate1.stream { break }
                return 42
            }
        )
        XCTAssertEqual(valueWhenClaimedFalse, 42)

        // 2. onTimeout claims timeout and throws custom error -> error must resume continuation.
        struct ProbeTimeoutCallbackError: Error, Equatable {}
        do {
            _ = try await withTimeout(
                nanoseconds: 5_000_000,
                onTimeout: { claim in
                    XCTAssertTrue(claim())
                    throw ProbeTimeoutCallbackError()
                },
                operation: {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                    return 1
                }
            )
            XCTFail("expected ProbeTimeoutCallbackError")
        } catch is ProbeTimeoutCallbackError {
            // Expected.
        }

        // 3. onTimeout claims timeout and throws CancellationError -> operation completion still resolves.
        let gate3 = AsyncStream<Void>.makeStream()
        let valueAfterCallbackCancel = try await withTimeout(
            nanoseconds: 5_000_000,
            onTimeout: { claim in
                XCTAssertTrue(claim())
                gate3.continuation.yield()
                gate3.continuation.finish()
                throw CancellationError()
            },
            operation: {
                for await _ in gate3.stream { break }
                return 99
            }
        )
        XCTAssertEqual(valueAfterCallbackCancel, 99)

        // 4. Stress race: concurrent completion, timeout, and parent task cancellation.
        for iteration in 0..<40 {
            let task = Task<Int, Error> {
                try await withTimeout(
                    nanoseconds: UInt64((iteration % 5) + 1) * 1_000_000,
                    onTimeout: { claim in
                        guard claim() else { return false }
                        if iteration % 3 == 0 {
                            try? await Task.sleep(nanoseconds: 1_000_000)
                            return false
                        }
                        return true
                    },
                    operation: {
                        try await Task.sleep(nanoseconds: UInt64((iteration % 4) + 1) * 1_000_000)
                        return iteration
                    }
                )
            }
            if iteration % 2 == 0 {
                try? await Task.sleep(nanoseconds: 1_000_000)
                task.cancel()
            }
            _ = try? await task.value
        }
    }

    func testSlowUnwindingCancelledAttemptDoesNotStallNewRequestForHardTimeout() async {
        let provider = CancellationAwareBlockedFirstLLMProvider(
            providerName: "slow-unwind-bounded-drain-\(UUID().uuidString)",
            cancellationUnwindDelayNanoseconds: 2_000_000_000
        )
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            hardTimeoutMilliseconds: 10_000,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let firstRequest = AIRecommendationRequest(rawInput: "firstslow", compositionID: 1)
        let secondRequest = AIRecommendationRequest(rawInput: "secondfast", compositionID: 2)
        let firstStarts = await provider.firstRequestStartStream()
        let firstCompletions = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))

        let firstTask = Task {
            let state = await runtime.recommendation(for: firstRequest)
            firstCompletions.continuation.yield(())
            firstCompletions.continuation.finish()
            return state
        }
        let startResult = await waitForLegacyProviderStart(
            providerStarts: firstStarts,
            firstTaskCompletions: firstCompletions.stream,
            timeoutNanoseconds: 5_000_000_000
        )
        guard case .started = startResult else {
            firstTask.cancel()
            _ = await firstTask.value
            return XCTFail("first request did not enter provider: \(startResult)")
        }

        firstTask.cancel()
        let startedSecond = Date()
        _ = await runtime.recommendation(for: secondRequest)
        let elapsed = Date().timeIntervalSince(startedSecond)

        // Bounded ~100ms drainage grace must not stall for 2s unwind or 10s hard timeout.
        XCTAssertLessThan(elapsed, 0.8)
        _ = await firstTask.value
    }

    func testCancellingInFlightRecommendationTaskReleasesRequestGateForImmediateNextSession() async {
        let provider = CancellationAwareBlockedFirstLLMProvider(
            providerName: "cancelled-inflight-gate-\(UUID().uuidString)",
            cancellationUnwindDelayNanoseconds: 40_000_000
        )
        let documents = temporaryRecommendationDocumentStores()
        let requestGate = ProviderRequestGate()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            hardTimeoutMilliseconds: 10_000,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: requestGate
        )
        let firstRequest = AIRecommendationRequest(rawInput: "firstsession", compositionID: 1)
        let secondRequest = AIRecommendationRequest(rawInput: "secondsession", compositionID: 2)
        let firstRequestStarts = await provider.firstRequestStartStream()
        let firstTaskCompletions = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )

        let firstTask = Task {
            let state = await runtime.recommendation(for: firstRequest)
            firstTaskCompletions.continuation.yield(())
            firstTaskCompletions.continuation.finish()
            return state
        }
        let startResult = await waitForLegacyProviderStart(
            providerStarts: firstRequestStarts,
            firstTaskCompletions: firstTaskCompletions.stream,
            timeoutNanoseconds: 5_000_000_000
        )
        guard case .started = startResult else {
            firstTask.cancel()
            _ = await firstTask.value
            return XCTFail("first request did not enter provider before cancellation: \(startResult)")
        }

        // Cancel the first task while the first provider call is suspended; cancellation must propagate to the underlying attempt task and wait for its slow (>200ms) unwind to release ProviderRequestGate.
        firstTask.cancel()
        let secondState = await runtime.recommendation(for: secondRequest)
        let firstState = await firstTask.value

        XCTAssertEqual(firstState, .idle)
        guard case .ready(let candidate) = secondState else {
            return XCTFail("expected immediate second session request to succeed after first task cancellation, got \(secondState)")
        }
        XCTAssertEqual(candidate.displayText, "shared gate completed")
        let finalRequestCount = await provider.requestCount
        XCTAssertEqual(finalRequestCount, 2)
    }

    func testCancellingOneCoalescedWaiterUnblocksImmediatelyWhileSurvivingWaiterCompletes() async {
        let provider = ControlledLegacySharedGateLLMProvider(
            providerName: "coalesced-waiters-\(UUID().uuidString)"
        )
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            hardTimeoutMilliseconds: 10_000,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let sharedRequest = AIRecommendationRequest(rawInput: "sharedinput", compositionID: 1)
        let firstRequestStarts = await provider.firstRequestStartStream()
        let firstTaskCompletions = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )

        let waiterA = Task {
            let state = await runtime.recommendation(for: sharedRequest)
            firstTaskCompletions.continuation.yield(())
            firstTaskCompletions.continuation.finish()
            return state
        }
        let startResult = await waitForLegacyProviderStart(
            providerStarts: firstRequestStarts,
            firstTaskCompletions: firstTaskCompletions.stream,
            timeoutNanoseconds: 5_000_000_000
        )
        guard case .started = startResult else {
            waiterA.cancel()
            await provider.releaseAllRequests()
            _ = await waiterA.value
            return XCTFail("shared request did not enter provider: \(startResult)")
        }

        let waiterB = Task {
            await runtime.recommendation(for: sharedRequest)
        }
        try? await Task.sleep(nanoseconds: 25_000_000)

        // Cancel waiterA while provider is still blocked; waiterA must return .idle promptly without waiting for provider release.
        waiterA.cancel()
        let waiterAState = await waiterA.value
        XCTAssertEqual(waiterAState, .idle)

        await provider.releaseAllRequests()
        let waiterBState = await waiterB.value
        guard case .ready(let candidate) = waiterBState else {
            return XCTFail("expected surviving coalesced waiter to succeed, got \(waiterBState)")
        }
        XCTAssertEqual(candidate.displayText, "shared gate completed")
        let finalRequestCount = await provider.requestCount
        XCTAssertEqual(finalRequestCount, 1)
    }

    func testCancellingAttemptOnOneProviderDoesNotDelayDifferentProviderOnSharedGate() async {
        let slowProviderA = CancellationAwareBlockedFirstLLMProvider(
            providerName: "provider-a-\(UUID().uuidString)",
            cancellationUnwindDelayNanoseconds: 800_000_000
        )
        let fastProviderB = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "fast provider B", confidence: 0.9)
        ]))
        let documents = temporaryRecommendationDocumentStores()
        let sharedGate = ProviderRequestGate()
        let runtimeA = AIRecommendationRuntime(
            provider: slowProviderA,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            hardTimeoutMilliseconds: 10_000,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: sharedGate,
            providerIdentity: "provider-a"
        )
        let runtimeB = AIRecommendationRuntime(
            provider: fastProviderB,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            hardTimeoutMilliseconds: 10_000,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: sharedGate,
            providerIdentity: "provider-b"
        )
        let firstRequest = AIRecommendationRequest(rawInput: "providerainput", compositionID: 1)
        let secondRequest = AIRecommendationRequest(rawInput: "providerbinput", compositionID: 2)
        let firstRequestStarts = await slowProviderA.firstRequestStartStream()
        let firstTaskCompletions = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )

        let taskA = Task {
            let state = await runtimeA.recommendation(for: firstRequest)
            firstTaskCompletions.continuation.yield(())
            firstTaskCompletions.continuation.finish()
            return state
        }
        let startResult = await waitForLegacyProviderStart(
            providerStarts: firstRequestStarts,
            firstTaskCompletions: firstTaskCompletions.stream,
            timeoutNanoseconds: 5_000_000_000
        )
        guard case .started = startResult else {
            taskA.cancel()
            _ = await taskA.value
            return XCTFail("provider A request did not enter provider: \(startResult)")
        }

        taskA.cancel()
        let startB = Date()
        let stateB = await runtimeB.recommendation(for: secondRequest)
        let elapsedB = Date().timeIntervalSince(startB)
        _ = await taskA.value

        guard case .ready(let candidate) = stateB else {
            return XCTFail("expected provider B request to succeed immediately, got \(stateB)")
        }
        XCTAssertEqual(candidate.displayText, "fast provider B")
        XCTAssertLessThan(elapsedB, 0.5)
    }

    func testCancellingAttemptDoesNotDelayCacheHitOnSameProvider() async {
        let provider = CancellationAwareBlockedFirstLLMProvider(
            providerName: "cache-hit-while-cancelling-\(UUID().uuidString)",
            cancellationUnwindDelayNanoseconds: 800_000_000,
            blockedRawInput: "blockedinput"
        )
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            hardTimeoutMilliseconds: 10_000,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let cachedRequest = AIRecommendationRequest(rawInput: "cachedinput", compositionID: 1)
        let blockedRequest = AIRecommendationRequest(rawInput: "blockedinput", compositionID: 2)

        let initialCachedState = await runtime.recommendation(for: cachedRequest)
        guard case .ready(let initialCandidate) = initialCachedState else {
            return XCTFail("expected initial cache population to succeed, got \(initialCachedState)")
        }
        XCTAssertEqual(initialCandidate.displayText, "shared gate completed")

        let blockedStarts = await provider.firstRequestStartStream()
        let blockedCompletions = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let blockedTask = Task {
            let state = await runtime.recommendation(for: blockedRequest)
            blockedCompletions.continuation.yield(())
            blockedCompletions.continuation.finish()
            return state
        }
        let startResult = await waitForLegacyProviderStart(
            providerStarts: blockedStarts,
            firstTaskCompletions: blockedCompletions.stream,
            timeoutNanoseconds: 5_000_000_000
        )
        guard case .started = startResult else {
            blockedTask.cancel()
            _ = await blockedTask.value
            return XCTFail("blocked request did not enter provider: \(startResult)")
        }

        blockedTask.cancel()
        let cacheHitStart = Date()
        let cachedHitState = await runtime.recommendation(for: cachedRequest)
        let cacheHitElapsed = Date().timeIntervalSince(cacheHitStart)
        _ = await blockedTask.value

        guard case .ready(let candidate) = cachedHitState else {
            return XCTFail("expected immediate cache hit while cancelled transport unwinds, got \(cachedHitState)")
        }
        XCTAssertEqual(candidate.displayText, "shared gate completed")
        XCTAssertLessThan(cacheHitElapsed, 0.3)
    }

    func testConcurrentIdenticalRequestsCoalesceAcrossCompletionAndCachePublicationBoundary() async {
        let provider = ControlledLegacySharedGateLLMProvider(
            providerName: "coalesce-completion-boundary-\(UUID().uuidString)"
        )
        let documents = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            debounceMilliseconds: 0,
            hardTimeoutMilliseconds: 10_000,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let request = AIRecommendationRequest(rawInput: "samepayload", compositionID: 1)
        let firstStarts = await provider.firstRequestStartStream()
        let firstCompletions = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let firstTask = Task {
            let state = await runtime.recommendation(for: request)
            firstCompletions.continuation.yield(())
            firstCompletions.continuation.finish()
            return state
        }
        let startResult = await waitForLegacyProviderStart(
            providerStarts: firstStarts,
            firstTaskCompletions: firstCompletions.stream,
            timeoutNanoseconds: 5_000_000_000
        )
        guard case .started = startResult else {
            firstTask.cancel()
            _ = await firstTask.value
            return XCTFail("first request did not enter provider: \(startResult)")
        }

        let followerTasks = (0..<8).map { _ in
            Task {
                await runtime.recommendation(for: request)
            }
        }
        await provider.releaseAllRequests()
        let postReleaseTask = Task {
            await runtime.recommendation(for: request)
        }

        var states: [AIRecommendationState] = [await firstTask.value]
        for task in followerTasks {
            states.append(await task.value)
        }
        states.append(await postReleaseTask.value)

        for state in states {
            guard case .ready(let candidate) = state else {
                return XCTFail("expected ready state, got \(state)")
            }
            XCTAssertEqual(candidate.displayText, "shared gate completed")
        }
        let providerRequestCount = await provider.requestCount
        XCTAssertEqual(providerRequestCount, 1)
    }

    func testIsEligibleForProviderDispatchEnforcesUTF8BudgetAndClampsLargeMilliseconds() async {
        _ = AIRecommendationRuntime(
            provider: nil,
            debounceMilliseconds: Int.max,
            hardTimeoutMilliseconds: Int.max,
            cancellingDrainGraceMilliseconds: Int.max
        )

        let oversizedRaw = AIRecommendationRequest(
            rawInput: String(repeating: "a", count: ProviderRequestBudget.rawInput + 1),
            lockedPrefix: "正常前缀：",
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )
        let oversizedMultibytePrefix = AIRecommendationRequest(
            rawInput: "jixu",
            lockedPrefix: String(repeating: "汉", count: (ProviderRequestBudget.lockedPrefix / 3) + 2),
            appBundleID: "com.apple.TextEdit",
            compositionID: 2
        )
        XCTAssertFalse(AIRecommendationRuntime.isEligibleForProviderDispatch(oversizedRaw))
        XCTAssertFalse(AIRecommendationRuntime.isEligibleForProviderDispatch(oversizedMultibytePrefix))

        let lock = NSLock()
        nonisolated(unsafe) var loaderCalls = 0
        let documents = temporaryRecommendationDocumentStores()
        let lazyRuntime = LazyDefaultAIRecommendationRuntime(
            providerLoader: {
                lock.withLock { loaderCalls += 1 }
                return nil
            },
            environmentStore: documents.environment,
            correctionStore: documents.correction,
            diagnosticSink: NoopAIRecommendationDiagnosticSink()
        )
        let state = await lazyRuntime.recommendation(for: oversizedMultibytePrefix)
        guard case .ineligible = state else {
            return XCTFail("expected ineligible for oversized multibyte prefix, got \(state)")
        }
        XCTAssertEqual(lock.withLock { loaderCalls }, 0)
    }

    func testTriggerPolicyAllowsShortLockedPrefixWhenUnresolvedRawInputMeetsMinimum() {
        let policy = AIRecommendationTriggerPolicy.default

        XCTAssertTrue(policy.decision(rawInput: "tishici", lockedPrefix: "是").isEligible)
        XCTAssertEqual(policy.decision(rawInput: "wo", lockedPrefix: "我"), .rejected(.prefixTooShort))
    }

    func testRecommendationForwardsPrecedingContextPreeditCandidateHintsAndIsolatesCache() async throws {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "提示词设计有问题吗", confidence: 0.9)
        ]))
        let docs = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: docs.environment,
            correctionStore: docs.correction,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let hints = [
            AICandidateHint(text: "提示词", nativeIndex: 0, pageNumber: 0, isHighlighted: true),
            AICandidateHint(text: "提示次", nativeIndex: 1, pageNumber: 0, isHighlighted: false)
        ]

        let first = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "tishici",
                preedit: "ti shi ci",
                precedingContext: "火山方舟 deepseek-v4.1-flash的推测感觉效果很差，是",
                candidateHints: hints,
                compositionID: 1
            )
        )
        guard case .ready(let firstCandidate) = first else {
            return XCTFail("expected ready candidate, got \(first)")
        }
        XCTAssertEqual(firstCandidate.displayText, "提示词设计有问题吗")

        // Same rawInput under a different precedingContext must miss cache and dispatch a fresh request.
        _ = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "tishici",
                preedit: "ti shi ci",
                precedingContext: "请帮我写一段高质量的",
                candidateHints: hints,
                compositionID: 2
            )
        )

        let requests = await provider.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].precedingContext, "火山方舟 deepseek-v4.1-flash的推测感觉效果很差，是")
        XCTAssertEqual(requests[0].preedit, "ti shi ci")
        XCTAssertEqual(requests[0].candidateHints.map(\.text), ["提示词", "提示次"])
        XCTAssertEqual(requests[0].candidateHints.first?.isHighlighted, true)
        XCTAssertEqual(requests[1].precedingContext, "请帮我写一段高质量的")
    }

    func testSecretInPrecedingContextRedactsOnlyPrecedingContextWithoutBlockingCleanInput() async throws {
        let provider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "配置已经更新", confidence: 0.85)
        ]))
        let docs = temporaryRecommendationDocumentStores()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: docs.environment,
            correctionStore: docs.correction,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )

        let state = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "peizhi",
                preedit: "pei zhi",
                precedingContext: "刚刚填了 sk-1234567890abcdef123456 之后",
                compositionID: 1
            )
        )

        guard case .ready(let candidate) = state else {
            return XCTFail("expected clean rawInput to stay eligible, got \(state)")
        }
        XCTAssertEqual(candidate.displayText, "配置已经更新")
        let requests = await provider.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertNil(requests[0].precedingContext)
        XCTAssertEqual(requests[0].preedit, "pei zhi")
    }

    func testMakeCandidateStripsEchoedPrecedingContextWithoutBlockingReduplication() async throws {
        let docs = temporaryRecommendationDocumentStores()

        let fullEchoProvider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "效果很差，是提示词设计有问题吗", confidence: 0.9)
        ]))
        let fullEchoRuntime = AIRecommendationRuntime(
            provider: fullEchoProvider,
            environmentStore: docs.environment,
            correctionStore: docs.correction,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let repairedFull = await fullEchoRuntime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "tishici",
                precedingContext: "效果很差，是",
                candidateHints: [AICandidateHint(text: "提示词", nativeIndex: 0, pageNumber: 0, isHighlighted: true)],
                compositionID: 1
            )
        )
        guard case .ready(let fullCandidate) = repairedFull else {
            return XCTFail("expected repaired candidate, got \(repairedFull)")
        }
        XCTAssertEqual(fullCandidate.displayText, "提示词设计有问题吗")

        // Clause-suffix echo (after comma) is also stripped when >= 4 visible chars.
        let clauseEchoProvider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "推测感觉效果很差，提示词设计有问题吗", confidence: 0.9)
        ]))
        let clauseEchoRuntime = AIRecommendationRuntime(
            provider: clauseEchoProvider,
            environmentStore: docs.environment,
            correctionStore: docs.correction,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let repairedClause = await clauseEchoRuntime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "tishici",
                precedingContext: "火山方舟，推测感觉效果很差，",
                candidateHints: [AICandidateHint(text: "提示词", nativeIndex: 0, pageNumber: 0, isHighlighted: true)],
                compositionID: 2
            )
        )
        guard case .ready(let clauseCandidate) = repairedClause else {
            return XCTFail("expected clause-repaired candidate, got \(repairedClause)")
        }
        XCTAssertEqual(clauseCandidate.displayText, "提示词设计有问题吗")

        // Intentional reduplication matching candidateHints is NOT stripped.
        let reduplicationProvider = RecordingLLMProvider(response: LLMResponse(candidates: [
            LLMCandidate(text: "哈哈哈", confidence: 0.9)
        ]))
        let reduplicationRuntime = AIRecommendationRuntime(
            provider: reduplicationProvider,
            environmentStore: docs.environment,
            correctionStore: docs.correction,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let keptReduplication = await reduplicationRuntime.recommendation(
            for: AIRecommendationRequest(
                rawInput: "hahaha",
                precedingContext: "哈哈",
                candidateHints: [AICandidateHint(text: "哈哈哈", nativeIndex: 0, pageNumber: 0, isHighlighted: true)],
                compositionID: 3
            )
        )
        guard case .ready(let dupCandidate) = keptReduplication else {
            return XCTFail("expected reduplication candidate to remain intact, got \(keptReduplication)")
        }
        XCTAssertEqual(dupCandidate.displayText, "哈哈哈")
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeAITests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func temporaryRecommendationDocumentStores() -> (
        environment: EnvironmentDocumentStore,
        correction: CorrectionInstructionStore
    ) {
        let directory = temporaryDirectory()
        return (
            EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            CorrectionInstructionStore(fileURL: directory.appendingPathComponent("CORRECTION.md"))
        )
    }
}

private actor CancellationAwareBlockedFirstLLMProvider: LLMProvider {
    nonisolated let providerName: String
    private let cancellationUnwindDelayNanoseconds: UInt64
    private let blockedRawInput: String?
    private var recordedRequests: [LLMRequest] = []
    private let firstRequestStarts: AsyncStream<Void>
    private let firstRequestStartContinuation: AsyncStream<Void>.Continuation
    private var firstRequestStartStreamFinished = false

    init(
        providerName: String,
        cancellationUnwindDelayNanoseconds: UInt64 = 300_000_000,
        blockedRawInput: String? = nil
    ) {
        self.providerName = providerName
        self.cancellationUnwindDelayNanoseconds = cancellationUnwindDelayNanoseconds
        self.blockedRawInput = blockedRawInput
        let startEvents = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.firstRequestStarts = startEvents.stream
        self.firstRequestStartContinuation = startEvents.continuation
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        recordedRequests.append(request)
        let shouldBlock = blockedRawInput != nil
            ? (request.rawInput == blockedRawInput)
            : (recordedRequests.count == 1)
        if shouldBlock {
            if !firstRequestStartStreamFinished {
                firstRequestStartStreamFinished = true
                firstRequestStartContinuation.yield(())
                firstRequestStartContinuation.finish()
            }
            do {
                try await Task.sleep(nanoseconds: 60_000_000_000)
            } catch {
                if cancellationUnwindDelayNanoseconds > 0 {
                    await Task.detached {
                        try? await Task.sleep(nanoseconds: self.cancellationUnwindDelayNanoseconds)
                    }.value
                }
                throw error
            }
        }
        return LLMResponse(candidates: [
            LLMCandidate(text: "shared gate completed", confidence: 0.9)
        ])
    }

    func firstRequestStartStream() -> AsyncStream<Void> {
        firstRequestStarts
    }

    var requestCount: Int {
        recordedRequests.count
    }
}

private actor RecordingLLMProvider: LLMProvider {
    nonisolated let providerName = "recording"
    private let response: LLMResponse
    private var recordedRequests: [LLMRequest] = []

    init(response: LLMResponse) {
        self.response = response
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        recordedRequests.append(request)
        return response
    }

    var requests: [LLMRequest] {
        recordedRequests
    }
}

private actor ControlledLegacySharedGateLLMProvider: LLMProvider {
    nonisolated let providerName: String
    private var recordedRequests: [LLMRequest] = []
    private let firstRequestStarts: AsyncStream<Void>
    private let firstRequestStartContinuation: AsyncStream<Void>.Continuation
    private var firstRequestStartStreamFinished = false
    private var firstRequestReleaseWaiters: [CheckedContinuation<Void, Never>] = []
    private var firstRequestReleased = false

    init(providerName: String) {
        self.providerName = providerName
        let startEvents = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.firstRequestStarts = startEvents.stream
        self.firstRequestStartContinuation = startEvents.continuation
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        recordedRequests.append(request)
        if recordedRequests.count == 1 {
            finishFirstRequestStartStream(signallingStart: true)
            if !firstRequestReleased {
                await withCheckedContinuation { continuation in
                    firstRequestReleaseWaiters.append(continuation)
                }
            }
        }
        return LLMResponse(candidates: [
            LLMCandidate(text: "shared gate completed", confidence: 0.9)
        ])
    }

    func firstRequestStartStream() -> AsyncStream<Void> {
        firstRequestStarts
    }

    func releaseAllRequests() {
        finishFirstRequestStartStream(signallingStart: false)
        firstRequestReleased = true
        let releaseWaiters = firstRequestReleaseWaiters
        firstRequestReleaseWaiters.removeAll()
        releaseWaiters.forEach { $0.resume() }
    }

    var isFirstRequestBlocked: Bool {
        !firstRequestReleased && !firstRequestReleaseWaiters.isEmpty
    }

    var requestCount: Int {
        recordedRequests.count
    }

    private func finishFirstRequestStartStream(signallingStart: Bool) {
        guard !firstRequestStartStreamFinished else { return }
        firstRequestStartStreamFinished = true
        if signallingStart {
            firstRequestStartContinuation.yield(())
        }
        firstRequestStartContinuation.finish()
    }
}

private enum LegacyProviderStartResult: Sendable {
    case started
    case firstTaskCompleted
    case timedOut
}

private func waitForLegacyProviderStart(
    providerStarts: AsyncStream<Void>,
    firstTaskCompletions: AsyncStream<Void>,
    timeoutNanoseconds: UInt64
) async -> LegacyProviderStartResult {
    await withTaskGroup(
        of: LegacyProviderStartResult?.self,
        returning: LegacyProviderStartResult.self
    ) { group in
        group.addTask {
            var iterator = providerStarts.makeAsyncIterator()
            guard await iterator.next() != nil else { return nil }
            return .started
        }
        group.addTask {
            var iterator = firstTaskCompletions.makeAsyncIterator()
            guard await iterator.next() != nil else { return nil }
            return .firstTaskCompleted
        }
        group.addTask {
            do {
                try await Task.sleep(nanoseconds: timeoutNanoseconds)
                return .timedOut
            } catch {
                return nil
            }
        }

        while let candidate = await group.next() {
            guard let result = candidate else { continue }
            group.cancelAll()
            while await group.next() != nil {}
            return result
        }
        return .timedOut
    }
}

private final class SequencedProviderLoader: @unchecked Sendable {
    private let lock = NSLock()
    private var providers: [(any LLMProvider)?]
    private var loadCount = 0

    init(_ providers: [(any LLMProvider)?]) {
        self.providers = providers
    }

    func load() -> (any LLMProvider)? {
        lock.lock()
        defer { lock.unlock() }
        loadCount += 1
        guard !providers.isEmpty else {
            return nil
        }
        return providers.removeFirst()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return loadCount
    }
}

private actor FailingLLMProvider: LLMProvider {
    nonisolated let providerName = "failing"
    private let error: Error
    private var count = 0

    init(error: Error) {
        self.error = error
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        count += 1
        throw error
    }

    var requestCount: Int {
        count
    }
}

private actor BlockingFailureLLMProvider: LLMProvider {
    nonisolated let providerName = "blocking-failure"
    private var failures: [Error]
    private var recordedRequestCount = 0
    private var firstRequestReleaseWaiters: [CheckedContinuation<Void, Never>] = []
    private var firstRequestReleased = false

    init(failures: [Error]) {
        self.failures = failures
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        recordedRequestCount += 1
        let failure = failures.removeFirst()
        if recordedRequestCount == 1, !firstRequestReleased {
            await withCheckedContinuation { continuation in
                firstRequestReleaseWaiters.append(continuation)
            }
        }
        throw failure
    }

    func releaseFirstRequest() {
        firstRequestReleased = true
        let waiters = firstRequestReleaseWaiters
        firstRequestReleaseWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    var requestCount: Int {
        recordedRequestCount
    }
}

private actor QueuedLLMProvider: LLMProvider {
    nonisolated let providerName = "queued"
    private var responses: [LLMResponse]
    private var count = 0

    init(responses: [LLMResponse]) {
        self.responses = responses
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        count += 1
        guard !responses.isEmpty else {
            return LLMResponse(candidates: [])
        }
        return responses.removeFirst()
    }

    var requestCount: Int {
        count
    }
}

private actor SlowCancellationResistantLLMProvider: LLMProvider {
    nonisolated let providerName = "slow"
    private var count = 0
    private var finished = false

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        count += 1
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            do {
                try await Task.sleep(nanoseconds: 20_000_000)
            } catch {
                continue
            }
        }
        finished = true
        return LLMResponse(candidates: [
            LLMCandidate(text: "继续推进", confidence: 0.9)
        ])
    }

    var requestCount: Int {
        count
    }

    var isFinished: Bool {
        finished
    }
}

private final class RecordingDiagnosticSink: AIRecommendationDiagnosticSink, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedEvents: [AIRecommendationDiagnosticEvent] = []

    func record(_ event: AIRecommendationDiagnosticEvent) {
        lock.lock()
        recordedEvents.append(event)
        lock.unlock()
    }

    var events: [AIRecommendationDiagnosticEvent] {
        lock.lock()
        let events = recordedEvents
        lock.unlock()
        return events
    }
}

private final class AwaitableRecommendationDiagnosticSink: AIRecommendationDiagnosticSink, @unchecked Sendable {
    let providerRequestStarts: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init() {
        let stream = AsyncStream<Void>.makeStream(bufferingPolicy: .unbounded)
        providerRequestStarts = stream.stream
        continuation = stream.continuation
    }

    func record(_ event: AIRecommendationDiagnosticEvent) {
        guard event.stage == .providerRequestStart else { return }
        continuation.yield(())
    }
}

private final class RecommendationGateClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init() {
        current = Date(timeIntervalSince1970: 1_000_000)
    }

    var date: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func now() -> Date {
        date
    }

    func advance(by interval: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(interval)
        lock.unlock()
    }
}

private func waitForProviderRequestStarts(
    _ stream: AsyncStream<Void>,
    count: Int
) async {
    var iterator = stream.makeAsyncIterator()
    for _ in 0..<count {
        _ = await iterator.next()
    }
}

private func cancellableRecommendationRequest() -> AIRecommendationRequest {
    AIRecommendationRequest(
        rawInput: "nihao",
        traditionalCandidate: CorrectionCandidate(
            text: "你好",
            source: "traditional",
            confidence: 1,
            correctionLevel: .contextual
        ),
        appBundleID: "com.apple.TextEdit",
        compositionID: 1
    )
}

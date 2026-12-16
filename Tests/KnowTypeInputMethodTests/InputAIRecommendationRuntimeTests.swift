import KnowTypeAI
import KnowTypeCore
@testable import KnowTypeInputMethod
import KnowTypeProviders
import XCTest

final class InputAIRecommendationRuntimeTests: XCTestCase {
    @MainActor
    func testSkipPathsDoNotCallProviderAndRecordDiagnostics() async {
        let provider = RecordingRuntimeAIRecommendationProvider()
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )

        let emptyState = runtime.schedule(
            context: context(rawInput: ""),
            currentSnapshot: { snapshot(rawInput: "") },
            onStateChange: { _ in XCTFail("skip paths must not publish async state") }
        )
        let shortState = runtime.schedule(
            context: context(rawInput: "ab"),
            currentSnapshot: { snapshot(rawInput: "ab") },
            onStateChange: { _ in XCTFail("skip paths must not publish async state") }
        )
        let secretState = runtime.schedule(
            context: context(rawInput: "sk-proj-abcdefghijklmnopqrstuvwxyz"),
            currentSnapshot: { snapshot(rawInput: "sk-proj-abcdefghijklmnopqrstuvwxyz") },
            onStateChange: { _ in XCTFail("skip paths must not publish async state") }
        )
        let disabledState = runtime.schedule(
            context: context(rawInput: "abc", cloudContinuationEnabled: false),
            currentSnapshot: { snapshot(rawInput: "abc") },
            onStateChange: { _ in XCTFail("skip paths must not publish async state") }
        )

        XCTAssertEqual(emptyState, .idle)
        XCTAssertEqual(shortState, .idle)
        XCTAssertEqual(secretState, .ineligible(reason: "AI 已禁用"))
        XCTAssertEqual(disabledState, .ineligible(reason: "AI 已关闭"))
        let requests = await provider.requests
        XCTAssertEqual(requests.count, 0)
        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .skippedIneligible })
        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .skippedPrefixTooShort })
        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .skippedProtectedText })
        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .skippedDisabled })
    }

    @MainActor
    func testNoProviderSkipReturnsExistingNoProviderStates() {
        let configuredUnavailableRuntime = InputAIRecommendationRuntime(
            provider: RecordingRuntimeAIRecommendationProvider(),
            providerAvailability: nil,
            hasEagerProvider: false,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        let configuredUnavailableState = configuredUnavailableRuntime.schedule(
            context: context(
                rawInput: "abc",
                canRequestAIRecommendations: false
            ),
            currentSnapshot: { snapshot(rawInput: "abc") },
            onStateChange: { _ in XCTFail("skip paths must not publish async state") }
        )
        XCTAssertEqual(configuredUnavailableState, .unavailable(reason: "AI 未配置"))

        let unavailableRuntime = InputAIRecommendationRuntime(
            provider: nil,
            providerAvailability: nil,
            hasEagerProvider: false,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        let unavailableState = unavailableRuntime.schedule(
            context: context(
                rawInput: "abc",
                canRequestAIRecommendations: false,
                hasRecommendationProvider: false
            ),
            currentSnapshot: { snapshot(rawInput: "abc") },
            onStateChange: { _ in XCTFail("skip paths must not publish async state") }
        )
        XCTAssertEqual(unavailableState, .idle)

        let lazyMissingRuntime = InputAIRecommendationRuntime(
            provider: nil,
            providerAvailability: nil,
            hasEagerProvider: false,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        let lazyMissingState = lazyMissingRuntime.schedule(
            context: context(
                rawInput: "abc",
                canRequestAIRecommendations: true,
                hasRecommendationProvider: false
            ),
            currentSnapshot: { snapshot(rawInput: "abc") },
            onStateChange: { _ in XCTFail("skip paths must not publish async state") }
        )
        XCTAssertEqual(lazyMissingState, .idle)
    }

    @MainActor
    func testSchedulePublishesPendingAfterDispatchAndBuildsRequestWithoutCandidateHints() async throws {
        let lexicalContext = LexicalContextSnapshot(
            terms: [LexicalContextTerm(text: "JSON", score: 1, source: "test")],
            recentCommits: ["最近提交"],
            toneProfile: ToneProfile(register: "technical"),
            sourceSummary: ["test: 1"]
        )
        let feedbackContext = AIAcceptedFeedbackContextSnapshot(
            summary: AIAcceptedFeedbackSummary(
                historyHash: "feedback",
                feedbackCount: 1,
                strongCount: 1,
                avoidTerms: ["啰嗦"],
                styleAdjustments: ["更短"],
                replacementPatterns: ["A -> B"],
                sourceSummary: ["feedback: 1"]
            )
        )
        let provider = RecordingRuntimeAIRecommendationProvider(response: readyState("我觉得继续推进"))
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )
        var states: [AIRecommendationState] = []
        let currentSnapshot = snapshot(rawInput: "wojuede", compositionID: 7, rawRevision: 3)

        let initialState = runtime.schedule(
            context: context(
                rawInput: "wojuede",
                lockedPrefix: "我觉得",
                appBundleID: "com.example.editor",
                locale: .zhCN,
                compositionID: 7,
                rawRevision: 3,
                lexicalContext: lexicalContext,
                feedbackContext: feedbackContext
            ),
            currentSnapshot: { currentSnapshot },
            onStateChange: { states.append($0) }
        )

        guard case .pending = initialState else {
            return XCTFail("Expected pending state")
        }
        let didPublishState = await waitUntil { !states.isEmpty }
        XCTAssertTrue(didPublishState)
        let requests = await provider.requests
        let request = try XCTUnwrap(requests.last)

        XCTAssertEqual(request.rawInput, "wojuede")
        XCTAssertEqual(request.lockedPrefix, "我觉得")
        XCTAssertEqual(request.candidateHints, [])
        XCTAssertEqual(request.appBundleID, "com.example.editor")
        XCTAssertEqual(request.appName, "com.example.editor")
        XCTAssertEqual(request.locale, .zhCN)
        XCTAssertEqual(request.compositionID, 7)
        XCTAssertEqual(request.lexicalContext, lexicalContext)
        XCTAssertEqual(request.feedbackContext, feedbackContext)
        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .scheduled })
        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .stateApplied && $0.reason == "ready" })
    }

    @MainActor
    func testDefaultDebounceShowsPendingPlaceholderUntilProviderDispatch() async {
        XCTAssertEqual(InputAIRecommendationRuntime.Defaults.dispatchDebounceMilliseconds, 450)
        let provider = RecordingRuntimeAIRecommendationProvider(
            response: readyState("稳定后推荐")
        )
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 80,
            diagnosticSink: diagnosticSink
        )
        var states: [AIRecommendationState] = []

        let initialState = runtime.schedule(
            context: context(rawInput: "abc", compositionID: 2, rawRevision: 1),
            currentSnapshot: { snapshot(rawInput: "abc", compositionID: 2, rawRevision: 1) },
            onStateChange: { states.append($0) }
        )

        XCTAssertNotNil(pendingRequestID(initialState))
        try? await Task.sleep(nanoseconds: 20_000_000)
        let earlyRequests = await provider.requests
        XCTAssertTrue(earlyRequests.isEmpty)
        XCTAssertTrue(states.isEmpty)

        let didDispatch = await waitUntilAsync {
            await provider.requests.count == 1
        }
        XCTAssertTrue(didDispatch)
        XCTAssertFalse(states.contains {
            if case .pending = $0 {
                return true
            }
            return false
        })
        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .pendingPlaceholder })
        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .dispatchDeferred })
        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .transportStarted })
    }

    @MainActor
    func testNewInputDuringDebounceCancelsDeferredDispatchWithoutCallingProvider() async {
        let provider = RecordingRuntimeAIRecommendationProvider(
            response: readyState("新结果")
        )
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 200,
            diagnosticSink: diagnosticSink
        )

        let firstState = runtime.schedule(
            context: context(rawInput: "abc", compositionID: 1, rawRevision: 1),
            currentSnapshot: { snapshot(rawInput: "abc", compositionID: 1, rawRevision: 1) },
            onStateChange: { _ in XCTFail("debounced request must not publish state") }
        )
        XCTAssertNotNil(pendingRequestID(firstState))
        let firstRequestID = diagnosticSink.events.last { $0.stage == .scheduled }?.requestID

        let secondState = runtime.schedule(
            context: context(rawInput: "abcd", compositionID: 1, rawRevision: 2),
            currentSnapshot: { snapshot(rawInput: "abcd", compositionID: 1, rawRevision: 2) },
            onStateChange: { _ in }
        )
        XCTAssertNotNil(pendingRequestID(secondState))

        let didCallProvider = await waitUntilAsync {
            await provider.requests.count == 1
        }
        XCTAssertTrue(didCallProvider)
        let requests = await provider.requests
        XCTAssertEqual(requests.map(\.rawInput), ["abcd"])
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .dispatchCancelledByNewInput
                && $0.requestID == firstRequestID
        })
        XCTAssertEqual(
            diagnosticSink.events.filter { $0.stage == .pendingPlaceholder }.count,
            2
        )
    }

    @MainActor
    func testProviderDispatchAfterNewInputKeepsOldTransportAndRunsOneTrailingRequest() async {
        let provider = RecordingRuntimeAIRecommendationProvider(
            response: readyState("旧结果"),
            delayNanoseconds: 300_000_000
        )
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )
        let currentSnapshot = RuntimeSnapshotBox(
            snapshot(rawInput: "abc", compositionID: 1, rawRevision: 1)
        )

        let firstState = runtime.schedule(
            context: context(rawInput: "abc", compositionID: 1, rawRevision: 1),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { _ in }
        )
        let firstRequestID = pendingRequestID(firstState)
        let firstTransportStarted = await waitUntilAsync {
            await provider.requests.count == 1
        }
        XCTAssertTrue(firstTransportStarted)
        currentSnapshot.update(snapshot(rawInput: "abcd", compositionID: 1, rawRevision: 2))

        let secondState = runtime.schedule(
            context: context(rawInput: "abcd", compositionID: 1, rawRevision: 2),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { _ in }
        )
        let secondRequestID = pendingRequestID(secondState)

        XCTAssertNotNil(firstRequestID)
        XCTAssertNotNil(secondRequestID)
        XCTAssertNotEqual(firstRequestID, secondRequestID)
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .transportLeftStale
                && $0.requestID == firstRequestID
                && $0.reason == "new_schedule"
        })
        let firstTransportCompleted = await waitUntil {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped && $0.requestID == firstRequestID
            }
        }
        XCTAssertTrue(firstTransportCompleted, "\(diagnosticSink.events)")
        let trailingStarted = await waitUntilAsync {
            await provider.requests.count == 2
        }
        XCTAssertTrue(trailingStarted, "\(diagnosticSink.events)")
        let trailingRequests = await provider.requests
        XCTAssertEqual(trailingRequests.map(\.rawInput), ["abc", "abcd"])
    }

    @MainActor
    func testStaleResultDoesNotPublishState() async {
        let provider = RecordingRuntimeAIRecommendationProvider(
            response: readyState("旧结果"),
            delayNanoseconds: 20_000_000
        )
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )
        var states: [AIRecommendationState] = []
        let currentSnapshot = RuntimeSnapshotBox(
            snapshot(rawInput: "abc", compositionID: 1, rawRevision: 1)
        )

        let state = runtime.schedule(
            context: context(rawInput: "abc", compositionID: 1, rawRevision: 1),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { states.append($0) }
        )
        XCTAssertNotNil(pendingRequestID(state))
        currentSnapshot.update(snapshot(rawInput: "abc", compositionID: 1, rawRevision: 2))

        let staleDropped = await waitUntil {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped && $0.reason == "snapshot_mismatch"
            }
        }
        XCTAssertTrue(staleDropped, "\(diagnosticSink.events)")
        XCTAssertEqual(states, [])
    }

    @MainActor
    func testProviderGenerationStaleClearsOwnedPendingSlotToIdleWithoutTrailing() async {
        let provider = RecordingRuntimeAIRecommendationProvider(response: .stale)
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )
        var states: [AIRecommendationState] = []

        let pending = runtime.schedule(
            context: context(rawInput: "abc"),
            currentSnapshot: { snapshot(rawInput: "abc") },
            onStateChange: { states.append($0) }
        )

        XCTAssertNotNil(pendingRequestID(pending))
        let didPublishIdle = await waitUntil {
            states == [.idle]
        }
        XCTAssertTrue(didPublishIdle, "\(diagnosticSink.events)")
        XCTAssertEqual(states, [.idle])
    }

    @MainActor
    func testResetCancelsDeferredDispatchAndReturnsIdle() async {
        let provider = RecordingRuntimeAIRecommendationProvider(
            response: .unavailable(reason: "timeout"),
            delayNanoseconds: 5_000_000_000
        )
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 200,
            diagnosticSink: diagnosticSink
        )
        let state = runtime.schedule(
            context: context(rawInput: "abc", compositionID: 9, rawRevision: 1),
            currentSnapshot: { snapshot(rawInput: "abc", compositionID: 9, rawRevision: 1) },
            onStateChange: { _ in XCTFail("reset request must not publish state") }
        )
        XCTAssertNotNil(pendingRequestID(state))
        let requestID = diagnosticSink.events.last { $0.stage == .scheduled }?.requestID

        XCTAssertEqual(
            runtime.reset(compositionID: 9, rawLength: 3, reason: "composition_invalidated"),
            .idle
        )
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .cancelPrevious
                && $0.requestID == requestID
                && $0.reason == "composition_invalidated"
        })
        let cancelled = await waitUntil {
            diagnosticSink.events.contains {
                $0.stage == .dispatchCancelledByNewInput
                    && $0.requestID == requestID
                    && (
                        $0.reason == "debounce_cancelled_by_new_input"
                        || $0.reason == "request_inactive_before_transport"
                    )
            }
        }
        XCTAssertTrue(cancelled, "\(diagnosticSink.events)")
        let requests = await provider.requests
        XCTAssertTrue(requests.isEmpty)
    }

    @MainActor
    func testHasKnownProviderUsesEagerProviderOrAvailabilitySnapshot() {
        let availability = AIRecommendationProviderAvailabilityState(.unknown)
        let lazyRuntime = InputAIRecommendationRuntime(
            provider: RecordingRuntimeAIRecommendationProvider(),
            providerAvailability: availability,
            hasEagerProvider: false,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        XCTAssertFalse(lazyRuntime.hasKnownProvider)

        availability.update(.available)
        XCTAssertTrue(lazyRuntime.hasKnownProvider)

        let eagerRuntime = InputAIRecommendationRuntime(
            provider: nil,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        XCTAssertTrue(eagerRuntime.hasKnownProvider)
    }

    @MainActor
    func testShouldBuildRecommendationContextTracksProviderAvailability() {
        let availability = AIRecommendationProviderAvailabilityState(.unknown)
        let lazyRuntime = InputAIRecommendationRuntime(
            provider: RecordingRuntimeAIRecommendationProvider(),
            providerAvailability: availability,
            hasEagerProvider: false,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        XCTAssertTrue(lazyRuntime.shouldBuildRecommendationContext)

        availability.update(.available)
        XCTAssertTrue(lazyRuntime.shouldBuildRecommendationContext)

        availability.update(.unavailable)
        XCTAssertFalse(lazyRuntime.shouldBuildRecommendationContext)

        let injectedProviderRuntime = InputAIRecommendationRuntime(
            provider: RecordingRuntimeAIRecommendationProvider(),
            providerAvailability: nil,
            hasEagerProvider: false,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        XCTAssertTrue(injectedProviderRuntime.shouldBuildRecommendationContext)

        let eagerRuntime = InputAIRecommendationRuntime(
            provider: nil,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        XCTAssertFalse(eagerRuntime.shouldBuildRecommendationContext)
        XCTAssertFalse(eagerRuntime.shouldScheduleRecommendationRequest)

        let eagerRuntimeWithRecommendationProvider = InputAIRecommendationRuntime(
            provider: RecordingRuntimeAIRecommendationProvider(),
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        XCTAssertTrue(eagerRuntimeWithRecommendationProvider.shouldBuildRecommendationContext)
        XCTAssertTrue(eagerRuntimeWithRecommendationProvider.shouldScheduleRecommendationRequest)

        let missingRuntime = InputAIRecommendationRuntime(
            provider: nil,
            providerAvailability: nil,
            hasEagerProvider: false,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        XCTAssertFalse(missingRuntime.shouldBuildRecommendationContext)
    }

    @MainActor
    func testUnavailableProviderProbeRetriesWithoutPublishingUnavailableState() async {
        let provider = RecordingRuntimeAIRecommendationProvider(response: .unavailable(reason: "AI 未配置"))
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: AIRecommendationProviderAvailabilityState(.unavailable),
            hasEagerProvider: false,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )

        var publishedStates: [AIRecommendationState] = []
        let state = runtime.schedule(
            context: context(
                rawInput: "abc",
                hasRecommendationProvider: true,
                isProviderAvailabilityProbe: true
            ),
            currentSnapshot: { snapshot(rawInput: "abc") },
            onStateChange: { publishedStates.append($0) }
        )

        XCTAssertEqual(state, .idle)
        let didCallProvider = await waitUntilAsync {
            await provider.requests.count == 1
        }
        XCTAssertTrue(didCallProvider)
        let requests = await provider.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertTrue(publishedStates.isEmpty)
        XCTAssertFalse(diagnosticSink.events.contains { $0.stage == .pendingPlaceholder })
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .stateApplied
                && ($0.reason?.hasPrefix("availability_probe_suppressed_") ?? false)
        })
    }

    @MainActor
    func testUnavailableProviderProbeCanPublishReadyStateAfterProviderRecovers() async {
        let provider = RecordingRuntimeAIRecommendationProvider(response: readyState("恢复续写"))
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: AIRecommendationProviderAvailabilityState(.unavailable),
            hasEagerProvider: false,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )

        var publishedStates: [AIRecommendationState] = []
        let state = runtime.schedule(
            context: context(
                rawInput: "abc",
                hasRecommendationProvider: true,
                isProviderAvailabilityProbe: true
            ),
            currentSnapshot: { snapshot(rawInput: "abc") },
            onStateChange: { publishedStates.append($0) }
        )

        XCTAssertEqual(state, .idle)
        let didPublishReady = await waitUntil {
            publishedStates.contains { state in
                if case .ready = state {
                    return true
                }
                return false
            }
        }
        XCTAssertTrue(didPublishReady)
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .stateApplied
                && $0.reason == "ready"
        })
    }

    @MainActor
    func testProviderGenerationStaleResultClearsPendingStateToIdle() async {
        let provider = RecordingRuntimeAIRecommendationProvider(response: .stale)
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )
        var publishedStates: [AIRecommendationState] = []

        let initial = runtime.schedule(
            context: context(rawInput: "abc"),
            currentSnapshot: { snapshot(rawInput: "abc") },
            onStateChange: { publishedStates.append($0) }
        )

        XCTAssertNotNil(pendingRequestID(initial))
        let staleDropped = await waitUntil {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped
                    && $0.reason == "provider_generation_changed"
            }
        }
        XCTAssertTrue(staleDropped)
        XCTAssertEqual(publishedStates, [.idle])
        XCTAssertFalse(diagnosticSink.events.contains { $0.stage == .stateApplied })
    }

    @MainActor
    func testOlderStaleResultDoesNotClearNewerPendingRequest() async {
        let provider = ControlledRuntimeAIRecommendationProvider()
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )
        var publishedStates: [AIRecommendationState] = []

        let first = runtime.schedule(
            context: context(rawInput: "abc", rawRevision: 1),
            currentSnapshot: { snapshot(rawInput: "abcd", rawRevision: 2) },
            onStateChange: { publishedStates.append($0) }
        )
        let firstRequestID = pendingRequestID(first)
        let firstStarted = await waitUntilAsync { await provider.requests.count == 1 }
        XCTAssertTrue(firstStarted)

        let second = runtime.schedule(
            context: context(rawInput: "abcd", rawRevision: 2),
            currentSnapshot: { snapshot(rawInput: "abcd", rawRevision: 2) },
            onStateChange: { publishedStates.append($0) }
        )
        XCTAssertNotEqual(firstRequestID, pendingRequestID(second))
        let requestCountBeforeFirstCompletion = await provider.requests.count
        XCTAssertEqual(requestCountBeforeFirstCompletion, 1)

        await provider.finish(rawInput: "abc", state: .stale)
        let oldStaleDropped = await waitUntil {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped
                    && $0.requestID == firstRequestID
                    && $0.reason == "provider_generation_changed"
            }
        }
        XCTAssertTrue(oldStaleDropped)
        XCTAssertTrue(publishedStates.isEmpty)

        let secondStarted = await waitUntilAsync { await provider.requests.count == 2 }
        XCTAssertTrue(secondStarted)

        await provider.finish(rawInput: "abcd", state: readyState("新结果"))
        let newReadyApplied = await waitUntil {
            publishedStates.contains { state in
                if case .ready = state {
                    return true
                }
                return false
            }
        }
        XCTAssertTrue(newReadyApplied)
        XCTAssertFalse(publishedStates.contains(.idle))
    }

    @MainActor
    func testOlderStaleCompletionDoesNotOverwriteNewSkipStateWithIdle() async {
        let provider = ControlledRuntimeAIRecommendationProvider()
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )
        var publishedStates: [AIRecommendationState] = []

        let first = runtime.schedule(
            context: context(rawInput: "abc", rawRevision: 1),
            currentSnapshot: { snapshot(rawInput: "abc", rawRevision: 1) },
            onStateChange: { publishedStates.append($0) }
        )
        let firstRequestID = pendingRequestID(first)
        let firstStarted = await waitUntilAsync { await provider.requests.count == 1 }
        XCTAssertTrue(firstStarted)

        let skipped = runtime.schedule(
            context: context(rawInput: "ab", rawRevision: 2),
            currentSnapshot: { snapshot(rawInput: "ab", rawRevision: 2) },
            onStateChange: { publishedStates.append($0) }
        )
        XCTAssertEqual(skipped, .idle)

        await provider.finish(rawInput: "abc", state: .stale)
        let staleDropped = await waitUntil {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped
                    && $0.requestID == firstRequestID
                    && $0.reason == "provider_generation_changed"
            }
        }

        XCTAssertTrue(staleDropped)
        XCTAssertTrue(publishedStates.isEmpty)
        XCTAssertFalse(publishedStates.contains(.idle))
    }

    @MainActor
    func testResetCancelsInFlightTransportAndUnblocksNextSessionImmediately() async {
        let provider = CancellationTrackingRuntimeAIRecommendationProvider()
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )
        var publishedStates: [AIRecommendationState] = []

        let first = runtime.schedule(
            context: context(rawInput: "abc", compositionID: 1, rawRevision: 1),
            currentSnapshot: { snapshot(rawInput: "abc", compositionID: 1, rawRevision: 1) },
            onStateChange: { publishedStates.append($0) }
        )
        XCTAssertNotNil(pendingRequestID(first))
        let firstStarted = await waitUntilAsync { await provider.requests.count == 1 }
        XCTAssertTrue(firstStarted)

        XCTAssertEqual(
            runtime.reset(compositionID: 1, rawLength: 0, reason: "composition_invalidated"),
            .idle
        )
        let firstCancelled = await waitUntilAsync {
            await provider.cancelledRawInputs.contains("abc")
        }
        XCTAssertTrue(firstCancelled)

        let second = runtime.schedule(
            context: context(rawInput: "def", compositionID: 2, rawRevision: 1),
            currentSnapshot: { snapshot(rawInput: "def", compositionID: 2, rawRevision: 1) },
            onStateChange: { publishedStates.append($0) }
        )
        XCTAssertNotNil(pendingRequestID(second))
        let secondStarted = await waitUntilAsync { await provider.requests.count == 2 }
        XCTAssertTrue(secondStarted)

        await provider.finish(rawInput: "def", state: readyState("第二会话结果"))
        let secondReady = await waitUntil {
            publishedStates == [readyState("第二会话结果")]
        }
        XCTAssertTrue(secondReady)
    }

    @MainActor
    func testTrailingWorkRespectsDispatchDebounceAndCancelsIfReplacedDuringDebounce() async {
        let provider = ControlledRuntimeAIRecommendationProvider()
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 150,
            diagnosticSink: diagnosticSink
        )
        let currentSnapshot = RuntimeSnapshotBox(
            snapshot(rawInput: "abc", compositionID: 1, rawRevision: 1)
        )
        var publishedStates: [AIRecommendationState] = []

        let first = runtime.schedule(
            context: context(rawInput: "abc", compositionID: 1, rawRevision: 1),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { publishedStates.append($0) }
        )
        XCTAssertNotNil(pendingRequestID(first))
        let firstStarted = await waitUntilAsync { await provider.requests.count == 1 }
        XCTAssertTrue(firstStarted)

        currentSnapshot.update(snapshot(rawInput: "abcd", compositionID: 1, rawRevision: 2))
        let second = runtime.schedule(
            context: context(rawInput: "abcd", compositionID: 1, rawRevision: 2),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { publishedStates.append($0) }
        )
        let secondRequestID = pendingRequestID(second)
        XCTAssertNotNil(secondRequestID)

        // Complete the first in-flight request; trailing request ("abcd") must enter debounce rather than immediately starting transport.
        await provider.finish(rawInput: "abc", state: readyState("旧结果"))
        let trailingDeferred = await waitUntil {
            diagnosticSink.events.contains {
                $0.stage == .dispatchDeferred && $0.requestID == secondRequestID
            }
        }
        XCTAssertTrue(trailingDeferred, "\(diagnosticSink.events)")
        let countDuringTrailingDebounce = await provider.requests.count
        XCTAssertEqual(countDuringTrailingDebounce, 1)

        // Replace during the trailing debounce window; "abcd" must be cancelled before hitting the provider.
        currentSnapshot.update(snapshot(rawInput: "abcde", compositionID: 1, rawRevision: 3))
        let third = runtime.schedule(
            context: context(rawInput: "abcde", compositionID: 1, rawRevision: 3),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { publishedStates.append($0) }
        )
        XCTAssertNotNil(pendingRequestID(third))
        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .dispatchCancelledByNewInput && $0.requestID == secondRequestID
        })

        let thirdStarted = await waitUntilAsync { await provider.requests.count == 2 }
        XCTAssertTrue(thirdStarted)
        let dispatchedInputs = await provider.requests.map(\.rawInput)
        XCTAssertEqual(dispatchedInputs, ["abc", "abcde"])

        await provider.finish(rawInput: "abcde", state: readyState("最终结果"))
        let finalReady = await waitUntil {
            publishedStates == [readyState("最终结果")]
        }
        XCTAssertTrue(finalReady)
    }

    @MainActor
    func testInputChangedWhileWaitingForGateDrainageCancelsPreAdmissionRequestWithoutDispatchingStaleInput() async {
        let llmProvider = DrainageBlockingTestLLMProvider(
            providerName: "drainage-blocking-\(UUID().uuidString)",
            blockedRawInput: "sessionone",
            cancellationUnwindDelayNanoseconds: 350_000_000
        )
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeDrainageTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let aiRuntime = AIRecommendationRuntime(
            provider: llmProvider,
            environmentStore: EnvironmentDocumentStore(fileURL: tempDir.appendingPathComponent("ENV.md")),
            correctionStore: CorrectionInstructionStore(fileURL: tempDir.appendingPathComponent("CORRECTION.md")),
            debounceMilliseconds: 0,
            hardTimeoutMilliseconds: 10_000,
            cancellingDrainGraceMilliseconds: 500,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let diagnosticSink = RecordingRuntimeDiagnosticSink()
        let runtime = InputAIRecommendationRuntime(
            provider: aiRuntime,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: diagnosticSink
        )
        let currentSnapshot = RuntimeSnapshotBox(
            snapshot(rawInput: "sessionone", compositionID: 1, rawRevision: 1)
        )
        var publishedStates: [AIRecommendationState] = []

        _ = runtime.schedule(
            context: context(rawInput: "sessionone", compositionID: 1, rawRevision: 1),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { publishedStates.append($0) }
        )
        let firstStarted = await waitUntilAsync {
            await llmProvider.dispatchedRawInputs == ["sessionone"]
        }
        XCTAssertTrue(firstStarted)

        // End session 1; its transport is cancelled and enters CancellingAttemptTracker for 350ms.
        XCTAssertEqual(
            runtime.reset(compositionID: 1, rawLength: 0, reason: "commit"),
            .idle
        )

        // Start session 2 with "nihao". Its transportTask starts and suspends in drainCancellingAttempts.
        currentSnapshot.update(snapshot(rawInput: "nihao", compositionID: 2, rawRevision: 1))
        let intermediate = runtime.schedule(
            context: context(rawInput: "nihao", compositionID: 2, rawRevision: 1),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { publishedStates.append($0) }
        )
        let intermediateRequestID = pendingRequestID(intermediate)
        XCTAssertNotNil(intermediateRequestID)

        let waitingForDrainage = await waitUntil {
            guard let intermediateRequestID else { return false }
            return AIRecommendationRuntime.isWaitingForGateDrainage(requestID: intermediateRequestID)
        }
        XCTAssertTrue(waitingForDrainage)

        // User types more during gate drainage ("nihaoma"). The pre-admission "nihao" request must be cancelled.
        currentSnapshot.update(snapshot(rawInput: "nihaoma", compositionID: 2, rawRevision: 2))
        _ = runtime.reset(compositionID: 2, rawLength: 7, reason: "input_changed")
        let latest = runtime.schedule(
            context: context(rawInput: "nihaoma", compositionID: 2, rawRevision: 2),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { publishedStates.append($0) }
        )
        XCTAssertNotNil(pendingRequestID(latest))

        let latestReady = await waitUntil(timeout: 3) {
            publishedStates.contains { state in
                if case .ready(let candidate) = state {
                    return candidate.displayText == "drainage-completed-nihaoma"
                }
                return false
            }
        }
        XCTAssertTrue(latestReady, "\(publishedStates)")
        let dispatchedRawInputs = await llmProvider.dispatchedRawInputs
        XCTAssertEqual(dispatchedRawInputs, ["sessionone", "nihaoma"])
    }

    @MainActor
    func testResetClearsTrailingWorkAndPreventsStaleTrailingDispatchAfterTransportCompletes() async {
        let provider = ControlledRuntimeAIRecommendationProvider()
        let runtime = InputAIRecommendationRuntime(
            provider: provider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: NoopAIRecommendationDiagnosticSink()
        )
        let currentSnapshot = RuntimeSnapshotBox(snapshot(rawInput: "abc", compositionID: 1, rawRevision: 1))
        var publishedStates: [AIRecommendationState] = []

        _ = runtime.schedule(
            context: context(rawInput: "abc", compositionID: 1, rawRevision: 1),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { publishedStates.append($0) }
        )
        let firstStarted = await waitUntilAsync { await provider.requests.count == 1 }
        XCTAssertTrue(firstStarted)

        // Queue trailing work while first transport is in-flight.
        currentSnapshot.update(snapshot(rawInput: "abcd", compositionID: 1, rawRevision: 2))
        _ = runtime.schedule(
            context: context(rawInput: "abcd", compositionID: 1, rawRevision: 2),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { publishedStates.append($0) }
        )

        // Reset with input_changed keeps transport in-flight, bumps generation, and clears trailingWork.
        currentSnapshot.update(snapshot(rawInput: "abcde", compositionID: 1, rawRevision: 3))
        _ = runtime.reset(compositionID: 1, rawLength: 5, reason: "input_changed")

        // Finish the old in-flight transport; trailing "abcd" must NOT be dispatched and FSM returns to idle
        // so a subsequent schedule runs cleanly.
        await provider.finish(rawInput: "abc", state: readyState("旧结果"))
        try? await Task.sleep(nanoseconds: 60_000_000)

        let dispatchedAfterReset = await provider.requests.map(\.rawInput)
        XCTAssertEqual(dispatchedAfterReset, ["abc"])
        XCTAssertTrue(publishedStates.isEmpty)

        // Scheduling a new request after recovery must dispatch immediately.
        _ = runtime.schedule(
            context: context(rawInput: "abcde", compositionID: 1, rawRevision: 3),
            currentSnapshot: { currentSnapshot.snapshot },
            onStateChange: { publishedStates.append($0) }
        )
        let recovered = await waitUntilAsync { await provider.requests.count == 2 }
        XCTAssertTrue(recovered)
        await provider.finish(rawInput: "abcde", state: readyState("恢复结果"))
        let applied = await waitUntil { publishedStates == [readyState("恢复结果")] }
        XCTAssertTrue(applied)
    }

    @MainActor
    func testFinishTransportAndStaleTransportReleaseStateLockBeforeCallbacks() async {
        let readyProvider = RecordingRuntimeAIRecommendationProvider(response: readyState("锁外回调"))
        let readyRuntime = InputAIRecommendationRuntime(
            provider: readyProvider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        var snapshotLockWasFree = false
        var onStateChangeLockWasFree = false
        var publishedReadyStates: [AIRecommendationState] = []

        _ = readyRuntime.schedule(
            context: context(rawInput: "abc", compositionID: 1, rawRevision: 1),
            currentSnapshot: {
                snapshotLockWasFree = DispatchQueue.global().sync {
                    readyRuntime.tryAcquireStateLockForTesting()
                }
                return snapshot(rawInput: "abc", compositionID: 1, rawRevision: 1)
            },
            onStateChange: { state in
                onStateChangeLockWasFree = DispatchQueue.global().sync {
                    readyRuntime.tryAcquireStateLockForTesting()
                }
                publishedReadyStates.append(state)
            }
        )

        let didPublishReady = await waitUntil { !publishedReadyStates.isEmpty }
        XCTAssertTrue(didPublishReady)
        XCTAssertTrue(snapshotLockWasFree, "stateLock must not be held when reading currentSnapshot")
        XCTAssertTrue(onStateChangeLockWasFree, "stateLock must be released before calling onStateChange")

        let staleProvider = RecordingRuntimeAIRecommendationProvider(response: .stale)
        let staleRuntime = InputAIRecommendationRuntime(
            provider: staleProvider,
            providerAvailability: nil,
            hasEagerProvider: true,
            dispatchDebounceMilliseconds: 0,
            diagnosticSink: RecordingRuntimeDiagnosticSink()
        )
        var staleCallbackLockWasFree = false
        var publishedStaleStates: [AIRecommendationState] = []

        _ = staleRuntime.schedule(
            context: context(rawInput: "abc", compositionID: 2, rawRevision: 1),
            currentSnapshot: { snapshot(rawInput: "abc", compositionID: 2, rawRevision: 1) },
            onStateChange: { state in
                staleCallbackLockWasFree = DispatchQueue.global().sync {
                    staleRuntime.tryAcquireStateLockForTesting()
                }
                publishedStaleStates.append(state)
            }
        )

        let didPublishIdle = await waitUntil { publishedStaleStates == [.idle] }
        XCTAssertTrue(didPublishIdle)
        XCTAssertTrue(staleCallbackLockWasFree, "stateLock must be released before calling onStateChange on stale idle publish")
    }

    private func pendingRequestID(_ state: AIRecommendationState) -> UUID? {
        guard case .pending(let requestID) = state else {
            return nil
        }
        return requestID
    }
}

private func context(
    rawInput: String,
    lockedPrefix: String? = nil,
    cloudContinuationEnabled: Bool = true,
    canRequestAIRecommendations: Bool = true,
    hasRecommendationProvider: Bool = true,
    isProviderAvailabilityProbe: Bool = false,
    appBundleID: String? = nil,
    locale: KnowTypeLocale = .mixed,
    compositionID: Int = 1,
    rawRevision: Int = 1,
    lexicalContext: LexicalContextSnapshot? = nil,
    feedbackContext: AIAcceptedFeedbackContextSnapshot? = nil
) -> InputAIRecommendationRuntimeContext {
    InputAIRecommendationRuntimeContext(
        rawInput: rawInput,
        hasResolvedSegments: false,
        isFullyResolved: false,
        lockedPrefix: lockedPrefix,
        cloudContinuationEnabled: cloudContinuationEnabled,
        canRequestAIRecommendations: canRequestAIRecommendations,
        hasRecommendationProvider: hasRecommendationProvider,
        isProviderAvailabilityProbe: isProviderAvailabilityProbe,
        appBundleID: appBundleID,
        locale: locale,
        compositionID: compositionID,
        rawRevision: rawRevision,
        lexicalContext: lexicalContext,
        feedbackContext: feedbackContext
    )
}

private func snapshot(
    rawInput: String,
    compositionID: Int = 1,
    rawRevision: Int = 1
) -> InputAIRecommendationRuntimeCompositionSnapshot {
    InputAIRecommendationRuntimeCompositionSnapshot(
        compositionID: compositionID,
        rawRevision: rawRevision,
        rawInput: rawInput
    )
}

private func readyState(_ displayText: String) -> AIRecommendationState {
    .ready(
        AIRecommendationCandidate(
            prefixText: "",
            continuationText: nil,
            displayText: displayText,
            confidence: 0.9,
            provider: "runtime-test",
            contextVersion: "test"
        )
    )
}

private func waitUntil(
    timeout: TimeInterval = 3,
    condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await MainActor.run(body: condition) {
            return true
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await MainActor.run(body: condition)
}

@MainActor
private func waitUntilAsync(
    timeout: TimeInterval = 3,
    condition: @MainActor () async -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() {
            return true
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await condition()
}

private actor RecordingRuntimeAIRecommendationProvider: AIRecommendationProviding {
    private let response: AIRecommendationState
    private let delayNanoseconds: UInt64
    private var recordedRequests: [AIRecommendationRequest] = []

    init(
        response: AIRecommendationState = readyState("继续推进"),
        delayNanoseconds: UInt64 = 0
    ) {
        self.response = response
        self.delayNanoseconds = delayNanoseconds
    }

    func recommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        recordedRequests.append(request)
        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
        return response
    }

    var requests: [AIRecommendationRequest] {
        recordedRequests
    }
}

private actor ControlledRuntimeAIRecommendationProvider: AIRecommendationProviding {
    private var recordedRequests: [AIRecommendationRequest] = []
    private var continuations: [String: CheckedContinuation<AIRecommendationState, Never>] = [:]

    func recommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        recordedRequests.append(request)
        return await withCheckedContinuation { continuation in
            continuations[request.rawInput] = continuation
        }
    }

    func finish(rawInput: String, state: AIRecommendationState) {
        continuations.removeValue(forKey: rawInput)?.resume(returning: state)
    }

    var requests: [AIRecommendationRequest] {
        recordedRequests
    }
}

private actor CancellationTrackingRuntimeAIRecommendationProvider: AIRecommendationProviding {
    private var recordedRequests: [AIRecommendationRequest] = []
    private var cancelledInputs: Set<String> = []
    private var continuations: [String: CheckedContinuation<AIRecommendationState, Never>] = [:]

    func recommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        recordedRequests.append(request)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    cancelledInputs.insert(request.rawInput)
                    continuation.resume(returning: .idle)
                } else {
                    continuations[request.rawInput] = continuation
                }
            }
        } onCancel: {
            Task {
                await self.markCancelled(rawInput: request.rawInput)
            }
        }
    }

    private func markCancelled(rawInput: String) {
        cancelledInputs.insert(rawInput)
        continuations.removeValue(forKey: rawInput)?.resume(returning: .idle)
    }

    func finish(rawInput: String, state: AIRecommendationState) {
        continuations.removeValue(forKey: rawInput)?.resume(returning: state)
    }

    var requests: [AIRecommendationRequest] {
        recordedRequests
    }

    var cancelledRawInputs: Set<String> {
        cancelledInputs
    }
}

private final class RuntimeSnapshotBox: @unchecked Sendable {
    private let lock = NSLock()
    private var currentSnapshot: InputAIRecommendationRuntimeCompositionSnapshot

    init(_ snapshot: InputAIRecommendationRuntimeCompositionSnapshot) {
        self.currentSnapshot = snapshot
    }

    var snapshot: InputAIRecommendationRuntimeCompositionSnapshot {
        lock.lock()
        let snapshot = currentSnapshot
        lock.unlock()
        return snapshot
    }

    func update(_ snapshot: InputAIRecommendationRuntimeCompositionSnapshot) {
        lock.lock()
        currentSnapshot = snapshot
        lock.unlock()
    }
}

private final class RecordingRuntimeDiagnosticSink: AIRecommendationDiagnosticSink, @unchecked Sendable {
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

private actor DrainageBlockingTestLLMProvider: LLMProvider {
    nonisolated let providerName: String
    private let blockedRawInput: String
    private let cancellationUnwindDelayNanoseconds: UInt64
    private var recordedRawInputs: [String] = []

    init(
        providerName: String,
        blockedRawInput: String,
        cancellationUnwindDelayNanoseconds: UInt64
    ) {
        self.providerName = providerName
        self.blockedRawInput = blockedRawInput
        self.cancellationUnwindDelayNanoseconds = cancellationUnwindDelayNanoseconds
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        let rawInput = request.rawInput ?? ""
        recordedRawInputs.append(rawInput)
        if rawInput == blockedRawInput {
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
            LLMCandidate(text: "drainage-completed-\(rawInput)", confidence: 0.9)
        ])
    }

    var dispatchedRawInputs: [String] {
        recordedRawInputs
    }
}

import Foundation
import XCTest
import KnowTypeAI
@testable import KnowTypeInputMethod
import KnowTypeCore

#if canImport(InputMethodKit)
import AppKit
import InputMethodKit
#endif

final class InputControllerAIRecommendationTests: InputControllerCoordinatorTestCase {
    @MainActor
    func testPendingAIRecommendationKeepsSecondSlotAndTabDoesNotCommit() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = PendingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasPendingAI = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "AI 推荐中..."
        }
        XCTAssertTrue(hasPendingAI)
        let viewModel = host.panelStates.last?.windowState.viewModel
        let rendered = CandidatePanelRenderer(locale: .zhCN).render(viewModel!)

        XCTAssertEqual(viewModel?.aiRecommendation.displayText, "AI 推荐中...")
        XCTAssertEqual(rendered.rows.prefix(2).map(\.kind), [.prefixCandidate, .aiRecommendation])
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )
        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(coordinator.composedString() as? String, "zhegeapi")
    }

    @MainActor
    func testStartedAIRecommendationLeavesTransportStaleAndDropsResultOnNewInput() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let startSignal = RecommendationReturnSignal()
        let completionSignal = RecommendationReturnSignal()
        let aiProvider = SignaledAIRecommendationProvider(
            returnSignal: startSignal,
            completionSignal: completionSignal
        )
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasTransportStarted = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .transportStarted }
                && startSignal.isSignaled
        }
        XCTAssertTrue(hasTransportStarted)
        guard let staleRequestID = diagnosticSink.events.last(where: {
            $0.stage == .transportStarted
        })?.requestID else {
            XCTFail("missing transportStarted request ID")
            return
        }

        XCTAssertTrue(coordinator.handleText("x", client: client))
        let hasStaleTransport = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .cancelPrevious && $0.requestID == staleRequestID
            } && diagnosticSink.events.contains {
                $0.stage == .transportLeftStale && $0.requestID == staleRequestID
            }
        }

        XCTAssertTrue(hasStaleTransport, "\(diagnosticSink.events.map(\.stage))")
        completionSignal.signal()
        let hasStaleDrop = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped && $0.requestID == staleRequestID
            }
        }
        XCTAssertTrue(hasStaleDrop, "\(diagnosticSink.events.map(\.stage))")
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.stage == .stateApplied && $0.requestID == staleRequestID
            },
            "\(diagnosticSink.events)"
        )
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.requestID == staleRequestID
                    && ($0.stage == .transportCancellationRequested
                        || $0.stage == .transportCancelledByNewInput
                        || $0.stage == .cancelled)
            },
            "\(diagnosticSink.events)"
        )
    }

    @MainActor
    func testAIRecommendationDiagnosticsRecordReleasedCoordinatorStaleDrop() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let startSignal = RecommendationReturnSignal()
        let completionSignal = RecommendationReturnSignal()
        let aiProvider = SignaledAIRecommendationProvider(
            returnSignal: startSignal,
            completionSignal: completionSignal
        )
        let diagnosticSink = RecordingDiagnosticSink()
        var coordinator: InputControllerCoordinator? = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        ).0
        weak var weakCoordinator: InputControllerCoordinator?
        weakCoordinator = coordinator

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator?.handleText(String(character), client: client) == true)
        }
        let hasTransportStarted = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .transportStarted }
                && startSignal.isSignaled
        }
        XCTAssertTrue(hasTransportStarted)
        guard let requestID = diagnosticSink.events.last(where: {
            $0.stage == .transportStarted
        })?.requestID else {
            XCTFail("missing transportStarted request ID")
            return
        }

        coordinator = nil
        XCTAssertNil(weakCoordinator)
        completionSignal.signal()
        let hasStaleDrop = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped
                    && $0.requestID == requestID
                    && $0.reason == "coordinator_released"
            }
        }

        XCTAssertTrue(hasStaleDrop, "\(diagnosticSink.events.map(\.stage))")
        XCTAssertEqual(
            diagnosticSink.events.filter {
                $0.stage == .staleResultDropped && $0.requestID == requestID
            }.count,
            1,
            "\(diagnosticSink.events)"
        )
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.stage == .stateApplied && $0.requestID == requestID
            },
            "\(diagnosticSink.events)"
        )
    }

    @MainActor
    func testCompletedAIRecommendationDoesNotEmitCancelPreviousOnNextSchedule() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasApplied = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .stateApplied }
        }
        XCTAssertTrue(hasApplied)
        let cancelCountAfterCompletion = diagnosticSink.events.filter {
            $0.stage == .cancelPrevious
        }.count

        XCTAssertTrue(coordinator.handleText("x", client: client))
        let hasLaterSchedule = await waitUntilOnMainActor {
            diagnosticSink.events.filter { $0.stage == .scheduled }.count >= 2
        }
        XCTAssertTrue(hasLaterSchedule)

        XCTAssertEqual(
            diagnosticSink.events.filter { $0.stage == .cancelPrevious }.count,
            cancelCountAfterCompletion
        )
    }

    @MainActor
    func testInvalidatingCompositionLogsActiveAIRequestID() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = PendingAIRecommendationProvider()
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasScheduled = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .scheduled }
        }
        XCTAssertTrue(hasScheduled)
        let cancelledRequestID = diagnosticSink.events.last { $0.stage == .scheduled }?.requestID

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53),
                client: client
            )
        )
        let hasInvalidationCancel = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .cancelPrevious
                    && $0.requestID == cancelledRequestID
                    && $0.reason == "composition_invalidated"
            }
        }

        XCTAssertTrue(hasInvalidationCancel, "\(diagnosticSink.events)")
    }

    @MainActor
    func testStartedAIRecommendationLeavesTransportStaleAndDropsResultAfterInputControllerWillClose() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let startSignal = RecommendationReturnSignal()
        let completionSignal = RecommendationReturnSignal()
        let aiProvider = SignaledAIRecommendationProvider(
            returnSignal: startSignal,
            completionSignal: completionSignal
        )
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasTransportStarted = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .transportStarted }
                && startSignal.isSignaled
        }
        XCTAssertTrue(hasTransportStarted)
        guard let staleRequestID = diagnosticSink.events.last(where: {
            $0.stage == .transportStarted
        })?.requestID else {
            XCTFail("missing transportStarted request ID")
            return
        }

        coordinator.inputControllerWillClose()
        let panelUpdatesAfterClose = host.panelStates.count
        let hasStaleTransportBeforeApply = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .cancelPrevious
                    && $0.requestID == staleRequestID
                    && $0.reason == "input_controller_will_close"
            } && diagnosticSink.events.contains {
                $0.stage == .transportLeftStale
                    && $0.requestID == staleRequestID
                    && $0.reason == "input_controller_will_close"
            }
        }

        XCTAssertTrue(hasStaleTransportBeforeApply, "\(diagnosticSink.events.map(\.stage))")
        completionSignal.signal()
        let hasStaleDrop = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped && $0.requestID == staleRequestID
            }
        }
        XCTAssertTrue(hasStaleDrop, "\(diagnosticSink.events.map(\.stage))")
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.stage == .stateApplied && $0.requestID == staleRequestID
            },
            "\(diagnosticSink.events)"
        )
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.requestID == staleRequestID
                    && ($0.stage == .transportCancellationRequested
                        || $0.stage == .transportCancelledByNewInput
                        || $0.stage == .cancelled)
            },
            "\(diagnosticSink.events)"
        )
        XCTAssertEqual(host.panelStates.count, panelUpdatesAfterClose)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
    }

    @MainActor
    func testReturnedAIRecommendationDoesNotApplyAfterInputControllerWillClose() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let returnSignal = RecommendationReturnSignal()
        let completionSignal = RecommendationReturnSignal()
        let aiProvider = SignaledAIRecommendationProvider(
            returnSignal: returnSignal,
            completionSignal: completionSignal
        )
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasTransportStarted = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .transportStarted }
                && returnSignal.isSignaled
        }
        XCTAssertTrue(hasTransportStarted)
        guard let requestID = diagnosticSink.events.last(where: {
            $0.stage == .transportStarted
        })?.requestID else {
            XCTFail("missing transportStarted request ID")
            return
        }

        coordinator.inputControllerWillClose()
        let panelUpdatesAfterClose = host.panelStates.count
        completionSignal.signal()

        let hasTerminalEvent = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped
                    && $0.requestID == requestID
                    && $0.reason == "coordinator_released"
            }
        }

        XCTAssertTrue(hasTerminalEvent, "\(diagnosticSink.events)")
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.stage == .stateApplied && $0.requestID == requestID
            },
            "\(diagnosticSink.events)"
        )
        XCTAssertEqual(
            diagnosticSink.events.filter {
                $0.stage == .staleResultDropped && $0.requestID == requestID
            }.count,
            1,
            "\(diagnosticSink.events)"
        )
        XCTAssertEqual(host.panelStates.count, panelUpdatesAfterClose)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
    }

    func testConfirmedLockedPrefixTextPreservesUserWhitespaceForAIRequest() {
        let suggestion = SuggestionResponse(
            prefixCandidates: [],
            lockedPrefix: LockedPrefix(
                text: "  我觉得这个方案 \n",
                rawInput: "wojuedezhegefangan",
                candidateID: "test"
            ),
            continuationCandidates: [],
            latencyMs: 0
        )

        XCTAssertEqual(
            InputControllerCoordinator.confirmedLockedPrefixText(for: suggestion),
            "  我觉得这个方案 \n"
        )
    }

    func testConfirmedLockedPrefixTextReturnsNilForWhitespaceOnlyPrefix() {
        let suggestion = SuggestionResponse(
            prefixCandidates: [],
            lockedPrefix: LockedPrefix(
                text: " \n\t ",
                rawInput: " ",
                candidateID: "test"
            ),
            continuationCandidates: [],
            latencyMs: 0
        )

        XCTAssertNil(InputControllerCoordinator.confirmedLockedPrefixText(for: suggestion))
    }

    @MainActor
    func testAIRecommendationRequestDropsRealtimeCandidateHints() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasAIRecommendation)
        let requests = await aiProvider.requests
        let request = try XCTUnwrap(requests.last)

        XCTAssertNil(request.lockedPrefix)
        XCTAssertEqual(request.rawInput, "zhegeapi")
        XCTAssertEqual(request.candidateHints, [])
        XCTAssertFalse(request.lexicalContext?.markdown.contains("这个 API") == true)
        XCTAssertFalse(request.lexicalContext?.sourceSummary.contains { $0.hasPrefix("rime-candidates: ") } == true)
    }

    @MainActor
    func testAIRecommendationSchedulesForThreeCharacterRawInputWithoutHints() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "api" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasAIRecommendation)
        let requests = await aiProvider.requests
        let request = try XCTUnwrap(requests.last)

        XCTAssertNil(request.lockedPrefix)
        XCTAssertEqual(request.rawInput, "api")
        XCTAssertEqual(request.candidateHints, [])
    }

    @MainActor
    func testAIRecommendationRequestMergesPersistentLexicalProfile() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let lexicalStore = LexicalProfileStore.inMemory()
        let persisted = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [
                    LexicalContextTerm(text: "长期高频", score: 1, source: "rime-userdb")
                ],
                persistentSourceSummary: ["rime-userdb-snapshot: abc123"]
            )
        )
        try lexicalStore.save(
            snapshot: persisted,
            schemaID: "pinyin_simp",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil
        )
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            lexicalProfileStore: lexicalStore,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasAIRecommendation)
        let requests = await aiProvider.requests
        let request = try XCTUnwrap(requests.last)

        XCTAssertEqual(request.candidateHints, [])
        XCTAssertTrue(request.lexicalContext?.markdown.contains("长期高频") == true)
        XCTAssertTrue(request.lexicalContext?.sourceSummary.contains("rime-userdb: 1") == true)
    }

    @MainActor
    func testAIRecommendationIgnoresPersistentLexicalProfileFromDifferentSchema() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let lexicalStore = LexicalProfileStore.inMemory()
        let persisted = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [
                    LexicalContextTerm(text: "双拼高频", score: 1, source: "rime-userdb")
                ],
                persistentSourceSummary: ["rime-userdb-snapshot: stale"]
            )
        )
        try lexicalStore.save(
            snapshot: persisted,
            schemaID: "double_pinyin",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil
        )
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            lexicalProfileStore: lexicalStore,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: FixtureNativeConversionEngine(activeSchemaID: "pinyin_simp")
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasAIRecommendation)
        let requests = await aiProvider.requests
        let request = try XCTUnwrap(requests.last)

        XCTAssertFalse(request.lexicalContext?.markdown.contains("双拼高频") == true)
        XCTAssertFalse(request.lexicalContext?.sourceSummary.contains("rime-userdb: 1") == true)
    }

    @MainActor
    func testRimeUserDBSnapshotReadDoesNotRunOnPlainKeydown() async throws {
        let client = FakeInputControllerClient()
        let rimeProvider = CountingRimeUserDBTextSnapshotProvider()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            rimeUserDBTextProvider: rimeProvider
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        try await Task.sleep(nanoseconds: 650_000_000)

        let requestCount = await rimeProvider.requestCount
        XCTAssertEqual(requestCount, 0)
    }

    @MainActor
    func testLexicalProfileSnapshotReadUsesActiveConversionSchemaIDAfterCommit() async throws {
        let client = FakeInputControllerClient()
        let rimeProvider = CountingRimeUserDBTextSnapshotProvider()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            rimeUserDBTextProvider: rimeProvider,
            conversionEngine: FixtureNativeConversionEngine(activeSchemaID: "custom_schema")
        )

        for character in "ni" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        for _ in 0..<30 {
            if await rimeProvider.requestCount > 0 {
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        let requestedSchemaIDs = await rimeProvider.requestedSchemaIDs
        XCTAssertEqual(requestedSchemaIDs, ["custom_schema"])
    }

    func testLexicalProfileRefreshGateRejectsStaleGenerations() {
        let gate = LexicalProfileRefreshGate()
        let first = gate.next()
        XCTAssertTrue(gate.isCurrent(first))

        let second = gate.next()

        XCTAssertFalse(gate.isCurrent(first))
        XCTAssertTrue(gate.isCurrent(second))
    }

    func testInputMethodLexicalProfileRuntimeSharesProcessWideState() {
        XCTAssertTrue(InputMethodLexicalProfileRuntime.store === InputMethodLexicalProfileRuntime.store)
        XCTAssertTrue(InputMethodLexicalProfileRuntime.refreshGate === InputMethodLexicalProfileRuntime.refreshGate)
    }

    @MainActor
    func testProtectedAppInputCanUseAIRecommendationButDoesNotReachLaterLexicalProfile() async throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "secretphrase" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        var protectedRequests: [AIRecommendationRequest] = []
        for _ in 0..<60 {
            protectedRequests = await aiProvider.requests
            if !protectedRequests.isEmpty {
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(protectedRequests.isEmpty)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )

        for character in "wojuedezhegefagnan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        var requestsAfterProtectedSelection: [AIRecommendationRequest] = []
        for _ in 0..<60 {
            requestsAfterProtectedSelection = await aiProvider.requests
            if requestsAfterProtectedSelection.count > protectedRequests.count {
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertGreaterThan(requestsAfterProtectedSelection.count, protectedRequests.count)
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertFalse(requestsAfterProtectedSelection.isEmpty)

        client.bundleIdentifier = "com.example.host"
        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }

        var unprotectedRequest: AIRecommendationRequest?
        for _ in 0..<60 {
            let requests = await aiProvider.requests
            unprotectedRequest = requests.last { $0.rawInput == "zhegeapi" }
            if unprotectedRequest != nil {
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        let request = try XCTUnwrap(unprotectedRequest)
        XCTAssertFalse(request.lexicalContext?.markdown.contains("secretphrase") ?? false)
        XCTAssertFalse(request.lexicalContext?.markdown.contains("我觉得这个方案") ?? false)
    }

    @MainActor
    func testExternalRuntimePreferenceReloadRefreshesVisibleAIState() async throws {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        )
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            runtimePreferences: runtimeStore.preferences,
            runtimePreferenceStore: runtimeStore
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasReadyAI = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasReadyAI)

        runtimeStore.preferences = InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        coordinator.reloadRuntimePreferencesForExternalChange()

        XCTAssertFalse(host.panelStates.last?.windowState.viewModel.prefixCandidates.isEmpty == true)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText, "AI 已关闭")
        XCTAssertTrue(host.panelStates.last?.windowState.viewModel.continuationCandidates.isEmpty == true)
    }

    @MainActor
    func testExternalRuntimePreferenceReloadUsesPreferenceCancellationReasonForActiveAIRequest() async {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        )
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: PendingAIRecommendationProvider(),
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true,
            runtimePreferences: runtimeStore.preferences,
            runtimePreferenceStore: runtimeStore
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasScheduled = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .scheduled }
        }
        XCTAssertTrue(hasScheduled)
        let requestID = diagnosticSink.events.last { $0.stage == .scheduled }?.requestID

        runtimeStore.preferences = InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        coordinator.reloadRuntimePreferencesForExternalChange()

        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .cancelPrevious
                && $0.requestID == requestID
                && $0.reason == "runtime_preferences_changed"
        })
    }

    func testExternalRuntimePreferenceReloadPreservesActiveSymbolProjection() {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        )
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            runtimePreferences: runtimeStore.preferences,
            runtimePreferenceStore: runtimeStore
        )

        XCTAssertTrue(coordinator.handleText("/", client: client))

        runtimeStore.preferences = InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        coordinator.reloadRuntimePreferencesForExternalChange()

        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.symbolCandidates.map(\.text),
            ["、", "/", "／", "÷"]
        )
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(0))
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, true)
    }

    func testExternalRuntimePreferenceReloadKeepsSymbolSessionPageSize() {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(
                candidatePageSize: 2,
                candidateLayoutMode: .verticalPreferred
            )
        )
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            runtimePreferences: runtimeStore.preferences,
            runtimePreferenceStore: runtimeStore
        )

        XCTAssertTrue(coordinator.handleText("[", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "", keyCode: 121),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.paging.currentPage, 1)

        runtimeStore.preferences = InputMethodRuntimePreferences(
            candidatePageSize: 5,
            candidateLayoutMode: .verticalPreferred
        )
        coordinator.reloadRuntimePreferencesForExternalChange()

        XCTAssertEqual(host.panelStates.last?.windowState.paging.pageSize, 2)
        XCTAssertEqual(host.panelStates.last?.windowState.paging.currentPage, 1)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "1", keyCode: keyCode(forNumber: 1)),
                client: client
            )
        )
        XCTAssertEqual(client.insertTextWrites.last?.text, "〖")
    }

    @MainActor
    func testAsyncSuggestionRefreshKeepsProviderCorrectionOffKeyPath() async {
        let client = FakeInputControllerClient()
        let provider = CorrectionFallbackProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zz" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }

        let hasLocalCandidate = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.isEmpty == false
        }
        let requests = await provider.requests

        XCTAssertTrue(hasLocalCandidate)
        XCTAssertFalse(requests.contains { $0.task == .correction })
        XCTAssertFalse(requests.contains { $0.task == .continuation })
    }

    @MainActor
    func testDisabledCloudContinuationDoesNotRecordContextMemoryEvents() async {
        let client = FakeInputControllerClient()
        let recorder = RecordingAIContextEventRecorder()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            aiContextEventRecorder: recorder,
            runtimePreferences: InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )
        _ = coordinator.handle(
            stroke: InputKeyStroke(text: "", keyCode: 51),
            client: client
        )
        try? await Task.sleep(nanoseconds: 50_000_000)

        let events = await recorder.events
        XCTAssertTrue(events.isEmpty)
    }

    @MainActor
    func testNoProviderDoesNotRecordContextMemoryEvents() async {
        let client = FakeInputControllerClient()
        let recorder = RecordingAIContextEventRecorder()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            aiContextEventRecorder: recorder
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )
        try? await Task.sleep(nanoseconds: 50_000_000)

        let events = await recorder.events
        XCTAssertTrue(events.isEmpty)
    }

    @MainActor
    func testOptionOneAIRecommendationDoesNotRecordPrefixSelectionHistory() async {
        let client = FakeInputControllerClient()
        let persistence = FakeUserSelectionHistoryPersistence()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host, persistenceSpy) = makeCoordinator(
            client: client,
            persistence: persistence,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedLearning: acceptedLearning,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "AI 续写"
        }
        XCTAssertTrue(hasAIRecommendation)
        client.markedRangeValue = NSRange(location: 99, length: 2)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "1", keyCode: keyCode(forNumber: 1), modifiers: [.option]),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.last?.text, "AI 续写")
        XCTAssertEqual(
            client.insertTextWrites.last?.replacementRange,
            NSRange(location: NSNotFound, length: NSNotFound)
        )
        XCTAssertTrue(persistenceSpy.recordedSelections.isEmpty)
        let recorded = await waitUntilOnMainActor {
            acceptedLearning.allRecords().count == 1
        }
        XCTAssertTrue(recorded)
        XCTAssertEqual(acceptedLearning.allRecords().first?.acceptedText, "AI 续写")
    }

    @MainActor
    func testTabAcceptedAIRecommendationRecordsAcceptedLearningHistory() async throws {
        let client = FakeInputControllerClient()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "JSON Schema 可以继续")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedLearning: acceptedLearning,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["这个API"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "JSON Schema 可以继续"
        }
        XCTAssertTrue(hasAIRecommendation)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )

        let recorded = await waitUntilOnMainActor {
            acceptedLearning.allRecords().count == 1
                && acceptedLearning.snapshot()?.termProfile.contains { $0.text == "JSON" } == true
        }
        XCTAssertTrue(recorded)
        let record = try XCTUnwrap(acceptedLearning.allRecords().first)
        XCTAssertEqual(record.rawInput, "zhegeapi")
        XCTAssertEqual(record.acceptedText, "JSON Schema 可以继续")
        XCTAssertEqual(record.provider, "ai-test")
        XCTAssertEqual(record.commitKind, "ai")
        XCTAssertEqual(record.candidateSource, "ai:ai-test")
        XCTAssertTrue(record.extractedTerms.contains { $0.text == "JSON" })
        XCTAssertTrue(acceptedLearning.snapshot()?.termProfile.contains { $0.text == "JSON" } == true)
    }

    @MainActor
    func testAIAcceptedCommitUsesImmediatePostInsertVerificationSeam() async throws {
        let client = FakeInputControllerClient()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "JSON Schema 可以继续")
        let acceptedFeedback = AIAcceptedFeedbackStore.inMemory()
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedFeedback: acceptedFeedback,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["这个API"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "JSON Schema 可以继续"
        }
        XCTAssertTrue(hasAIRecommendation)
        host.runScheduledOperations()
        XCTAssertTrue(host.scheduledOperations.isEmpty)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )

        let acceptedText = try XCTUnwrap(client.insertTextWrites.last?.text)
        XCTAssertTrue(host.scheduledOperations.isEmpty)
        XCTAssertEqual(host.postInsertVerificationOperations.count, 1)

        client.selectedRangeValue = NSRange(
            location: 10 + (acceptedText as NSString).length,
            length: 0
        )
        host.runPostInsertVerificationOperations()
        XCTAssertTrue(host.postInsertVerificationOperations.isEmpty)

        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "", keyCode: 51),
                client: client
            )
        )
        XCTAssertFalse(diagnosticSink.events.contains {
            $0.stage == .acceptedFeedbackTrackingCancelled
                && $0.reason == "delete_before_verified"
        })
    }

    @MainActor
    func testProtectedAppAcceptedAIRecommendationDoesNotRecordAcceptedLearningHistory() async throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let aiProvider = RecordingAIRecommendationProvider(continuation: "JSON Schema 可以继续")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedLearning: acceptedLearning,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["这个API"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "JSON Schema 可以继续"
        }
        XCTAssertTrue(hasAIRecommendation)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )

        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(client.insertTextWrites.last?.text, "JSON Schema 可以继续")
        XCTAssertTrue(acceptedLearning.allRecords().isEmpty)
        XCTAssertNil(acceptedLearning.snapshot())
    }

    @MainActor
    func testProtectedAppAcceptedAIRecommendationDoesNotRecordAcceptedFeedback() async throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let aiProvider = RecordingAIRecommendationProvider(continuation: "JSON Schema 可以继续")
        let acceptedFeedback = AIAcceptedFeedbackStore.inMemory()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedFeedback: acceptedFeedback,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["这个API"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "JSON Schema 可以继续"
        }
        XCTAssertTrue(hasAIRecommendation)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 10 + ("JSON Schema 可以继续" as NSString).length, length: 0)
        host.runPostInsertVerificationOperations()
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "", keyCode: 51),
                client: client
            )
        )
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertTrue(acceptedFeedback.allRecords().isEmpty)
        XCTAssertNil(acceptedFeedback.snapshot())
    }

    @MainActor
    func testPanelClickAcceptedAIRecommendationRecordsAcceptedLearningHistory() async throws {
        let client = FakeInputControllerClient()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedLearning: acceptedLearning,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["这个方案"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegefangan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "AI 续写"
        }
        XCTAssertTrue(hasAIRecommendation)

        coordinator.commitCandidatePanelSelection(.aiRecommendation, client: client)

        let recorded = await waitUntilOnMainActor {
            acceptedLearning.allRecords().count == 1
        }
        XCTAssertTrue(recorded)
        XCTAssertEqual(client.insertTextWrites.last?.text, "AI 续写")
        XCTAssertEqual(acceptedLearning.allRecords().first?.acceptedText, "AI 续写")
        XCTAssertEqual(acceptedLearning.allRecords().first?.candidateSource, "ai:ai-test")
    }

    @MainActor
    func testNativeCommitDoesNotRecordAcceptedLearningHistory() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            aiAcceptedLearning: acceptedLearning,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: recorder,
                spaceCommit: "你"
            )
        )

        for character in "ni" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你")
        XCTAssertTrue(acceptedLearning.allRecords().isEmpty)
    }

    @MainActor
    func testNativeCommitMatchingReadyAITextDoesNotRecordAcceptedLearningHistory() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "你")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedLearning: acceptedLearning,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: recorder,
                spaceCommit: "你"
            )
        )

        for character in "nihao" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "你"
        }
        XCTAssertTrue(hasAIRecommendation)

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你")
        XCTAssertTrue(acceptedLearning.allRecords().isEmpty)
    }

    @MainActor
    func testNativeHighlightDoesNotRestartAIRecommendation() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["候一", "候二"],
                recorder: recorder
            )
        )

        for character in "houhou" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRequest = await waitForAIRecommendationRequest(aiProvider)
        XCTAssertTrue(hasAIRequest)
        let requestCountBeforeHighlight = await waitForStableAIRecommendationRequestCount(aiProvider)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F703}", keyCode: 124),
                client: client
            )
        )
        try? await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(host.panelStates.last?.windowState.selection, .fullCandidate(1))
        XCTAssertEqual(recorder.highlightedIndices, [1])
        let requestCountAfterHighlight = await waitForStableAIRecommendationRequestCount(aiProvider)
        XCTAssertEqual(requestCountAfterHighlight, requestCountBeforeHighlight)
    }

    @MainActor
    func testNativeSpaceCommitsExplicitSelectedAIRecommendationBeforeRime() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: recorder,
                spaceCommit: "rime-space"
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "AI 续写"
        }
        XCTAssertTrue(hasAIRecommendation)
        coordinator.hoverCandidatePanelSelection(.aiRecommendation)
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .aiRecommendation)

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "AI 续写")
        XCTAssertEqual(recorder.spaceProcessCount, 0)
    }
}

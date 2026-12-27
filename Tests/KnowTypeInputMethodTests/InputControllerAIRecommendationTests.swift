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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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

    @MainActor
    func testAIRecommendationRequestDropsRealtimeCandidateHints() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host) = makeCoordinator(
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
        XCTAssertEqual(request.candidateHints.map(\.text), ["这个 API", "这个接口"])
        XCTAssertEqual(request.candidateHints.first?.isHighlighted, true)
        XCTAssertFalse(request.lexicalContext?.markdown.contains("这个 API") == true)
        XCTAssertFalse(request.lexicalContext?.sourceSummary.contains { $0.hasPrefix("rime-candidates: ") } == true)
    }

    @MainActor
    func testAIRecommendationSchedulesForThreeCharacterRawInputWithoutHints() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host) = makeCoordinator(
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
        XCTAssertEqual(request.candidateHints.map(\.text), ["候选api", "备选api"])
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
        let (coordinator, host) = makeCoordinator(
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

        XCTAssertEqual(request.candidateHints.map(\.text), ["这个 API", "这个接口"])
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
    func testOrdinaryProseInXcodeReachesLexicalProfileWhileSecretLikeTextRemainsBlocked() async throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.dt.Xcode"
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        // Commit secret-like text in Xcode: must NOT reach later lexical profile.
        for character in "sk-proj-abcdefghijklmnopqrstuvwxyz" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )

        // Commit ordinary Chinese prose in Xcode: MUST reach later lexical profile.
        for character in "wojuedezhegefagnan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        client.bundleIdentifier = "com.example.host"
        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }

        var laterRequest: AIRecommendationRequest?
        for _ in 0..<60 {
            let requests = await aiProvider.requests
            laterRequest = requests.last { $0.rawInput == "zhegeapi" }
            if laterRequest != nil {
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        let request = try XCTUnwrap(laterRequest)
        XCTAssertFalse(request.lexicalContext?.markdown.contains("sk-proj-abcdefghijklmnopqrstuvwxyz") ?? false)
        XCTAssertTrue(request.lexicalContext?.markdown.contains("我觉得这个方案") == true)
    }

    @MainActor
    func testExternalRuntimePreferenceReloadRefreshesVisibleAIState() async throws {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        )
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host) = makeCoordinator(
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
    }

    @MainActor
    func testExternalRuntimePreferenceReloadUsesPreferenceCancellationReasonForActiveAIRequest() async {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        )
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
    func testAsyncSuggestionRefreshKeepsProviderRequestsOffPrefixTypingKeyPath() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let (coordinator, host) = makeCoordinator(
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
        XCTAssertTrue(requests.isEmpty)
    }

    @MainActor
    func testDisabledCloudContinuationDoesNotRecordContextMemoryEvents() async {
        let client = FakeInputControllerClient()
        let recorder = RecordingAIContextEventRecorder()
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host) = makeCoordinator(
            client: client,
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
        XCTAssertTrue(coordinator.recentSelectionHistoryForTesting.isEmpty)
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
    func testOrdinaryProseAcceptedAIRecommendationInTerminalRecordsAcceptedLearningHistory() async throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let aiProvider = RecordingAIRecommendationProvider(continuation: "JSON Schema 可以继续")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host) = makeCoordinator(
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
        }
        XCTAssertTrue(recorded)
        XCTAssertEqual(client.insertTextWrites.last?.text, "JSON Schema 可以继续")
        XCTAssertEqual(acceptedLearning.allRecords().first?.appBundleID, "com.apple.Terminal")
        XCTAssertEqual(acceptedLearning.allRecords().first?.acceptedText, "JSON Schema 可以继续")
    }

    @MainActor
    func testOrdinaryProseAcceptedAIRecommendationInTerminalRecordsAcceptedFeedback() async throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let aiProvider = RecordingAIRecommendationProvider(continuation: "JSON Schema 可以继续")
        let acceptedFeedback = AIAcceptedFeedbackStore.inMemory()
        let (coordinator, host) = makeCoordinator(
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

        let recorded = await waitUntilOnMainActor {
            acceptedFeedback.allRecords().count == 1
        }
        XCTAssertTrue(recorded)
        XCTAssertEqual(acceptedFeedback.allRecords().first?.appBundleID, "com.apple.Terminal")
        XCTAssertEqual(acceptedFeedback.allRecords().first?.deletedTexts, ["续"])
    }

    @MainActor
    func testPanelClickAcceptedAIRecommendationRecordsAcceptedLearningHistory() async throws {
        let client = FakeInputControllerClient()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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

    @MainActor
    func testMixedChineseEnglishPunctuationAndBackspacePopulatePrecedingContextUnderZeroZeroStub() async throws {
        let engine = ScriptedSegmentedConversionEngine(
            entries: [
                "huoshan": (preedit: "huo shan", candidates: ["火山方舟", "火山"]),
                "xiaoguo": (preedit: "xiao guo", candidates: ["效果很差", "效果"]),
                "shi": (preedit: "shi", candidates: ["是", "事"]),
                "tishici": (preedit: "ti shi ci", candidates: ["提示词", "提示次", "提示", "体式", "题诗", "第六条"])
            ]
        )
        let asciiModeRuntime = ProcessInputModeStateRuntime()
        let asciiClient = FakeInputControllerClient()
        // Simulate Chromium/Electron/QQ returning {0, 0} ("") from host attributedSubstring.
        asciiClient.precedingTextBeforeCaretOverride = .some("")
        let asciiAIProvider = RecordingAIRecommendationProvider(continuation: "提示词设计有问题吗")
        let (mixedCoordinator, _) = makeCoordinator(
            client: asciiClient,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: asciiAIProvider,
            enablesAsyncSuggestionRefresh: true,
            inputModeStateRuntime: asciiModeRuntime,
            conversionEngine: engine
        )

        // Start in Chinese mode -> commit "火山方舟" + " ", switch to ASCII -> "deepseek-v4.1-flash",
        // switch back to Chinese -> "效果很差" + "，" + "是" + typo "1" + Backspace -> type "tishici".
        for character in "huoshan" {
            XCTAssertTrue(mixedCoordinator.handleText(String(character), client: asciiClient))
        }
        XCTAssertTrue(mixedCoordinator.handleText(" ", client: asciiClient))
        XCTAssertTrue(mixedCoordinator.handleText(" ", client: asciiClient))

        _ = asciiModeRuntime.transition(.toggleTextMode) // ASCII mode
        for character in "deepseek-v4.1-flash" {
            XCTAssertFalse(mixedCoordinator.handleText(String(character), client: asciiClient))
        }

        _ = asciiModeRuntime.transition(.toggleTextMode) // Chinese mode
        for character in "xiaoguo" {
            XCTAssertTrue(mixedCoordinator.handleText(String(character), client: asciiClient))
        }
        XCTAssertTrue(mixedCoordinator.handleText(" ", client: asciiClient))
        XCTAssertTrue(mixedCoordinator.handleText(",", client: asciiClient))
        for character in "shi" {
            XCTAssertTrue(mixedCoordinator.handleText(String(character), client: asciiClient))
        }
        XCTAssertTrue(mixedCoordinator.handleText(" ", client: asciiClient))
        XCTAssertTrue(mixedCoordinator.handleText("1", client: asciiClient))
        // Idle backspace removes the accidental "1".
        XCTAssertFalse(
            mixedCoordinator.handle(
                stroke: InputKeyStroke(text: "\u{7F}", keyCode: 51),
                client: asciiClient
            )
        )

        for character in "tishici" {
            XCTAssertTrue(mixedCoordinator.handleText(String(character), client: asciiClient))
        }
        let hasRequest = await waitUntil {
            let requests = await asciiAIProvider.requests
            return requests.contains { $0.rawInput == "tishici" }
        }
        XCTAssertTrue(hasRequest)

        let requestsBeforeReturn = await asciiAIProvider.requests
        let tishiciRequest = try XCTUnwrap(requestsBeforeReturn.last { $0.rawInput == "tishici" })
        XCTAssertEqual(tishiciRequest.precedingContext, "火山方舟 deepseek-v4.1-flash效果很差，是")
        XCTAssertEqual(tishiciRequest.preedit, "ti shi ci")
        XCTAssertEqual(tishiciRequest.candidateHints.map(\.text), ["提示词", "提示次", "提示", "体式", "题诗"])
        XCTAssertEqual(tishiciRequest.candidateHints.first?.isHighlighted, true)

        // Idle Return clears the rolling precedingContext so a new chat message starts clean.
        XCTAssertTrue(mixedCoordinator.handle(stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53), client: asciiClient))
        XCTAssertFalse(mixedCoordinator.handle(stroke: InputKeyStroke(text: "\r", keyCode: 36), client: asciiClient))
        for character in "tishici" {
            XCTAssertTrue(mixedCoordinator.handleText(String(character), client: asciiClient))
        }
        let hasPostReturnRequest = await waitUntil {
            let requests = await asciiAIProvider.requests
            return requests.filter { $0.rawInput == "tishici" }.count >= 2
        }
        XCTAssertTrue(hasPostReturnRequest)
        let requestsAfterReturn = await asciiAIProvider.requests
        let afterReturnRequest = try XCTUnwrap(requestsAfterReturn.last { $0.rawInput == "tishici" })
        XCTAssertNil(afterReturnRequest.precedingContext)
    }

    @MainActor
    func testHostPrecedingTextReadRespectsSurrogatesAndSkipsIPCWhenAIDisabled() async throws {
        // UTF-16 surrogate boundary helper strips orphan trail/lead code units cleanly before and after String bridging.
        let rawSurrogateSlice = try XCTUnwrap(
            CFStringCreateWithSubstring(
                kCFAllocatorDefault,
                "🚀测试🚀" as CFString,
                CFRange(location: 1, length: 4)
            )
        )
        XCTAssertEqual(IMKInputControllerClientAdapter.strippingOrphanSurrogates(rawSurrogateSlice), "测试")
        let emoji = "🚀"
        let emojiNS = emoji as NSString
        let trailOnly = emojiNS.substring(from: 1)
        let leadOnly = emojiNS.substring(to: 1)
        XCTAssertEqual(IMKInputControllerClientAdapter.strippingOrphanSurrogates(trailOnly + "测试" + leadOnly), "测试")

        let nativeClient = FakeInputControllerClient()
        nativeClient.simulatesAppKitTextBuffer = true
        nativeClient.simulatedDocumentText = "第一段\n前面已经粘贴的🚀文本，"
        nativeClient.selectedRangeValue = NSRange(location: (nativeClient.simulatedDocumentText as NSString).length, length: 0)
        let aiProvider = RecordingAIRecommendationProvider(continuation: "提示词")
        let (coordinator, _) = makeCoordinator(
            client: nativeClient,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: nativeClient))
        }
        let hasRequest = await waitForAIRecommendationRequest(aiProvider)
        XCTAssertTrue(hasRequest)
        let hostRequests = await aiProvider.requests
        let request = try XCTUnwrap(hostRequests.last)
        XCTAssertEqual(request.precedingContext, "前面已经粘贴的🚀文本，")
        XCTAssertEqual(nativeClient.precedingTextReadCount, 1)

        // When AI cloud continuation is disabled, composition start performs zero host preceding-text reads.
        let disabledClient = FakeInputControllerClient()
        disabledClient.simulatesAppKitTextBuffer = true
        disabledClient.simulatedDocumentText = "已有正文"
        disabledClient.selectedRangeValue = NSRange(location: 4, length: 0)
        var disabledPreferences = InputMethodRuntimePreferences.standard
        disabledPreferences.cloudContinuationEnabled = false
        let (disabledCoordinator, _) = makeCoordinator(
            client: disabledClient,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: RecordingAIRecommendationProvider(),
            enablesAsyncSuggestionRefresh: true,
            runtimePreferences: disabledPreferences
        )
        for character in "zhegeapi" {
            XCTAssertTrue(disabledCoordinator.handleText(String(character), client: disabledClient))
        }
        XCTAssertEqual(disabledClient.precedingTextReadCount, 0)
    }

    @MainActor
    func testPartialRimeSegmentSplitsLockedPrefixWithoutSnapshotMismatch() async throws {
        let client = FakeInputControllerClient()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "的提示词设计")
        let partialEngine = PartialSegmentSnapshotConversionEngine(
            rawInput: "huoshandetishici",
            preedit: "火山方舟 de ti shi ci",
            candidates: ["的提示词", "的"]
        )
        let (coordinator, host) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: partialEngine
        )

        XCTAssertTrue(coordinator.handleText("x", client: client))
        let hasReady = await waitUntilOnMainActor {
            if case .ready(let candidate) = host.panelStates.last?.windowState.viewModel.aiRecommendation {
                return candidate.displayText == "火山方舟的提示词设计"
            }
            return false
        }
        XCTAssertTrue(hasReady, "expected partial Rime AI candidate without snapshot_mismatch")

        let partialRequests = await aiProvider.requests
        let request = try XCTUnwrap(partialRequests.last)
        XCTAssertEqual(request.lockedPrefix, "火山方舟")
        XCTAssertEqual(request.rawInput, "detishici")
        XCTAssertEqual(request.preedit, "de ti shi ci")
        XCTAssertEqual(request.candidateHints.map(\.text), ["的提示词", "的"])
    }

    @MainActor
    func testIdleDeleteAfterCaretJumpOrSelectionDeleteDoesNotCorruptLastCommittedWord() async throws {
        let client = FakeInputControllerClient()
        client.simulatesAppKitTextBuffer = true
        client.simulatedDocumentText = "前缀："
        client.selectedRangeValue = NSRange(location: (client.simulatedDocumentText as NSString).length, length: 0)
        client.precedingTextBeforeCaretOverride = .some("")
        let aiProvider = RecordingAIRecommendationProvider(continuation: "继续")
        let engine = ScriptedSegmentedConversionEngine(
            entries: [
                "huoshan": (preedit: "huo shan", candidates: ["火山方舟"]),
                "zhegeapi": (preedit: "zhe ge api", candidates: ["这个 API"])
            ]
        )
        let (coordinator, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: engine
        )

        // Commit "火山方舟" at offset 3 -> caret advances to offset 7.
        for character in "huoshan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertEqual(client.selectedRangeValue, NSRange(location: 7, length: 0))

        // Simulate user moving caret away (to offset 1) and pressing Backspace.
        client.selectedRangeValue = NSRange(location: 1, length: 0)
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{7F}", keyCode: 51),
                client: client
            )
        )

        // Next composition must see nil precedingContext (reset, NOT corrupted "火山方")
        // AND lexical commits must still retain full "火山方舟".
        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasCaretJumpRequest = await waitUntil {
            await aiProvider.requests.contains { $0.rawInput == "zhegeapi" }
        }
        XCTAssertTrue(hasCaretJumpRequest)
        let afterJumpRequests = await aiProvider.requests
        let afterJumpRequest = try XCTUnwrap(afterJumpRequests.last { $0.rawInput == "zhegeapi" })
        XCTAssertNil(afterJumpRequest.precedingContext)
        XCTAssertTrue(afterJumpRequest.lexicalContext?.markdown.contains("火山方舟") == true)
        XCTAssertFalse(afterJumpRequest.lexicalContext?.markdown.contains("火山方\n") == true)

        // Cancel composition, commit again, select range (length > 0), and press Backspace.
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53), client: client))
        client.selectedRangeValue = NSRange(location: (client.simulatedDocumentText as NSString).length, length: 0)
        for character in "huoshan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        let endLocation = client.selectedRangeValue.location
        client.selectedRangeValue = NSRange(location: endLocation - 2, length: 2)
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{7F}", keyCode: 51),
                client: client
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasSelectionDeleteRequest = await waitUntil {
            await aiProvider.requests.filter { $0.rawInput == "zhegeapi" }.count >= 2
        }
        XCTAssertTrue(hasSelectionDeleteRequest)
        let afterSelectionRequests = await aiProvider.requests
        let afterSelectionRequest = try XCTUnwrap(afterSelectionRequests.last { $0.rawInput == "zhegeapi" })
        XCTAssertNil(afterSelectionRequest.precedingContext)
    }
}

private struct ScriptedSegmentedConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    var activeSchemaID = "pinyin_simp"
    let entries: [String: (preedit: String, candidates: [String])]
    private var rawInput = ""

    init(entries: [String: (preedit: String, candidates: [String])]) {
        self.entries = entries
    }

    var snapshot: ConversionEngineSnapshot {
        guard !rawInput.isEmpty else {
            return ConversionEngineSnapshot(engineName: "scripted-native")
        }
        let entry = entries[rawInput]
        let candidateTexts = entry?.candidates ?? [rawInput]
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: entry?.preedit ?? rawInput,
            candidates: candidateTexts.enumerated().map { index, text in
                ConversionEngineCandidate(text: text, index: index, source: "scripted-native")
            },
            highlightedIndex: 0,
            pageSize: min(5, candidateTexts.count),
            pageNumber: 0,
            isLastPage: true,
            engineName: "scripted-native"
        )
    }

    mutating func reset() {
        rawInput = ""
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            if InputSymbolTransformer.isSymbolInput(text) {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            rawInput += text
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .space, .commitComposition:
            let commit = snapshot.candidates.first?.text ?? rawInput
            rawInput = ""
            return ConversionEngineResult(handled: !commit.isEmpty, commitText: commit.isEmpty ? nil : commit, snapshot: snapshot)
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        default:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        }
    }
}

private struct PartialSegmentSnapshotConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    var activeSchemaID = "pinyin_simp"
    let fixedRawInput: String
    let fixedPreedit: String
    let fixedCandidates: [String]
    private var active = false

    init(rawInput: String, preedit: String, candidates: [String]) {
        self.fixedRawInput = rawInput
        self.fixedPreedit = preedit
        self.fixedCandidates = candidates
    }

    var snapshot: ConversionEngineSnapshot {
        guard active else {
            return ConversionEngineSnapshot(engineName: "partial-native")
        }
        return ConversionEngineSnapshot(
            rawInput: fixedRawInput,
            preedit: fixedPreedit,
            candidates: fixedCandidates.enumerated().map { index, text in
                ConversionEngineCandidate(text: text, index: index, source: "partial-native")
            },
            highlightedIndex: 0,
            pageSize: fixedCandidates.count,
            pageNumber: 0,
            isLastPage: true,
            engineName: "partial-native"
        )
    }

    mutating func reset() {
        active = false
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text:
            active = true
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        default:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        }
    }
}

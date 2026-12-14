import CoreGraphics
import XCTest
import KnowTypeAI
import KnowTypeCore
@testable import KnowTypeInputMethod

final class InputCandidatePanelPublicationRuntimeTests: XCTestCase {
    func testPublishVisiblePanelPreservesLayoutPlacementAIAndPreedit() {
        let host = RecordingCandidatePanelHost()
        let runtime = InputCandidatePanelPublicationRuntime(
            host: host,
            taskSupervisor: InputTaskSupervisor()
        )

        let result = runtime.publishImmediately(
            snapshot: snapshot(rawInput: "ni", suggestion: suggestion()),
            request: {
                request(
                    rawInput: "ni",
                    suggestion: suggestion(),
                    anchorResult: CandidateAnchorResult(
                        rect: CGRect(x: 40, y: 500, width: 0, height: 18),
                        source: .firstRectMarkedEnd,
                        isFresh: true
                    ),
                    placementPreference: .preferVisualAbove,
                    preeditDisplayText: "ni",
                    aiRecommendation: .pending(requestID: UUID()),
                    savedPageSize: 9,
                    effectivePageSize: 6,
                    layoutMode: .verticalPreferred
                )
            },
            locale: .zhCN
        )

        let state = result.state.windowState
        XCTAssertTrue(result.isVisible)
        XCTAssertEqual(result.visibilityReason, .compositionActive)
        XCTAssertEqual(state.anchorRect, CGRect(x: 40, y: 500, width: 0, height: 18))
        XCTAssertEqual(state.anchorSource, .firstRectMarkedEnd)
        XCTAssertEqual(state.paging.pageSize, 6)
        XCTAssertEqual(state.layoutMode, .verticalPreferred)
        XCTAssertEqual(state.placementPreference, .preferVisualAbove)
        XCTAssertEqual(state.viewModel.preeditDisplayText, "ni")
        XCTAssertEqual(state.viewModel.aiRecommendation.displayText, "AI 推荐中...")
        XCTAssertEqual(host.panelStates.last, result.state)
        XCTAssertEqual(host.candidatePanelFrames.last?.presentationGeneration, 1)
        XCTAssertEqual(host.candidatePanelFrames.last?.visibilityReason, .compositionActive)
        XCTAssertEqual(host.hideCount, 0)
    }

    func testEmptyRawHidesAndReportsRawEmpty() {
        let host = RecordingCandidatePanelHost()
        let supervisor = InputTaskSupervisor()
        let runtime = InputCandidatePanelPublicationRuntime(host: host, taskSupervisor: supervisor)

        let result = runtime.publishImmediately(
            snapshot: snapshot(rawInput: "", suggestion: nil),
            request: { request(rawInput: "", suggestion: nil) },
            locale: .zhCN
        )

        XCTAssertFalse(result.isVisible)
        XCTAssertTrue(result.didHide)
        XCTAssertEqual(result.visibilityReason, .rawEmpty)
        XCTAssertEqual(result.state, CandidatePanelState())
        XCTAssertEqual(host.hideCount, 1)
        XCTAssertEqual(host.candidatePanelFrames.last?.presentationGeneration, 1)
        XCTAssertEqual(host.candidatePanelFrames.last?.visibilityReason, .rawEmpty)
        XCTAssertEqual(supervisor.cancellationCount(for: .panelRender), 0)
    }

    func testStaleSuggestionHidesAndReportsStaleUpdate() {
        let host = RecordingCandidatePanelHost()
        let runtime = InputCandidatePanelPublicationRuntime(
            host: host,
            taskSupervisor: InputTaskSupervisor()
        )

        let result = runtime.publishImmediately(
            snapshot: snapshot(
                rawInput: "ni",
                suggestion: suggestion(),
                lastSuggestionRawInput: "n"
            ),
            request: { request(rawInput: "ni", suggestion: suggestion()) },
            locale: .zhCN
        )

        XCTAssertFalse(result.isVisible)
        XCTAssertTrue(result.didHide)
        XCTAssertEqual(result.visibilityReason, .staleUpdate)
        XCTAssertEqual(host.hideCount, 1)
    }

    func testAnchorNonePublishesUndisplayablePanelWithoutResetHidePath() {
        let host = RecordingCandidatePanelHost()
        let runtime = InputCandidatePanelPublicationRuntime(
            host: host,
            taskSupervisor: InputTaskSupervisor()
        )

        let result = runtime.publishImmediately(
            snapshot: snapshot(rawInput: "ni", suggestion: suggestion()),
            request: {
                request(
                    rawInput: "ni",
                    suggestion: suggestion(),
                    anchorResult: .none
                )
            },
            locale: .zhCN
        )

        XCTAssertFalse(result.isVisible)
        XCTAssertFalse(result.didHide)
        XCTAssertEqual(result.visibilityReason, .layoutImpossible)
        XCTAssertEqual(result.state.windowState.viewModel.rawInput, "ni")
        XCTAssertEqual(result.state.windowState.viewModel.prefixCandidates.count, 2)
        XCTAssertEqual(host.panelStates.last, result.state)
        XCTAssertEqual(host.hideCount, 1)
    }

    @MainActor
    func testAsyncPublishAppliesOnlyLatestMatchingSnapshot() async {
        let host = RecordingCandidatePanelHost()
        let runtime = InputCandidatePanelPublicationRuntime(
            host: host,
            taskSupervisor: InputTaskSupervisor()
        )
        let current = TestBox(snapshot(rawInput: "n", suggestion: nil, rawRevision: 1))
        var appliedResults: [InputCandidatePanelPublicationResult] = []
        let applied = expectation(description: "latest panel publication applies")

        _ = runtime.publish(
            snapshot: current.value,
            enablesAsyncRefresh: true,
            request: {
                request(rawInput: "n", suggestion: nil)
            },
            currentSnapshot: {
                current.value
            },
            locale: .zhCN,
            onPublication: { result in
                appliedResults.append(result)
            }
        )
        current.value = snapshot(rawInput: "ni", suggestion: suggestion(), rawRevision: 2)
        _ = runtime.publish(
            snapshot: current.value,
            enablesAsyncRefresh: true,
            request: {
                request(rawInput: "ni", suggestion: suggestion())
            },
            currentSnapshot: {
                current.value
            },
            locale: .zhCN,
            onPublication: { result in
                appliedResults.append(result)
                applied.fulfill()
            }
        )

        await fulfillment(of: [applied], timeout: 1.0)

        XCTAssertEqual(appliedResults.count, 1)
        XCTAssertEqual(appliedResults.last?.state.windowState.viewModel.rawInput, "ni")
        XCTAssertEqual(host.panelStates.count, 1)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.rawInput, "ni")
        XCTAssertEqual(host.candidatePanelFrames.map(\.presentationGeneration), [2])
    }

    func testHideCancelsPendingPublicationAndDelayedReanchor() async {
        let host = RecordingCandidatePanelHost()
        let supervisor = InputTaskSupervisor()
        let runtime = InputCandidatePanelPublicationRuntime(host: host, taskSupervisor: supervisor)
        let reanchorCount = TestCounter()

        _ = runtime.publish(
            snapshot: snapshot(rawInput: "n", suggestion: nil, rawRevision: 1),
            enablesAsyncRefresh: true,
            request: {
                request(rawInput: "n", suggestion: nil)
            },
            currentSnapshot: {
                snapshot(rawInput: "n", suggestion: nil, rawRevision: 1)
            },
            locale: .zhCN,
            onPublication: { _ in }
        )
        runtime.scheduleDelayedReanchor(
            rawInput: "n",
            compositionID: 1,
            currentSnapshot: {
                InputCandidatePanelReanchorSnapshot(
                    rawInput: "n",
                    compositionID: 1,
                    hasActiveComposition: true
                )
            },
            publish: {
                reanchorCount.increment()
            }
        )

        let result = runtime.hide(reason: .escape, compositionID: 1, rawRevision: 1, rawLength: 1, locale: .zhCN)
        host.runScheduledOperations()
        await Task.yield()

        XCTAssertFalse(result.isVisible)
        XCTAssertTrue(result.didHide)
        XCTAssertEqual(host.hideCount, 1)
        XCTAssertEqual(host.panelStates.count, 0)
        XCTAssertFalse(host.candidatePanelFrames.last?.isVisible ?? true)
        XCTAssertEqual(host.candidatePanelFrames.last?.visibilityReason, .escape)
        XCTAssertEqual(reanchorCount.value, 0)
        XCTAssertGreaterThanOrEqual(supervisor.cancellationCount(for: .panelRender), 1)
    }

    func testPublishAndHideFramesUseMonotonicPresentationGenerations() {
        let host = RecordingCandidatePanelHost()
        let runtime = InputCandidatePanelPublicationRuntime(
            host: host,
            taskSupervisor: InputTaskSupervisor()
        )

        _ = runtime.publishImmediately(
            snapshot: snapshot(rawInput: "d", suggestion: suggestion()),
            request: {
                request(rawInput: "d", suggestion: suggestion())
            },
            locale: .zhCN
        )
        _ = runtime.hide(reason: .compositionEnded, compositionID: 1, rawRevision: 2, rawLength: 0, locale: .zhCN)

        XCTAssertEqual(host.candidatePanelFrames.map(\.presentationGeneration), [1, 2])
        XCTAssertEqual(host.candidatePanelFrames.map(\.isVisible), [true, false])
    }

    func testApplyCurrentFrameUsesCurrentGenerationAfterHide() {
        let host = RecordingCandidatePanelHost()
        let runtime = InputCandidatePanelPublicationRuntime(
            host: host,
            taskSupervisor: InputTaskSupervisor()
        )

        _ = runtime.publishImmediately(
            snapshot: snapshot(rawInput: "d", suggestion: suggestion()),
            request: {
                request(rawInput: "d", suggestion: suggestion())
            },
            locale: .zhCN
        )
        _ = runtime.hide(reason: .compositionEnded, compositionID: 1, rawRevision: 2, rawLength: 0, locale: .zhCN)
        runtime.applyCurrentFrame(
            reason: .compositionEnded,
            compositionID: 1,
            rawRevision: 2,
            rawLength: 0,
            locale: .zhCN
        )

        XCTAssertEqual(host.candidatePanelFrames.map(\.presentationGeneration), [1, 2, 2])
        XCTAssertEqual(host.candidatePanelFrames.map(\.isVisible), [true, false, false])
    }

    func testDelayedReanchorPublishesOnlyForMatchingActiveComposition() {
        let host = RecordingCandidatePanelHost()
        let runtime = InputCandidatePanelPublicationRuntime(
            host: host,
            taskSupervisor: InputTaskSupervisor()
        )
        let current = TestBox(InputCandidatePanelReanchorSnapshot(
            rawInput: "n",
            compositionID: 1,
            hasActiveComposition: true
        ))
        let publishCount = TestCounter()

        runtime.scheduleDelayedReanchor(
            rawInput: "n",
            compositionID: 1,
            currentSnapshot: { current.value },
            publish: { publishCount.increment() }
        )
        current.value = InputCandidatePanelReanchorSnapshot(
            rawInput: "ni",
            compositionID: 1,
            hasActiveComposition: true
        )
        runtime.scheduleDelayedReanchor(
            rawInput: "ni",
            compositionID: 1,
            currentSnapshot: { current.value },
            publish: { publishCount.increment() }
        )
        host.runScheduledOperations()

        XCTAssertEqual(publishCount.value, 1)
    }

    func testSelectionHelpersUseVisibleRowsAndPaging() {
        let host = RecordingCandidatePanelHost()
        let runtime = InputCandidatePanelPublicationRuntime(
            host: host,
            taskSupervisor: InputTaskSupervisor()
        )
        _ = runtime.publishImmediately(
            snapshot: snapshot(rawInput: "candidate", suggestion: multiPageSuggestion(count: 12)),
            request: {
                request(
                    rawInput: "candidate",
                    suggestion: multiPageSuggestion(count: 12),
                    effectivePageSize: 6
                )
            },
            locale: .zhCN
        )

        let moved = runtime.moveLocalSelection(.pageDown)
        let selected = runtime.selectVisiblePrefixCandidate(shortcutNumber: 2)
        let invisible = runtime.selectVisibleRow(.prefixCandidate(0))

        XCTAssertEqual(moved?.state.windowState.selection, .prefixCandidate(6))
        XCTAssertEqual(selected?.state.windowState.selection, .prefixCandidate(7))
        XCTAssertNil(invisible)
    }

    @MainActor
    func testLocalSelectionChangePreservesPendingAsyncContentUpdateAndCarriesSelectionForward() async {
        let host = RecordingCandidatePanelHost()
        let supervisor = InputTaskSupervisor()
        let runtime = InputCandidatePanelPublicationRuntime(host: host, taskSupervisor: supervisor)
        let readyAI = AIRecommendationCandidate(
            prefixText: "候选1",
            continuationText: "继续推进",
            displayText: "候选1继续推进",
            confidence: 0.9,
            provider: "test",
            contextVersion: "v1"
        )

        // Start with a visible panel showing a pending AI spinner.
        _ = runtime.publishImmediately(
            snapshot: snapshot(rawInput: "candidate", suggestion: multiPageSuggestion(count: 12), rawRevision: 2),
            request: {
                request(
                    rawInput: "candidate",
                    suggestion: multiPageSuggestion(count: 12),
                    aiRecommendation: .pending(requestID: UUID()),
                    effectivePageSize: 6
                )
            },
            locale: .zhCN
        )

        // Schedule an async publish delivering AI .ready content whose request defaulted to prefixCandidate(0).
        let applied = expectation(description: "pending async AI content publication still applies")
        var publishedResult: InputCandidatePanelPublicationResult?
        _ = runtime.publish(
            snapshot: snapshot(rawInput: "candidate", suggestion: multiPageSuggestion(count: 12), rawRevision: 2),
            enablesAsyncRefresh: true,
            request: {
                request(
                    rawInput: "candidate",
                    suggestion: multiPageSuggestion(count: 12),
                    aiRecommendation: .ready(readyAI),
                    effectivePageSize: 6,
                    preferredSelection: .prefixCandidate(0)
                )
            },
            currentSnapshot: {
                snapshot(rawInput: "candidate", suggestion: multiPageSuggestion(count: 12), rawRevision: 2)
            },
            locale: .zhCN,
            onPublication: { result in
                publishedResult = result
                applied.fulfill()
            }
        )

        // Before the async task resumes, user moves selection locally and replays current frame.
        let moved = runtime.moveLocalSelection(.down)
        XCTAssertEqual(moved?.state.windowState.selection, .prefixCandidate(1))
        runtime.applyCurrentFrame(
            reason: .compositionActive,
            compositionID: 1,
            rawRevision: 2,
            rawLength: 9,
            locale: .zhCN
        )

        await fulfillment(of: [applied], timeout: 1.0)

        XCTAssertEqual(publishedResult?.state.windowState.viewModel.aiRecommendation, .ready(readyAI))
        XCTAssertEqual(publishedResult?.selection, .prefixCandidate(1))
        XCTAssertEqual(runtime.state.windowState.viewModel.aiRecommendation, .ready(readyAI))
        XCTAssertEqual(runtime.state.windowState.selection, .prefixCandidate(1))
    }

    @MainActor
    func testHoverOnAlreadySelectedRowDoesNotDropPendingReadyAIUpdate() async {
        let host = RecordingCandidatePanelHost()
        let runtime = InputCandidatePanelPublicationRuntime(host: host, taskSupervisor: InputTaskSupervisor())
        let readyAI = AIRecommendationCandidate(
            prefixText: "候选1",
            continuationText: "继续推进",
            displayText: "候选1继续推进",
            confidence: 0.9,
            provider: "test",
            contextVersion: "v1"
        )

        _ = runtime.publishImmediately(
            snapshot: snapshot(rawInput: "candidate", suggestion: multiPageSuggestion(count: 6), rawRevision: 1),
            request: {
                request(
                    rawInput: "candidate",
                    suggestion: multiPageSuggestion(count: 6),
                    aiRecommendation: .pending(requestID: UUID()),
                    effectivePageSize: 6
                )
            },
            locale: .zhCN
        )

        let applied = expectation(description: "ready AI publication applies after same-row hover")
        _ = runtime.publish(
            snapshot: snapshot(rawInput: "candidate", suggestion: multiPageSuggestion(count: 6), rawRevision: 1),
            enablesAsyncRefresh: true,
            request: {
                request(
                    rawInput: "candidate",
                    suggestion: multiPageSuggestion(count: 6),
                    aiRecommendation: .ready(readyAI),
                    effectivePageSize: 6,
                    preferredSelection: .prefixCandidate(0)
                )
            },
            currentSnapshot: {
                snapshot(rawInput: "candidate", suggestion: multiPageSuggestion(count: 6), rawRevision: 1)
            },
            locale: .zhCN,
            onPublication: { _ in
                applied.fulfill()
            }
        )

        // Hover the already-highlighted candidate (index 0) and replay the current frame.
        XCTAssertNotNil(runtime.selectVisibleRow(.prefixCandidate(0)))
        runtime.applyCurrentFrame(
            reason: .compositionActive,
            compositionID: 1,
            rawRevision: 1,
            rawLength: 9,
            locale: .zhCN
        )

        await fulfillment(of: [applied], timeout: 1.0)

        XCTAssertEqual(runtime.state.windowState.viewModel.aiRecommendation, .ready(readyAI))
        XCTAssertEqual(runtime.state.windowState.selection, .prefixCandidate(0))
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.aiRecommendation, .ready(readyAI))
    }

    @MainActor
    func testClearModeStatusTextSuppressesRestoredStatusAndCancelsWhenNoRowsRemain() async {
        let host = RecordingCandidatePanelHost()
        let runtime = InputCandidatePanelPublicationRuntime(host: host, taskSupervisor: InputTaskSupervisor())
        let readyAI = AIRecommendationCandidate(
            prefixText: "候选1",
            continuationText: "继续推进",
            displayText: "候选1继续推进",
            confidence: 0.9,
            provider: "test",
            contextVersion: "v1"
        )

        // Active composition with mode status: clearing mode status keeps pending AI update without reviving modeStatusText.
        _ = runtime.publishImmediately(
            snapshot: snapshot(rawInput: "candidate", suggestion: multiPageSuggestion(count: 4), rawRevision: 1),
            request: {
                var req = request(
                    rawInput: "candidate",
                    suggestion: multiPageSuggestion(count: 4),
                    aiRecommendation: .pending(requestID: UUID()),
                    effectivePageSize: 6
                )
                req.modeStatusText = "中 · 中文标点 · 半角"
                return req
            },
            locale: .zhCN
        )

        let applied = expectation(description: "AI content updates with modeStatusText kept cleared")
        _ = runtime.publish(
            snapshot: snapshot(rawInput: "candidate", suggestion: multiPageSuggestion(count: 4), rawRevision: 1),
            enablesAsyncRefresh: true,
            request: {
                var req = request(
                    rawInput: "candidate",
                    suggestion: multiPageSuggestion(count: 4),
                    aiRecommendation: .ready(readyAI),
                    effectivePageSize: 6
                )
                req.modeStatusText = "中 · 中文标点 · 半角"
                return req
            },
            currentSnapshot: {
                snapshot(rawInput: "candidate", suggestion: multiPageSuggestion(count: 4), rawRevision: 1)
            },
            locale: .zhCN,
            onPublication: { _ in
                applied.fulfill()
            }
        )

        XCTAssertTrue(runtime.clearModeStatusText())
        await fulfillment(of: [applied], timeout: 1.0)
        XCTAssertNil(runtime.state.windowState.viewModel.modeStatusText)
        XCTAssertEqual(runtime.state.windowState.viewModel.aiRecommendation, .ready(readyAI))

        // Mode-status-only overlay: clearing hides the panel and cancels any pending async publish.
        let overlayHost = RecordingCandidatePanelHost()
        let overlaySupervisor = InputTaskSupervisor()
        let overlayRuntime = InputCandidatePanelPublicationRuntime(host: overlayHost, taskSupervisor: overlaySupervisor)
        _ = overlayRuntime.publishOverlay(
            request: InputCandidatePanelOverlayRequest(
                rawInput: "",
                compositionID: 2,
                rawRevision: 1,
                anchorResult: CandidateAnchorResult(
                    rect: CGRect(x: 20, y: 400, width: 0, height: 18),
                    source: .firstRectMarkedEnd,
                    isFresh: true
                ),
                placementPreference: .automatic,
                preeditDisplayText: nil,
                modeStatusText: "英 · 英文标点 · 半角",
                symbolCandidates: [],
                pageSize: 6,
                layoutMode: .adaptive,
                preferredSelection: nil
            ),
            locale: .zhCN
        )
        var revivedByAsyncPublish = false
        _ = overlayRuntime.publish(
            snapshot: snapshot(rawInput: "x", suggestion: nil, rawRevision: 1),
            enablesAsyncRefresh: true,
            request: {
                request(rawInput: "x", suggestion: nil)
            },
            currentSnapshot: {
                snapshot(rawInput: "x", suggestion: nil, rawRevision: 1)
            },
            locale: .zhCN,
            onPublication: { _ in
                revivedByAsyncPublish = true
            }
        )

        XCTAssertTrue(overlayRuntime.clearModeStatusText())
        XCTAssertFalse(overlayRuntime.state.windowState.isVisible)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(revivedByAsyncPublish)
        XCTAssertGreaterThanOrEqual(overlaySupervisor.cancellationCount(for: .panelRender), 1)
    }
}

private func snapshot(
    rawInput: String,
    suggestion: SuggestionResponse?,
    rawRevision: Int = 1,
    lastSuggestionRawInput: String? = nil,
    nativeIsActive: Bool = false,
    nativeHasActiveInput: Bool = false
) -> InputCandidatePanelPublicationSnapshot {
    InputCandidatePanelPublicationSnapshot(
        rawInput: rawInput,
        compositionID: 1,
        rawRevision: rawRevision,
        suggestion: suggestion,
        lastSuggestionRawInput: lastSuggestionRawInput ?? (suggestion == nil ? nil : rawInput),
        nativeIsActive: nativeIsActive,
        nativeHasActiveInput: nativeHasActiveInput
    )
}

private func request(
    rawInput: String,
    suggestion: SuggestionResponse?,
    anchorResult: CandidateAnchorResult = CandidateAnchorResult(
        rect: CGRect(x: 20, y: 400, width: 0, height: 18),
        source: .firstRectMarkedEnd,
        isFresh: true
    ),
    placementPreference: CandidatePanelPlacementPreference = .automatic,
    preeditDisplayText: String? = nil,
    aiRecommendation: AIRecommendationState = .idle,
    savedPageSize: Int = CandidatePanelPagingState.defaultPageSize,
    effectivePageSize: Int = CandidatePanelPagingState.defaultPageSize,
    layoutMode: CandidatePanelLayoutMode = .adaptive,
    preferredSelection: CandidatePanelSelection? = nil
) -> InputCandidatePanelPublicationRequest {
    InputCandidatePanelPublicationRequest(
        snapshot: snapshot(rawInput: rawInput, suggestion: suggestion),
        anchorResult: anchorResult,
        placementPreference: placementPreference,
        preeditDisplayText: preeditDisplayText,
        aiRecommendation: aiRecommendation,
        savedPageSize: savedPageSize,
        effectivePageSize: effectivePageSize,
        layoutMode: layoutMode,
        preferredSelection: preferredSelection
    )
}

private func suggestion() -> SuggestionResponse {
    SuggestionResponse(
        prefixCandidates: [
            CorrectionCandidate(
                text: "你",
                source: "local",
                confidence: 1.0,
                correctionLevel: .contextual
            ),
            CorrectionCandidate(
                text: "呢",
                source: "local",
                confidence: 0.8,
                correctionLevel: .contextual
            )
        ],
        lockedPrefix: LockedPrefix(text: "你", rawInput: "ni", candidateID: "local"),
        continuationCandidates: [
            ContinuationCandidate(
                text: "好",
                lengthLevel: .medium,
                confidence: 0.9,
                provider: "test"
            )
        ],
        latencyMs: 1
    )
}

private func multiPageSuggestion(count: Int) -> SuggestionResponse {
    SuggestionResponse(
        prefixCandidates: (0..<count).map { index in
            CorrectionCandidate(
                text: "候选\(index + 1)",
                source: "local",
                confidence: 1.0,
                correctionLevel: .contextual
            )
        },
        lockedPrefix: nil,
        continuationCandidates: [],
        latencyMs: 1
    )
}

private final class RecordingCandidatePanelHost: InputControllerHost {
    var currentClient: InputControllerClient?
    private(set) var panelStates: [CandidatePanelState] = []
    private(set) var candidatePanelFrames: [CandidatePanelFrame] = []
    private(set) var hideCount = 0
    private var scheduledOperations: [@Sendable () -> Void] = []
    private var postInsertVerificationOperations: [@Sendable () -> Void] = []

    func updateComposition() {}

    func applyCandidatePanelFrame(_ frame: CandidatePanelFrame, locale _: KnowTypeLocale) {
        candidatePanelFrames.append(frame)
        if frame.isVisible || frame.visibilityReason == .layoutImpossible {
            panelStates.append(frame.panelModel)
        }
        if !frame.isVisible {
            hideCount += 1
        }
    }

    func scheduleDelayedReanchor(_ operation: @escaping @Sendable () -> Void) {
        scheduledOperations.append(operation)
    }

    func schedulePostInsertCaretVerification(_ operation: @escaping @Sendable () -> Void) {
        postInsertVerificationOperations.append(operation)
    }

    func runScheduledOperations() {
        let operations = scheduledOperations
        scheduledOperations.removeAll()
        operations.forEach { $0() }
    }
}

private final class TestBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: Value

    init(_ value: Value) {
        self.storedValue = value
    }

    var value: Value {
        get {
            lock.lock()
            let value = storedValue
            lock.unlock()
            return value
        }
        set {
            lock.lock()
            storedValue = newValue
            lock.unlock()
        }
    }
}

private final class TestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        let value = count
        lock.unlock()
        return value
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

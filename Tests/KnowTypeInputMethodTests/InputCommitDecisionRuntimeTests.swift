import XCTest
import KnowTypeAI
import KnowTypeCore
@testable import KnowTypeInputMethod

final class InputCommitDecisionRuntimeTests: XCTestCase {
    private let runtime = InputCommitDecisionRuntime()

    func testIdleSpaceUsesDirectPassthroughPlan() {
        let context = makeContext(action: .space, rawInput: "", hasActiveTextComposition: false)

        XCTAssertEqual(runtime.commitPlan(context: context), .directPassthroughSpace)
    }

    func testCommitRawWithoutCompositionFinishesEmptyLifecycle() {
        let context = makeContext(action: .commitRaw, rawInput: "", hasActiveTextComposition: false)

        XCTAssertEqual(runtime.commitPlan(context: context), .finishEmptyRawCommit)
    }

    func testTabReadyAICommitsBeforeContinuationPolicy() {
        let ready = readyAI("AI 续写")
        let context = makeContext(
            action: .tab,
            rawInput: "ni",
            suggestion: suggestion(prefixes: [candidate("你")], continuations: [continuation("继续")]),
            aiRecommendationState: ready
        )

        XCTAssertEqual(runtime.resultPlan(context: context), .result(.commit("AI 续写")))
    }

    func testTabPendingAIFallsThroughToVisibleContinuation() {
        let context = makeContext(
            action: .tab,
            rawInput: "ni",
            suggestion: suggestion(prefixes: [candidate("你")], continuations: [continuation("继续")]),
            aiRecommendationState: .pending(requestID: UUID())
        )

        XCTAssertEqual(runtime.resultPlan(context: context), .result(.commit("你继续")))
    }

    func testTabSuppressesPartialComposition() {
        let context = makeContext(
            action: .tab,
            rawInput: "nishi",
            suggestion: suggestion(
                prefixes: [candidate("你", rawRange: KnowTypeCore.TextRange(start: 0, length: 2))],
                continuations: [continuation("继续")]
            )
        )

        XCTAssertEqual(runtime.resultPlan(context: context), .result(.noAction))
    }

    func testTabWithoutVisibleContinuationIsNoActionWhenAsyncRefreshIsEnabled() {
        let context = makeContext(
            action: .tab,
            rawInput: "ni",
            suggestion: suggestion(prefixes: [candidate("你")], continuations: []),
            enablesAsyncSuggestionRefresh: true
        )

        XCTAssertEqual(runtime.resultPlan(context: context), .result(.noAction))
    }

    func testSpaceSelectedAIRowCommitsReadyRecommendation() {
        let context = makeContext(
            action: .space,
            rawInput: "ni",
            selectedCandidate: InputCandidateSelection(text: "AI 续写", kind: .aiRecommendation),
            aiRecommendationState: readyAI("AI 续写")
        )

        XCTAssertEqual(runtime.resultPlan(context: context), .result(.commit("AI 续写")))
    }

    func testSpaceSelectedContinuationUsesSessionCommitPolicy() {
        let context = makeContext(
            action: .space,
            rawInput: "ni",
            suggestion: suggestion(prefixes: [candidate("你")], continuations: [continuation("继续")]),
            selectedCandidate: InputCandidateSelection(text: "继续", kind: .continuationCandidate(index: 0))
        )

        XCTAssertEqual(runtime.resultPlan(context: context), .result(.commit("你继续")))
    }

    func testSpaceNativeSelectedPrefixWithKnownIndexSelectsBeforeSpace() {
        let selected = InputCandidateSelection(text: "你", kind: .fullCandidate(index: 0), nativeCandidateIndex: 0)
        let context = makeContext(
            action: .space,
            rawInput: "ni",
            selectedCandidate: selected,
            isNativeActive: true,
            selectedCandidateShouldSelectBeforeSpace: true,
            selectedCandidateHasNativeIndex: true
        )

        XCTAssertEqual(runtime.commitPlan(context: context), .selectNativeCandidateBeforeSpace(selected))
    }

    func testSpaceNativeSelectedPrefixWithoutStableIndexFallsBackToProcessNativeSpace() {
        let selected = InputCandidateSelection(text: "你", kind: .fullCandidate(index: 0))
        let context = makeContext(
            action: .space,
            rawInput: "ni",
            suggestion: suggestion(prefixes: [candidate("你")], continuations: []),
            selectedCandidate: selected,
            isNativeActive: true,
            selectedCandidateShouldSelectBeforeSpace: false,
            selectedCandidateHasNativeIndex: false
        )

        XCTAssertEqual(runtime.resultPlan(context: context), .processNativeSpace)
    }

    func testOptionOneOnlyAcceptsReadyAI() {
        let idleContext = makeContext(action: .optionNumber(1), rawInput: "ni", aiRecommendationState: .idle)
        let readyContext = makeContext(
            action: .optionNumber(1),
            rawInput: "ni",
            aiRecommendationState: readyAI("AI 续写")
        )

        XCTAssertEqual(runtime.resultPlan(context: idleContext), .result(.noAction))
        XCTAssertEqual(runtime.resultPlan(context: readyContext), .result(.commit("AI 续写")))
    }

    func testNumberSelectionPlansRawAIAndNativeRows() {
        let raw = InputCandidateSelection(text: "ni", kind: .rawInput)
        let ai = InputCandidateSelection(text: "AI 续写", kind: .aiRecommendation)
        let native = InputCandidateSelection(text: "你", kind: .fullCandidate(index: 0), nativeCandidateIndex: 0)
        let context = makeContext(
            action: .space,
            rawInput: "ni",
            aiRecommendationState: readyAI("AI 续写"),
            isNativeActive: true
        )

        XCTAssertEqual(runtime.numberSelectionPlan(selection: raw, context: context), .result(.commit("ni")))
        XCTAssertEqual(runtime.numberSelectionPlan(selection: ai, context: context), .result(.commit("AI 续写")))
        XCTAssertEqual(runtime.numberSelectionPlan(selection: native, context: context), .selectNativeCandidateForCommit(native))
    }

    func testPrefixLearningDecisionSkipsAIAndUsesPrefixOrContinuationSource() {
        let suggestion = suggestion(prefixes: [candidate("你"), candidate("泥")], continuations: [continuation("继续")])

        XCTAssertTrue(runtime.shouldSkipPrefixLearning(action: .tab, aiRecommendationState: readyAI("AI 续写")))
        XCTAssertNil(
            runtime.selectedPrefixTextForLearning(
                selectedCandidate: InputCandidateSelection(text: "AI 续写", kind: .aiRecommendation),
                panelSelection: nil,
                suggestion: suggestion
            )
        )
        XCTAssertEqual(
            runtime.selectedPrefixTextForLearning(
                selectedCandidate: InputCandidateSelection(text: "泥", kind: .prefixCandidate(index: 1)),
                panelSelection: nil,
                suggestion: suggestion
            ),
            "泥"
        )
        XCTAssertEqual(
            runtime.selectedPrefixTextForLearning(
                selectedCandidate: InputCandidateSelection(text: "继续", kind: .continuationCandidate(index: 0)),
                panelSelection: nil,
                suggestion: suggestion
            ),
            "你"
        )
    }

    func testRimeHotPathSpaceUsesProcessNativeSpaceWhenNoNonNativeRowIsSelected() {
        let selected = InputCandidateSelection(text: "你", kind: .fullCandidate(index: 0), nativeCandidateIndex: 0)
        let context = makeContext(
            action: .space,
            rawInput: "ni",
            suggestion: suggestion(prefixes: [candidate("你")], continuations: []),
            selectedCandidate: selected,
            isNativeActive: true,
            selectedCandidateShouldSelectBeforeSpace: false,
            selectedCandidateHasNativeIndex: true
        )

        XCTAssertEqual(runtime.commitPlan(context: context), .processNativeSpace)
        XCTAssertEqual(runtime.resultPlan(context: context), .processNativeSpace)
    }

    func testSpaceRoutesToProcessNativeSpaceWhileNativePrewarmIsPendingEvenWhenRawRowIsSelected() {
        let autoSelectedRaw = InputCandidateSelection(text: "ni", kind: .rawInput)
        let context = makeContext(
            action: .space,
            rawInput: "ni",
            suggestion: nil,
            selectedCandidate: autoSelectedRaw,
            isNativeActive: false,
            canPreemptPendingNativePrewarm: true
        )

        XCTAssertEqual(runtime.commitPlan(context: context), .processNativeSpace)
        XCTAssertEqual(runtime.resultPlan(context: context), .processNativeSpace)
    }

    func testCommitRawCommitsRawInputOnRimeHotPath() {
        let hotPathContext = makeContext(action: .commitRaw, rawInput: "nishi", isNativeActive: true)
        XCTAssertEqual(runtime.commitPlan(context: hotPathContext), .resolve(.result(.commit("nishi"))))
    }

    private func makeContext(
        action: InputAction,
        rawInput: String,
        suggestion: SuggestionResponse? = nil,
        selectedCandidate: InputCandidateSelection? = nil,
        panelSelection: CandidatePanelSelection? = nil,
        panelIsVisible: Bool = true,
        aiRecommendationState: AIRecommendationState = .idle,
        hasActiveTextComposition: Bool? = nil,
        enablesAsyncSuggestionRefresh: Bool = true,
        isNativeActive: Bool = false,
        canPreemptPendingNativePrewarm: Bool = false,
        selectedCandidateShouldSelectBeforeSpace: Bool = false,
        selectedCandidateHasNativeIndex: Bool = false
    ) -> InputCommitDecisionContext {
        let suggestionSnapshot = InputSuggestionStateSnapshot(suggestion: suggestion, rawInput: suggestion == nil ? nil : rawInput)
        return InputCommitDecisionContext(
            action: action,
            rawInput: rawInput,
            suggestionSnapshot: suggestionSnapshot,
            commitSuggestionSnapshot: InputSuggestionCommitSnapshot(
                suggestion: suggestion,
                rawInput: suggestion == nil ? nil : rawInput,
                usesPendingFallback: false
            ),
            selectedCandidate: selectedCandidate,
            panelSelection: panelSelection,
            panelIsVisible: panelIsVisible,
            aiRecommendationState: aiRecommendationState,
            hasActiveTextComposition: hasActiveTextComposition ?? !rawInput.isEmpty,
            enablesAsyncSuggestionRefresh: enablesAsyncSuggestionRefresh,
            isNativeActive: isNativeActive,
            canPreemptPendingNativePrewarm: canPreemptPendingNativePrewarm,
            selectedCandidateShouldSelectBeforeSpace: selectedCandidateShouldSelectBeforeSpace,
            selectedCandidateHasNativeIndex: selectedCandidateHasNativeIndex,
            appBundleID: "com.example.Editor",
            locale: .mixed,
            runtimePreferences: .standard
        )
    }

    private func suggestion(
        prefixes: [CorrectionCandidate],
        continuations: [ContinuationCandidate]
    ) -> SuggestionResponse {
        SuggestionResponse(
            prefixCandidates: prefixes,
            lockedPrefix: prefixes.first.map {
                LockedPrefix(text: $0.text, rawInput: "ni", candidateID: $0.source)
            },
            continuationCandidates: continuations,
            latencyMs: 0
        )
    }

    private func candidate(
        _ text: String,
        rawRange: KnowTypeCore.TextRange? = KnowTypeCore.TextRange(start: 0, length: 2),
        source: String = "rime:0"
    ) -> CorrectionCandidate {
        CorrectionCandidate(
            text: text,
            source: source,
            confidence: 1,
            correctionLevel: .contextual,
            rawRange: rawRange
        )
    }

    private func continuation(_ text: String) -> ContinuationCandidate {
        ContinuationCandidate(
            text: text,
            lengthLevel: .medium,
            confidence: 1,
            provider: "test"
        )
    }

    private func readyAI(_ text: String) -> AIRecommendationState {
        .ready(
            AIRecommendationCandidate(
                prefixText: "",
                continuationText: text,
                displayText: text,
                confidence: 1,
                provider: "test",
                contextVersion: "test"
            )
        )
    }
}

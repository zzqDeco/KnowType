import XCTest
import KnowTypeAI
import KnowTypeCore
@testable import KnowTypeInputMethod

final class InputCommitResultPolicyTests: XCTestCase {
    private let readyAI = AIRecommendationState.ready(
        AIRecommendationCandidate(
            prefixText: "我觉得",
            continuationText: "可以继续",
            displayText: "我觉得可以继续",
            confidence: 0.9,
            provider: "test",
            contextVersion: "test"
        )
    )

    func testCommitsInsertAndReset() {
        XCTAssertEqual(
            InputCommitResultPolicy.directive(for: .commit("我觉得这个方案")),
            .insertAndReset("我觉得这个方案")
        )
    }

    func testNoActionDoesNotCommitRawText() {
        XCTAssertEqual(
            InputCommitResultPolicy.directive(for: .noAction),
            .noAction
        )
    }

    func testNoActionConsumesOnlyWhenCompositionIsActive() {
        XCTAssertFalse(InputCommitResultPolicy.shouldConsumeNoAction(hasComposition: false))
        XCTAssertTrue(InputCommitResultPolicy.shouldConsumeNoAction(hasComposition: true))
    }

    func testAIShortcutPolicyCommitsReadyRecommendation() {
        XCTAssertEqual(
            InputCommitResultPolicy.aiShortcutResult(for: .tab, aiRecommendationState: readyAI),
            .commit("我觉得可以继续")
        )
        XCTAssertEqual(
            InputCommitResultPolicy.aiShortcutResult(for: .optionNumber(1), aiRecommendationState: readyAI),
            .commit("我觉得可以继续")
        )
    }

    func testAIShortcutPolicyReservesOptionOneWhenRecommendationIsNotReady() {
        let nonReadyStates: [AIRecommendationState] = [
            .idle,
            .pending(requestID: UUID()),
            .ineligible(reason: "AI 已关闭"),
            .unavailable(reason: "AI 未配置")
        ]

        for state in nonReadyStates {
            XCTAssertEqual(
                InputCommitResultPolicy.aiShortcutResult(for: .optionNumber(1), aiRecommendationState: state),
                .noAction
            )
        }
    }

    func testAIShortcutPolicyConsumesTabOnlyForVisibleNonReadyAIStatus() {
        XCTAssertNil(InputCommitResultPolicy.aiShortcutResult(for: .tab, aiRecommendationState: .idle))
        XCTAssertNil(InputCommitResultPolicy.aiShortcutResult(for: .tab, aiRecommendationState: .pending(requestID: UUID())))
        XCTAssertEqual(
            InputCommitResultPolicy.aiShortcutResult(for: .tab, aiRecommendationState: .ineligible(reason: "AI 已关闭")),
            .noAction
        )
        XCTAssertEqual(
            InputCommitResultPolicy.aiShortcutResult(for: .tab, aiRecommendationState: .unavailable(reason: "AI 未配置")),
            .noAction
        )
    }

    func testAIShortcutPolicyLeavesOtherOptionNumbersForLegacyContinuations() {
        XCTAssertNil(InputCommitResultPolicy.aiShortcutResult(for: .optionNumber(2), aiRecommendationState: readyAI))
    }

    func testSessionCommitPolicyHandlesCandidateSelectionAndRejectsStaleSuggestions() {
        let suggestion = SuggestionResponse(
            prefixCandidates: [
                CorrectionCandidate(text: "我觉得这个方案", source: "rime:0", confidence: 0.95, correctionLevel: .contextual),
                CorrectionCandidate(text: "我觉得这个方法", source: "rime:1", confidence: 0.85, correctionLevel: .contextual)
            ],
            lockedPrefix: LockedPrefix(text: "我觉得这个方案", rawInput: "wojuedezhegefangan", candidateID: "rime:0"),
            continuationCandidates: [
                ContinuationCandidate(text: "还有进一步优化空间", lengthLevel: .medium, confidence: 0.9, provider: "test"),
                ContinuationCandidate(text: "在落地成本上可能偏高", lengthLevel: .medium, confidence: 0.8, provider: "test")
            ],
            latencyMs: 5
        )

        let selectedPrefix = InputSessionCommitPolicy.result(
            for: .tab,
            rawInput: "wojuedezhegefangan",
            suggestion: suggestion,
            suggestionRawInput: "wojuedezhegefangan",
            selectedCandidate: .prefixCandidate(index: 1)
        )
        let selectedContinuation = InputSessionCommitPolicy.result(
            for: .space,
            rawInput: "wojuedezhegefangan",
            suggestion: suggestion,
            suggestionRawInput: "wojuedezhegefangan",
            selectedCandidate: .continuationCandidate(index: 1)
        )
        let staleResult = InputSessionCommitPolicy.result(
            for: .space,
            rawInput: "wojuedezhegefangan",
            suggestion: suggestion,
            suggestionRawInput: "stale"
        )

        XCTAssertEqual(selectedPrefix, .commit("我觉得这个方法"))
        XCTAssertEqual(selectedContinuation, .commit("我觉得这个方案在落地成本上可能偏高"))
        XCTAssertEqual(staleResult, .noAction)

        XCTAssertEqual(
            InputSessionCommitPolicy.resultForCandidateNumber(
                0,
                rawInput: "wojuedezhegefangan",
                suggestion: suggestion,
                suggestionRawInput: "wojuedezhegefangan"
            ),
            .commit("wojuedezhegefangan")
        )
        XCTAssertEqual(
            InputSessionCommitPolicy.resultForCandidateNumber(
                2,
                rawInput: "wojuedezhegefangan",
                suggestion: suggestion,
                suggestionRawInput: "wojuedezhegefangan"
            ),
            .commit("我觉得这个方法")
        )
        XCTAssertNil(
            InputSessionCommitPolicy.resultForCandidateNumber(
                1,
                rawInput: "wojuedezhegefangan",
                suggestion: suggestion,
                suggestionRawInput: "stale"
            )
        )
    }

    func testOptionNumberOnNonFirstPrefixDoesNotCommitPrefixWithoutContinuations() {
        let suggestion = SuggestionResponse(
            prefixCandidates: [
                CorrectionCandidate(text: "你好", source: "rime:0", confidence: 0.95, correctionLevel: .contextual),
                CorrectionCandidate(text: "拟好", source: "rime:1", confidence: 0.85, correctionLevel: .contextual)
            ],
            lockedPrefix: LockedPrefix(text: "你好", rawInput: "nihao", candidateID: "rime:0"),
            continuationCandidates: [],
            latencyMs: 5
        )

        let result = InputSessionCommitPolicy.result(
            for: .optionNumber(2),
            rawInput: "nihao",
            suggestion: suggestion,
            suggestionRawInput: "nihao",
            selectedCandidate: .prefixCandidate(index: 1)
        )
        XCTAssertEqual(result, .noAction)
    }
}

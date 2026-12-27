import KnowTypeCore
@testable import KnowTypeInputMethod
import XCTest

final class InputSuggestionStateRuntimeTests: XCTestCase {
    func testStoreThenCurrentSnapshotReturnsSuggestionAndRawInput() {
        let runtime = InputSuggestionStateRuntime()
        let suggestion = makeSuggestion(rawInput: "ni")

        runtime.store(suggestion: suggestion, rawInput: "ni")

        XCTAssertEqual(
            runtime.currentSnapshot(),
            InputSuggestionStateSnapshot(suggestion: suggestion, rawInput: "ni")
        )
        XCTAssertTrue(runtime.hasCurrentSuggestion(rawInput: "ni"))
    }

    func testRawInputMismatchIsNotCurrentSuggestion() {
        let runtime = InputSuggestionStateRuntime()
        runtime.store(suggestion: makeSuggestion(rawInput: "ni"), rawInput: "ni")

        XCTAssertFalse(runtime.hasCurrentSuggestion(rawInput: "nin"))
    }

    func testClearAndInvalidateDropSuggestionAndRawInput() {
        let runtime = InputSuggestionStateRuntime()
        runtime.store(suggestion: makeSuggestion(rawInput: "ni"), rawInput: "ni")

        runtime.clear()

        XCTAssertEqual(runtime.currentSnapshot(), InputSuggestionStateSnapshot(suggestion: nil, rawInput: nil))

        runtime.store(suggestion: makeSuggestion(rawInput: "wo"), rawInput: "wo")
        runtime.invalidate()

        XCTAssertEqual(runtime.currentSnapshot(), InputSuggestionStateSnapshot(suggestion: nil, rawInput: nil))
    }

    func testCommitSnapshotReturnsStoredSuggestion() {
        let runtime = InputSuggestionStateRuntime()
        let suggestion = makeSuggestion(rawInput: "ni")
        runtime.store(suggestion: suggestion, rawInput: "ni")

        let snapshot = runtime.commitSnapshot(
            action: .tab,
            rawInput: "ni",
            asyncEnabled: true
        )

        XCTAssertEqual(snapshot.suggestion, suggestion)
        XCTAssertEqual(snapshot.rawInput, "ni")
    }

    func testCommitSnapshotForStaleSuggestionReturnsStoredSnapshot() {
        let runtime = InputSuggestionStateRuntime()
        let suggestion = makeSuggestion(rawInput: "ni")
        runtime.store(suggestion: suggestion, rawInput: "ni")

        let snapshot = runtime.commitSnapshot(
            action: .tab,
            rawInput: "nin",
            asyncEnabled: true
        )

        XCTAssertEqual(snapshot.suggestion, suggestion)
        XCTAssertEqual(snapshot.rawInput, "ni")
    }

    private func makeSuggestion(
        rawInput: String,
        latencyMs: Int = 3
    ) -> SuggestionResponse {
        SuggestionResponse(
            prefixCandidates: [
                CorrectionCandidate(
                    text: "你",
                    source: "rime",
                    confidence: 1,
                    correctionLevel: .none,
                    rawRange: TextRange(start: 0, length: rawInput.count)
                )
            ],
            latencyMs: latencyMs
        )
    }
}

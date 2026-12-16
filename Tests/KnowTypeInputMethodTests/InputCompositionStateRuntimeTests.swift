import KnowTypeCore
@testable import KnowTypeInputMethod
import XCTest

final class InputCompositionStateRuntimeTests: XCTestCase {
    func testInitialStateIsEmpty() {
        let snapshot = InputCompositionStateRuntime().currentSnapshot()

        XCTAssertEqual(snapshot.rawInput, "")
        XCTAssertEqual(snapshot.compositionID, 0)
        XCTAssertEqual(snapshot.rawRevision, 0)
        XCTAssertEqual(snapshot.deleteCountBeforeCommit, 0)
        XCTAssertFalse(snapshot.hasActiveTextComposition)
    }

    func testBeginOnlyIncrementsCompositionIDWhenIdle() {
        let runtime = InputCompositionStateRuntime()

        let first = runtime.beginCompositionIfNeeded()
        let second = runtime.beginCompositionIfNeeded()

        XCTAssertTrue(first.didBegin)
        XCTAssertEqual(first.snapshot.compositionID, 1)
        XCTAssertTrue(second.didBegin)
        XCTAssertEqual(second.snapshot.compositionID, 2)

        runtime.appendText("n")
        let active = runtime.beginCompositionIfNeeded()

        XCTAssertFalse(active.didBegin)
        XCTAssertEqual(active.snapshot.compositionID, 2)
    }

    func testAppendUpdatesRawBufferAndRevision() {
        let runtime = InputCompositionStateRuntime()
        runtime.beginCompositionIfNeeded()

        let snapshot = runtime.appendText("n")

        XCTAssertEqual(snapshot.rawInput, "n")
        XCTAssertEqual(snapshot.rawRevision, 1)
        XCTAssertTrue(snapshot.hasActiveTextComposition)
    }

    func testDeleteRawCharacterUpdatesDeleteCountRevisionAndEmptyState() {
        let runtime = InputCompositionStateRuntime()
        runtime.beginCompositionIfNeeded()
        runtime.appendText("n")
        runtime.appendText("i")

        let firstDelete = runtime.deleteBackward()
        let secondDelete = runtime.deleteBackward()

        XCTAssertTrue(firstDelete.didDelete)
        XCTAssertTrue(firstDelete.removedRawCharacter)
        XCTAssertFalse(firstDelete.becameEmpty)
        XCTAssertEqual(firstDelete.snapshot.rawInput, "n")
        XCTAssertEqual(firstDelete.snapshot.rawRevision, 3)
        XCTAssertEqual(firstDelete.snapshot.deleteCountBeforeCommit, 1)

        XCTAssertTrue(secondDelete.becameEmpty)
        XCTAssertEqual(secondDelete.snapshot.rawInput, "")
        XCTAssertEqual(secondDelete.snapshot.rawRevision, 4)
        XCTAssertEqual(secondDelete.snapshot.deleteCountBeforeCommit, 0)
    }

    func testLifecycleCommitTextMatchesPolicy() {
        let runtime = InputCompositionStateRuntime()
        runtime.beginCompositionIfNeeded()
        runtime.appendText("n")
        runtime.appendText("i")

        XCTAssertNil(runtime.lifecycleCommitText(policy: .none))
        XCTAssertEqual(runtime.lifecycleCommitText(policy: .commitRawIfNeeded), "ni")
    }

    func testResetAfterLifecycleClearsStateAndAdvancesRevisionWithoutChangingCompositionID() {
        let runtime = InputCompositionStateRuntime()
        runtime.beginCompositionIfNeeded()
        runtime.appendText("n")
        runtime.deleteBackward()
        let before = runtime.currentSnapshot()

        let after = runtime.resetAfterLifecycleFinish()

        XCTAssertEqual(after.rawInput, "")
        XCTAssertEqual(after.deleteCountBeforeCommit, 0)
        XCTAssertEqual(after.rawRevision, before.rawRevision + 1)
        XCTAssertEqual(after.compositionID, before.compositionID)
    }

    func testNativeSnapshotRawSyncOnlyUpdatesWhenRawInputChanges() {
        let runtime = InputCompositionStateRuntime()
        runtime.beginCompositionIfNeeded()
        runtime.appendText("n")
        let before = runtime.currentSnapshot()

        XCTAssertFalse(runtime.syncRawInputFromNativeSnapshot(snapshot(rawInput: "n")))
        XCTAssertEqual(runtime.currentSnapshot(), before)

        XCTAssertTrue(runtime.syncRawInputFromNativeSnapshot(snapshot(rawInput: "ni")))
        let after = runtime.currentSnapshot()
        XCTAssertEqual(after.rawInput, "ni")
        XCTAssertEqual(after.rawRevision, before.rawRevision + 1)
    }

    private func snapshot(rawInput: String) -> ConversionEngineSnapshot {
        ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: [],
            highlightedIndex: 0,
            pageSize: 0,
            pageNumber: 0,
            isLastPage: true,
            engineName: "test"
        )
    }
}

import KnowTypeAI
@testable import KnowTypeInputMethod
import XCTest

final class InputLexicalCommitRuntimeTests: XCTestCase {
    func testCommitWhitespaceDoesNotRecordEventOrRefresh() {
        let profileManager = RecordingLexicalProfileManager()
        let runtime = makeRuntime(profileManager: profileManager)

        let event = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: " \n\t ",
                schemaID: "luna_pinyin",
                compositionID: 7
            )
        )

        XCTAssertNil(event)
        XCTAssertTrue(profileManager.scheduledRefreshes.isEmpty)
    }

    func testCommitRecordsEventAndCapsRecentCommitBuffer() {
        let profileManager = RecordingLexicalProfileManager()
        let runtime = makeRuntime(
            profileManager: profileManager,
            maxRecentCommits: 2
        )

        _ = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: " 第一 ",
                schemaID: "luna_pinyin",
                compositionID: 1
            )
        )
        _ = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: "第二",
                schemaID: "luna_pinyin",
                compositionID: 2
            )
        )
        let event = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: "第三",
                schemaID: "luna_pinyin",
                compositionID: 3
            )
        )

        XCTAssertEqual(
            event,
            .compositionCommitted(text: "第三", schemaID: "luna_pinyin", compositionID: 3)
        )
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.reason, "commit")
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.schemaID, "luna_pinyin")
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.recentCommits, ["第二", "第三"])
    }

    func testSelectionRecordsEventAndSchedulesRefreshWithSelectionHistory() {
        let profileManager = RecordingLexicalProfileManager()
        let runtime = makeRuntime(profileManager: profileManager)

        let event = runtime.recordSelection(
            context: InputLexicalSelectionContext(
                text: " 方法 ",
                rawInput: "fang fa",
                appBundleID: "com.example.Editor",
                schemaID: "luna_pinyin",
                compositionID: 42
            )
        )

        XCTAssertEqual(
            event,
            .candidateSelected(text: "方法", schemaID: "luna_pinyin", compositionID: 42)
        )
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.reason, "selection")
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.selectionHistory, ["方法"])
    }

    func testProtectedSelectionOrRawInputSkipsEventAndRefresh() {
        let profileManager = RecordingLexicalProfileManager()
        let runtime = makeRuntime(profileManager: profileManager)

        XCTAssertNil(
            runtime.recordSelection(
                context: InputLexicalSelectionContext(
                    text: "https://example.com",
                    rawInput: "wang zhan",
                    appBundleID: "com.example.Editor",
                    schemaID: "luna_pinyin",
                    compositionID: 1
                )
            )
        )
        XCTAssertNil(
            runtime.recordSelection(
                context: InputLexicalSelectionContext(
                    text: "候选",
                    rawInput: "git status",
                    appBundleID: "com.example.Editor",
                    schemaID: "luna_pinyin",
                    compositionID: 2
                )
            )
        )

        XCTAssertTrue(profileManager.scheduledRefreshes.isEmpty)
    }

    func testLexicalContextSnapshotUsesRecentCommitsAndSelectionHistory() {
        let profileManager = RecordingLexicalProfileManager()
        let runtime = makeRuntime(profileManager: profileManager)

        _ = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: "你好",
                schemaID: "luna_pinyin",
                compositionID: 1
            )
        )
        _ = runtime.recordSelection(
            context: InputLexicalSelectionContext(
                text: "世界",
                rawInput: "shi jie",
                appBundleID: "com.example.Editor",
                schemaID: "luna_pinyin",
                compositionID: 2
            )
        )

        _ = runtime.lexicalContextSnapshot(schemaID: "luna_pinyin")

        XCTAssertEqual(profileManager.snapshotRequests.last?.schemaID, "luna_pinyin")
        XCTAssertEqual(profileManager.snapshotRequests.last?.recentCommits, ["你好"])
        XCTAssertEqual(profileManager.snapshotRequests.last?.selectionHistory, ["世界"])
    }

    func testCancelRefreshForwardsToDependency() {
        let profileManager = RecordingLexicalProfileManager()
        let runtime = makeRuntime(profileManager: profileManager)

        _ = runtime.recordSelection(
            context: InputLexicalSelectionContext(
                text: "新",
                rawInput: "xin",
                appBundleID: "com.example.Editor",
                schemaID: "luna_pinyin",
                compositionID: 1
            )
        )
        runtime.cancelRefresh()

        XCTAssertEqual(runtime.recentSelectionHistory, ["新"])
        XCTAssertEqual(profileManager.cancelCount, 1)
    }

    func testExternalDeleteBackwardRollsBackMostRecentCommitAndMatchingSelectionInSameClient() {
        let profileManager = RecordingLexicalProfileManager()
        let runtime = makeRuntime(profileManager: profileManager)
        let clientToken = NSObject()
        let otherClientToken = NSObject()
        let clientID = ObjectIdentifier(clientToken)
        let otherClientID = ObjectIdentifier(otherClientToken)

        _ = runtime.recordSelection(
            context: InputLexicalSelectionContext(
                text: "提示次",
                rawInput: "tishici",
                appBundleID: "com.example.Editor",
                schemaID: "pinyin_simp",
                compositionID: 1
            )
        )
        _ = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: "提示次",
                schemaID: "pinyin_simp",
                compositionID: 1,
                clientID: clientID
            )
        )

        // Backspace in a different client must not roll back this client's commit.
        runtime.recordExternalDeleteBackward(clientID: otherClientID)
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.recentCommits, ["提示次"])
        XCTAssertEqual(runtime.recentSelectionHistory, ["提示次"])

        // Re-commit in clientID and backspace once: "提示次" -> "提示" and selection popped.
        _ = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: "提示次",
                schemaID: "pinyin_simp",
                compositionID: 2,
                clientID: clientID
            )
        )
        runtime.recordExternalDeleteBackward(clientID: clientID)
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.reason, "delete_rollback")
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.recentCommits, ["提示次", "提示"])
        XCTAssertTrue(runtime.recentSelectionHistory.isEmpty)

        // Backspace remaining two characters removes the entire rolled-back commit entry.
        runtime.recordExternalDeleteBackward(clientID: clientID)
        runtime.recordExternalDeleteBackward(clientID: clientID)
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.recentCommits, ["提示次"])

        // Clearing rollback tracking prevents deleting older frozen entries.
        _ = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: "提示词",
                schemaID: "pinyin_simp",
                compositionID: 3,
                clientID: clientID
            )
        )
        runtime.clearRollbackTracking()
        runtime.recordExternalDeleteBackward(clientID: clientID)
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.recentCommits, ["提示次", "提示词"])
    }

    func testExternalDeleteBackwardResetsOnSelectionDeleteOrCaretJumpAndTracksEmojiOffset() {
        let profileManager = RecordingLexicalProfileManager()
        let runtime = makeRuntime(profileManager: profileManager)
        let clientToken = NSObject()
        let clientID = ObjectIdentifier(clientToken)

        // Selection delete (length > 0) clears rollback tracking without corrupting last commit.
        _ = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: "提示词",
                schemaID: "pinyin_simp",
                compositionID: 1,
                clientID: clientID,
                postCommitCaretOffset: 13
            )
        )
        runtime.recordExternalDeleteBackward(
            clientID: clientID,
            selectedRange: NSRange(location: 11, length: 2)
        )
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.recentCommits, ["提示词"])
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.reason, "commit")

        // Caret-jump (location != expectedCaretOffset) clears rollback tracking without corrupting last commit.
        _ = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: "方案一",
                schemaID: "pinyin_simp",
                compositionID: 2,
                clientID: clientID,
                postCommitCaretOffset: 20
            )
        )
        runtime.recordExternalDeleteBackward(
            clientID: clientID,
            selectedRange: NSRange(location: 4, length: 0)
        )
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.recentCommits, ["提示词", "方案一"])
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.reason, "commit")

        // Consecutive deletes at matching caret offsets (including emoji UTF-16 length 2) roll back cleanly.
        _ = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: "好🚀",
                schemaID: "pinyin_simp",
                compositionID: 3,
                clientID: clientID,
                postCommitCaretOffset: 13
            )
        )
        runtime.recordExternalDeleteBackward(
            clientID: clientID,
            selectedRange: NSRange(location: 13, length: 0)
        )
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.reason, "delete_rollback")
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.recentCommits, ["提示词", "方案一", "好"])
        // Host caret moved from 13 to 11 after deleting 2-UTF16-unit emoji.
        runtime.recordExternalDeleteBackward(
            clientID: clientID,
            selectedRange: NSRange(location: 11, length: 0)
        )
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.recentCommits, ["提示词", "方案一"])

        // NSNotFound selectedRange keeps fallback rollback behavior working.
        _ = runtime.recordCommit(
            context: InputLexicalCommitContext(
                text: "测试",
                schemaID: "pinyin_simp",
                compositionID: 4,
                clientID: clientID,
                postCommitCaretOffset: 30
            )
        )
        runtime.recordExternalDeleteBackward(
            clientID: clientID,
            selectedRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertEqual(profileManager.scheduledRefreshes.last?.recentCommits, ["提示词", "方案一", "测"])
    }

    private func makeRuntime(
        profileManager: RecordingLexicalProfileManager,
        maxRecentCommits: Int = InputLexicalCommitRuntime.defaultMaxRecentCommits
    ) -> InputLexicalCommitRuntime {
        InputLexicalCommitRuntime(
            selectionHistoryRuntime: InputSelectionHistoryRuntime(maxEntries: 4),
            lexicalProfileRuntime: profileManager,
            maxRecentCommits: maxRecentCommits
        )
    }
}

private struct LexicalProfileRefreshRecord: Equatable {
    var reason: String
    var schemaID: String
    var recentCommits: [String]
    var selectionHistory: [String]
}

private struct LexicalContextSnapshotRequest: Equatable {
    var schemaID: String
    var recentCommits: [String]
    var selectionHistory: [String]
}

private final class RecordingLexicalProfileManager: InputLexicalProfileManaging, @unchecked Sendable {
    private(set) var scheduledRefreshes: [LexicalProfileRefreshRecord] = []
    private(set) var snapshotRequests: [LexicalContextSnapshotRequest] = []
    private(set) var cancelCount = 0

    func lexicalContextSnapshot(
        schemaID: String,
        recentCommits: [String],
        selectionHistory: [String]
    ) -> LexicalContextSnapshot? {
        snapshotRequests.append(
            LexicalContextSnapshotRequest(
                schemaID: schemaID,
                recentCommits: recentCommits,
                selectionHistory: selectionHistory
            )
        )
        return nil
    }

    func scheduleRefresh(
        reason: String,
        schemaID: String,
        recentCommits: [String],
        selectionHistory: [String]
    ) {
        scheduledRefreshes.append(
            LexicalProfileRefreshRecord(
                reason: reason,
                schemaID: schemaID,
                recentCommits: recentCommits,
                selectionHistory: selectionHistory
            )
        )
    }

    func cancelRefresh() {
        cancelCount += 1
    }
}

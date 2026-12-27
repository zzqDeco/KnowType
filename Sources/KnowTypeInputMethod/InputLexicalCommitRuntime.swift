import Foundation
import KnowTypeAI

struct InputLexicalSelectionContext: Sendable, Equatable {
    var text: String
    var rawInput: String
    var appBundleID: String?
    var schemaID: String
    var compositionID: Int
}

struct InputLexicalCommitContext: Sendable, Equatable {
    var text: String
    var schemaID: String
    var compositionID: Int
    var clientID: ObjectIdentifier?
    var postCommitCaretOffset: Int?

    init(
        text: String,
        schemaID: String,
        compositionID: Int,
        clientID: ObjectIdentifier? = nil,
        postCommitCaretOffset: Int? = nil
    ) {
        self.text = text
        self.schemaID = schemaID
        self.compositionID = compositionID
        self.clientID = clientID
        self.postCommitCaretOffset = postCommitCaretOffset
    }
}

protocol InputLexicalProfileManaging: Sendable {
    func lexicalContextSnapshot(
        schemaID: String,
        recentCommits: [String],
        selectionHistory: [String]
    ) -> LexicalContextSnapshot?
    func scheduleRefresh(
        reason: String,
        schemaID: String,
        recentCommits: [String],
        selectionHistory: [String]
    )
    func cancelRefresh()
}

extension LexicalProfileRuntime: InputLexicalProfileManaging {}

final class InputLexicalCommitRuntime: @unchecked Sendable {
    static let defaultMaxRecentCommits = 32

    private struct ActiveRollbackState {
        var clientID: ObjectIdentifier?
        var originalText: String
        var remainingText: String
        var schemaID: String
        var expectedCaretOffset: Int?
    }

    private let selectionHistoryRuntime: InputSelectionHistoryRuntime
    private let lexicalProfileRuntime: any InputLexicalProfileManaging
    private let maxRecentCommits: Int
    private var recentLexicalCommits: [String] = []
    private var activeRollbackState: ActiveRollbackState?

    init(
        selectionHistoryRuntime: InputSelectionHistoryRuntime,
        lexicalProfileRuntime: any InputLexicalProfileManaging,
        maxRecentCommits: Int = InputLexicalCommitRuntime.defaultMaxRecentCommits
    ) {
        self.selectionHistoryRuntime = selectionHistoryRuntime
        self.lexicalProfileRuntime = lexicalProfileRuntime
        self.maxRecentCommits = max(0, maxRecentCommits)
    }

    func recordSelection(context: InputLexicalSelectionContext) -> InputRuntimeEvent? {
        guard let event = selectionHistoryRuntime.recordSelection(
            context.text,
            rawInput: context.rawInput,
            appBundleID: context.appBundleID,
            schemaID: context.schemaID,
            compositionID: context.compositionID
        ) else {
            return nil
        }
        scheduleLexicalProfileRefresh(reason: "selection", schemaID: context.schemaID)
        return event
    }

    func recordCommit(context: InputLexicalCommitContext) -> InputRuntimeEvent? {
        let trimmed = context.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        recentLexicalCommits.append(trimmed)
        if recentLexicalCommits.count > maxRecentCommits {
            recentLexicalCommits.removeFirst(recentLexicalCommits.count - maxRecentCommits)
        }
        activeRollbackState = ActiveRollbackState(
            clientID: context.clientID,
            originalText: trimmed,
            remainingText: trimmed,
            schemaID: context.schemaID,
            expectedCaretOffset: context.postCommitCaretOffset
        )
        scheduleLexicalProfileRefresh(reason: "commit", schemaID: context.schemaID)
        return .compositionCommitted(
            text: trimmed,
            schemaID: context.schemaID,
            compositionID: context.compositionID
        )
    }

    func updateRollbackCaretOffset(
        _ caretOffset: Int?,
        clientID: ObjectIdentifier?
    ) {
        guard var state = activeRollbackState,
              state.clientID == clientID else {
            return
        }
        state.expectedCaretOffset = caretOffset
        activeRollbackState = state
    }

    func recordExternalDeleteBackward(
        clientID: ObjectIdentifier?,
        selectedRange: NSRange? = nil
    ) {
        guard var state = activeRollbackState,
              state.clientID == clientID,
              !state.remainingText.isEmpty else {
            activeRollbackState = nil
            return
        }
        if let selectedRange, selectedRange.isValidNonNegativeRange {
            if selectedRange.length > 0 {
                activeRollbackState = nil
                return
            }
            if let expectedOffset = state.expectedCaretOffset,
               selectedRange.location != expectedOffset {
                activeRollbackState = nil
                return
            }
        }
        let previousRemaining = state.remainingText
        let removedChar = state.remainingText.removeLast()
        selectionHistoryRuntime.removeLastSelectionIfMatching(state.originalText)
        let updatedRemaining = state.remainingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if recentLexicalCommits.last == previousRemaining {
            if updatedRemaining.isEmpty {
                recentLexicalCommits.removeLast()
                activeRollbackState = nil
            } else {
                recentLexicalCommits[recentLexicalCommits.count - 1] = updatedRemaining
                state.remainingText = updatedRemaining
                if let expectedOffset = state.expectedCaretOffset {
                    let removedUTF16Length = (String(removedChar) as NSString).length
                    state.expectedCaretOffset = max(0, expectedOffset - removedUTF16Length)
                }
                activeRollbackState = state
            }
        } else {
            activeRollbackState = nil
        }
        scheduleLexicalProfileRefresh(reason: "delete_rollback", schemaID: state.schemaID)
    }

    func clearRollbackTracking() {
        activeRollbackState = nil
    }

    func lexicalContextSnapshot(schemaID: String) -> LexicalContextSnapshot? {
        lexicalProfileRuntime.lexicalContextSnapshot(
            schemaID: schemaID,
            recentCommits: recentLexicalCommits,
            selectionHistory: selectionHistoryRuntime.recentSelectionHistory
        )
    }

    var recentSelectionHistory: [String] {
        selectionHistoryRuntime.recentSelectionHistory
    }

    func cancelRefresh() {
        lexicalProfileRuntime.cancelRefresh()
    }

    private func scheduleLexicalProfileRefresh(reason: String, schemaID: String) {
        lexicalProfileRuntime.scheduleRefresh(
            reason: reason,
            schemaID: schemaID,
            recentCommits: recentLexicalCommits,
            selectionHistory: selectionHistoryRuntime.recentSelectionHistory
        )
    }
}

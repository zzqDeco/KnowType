import Foundation
import KnowTypeCore

struct InputCompositionStateSnapshot: Sendable, Equatable {
    var rawInput: String
    var compositionID: Int
    var rawRevision: Int
    var deleteCountBeforeCommit: Int

    var hasActiveTextComposition: Bool {
        !rawInput.isEmpty
    }
}

struct InputCompositionBeginResult: Sendable, Equatable {
    var didBegin: Bool
    var snapshot: InputCompositionStateSnapshot
}

struct InputCompositionDeleteResult: Sendable, Equatable {
    var didDelete: Bool
    var removedRawCharacter: Bool
    var becameEmpty: Bool
    var snapshot: InputCompositionStateSnapshot
}

enum InputCompositionLifecycleCommitPolicy: Sendable, Equatable {
    case none
    case commitRawIfNeeded
}

final class InputCompositionStateRuntime: @unchecked Sendable {
    private var rawInput = ""
    private var compositionID = 0
    private var rawRevision = 0
    private var deleteCountBeforeCommit = 0

    func currentSnapshot() -> InputCompositionStateSnapshot {
        InputCompositionStateSnapshot(
            rawInput: rawInput,
            compositionID: compositionID,
            rawRevision: rawRevision,
            deleteCountBeforeCommit: deleteCountBeforeCommit
        )
    }

    @discardableResult
    func beginCompositionIfNeeded(compositionID requestedCompositionID: Int? = nil) -> InputCompositionBeginResult {
        guard rawInput.isEmpty else {
            return InputCompositionBeginResult(didBegin: false, snapshot: currentSnapshot())
        }
        compositionID = requestedCompositionID ?? compositionID + 1
        return InputCompositionBeginResult(didBegin: true, snapshot: currentSnapshot())
    }

    @discardableResult
    func appendText(_ text: String) -> InputCompositionStateSnapshot {
        rawInput.append(text)
        rawRevision += 1
        return currentSnapshot()
    }

    @discardableResult
    func deleteBackward() -> InputCompositionDeleteResult {
        guard !rawInput.isEmpty else {
            return InputCompositionDeleteResult(
                didDelete: false,
                removedRawCharacter: false,
                becameEmpty: false,
                snapshot: currentSnapshot()
            )
        }

        deleteCountBeforeCommit += 1
        rawInput.removeLast()
        rawRevision += 1
        let becameEmpty = rawInput.isEmpty
        if becameEmpty {
            deleteCountBeforeCommit = 0
        }
        return InputCompositionDeleteResult(
            didDelete: true,
            removedRawCharacter: true,
            becameEmpty: becameEmpty,
            snapshot: currentSnapshot()
        )
    }

    @discardableResult
    func syncRawInputFromNativeSnapshot(_ snapshot: ConversionEngineSnapshot) -> Bool {
        guard rawInput != snapshot.rawInput else {
            return false
        }
        rawInput = snapshot.rawInput
        rawRevision += 1
        return true
    }

    @discardableResult
    func recordNativeDeleteBackward(snapshot: ConversionEngineSnapshot) -> InputCompositionStateSnapshot {
        deleteCountBeforeCommit += 1
        if !snapshot.rawInput.isEmpty, rawInput != snapshot.rawInput {
            rawInput = snapshot.rawInput
        }
        rawRevision += 1
        return currentSnapshot()
    }

    @discardableResult
    func incrementCompositionIDForAnchorReset() -> InputCompositionStateSnapshot {
        compositionID += 1
        return currentSnapshot()
    }

    @discardableResult
    func replaceCompositionID(_ compositionID: Int) -> InputCompositionStateSnapshot {
        self.compositionID = compositionID
        return currentSnapshot()
    }

    @discardableResult
    func resetAfterLifecycleFinish() -> InputCompositionStateSnapshot {
        rawInput = ""
        rawRevision += 1
        deleteCountBeforeCommit = 0
        return currentSnapshot()
    }

    func lifecycleCommitText(policy: InputCompositionLifecycleCommitPolicy) -> String? {
        switch policy {
        case .none:
            return nil
        case .commitRawIfNeeded:
            return rawInput.isEmpty ? nil : rawInput
        }
    }
}

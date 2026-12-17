import Foundation
import KnowTypeAI
import KnowTypeCore

public enum InputSessionCandidateSelection: Sendable, Equatable {
    case rawInput
    case prefixCandidate(index: Int)
    case continuationCandidate(index: Int)
}

public enum InputSessionCommitPolicy {
    public static func result(
        for action: InputAction,
        rawInput: String,
        suggestion: SuggestionResponse?,
        suggestionRawInput: String?,
        selectedCandidate: InputSessionCandidateSelection? = nil
    ) -> InputCommitResult {
        if action == .commitRaw {
            return rawInput.isEmpty ? .noAction : .commit(rawInput)
        }
        guard let suggestion,
              SuggestionPublicationGuard.hasCurrentSuggestion(
                suggestionRawInput: suggestionRawInput,
                currentRawInput: rawInput
              ) else {
            return .noAction
        }

        if let selectedCandidate {
            return result(
                for: action,
                rawInput: rawInput,
                suggestion: suggestion,
                selectedCandidate: selectedCandidate
            )
        }

        return InputCompositionController().handle(
            action: action,
            prefixCandidates: suggestion.prefixCandidates,
            continuationCandidates: suggestion.continuationCandidates,
            originalText: rawInput
        )
    }

    public static func resultForCandidateNumber(
        _ number: Int,
        rawInput: String,
        suggestion: SuggestionResponse?,
        suggestionRawInput: String?
    ) -> InputCommitResult? {
        guard number >= 0,
              let suggestion,
              SuggestionPublicationGuard.hasCurrentSuggestion(
                suggestionRawInput: suggestionRawInput,
                currentRawInput: rawInput
              ) else {
            return nil
        }

        if number == 0 {
            guard !rawInput.isEmpty,
                  !suggestion.prefixCandidates.isEmpty else {
                return nil
            }
            return .commit(rawInput)
        }

        let prefixIndex = number - 1
        guard suggestion.prefixCandidates.indices.contains(prefixIndex) else {
            return nil
        }
        return .commit(suggestion.prefixCandidates[prefixIndex].text)
    }

    private static func result(
        for action: InputAction,
        rawInput: String,
        suggestion: SuggestionResponse,
        selectedCandidate: InputSessionCandidateSelection
    ) -> InputCommitResult {
        switch selectedCandidate {
        case .rawInput:
            switch action {
            case .space, .tab, .commitRaw:
                return .commit(rawInput)
            case .optionNumber, .toggleSymbolMode, .toggleTextMode, .toggleSymbolWidth:
                return .noAction
            }
        case .prefixCandidate(let index):
            guard suggestion.prefixCandidates.indices.contains(index) else {
                return .noAction
            }
            if index != 0 {
                switch action {
                case .space, .tab:
                    return .commit(suggestion.prefixCandidates[index].text)
                case .optionNumber:
                    break
                case .toggleSymbolMode, .toggleTextMode, .toggleSymbolWidth:
                    return .noAction
                case .commitRaw:
                    return .commit(rawInput)
                }
            }
            if action == .commitRaw {
                return .commit(rawInput)
            }
            return InputCompositionController().handle(
                action: action,
                prefixCandidates: [suggestion.prefixCandidates[index]],
                continuationCandidates: suggestion.continuationCandidates,
                originalText: rawInput
            )
        case .continuationCandidate(let index):
            guard suggestion.continuationCandidates.indices.contains(index) else {
                return .noAction
            }
            switch action {
            case .space, .tab, .optionNumber:
                return InputCompositionController().handle(
                    action: .optionNumber(index + 1),
                    prefixCandidates: suggestion.prefixCandidates,
                    continuationCandidates: suggestion.continuationCandidates,
                    originalText: rawInput
                )
            case .toggleSymbolMode, .toggleTextMode, .toggleSymbolWidth:
                return .noAction
            case .commitRaw:
                return .commit(rawInput)
            }
        }
    }
}

public enum InputCommitDirective: Sendable, Equatable {
    case insertAndReset(String)
    case keepComposition
    case noAction
}

public enum InputCommitResultPolicy {
    public static func aiShortcutResult(
        for action: InputAction,
        aiRecommendationState: AIRecommendationState
    ) -> InputCommitResult? {
        if action == .tab,
           aiRecommendationState.isSelectableRecommendation {
            return aiRecommendationCommitResult(for: aiRecommendationState)
        }
        if action == .tab,
           aiRecommendationState.isPendingRecommendation {
            return nil
        }
        if case .optionNumber(1) = action {
            return aiRecommendationState.isSelectableRecommendation
                ? aiRecommendationCommitResult(for: aiRecommendationState)
                : .noAction
        }
        if action == .tab,
           aiRecommendationState.displayText != nil {
            return .noAction
        }
        return nil
    }

    public static func directive(for result: InputCommitResult) -> InputCommitDirective {
        switch result {
        case .commit(let text):
            return .insertAndReset(text)
        case .noAction:
            return .noAction
        }
    }

    public static func shouldConsumeNoAction(hasComposition: Bool) -> Bool {
        hasComposition
    }

    private static func aiRecommendationCommitResult(for state: AIRecommendationState) -> InputCommitResult {
        guard case .ready(let candidate) = state else {
            return .noAction
        }
        return candidate.displayText.isEmpty ? .noAction : .commit(candidate.displayText)
    }
}

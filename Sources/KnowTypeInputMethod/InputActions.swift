import Foundation
import KnowTypeAI
import KnowTypeCore

public enum InputAction: Sendable, Equatable {
    case space
    case tab
    case optionNumber(Int)
    case toggleSymbolMode
    case toggleTextMode
    case toggleSymbolWidth
    case commitRaw
}

public enum InputCommitResult: Sendable, Equatable {
    case commit(String)
    case noAction
}

public struct CandidatePanelViewModel: Sendable, Equatable {
    public var title: String
    public var rawInput: String
    public var preeditDisplayText: String?
    public var modeStatusText: String?
    public var prefixCandidates: [CorrectionCandidate]
    public var aiRecommendation: AIRecommendationState
    public var symbolCandidates: [InputSymbolCandidate]

    public init(
        title: String = "KnowType",
        rawInput: String,
        preeditDisplayText: String? = nil,
        modeStatusText: String? = nil,
        prefixCandidates: [CorrectionCandidate],
        aiRecommendation: AIRecommendationState = .idle,
        symbolCandidates: [InputSymbolCandidate] = []
    ) {
        self.title = title
        self.rawInput = rawInput
        self.preeditDisplayText = preeditDisplayText
        self.modeStatusText = modeStatusText
        self.prefixCandidates = prefixCandidates
        self.aiRecommendation = aiRecommendation
        self.symbolCandidates = symbolCandidates
    }
}

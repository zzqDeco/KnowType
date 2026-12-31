import Foundation

#if canImport(AppKit)
import AppKit
import KnowTypeCore
import KnowTypeDesignSystem

struct CandidatePanelAppearance: Sendable {
    let theme: any CandidatePanelTheme

    var metrics: CandidatePanelMetrics {
        theme.metrics
    }

    static let native = CandidatePanelAppearance(theme: NativeCandidatePanelTheme())
    static let snapshotLight = CandidatePanelAppearance(theme: SnapshotCandidatePanelTheme.light)
    static let snapshotDark = CandidatePanelAppearance(theme: SnapshotCandidatePanelTheme.dark)

    init(theme: any CandidatePanelTheme = NativeCandidatePanelTheme()) {
        self.theme = theme
    }

    func layoutConfiguration(layoutMode: CandidatePanelLayoutMode) -> CandidatePanelLayoutConfiguration {
        CandidatePanelLayoutConfiguration(layoutMode: layoutMode, metrics: theme.metrics)
    }

    func shortcutFont() -> NSFont {
        theme.shortcutFont()
    }

    func font(for role: CandidatePanelVisualRole) -> NSFont {
        theme.font(for: role.themeRole)
    }
}

extension CandidatePanelVisualRole {
    var themeRole: CandidatePanelItemVisualRole {
        switch self {
        case .lockedPrefix:
            return .lockedPrefix
        case .aiRecommendation:
            return .aiRecommendation
        case .rawInput:
            return .rawInput
        case .symbolCandidate:
            return .symbolCandidate
        case .status:
            return .status
        }
    }
}
#endif

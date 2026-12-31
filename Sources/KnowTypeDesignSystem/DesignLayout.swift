import CoreGraphics
import Foundation

/// Edge insets value type independent of AppKit/SwiftUI frameworks.
public struct CandidatePanelEdgeInsets: Sendable, Equatable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public var horizontal: CGFloat {
        left + right
    }

    public var vertical: CGFloat {
        top + bottom
    }
}

/// Single canonical source of truth for Candidate Panel layout metrics and geometry tokens.
public struct CandidatePanelMetrics: Sendable, Equatable {
    public var horizontalMinimumWidth: CGFloat
    public var horizontalMaximumWidth: CGFloat
    public var verticalMinimumWidth: CGFloat
    public var verticalMaximumWidth: CGFloat
    public var horizontalRowHeight: CGFloat
    public var verticalRowHeight: CGFloat
    public var minimumVerticalRowHeight: CGFloat
    public var contentInsets: CandidatePanelEdgeInsets
    public var itemInsets: CandidatePanelEdgeInsets
    public var horizontalItemSpacing: CGFloat
    public var verticalItemSpacing: CGFloat
    public var minimumShortcutWidth: CGFloat
    public var shortcutTextSpacing: CGFloat
    public var accessoryWidth: CGFloat
    public var accessoryTextSpacing: CGFloat
    public var aiBadgeWidth: CGFloat
    public var aiBadgeHeight: CGFloat
    public var aiBadgeSpacing: CGFloat
    public var headerSeparatorExtraSpacing: CGFloat
    public var headerSeparatorThickness: CGFloat
    public var visibleFrameInset: CGFloat
    public var verticalAnchorSpacing: CGFloat
    public var minimumHorizontalCandidateCount: Int
    public var maximumHorizontalCandidateCount: Int
    public var panelCornerRadius: CGFloat
    public var rowCornerRadius: CGFloat
    public var aiBadgeCornerRadius: CGFloat
    public var borderWidth: CGFloat

    public static let standard = CandidatePanelMetrics()

    public init(
        horizontalMinimumWidth: CGFloat = 220,
        horizontalMaximumWidth: CGFloat = 720,
        verticalMinimumWidth: CGFloat = 220,
        verticalMaximumWidth: CGFloat = 560,
        horizontalRowHeight: CGFloat = 26,
        verticalRowHeight: CGFloat = 26,
        minimumVerticalRowHeight: CGFloat = 20,
        contentInsets: CandidatePanelEdgeInsets = CandidatePanelEdgeInsets(
            top: DesignSpacing.CandidatePanel.contentTopBottom,
            left: DesignSpacing.CandidatePanel.contentLeadingTrailing,
            bottom: DesignSpacing.CandidatePanel.contentTopBottom,
            right: DesignSpacing.CandidatePanel.contentLeadingTrailing
        ),
        itemInsets: CandidatePanelEdgeInsets = CandidatePanelEdgeInsets(
            top: DesignSpacing.CandidatePanel.itemTopBottom,
            left: DesignSpacing.CandidatePanel.itemLeading,
            bottom: DesignSpacing.CandidatePanel.itemTopBottom,
            right: DesignSpacing.CandidatePanel.itemTrailing
        ),
        horizontalItemSpacing: CGFloat = DesignSpacing.CandidatePanel.horizontalItemSpacing,
        verticalItemSpacing: CGFloat = DesignSpacing.CandidatePanel.verticalItemSpacing,
        minimumShortcutWidth: CGFloat = 0,
        shortcutTextSpacing: CGFloat = DesignSpacing.CandidatePanel.shortcutTextSpacing,
        accessoryWidth: CGFloat = 12,
        accessoryTextSpacing: CGFloat = DesignSpacing.CandidatePanel.accessoryTextSpacing,
        aiBadgeWidth: CGFloat = 18,
        aiBadgeHeight: CGFloat = 14,
        aiBadgeSpacing: CGFloat = DesignSpacing.CandidatePanel.aiBadgeSpacing,
        headerSeparatorExtraSpacing: CGFloat = DesignSpacing.CandidatePanel.headerSeparatorExtraSpacing,
        headerSeparatorThickness: CGFloat = 1,
        visibleFrameInset: CGFloat = DesignSpacing.CandidatePanel.visibleFrameInset,
        verticalAnchorSpacing: CGFloat = DesignSpacing.CandidatePanel.verticalAnchorSpacing,
        minimumHorizontalCandidateCount: Int = 4,
        maximumHorizontalCandidateCount: Int = 6,
        panelCornerRadius: CGFloat = DesignRadius.candidatePanel,
        rowCornerRadius: CGFloat = DesignRadius.candidateItem,
        aiBadgeCornerRadius: CGFloat = DesignRadius.aiBadge,
        borderWidth: CGFloat = 0.5
    ) {
        self.horizontalMinimumWidth = horizontalMinimumWidth
        self.horizontalMaximumWidth = horizontalMaximumWidth
        self.verticalMinimumWidth = verticalMinimumWidth
        self.verticalMaximumWidth = verticalMaximumWidth
        self.horizontalRowHeight = horizontalRowHeight
        self.verticalRowHeight = verticalRowHeight
        self.minimumVerticalRowHeight = minimumVerticalRowHeight
        self.contentInsets = contentInsets
        self.itemInsets = itemInsets
        self.horizontalItemSpacing = horizontalItemSpacing
        self.verticalItemSpacing = verticalItemSpacing
        self.minimumShortcutWidth = minimumShortcutWidth
        self.shortcutTextSpacing = shortcutTextSpacing
        self.accessoryWidth = accessoryWidth
        self.accessoryTextSpacing = accessoryTextSpacing
        self.aiBadgeWidth = aiBadgeWidth
        self.aiBadgeHeight = aiBadgeHeight
        self.aiBadgeSpacing = aiBadgeSpacing
        self.headerSeparatorExtraSpacing = headerSeparatorExtraSpacing
        self.headerSeparatorThickness = headerSeparatorThickness
        self.visibleFrameInset = visibleFrameInset
        self.verticalAnchorSpacing = verticalAnchorSpacing
        self.minimumHorizontalCandidateCount = minimumHorizontalCandidateCount
        self.maximumHorizontalCandidateCount = maximumHorizontalCandidateCount
        self.panelCornerRadius = panelCornerRadius
        self.rowCornerRadius = rowCornerRadius
        self.aiBadgeCornerRadius = aiBadgeCornerRadius
        self.borderWidth = borderWidth
    }
}

/// Window, sidebar, form, and grid layout dimensions for the Settings Center.
public enum SettingsLayoutTokens: Sendable {
    public static let windowDefaultWidth: CGFloat = 920
    public static let windowDefaultHeight: CGFloat = 640
    public static let windowMinWidth: CGFloat = 840
    public static let windowMinHeight: CGFloat = 560
    public static let formMaxWidth: CGFloat = 780
    public static let sidebarMinWidth: CGFloat = 190
    public static let sidebarIdealWidth: CGFloat = 220
    public static let sidebarMaxWidth: CGFloat = 280
    public static let customHTTPEditorMinHeight: CGFloat = 120
    public static let overviewCardMinColumnWidth: CGFloat = 210
    public static let quickActionMinColumnWidth: CGFloat = 240
    public static let keycapMinWidth: CGFloat = 22
    public static let keycapMinHeight: CGFloat = 20
}

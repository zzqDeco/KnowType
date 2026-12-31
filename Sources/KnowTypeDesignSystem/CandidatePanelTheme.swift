#if canImport(AppKit)
import AppKit
import Foundation

/// Visual semantic role of a candidate panel row, decoupled from input-method business models.
public enum CandidatePanelItemVisualRole: Sendable, Equatable, Hashable {
    case lockedPrefix
    case aiRecommendation
    case rawInput
    case symbolCandidate
    case status
}

/// Interactive visual state of an individual candidate panel row.
public enum CandidatePanelItemInteractionState: Sendable, Equatable, Hashable {
    case normal
    case hovered
    case pressed
    case selected
    case disabled
}

/// Theme abstraction separating production native macOS dynamic styling from deterministic snapshot palettes.
public protocol CandidatePanelTheme: Sendable {
    var metrics: CandidatePanelMetrics { get }
    var usesVibrancyMaterial: Bool { get }
    var material: NSVisualEffectView.Material { get }
    var blendingMode: NSVisualEffectView.BlendingMode { get }
    var forcedAppearanceName: NSAppearance.Name? { get }
    var animatesActivityIndicators: Bool { get }

    func panelBackgroundColor() -> NSColor?
    func panelBorderColor() -> NSColor
    func headerSeparatorColor() -> NSColor
    func rowBackgroundColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor
    func rowBorderColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor?
    func textColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor
    func shortcutColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor
    func aiBadgeBackgroundColor(state: CandidatePanelItemInteractionState) -> NSColor
    func aiBadgeForegroundColor(state: CandidatePanelItemInteractionState) -> NSColor
    func font(for role: CandidatePanelItemVisualRole) -> NSFont
    func shortcutFont() -> NSFont
    func aiBadgeFont() -> NSFont
}

public extension CandidatePanelTheme {
    var material: NSVisualEffectView.Material { .hudWindow }
    var blendingMode: NSVisualEffectView.BlendingMode { .behindWindow }

    func font(for role: CandidatePanelItemVisualRole) -> NSFont {
        switch role {
        case .lockedPrefix, .symbolCandidate:
            return DesignTypography.CandidatePanel.primaryFont()
        case .aiRecommendation:
            return DesignTypography.CandidatePanel.aiRecommendationFont()
        case .rawInput, .status:
            return DesignTypography.CandidatePanel.rawInputFont()
        }
    }

    func shortcutFont() -> NSFont {
        DesignTypography.CandidatePanel.shortcutFont()
    }

    func aiBadgeFont() -> NSFont {
        DesignTypography.CandidatePanel.aiBadgeFont()
    }
}

/// Production macOS dynamic HUD theme adapting automatically to Aqua, Dark Aqua, and accent colors.
public struct NativeCandidatePanelTheme: CandidatePanelTheme {
    public var metrics: CandidatePanelMetrics
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode

    public var usesVibrancyMaterial: Bool { true }
    public var forcedAppearanceName: NSAppearance.Name? { nil }
    public var animatesActivityIndicators: Bool { true }

    public init(
        metrics: CandidatePanelMetrics = .standard,
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.metrics = metrics
        self.material = material
        self.blendingMode = blendingMode
    }

    public func panelBackgroundColor() -> NSColor? {
        nil
    }

    public func panelBorderColor() -> NSColor {
        NSColor.separatorColor.withAlphaComponent(DesignAppKitColors.panelBorderAlpha)
    }

    public func headerSeparatorColor() -> NSColor {
        NSColor.separatorColor.withAlphaComponent(DesignAppKitColors.headerSeparatorAlpha)
    }

    public func rowBackgroundColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor {
        switch state {
        case .selected, .pressed:
            return .selectedContentBackgroundColor
        case .hovered:
            return role == .aiRecommendation
                ? DesignAppKitColors.nativeAIRowHoverBackground
                : DesignAppKitColors.nativeRowHoverBackground
        case .normal:
            return role == .aiRecommendation
                ? DesignAppKitColors.nativeAIRowBackground
                : .clear
        case .disabled:
            return .clear
        }
    }

    public func rowBorderColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor? {
        guard role == .aiRecommendation, state == .normal || state == .hovered else {
            return nil
        }
        return DesignAppKitColors.nativeAIRowBorder
    }

    public func textColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor {
        switch state {
        case .selected, .pressed:
            return .alternateSelectedControlTextColor
        case .disabled:
            return .tertiaryLabelColor
        case .normal, .hovered:
            switch role {
            case .lockedPrefix, .symbolCandidate:
                return .labelColor
            case .aiRecommendation:
                return DesignAppKitColors.nativeAITextColor
            case .rawInput, .status:
                return .secondaryLabelColor
            }
        }
    }

    public func shortcutColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor {
        switch state {
        case .selected, .pressed:
            return .alternateSelectedControlTextColor
        case .disabled:
            return .quaternaryLabelColor
        case .normal, .hovered:
            switch role {
            case .lockedPrefix, .symbolCandidate:
                return .secondaryLabelColor
            case .aiRecommendation:
                return DesignAppKitColors.nativeAIShortcutColor
            case .rawInput, .status:
                return .tertiaryLabelColor
            }
        }
    }

    public func aiBadgeBackgroundColor(state: CandidatePanelItemInteractionState) -> NSColor {
        switch state {
        case .selected, .pressed:
            return DesignAppKitColors.selectedAIBadgeBackground
        case .normal, .hovered, .disabled:
            return DesignAppKitColors.nativeAIBadgeBackground
        }
    }

    public func aiBadgeForegroundColor(state: CandidatePanelItemInteractionState) -> NSColor {
        switch state {
        case .selected, .pressed:
            return DesignAppKitColors.selectedAIBadgeForeground
        case .normal, .hovered, .disabled:
            return DesignAppKitColors.nativeAIBadgeForeground
        }
    }
}

/// Deterministic calibrated light/dark theme used for pixel-reproducible visual regression snapshots.
public struct SnapshotCandidatePanelTheme: CandidatePanelTheme {
    public enum Variant: Sendable, Equatable {
        case light
        case dark
    }

    public var variant: Variant
    public var metrics: CandidatePanelMetrics

    public var usesVibrancyMaterial: Bool { false }
    public var forcedAppearanceName: NSAppearance.Name? {
        variant == .dark ? .darkAqua : .aqua
    }
    public var animatesActivityIndicators: Bool { false }

    public static let light = SnapshotCandidatePanelTheme(variant: .light)
    public static let dark = SnapshotCandidatePanelTheme(variant: .dark)

    public init(variant: Variant, metrics: CandidatePanelMetrics = .standard) {
        self.variant = variant
        self.metrics = metrics
    }

    public func panelBackgroundColor() -> NSColor? {
        variant == .dark
            ? NSColor(calibratedWhite: 0.14, alpha: 0.98)
            : NSColor(calibratedWhite: 0.97, alpha: 0.98)
    }

    public func panelBorderColor() -> NSColor {
        (variant == .dark
            ? NSColor(calibratedWhite: 0.36, alpha: 1)
            : NSColor(calibratedWhite: 0.72, alpha: 1))
            .withAlphaComponent(DesignAppKitColors.panelBorderAlpha)
    }

    public func headerSeparatorColor() -> NSColor {
        variant == .dark
            ? NSColor(calibratedWhite: 0.38, alpha: 0.65)
            : NSColor(calibratedWhite: 0.76, alpha: 0.55)
    }

    public func rowBackgroundColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor {
        switch state {
        case .selected, .pressed:
            return NSColor(calibratedRed: 0.08, green: 0.36, blue: 0.84, alpha: 1)
        case .hovered:
            if role == .aiRecommendation {
                return variant == .dark
                    ? NSColor(calibratedRed: 0.45, green: 0.51, blue: 0.98, alpha: 0.22)
                    : NSColor(calibratedRed: 0.30, green: 0.34, blue: 0.86, alpha: 0.15)
            }
            return variant == .dark
                ? NSColor(calibratedWhite: 1.0, alpha: 0.11)
                : NSColor(calibratedWhite: 0.0, alpha: 0.065)
        case .normal:
            guard role == .aiRecommendation else {
                return .clear
            }
            return variant == .dark
                ? NSColor(calibratedRed: 0.45, green: 0.51, blue: 0.98, alpha: 0.14)
                : NSColor(calibratedRed: 0.30, green: 0.34, blue: 0.86, alpha: 0.08)
        case .disabled:
            return .clear
        }
    }

    public func rowBorderColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor? {
        guard role == .aiRecommendation, state == .normal || state == .hovered else {
            return nil
        }
        return variant == .dark
            ? NSColor(calibratedRed: 0.52, green: 0.58, blue: 0.99, alpha: 0.24)
            : NSColor(calibratedRed: 0.30, green: 0.34, blue: 0.86, alpha: 0.16)
    }

    public func textColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor {
        switch state {
        case .selected, .pressed:
            return .white
        case .disabled:
            return variant == .dark
                ? NSColor(calibratedWhite: 0.50, alpha: 1)
                : NSColor(calibratedWhite: 0.45, alpha: 1)
        case .normal, .hovered:
            switch role {
            case .lockedPrefix, .symbolCandidate:
                return variant == .dark
                    ? NSColor(calibratedWhite: 0.92, alpha: 1)
                    : NSColor(calibratedWhite: 0.08, alpha: 1)
            case .aiRecommendation:
                return variant == .dark
                    ? NSColor(calibratedRed: 0.90, green: 0.92, blue: 1.0, alpha: 1)
                    : NSColor(calibratedRed: 0.14, green: 0.17, blue: 0.38, alpha: 1)
            case .rawInput, .status:
                return variant == .dark
                    ? NSColor(calibratedWhite: 0.62, alpha: 1)
                    : NSColor(calibratedWhite: 0.40, alpha: 1)
            }
        }
    }

    public func shortcutColor(
        for role: CandidatePanelItemVisualRole,
        state: CandidatePanelItemInteractionState
    ) -> NSColor {
        switch state {
        case .selected, .pressed:
            return .white
        case .disabled:
            return variant == .dark
                ? NSColor(calibratedWhite: 0.42, alpha: 1)
                : NSColor(calibratedWhite: 0.60, alpha: 1)
        case .normal, .hovered:
            switch role {
            case .lockedPrefix, .symbolCandidate:
                return variant == .dark
                    ? NSColor(calibratedWhite: 0.74, alpha: 1)
                    : NSColor(calibratedWhite: 0.32, alpha: 1)
            case .aiRecommendation:
                return variant == .dark
                    ? NSColor(calibratedRed: 0.64, green: 0.70, blue: 1.0, alpha: 1)
                    : NSColor(calibratedRed: 0.30, green: 0.34, blue: 0.84, alpha: 1)
            case .rawInput, .status:
                return variant == .dark
                    ? NSColor(calibratedWhite: 0.56, alpha: 1)
                    : NSColor(calibratedWhite: 0.45, alpha: 1)
            }
        }
    }

    public func aiBadgeBackgroundColor(state: CandidatePanelItemInteractionState) -> NSColor {
        switch state {
        case .selected, .pressed:
            return DesignAppKitColors.selectedAIBadgeBackground
        case .normal, .hovered, .disabled:
            return variant == .dark
                ? NSColor(calibratedRed: 0.48, green: 0.54, blue: 0.99, alpha: 0.24)
                : NSColor(calibratedRed: 0.30, green: 0.34, blue: 0.86, alpha: 0.15)
        }
    }

    public func aiBadgeForegroundColor(state: CandidatePanelItemInteractionState) -> NSColor {
        switch state {
        case .selected, .pressed:
            return DesignAppKitColors.selectedAIBadgeForeground
        case .normal, .hovered, .disabled:
            return variant == .dark
                ? NSColor(calibratedRed: 0.76, green: 0.81, blue: 1.0, alpha: 1)
                : NSColor(calibratedRed: 0.28, green: 0.32, blue: 0.82, alpha: 1)
        }
    }
}
#endif

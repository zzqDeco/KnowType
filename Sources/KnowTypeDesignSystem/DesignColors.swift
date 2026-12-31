import Foundation

#if canImport(AppKit)
import AppKit
#endif

#if canImport(SwiftUI)
import SwiftUI
#endif

/// Shared semantic tones for status badges, inline banners, overview cards, and AI highlights.
public enum DesignSemanticTone: String, Sendable, Equatable, CaseIterable {
    case neutral
    case info
    case verified
    case warning
    case danger
    case aiAccent
}

#if canImport(SwiftUI)
/// Semantic SwiftUI color tokens grounded in native macOS system colors.
public enum DesignSwiftUIColors: Sendable {
    public static func foreground(for tone: DesignSemanticTone) -> Color {
        switch tone {
        case .neutral:
            return .secondary
        case .info:
            return .accentColor
        case .verified:
            return .green
        case .warning:
            return .orange
        case .danger:
            return .red
        case .aiAccent:
            return .indigo
        }
    }

    public static func softBackground(for tone: DesignSemanticTone) -> Color {
        switch tone {
        case .neutral:
            return Color.primary.opacity(0.05)
        case .info:
            return Color.accentColor.opacity(0.11)
        case .verified:
            return Color.green.opacity(0.12)
        case .warning:
            return Color.orange.opacity(0.13)
        case .danger:
            return Color.red.opacity(0.11)
        case .aiAccent:
            return Color.indigo.opacity(0.12)
        }
    }

    public static func border(for tone: DesignSemanticTone) -> Color {
        switch tone {
        case .neutral:
            return Color.primary.opacity(0.10)
        case .info:
            return Color.accentColor.opacity(0.24)
        case .verified:
            return Color.green.opacity(0.28)
        case .warning:
            return Color.orange.opacity(0.30)
        case .danger:
            return Color.red.opacity(0.28)
        case .aiAccent:
            return Color.indigo.opacity(0.26)
        }
    }

    public static func defaultSymbolName(for tone: DesignSemanticTone) -> String {
        switch tone {
        case .neutral:
            return "info.circle.fill"
        case .info:
            return "info.circle.fill"
        case .verified:
            return "checkmark.circle.fill"
        case .warning:
            return "exclamationmark.triangle.fill"
        case .danger:
            return "xmark.octagon.fill"
        case .aiAccent:
            return "sparkles"
        }
    }

    #if canImport(AppKit)
    public static var cardBackground: Color {
        Color(nsColor: .controlBackgroundColor)
    }

    public static var cardHoverBackground: Color {
        Color.primary.opacity(0.04)
    }

    public static var cardBorder: Color {
        Color(nsColor: .separatorColor).opacity(0.45)
    }

    public static var keycapBackground: Color {
        Color(nsColor: .controlBackgroundColor)
    }

    public static var keycapBorder: Color {
        Color(nsColor: .separatorColor).opacity(0.75)
    }

    public static var keycapShadow: Color {
        Color.black.opacity(0.12)
    }
    #else
    public static var cardBackground: Color { Color.primary.opacity(0.04) }
    public static var cardHoverBackground: Color { Color.primary.opacity(0.07) }
    public static var cardBorder: Color { Color.primary.opacity(0.12) }
    public static var keycapBackground: Color { Color.primary.opacity(0.06) }
    public static var keycapBorder: Color { Color.primary.opacity(0.18) }
    public static var keycapShadow: Color { Color.black.opacity(0.10) }
    #endif
}
#endif

#if canImport(AppKit)
/// Semantic AppKit color helpers supporting native dynamic light/dark adaptation and calibrated snapshot palettes.
public enum DesignAppKitColors: Sendable {
    public static let panelBorderAlpha: CGFloat = 0.24
    public static let headerSeparatorAlpha: CGFloat = 0.36

    public static func dynamic(light: @escaping @Sendable () -> NSColor, dark: @escaping @Sendable () -> NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? dark() : light()
        }
    }

    public static var nativeRowHoverBackground: NSColor {
        dynamic(
            light: { NSColor.black.withAlphaComponent(0.065) },
            dark: { NSColor.white.withAlphaComponent(0.11) }
        )
    }

    public static var nativeAIRowBackground: NSColor {
        dynamic(
            light: { NSColor(srgbRed: 0.31, green: 0.35, blue: 0.88, alpha: 0.08) },
            dark: { NSColor(srgbRed: 0.48, green: 0.54, blue: 1.00, alpha: 0.14) }
        )
    }

    public static var nativeAIRowHoverBackground: NSColor {
        dynamic(
            light: { NSColor(srgbRed: 0.31, green: 0.35, blue: 0.88, alpha: 0.15) },
            dark: { NSColor(srgbRed: 0.48, green: 0.54, blue: 1.00, alpha: 0.22) }
        )
    }

    public static var nativeAIRowBorder: NSColor {
        dynamic(
            light: { NSColor(srgbRed: 0.31, green: 0.35, blue: 0.88, alpha: 0.16) },
            dark: { NSColor(srgbRed: 0.54, green: 0.60, blue: 1.00, alpha: 0.24) }
        )
    }

    public static var nativeAITextColor: NSColor {
        dynamic(
            light: { NSColor(srgbRed: 0.14, green: 0.17, blue: 0.38, alpha: 1.0) },
            dark: { NSColor(srgbRed: 0.91, green: 0.93, blue: 1.00, alpha: 1.0) }
        )
    }

    public static var nativeAIShortcutColor: NSColor {
        dynamic(
            light: { NSColor(srgbRed: 0.30, green: 0.34, blue: 0.84, alpha: 1.0) },
            dark: { NSColor(srgbRed: 0.64, green: 0.70, blue: 1.00, alpha: 1.0) }
        )
    }

    public static var nativeAIBadgeBackground: NSColor {
        dynamic(
            light: { NSColor(srgbRed: 0.31, green: 0.35, blue: 0.88, alpha: 0.15) },
            dark: { NSColor(srgbRed: 0.50, green: 0.56, blue: 1.00, alpha: 0.24) }
        )
    }

    public static var nativeAIBadgeForeground: NSColor {
        dynamic(
            light: { NSColor(srgbRed: 0.28, green: 0.32, blue: 0.82, alpha: 1.0) },
            dark: { NSColor(srgbRed: 0.76, green: 0.81, blue: 1.00, alpha: 1.0) }
        )
    }

    public static var selectedAIBadgeBackground: NSColor {
        NSColor(calibratedWhite: 1.0, alpha: 0.22)
    }

    public static var selectedAIBadgeForeground: NSColor {
        .white
    }
}
#endif

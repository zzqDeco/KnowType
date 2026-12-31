import KnowTypeDesignSystem
import SwiftUI

/// Structured representation of an individual macOS keyboard keycap token.
struct ShortcutKeycapToken: Equatable, Hashable, Sendable, Identifiable {
    let display: String
    let accessibilityName: String

    var id: String {
        "\(display)|\(accessibilityName)"
    }
}

/// Parses human-readable shortcut notation (e.g. "Option + .", "Shift + Space", "Option + 1...9") into macOS keycap tokens.
enum ShortcutKeycapParser: Sendable {
    static func tokens(for shortcut: String) -> [ShortcutKeycapToken] {
        shortcut
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map(token(forPart:))
    }

    private static func token(forPart part: String) -> ShortcutKeycapToken {
        switch part.lowercased() {
        case "option", "opt", "alt", "⌥":
            return ShortcutKeycapToken(display: "⌥", accessibilityName: "Option")
        case "shift", "⇧":
            return ShortcutKeycapToken(display: "⇧", accessibilityName: "Shift")
        case "command", "cmd", "⌘":
            return ShortcutKeycapToken(display: "⌘", accessibilityName: "Command")
        case "control", "ctrl", "⌃":
            return ShortcutKeycapToken(display: "⌃", accessibilityName: "Control")
        case "space":
            return ShortcutKeycapToken(display: "Space", accessibilityName: "Space")
        case "tab", "⇥":
            return ShortcutKeycapToken(display: "⇥ Tab", accessibilityName: "Tab")
        case "return", "enter", "↩":
            return ShortcutKeycapToken(display: "↩", accessibilityName: "Return")
        case "1...9", "1-9", "1…9":
            return ShortcutKeycapToken(display: "1…9", accessibilityName: "1 to 9")
        default:
            return ShortcutKeycapToken(display: part, accessibilityName: part)
        }
    }
}

/// Renders keyboard shortcuts as native macOS tactile keycaps.
struct ShortcutKeycapsView: View {
    let tokens: [ShortcutKeycapToken]

    init(shortcut: String) {
        self.tokens = ShortcutKeycapParser.tokens(for: shortcut)
    }

    init(tokens: [ShortcutKeycapToken]) {
        self.tokens = tokens
    }

    var body: some View {
        HStack(spacing: DesignSpacing.Settings.keycapSpacing) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                Text(token.display)
                    .font(DesignTypography.Settings.keycap)
                    .foregroundStyle(.primary)
                    .frame(
                        minWidth: SettingsLayoutTokens.keycapMinWidth,
                        minHeight: SettingsLayoutTokens.keycapMinHeight
                    )
                    .padding(.horizontal, DesignSpacing.Settings.keycapPaddingHorizontal)
                    .padding(.vertical, DesignSpacing.Settings.keycapPaddingVertical)
                    .background(
                        DesignSwiftUIColors.keycapBackground,
                        in: RoundedRectangle(cornerRadius: DesignRadius.keycap, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignRadius.keycap, style: .continuous)
                            .strokeBorder(DesignSwiftUIColors.keycapBorder, lineWidth: 1)
                    )
                    .shadow(color: DesignSwiftUIColors.keycapShadow, radius: 0.5, x: 0, y: 1)
                    .accessibilityLabel(token.accessibilityName)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

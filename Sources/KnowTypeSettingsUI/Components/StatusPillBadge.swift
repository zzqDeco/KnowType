import KnowTypeDesignSystem
import SwiftUI

/// Compact semantic capsule badge unifying signing trust, unsaved draft, accessibility, and cloud AI status tags.
struct StatusPillBadge: View {
    let text: String
    let systemImage: String?
    let tone: DesignSemanticTone

    init(
        text: String,
        systemImage: String? = nil,
        tone: DesignSemanticTone
    ) {
        self.text = text
        self.systemImage = systemImage
        self.tone = tone
    }

    var body: some View {
        HStack(spacing: DesignSpacing.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(DesignTypography.Settings.badge)
            }
            Text(text)
                .font(DesignTypography.Settings.badge)
                .lineLimit(1)
        }
        .foregroundStyle(DesignSwiftUIColors.foreground(for: tone))
        .padding(.horizontal, DesignSpacing.Settings.pillPaddingHorizontal)
        .padding(.vertical, DesignSpacing.Settings.pillPaddingVertical)
        .background(DesignSwiftUIColors.softBackground(for: tone), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(DesignSwiftUIColors.border(for: tone), lineWidth: 0.75)
        )
    }
}

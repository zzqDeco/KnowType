import KnowTypeDesignSystem
import SwiftUI

/// Structured macOS dashboard card surfacing high-level system, AI, or privacy status.
struct OverviewStatusCard: View {
    let title: String
    let value: String
    let systemImage: String
    let tone: DesignSemanticTone
    let badgeText: String?
    let badgeSystemImage: String?
    let badgeTone: DesignSemanticTone?

    init(
        title: String,
        value: String,
        systemImage: String,
        tone: DesignSemanticTone,
        badgeText: String? = nil,
        badgeSystemImage: String? = nil,
        badgeTone: DesignSemanticTone? = nil
    ) {
        self.title = title
        self.value = value
        self.systemImage = systemImage
        self.tone = tone
        self.badgeText = badgeText
        self.badgeSystemImage = badgeSystemImage
        self.badgeTone = badgeTone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSpacing.Settings.cardContentSpacing) {
            HStack(spacing: DesignSpacing.sm) {
                Image(systemName: systemImage)
                    .font(DesignTypography.Settings.callout)
                    .foregroundStyle(DesignSwiftUIColors.foreground(for: tone))
                    .frame(width: 24, height: 24)
                    .background(
                        DesignSwiftUIColors.softBackground(for: tone),
                        in: RoundedRectangle(cornerRadius: DesignRadius.keycap, style: .continuous)
                    )

                Text(title)
                    .font(DesignTypography.Settings.cardTitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }

            Text(value)
                .font(DesignTypography.Settings.cardValue)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if let badgeText, let badgeTone {
                StatusPillBadge(
                    text: badgeText,
                    systemImage: badgeSystemImage,
                    tone: badgeTone
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(DesignSpacing.Settings.cardPadding)
        .background(
            DesignSwiftUIColors.cardBackground,
            in: RoundedRectangle(cornerRadius: DesignRadius.card, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignRadius.card, style: .continuous)
                .strokeBorder(DesignSwiftUIColors.cardBorder, lineWidth: 1)
        )
    }
}

/// Interactive macOS quick-action tile with icon, label, trailing indicator, and subtle hover highlight.
struct QuickActionTile: View {
    let title: String
    let systemImage: String
    let trailingSymbol: String
    let action: () -> Void

    @State private var isHovered = false

    init(
        title: String,
        systemImage: String,
        trailingSymbol: String = "chevron.right",
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.trailingSymbol = trailingSymbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignSpacing.md) {
                Image(systemName: systemImage)
                    .font(DesignTypography.Settings.callout)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24, height: 24)
                    .background(
                        DesignSwiftUIColors.softBackground(for: .info),
                        in: RoundedRectangle(cornerRadius: DesignRadius.keycap, style: .continuous)
                    )

                Text(title)
                    .font(DesignTypography.Settings.actionTileTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: DesignSpacing.xs)

                Image(systemName: trailingSymbol)
                    .font(DesignTypography.Settings.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, DesignSpacing.lg)
            .padding(.vertical, DesignSpacing.md + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isHovered ? DesignSwiftUIColors.cardHoverBackground : DesignSwiftUIColors.cardBackground,
                in: RoundedRectangle(cornerRadius: DesignRadius.card, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignRadius.card, style: .continuous)
                    .strokeBorder(DesignSwiftUIColors.cardBorder, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: DesignRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DesignMotion.microEaseOut) {
                isHovered = hovering
            }
        }
    }
}

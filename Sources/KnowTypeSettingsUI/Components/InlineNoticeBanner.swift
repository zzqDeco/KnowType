import KnowTypeDesignSystem
import SwiftUI

/// Semantic macOS callout banner unifying validation errors, recovery guidance, warnings, and status confirmations.
struct InlineNoticeBanner<Actions: View>: View {
    let tone: DesignSemanticTone
    let title: String?
    let messages: [String]
    let systemImage: String
    let actions: Actions

    init(
        tone: DesignSemanticTone,
        title: String? = nil,
        messages: [String],
        systemImage: String? = nil,
        @ViewBuilder actions: () -> Actions
    ) {
        self.tone = tone
        self.title = title
        self.messages = messages
        self.systemImage = systemImage ?? DesignSwiftUIColors.defaultSymbolName(for: tone)
        self.actions = actions()
    }

    init(
        tone: DesignSemanticTone,
        title: String? = nil,
        message: String,
        systemImage: String? = nil,
        @ViewBuilder actions: () -> Actions
    ) {
        self.init(
            tone: tone,
            title: title,
            messages: [message],
            systemImage: systemImage,
            actions: actions
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: DesignSpacing.md) {
            Image(systemName: systemImage)
                .font(DesignTypography.Settings.callout)
                .foregroundStyle(DesignSwiftUIColors.foreground(for: tone))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: DesignSpacing.xs) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(DesignTypography.Settings.cardTitle)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }

                ForEach(Array(messages.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(DesignTypography.Settings.footnote)
                        .foregroundStyle(tone == .danger ? DesignSwiftUIColors.foreground(for: .danger) : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }

                actions
                    .padding(.top, DesignSpacing.xs)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DesignSpacing.Settings.bannerPaddingHorizontal)
        .padding(.vertical, DesignSpacing.Settings.bannerPaddingVertical)
        .background(
            DesignSwiftUIColors.softBackground(for: tone),
            in: RoundedRectangle(cornerRadius: DesignRadius.banner, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignRadius.banner, style: .continuous)
                .strokeBorder(DesignSwiftUIColors.border(for: tone), lineWidth: 1)
        )
    }
}

extension InlineNoticeBanner where Actions == EmptyView {
    init(
        tone: DesignSemanticTone,
        title: String? = nil,
        messages: [String],
        systemImage: String? = nil
    ) {
        self.init(
            tone: tone,
            title: title,
            messages: messages,
            systemImage: systemImage
        ) {
            EmptyView()
        }
    }

    init(
        tone: DesignSemanticTone,
        title: String? = nil,
        message: String,
        systemImage: String? = nil
    ) {
        self.init(
            tone: tone,
            title: title,
            messages: [message],
            systemImage: systemImage
        ) {
            EmptyView()
        }
    }
}

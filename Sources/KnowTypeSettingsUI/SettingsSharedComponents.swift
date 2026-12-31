import Foundation
import KnowTypeCore
import KnowTypeDesignSystem
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

func settingsString(_ key: String) -> String {
    SettingsLocalization.string(key)
}

func settingsFormat(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: settingsString(key), arguments: arguments)
}

enum SettingsSupportURLs {
    static var support: URL {
        KnowTypeApplicationSupport.directoryURL()
    }

    static var logs: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/KnowType", isDirectory: true)
    }

    static var rimeUser: URL {
        support.appendingPathComponent("Rime", isDirectory: true)
    }

    static let accessibilityPrivacySettings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!
}

func openSystemURL(_ url: URL) {
    #if canImport(AppKit)
    NSWorkspace.shared.open(url)
    #endif
}

extension SettingsSigningTrustTone {
    var designTone: DesignSemanticTone {
        switch self {
        case .verified:
            return .verified
        case .info:
            return .info
        case .warning:
            return .warning
        case .error:
            return .danger
        }
    }

    var symbolName: String {
        switch self {
        case .verified:
            return "checkmark.seal.fill"
        case .info:
            return "hammer.fill"
        case .warning:
            return "exclamationmark.triangle.fill"
        case .error:
            return "xmark.seal.fill"
        }
    }
}

struct SettingsSigningTrustBadge: View {
    let text: String
    let tone: SettingsSigningTrustTone

    var body: some View {
        StatusPillBadge(
            text: text,
            systemImage: tone.symbolName,
            tone: tone.designTone
        )
    }
}

struct SettingsDirectoryLink: View {
    let title: String
    let systemImage: String
    let url: URL
    @Environment(\.openURL) private var openURL
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSpacing.xs) {
            Button {
                openPreparedDirectory()
            } label: {
                Label(title, systemImage: systemImage)
            }
            if let errorMessage {
                InlineNoticeBanner(tone: .danger, message: errorMessage)
            }
        }
    }

    private func openPreparedDirectory() {
        do {
            errorMessage = nil
            let preparedURL = try SettingsDirectoryOpener.prepareDirectoryForOpening(url)
            #if canImport(AppKit)
            if !NSWorkspace.shared.open(preparedURL) {
                openURL(preparedURL)
            }
            #else
            openURL(preparedURL)
            #endif
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct SettingsDirectoryActionTile: View {
    let title: String
    let systemImage: String
    let url: URL
    @Environment(\.openURL) private var openURL
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSpacing.xs) {
            QuickActionTile(
                title: title,
                systemImage: systemImage,
                trailingSymbol: "arrow.up.forward"
            ) {
                do {
                    errorMessage = nil
                    let preparedURL = try SettingsDirectoryOpener.prepareDirectoryForOpening(url)
                    #if canImport(AppKit)
                    if !NSWorkspace.shared.open(preparedURL) {
                        openURL(preparedURL)
                    }
                    #else
                    openURL(preparedURL)
                    #endif
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            if let errorMessage {
                InlineNoticeBanner(tone: .danger, message: errorMessage)
            }
        }
    }
}

struct SettingsForm<Content: View>: View {
    let title: String
    let subtitle: String?
    let content: Content

    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSpacing.Settings.pageSectionSpacing) {
            VStack(alignment: .leading, spacing: DesignSpacing.Settings.pageHeaderTitleSpacing) {
                Text(title)
                    .font(DesignTypography.Settings.pageTitle)
                    .textSelection(.enabled)
                if let subtitle {
                    Text(subtitle)
                        .font(DesignTypography.Settings.pageSubtitle)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, DesignSpacing.Settings.pageHeaderHorizontal)
            .padding(.top, DesignSpacing.Settings.pageHeaderTop)

            Form {
                content
            }
            .formStyle(.grouped)
        }
        .padding(.bottom, DesignSpacing.Settings.pageBottomPadding)
        .frame(maxWidth: SettingsLayoutTokens.formMaxWidth, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

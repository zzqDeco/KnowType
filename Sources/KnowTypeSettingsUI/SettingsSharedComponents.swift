import Foundation
import KnowTypeCore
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

struct SettingsSigningTrustBadge: View {
    let text: String
    let tone: SettingsSigningTrustTone

    var body: some View {
        Label(text, systemImage: symbolName)
            .font(.callout)
            .foregroundStyle(foregroundColor)
    }

    private var symbolName: String {
        switch tone {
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

    private var foregroundColor: Color {
        switch tone {
        case .verified:
            return .green
        case .info:
            return .secondary
        case .warning:
            return .orange
        case .error:
            return .red
        }
    }
}

struct AIMaintenanceControlsView: View {
    @ObservedObject var maintenanceViewModel: AIMaintenanceViewModel
    let includeDocumentEditors: Bool
    @State private var showClearConfirmation = false

    var body: some View {
        Group {
            Button {
                _ = maintenanceViewModel.openAIContextDirectory()
            } label: {
                Label(settingsString("settings.aiMaintenance.openContextDirectory"), systemImage: "folder")
            }

            if includeDocumentEditors {
                Button {
                    _ = maintenanceViewModel.openEnvironmentDocument()
                } label: {
                    Label(settingsString("settings.aiMaintenance.editEnvironmentDocument"), systemImage: "doc.text")
                }

                Button {
                    _ = maintenanceViewModel.openCorrectionDocument()
                } label: {
                    Label(
                        settingsString("settings.aiMaintenance.editCorrectionDocument"),
                        systemImage: "pencil.and.list.clipboard"
                    )
                }
            }

            Button {
                Task {
                    _ = await maintenanceViewModel.rebuildLearningSummary()
                }
            } label: {
                Label(settingsString("settings.aiMaintenance.rebuildSummary"), systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(maintenanceViewModel.isBusy)

            Button(role: .destructive) {
                showClearConfirmation = true
            } label: {
                Label(settingsString("settings.aiMaintenance.clearHistory"), systemImage: "trash")
            }
            .disabled(maintenanceViewModel.isBusy)

            if let busy = maintenanceViewModel.busyOperation {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(
                        settingsString(
                            busy == .rebuild
                                ? "settings.aiMaintenance.rebuilding"
                                : "settings.aiMaintenance.clearing"
                        )
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            } else if let statusMessage = maintenanceViewModel.statusMessage {
                Text(statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let errorMessage = maintenanceViewModel.errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .confirmationDialog(
            settingsString("settings.aiMaintenance.clear.confirm.title"),
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button(settingsString("settings.aiMaintenance.clear.confirm.action"), role: .destructive) {
                Task {
                    _ = await maintenanceViewModel.clearAcceptedLearningAndFeedback()
                }
            }
            Button(settingsString("settings.action.cancel"), role: .cancel) {}
        } message: {
            Text(settingsString("settings.aiMaintenance.clear.confirm.message"))
        }
    }
}

struct SettingsDirectoryLink: View {
    let title: String
    let systemImage: String
    let url: URL
    @Environment(\.openURL) private var openURL
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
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
            } label: {
                Label(title, systemImage: systemImage)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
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
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                if let subtitle {
                    Text(subtitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)

            Form {
                content
            }
            .formStyle(.grouped)
        }
        .padding(.bottom, 12)
        .frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

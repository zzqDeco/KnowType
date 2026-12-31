import KnowTypeDesignSystem
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

struct AdvancedDiagnosticsSettingsView: View {
    @ObservedObject var diagnosticsViewModel: InstallationDiagnosticsViewModel
    @ObservedObject var aiMaintenanceViewModel: AIMaintenanceViewModel

    @State private var didCopyDiagnosticsJSON = false
    @State private var copyFeedbackErrorMessage: String?
    @State private var copyResetTask: Task<Void, Never>?

    private let shortcutGridColumns = [
        GridItem(.adaptive(minimum: SettingsLayoutTokens.quickActionMinColumnWidth), spacing: DesignSpacing.Settings.cardGridSpacing)
    ]

    var body: some View {
        SettingsForm(title: SettingsSection.advanced.title, subtitle: settingsString("settings.advanced.subtitle")) {
            Section(settingsString("settings.advanced.section.shortcuts")) {
                LazyVGrid(columns: shortcutGridColumns, spacing: DesignSpacing.Settings.cardGridSpacing) {
                    SettingsDirectoryActionTile(
                        title: settingsString("settings.advanced.openLogs"),
                        systemImage: "doc.text.magnifyingglass",
                        url: SettingsSupportURLs.logs
                    )
                    SettingsDirectoryActionTile(
                        title: settingsString("settings.advanced.openSupportFolder"),
                        systemImage: "folder",
                        url: SettingsSupportURLs.support
                    )
                    SettingsDirectoryActionTile(
                        title: settingsString("settings.advanced.openRimeUserFolder"),
                        systemImage: "keyboard",
                        url: SettingsSupportURLs.rimeUser
                    )
                }
                .padding(.vertical, DesignSpacing.xs)
            }

            if let status = diagnosticsViewModel.status {
                if !status.failures.isEmpty {
                    Section(settingsString("settings.diagnostics.section.failures")) {
                        InlineNoticeBanner(
                            tone: .danger,
                            messages: status.failures
                        )
                    }
                }

                if !status.warnings.isEmpty {
                    Section(settingsString("settings.diagnostics.section.warnings")) {
                        InlineNoticeBanner(
                            tone: .warning,
                            messages: status.warnings
                        )
                    }
                }

                Section(settingsString("settings.diagnostics.section.install")) {
                    ForEach(status.installRows) { row in
                        if row.id == "settings.diagnostics.install.signing" {
                            LabeledContent(row.label) {
                                SettingsSigningTrustBadge(
                                    text: status.signingTrustSummary,
                                    tone: status.signingTrustTone
                                )
                            }
                        } else {
                            LabeledContent(row.label, value: row.value)
                        }
                    }
                    HStack(spacing: DesignSpacing.lg) {
                        AsyncActionButton(
                            title: settingsString("settings.diagnostics.refresh"),
                            systemImage: "arrow.clockwise",
                            isBusy: diagnosticsViewModel.isLoading
                        ) {
                            diagnosticsViewModel.triggerRefresh()
                        }

                        Button {
                            copyDiagnosticsJSON(from: status)
                        } label: {
                            Label(
                                settingsString(
                                    didCopyDiagnosticsJSON
                                        ? "settings.diagnostics.copied"
                                        : "settings.diagnostics.copyJSON"
                                ),
                                systemImage: didCopyDiagnosticsJSON ? "checkmark" : "doc.on.doc"
                            )
                        }
                    }
                    if let copyFeedbackErrorMessage {
                        InlineNoticeBanner(tone: .danger, message: copyFeedbackErrorMessage)
                    }
                }

                Section(settingsString("settings.diagnostics.section.runtime")) {
                    ForEach(status.runtimeRows) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                }

                Section(settingsString("settings.diagnostics.section.ai")) {
                    ForEach(status.aiRows) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                }

                Section(settingsString("settings.diagnostics.section.userData")) {
                    ForEach(status.userDataRows) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                }

                Section(settingsString("settings.diagnostics.section.acceptedLearning")) {
                    ForEach(status.acceptedLearningRows) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                    AIMaintenanceControlsView(
                        maintenanceViewModel: aiMaintenanceViewModel,
                        includeDocumentEditors: false
                    )
                }

                Section(settingsString("settings.diagnostics.section.acceptedFeedback")) {
                    ForEach(status.acceptedFeedbackRows) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                }

                Section(settingsString("settings.diagnostics.section.backup")) {
                    ForEach(status.backupRows) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                }
            } else {
                Section(settingsString("settings.diagnostics.section.install")) {
                    HStack(spacing: DesignSpacing.md) {
                        ProgressView()
                            .controlSize(.small)
                        Text(settingsString("settings.overview.input.checking"))
                            .foregroundStyle(.secondary)
                    }
                    AsyncActionButton(
                        title: settingsString("settings.diagnostics.refresh"),
                        systemImage: "arrow.clockwise",
                        isBusy: diagnosticsViewModel.isLoading
                    ) {
                        diagnosticsViewModel.triggerRefresh()
                    }
                }
            }

            Section(settingsString("settings.diagnostics.section.local")) {
                ForEach(DebugInstallGuidance.steps) { step in
                    InstallStepView(title: step.title, detail: step.detail)
                }
            }
        }
        .task {
            await diagnosticsViewModel.refresh()
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    private func copyDiagnosticsJSON(from status: InstallationDiagnosticsStatus) {
        copyFeedbackErrorMessage = nil
        do {
            let json = try status.formattedDiagnosticsJSON()
            #if canImport(AppKit)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(json, forType: .string)
            #endif
            didCopyDiagnosticsJSON = true
            copyResetTask?.cancel()
            copyResetTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: DesignMotion.copyFeedbackResetNanoseconds)
                guard !Task.isCancelled else {
                    return
                }
                didCopyDiagnosticsJSON = false
                copyResetTask = nil
            }
        } catch {
            copyFeedbackErrorMessage = error.localizedDescription
        }
    }
}

private struct InstallStepView: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSpacing.xs) {
            Text(title)
                .font(DesignTypography.Settings.sectionHeading)
            Text(detail)
                .font(DesignTypography.Settings.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, DesignSpacing.xxs)
    }
}

import SwiftUI

struct AdvancedDiagnosticsSettingsView: View {
    @ObservedObject var diagnosticsViewModel: InstallationDiagnosticsViewModel

    var body: some View {
        SettingsForm(title: SettingsSection.advanced.title, subtitle: settingsString("settings.advanced.subtitle")) {
            Section(settingsString("settings.advanced.section.shortcuts")) {
                SettingsDirectoryLink(
                    title: settingsString("settings.advanced.openLogs"),
                    systemImage: "doc.text.magnifyingglass",
                    url: SettingsSupportURLs.logs
                )
                SettingsDirectoryLink(
                    title: settingsString("settings.advanced.openSupportFolder"),
                    systemImage: "folder",
                    url: SettingsSupportURLs.support
                )
                SettingsDirectoryLink(
                    title: settingsString("settings.advanced.openRimeUserFolder"),
                    systemImage: "keyboard",
                    url: SettingsSupportURLs.rimeUser
                )
            }

            if let status = diagnosticsViewModel.status {
                if !status.failures.isEmpty {
                    Section(settingsString("settings.diagnostics.section.failures")) {
                        ForEach(status.failures, id: \.self) { failure in
                            Text(failure)
                                .foregroundStyle(.red)
                        }
                    }
                }

                if !status.warnings.isEmpty {
                    Section(settingsString("settings.diagnostics.section.warnings")) {
                        ForEach(status.warnings, id: \.self) { warning in
                            Text(warning)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Section(settingsString("settings.diagnostics.section.install")) {
                    ForEach(status.installRows) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                    Button {
                        diagnosticsViewModel.triggerRefresh()
                    } label: {
                        Label(settingsString("settings.diagnostics.refresh"), systemImage: "arrow.clockwise")
                    }
                    .disabled(diagnosticsViewModel.isLoading)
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
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(settingsString("settings.overview.input.checking"))
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        diagnosticsViewModel.triggerRefresh()
                    } label: {
                        Label(settingsString("settings.diagnostics.refresh"), systemImage: "arrow.clockwise")
                    }
                    .disabled(diagnosticsViewModel.isLoading)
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
    }
}

private struct InstallStepView: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
            Text(detail)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

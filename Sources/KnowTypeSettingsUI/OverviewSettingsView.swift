import SwiftUI

struct OverviewSettingsView: View {
    @ObservedObject var viewModel: ProviderProfilesViewModel
    @ObservedObject var runtimePreferencesViewModel: RuntimePreferencesViewModel
    @ObservedObject var diagnosticsViewModel: InstallationDiagnosticsViewModel
    @Binding var selectedSection: SettingsSection

    var body: some View {
        let presentation = SettingsOverviewPresentation(
            profiles: viewModel.profiles,
            runtimePreferences: runtimePreferencesViewModel.preferences,
            diagnosticsStatus: diagnosticsViewModel.status,
            isPersistenceBlocked: viewModel.isPersistenceBlocked,
            providerLoadErrorMessage: viewModel.isPersistenceBlocked ? viewModel.lastErrorMessage : nil
        )

        SettingsForm(title: presentation.title, subtitle: presentation.subtitle) {
            Section(settingsString("settings.overview.section.status")) {
                ForEach(presentation.statusRows) { row in
                    LabeledContent(row.label, value: row.value)
                }
                if let signingBadge = presentation.signingBadge {
                    LabeledContent(signingBadge.label) {
                        SettingsSigningTrustBadge(
                            text: signingBadge.text,
                            tone: signingBadge.tone
                        )
                    }
                }
                if let errorMessage = presentation.providerLoadErrorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section(settingsString("settings.overview.section.actions")) {
                Button {
                    diagnosticsViewModel.triggerRefresh()
                    selectedSection = .advanced
                } label: {
                    Label(presentation.checkInstallActionLabel, systemImage: "stethoscope")
                }
                Button {
                    selectedSection = .aiProvider
                } label: {
                    Label(presentation.configureAIActionLabel, systemImage: "sparkles")
                }
                SettingsDirectoryLink(
                    title: presentation.openRimeUserFolderActionLabel,
                    systemImage: "folder",
                    url: SettingsSupportURLs.rimeUser
                )
                SettingsDirectoryLink(
                    title: presentation.openLogsActionLabel,
                    systemImage: "doc.text.magnifyingglass",
                    url: SettingsSupportURLs.logs
                )
            }
        }
        .task {
            await diagnosticsViewModel.refreshIfNeeded()
        }
    }
}

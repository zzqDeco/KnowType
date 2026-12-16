import SwiftUI

struct OverviewSettingsView: View {
    @ObservedObject var viewModel: ProviderProfilesViewModel
    @ObservedObject var lexiconViewModel: LexiconSettingsViewModel
    @ObservedObject var runtimePreferencesViewModel: RuntimePreferencesViewModel
    @ObservedObject var diagnosticsViewModel: InstallationDiagnosticsViewModel
    @Binding var selectedSection: SettingsSection

    var body: some View {
        let presentation = SettingsOverviewPresentation(
            profiles: viewModel.profiles,
            selectedProfileID: viewModel.selectedProfileID,
            runtimePreferences: runtimePreferencesViewModel.preferences,
            totalLoadedEntryCount: lexiconViewModel.totalLoadedEntryCount,
            isLoadingLexicons: lexiconViewModel.isLoading && lexiconViewModel.lastRefreshDate == nil,
            diagnosticsStatus: diagnosticsViewModel.status
        )

        SettingsForm(title: presentation.title, subtitle: presentation.subtitle) {
            Section(settingsString("settings.overview.section.status")) {
                ForEach(presentation.statusRows) { row in
                    LabeledContent(row.label, value: row.value)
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
                Button {
                    selectedSection = .lexicons
                } label: {
                    Label(presentation.manageLexiconActionLabel, systemImage: "text.book.closed")
                }
                SettingsDirectoryLink(
                    title: presentation.openLogsActionLabel,
                    systemImage: "doc.text.magnifyingglass",
                    url: SettingsSupportURLs.logs
                )
            }
        }
        .task {
            async let diagnostics: Void = diagnosticsViewModel.refreshIfNeeded()
            async let lexicons: Void = lexiconViewModel.refreshIfNeeded()
            _ = await (diagnostics, lexicons)
        }
    }
}

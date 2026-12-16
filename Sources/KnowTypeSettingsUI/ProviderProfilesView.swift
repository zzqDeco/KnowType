import SwiftUI

public struct ProviderProfilesView: View {
    @ObservedObject private var viewModel: ProviderProfilesViewModel
    @ObservedObject private var lexiconViewModel: LexiconSettingsViewModel
    @ObservedObject private var inputModeViewModel: InputModePreferencesViewModel
    @ObservedObject private var runtimePreferencesViewModel: RuntimePreferencesViewModel
    @StateObject private var diagnosticsViewModel = InstallationDiagnosticsViewModel()
    @State private var selectedSection: SettingsSection = .overview
    @State private var searchText = ""

    public init(
        viewModel: ProviderProfilesViewModel,
        lexiconViewModel: LexiconSettingsViewModel,
        inputModeViewModel: InputModePreferencesViewModel,
        runtimePreferencesViewModel: RuntimePreferencesViewModel
    ) {
        self.viewModel = viewModel
        self.lexiconViewModel = lexiconViewModel
        self.inputModeViewModel = inputModeViewModel
        self.runtimePreferencesViewModel = runtimePreferencesViewModel
    }

    public var body: some View {
        NavigationSplitView {
            SettingsSidebarView(searchText: $searchText, selectedSection: $selectedSection)
        } detail: {
            settingsDetail(for: selectedSection)
        }
    }

    @ViewBuilder
    private func settingsDetail(for section: SettingsSection) -> some View {
        switch section {
        case .overview:
            OverviewSettingsView(
                viewModel: viewModel,
                lexiconViewModel: lexiconViewModel,
                runtimePreferencesViewModel: runtimePreferencesViewModel,
                diagnosticsViewModel: diagnosticsViewModel,
                selectedSection: $selectedSection
            )
        case .aiProvider:
            AISettingsView(
                viewModel: viewModel,
                runtimePreferencesViewModel: runtimePreferencesViewModel
            )
        case .input:
            InputExperienceSettingsView(
                inputModeViewModel: inputModeViewModel
            )
        case .candidates:
            CandidateSettingsView(viewModel: runtimePreferencesViewModel)
        case .lexicons:
            LexiconSettingsView(viewModel: lexiconViewModel)
        case .privacy:
            PrivacySettingsView(runtimePreferencesViewModel: runtimePreferencesViewModel)
        case .advanced:
            AdvancedDiagnosticsSettingsView(diagnosticsViewModel: diagnosticsViewModel)
        }
    }
}

private struct SettingsSidebarView: View {
    @Binding var searchText: String
    @Binding var selectedSection: SettingsSection

    var body: some View {
        let presentation = SettingsSidebarPresentation(searchText: searchText)

        List(selection: $selectedSection) {
            ForEach(presentation.sections) { section in
                Label(section.title, systemImage: section.systemImage)
                    .tag(section)
            }

            if presentation.sections.isEmpty {
                Text(settingsString("settings.sidebar.noMatches"))
                    .foregroundStyle(.secondary)
            }
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
        .searchable(text: $searchText, prompt: settingsString("settings.search.prompt"))
    }
}

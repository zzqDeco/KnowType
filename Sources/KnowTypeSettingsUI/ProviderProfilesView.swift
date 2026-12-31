import KnowTypeDesignSystem
import SwiftUI

public struct ProviderProfilesView: View {
    @ObservedObject private var viewModel: ProviderProfilesViewModel
    @ObservedObject private var inputModeViewModel: InputModePreferencesViewModel
    @ObservedObject private var runtimePreferencesViewModel: RuntimePreferencesViewModel
    @StateObject private var diagnosticsViewModel = InstallationDiagnosticsViewModel()
    @StateObject private var aiMaintenanceViewModel = AIMaintenanceViewModel()
    @State private var selectedSection: SettingsSection = .overview
    @State private var searchText = ""
    private let notificationCenter: NotificationCenter

    public init(
        viewModel: ProviderProfilesViewModel,
        inputModeViewModel: InputModePreferencesViewModel,
        runtimePreferencesViewModel: RuntimePreferencesViewModel
    ) {
        self.viewModel = viewModel
        self.inputModeViewModel = inputModeViewModel
        self.runtimePreferencesViewModel = runtimePreferencesViewModel
        self.notificationCenter = .default
    }

    init(
        viewModel: ProviderProfilesViewModel,
        inputModeViewModel: InputModePreferencesViewModel,
        runtimePreferencesViewModel: RuntimePreferencesViewModel,
        notificationCenter: NotificationCenter
    ) {
        self.viewModel = viewModel
        self.inputModeViewModel = inputModeViewModel
        self.runtimePreferencesViewModel = runtimePreferencesViewModel
        self.notificationCenter = notificationCenter
    }

    public var body: some View {
        NavigationSplitView {
            SettingsSidebarView(searchText: $searchText, selectedSection: $selectedSection)
        } detail: {
            settingsDetail(for: selectedSection)
        }
        .onAppear {
            let diagnostics = diagnosticsViewModel
            aiMaintenanceViewModel.onDiagnosticsShouldRefresh = { [weak diagnostics] in
                await diagnostics?.refresh()
            }
            runtimePreferencesViewModel.reload()
            inputModeViewModel.reload()
        }
        .onReceive(notificationCenter.publisher(for: KnowTypeSettingsNotifications.windowDidShow)) { _ in
            runtimePreferencesViewModel.reload()
            inputModeViewModel.reload()
            diagnosticsViewModel.triggerRefresh()
            _ = viewModel.reloadProfilesOnWindowReopen()
        }
    }

    @ViewBuilder
    private func settingsDetail(for section: SettingsSection) -> some View {
        switch section {
        case .overview:
            OverviewSettingsView(
                viewModel: viewModel,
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
                inputModeViewModel: inputModeViewModel,
                diagnosticsViewModel: diagnosticsViewModel
            )
        case .candidates:
            CandidateSettingsView(viewModel: runtimePreferencesViewModel)
        case .privacy:
            PrivacySettingsView(
                runtimePreferencesViewModel: runtimePreferencesViewModel,
                aiMaintenanceViewModel: aiMaintenanceViewModel
            )
        case .advanced:
            AdvancedDiagnosticsSettingsView(
                diagnosticsViewModel: diagnosticsViewModel,
                aiMaintenanceViewModel: aiMaintenanceViewModel
            )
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
        .navigationSplitViewColumnWidth(
            min: SettingsLayoutTokens.sidebarMinWidth,
            ideal: SettingsLayoutTokens.sidebarIdealWidth,
            max: SettingsLayoutTokens.sidebarMaxWidth
        )
        .searchable(text: $searchText, prompt: settingsString("settings.search.prompt"))
    }
}

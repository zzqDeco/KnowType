import KnowTypeDesignSystem
import SwiftUI

struct OverviewSettingsView: View {
    @ObservedObject var viewModel: ProviderProfilesViewModel
    @ObservedObject var runtimePreferencesViewModel: RuntimePreferencesViewModel
    @ObservedObject var diagnosticsViewModel: InstallationDiagnosticsViewModel
    @Binding var selectedSection: SettingsSection

    private let statusGridColumns = [
        GridItem(.adaptive(minimum: SettingsLayoutTokens.overviewCardMinColumnWidth), spacing: DesignSpacing.Settings.cardGridSpacing)
    ]

    private let actionGridColumns = [
        GridItem(.adaptive(minimum: SettingsLayoutTokens.quickActionMinColumnWidth), spacing: DesignSpacing.Settings.cardGridSpacing)
    ]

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
                LazyVGrid(columns: statusGridColumns, spacing: DesignSpacing.Settings.cardGridSpacing) {
                    ForEach(presentation.statusCards) { card in
                        OverviewStatusCard(
                            title: card.title,
                            value: card.value,
                            systemImage: card.systemImage,
                            tone: card.tone,
                            badgeText: card.badge?.text,
                            badgeSystemImage: card.badge?.tone.symbolName,
                            badgeTone: card.badge?.tone.designTone
                        )
                    }
                }
                .padding(.vertical, DesignSpacing.xs)

                if let errorMessage = presentation.providerLoadErrorMessage {
                    InlineNoticeBanner(tone: .danger, message: errorMessage)
                }
            }

            Section(settingsString("settings.overview.section.actions")) {
                LazyVGrid(columns: actionGridColumns, spacing: DesignSpacing.Settings.cardGridSpacing) {
                    QuickActionTile(
                        title: presentation.checkInstallActionLabel,
                        systemImage: "stethoscope"
                    ) {
                        diagnosticsViewModel.triggerRefresh()
                        selectedSection = .advanced
                    }

                    QuickActionTile(
                        title: presentation.configureAIActionLabel,
                        systemImage: "sparkles"
                    ) {
                        selectedSection = .aiProvider
                    }

                    SettingsDirectoryActionTile(
                        title: presentation.openRimeUserFolderActionLabel,
                        systemImage: "folder",
                        url: SettingsSupportURLs.rimeUser
                    )

                    SettingsDirectoryActionTile(
                        title: presentation.openLogsActionLabel,
                        systemImage: "doc.text.magnifyingglass",
                        url: SettingsSupportURLs.logs
                    )
                }
                .padding(.vertical, DesignSpacing.xs)
            }
        }
        .task {
            await diagnosticsViewModel.refreshIfNeeded()
        }
    }
}

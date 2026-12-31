import KnowTypeDesignSystem
import SwiftUI

/// Business-bound maintenance actions for local AI context documents, accepted learning summary, and feedback history.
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

            AsyncActionButton(
                title: settingsString("settings.aiMaintenance.rebuildSummary"),
                busyTitle: settingsString("settings.aiMaintenance.rebuilding"),
                systemImage: "arrow.triangle.2.circlepath",
                isBusy: maintenanceViewModel.busyOperation == .rebuild,
                isDisabled: maintenanceViewModel.isBusy
            ) {
                Task {
                    _ = await maintenanceViewModel.rebuildLearningSummary()
                }
            }

            AsyncActionButton(
                title: settingsString("settings.aiMaintenance.clearHistory"),
                busyTitle: settingsString("settings.aiMaintenance.clearing"),
                systemImage: "trash",
                isBusy: maintenanceViewModel.busyOperation == .clear,
                isDisabled: maintenanceViewModel.isBusy,
                role: .destructive
            ) {
                showClearConfirmation = true
            }

            if maintenanceViewModel.busyOperation == nil,
               let statusMessage = maintenanceViewModel.statusMessage {
                InlineNoticeBanner(tone: .verified, message: statusMessage)
            }

            if let errorMessage = maintenanceViewModel.errorMessage {
                InlineNoticeBanner(tone: .danger, message: errorMessage)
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

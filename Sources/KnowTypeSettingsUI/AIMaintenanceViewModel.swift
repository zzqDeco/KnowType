import Combine
import Foundation
import KnowTypeAI
import KnowTypeCore
#if canImport(AppKit)
import AppKit
#endif

public enum KnowTypeSettingsNotifications {
    public static let windowDidShow = Notification.Name(
        "com.knowtype.settings.windowDidShow"
    )
}

@MainActor
final class AIMaintenanceViewModel: ObservableObject {
    typealias MaintenanceOperation = @Sendable () throws -> AIAcceptedLearningMaintenanceStatus
    typealias DocumentPreparer = @Sendable () throws -> URL
    typealias URLOpener = @MainActor (URL) -> Bool
    typealias DiagnosticsRefresher = @MainActor () async -> Void

    enum BusyOperation: Equatable {
        case rebuild
        case clear
    }

    @Published private(set) var busyOperation: BusyOperation?
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?

    var isBusy: Bool {
        busyOperation != nil
    }

    var onDiagnosticsShouldRefresh: DiagnosticsRefresher?

    private let rebuildAction: MaintenanceOperation
    private let clearAction: MaintenanceOperation
    private let prepareContextDirectory: DocumentPreparer
    private let prepareEnvironmentDocument: DocumentPreparer
    private let prepareCorrectionDocument: DocumentPreparer
    private let openURL: URLOpener

    init(
        applicationSupportURL: URL? = nil,
        rebuildAction: MaintenanceOperation? = nil,
        clearAction: MaintenanceOperation? = nil,
        prepareContextDirectory: DocumentPreparer? = nil,
        prepareEnvironmentDocument: DocumentPreparer? = nil,
        prepareCorrectionDocument: DocumentPreparer? = nil,
        openURL: URLOpener? = nil,
        onDiagnosticsShouldRefresh: DiagnosticsRefresher? = nil
    ) {
        self.rebuildAction = rebuildAction ?? {
            let maintenance = Self.makeMaintenance(applicationSupportURL: applicationSupportURL)
            return try maintenance.rebuild()
        }
        self.clearAction = clearAction ?? {
            let maintenance = Self.makeMaintenance(applicationSupportURL: applicationSupportURL)
            return try maintenance.clear(confirm: true)
        }
        self.prepareContextDirectory = prepareContextDirectory ?? {
            let directory = Self.resolveAIDirectory(applicationSupportURL: applicationSupportURL).rootURL
            return try SettingsDirectoryOpener.prepareDirectoryForOpening(directory)
        }
        self.prepareEnvironmentDocument = prepareEnvironmentDocument ?? {
            let aiDirectory = Self.resolveAIDirectory(applicationSupportURL: applicationSupportURL)
            let store = EnvironmentDocumentStore(fileURL: aiDirectory.environmentURL)
            _ = try store.loadSnapshot()
            return aiDirectory.environmentURL
        }
        self.prepareCorrectionDocument = prepareCorrectionDocument ?? {
            let aiDirectory = Self.resolveAIDirectory(applicationSupportURL: applicationSupportURL)
            let store = CorrectionInstructionStore(fileURL: aiDirectory.correctionInstructionURL)
            _ = try store.loadSnapshot()
            return aiDirectory.correctionInstructionURL
        }
        self.openURL = openURL ?? { url in
            #if canImport(AppKit)
            return NSWorkspace.shared.open(url)
            #else
            return false
            #endif
        }
        self.onDiagnosticsShouldRefresh = onDiagnosticsShouldRefresh
    }

    @discardableResult
    func rebuildLearningSummary() async -> Bool {
        guard !isBusy else {
            return false
        }
        busyOperation = .rebuild
        statusMessage = nil
        errorMessage = nil

        let action = rebuildAction
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try action()
            }.value
            statusMessage = settingsFormat(
                "settings.aiMaintenance.rebuildSuccess",
                Int64(result.history.recordCount),
                Int64(result.feedback.history.recordCount)
            )
            await onDiagnosticsShouldRefresh?()
            busyOperation = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            busyOperation = nil
            return false
        }
    }

    @discardableResult
    func clearAcceptedLearningAndFeedback() async -> Bool {
        guard !isBusy else {
            return false
        }
        busyOperation = .clear
        statusMessage = nil
        errorMessage = nil

        let action = clearAction
        do {
            _ = try await Task.detached(priority: .userInitiated) {
                try action()
            }.value
            statusMessage = settingsString("settings.aiMaintenance.clearSuccess")
            await onDiagnosticsShouldRefresh?()
            busyOperation = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            busyOperation = nil
            return false
        }
    }

    @discardableResult
    func openAIContextDirectory() -> Bool {
        openPreparedResource(using: prepareContextDirectory)
    }

    @discardableResult
    func openEnvironmentDocument() -> Bool {
        openPreparedResource(using: prepareEnvironmentDocument)
    }

    @discardableResult
    func openCorrectionDocument() -> Bool {
        openPreparedResource(using: prepareCorrectionDocument)
    }

    private func openPreparedResource(using prepare: DocumentPreparer) -> Bool {
        errorMessage = nil
        do {
            let url = try prepare()
            let opened = openURL(url)
            if !opened {
                errorMessage = settingsFormat("settings.aiMaintenance.openFailed", url.path)
            }
            if let refresh = onDiagnosticsShouldRefresh {
                Task { @MainActor in
                    await refresh()
                }
            }
            return opened
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private nonisolated static func resolveAIDirectory(applicationSupportURL: URL?) -> AIUserDirectory {
        if let applicationSupportURL {
            return AIUserDirectory.forApplicationSupportDirectory(applicationSupportURL)
        }
        return AIUserDirectory.defaultDirectory()
    }

    private nonisolated static func makeMaintenance(applicationSupportURL: URL?) -> AIAcceptedLearningMaintenance {
        if let applicationSupportURL {
            return AIAcceptedLearningMaintenance(applicationSupportDirectory: applicationSupportURL)
        }
        return AIAcceptedLearningMaintenance()
    }
}

import Foundation
import KnowTypeCore

final class InputSelectionHistoryRuntime: @unchecked Sendable {
    private let persistence: (any InputControllerUserSelectionHistoryPersisting)?
    private let maxEntries: Int
    private var recentSelections: [String] = []

    init(
        persistence: (any InputControllerUserSelectionHistoryPersisting)? = nil,
        maxEntries: Int
    ) {
        self.persistence = persistence
        self.maxEntries = max(0, maxEntries)
    }

    var recentSelectionHistory: [String] {
        recentSelections
    }

    @discardableResult
    func recordSelection(
        _ text: String,
        rawInput: String,
        appBundleID: String?,
        schemaID: String,
        compositionID: Int
    ) -> InputRuntimeEvent? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        guard !TextProtection.requiresNoCorrection(trimmed, appBundleID: appBundleID),
              !TextProtection.requiresNoCorrection(rawInput, appBundleID: appBundleID) else {
            return nil
        }

        recordRecentSelection(trimmed)
        if let persistence {
            _ = persistence.recordSelection(
                trimmed,
                currentHistory: recentSelections,
                maxEntries: maxEntries
            )
        }
        return .candidateSelected(
            text: trimmed,
            schemaID: schemaID,
            compositionID: compositionID
        )
    }

    func flush() {
        // Persisted user-selection history is unused by the IMK hot path;
        // avoid blocking main-thread disk flushes on deactivate/close.
    }

    private func recordRecentSelection(_ text: String) {
        recentSelections.append(text)
        trimToMaxEntries(&recentSelections)
    }

    private func trimToMaxEntries(_ history: inout [String]) {
        guard maxEntries > 0 else {
            history.removeAll()
            return
        }
        if history.count > maxEntries {
            history.removeFirst(history.count - maxEntries)
        }
    }
}

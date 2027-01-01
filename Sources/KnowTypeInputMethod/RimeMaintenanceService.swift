import Foundation
import KnowTypeAI

actor RimeMaintenanceService: RimeUserDBTextSnapshotProviding, RimeUserDBTextSnapshotLocating, RimeUserDBTextSnapshotSyncScheduling {
    static let defaultSyncInterval: TimeInterval = 900

    private let snapshotProvider: any RimeUserDBTextSnapshotProviding
    private let syncInterval: TimeInterval
    private let now: @Sendable () -> Date
    private let fileModificationDate: @Sendable (URL) -> Date?
    private let canAttemptInProcessSync: @Sendable () -> Bool
    private var lastSyncAttemptBySchema: [String: Date] = [:]

    init(
        snapshotProvider: any RimeUserDBTextSnapshotProviding,
        syncInterval: TimeInterval = RimeMaintenanceService.defaultSyncInterval,
        now: @escaping @Sendable () -> Date = Date.init,
        fileModificationDate: @escaping @Sendable (URL) -> Date? = RimeMaintenanceService.defaultFileModificationDate,
        canAttemptInProcessSync: @escaping @Sendable () -> Bool = { true }
    ) {
        self.snapshotProvider = snapshotProvider
        self.syncInterval = max(0, syncInterval)
        self.now = now
        self.fileModificationDate = fileModificationDate
        self.canAttemptInProcessSync = canAttemptInProcessSync
    }

    func locateUserDBTextSnapshot(schemaID: String) async -> RimeUserDBSnapshotLocation {
        guard let locator = snapshotProvider as? any RimeUserDBTextSnapshotLocating else {
            return .unsupported
        }
        return await locator.locateUserDBTextSnapshot(schemaID: schemaID)
    }

    func shouldSyncUserDBTextSnapshot(schemaID: String, locatedURL: URL?) async -> Bool {
        guard snapshotProvider is any RimeUserDBTextSnapshotSyncing else {
            return false
        }
        return shouldAttemptSync(schemaID: schemaID, locatedURL: locatedURL)
    }

    func userDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        guard let syncingProvider = snapshotProvider as? any RimeUserDBTextSnapshotSyncing else {
            return try await existingUserDBSnapshot(schemaID: schemaID)
        }
        let location = await locateUserDBTextSnapshot(schemaID: schemaID)
        switch location {
        case .found(let url):
            guard shouldAttemptSync(schemaID: schemaID, locatedURL: url) else {
                return try await existingUserDBSnapshot(schemaID: schemaID)
            }
            lastSyncAttemptBySchema[schemaID] = now()
            do {
                return try await syncingProvider.syncedUserDBTextSnapshot(schemaID: schemaID)
            } catch {
                return try await existingUserDBSnapshot(schemaID: schemaID)
            }
        case .notFound:
            guard shouldAttemptSync(schemaID: schemaID, locatedURL: nil) else {
                return try await existingUserDBSnapshot(schemaID: schemaID)
            }
            lastSyncAttemptBySchema[schemaID] = now()
            return try await syncingProvider.syncedUserDBTextSnapshot(schemaID: schemaID)
        case .unsupported:
            do {
                let existing = try await existingUserDBSnapshot(schemaID: schemaID)
                guard isSnapshotStale(modifiedAt: existing.modifiedAt),
                      canAttemptInProcessSync(),
                      canAttemptSyncNow(schemaID: schemaID) else {
                    return existing
                }
                lastSyncAttemptBySchema[schemaID] = now()
                do {
                    return try await syncingProvider.syncedUserDBTextSnapshot(schemaID: schemaID)
                } catch {
                    return existing
                }
            } catch {
                guard canAttemptInProcessSync(),
                      canAttemptSyncNow(schemaID: schemaID) else {
                    throw error
                }
                lastSyncAttemptBySchema[schemaID] = now()
                return try await syncingProvider.syncedUserDBTextSnapshot(schemaID: schemaID)
            }
        }
    }

    func existingUserDBSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        try await snapshotProvider.userDBTextSnapshot(schemaID: schemaID)
    }

    private func shouldAttemptSync(schemaID: String, locatedURL: URL?) -> Bool {
        guard canAttemptInProcessSync(),
              canAttemptSyncNow(schemaID: schemaID) else {
            return false
        }
        guard let locatedURL else {
            return true
        }
        return isSnapshotStale(modifiedAt: fileModificationDate(locatedURL))
    }

    private func canAttemptSyncNow(schemaID: String) -> Bool {
        guard let lastAttempt = lastSyncAttemptBySchema[schemaID] else {
            return true
        }
        let elapsed = now().timeIntervalSince(lastAttempt)
        return elapsed < 0 || elapsed >= syncInterval
    }

    private func isSnapshotStale(modifiedAt: Date?) -> Bool {
        guard let modifiedAt else {
            return true
        }
        let age = now().timeIntervalSince(modifiedAt)
        return age >= syncInterval
    }

    private static func defaultFileModificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }
}

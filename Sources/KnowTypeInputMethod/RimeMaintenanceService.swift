import Foundation
import KnowTypeAI

actor RimeMaintenanceService: RimeUserDBTextSnapshotProviding, RimeUserDBTextSnapshotLocating {
    private let snapshotProvider: any RimeUserDBTextSnapshotProviding

    init(snapshotProvider: any RimeUserDBTextSnapshotProviding) {
        self.snapshotProvider = snapshotProvider
    }

    func locateUserDBTextSnapshot(schemaID: String) async -> RimeUserDBSnapshotLocation {
        guard let locator = snapshotProvider as? any RimeUserDBTextSnapshotLocating else {
            return .unsupported
        }
        return await locator.locateUserDBTextSnapshot(schemaID: schemaID)
    }

    func userDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        try await existingUserDBSnapshot(schemaID: schemaID)
    }

    func existingUserDBSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        try await snapshotProvider.userDBTextSnapshot(schemaID: schemaID)
    }
}

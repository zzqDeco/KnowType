import Foundation
import KnowTypeAI

actor RimeMaintenanceService: RimeUserDBTextSnapshotProviding {
    private let snapshotProvider: any RimeUserDBTextSnapshotProviding

    init(snapshotProvider: any RimeUserDBTextSnapshotProviding) {
        self.snapshotProvider = snapshotProvider
    }

    func userDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        try await existingUserDBSnapshot(schemaID: schemaID)
    }

    func existingUserDBSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        try await snapshotProvider.userDBTextSnapshot(schemaID: schemaID)
    }
}

import Foundation
import KnowTypeProviders
import SwiftUI

public struct KnowTypeSettingsRootView: View {
    private enum Ownership {
        case owned
        case injected(
            viewModel: ProviderProfilesViewModel,
            runtimePreferencesViewModel: RuntimePreferencesViewModel,
            inputModeViewModel: InputModePreferencesViewModel
        )
    }

    private let ownership: Ownership

    public init() {
        self.ownership = .owned
    }

    public init(
        viewModel: ProviderProfilesViewModel,
        runtimePreferencesViewModel: RuntimePreferencesViewModel,
        inputModeViewModel: InputModePreferencesViewModel
    ) {
        self.ownership = .injected(
            viewModel: viewModel,
            runtimePreferencesViewModel: runtimePreferencesViewModel,
            inputModeViewModel: inputModeViewModel
        )
    }

    public var body: some View {
        switch ownership {
        case .owned:
            OwnedSettingsRootView()
        case .injected(
            let viewModel,
            let runtimePreferencesViewModel,
            let inputModeViewModel
        ):
            ProviderProfilesView(
                viewModel: viewModel,
                inputModeViewModel: inputModeViewModel,
                runtimePreferencesViewModel: runtimePreferencesViewModel
            )
        }
    }

    @MainActor
    fileprivate static func makeProviderProfilesViewModel() -> ProviderProfilesViewModel {
        #if canImport(Security)
        let secretStore: any SecretStore = KeychainSecretStore()
        #else
        let secretStore: any SecretStore = InMemorySecretStore()
        #endif
        return ProviderProfilesViewModel(
            profileStore: RetryableDefaultProviderProfileStore(),
            secretStore: secretStore
        )
    }
}

private struct OwnedSettingsRootView: View {
    @StateObject private var viewModel = KnowTypeSettingsRootView.makeProviderProfilesViewModel()
    @StateObject private var runtimePreferencesViewModel = RuntimePreferencesViewModel()
    @StateObject private var inputModeViewModel = InputModePreferencesViewModel()

    var body: some View {
        ProviderProfilesView(
            viewModel: viewModel,
            inputModeViewModel: inputModeViewModel,
            runtimePreferencesViewModel: runtimePreferencesViewModel
        )
    }
}

final class RetryableDefaultProviderProfileStore: ProviderProfileStore, @unchecked Sendable {
    private let makeStore: @Sendable () throws -> any ProviderProfileStore
    private let lock = NSLock()
    private var cachedStore: (any ProviderProfileStore)?

    init(
        makeStore: @escaping @Sendable () throws -> any ProviderProfileStore = {
            try FileProviderProfileStore.defaultStore()
        }
    ) {
        self.makeStore = makeStore
    }

    private func resolveStore() throws -> any ProviderProfileStore {
        lock.lock()
        if let cachedStore {
            lock.unlock()
            return cachedStore
        }
        lock.unlock()

        let created = try makeStore()
        lock.lock()
        if let existing = cachedStore {
            lock.unlock()
            return existing
        }
        cachedStore = created
        lock.unlock()
        return created
    }

    func resolveFileStore() throws -> FileProviderProfileStore? {
        try resolveStore() as? FileProviderProfileStore
    }

    func loadProfiles() throws -> ProviderProfilesFile {
        try resolveStore().loadProfiles()
    }

    func withSharedLock<T>(_ body: (ProviderProfilesFile) throws -> T) throws -> T {
        try resolveStore().withSharedLock(body)
    }

    func saveProfiles(_ profiles: ProviderProfilesFile) throws {
        try resolveStore().saveProfiles(profiles)
    }

    func transactProfiles(
        expectedRevision: UInt64,
        _ mutation: (ProviderProfilesFile) throws -> ProviderProfilesFile
    ) throws -> ProviderProfilesFile {
        try resolveStore().transactProfiles(expectedRevision: expectedRevision, mutation)
    }

    func transactProfiles(
        expectedRevision: UInt64,
        _ mutation: (ProviderProfilesFile) throws -> ProviderProfilesFile,
        onCommitFailure: () -> Void
    ) throws -> ProviderProfilesFile {
        try resolveStore().transactProfiles(
            expectedRevision: expectedRevision,
            mutation,
            onCommitFailure: onCommitFailure
        )
    }

    func deleteSecretIfUnreferenced(
        _ secretName: String,
        from secretStore: any SecretStore
    ) throws {
        try resolveStore().deleteSecretIfUnreferenced(secretName, from: secretStore)
    }
}

struct FailingProviderProfileStoreError: Error, CustomStringConvertible, LocalizedError {
    let description: String

    var errorDescription: String? {
        description
    }
}

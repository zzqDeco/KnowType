import KnowTypeProviders
import SwiftUI

public struct KnowTypeSettingsRootView: View {
    private enum Ownership {
        case owned
        case injected(
            viewModel: ProviderProfilesViewModel,
            runtimePreferencesViewModel: RuntimePreferencesViewModel,
            lexiconViewModel: LexiconSettingsViewModel,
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
        lexiconViewModel: LexiconSettingsViewModel,
        inputModeViewModel: InputModePreferencesViewModel
    ) {
        self.ownership = .injected(
            viewModel: viewModel,
            runtimePreferencesViewModel: runtimePreferencesViewModel,
            lexiconViewModel: lexiconViewModel,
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
            let lexiconViewModel,
            let inputModeViewModel
        ):
            ProviderProfilesView(
                viewModel: viewModel,
                lexiconViewModel: lexiconViewModel,
                inputModeViewModel: inputModeViewModel,
                runtimePreferencesViewModel: runtimePreferencesViewModel
            )
        }
    }

    @MainActor
    fileprivate static func makeProviderProfilesViewModel() -> ProviderProfilesViewModel {
        do {
            return try ProviderProfilesViewModel()
        } catch {
            return ProviderProfilesViewModel(
                profileStore: FailingProviderProfileStore(errorDescription: error.localizedDescription),
                secretStore: InMemorySecretStore()
            )
        }
    }
}

private struct OwnedSettingsRootView: View {
    @StateObject private var viewModel = KnowTypeSettingsRootView.makeProviderProfilesViewModel()
    @StateObject private var runtimePreferencesViewModel = RuntimePreferencesViewModel()
    @StateObject private var lexiconViewModel = LexiconSettingsViewModel()
    @StateObject private var inputModeViewModel = InputModePreferencesViewModel()

    var body: some View {
        ProviderProfilesView(
            viewModel: viewModel,
            lexiconViewModel: lexiconViewModel,
            inputModeViewModel: inputModeViewModel,
            runtimePreferencesViewModel: runtimePreferencesViewModel
        )
    }
}

private struct FailingProviderProfileStore: ProviderProfileStore {
    let errorDescription: String

    func loadProfiles() throws -> ProviderProfilesFile {
        throw FailingProviderProfileStoreError(description: errorDescription)
    }

    func saveProfiles(_ profiles: ProviderProfilesFile) throws {
        throw FailingProviderProfileStoreError(description: errorDescription)
    }
}

struct FailingProviderProfileStoreError: Error, CustomStringConvertible, LocalizedError {
    let description: String

    var errorDescription: String? {
        description
    }
}

import XCTest
import KnowTypeCore
@testable import KnowTypeSettingsUI

final class InputModePreferencesViewModelTests: XCTestCase {
    @MainActor
    func testViewModelLoadsStoredPreferences() throws {
        let store = makeStore()
        var preferences = InputModePreferences.standard
        preferences.globalSymbolWidth = .fullWidth
        try store.savePreferences(preferences)

        let viewModel = InputModePreferencesViewModel(store: store)

        XCTAssertEqual(viewModel.preferences.globalSymbolWidth, .fullWidth)
    }

    @MainActor
    func testViewModelPersistsUpdates() {
        let store = makeStore()
        let viewModel = InputModePreferencesViewModel(store: store)

        viewModel.setGlobalSymbolWidth(.fullWidth)

        XCTAssertNil(viewModel.lastErrorMessage)
        XCTAssertEqual(store.loadPreferences().globalSymbolWidth, .fullWidth)
        XCTAssertEqual(viewModel.preferences.globalSymbolWidth, .fullWidth)
    }

    @MainActor
    func testViewModelResetsToDefaults() {
        let store = makeStore()
        let viewModel = InputModePreferencesViewModel(store: store)
        viewModel.setGlobalSymbolWidth(.fullWidth)

        viewModel.resetToDefaults()

        XCTAssertEqual(viewModel.preferences, .standard)
        XCTAssertEqual(viewModel.preferences.defaultState.punctuationMode, .chinese)
        XCTAssertEqual(viewModel.preferences.defaultState.symbolWidth, .halfWidth)
        XCTAssertEqual(viewModel.preferences.codeAppState.textMode, .ascii)
        XCTAssertEqual(viewModel.preferences.codeAppState.punctuationMode, .english)
        XCTAssertEqual(viewModel.preferences.codeAppState.symbolWidth, .halfWidth)
        XCTAssertEqual(store.loadPreferences(), .standard)
    }

    @MainActor
    func testViewModelReloadsOnUserDefaultsDidChangeNotification() throws {
        let store = makeStore()
        let center = NotificationCenter()
        let viewModel = InputModePreferencesViewModel(store: store, notificationCenter: center)
        XCTAssertEqual(viewModel.preferences.globalSymbolWidth, .halfWidth)

        var external = viewModel.preferences
        external.globalSymbolWidth = .fullWidth
        try store.savePreferences(external)

        center.post(name: UserDefaults.didChangeNotification, object: nil)
        XCTAssertEqual(viewModel.preferences.globalSymbolWidth, .fullWidth)
    }

    @MainActor
    func testViewModelKeepsPreviousPreferencesWhenSaveThrows() {
        let store = ThrowingInputModePreferenceStore(
            preferences: .standard,
            error: NSError(domain: "test", code: 2, userInfo: [NSLocalizedDescriptionKey: "write failed"])
        )
        let viewModel = InputModePreferencesViewModel(store: store, notificationCenter: NotificationCenter())

        viewModel.setGlobalSymbolWidth(.fullWidth)

        XCTAssertEqual(viewModel.preferences.globalSymbolWidth, .halfWidth)
        XCTAssertEqual(viewModel.lastErrorMessage, "write failed")
    }

    private func makeStore() -> UserDefaultsInputModePreferenceStore {
        let suiteName = "KnowTypeInputModePreferencesViewModelTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return UserDefaultsInputModePreferenceStore(defaults: defaults)
    }
}

private final class ThrowingInputModePreferenceStore: InputModePreferenceStore, @unchecked Sendable {
    var preferences: InputModePreferences
    let error: Error

    init(preferences: InputModePreferences, error: Error) {
        self.preferences = preferences
        self.error = error
    }

    func loadPreferences() -> InputModePreferences {
        preferences
    }

    func savePreferences(_ preferences: InputModePreferences) throws {
        throw error
    }
}

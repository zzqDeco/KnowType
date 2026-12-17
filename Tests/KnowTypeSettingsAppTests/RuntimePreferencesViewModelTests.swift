import XCTest
import KnowTypeCore
@testable import KnowTypeSettingsUI

final class RuntimePreferencesViewModelTests: XCTestCase {
    @MainActor
    func testViewModelLoadsStoredPreferences() throws {
        let store = makeStore()
        let preferences = InputMethodRuntimePreferences(
            candidatePageSize: 6,
            candidateLayoutMode: .verticalPreferred,
            cloudContinuationEnabled: false
        )
        try store.savePreferences(preferences)

        let viewModel = RuntimePreferencesViewModel(store: store)

        XCTAssertEqual(viewModel.preferences, preferences)
    }

    @MainActor
    func testViewModelPersistsUpdates() {
        let store = makeStore()
        let viewModel = RuntimePreferencesViewModel(store: store)

        viewModel.setCandidatePageSize(6)
        viewModel.setCandidateLayoutMode(.verticalPreferred)
        viewModel.setCloudContinuationEnabled(false)

        XCTAssertNil(viewModel.lastErrorMessage)
        XCTAssertEqual(store.loadPreferences(), viewModel.preferences)
        XCTAssertEqual(store.loadPreferences().candidatePageSize, 6)
        XCTAssertEqual(store.loadPreferences().candidateLayoutMode, .verticalPreferred)
        XCTAssertFalse(store.loadPreferences().cloudContinuationEnabled)
    }

    @MainActor
    func testViewModelResetsToDefaults() {
        let store = makeStore()
        let viewModel = RuntimePreferencesViewModel(store: store)
        viewModel.setCloudContinuationEnabled(false)

        viewModel.resetToDefaults()

        XCTAssertEqual(viewModel.preferences, .standard)
        XCTAssertEqual(store.loadPreferences(), .standard)
    }

    @MainActor
    func testViewModelReloadsOnUserDefaultsDidChangeNotification() throws {
        let store = makeStore()
        let center = NotificationCenter()
        let viewModel = RuntimePreferencesViewModel(store: store, notificationCenter: center)
        XCTAssertTrue(viewModel.preferences.cloudContinuationEnabled)

        var external = viewModel.preferences
        external.cloudContinuationEnabled = false
        try store.savePreferences(external)

        center.post(name: UserDefaults.didChangeNotification, object: nil)
        XCTAssertFalse(viewModel.preferences.cloudContinuationEnabled)
    }

    @MainActor
    func testViewModelKeepsPreviousPreferencesWhenSaveThrows() {
        let store = ThrowingRuntimePreferenceStore(
            preferences: .standard,
            error: NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "disk full"])
        )
        let viewModel = RuntimePreferencesViewModel(store: store, notificationCenter: NotificationCenter())

        viewModel.setCloudContinuationEnabled(false)

        XCTAssertTrue(viewModel.preferences.cloudContinuationEnabled)
        XCTAssertEqual(viewModel.lastErrorMessage, "disk full")
    }

    private func makeStore() -> UserDefaultsInputMethodRuntimePreferenceStore {
        let suiteName = "KnowTypeRuntimePreferencesViewModelTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return UserDefaultsInputMethodRuntimePreferenceStore(defaults: defaults)
    }
}

private final class ThrowingRuntimePreferenceStore: InputMethodRuntimePreferenceStore, @unchecked Sendable {
    var preferences: InputMethodRuntimePreferences
    let error: Error

    init(preferences: InputMethodRuntimePreferences, error: Error) {
        self.preferences = preferences
        self.error = error
    }

    func loadPreferences() -> InputMethodRuntimePreferences {
        preferences
    }

    func savePreferences(_ preferences: InputMethodRuntimePreferences) throws {
        throw error
    }
}

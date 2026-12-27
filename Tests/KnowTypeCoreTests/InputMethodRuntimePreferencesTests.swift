import XCTest
@testable import KnowTypeCore

final class InputMethodRuntimePreferencesTests: XCTestCase {
    func testDefaultPreferencesUseAdaptiveSixCandidatePage() {
        let preferences = InputMethodRuntimePreferences.standard

        XCTAssertEqual(preferences.candidateLayoutMode, .adaptive)
        XCTAssertEqual(preferences.candidatePageSize, 6)
        XCTAssertEqual(preferences.effectiveCandidatePageSize, 6)
    }

    func testAdaptiveEffectivePageSizeCapsSavedNineAtSix() {
        let preferences = InputMethodRuntimePreferences(
            candidatePageSize: 9,
            candidateLayoutMode: .adaptive
        )

        XCTAssertEqual(preferences.candidatePageSize, 9)
        XCTAssertEqual(preferences.effectiveCandidatePageSize, 6)
    }

    func testVerticalEffectivePageSizeUsesSavedPageSize() {
        let preferences = InputMethodRuntimePreferences(
            candidatePageSize: 9,
            candidateLayoutMode: .verticalPreferred
        )

        XCTAssertEqual(preferences.effectiveCandidatePageSize, 9)
    }

    func testUserDefaultsStorePersistsRuntimePreferences() throws {
        let store = makeStore()
        let preferences = InputMethodRuntimePreferences(
            candidatePageSize: 6,
            candidateLayoutMode: .verticalPreferred,
            cloudContinuationEnabled: false
        )

        try store.savePreferences(preferences)

        XCTAssertEqual(store.loadPreferences(), preferences)
    }

    func testPreferencesClampOutOfRangeValues() {
        let preferences = InputMethodRuntimePreferences(
            candidatePageSize: 99
        )

        XCTAssertEqual(preferences.candidatePageSize, 9)
    }

    func testStoreFallsBackForInvalidRawValues() {
        let suiteName = "KnowTypeInputMethodRuntimePreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("unknown", forKey: "runtime.candidates.layoutMode")
        defaults.set("invalid", forKey: "runtime.candidates.pageSize")
        defaults.set("unknown", forKey: "runtime.ai.cloudContinuationEnabled")
        let store = UserDefaultsInputMethodRuntimePreferenceStore(defaults: defaults)

        XCTAssertEqual(store.loadPreferences(), .standard)
    }

    func testMutablePropertiesAndCodableDecodingClampOutOfRangeValues() throws {
        var preferences = InputMethodRuntimePreferences.standard
        preferences.candidatePageSize = -5
        XCTAssertEqual(preferences.candidatePageSize, 1)
        preferences.candidatePageSize = 50
        XCTAssertEqual(preferences.candidatePageSize, 9)

        let json = """
        {
          "inputScheme": "xiaohe",
          "candidatePageSize": -10,
          "candidateLayoutMode": "verticalPreferred",
          "cloudContinuationEnabled": false,
          "localContinuationEnabledWhenNoProvider": false,
          "continuationLengthLevel": "short",
          "maxContinuationCandidates": 42
        }
        """
        let decoded = try JSONDecoder().decode(InputMethodRuntimePreferences.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.candidatePageSize, 1)
        XCTAssertEqual(decoded.candidateLayoutMode, .verticalPreferred)
        XCTAssertFalse(decoded.cloudContinuationEnabled)
    }

    func testStoreRejectsWrongUserDefaultsValueTypesAndFallsBackToStandard() {
        let suiteName = "KnowTypeInputMethodRuntimePreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsInputMethodRuntimePreferenceStore(defaults: defaults)

        // Wrong types: int for string, string/float for int, string/int for bool.
        defaults.set(123, forKey: "runtime.candidates.layoutMode")
        defaults.set("not-a-number", forKey: "runtime.candidates.pageSize")
        defaults.set("not-a-bool", forKey: "runtime.ai.cloudContinuationEnabled")
        XCTAssertEqual(store.loadPreferences(), .standard)

        defaults.set(true, forKey: "runtime.candidates.layoutMode")
        defaults.set(3.5, forKey: "runtime.candidates.pageSize")
        defaults.set(0, forKey: "runtime.ai.cloudContinuationEnabled")
        XCTAssertEqual(store.loadPreferences(), .standard)

        // Boolean stored in integer key and float stored in boolean key must also fall back to standard.
        defaults.set(true, forKey: "runtime.candidates.pageSize")
        defaults.set(0.0, forKey: "runtime.ai.cloudContinuationEnabled")
        XCTAssertEqual(store.loadPreferences().candidatePageSize, InputMethodRuntimePreferences.standard.candidatePageSize)
        XCTAssertEqual(store.loadPreferences(), .standard)
    }

    private func makeStore() -> UserDefaultsInputMethodRuntimePreferenceStore {
        let suiteName = "KnowTypeInputMethodRuntimePreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return UserDefaultsInputMethodRuntimePreferenceStore(defaults: defaults)
    }
}

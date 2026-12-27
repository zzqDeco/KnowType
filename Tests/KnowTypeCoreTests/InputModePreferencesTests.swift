import XCTest
@testable import KnowTypeCore

final class InputModePreferencesTests: XCTestCase {
    func testStandardPreferencesDefaultToHalfWidthGlobalSymbolWidth() {
        XCTAssertEqual(InputModePreferences.standard.globalSymbolWidth, .halfWidth)
    }

    func testUserDefaultsStoreReturnsStandardPreferencesWhenUnset() {
        let suiteName = "KnowTypeInputModePreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsInputModePreferenceStore(defaults: defaults)

        XCTAssertEqual(store.loadPreferences(), .standard)
    }

    func testUserDefaultsStorePersistsGlobalSymbolWidth() throws {
        let suiteName = "KnowTypeInputModePreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsInputModePreferenceStore(defaults: defaults)
        let preferences = InputModePreferences(globalSymbolWidth: .fullWidth)

        try store.savePreferences(preferences)

        XCTAssertEqual(defaults.string(forKey: "input.global.symbolWidth"), "fullWidth")
        XCTAssertEqual(store.loadPreferences(), preferences)
        XCTAssertNil(defaults.string(forKey: "input.default.punctuationMode"))
        XCTAssertNil(defaults.string(forKey: "input.codeApp.punctuationMode"))
    }

    func testUserDefaultsStoreMigratesLegacyDefaultWidth() {
        let suiteName = "KnowTypeInputModePreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("fullWidth", forKey: "input.default.symbolWidth")
        defaults.set("halfWidth", forKey: "input.codeApp.symbolWidth")
        let store = UserDefaultsInputModePreferenceStore(defaults: defaults)

        XCTAssertEqual(store.loadPreferences().globalSymbolWidth, .fullWidth)
    }

    func testGlobalWidthTakesPrecedenceAndLeavesLegacyKeysUntouched() throws {
        let suiteName = "KnowTypeInputModePreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("fullWidth", forKey: "input.global.symbolWidth")
        defaults.set("halfWidth", forKey: "input.default.symbolWidth")
        defaults.set("english", forKey: "input.default.punctuationMode")
        defaults.set("chinese", forKey: "input.codeApp.textMode")
        let store = UserDefaultsInputModePreferenceStore(defaults: defaults)

        var preferences = store.loadPreferences()
        XCTAssertEqual(preferences.globalSymbolWidth, .fullWidth)

        preferences.globalSymbolWidth = .halfWidth
        try store.savePreferences(preferences)

        XCTAssertEqual(defaults.string(forKey: "input.global.symbolWidth"), "halfWidth")
        XCTAssertEqual(defaults.string(forKey: "input.default.symbolWidth"), "halfWidth")
        XCTAssertEqual(defaults.string(forKey: "input.default.punctuationMode"), "english")
        XCTAssertEqual(defaults.string(forKey: "input.codeApp.textMode"), "chinese")
    }

    func testUserDefaultsStoreIgnoresInvalidRawValues() {
        let suiteName = "KnowTypeInputModePreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("invalid", forKey: "input.global.symbolWidth")
        defaults.set("invalid", forKey: "input.default.symbolWidth")
        let store = UserDefaultsInputModePreferenceStore(defaults: defaults)

        XCTAssertEqual(store.loadPreferences(), .standard)
    }
}

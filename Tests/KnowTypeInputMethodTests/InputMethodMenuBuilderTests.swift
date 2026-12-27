#if canImport(AppKit)
import AppKit
import KnowTypeCore
import KnowTypeSettingsUI
@testable import KnowTypeInputMethod
import XCTest

@MainActor
final class InputMethodMenuBuilderTests: XCTestCase {
    func testDescriptorsMatchNativeInputMethodMenuOrder() {
        let descriptors = KnowTypeInputMethodMenuBuilder.descriptors(
            runtimePreferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        )

        XCTAssertEqual(
            descriptors.map(\.kind),
            [
                .aiContinuation,
                .modeStatus,
                .separator,
                .openLogs,
                .openSupportFolder,
                .openRimeUserFolder,
                .separator,
                .settings,
                .about
            ]
        )
        XCTAssertEqual(descriptors[0].title, "AI 续写")
        XCTAssertEqual(descriptors[0].stateRawValue, NSControl.StateValue.on.rawValue)
        XCTAssertEqual(descriptors[0].actionSelectorName, "toggleAIContinuation:")
        XCTAssertEqual(descriptors[1].title, "中文输入 · 中文标点 · 半角")
        XCTAssertNil(descriptors[1].actionSelectorName)
        XCTAssertEqual(descriptors[7].title, "KnowType 设置...")
        XCTAssertEqual(descriptors[7].actionSelectorName, "showPreferences:")
        XCTAssertEqual(descriptors[7].keyEquivalent, "")
        XCTAssertEqual(descriptors.filter(\.isSeparator).count, 2)
    }

    func testDescriptorsCanShowAsciiEnglishFullWidthModeStatus() {
        let descriptors = KnowTypeInputMethodMenuBuilder.descriptors(
            runtimePreferences: InputMethodRuntimePreferences(),
            inputModeState: InputModeState(
                textMode: .ascii,
                punctuationMode: .english,
                symbolWidth: .fullWidth
            )
        )

        XCTAssertEqual(descriptors[1].kind, .modeStatus)
        XCTAssertEqual(descriptors[1].title, "ASCII 输入 · 英文标点 · 全角")
    }

    func testDescriptorsCanShowManualEnglishPunctuationWhileTextModeIsChinese() {
        let descriptors = KnowTypeInputMethodMenuBuilder.descriptors(
            runtimePreferences: InputMethodRuntimePreferences(),
            inputModeState: InputModeState(
                textMode: .chinese,
                punctuationMode: .english,
                symbolWidth: .halfWidth
            )
        )

        XCTAssertEqual(descriptors[1].title, "中文输入 · 英文标点 · 半角")
    }

    func testMenuItemsUseExpectedSelectorsAndNoBareCharacterShortcut() throws {
        let menu = KnowTypeInputMethodMenuBuilder.makeMenu(
            target: NSObject(),
            runtimePreferences: InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        )

        let titles = menu.items.map(\.title)
        XCTAssertEqual(
            titles,
            [
                "AI 续写",
                "中文输入 · 中文标点 · 半角",
                "",
                "打开日志...",
                "打开支持目录...",
                "打开 Rime 用户目录...",
                "",
                "KnowType 设置...",
                "关于 KnowType..."
            ]
        )
        XCTAssertEqual(menu.items[0].state, .off)
        XCTAssertEqual(NSStringFromSelector(try XCTUnwrap(menu.items[0].action)), "toggleAIContinuation:")
        XCTAssertFalse(menu.items[1].isEnabled)

        let settingsItem = try XCTUnwrap(menu.items.first { $0.title == "KnowType 设置..." })
        XCTAssertEqual(NSStringFromSelector(try XCTUnwrap(settingsItem.action)), "showPreferences:")
        XCTAssertEqual(settingsItem.keyEquivalent, "")
    }

    func testAIContinuationTogglePersistsRuntimePreference() throws {
        let suiteName = "KnowTypeInputMethodMenuBuilderTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsInputMethodRuntimePreferenceStore(defaults: defaults)
        try store.savePreferences(InputMethodRuntimePreferences(cloudContinuationEnabled: true))

        let preferences = try KnowTypeInputMethodMenuBuilder.toggleAIContinuation(in: store)

        XCTAssertFalse(preferences.cloudContinuationEnabled)
        XCTAssertFalse(store.loadPreferences().cloudContinuationEnabled)
    }

    func testPreferencesWindowUsesNativeSettingsWindowConfiguration() throws {
        let controller = KnowTypePreferencesWindowController(
            rootView: makeInMemorySettingsRootView()
        )
        let window = try XCTUnwrap(controller.window)

        XCTAssertEqual(window.title, SettingsLocalization.string("settings.window.title"))
        XCTAssertGreaterThanOrEqual(window.minSize.width, 840)
        XCTAssertGreaterThanOrEqual(window.minSize.height, 560)
        XCTAssertEqual(window.tabbingMode, .disallowed)
        XCTAssertNotNil(window.contentView)
        if #available(macOS 11.0, *) {
            XCTAssertEqual(window.toolbarStyle, .unified)
        }
    }

    func testApplicationMainMenuIncludesStandardAppEditAndWindowShortcuts() throws {
        let mainMenu = KnowTypeApplicationMainMenuBuilder.makeMainMenu()
        XCTAssertEqual(mainMenu.items.count, 3)

        let appMenu = try XCTUnwrap(mainMenu.items[0].submenu)
        let quitItem = try XCTUnwrap(appMenu.items.first { $0.keyEquivalent == "q" })
        XCTAssertEqual(NSStringFromSelector(try XCTUnwrap(quitItem.action)), "terminate:")

        let editMenu = try XCTUnwrap(mainMenu.items[1].submenu)
        let editItemsByKey = Dictionary(
            uniqueKeysWithValues: editMenu.items
                .filter { !$0.isSeparatorItem }
                .map { ($0.keyEquivalent, $0) }
        )
        let expectedEditSelectors: [(key: String, selector: String)] = [
            ("z", "undo:"),
            ("Z", "redo:"),
            ("x", "cut:"),
            ("c", "copy:"),
            ("v", "paste:"),
            ("a", "selectAll:")
        ]
        for expected in expectedEditSelectors {
            let item = try XCTUnwrap(editItemsByKey[expected.key], "Missing Edit menu item for key \(expected.key)")
            XCTAssertEqual(NSStringFromSelector(try XCTUnwrap(item.action)), expected.selector)
            XCTAssertNil(item.target, "Edit menu item \(expected.selector) must target First Responder")
        }

        let windowMenu = try XCTUnwrap(mainMenu.items[2].submenu)
        let closeItem = try XCTUnwrap(windowMenu.items.first { $0.keyEquivalent == "w" })
        XCTAssertEqual(NSStringFromSelector(try XCTUnwrap(closeItem.action)), "performClose:")
        XCTAssertNil(closeItem.target)
    }

    func testPreferencesWindowPostsWindowDidShowNotificationOnShowAndReopen() throws {
        final class Counter: @unchecked Sendable {
            var count = 0
        }
        let center = NotificationCenter()
        let controller = KnowTypePreferencesWindowController(
            rootView: makeInMemorySettingsRootView(),
            notificationCenter: center
        )
        let counter = Counter()
        let token = center.addObserver(
            forName: KnowTypeSettingsNotifications.windowDidShow,
            object: controller.window,
            queue: nil
        ) { _ in
            counter.count += 1
        }
        defer { center.removeObserver(token) }

        controller.showWindow(nil)
        controller.showWindow(nil)

        XCTAssertEqual(counter.count, 2)
        controller.close()
    }

    func testSavingSettingsImmediatelySyncsInputModeAndRuntimePreferencesToCoordinator() throws {
        let center = NotificationCenter()
        let suiteName = "KnowTypeLiveSyncTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let inputModeStore = UserDefaultsInputModePreferenceStore(defaults: defaults)
        let runtimeStore = UserDefaultsInputMethodRuntimePreferenceStore(defaults: defaults)
        let inputModeViewModel = InputModePreferencesViewModel(store: inputModeStore, notificationCenter: center)
        let runtimeViewModel = RuntimePreferencesViewModel(store: runtimeStore, notificationCenter: center)

        let client = FakeInputControllerClient()
        let host = FakeInputControllerHost()
        host.currentClientValue = client
        let coordinator = InputControllerCoordinator(
            provider: nil,
            inputModePreferenceStore: inputModeStore,
            runtimePreferenceStore: runtimeStore,
            initialAppBundleID: client.bundleIdentifier,
            conversionEngine: FixtureNativeConversionEngine(),
            host: host,
            anchorResolver: CandidateAnchorResolver(
                screenProvider: FixedInputControllerScreenProvider(),
                accessibilityProvider: NoopAccessibilityAnchorProvider(),
                traceEnabled: false
            ),
            enablesAsyncSuggestionRefresh: false,
            notificationCenter: center
        )

        XCTAssertEqual(coordinator.currentInputModeState().symbolWidth, .halfWidth)

        // Changing global symbol width in Settings immediately updates coordinator & menu bar without any keystroke or 1s delay.
        inputModeViewModel.setGlobalSymbolWidth(.fullWidth)
        XCTAssertEqual(coordinator.currentInputModeState().symbolWidth, .fullWidth)

        let menu = KnowTypeInputMethodMenuBuilder.makeMenu(
            target: NSObject(),
            runtimePreferences: runtimeStore.loadPreferences(),
            inputModeState: coordinator.currentInputModeState()
        )
        XCTAssertEqual(menu.items[1].title, "中文输入 · 中文标点 · 全角")

        // Changing runtime preference (cloud continuation) also propagates immediately to menu & coordinator.
        runtimeViewModel.setCloudContinuationEnabled(false)
        let updatedMenu = KnowTypeInputMethodMenuBuilder.makeMenu(
            target: NSObject(),
            runtimePreferences: runtimeStore.loadPreferences(),
            inputModeState: coordinator.currentInputModeState()
        )
        XCTAssertEqual(updatedMenu.items[0].state, .off)
    }
}
#endif

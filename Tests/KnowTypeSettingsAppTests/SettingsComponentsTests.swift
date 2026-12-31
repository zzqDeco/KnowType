import Foundation
import KnowTypeAI
import KnowTypeCore
import KnowTypeDesignSystem
import KnowTypeProviders
import XCTest
@testable import KnowTypeSettingsUI

final class SettingsComponentsTests: XCTestCase {
    func testShortcutKeycapParserMapsAllKnowTypeShortcuts() {
        XCTAssertEqual(
            ShortcutKeycapParser.tokens(for: "Option + ."),
            [
                ShortcutKeycapToken(display: "⌥", accessibilityName: "Option"),
                ShortcutKeycapToken(display: ".", accessibilityName: ".")
            ]
        )
        XCTAssertEqual(
            ShortcutKeycapParser.tokens(for: "Option + /"),
            [
                ShortcutKeycapToken(display: "⌥", accessibilityName: "Option"),
                ShortcutKeycapToken(display: "/", accessibilityName: "/")
            ]
        )
        XCTAssertEqual(
            ShortcutKeycapParser.tokens(for: "Shift + Space"),
            [
                ShortcutKeycapToken(display: "⇧", accessibilityName: "Shift"),
                ShortcutKeycapToken(display: "Space", accessibilityName: "Space")
            ]
        )
        XCTAssertEqual(
            ShortcutKeycapParser.tokens(for: "Space"),
            [ShortcutKeycapToken(display: "Space", accessibilityName: "Space")]
        )
        XCTAssertEqual(
            ShortcutKeycapParser.tokens(for: "Tab"),
            [ShortcutKeycapToken(display: "⇥ Tab", accessibilityName: "Tab")]
        )
        XCTAssertEqual(
            ShortcutKeycapParser.tokens(for: "1...9"),
            [ShortcutKeycapToken(display: "1…9", accessibilityName: "1 to 9")]
        )
        XCTAssertEqual(
            ShortcutKeycapParser.tokens(for: "Option + 1...9"),
            [
                ShortcutKeycapToken(display: "⌥", accessibilityName: "Option"),
                ShortcutKeycapToken(display: "1…9", accessibilityName: "1 to 9")
            ]
        )
    }

    func testSigningTrustToneMapsToSemanticDesignTokens() {
        XCTAssertEqual(SettingsSigningTrustTone.verified.designTone, .verified)
        XCTAssertEqual(SettingsSigningTrustTone.info.designTone, .info)
        XCTAssertEqual(SettingsSigningTrustTone.warning.designTone, .warning)
        XCTAssertEqual(SettingsSigningTrustTone.error.designTone, .danger)

        XCTAssertEqual(SettingsSigningTrustTone.verified.symbolName, "checkmark.seal.fill")
        XCTAssertEqual(SettingsSigningTrustTone.info.symbolName, "hammer.fill")
        XCTAssertEqual(SettingsSigningTrustTone.warning.symbolName, "exclamationmark.triangle.fill")
        XCTAssertEqual(SettingsSigningTrustTone.error.symbolName, "xmark.seal.fill")
    }

    func testOverviewPresentationBuildsSemanticStatusCardsAcrossStates() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-overview-cards-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        let bundle = temporaryDirectory.appendingPathComponent("KnowType.app", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Frameworks"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources/rime-data"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Resources/KnowType_KnowTypeSettingsUI.bundle"),
            withIntermediateDirectories: true
        )
        let executable = contents.appendingPathComponent("MacOS/KnowTypeInputMethodApp")
        try Data("#!/bin/sh\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try Data().write(to: contents.appendingPathComponent("Frameworks/librime.1.dylib"))
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.knowtype.inputmethod.KnowType",
            "CFBundleShortVersionString": "0.3.0",
            "CFBundleVersion": "10",
            "ComponentInputModeDict": [
                "tsInputModeListKey": [
                    "com.knowtype.inputmethod.KnowType.Hans": [
                        "TISInputSourceID": "com.knowtype.inputmethod.KnowType.Hans",
                        "tsInputModeIsVisibleKey": true
                    ]
                ]
            ]
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))

        let diagnostics = InstallationDiagnosticsStatus(
            applicationSupportURL: temporaryDirectory.appendingPathComponent("Support", isDirectory: true),
            homeDirectoryURL: temporaryDirectory,
            inputMethodBundleURL: bundle,
            runningBundleURL: nil,
            systemInputMethodsURL: temporaryDirectory.appendingPathComponent("System", isDirectory: true),
            codeSigningInspector: FixedSettingsComponentsSigningInspector(
                section: .init(
                    signatureKind: .developerID,
                    teamIdentifier: "92ULR275Z5",
                    authority: "Developer ID Application: KnowType (92ULR275Z5)",
                    hardenedRuntime: true,
                    isValid: true
                )
            ),
            runtimePreferences: .standard
        )
        let profile = ProviderProfile(
            id: "ark",
            displayName: "火山方舟",
            kind: .anthropicMessages,
            baseURL: URL(string: "https://ark.cn-beijing.volces.com/api/coding")!,
            model: "deepseek-v4.1-flash",
            isDefault: true
        )

        let enabledPresentation = SettingsOverviewPresentation(
            profiles: [profile],
            runtimePreferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true),
            diagnosticsStatus: diagnostics
        )
        XCTAssertEqual(enabledPresentation.statusCards.map(\.id), ["overview.input", "overview.ai", "overview.privacy"])
        XCTAssertEqual(enabledPresentation.statusCards[0].tone, .verified)
        XCTAssertEqual(enabledPresentation.statusCards[0].badge?.tone, .verified)
        XCTAssertEqual(enabledPresentation.statusCards[1].tone, .aiAccent)
        XCTAssertEqual(enabledPresentation.statusCards[2].tone, .info)

        let blockedPresentation = SettingsOverviewPresentation(
            profiles: [],
            runtimePreferences: InputMethodRuntimePreferences(cloudContinuationEnabled: false),
            diagnosticsStatus: nil,
            isPersistenceBlocked: true,
            providerLoadErrorMessage: "配置已损坏"
        )
        XCTAssertEqual(blockedPresentation.statusCards[0].tone, .neutral)
        XCTAssertNil(blockedPresentation.statusCards[0].badge)
        XCTAssertEqual(blockedPresentation.statusCards[1].tone, .danger)
        XCTAssertEqual(blockedPresentation.statusCards[2].tone, .verified)
    }
}

private struct FixedSettingsComponentsSigningInspector: BundleCodeSigningInspecting {
    let section: InstallationDiagnosticsSnapshot.CodeSigningSection

    func inspect(bundleURL: URL) -> InstallationDiagnosticsSnapshot.CodeSigningSection {
        section
    }
}

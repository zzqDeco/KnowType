#if canImport(AppKit)
import AppKit
#endif
import CryptoKit
import Foundation
import KnowTypeAI
import KnowTypeInputMethod
import KnowTypeInputSourceSupport
import XCTest

private let onDemandSwiftBuildLock = NSLock()

final class InputMethodBundleInfoTests: XCTestCase {
    private var rootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func testInputMethodInfoDeclaresVisibleHansInputMode() throws {
        let plistURL = rootURL.appendingPathComponent("Resources/InputMethod/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        )

        XCTAssertEqual(plist["CFBundleIdentifier"] as? String, KnowTypeInputSourceIDs.parent)
        XCTAssertEqual(plist["InputMethodConnectionName"] as? String, KnowTypeInputSourceIDs.connectionName)
        XCTAssertEqual(plist["InputMethodServerControllerClass"] as? String, "KnowTypeInputController")
        XCTAssertEqual(plist["InputMethodServerDelegateClass"] as? String, "KnowTypeInputController")
        XCTAssertEqual(plist["InputMethodServerPreferencesWindowControllerClass"] as? String, "KnowTypePreferencesWindowController")
        XCTAssertEqual(plist["LSBackgroundOnly"] as? Bool, false)
        XCTAssertEqual(plist["LSHasLocalizedDisplayName"] as? Bool, true)
        XCTAssertEqual(plist["LSUIElement"] as? Bool, true)
        XCTAssertEqual(plist["NSPrincipalClass"] as? String, "NSApplication")
        XCTAssertNil(plist["TISIconIsTemplate"])
        XCTAssertEqual(plist["TISIntendedLanguage"] as? String, "zh-Hans")
        XCTAssertEqual(plist["TISInputSourceID"] as? String, KnowTypeInputSourceIDs.parent)
        XCTAssertEqual(plist["TICapsLockLanguageSwitchCapable"] as? Bool, true)
        XCTAssertEqual(plist["TISParticipatesInTouchBar"] as? Bool, true)
        XCTAssertEqual(plist["KnowTypeProviderProfileStorageGeneration"] as? Int, 2)
        XCTAssertEqual(plist["CFBundleIconFile"] as? String, "KnowTypeInputMethodIcon.icns")
        XCTAssertEqual(plist["tsInputMethodCharacterRepertoireKey"] as? [String], ["Hans", "Hant", "Hani", "Hanb", "Han"])

        let componentInputModeDict = try XCTUnwrap(plist["ComponentInputModeDict"] as? [String: Any])
        let modeList = try XCTUnwrap(componentInputModeDict["tsInputModeListKey"] as? [String: Any])
        XCTAssertEqual(Set(modeList.keys), Set([KnowTypeInputSourceIDs.activeMode]))
        let visibleMode = try XCTUnwrap(modeList[KnowTypeInputSourceIDs.activeMode] as? [String: Any])
        XCTAssertEqual(visibleMode["TISInputSourceID"] as? String, KnowTypeInputSourceIDs.activeMode)
        XCTAssertEqual(visibleMode["TISIntendedLanguage"] as? String, "zh-Hans")
        XCTAssertEqual(visibleMode["tsInputModeIsVisibleKey"] as? Bool, true)
        XCTAssertEqual(visibleMode["tsInputModeDefaultStateKey"] as? Bool, true)
        XCTAssertEqual(visibleMode["tsInputModePrimaryInScriptKey"] as? Bool, true)
        XCTAssertEqual(visibleMode["tsInputModeCharacterRepertoireKey"] as? [String], ["Hans", "Hant", "Hani", "Hanb", "Han"])
        XCTAssertEqual(componentInputModeDict["tsVisibleInputModeOrderedArrayKey"] as? [String], [KnowTypeInputSourceIDs.activeMode])
        XCTAssertEqual((plist["TISIconLabels"] as? [String: String])?["Primary"], "知")
        XCTAssertEqual(KnowTypeInputSourceIDs.activeMode, "com.knowtype.inputmethod.KnowType.Hans")
        XCTAssertEqual(KnowTypeInputSourceIDs.connectionName, "com.knowtype.inputmethod.KnowType_Connection")
        XCTAssertFalse(KnowTypeInputSourceIDs.legacyModes.contains("com.knowtype.inputmethod.KnowType.Hans"))
        XCTAssertTrue(KnowTypeInputSourceIDs.legacyModes.contains("com.knowtype.inputmethod.KnowType.Mode"))
    }

    func testInputMethodProvidesLocalizedDisplayNames() throws {
        let resourcesURL = rootURL.appendingPathComponent("Resources/InputMethod")
        let englishData = try Data(contentsOf: resourcesURL.appendingPathComponent("en.lproj/InfoPlist.strings"))
        let chineseData = try Data(contentsOf: resourcesURL.appendingPathComponent("zh-Hans.lproj/InfoPlist.strings"))

        let englishTable = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: englishData, options: [], format: nil) as? [String: String]
        )
        let chineseTable = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: chineseData, options: [], format: nil) as? [String: String]
        )

        XCTAssertEqual(englishTable[KnowTypeInputSourceIDs.parent], "KnowType Input Method")
        XCTAssertEqual(englishTable[KnowTypeInputSourceIDs.activeMode], "KnowType")
        XCTAssertNil(englishTable["com.knowtype.inputmethod.KnowType.Mode"])

        XCTAssertEqual(chineseTable[KnowTypeInputSourceIDs.parent], "知键输入法容器")
        XCTAssertEqual(chineseTable[KnowTypeInputSourceIDs.activeMode], "知键")
        XCTAssertEqual(chineseTable["CFBundleDisplayName"], "知键")
        XCTAssertNil(chineseTable["com.knowtype.inputmethod.KnowType.Mode"])
    }

    func testInputMethodIconResourcesAreValidAndCompressed() throws {
        let resourcesURL = rootURL.appendingPathComponent("Resources/InputMethod")
        let tiffURL = resourcesURL.appendingPathComponent("KnowTypeInputMethodIcon.tiff")
        let icnsURL = resourcesURL.appendingPathComponent("KnowTypeInputMethodIcon.icns")

        let tiffData = try Data(contentsOf: tiffURL)
        XCTAssertLessThan(tiffData.count, 100 * 1024, "KnowTypeInputMethodIcon.tiff must stay under 100 KB")
        XCTAssertTrue(FileManager.default.fileExists(atPath: icnsURL.path))

        #if canImport(AppKit)
        let reps = NSBitmapImageRep.imageReps(with: tiffData)
        XCTAssertFalse(reps.isEmpty, "TIFF icon must decode at least one bitmap representation")
        for rep in reps {
            XCTAssertGreaterThanOrEqual(rep.pixelsWide, 16)
            XCTAssertGreaterThanOrEqual(rep.pixelsHigh, 16)
            XCTAssertTrue(rep.hasAlpha)
        }
        let icnsImage = NSImage(contentsOf: icnsURL)
        XCTAssertNotNil(icnsImage)
        XCTAssertGreaterThan(icnsImage?.size.width ?? 0, 0)
        XCTAssertGreaterThan(icnsImage?.size.height ?? 0, 0)
        #endif
    }

    func testPreferencePaneArtifactsRemainRetired() {
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("Sources/KnowTypePreferencePane").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("Resources/PreferencePane").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("scripts/build-preference-pane.sh").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("Sources/KnowTypeLexiconTool").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("scripts/install-lexicon-pack.sh").path))
    }

    func testInputSourceIdentifiersStayConsistentBetweenSwiftShellAndPlist() throws {
        let result = try runProcess(
            executableURL: URL(fileURLWithPath: "/bin/bash"),
            arguments: [
                "-euo", "pipefail", "-c",
                """
                source "$1"
                printf 'parent=%s\nactive=%s\nconnection=%s\nlegacy=%s\n' \
                  "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" \
                  "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" \
                  "$KNOWTYPE_INPUT_METHOD_CONNECTION_NAME" \
                  "${KNOWTYPE_LEGACY_INPUT_MODE_IDS[*]}"
                """,
                "--",
                rootURL.appendingPathComponent("scripts/lib/inputsource-ids.sh").path
            ],
            environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        )
        XCTAssertEqual(result.exitCode, 0, result.stderr)

        var values: [String: String] = [:]
        for line in result.stdout.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                values[String(parts[0])] = String(parts[1])
            }
        }
        XCTAssertEqual(values["parent"], KnowTypeInputSourceIDs.parent)
        XCTAssertEqual(values["active"], KnowTypeInputSourceIDs.activeMode)
        XCTAssertEqual(values["connection"], KnowTypeInputSourceIDs.connectionName)
        XCTAssertEqual(values["legacy"], KnowTypeInputSourceIDs.legacyModes.joined(separator: " "))
    }

    func testPrebuiltInputSourceHelperInReadOnlyDirectoryIsNotResigned() throws {
        let readonlyRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-readonly-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: readonlyRoot, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readonlyRoot.path)
            try? FileManager.default.removeItem(at: readonlyRoot)
        }
        let fakeToolURL = readonlyRoot.appendingPathComponent("knowtype-inputsource-tool")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: fakeToolURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: fakeToolURL.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readonlyRoot.path)

        let result = try runProcess(
            executableURL: URL(fileURLWithPath: "/bin/bash"),
            arguments: [
                "-euo", "pipefail", "-c",
                #"source "$1" && knowtype_inputsource_tool "$2""#,
                "--",
                rootURL.appendingPathComponent("scripts/lib/inputsource-tool.sh").path,
                rootURL.path
            ],
            environment: [
                "KNOWTYPE_INPUTSOURCE_TOOL": fakeToolURL.path,
                "CODESIGN_IDENTITY": "-",
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"
            ]
        )

        XCTAssertEqual(result.exitCode, 0, "prebuilt helper must not be codesigned: \(result.stderr)")
        XCTAssertEqual(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines), fakeToolURL.path)
    }

    func testKnowTypeDemoRejectsUnknownFlagsAndHandlesLevelZeroInput() throws {
        let demoTool = try builtExecutableURL(named: "knowtype-demo")

        let helpResult = try runProcess(executableURL: demoTool, arguments: ["--help"])
        XCTAssertEqual(helpResult.exitCode, 0, helpResult.stderr)
        XCTAssertTrue(helpResult.stdout.contains("Usage:"), helpResult.stdout)

        let unknownFlagResult = try runProcess(
            executableURL: demoTool,
            arguments: ["--does-not-exist", "nihao"]
        )
        XCTAssertEqual(unknownFlagResult.exitCode, 2)
        XCTAssertTrue(unknownFlagResult.stderr.contains("unknown option: --does-not-exist"), unknownFlagResult.stderr)
        XCTAssertTrue(unknownFlagResult.stderr.contains("Usage:"), unknownFlagResult.stderr)
        XCTAssertTrue(unknownFlagResult.stdout.isEmpty, unknownFlagResult.stdout)

        for badAction in ["option0", "option-1"] {
            let badActionResult = try runProcess(
                executableURL: demoTool,
                arguments: ["--action", badAction, "nihao"]
            )
            XCTAssertEqual(badActionResult.exitCode, 2, badAction)
            XCTAssertTrue(badActionResult.stderr.contains("Usage:"), badAction)
            XCTAssertTrue(badActionResult.stdout.isEmpty, badAction)
        }

        let whitespaceResult = try runProcess(
            executableURL: demoTool,
            arguments: ["   \t  "]
        )
        XCTAssertEqual(whitespaceResult.exitCode, 2)
        XCTAssertTrue(whitespaceResult.stderr.contains("Usage:"), whitespaceResult.stderr)
        XCTAssertTrue(whitespaceResult.stdout.isEmpty, whitespaceResult.stdout)

        let literalResult = try runProcess(
            executableURL: demoTool,
            arguments: ["--action", "space", "--", "/Users/zq/project/KnowType"]
        )
        XCTAssertEqual(literalResult.exitCode, 0, literalResult.stderr)
        XCTAssertTrue(literalResult.stdout.contains("Protection: Level 0"), literalResult.stdout)
        XCTAssertTrue(literalResult.stdout.contains(#"Result: commit "/Users/zq/project/KnowType""#), literalResult.stdout)
    }

    func testKnowTypeDemoPreservesIntermediateCommittedTextForSpacedInput() throws {
        guard let configuration = NativeRimeConfiguration.defaultConfiguration(
            environment: ["KNOWTYPE_RIME_ENABLED": "1"]
        ) else {
            throw XCTSkip("Vendor/Rime artifacts are required to verify native Rime demo replay")
        }
        let demoTool = try builtExecutableURL(named: "knowtype-demo")

        let rimeSandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-demo-rime-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rimeSandbox) }
        try FileManager.default.createDirectory(at: rimeSandbox, withIntermediateDirectories: true)

        var rimeEnv = ProcessInfo.processInfo.environment
        rimeEnv["KNOWTYPE_RIME_ENABLED"] = "1"
        rimeEnv["KNOWTYPE_RIME_LIBRARY_PATH"] = configuration.libraryURL.path
        rimeEnv["KNOWTYPE_RIME_SHARED_DATA_DIR"] = configuration.sharedDataURL.path
        rimeEnv["KNOWTYPE_RIME_USER_DATA_DIR"] = rimeSandbox.appendingPathComponent("user", isDirectory: true).path
        rimeEnv["KNOWTYPE_RIME_LOG_DIR"] = rimeSandbox.appendingPathComponent("log", isDirectory: true).path

        let spacedResult = try runProcess(
            executableURL: demoTool,
            arguments: ["--locale", "zh-CN", "--action", "space", "nihao shijie"],
            environment: rimeEnv
        )
        XCTAssertEqual(spacedResult.exitCode, 0, spacedResult.stderr)
        XCTAssertTrue(spacedResult.stdout.contains("Engine: rime"), spacedResult.stdout)
        XCTAssertTrue(spacedResult.stdout.contains("你好世界"), spacedResult.stdout)
        XCTAssertTrue(spacedResult.stdout.contains(#"Result: commit "你好世界""#), spacedResult.stdout)

        let trailingSpaceResult = try runProcess(
            executableURL: demoTool,
            arguments: ["--locale", "zh-CN", "--action", "tab", "nihao "],
            environment: rimeEnv
        )
        XCTAssertEqual(trailingSpaceResult.exitCode, 0, trailingSpaceResult.stderr)
        XCTAssertTrue(trailingSpaceResult.stdout.contains("Engine: rime"), trailingSpaceResult.stdout)
        XCTAssertTrue(trailingSpaceResult.stdout.contains("  1 你好"), trailingSpaceResult.stdout)
        XCTAssertTrue(trailingSpaceResult.stdout.contains(#"Result: commit "你好"#), trailingSpaceResult.stdout)

        let englishResult = try runProcess(
            executableURL: demoTool,
            arguments: ["--locale", "en-US", "--action", "tab", "I think this approach"],
            environment: rimeEnv
        )
        XCTAssertEqual(englishResult.exitCode, 0, englishResult.stderr)
        XCTAssertTrue(englishResult.stdout.contains("Engine: local-passthrough"), englishResult.stdout)
        XCTAssertTrue(englishResult.stdout.contains(#"Result: commit "I think this approach "#), englishResult.stdout)

        let mixedNonASCIIResult = try runProcess(
            executableURL: demoTool,
            arguments: ["--locale", "zh-CN", "--action", "space", "nihao 你好"],
            environment: rimeEnv
        )
        XCTAssertEqual(mixedNonASCIIResult.exitCode, 0, mixedNonASCIIResult.stderr)
        XCTAssertTrue(mixedNonASCIIResult.stdout.contains("Engine: rime"), mixedNonASCIIResult.stdout)
        XCTAssertTrue(mixedNonASCIIResult.stdout.contains("你好你好"), mixedNonASCIIResult.stdout)

        // When KNOWTYPE_RIME_USER_DATA_DIR / KNOWTYPE_RIME_LOG_DIR are unset, demo uses a temp sandbox and does not touch HOME.
        let isolatedHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-demo-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: isolatedHome) }
        try FileManager.default.createDirectory(at: isolatedHome, withIntermediateDirectories: true)
        var sandboxedEnv = rimeEnv
        sandboxedEnv.removeValue(forKey: "KNOWTYPE_RIME_USER_DATA_DIR")
        sandboxedEnv.removeValue(forKey: "KNOWTYPE_RIME_LOG_DIR")
        sandboxedEnv["HOME"] = isolatedHome.path
        let sandboxedResult = try runProcess(
            executableURL: demoTool,
            arguments: ["--locale", "zh-CN", "--action", "space", "nihao"],
            environment: sandboxedEnv
        )
        XCTAssertEqual(sandboxedResult.exitCode, 0, sandboxedResult.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: isolatedHome.appendingPathComponent("Library").path))
    }

    func testDiagnoseJsonSkipsMalformedAcceptedFeedbackRows() throws {
        let testRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-diagnose-feedback-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: testRoot) }

        let home = testRoot.appendingPathComponent("Home", isDirectory: true)
        let bundle = testRoot.appendingPathComponent("KnowType.app", isDirectory: true)
        let aiDirectory = home.appendingPathComponent("Library/Application Support/KnowType/AI", isDirectory: true)
        try FileManager.default.createDirectory(at: aiDirectory, withIntermediateDirectories: true)
        try makeMinimalBundle(at: bundle)

        let validRecord = AIAcceptedFeedbackRecord(
            observedAt: Date(timeIntervalSince1970: 1_700_000_000),
            acceptID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            schemaID: "pinyin_simp",
            provider: "ai-test",
            contextVersion: "v1",
            acceptedTextHash: "abc",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 1, length: 1)],
            deletedTexts: ["x"],
            deletedVisibleCharacterCount: 1,
            deletedRatio: 0.5,
            strength: .strong,
            replacementText: nil,
            reason: "delete_idle"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var lines = Data(
            """
            ["not", "a feedback record"]
            {"acceptID":"22222222-2222-2222-2222-222222222222","acceptedTextHash":"abc","deletedRanges":[],"deletedTexts":[],"deletedRatio":"bad","strength":"strong"}

            """.utf8
        )
        lines.append(try encoder.encode(validRecord))
        lines.append(0x0A)
        try lines.write(to: aiDirectory.appendingPathComponent("accepted-ai-feedback.jsonl"))

        let output = try runDiagnoseJSON(homeURL: home, bundleURL: bundle)
        let snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
        let userData = try XCTUnwrap(snapshot["userData"] as? [String: Any])
        let acceptedLearning = try XCTUnwrap(userData["acceptedLearning"] as? [String: Any])
        let feedback = try XCTUnwrap(acceptedLearning["feedback"] as? [String: Any])
        let feedbackHistory = try XCTUnwrap(feedback["history"] as? [String: Any])
        let warnings = try XCTUnwrap(acceptedLearning["warnings"] as? [String])

        XCTAssertEqual(feedbackHistory["recordCount"] as? Int, 1)
        XCTAssertTrue(warnings.contains("invalid_feedback_history_lines:2"))
    }

    func testDiagnoseRedactsProviderEndpointInJSONAndTextOutput() throws {
        let testRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-diagnose-provider-redaction-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: testRoot) }
        let home = testRoot.appendingPathComponent("Home", isDirectory: true)
        let bundle = testRoot.appendingPathComponent("KnowType.app", isDirectory: true)
        let support = home.appendingPathComponent("Library/Application Support/KnowType", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try makeMinimalBundle(at: bundle)
        try Data(
            """
            {"schemaVersion":2,"revision":1,"profiles":[{"id":"work","displayName":"Work","kind":"openAIResponses","baseURL":"https://user:pass@example.com/v1?api_key=TOPSECRET#trace","model":"gpt-test","timeoutSeconds":20,"headers":{},"isDefault":true}]}
            """.utf8
        ).write(to: support.appendingPathComponent("providers.v2.json"))

        let jsonOutput = try runDiagnoseJSON(homeURL: home, bundleURL: bundle)
        let snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonOutput) as? [String: Any])
        let ai = try XCTUnwrap(snapshot["ai"] as? [String: Any])
        XCTAssertEqual(ai["storageState"] as? String, "canonical")
        let defaultProfile = try XCTUnwrap(ai["defaultProfile"] as? [String: Any])
        XCTAssertEqual(defaultProfile["baseURL"] as? String, "https://example.com/v1 [query redacted]")
        let jsonText = try XCTUnwrap(String(data: jsonOutput, encoding: .utf8))
        XCTAssertFalse(jsonText.contains("TOPSECRET"))
        XCTAssertFalse(jsonText.contains("user:pass"))

        let textOutput = try runDiagnoseText(homeURL: home, bundleURL: bundle)
        XCTAssertTrue(textOutput.contains(
            "default AI provider: Work · openAIResponses · gpt-test · https://example.com/v1 [query redacted]"
        ))
        XCTAssertFalse(textOutput.contains("TOPSECRET"))
        XCTAssertFalse(textOutput.contains("user:pass"))
        XCTAssertFalse(textOutput.contains("api_key"))
    }

    func testDiagnoseHandlesAppSupportOverrideMalformedJSONAndDanglingBackupSymlink() throws {
        let testRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-diagnose-hardening-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: testRoot) }

        let home = testRoot.appendingPathComponent("Home", isDirectory: true)
        let customSupport = testRoot.appendingPathComponent("CustomSupport", isDirectory: true)
        let aiDirectory = customSupport.appendingPathComponent("AI", isDirectory: true)
        let backupsDirectory = customSupport.appendingPathComponent("Backups", isDirectory: true)
        let bundle = testRoot.appendingPathComponent("KnowType.app", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: aiDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
        try makeMinimalBundle(at: bundle)

        // Malformed non-dict install-state.json must not crash JSON diagnostics.
        try Data("[]\n".utf8).write(to: customSupport.appendingPathComponent("install-state.json"))

        // Provider file inside custom KNOWTYPE_APP_SUPPORT_DIR containing a null profile element.
        try Data(
            """
            {"schemaVersion":2,"revision":1,"profiles":[null,{"id":"custom","displayName":"CustomSupportProvider","kind":"openAIChat","baseURL":"https://example.com/v1","model":"gpt-test","timeoutSeconds":20,"headers":{},"isDefault":true}]}
            """.utf8
        ).write(to: customSupport.appendingPathComponent("providers.v2.json"))

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        let learningRecord = AIAcceptedLearningRecord(
            acceptedAt: Date(timeIntervalSince1970: 1_700_000_000),
            schemaID: "pinyin_simp",
            acceptedText: "测试提交记录",
            provider: "ai-test",
            contextVersion: "v1",
            textHash: "abc",
            candidateSource: "ai:ai-test"
        )
        var learningJSONL = Data("null\n123\n".utf8)
        learningJSONL.append(try encoder.encode(learningRecord))
        learningJSONL.append(0x0A)
        try learningJSONL.write(to: aiDirectory.appendingPathComponent("accepted-ai-learning.jsonl"))
        try Data(#"{"acceptedCount":1,"historyHash":null,"termProfile":null,"recentAcceptedCommits":null}"#.utf8)
            .write(to: aiDirectory.appendingPathComponent("accepted-ai-summary.json"))

        let feedbackRecord = AIAcceptedFeedbackRecord(
            observedAt: Date(timeIntervalSince1970: 1_700_000_060),
            acceptID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            schemaID: "pinyin_simp",
            provider: "ai-test",
            contextVersion: "v1",
            acceptedTextHash: "abc",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 1, length: 2)],
            deletedTexts: ["xx"],
            deletedVisibleCharacterCount: 2,
            deletedRatio: 0.5,
            strength: .strong,
            replacementText: nil,
            reason: "delete_idle"
        )
        let expectedFeedbackHash = AIAcceptedFeedbackStore.historyHash([feedbackRecord])
        var feedbackJSONL = Data(
            """
            null
            ["not-a-dict"]
            {"deletedRanges":[],"deletedTexts":[],"deletedRatio":true}
            {"deletedRanges":null,"deletedTexts":[],"deletedRatio":0.5}

            """.utf8
        )
        feedbackJSONL.append(try encoder.encode(feedbackRecord))
        feedbackJSONL.append(0x0A)
        try feedbackJSONL.write(to: aiDirectory.appendingPathComponent("accepted-ai-feedback.jsonl"))
        let feedbackSummary = try XCTUnwrap(
            AIAcceptedFeedbackStore.buildSummary(
                records: [feedbackRecord],
                generatedAt: Date(timeIntervalSince1970: 1_700_000_120)
            )
        )
        try encoder.encode(feedbackSummary)
            .write(to: aiDirectory.appendingPathComponent("accepted-ai-feedback-summary.json"))

        // Valid backup archive + invalid backup containing a dangling KnowType.app.zip symlink alongside KnowType.app.
        let validBackupID = "20260524T000000Z-0000-0.1.0-1"
        let validBackupDir = backupsDirectory.appendingPathComponent(validBackupID, isDirectory: true)
        try FileManager.default.createDirectory(at: validBackupDir, withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: validBackupDir.appendingPathComponent("KnowType.app.zip"))
        try Data(#"{"backupID":"\#(validBackupID)","version":"0.1.0","build":"1","appArchive":"KnowType.app.zip"}"#.utf8)
            .write(to: validBackupDir.appendingPathComponent("manifest.json"))

        let danglingBackupID = "20260525T000000Z-0000-0.2.0-1"
        let danglingBackupDir = backupsDirectory.appendingPathComponent(danglingBackupID, isDirectory: true)
        try FileManager.default.createDirectory(
            at: danglingBackupDir.appendingPathComponent("KnowType.app", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            atPath: danglingBackupDir.appendingPathComponent("KnowType.app.zip").path,
            withDestinationPath: "/nonexistent/knowtype-dangling-backup.zip"
        )
        try Data(#"{"backupID":"\#(danglingBackupID)"}"#.utf8)
            .write(to: danglingBackupDir.appendingPathComponent("manifest.json"))

        let envOverride = ["KNOWTYPE_APP_SUPPORT_DIR": customSupport.path]

        let jsonOutput = try runDiagnoseJSON(
            homeURL: home,
            bundleURL: bundle,
            extraEnvironment: envOverride
        )
        let snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonOutput) as? [String: Any])
        let backups = try XCTUnwrap(snapshot["backups"] as? [String: Any])
        XCTAssertEqual(backups["count"] as? Int, 1)
        let latestBackup = try XCTUnwrap(backups["latest"] as? [String: Any])
        XCTAssertEqual(latestBackup["backupID"] as? String, validBackupID)

        let userData = try XCTUnwrap(snapshot["userData"] as? [String: Any])
        let acceptedLearning = try XCTUnwrap(userData["acceptedLearning"] as? [String: Any])
        let feedback = try XCTUnwrap(acceptedLearning["feedback"] as? [String: Any])
        let feedbackHistory = try XCTUnwrap(feedback["history"] as? [String: Any])
        let feedbackSummaryJSON = try XCTUnwrap(feedback["summary"] as? [String: Any])
        let warnings = try XCTUnwrap(acceptedLearning["warnings"] as? [String])

        XCTAssertEqual(feedbackHistory["recordCount"] as? Int, 1)
        XCTAssertEqual(feedbackHistory["historyHash"] as? String, expectedFeedbackHash)
        XCTAssertEqual(feedbackSummaryJSON["isCurrentWithHistory"] as? Bool, true)
        XCTAssertTrue(warnings.contains("invalid_history_lines:2"))
        XCTAssertTrue(warnings.contains("invalid_feedback_history_lines:4"))
        XCTAssertFalse(warnings.contains("feedback_summary_stale"))

        let textOutput = try runDiagnoseText(
            homeURL: home,
            bundleURL: bundle,
            extraEnvironment: envOverride
        )
        XCTAssertTrue(textOutput.contains("default AI provider: CustomSupportProvider"))
        XCTAssertTrue(textOutput.contains("accepted AI feedback: records=1"))
        XCTAssertTrue(textOutput.contains("accepted AI feedback history has 4 invalid line(s)"))
        XCTAssertFalse(textOutput.contains("accepted AI feedback summary is stale or missing"))
        XCTAssertFalse(textOutput.contains("Traceback"))
    }

    func testDiagnoseWarnsWhenAcceptedLearningOrFeedbackHistoryIsUnreadable() throws {
        let testRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-diagnose-unreadable-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: testRoot) }

        let home = testRoot.appendingPathComponent("Home", isDirectory: true)
        let bundle = testRoot.appendingPathComponent("KnowType.app", isDirectory: true)
        let aiDirectory = home.appendingPathComponent("Library/Application Support/KnowType/AI", isDirectory: true)
        try FileManager.default.createDirectory(at: aiDirectory, withIntermediateDirectories: true)
        try makeMinimalBundle(at: bundle)

        // Place directories at the JSONL history paths to trigger deterministic read failures across environments.
        try FileManager.default.createDirectory(
            at: aiDirectory.appendingPathComponent("accepted-ai-learning.jsonl", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: aiDirectory.appendingPathComponent("accepted-ai-feedback.jsonl", isDirectory: true),
            withIntermediateDirectories: true
        )

        let jsonOutput = try runDiagnoseJSON(homeURL: home, bundleURL: bundle)
        let snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonOutput) as? [String: Any])
        let topWarnings = try XCTUnwrap(snapshot["warnings"] as? [String])
        XCTAssertTrue(topWarnings.contains("accepted_learning_history_unreadable"))
        XCTAssertTrue(topWarnings.contains("accepted_feedback_history_unreadable"))

        let userData = try XCTUnwrap(snapshot["userData"] as? [String: Any])
        let acceptedLearning = try XCTUnwrap(userData["acceptedLearning"] as? [String: Any])
        let learningHistory = try XCTUnwrap(acceptedLearning["history"] as? [String: Any])
        let learningSummary = try XCTUnwrap(acceptedLearning["summary"] as? [String: Any])
        let feedback = try XCTUnwrap(acceptedLearning["feedback"] as? [String: Any])
        let feedbackHistory = try XCTUnwrap(feedback["history"] as? [String: Any])
        let feedbackSummary = try XCTUnwrap(feedback["summary"] as? [String: Any])
        let learningWarnings = try XCTUnwrap(acceptedLearning["warnings"] as? [String])

        XCTAssertNotNil(learningHistory["readError"] as? String)
        XCTAssertEqual(learningSummary["isCurrentWithHistory"] as? Bool, false)
        XCTAssertTrue(learningWarnings.contains("history_unreadable"))

        XCTAssertNotNil(feedbackHistory["readError"] as? String)
        XCTAssertEqual(feedbackSummary["isCurrentWithHistory"] as? Bool, false)
        XCTAssertTrue(learningWarnings.contains("feedback_history_unreadable"))

        let textOutput = try runDiagnoseText(homeURL: home, bundleURL: bundle)
        XCTAssertTrue(textOutput.contains("accepted AI learning: records=unreadable"), textOutput)
        XCTAssertTrue(textOutput.contains("accepted AI feedback: records=unreadable"), textOutput)
        XCTAssertTrue(textOutput.contains("[warn] could not read accepted AI learning history"), textOutput)
        XCTAssertTrue(textOutput.contains("[warn] could not read accepted AI feedback history"), textOutput)
    }

    func testDiagnosticsToolCLIStrictExitCodesAndArgumentValidation() throws {
        let diagTool = try builtExecutableURL(named: "knowtype-diagnostics-tool")
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-diag-cli-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("Home", isDirectory: true)
        let bundle = root.appendingPathComponent("KnowType.app", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try makeMinimalBundle(at: bundle)

        let help = try runProcess(executableURL: diagTool, arguments: ["--help"])
        XCTAssertEqual(help.exitCode, 0, help.stderr)
        XCTAssertTrue(help.stdout.contains("Usage:"))

        let subHelp = try runProcess(executableURL: diagTool, arguments: ["snapshot", "-h"])
        XCTAssertEqual(subHelp.exitCode, 0, subHelp.stderr)
        XCTAssertTrue(subHelp.stdout.contains("Usage:"))

        let unknownCmd = try runProcess(executableURL: diagTool, arguments: ["bogus"])
        XCTAssertEqual(unknownCmd.exitCode, 2)

        let emptyPath = try runProcess(executableURL: diagTool, arguments: ["snapshot", "--bundle-path", ""])
        XCTAssertEqual(emptyPath.exitCode, 2)
        XCTAssertTrue(emptyPath.stderr.contains("must not be empty"), emptyPath.stderr)

        // --help as a flag value must not hijack into printing usage.
        let helpAsValue = try runProcess(
            executableURL: diagTool,
            arguments: ["snapshot", "--strict", "--home-dir", home.path, "--bundle-path", "--help"]
        )
        XCTAssertEqual(helpAsValue.exitCode, 1)
        XCTAssertFalse(helpAsValue.stdout.contains("Usage:"), helpAsValue.stdout)

        let validStrict = try runProcess(
            executableURL: diagTool,
            arguments: ["snapshot", "--strict", "--home-dir", home.path, "--bundle-path", bundle.path]
        )
        XCTAssertEqual(validStrict.exitCode, 0, validStrict.stderr + validStrict.stdout)

        // Removing KnowType_KnowTypeSettingsUI.bundle fails --strict with exit 1.
        try FileManager.default.removeItem(
            at: bundle.appendingPathComponent("Contents/Resources/KnowType_KnowTypeSettingsUI.bundle")
        )
        let missingUI = try runProcess(
            executableURL: diagTool,
            arguments: ["snapshot", "--strict", "--home-dir", home.path, "--bundle-path", bundle.path]
        )
        XCTAssertEqual(missingUI.exitCode, 1)
        XCTAssertTrue(missingUI.stdout.contains("settings_ui_bundle_missing"), missingUI.stdout)
    }

    func testInputSourceToolCLIHelpFlagsAndTransactionalRepairPreferences() throws {
        let tool = try builtExecutableURL(named: "knowtype-inputsource-tool")

        let help = try runProcess(executableURL: tool, arguments: ["--help"])
        XCTAssertEqual(help.exitCode, 0, help.stderr)
        XCTAssertTrue(help.stdout.contains("Usage:"))

        let missingVal = try runProcess(executableURL: tool, arguments: ["status", "--parent-id", "--mode-id", "x"])
        XCTAssertEqual(missingVal.exitCode, 2)
        XCTAssertTrue(missingVal.stderr.contains("--parent-id"), missingVal.stderr)

        let badBootstrap = try runProcess(
            executableURL: tool,
            arguments: ["bootstrap", "--path", "/tmp/KnowType.app", "--require-selected"]
        )
        XCTAssertEqual(badBootstrap.exitCode, 2)
        XCTAssertTrue(badBootstrap.stderr.contains("--require-selected"), badBootstrap.stderr)

        // Transactionality: when AppleSelectedInputSources is malformed, AppleEnabledInputSources must not be modified on disk.
        let fakeHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-repair-tx-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }
        let prefsDir = fakeHome.appendingPathComponent("Library/Preferences", isDirectory: true)
        try FileManager.default.createDirectory(at: prefsDir, withIntermediateDirectories: true)
        let hitoolboxURL = prefsDir.appendingPathComponent("com.apple.HIToolbox.plist")
        let initialPlist: [String: Any] = [
            "AppleEnabledInputSources": [
                [
                    "Bundle ID": KnowTypeInputSourceIDs.parent,
                    "Input Mode": "com.knowtype.inputmethod.KnowType.Mode",
                    "InputSourceKind": "Input Mode"
                ]
            ],
            "AppleSelectedInputSources": "corrupt-not-an-array"
        ]
        let initialData = try PropertyListSerialization.data(fromPropertyList: initialPlist, format: .binary, options: 0)
        try initialData.write(to: hitoolboxURL)

        var env = ProcessInfo.processInfo.environment
        env["HOME"] = fakeHome.path
        env["KNOWTYPE_PREFERENCES_DIR"] = prefsDir.path
        let repair = try runProcess(
            executableURL: tool,
            arguments: ["repair-preferences", "--include-selected"],
            environment: env
        )
        XCTAssertEqual(repair.exitCode, 1)
        XCTAssertEqual(try Data(contentsOf: hitoolboxURL), initialData)
    }

    // MARK: - Helpers

    private func builtExecutableURL(named name: String) throws -> URL {
        let testBundleURL = Bundle(for: Self.self).bundleURL
        let candidates = [
            testBundleURL
                .deletingLastPathComponent()
                .appendingPathComponent(name),
            Bundle.main.bundleURL
                .deletingLastPathComponent()
                .appendingPathComponent(name)
        ]
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return found
        }

        let configuration = testBundleURL.pathComponents.contains(where: {
            $0.caseInsensitiveCompare("release") == .orderedSame
        }) ? "release" : "debug"

        onDemandSwiftBuildLock.lock()
        defer { onDemandSwiftBuildLock.unlock() }

        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return found
        }

        let swiftCheck = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: ["swift", "--version"]
        )
        guard swiftCheck.exitCode == 0 else {
            throw NSError(
                domain: "InputMethodBundleInfoTests",
                code: Int(swiftCheck.exitCode),
                userInfo: [NSLocalizedDescriptionKey: "swift toolchain is unavailable for on-demand build of \(name): \(swiftCheck.stderr)"]
            )
        }

        let buildResult = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: ["swift", "build", "--package-path", rootURL.path, "--configuration", configuration, "--product", name]
        )
        guard buildResult.exitCode == 0 else {
            throw NSError(
                domain: "InputMethodBundleInfoTests",
                code: Int(buildResult.exitCode),
                userInfo: [NSLocalizedDescriptionKey: "swift build --configuration \(configuration) --product \(name) failed: \(buildResult.stderr)"]
            )
        }
        let binPathResult = try runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: ["swift", "build", "--package-path", rootURL.path, "--configuration", configuration, "--show-bin-path"]
        )
        let binDir = binPathResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard binPathResult.exitCode == 0, !binDir.isEmpty else {
            throw NSError(
                domain: "InputMethodBundleInfoTests",
                code: Int(binPathResult.exitCode),
                userInfo: [NSLocalizedDescriptionKey: "swift build --show-bin-path failed for \(name): \(binPathResult.stderr)"]
            )
        }
        let builtURL = URL(fileURLWithPath: binDir, isDirectory: true).appendingPathComponent(name)
        if FileManager.default.isExecutableFile(atPath: builtURL.path) {
            return builtURL
        }
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return found
        }
        throw NSError(
            domain: "InputMethodBundleInfoTests",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "Executable \(name) not found after build in \(candidates.map(\.path)) or \(builtURL.path)"]
        )
    }

    private func makeMinimalBundle(at bundle: URL) throws {
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        let executable = contents.appendingPathComponent("MacOS/KnowTypeInputMethodApp", isDirectory: false)
        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Frameworks", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Resources/rime-data", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Resources/KnowType_KnowTypeSettingsUI.bundle", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data().write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try Data().write(to: contents.appendingPathComponent("Frameworks/librime.1.dylib"))
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.knowtype.inputmethod.KnowType",
            "CFBundleShortVersionString": "0.0.0-test",
            "CFBundleVersion": "1"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
    }

    private func runDiagnoseJSON(
        homeURL: URL,
        bundleURL: URL,
        extraEnvironment: [String: String] = [:]
    ) throws -> Data {
        var env = try baseDiagnoseEnvironment(homeURL: homeURL)
        for (key, value) in extraEnvironment {
            env[key] = value
        }
        let result = try runProcess(
            executableURL: URL(fileURLWithPath: "/bin/bash"),
            arguments: [
                rootURL.appendingPathComponent("scripts/diagnose-inputmethod.sh").path,
                "--json",
                "--path",
                bundleURL.path
            ],
            environment: env
        )
        XCTAssertEqual(result.exitCode, 0, "diagnose-inputmethod.sh --json failed: \(result.stderr)")
        return Data(result.stdout.utf8)
    }

    private func runDiagnoseText(
        homeURL: URL,
        bundleURL: URL,
        extraEnvironment: [String: String] = [:]
    ) throws -> String {
        var env = try baseDiagnoseEnvironment(homeURL: homeURL)
        for (key, value) in extraEnvironment {
            env[key] = value
        }
        let result = try runProcess(
            executableURL: URL(fileURLWithPath: "/bin/bash"),
            arguments: [
                rootURL.appendingPathComponent("scripts/diagnose-inputmethod.sh").path,
                "--path",
                bundleURL.path
            ],
            environment: env
        )
        XCTAssertEqual(result.exitCode, 0, "diagnose-inputmethod.sh text mode failed: \(result.stderr)")
        return result.stdout
    }

    private func baseDiagnoseEnvironment(homeURL: URL) throws -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = homeURL.path
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["KNOWTYPE_INPUTSOURCE_TOOL"] = try builtExecutableURL(named: "knowtype-inputsource-tool").path
        env["KNOWTYPE_DIAGNOSTICS_TOOL"] = try builtExecutableURL(named: "knowtype-diagnostics-tool").path
        return env
    }

    private func runProcess(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil
    ) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-proc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let stdoutURL = tempDir.appendingPathComponent("stdout.txt")
        let stderrURL = tempDir.appendingPathComponent("stderr.txt")
        FileManager.default.createFile(atPath: stdoutURL.path, contents: nil)
        FileManager.default.createFile(atPath: stderrURL.path, contents: nil)

        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        let outHandle = try FileHandle(forWritingTo: stdoutURL)
        let errHandle = try FileHandle(forWritingTo: stderrURL)
        process.standardOutput = outHandle
        process.standardError = errHandle
        try process.run()
        process.waitUntilExit()
        try? outHandle.close()
        try? errHandle.close()

        return (
            process.terminationStatus,
            try String(contentsOf: stdoutURL, encoding: .utf8),
            try String(contentsOf: stderrURL, encoding: .utf8)
        )
    }
}

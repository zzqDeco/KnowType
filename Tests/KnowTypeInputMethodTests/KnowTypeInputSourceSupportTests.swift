import Foundation
import KnowTypeInputSourceSupport
import XCTest

final class KnowTypeInputSourceSupportTests: XCTestCase {
    func testStripLSRegisterSuffixRemovesDumpAddress() {
        XCTAssertEqual(
            KnowTypeLaunchServicesSupport.stripLSRegisterSuffix(
                "/Users/me/Library/Input Methods/KnowType.app (0x1234ABCD)"
            ),
            "/Users/me/Library/Input Methods/KnowType.app"
        )
        XCTAssertEqual(
            KnowTypeLaunchServicesSupport.stripLSRegisterSuffix("/Applications/KnowType.app"),
            "/Applications/KnowType.app"
        )
    }

    func testExpandedPathExpandsHomeOnlyAtPathStart() {
        XCTAssertEqual(KnowTypeLaunchServicesSupport.expandedPath("~", homeDirectory: "/tmp/home"), "/tmp/home")
        XCTAssertEqual(
            KnowTypeLaunchServicesSupport.expandedPath("~/Library/Input Methods", homeDirectory: "/tmp/home"),
            "/tmp/home/Library/Input Methods"
        )
        XCTAssertEqual(KnowTypeLaunchServicesSupport.expandedPath("/tmp/~literal", homeDirectory: "/tmp/home"), "/tmp/~literal")
    }

    func testParseLaunchServicesPathsExtractsDedupedSortedBundlePaths() {
        let dump = """
        bundle id:
            path: /tmp/Z.app
            identifier: com.knowtype.inputmethod.KnowType (0x123)
        bundle id:
            path: /tmp/A.app
            identifier: com.other.App
        bundle id:
            path: /tmp/A.app
            identifier: com.knowtype.inputmethod.KnowType
        bundle id:
            path: /tmp/Z.app
            identifier: com.knowtype.inputmethod.KnowType
        """

        XCTAssertEqual(
            KnowTypeLaunchServicesSupport.parseLaunchServicesPaths(
                bundleID: "com.knowtype.inputmethod.KnowType",
                dump: dump
            ),
            ["/tmp/A.app", "/tmp/Z.app"]
        )
    }

    func testCanonicalBundlePathResolvesExistingSymlinkAndKeepsMissingPath() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("knowtype-inputsource-support-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fileManager.removeItem(at: root)
        }
        let target = root.appendingPathComponent("Target.app", isDirectory: true)
        let link = root.appendingPathComponent("Link.app")
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertEqual(
            KnowTypeLaunchServicesSupport.canonicalBundlePath(link.path, fileManager: fileManager),
            target.path
        )
        XCTAssertEqual(
            KnowTypeLaunchServicesSupport.canonicalBundlePath(
                "~/Missing.app (0xFF)",
                fileManager: fileManager,
                homeDirectory: root.path
            ),
            root.appendingPathComponent("Missing.app").path
        )
    }

    func testUnregisterStaleLaunchServicesSkipsInstalledPathAndGarbageCollectsMissingFailures() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("knowtype-lsregister-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fileManager.removeItem(at: root)
        }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let current = root.appendingPathComponent("Current.app", isDirectory: true)
        let old = root.appendingPathComponent("Old.app", isDirectory: true)
        let missing = root.appendingPathComponent("Missing.app", isDirectory: true)
        try fileManager.createDirectory(at: current, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: old, withIntermediateDirectories: true)
        let lsregister = root.appendingPathComponent("lsregister")
        _ = fileManager.createFile(atPath: lsregister.path, contents: Data())
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lsregister.path)

        let dump = """
        bundle id:
            path: \(current.path)
            identifier: com.knowtype.inputmethod.KnowType
        bundle id:
            path: \(old.path)
            identifier: com.knowtype.inputmethod.KnowType
        bundle id:
            path: \(missing.path)
            identifier: com.knowtype.inputmethod.KnowType
        """
        var calls: [[String]] = []
        let unregistered = KnowTypeLaunchServicesSupport.unregisterStaleLaunchServices(
            path: current.path,
            bundleID: "com.knowtype.inputmethod.KnowType",
            lsregisterPath: lsregister.path,
            fileManager: fileManager,
            runner: { _, arguments in
                calls.append(arguments)
                if arguments == ["-dump"] {
                    return KnowTypeProcessResult(status: 0, output: dump)
                }
                if arguments == ["-u", old.path] || arguments == ["-gc"] {
                    return KnowTypeProcessResult(status: 0, output: "")
                }
                return KnowTypeProcessResult(status: 1, output: "")
            }
        )

        XCTAssertEqual(unregistered, 1)
        XCTAssertTrue(calls.contains(["-u", old.path]))
        XCTAssertTrue(calls.contains(["-u", missing.path]))
        XCTAssertTrue(calls.contains(["-gc"]))
        XCTAssertFalse(calls.contains(["-u", current.path]))
    }

    func testInputSourcePropertiesSignaturesAndOrderingRules() {
        let parent = KnowTypeInputSourceProperties(
            id: "com.knowtype.inputmethod.KnowType",
            type: "InputMode",
            isEnableCapable: true
        )
        let mode = KnowTypeInputSourceProperties(
            id: "com.knowtype.inputmethod.KnowType.Hans",
            modeID: "com.knowtype.inputmethod.KnowType.Hans",
            type: "InputMode",
            isEnabled: true,
            isSelectCapable: true
        )
        let betterActivation = KnowTypeInputSourceProperties(isEnableCapable: true, isSelectCapable: false)
        let worseActivation = KnowTypeInputSourceProperties(isEnableCapable: false, isSelectCapable: true)
        let betterSelection = KnowTypeInputSourceProperties(isEnabled: true, isSelectCapable: true)
        let worseSelection = KnowTypeInputSourceProperties(isEnabled: true, isSelectCapable: false)

        XCTAssertEqual(
            KnowTypeTISSupport.activationSignature(for: mode),
            "com.knowtype.inputmethod.KnowType.Hans|com.knowtype.inputmethod.KnowType.Hans|InputMode"
        )
        XCTAssertTrue(KnowTypeTISSupport.enableParentBeforeModes(parent, mode))
        XCTAssertTrue(KnowTypeTISSupport.disableModesBeforeParent(mode, parent))
        XCTAssertTrue(KnowTypeTISSupport.sourceIsBetterActivationTarget(betterActivation, than: worseActivation))
        XCTAssertTrue(KnowTypeTISSupport.sourceIsBetterSelectionTarget(betterSelection, than: worseSelection))
    }

    func testVisibleUserModeCountCountsEnabledSelectableUniqueIDs() {
        let sources = [
            KnowTypeInputSourceProperties(id: "a", isEnabled: true, isSelectCapable: true),
            KnowTypeInputSourceProperties(id: "a", isEnabled: true, isSelectCapable: true),
            KnowTypeInputSourceProperties(id: "b", isEnabled: true, isSelectCapable: false),
            KnowTypeInputSourceProperties(id: "c", isEnabled: false, isSelectCapable: true),
            KnowTypeInputSourceProperties(id: "d", isEnabled: true, isSelectCapable: true)
        ]

        XCTAssertEqual(KnowTypeTISSupport.visibleUserModeCount(sources), 2)
    }

    func testCFTypeSafeDecodersRejectMismatchedTypes() {
        XCTAssertEqual(KnowTypeTISSupport.decodeCFString("hello" as CFString), "hello")
        XCTAssertNil(KnowTypeTISSupport.decodeCFString(NSNumber(value: 42)))
        XCTAssertNil(KnowTypeTISSupport.decodeCFString(["a"] as CFArray))

        XCTAssertEqual(KnowTypeTISSupport.decodeCFBoolean(kCFBooleanTrue), true)
        XCTAssertEqual(KnowTypeTISSupport.decodeCFBoolean(kCFBooleanFalse), false)
        XCTAssertNil(KnowTypeTISSupport.decodeCFBoolean(NSNumber(value: 1)))
        XCTAssertNil(KnowTypeTISSupport.decodeCFBoolean("true" as CFString))
    }

    func testParseLaunchServicesPathsScopesRecordsAndPreservesPathColons() {
        let dump = """
        --------------------------------------------------------------------------------
        bundle id: Other (0x1)
            path: /Applications/Other.app
            canonical id: com.other.app
        --------------------------------------------------------------------------------
        plugin id: com.knowtype.inputmethod.KnowType (0x2)
            path: /Applications/Other.app/Contents/PlugIns/Fake.appex
            identifier: com.knowtype.inputmethod.KnowType
        --------------------------------------------------------------------------------
        claim id: 0x3
            identifier: com.knowtype.inputmethod.KnowType
        --------------------------------------------------------------------------------
        bundle id: KnowType (0x4)
            canonical id: com.knowtype.inputmethod.knowtype
            identifier: com.knowtype.inputmethod.KnowType (0x123)
            path: /Volumes/path:/KnowType.app (0x456)
        claim id: 0x5
            identifier: com.unrelated.claim
        """

        XCTAssertEqual(
            KnowTypeLaunchServicesSupport.parseLaunchServicesPaths(
                bundleID: "com.knowtype.inputmethod.KnowType",
                dump: dump
            ),
            ["/Volumes/path:/KnowType.app (0x456)"]
        )
    }

    func testRunProcessDecodesInvalidUTF8LossilyInsteadOfReturningEmpty() {
        let result = KnowTypeLaunchServicesSupport.runProcess(
            "/bin/sh",
            ["-c", "printf 'before\\377after'"]
        )

        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("before"))
        XCTAssertTrue(result.output.contains("after"))
    }

    func testPreferencePlistSupportFailsClosedOnCorruptNonDictNonArrayAndDanglingSymlink() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-plist-support-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // Missing file -> .missing
        let missingURL = root.appendingPathComponent("missing.plist")
        if case .missing = try KnowTypePreferencePlistSupport.loadDictionary(at: missingURL) {
            // ok
        } else {
            XCTFail("Expected .missing for absent plist")
        }

        // Corrupt plist -> throw invalidPropertyList
        let corruptURL = root.appendingPathComponent("corrupt.plist")
        try Data("not a valid plist <<<".utf8).write(to: corruptURL)
        XCTAssertThrowsError(try KnowTypePreferencePlistSupport.loadDictionary(at: corruptURL)) { error in
            guard case .invalidPropertyList? = error as? KnowTypePreferencePlistError else {
                XCTFail("Expected invalidPropertyList, got \(error)")
                return
            }
        }

        // Non-dictionary root -> throw nonDictionaryRoot
        let arrayRootURL = root.appendingPathComponent("array-root.plist")
        let arrayData = try PropertyListSerialization.data(fromPropertyList: ["a", "b"], format: .binary, options: 0)
        try arrayData.write(to: arrayRootURL)
        XCTAssertThrowsError(try KnowTypePreferencePlistSupport.loadDictionary(at: arrayRootURL)) { error in
            XCTAssertEqual(error as? KnowTypePreferencePlistError, .nonDictionaryRoot(path: arrayRootURL.path))
        }

        // Directory or dangling symlink -> throw unreadableFile (NOT .missing)
        let dirURL = root.appendingPathComponent("dir.plist", isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        XCTAssertThrowsError(try KnowTypePreferencePlistSupport.loadDictionary(at: dirURL)) { error in
            guard case .unreadableFile? = error as? KnowTypePreferencePlistError else {
                XCTFail("Expected unreadableFile for directory, got \(error)")
                return
            }
        }

        let danglingURL = root.appendingPathComponent("dangling.plist")
        try FileManager.default.createSymbolicLink(
            atPath: danglingURL.path,
            withDestinationPath: root.appendingPathComponent("nonexistent-target.plist").path
        )
        XCTAssertThrowsError(try KnowTypePreferencePlistSupport.loadDictionary(at: danglingURL)) { error in
            guard case .unreadableFile? = error as? KnowTypePreferencePlistError else {
                XCTFail("Expected unreadableFile for dangling symlink, got \(error)")
                return
            }
        }

        // arrayValue throws on non-array or non-dict elements
        XCTAssertThrowsError(
            try KnowTypePreferencePlistSupport.arrayValue(
                in: ["AppleSelectedInputSources": "corrupt"],
                key: "AppleSelectedInputSources",
                url: missingURL
            )
        ) { error in
            XCTAssertEqual(
                error as? KnowTypePreferencePlistError,
                .nonArrayValue(path: missingURL.path, key: "AppleSelectedInputSources")
            )
        }
        XCTAssertThrowsError(
            try KnowTypePreferencePlistSupport.arrayValue(
                in: ["AppleSelectedInputSources": ["not-a-dict"]],
                key: "AppleSelectedInputSources",
                url: missingURL
            )
        )
    }

    func testSafeSelectedInputSourcesNeverWritesEmptyAndPrefersLiveThenFallbackLayout() {
        let knowTypeMode: [String: Any] = [
            "Bundle ID": "com.knowtype.inputmethod.KnowType",
            "Input Mode": "com.knowtype.inputmethod.KnowType.Hans",
            "InputSourceKind": "Input Mode"
        ]
        let usLayout: [String: Any] = [
            "InputSourceKind": "Keyboard Layout",
            "KeyboardLayout ID": 0,
            "KeyboardLayout Name": "U.S."
        ]
        let abcLayout: [String: Any] = [
            "InputSourceKind": "Keyboard Layout",
            "KeyboardLayout ID": 252,
            "KeyboardLayout Name": "ABC"
        ]
        let isKnowType: ([String: Any]) -> Bool = { entry in
            (entry["Bundle ID"] as? String) == "com.knowtype.inputmethod.KnowType"
        }

        // 1. Live cfprefsd non-KnowType selected entry takes priority over history/enabled.
        let liveResult = KnowTypePreferencePlistSupport.safeSelectedInputSources(
            currentEntries: [knowTypeMode],
            liveSelectedEntries: [usLayout],
            historyEntries: [abcLayout],
            enabledEntries: [abcLayout],
            preferredLayoutName: "ABC",
            isExcluded: isKnowType
        )
        XCTAssertFalse(liveResult.refusedEmpty)
        XCTAssertTrue(liveResult.changed)
        XCTAssertEqual(liveResult.entries.count, 1)
        XCTAssertEqual(liveResult.entries.first?["KeyboardLayout Name"] as? String, "U.S.")

        // 2. When live selected is also KnowType, picks preferredLayoutName from history/enabled.
        let fallbackResult = KnowTypePreferencePlistSupport.safeSelectedInputSources(
            currentEntries: [knowTypeMode],
            liveSelectedEntries: [knowTypeMode],
            historyEntries: [usLayout],
            enabledEntries: [usLayout, abcLayout],
            preferredLayoutName: "ABC",
            isExcluded: isKnowType
        )
        XCTAssertFalse(fallbackResult.refusedEmpty)
        XCTAssertTrue(fallbackResult.changed)
        XCTAssertEqual(fallbackResult.entries.count, 1)
        XCTAssertEqual(fallbackResult.entries.first?["KeyboardLayout Name"] as? String, "ABC")

        // 3. When no fallback exists anywhere, refuses to write empty array.
        let refusedResult = KnowTypePreferencePlistSupport.safeSelectedInputSources(
            currentEntries: [knowTypeMode],
            liveSelectedEntries: [knowTypeMode],
            historyEntries: [knowTypeMode],
            enabledEntries: [knowTypeMode],
            preferredLayoutName: "ABC",
            isExcluded: isKnowType
        )
        XCTAssertTrue(refusedResult.refusedEmpty)
        XCTAssertFalse(refusedResult.changed)
        XCTAssertEqual(refusedResult.entries.count, 1)
    }

    @MainActor
    func testWaitPollIntervalPumpsMainRunLoopInsteadOfStarvingIt() {
        var didRunMainBlock = false
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            didRunMainBlock = true
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())

        KnowTypeTISSupport.waitPollInterval(0.05)

        XCTAssertTrue(didRunMainBlock)
    }
}

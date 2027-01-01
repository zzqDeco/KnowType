import Darwin
import XCTest
@testable import KnowTypeInputMethod
import KnowTypeAI
import KnowTypeCore

final class RimeConversionEngineTests: XCTestCase {
    func testUnavailableSessionTracksRawInputWithoutTraditionalCandidates() {
        let engine = RimeConversionEngine(configuration: nil)

        XCTAssertFalse(engine.isNativeActive)
        XCTAssertTrue(engine.process(.text("w")).handled)
        XCTAssertTrue(engine.process(.text("o")).handled)
        XCTAssertEqual(engine.snapshot.rawInput, "wo")
        XCTAssertEqual(engine.snapshot.preedit, "wo")
        XCTAssertTrue(engine.snapshot.candidates.isEmpty)
        XCTAssertEqual(engine.snapshot.engineName, "rime-unavailable")

        let result = engine.process(.space)

        XCTAssertFalse(result.handled)
        XCTAssertNil(result.commitText)
    }

    func testUnavailableSessionDoesNotCommitCandidateSelection() {
        let engine = RimeConversionEngine(configuration: nil)

        _ = engine.process(.text("n"))
        _ = engine.process(.text("i"))

        let result = engine.process(.selectCandidateOnCurrentPage(1))

        XCTAssertFalse(result.handled)
        XCTAssertNil(result.commitText)
        XCTAssertEqual(engine.snapshot.rawInput, "ni")
    }

    func testEngineExposesConfiguredSchemaIDForLexicalProfile() {
        let configuration = NativeRimeConfiguration(
            libraryURL: URL(fileURLWithPath: "/tmp/missing-librime.dylib"),
            sharedDataURL: URL(fileURLWithPath: "/tmp/missing-rime-data", isDirectory: true),
            userDataURL: URL(fileURLWithPath: "/tmp/missing-rime-user", isDirectory: true),
            logURL: URL(fileURLWithPath: "/tmp/missing-rime-logs", isDirectory: true),
            schemaID: "custom_schema"
        )

        let engine = RimeConversionEngine(configuration: configuration)

        XCTAssertEqual(engine.activeSchemaID, "custom_schema")
    }

    func testRimeSessionModeOptionsMapProcessStateToNativeOptionNames() {
        let options = RimeSessionModeOptions(
            state: InputModeState(
                textMode: .ascii,
                punctuationMode: .english,
                symbolWidth: .fullWidth
            )
        )

        XCTAssertEqual(options.asciiMode, true)
        XCTAssertEqual(options.asciiPunct, true)
        XCTAssertEqual(options.fullShape, true)
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: options.namedValues.map { ($0.name, $0.value) }),
            ["ascii_mode": true, "ascii_punct": true, "full_shape": true]
        )
    }

    func testModeSynchronizationRemainsColdStartReadOnlyWithoutNativeSession() throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-mode-sync-cold-start")
        defer {
            try? fileManager.removeItem(at: root)
        }
        let userData = root.appendingPathComponent("user", isDirectory: true)
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: root.appendingPathComponent("missing-rime-data", isDirectory: true),
            userDataURL: userData,
            logURL: logs
        )
        let engine = RimeConversionEngine(configuration: configuration)

        engine.synchronizeInputMode(
            InputModeSnapshot(
                state: InputModeState(
                    textMode: .ascii,
                    punctuationMode: .english,
                    symbolWidth: .fullWidth
                ),
                punctuationSource: .linked,
                generation: 3
            )
        )

        XCTAssertFalse(fileManager.fileExists(atPath: userData.path))
        XCTAssertFalse(fileManager.fileExists(atPath: logs.path))
        XCTAssertFalse(engine.isNativeActive)
    }

    func testNativeRimeSessionIsNotCreatedDuringEngineInitializationOrReadOnlyAccess() throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-lazy-cold-start")
        defer {
            try? fileManager.removeItem(at: root)
        }
        let userData = root.appendingPathComponent("user", isDirectory: true)
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: root.appendingPathComponent("missing-rime-data", isDirectory: true),
            userDataURL: userData,
            logURL: logs,
            schemaID: "custom_schema"
        )

        let engine = RimeConversionEngine(configuration: configuration)

        XCTAssertFalse(fileManager.fileExists(atPath: userData.path))
        XCTAssertFalse(fileManager.fileExists(atPath: logs.path))
        XCTAssertFalse(engine.isNativeActive)
        XCTAssertEqual(engine.activeSchemaID, "custom_schema")
        XCTAssertTrue(engine.snapshot.candidates.isEmpty)
        engine.reset()
        XCTAssertFalse(fileManager.fileExists(atPath: userData.path))
        XCTAssertFalse(fileManager.fileExists(atPath: logs.path))
    }

    func testNativeRimeSessionCreationIsDeferredUntilFirstProcessCall() throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-lazy-first-process")
        defer {
            try? fileManager.removeItem(at: root)
        }
        let userData = root.appendingPathComponent("user", isDirectory: true)
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: root.appendingPathComponent("missing-rime-data", isDirectory: true),
            userDataURL: userData,
            logURL: logs
        )
        let engine = RimeConversionEngine(configuration: configuration)

        XCTAssertFalse(fileManager.fileExists(atPath: userData.path))
        XCTAssertFalse(fileManager.fileExists(atPath: logs.path))

        _ = engine.process(.text("n"))

        XCTAssertTrue(fileManager.fileExists(atPath: userData.path))
        XCTAssertTrue(fileManager.fileExists(atPath: logs.path))
    }

    func testNativeRimeSessionCreationIsSkippedWhileRawBypassIsActive() throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-lazy-raw-bypass")
        defer {
            try? fileManager.removeItem(at: root)
        }
        let userData = root.appendingPathComponent("user", isDirectory: true)
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: root.appendingPathComponent("missing-rime-data", isDirectory: true),
            userDataURL: userData,
            logURL: logs
        )
        let engine = RimeConversionEngine(configuration: configuration)

        XCTAssertTrue(engine.process(.text("\u{E9}")).handled)
        XCTAssertTrue(engine.process(.text("n")).handled)
        XCTAssertFalse(engine.process(.pageDown).handled)

        XCTAssertFalse(fileManager.fileExists(atPath: userData.path))
        XCTAssertFalse(fileManager.fileExists(atPath: logs.path))
        XCTAssertFalse(engine.isNativeActive)
        XCTAssertEqual(engine.snapshot.rawInput, "\u{E9}n")
        XCTAssertEqual(engine.snapshot.engineName, "rime-raw-bypass")
    }

    func testUserDBSnapshotLocatorPrefersLocalInstallationSnapshot() throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-userdb-local-snapshot")
        defer {
            try? fileManager.removeItem(at: root)
        }
        let userData = root.appendingPathComponent("user", isDirectory: true)
        let sync = userData.appendingPathComponent("sync", isDirectory: true)
        let local = sync.appendingPathComponent("local-device", isDirectory: true)
        let other = sync.appendingPathComponent("other-device", isDirectory: true)
        try fileManager.createDirectory(at: local, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: other, withIntermediateDirectories: true)
        try """
        installation_id: "local-device"
        """.write(to: userData.appendingPathComponent("installation.yaml"), atomically: true, encoding: .utf8)
        let localSnapshot = local.appendingPathComponent("custom_dict.userdb.txt")
        let otherSnapshot = other.appendingPathComponent("custom_dict.userdb.txt")
        try "local\t本机\tc=1\n".write(to: localSnapshot, atomically: true, encoding: .utf8)
        try "other\t其他\tc=99\n".write(to: otherSnapshot, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: localSnapshot.path)
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2)], ofItemAtPath: otherSnapshot.path)
        let locator = RimeUserDBSnapshotLocator(fileManager: fileManager)

        let roots = locator.snapshotSearchRoots(syncDirectory: sync, userDataDirectory: userData)
        let selected = locator.findUserDBTextSnapshot(userDBName: "custom_dict", roots: roots)

        XCTAssertEqual(selected?.standardizedFileURL.path, localSnapshot.standardizedFileURL.path)
    }

    func testUserDBSnapshotLocatorChoosesLatestSnapshotDeterministicallyWithoutInstallationID() throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-userdb-deterministic-snapshot")
        defer {
            try? fileManager.removeItem(at: root)
        }
        let userData = root.appendingPathComponent("user", isDirectory: true)
        let sync = userData.appendingPathComponent("sync", isDirectory: true)
        let older = sync.appendingPathComponent("a-device", isDirectory: true)
        let newer = sync.appendingPathComponent("b-device", isDirectory: true)
        try fileManager.createDirectory(at: older, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: newer, withIntermediateDirectories: true)
        let olderSnapshot = older.appendingPathComponent("custom_dict.userdb.txt")
        let newerSnapshot = newer.appendingPathComponent("custom_dict.userdb.txt")
        try "old\t旧\tc=1\n".write(to: olderSnapshot, atomically: true, encoding: .utf8)
        try "new\t新\tc=2\n".write(to: newerSnapshot, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: olderSnapshot.path)
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2)], ofItemAtPath: newerSnapshot.path)
        let locator = RimeUserDBSnapshotLocator(fileManager: fileManager)

        let roots = locator.snapshotSearchRoots(syncDirectory: sync, userDataDirectory: userData)
        let selected = locator.findUserDBTextSnapshot(userDBName: "custom_dict", roots: roots)

        XCTAssertEqual(selected?.standardizedFileURL.path, newerSnapshot.standardizedFileURL.path)
    }

    func testUserDBTextSnapshotProviderReadsExistingSnapshotWithoutSyncing() async throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-userdb-existing-snapshot")
        defer {
            try? fileManager.removeItem(at: root)
        }
        let userData = root.appendingPathComponent("user", isDirectory: true)
        let sync = userData.appendingPathComponent("sync", isDirectory: true)
        try fileManager.createDirectory(at: sync, withIntermediateDirectories: true)
        let snapshotURL = sync.appendingPathComponent("pinyin_simp.userdb.txt")
        try "ni\t你\tc=12 d=0\n".write(to: snapshotURL, atomically: true, encoding: .utf8)
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: root.appendingPathComponent("share", isDirectory: true),
            userDataURL: userData,
            logURL: root.appendingPathComponent("logs", isDirectory: true),
            schemaID: "pinyin_simp"
        )
        let session = FakeRimeUserDBSnapshotSession(
            syncResult: false,
            userDataDirectory: userData,
            userDataSyncDirectory: sync,
            userDictionaryName: nil
        )
        let provider = RimeUserDBTextSnapshotProvider(
            configuration: configuration,
            sessionFactory: { _ in session }
        )

        let snapshot = try await provider.userDBTextSnapshot(schemaID: "pinyin_simp")

        XCTAssertEqual(snapshot.fileURL.standardizedFileURL.path, snapshotURL.standardizedFileURL.path)
        XCTAssertTrue(snapshot.content.contains("你"))
        XCTAssertEqual(session.syncCallCount, 0)
    }

    func testUserDBTextSnapshotProviderSyncsOnlyOnExplicitSyncedSnapshot() async throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-userdb-explicit-sync")
        defer {
            try? fileManager.removeItem(at: root)
        }
        let userData = root.appendingPathComponent("user", isDirectory: true)
        let sync = userData.appendingPathComponent("sync", isDirectory: true)
        try fileManager.createDirectory(at: sync, withIntermediateDirectories: true)
        let snapshotURL = sync.appendingPathComponent("pinyin_simp.userdb.txt")
        try "wo\t我\tc=21 d=0\n".write(to: snapshotURL, atomically: true, encoding: .utf8)
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: root.appendingPathComponent("share", isDirectory: true),
            userDataURL: userData,
            logURL: root.appendingPathComponent("logs", isDirectory: true),
            schemaID: "pinyin_simp"
        )
        let session = FakeRimeUserDBSnapshotSession(
            syncResult: true,
            userDataDirectory: userData,
            userDataSyncDirectory: sync,
            userDictionaryName: nil
        )
        let provider = RimeUserDBTextSnapshotProvider(
            configuration: configuration,
            sessionFactory: { _ in session }
        )

        let snapshot = try await provider.syncedUserDBTextSnapshot(schemaID: "pinyin_simp")

        XCTAssertEqual(snapshot.fileURL.standardizedFileURL.path, snapshotURL.standardizedFileURL.path)
        XCTAssertTrue(snapshot.content.contains("我"))
        XCTAssertEqual(session.syncCallCount, 1)
    }

    func testUnavailableSessionPreservesRawBypassForNonASCIIInput() {
        let engine = RimeConversionEngine(configuration: nil)

        XCTAssertTrue(engine.process(.text("n")).handled)
        XCTAssertTrue(engine.process(.text("i")).handled)
        XCTAssertTrue(engine.process(.text("\u{E9}")).handled)

        XCTAssertEqual(engine.snapshot.rawInput, "ni\u{E9}")
        XCTAssertTrue(engine.snapshot.candidates.isEmpty)
        XCTAssertEqual(engine.snapshot.engineName, "rime-raw-bypass")
    }

    func testNativeRawInputMirrorUsesPreeditAfterHandledTextChangingNativeActionWithoutRawInput() {
        let partialSnapshot = ConversionEngineSnapshot(
            rawInput: "",
            preedit: "ceshi",
            candidates: [
                ConversionEngineCandidate(text: "测试", index: 0, source: "rime-native")
            ],
            highlightedIndex: 0,
            pageSize: 5,
            pageNumber: 0,
            isLastPage: false,
            engineName: "rime-native"
        )
        let result = ConversionEngineResult(handled: true, snapshot: partialSnapshot)

        XCTAssertEqual(
            NativeRawInputMirrorPolicy.updatedMirror(
                current: "woxiangceshi",
                key: .space,
                result: result
            ),
            "ceshi"
        )
        XCTAssertEqual(
            NativeRawInputMirrorPolicy.updatedMirror(
                current: "woxiangceshi",
                key: .selectCandidateOnCurrentPage(0),
                result: result
            ),
            "ceshi"
        )
        XCTAssertEqual(
            NativeRawInputMirrorPolicy.updatedMirror(
                current: "woxiangceshi",
                key: .selectCandidate(0),
                result: result
            ),
            "ceshi"
        )
        XCTAssertEqual(
            NativeRawInputMirrorPolicy.updatedMirror(
                current: "woxiangceshi",
                key: .commitComposition,
                result: result
            ),
            "ceshi"
        )
    }

    func testNativeRawInputMirrorKeepsCurrentMirrorForHighlightAndPagingWithoutRawInput() {
        let pageSnapshot = ConversionEngineSnapshot(
            rawInput: "",
            preedit: "shi",
            candidates: [
                ConversionEngineCandidate(text: "是", index: 0, source: "rime-native")
            ],
            highlightedIndex: 1,
            pageSize: 5,
            pageNumber: 1,
            isLastPage: false,
            engineName: "rime-native"
        )
        let result = ConversionEngineResult(handled: true, snapshot: pageSnapshot)

        XCTAssertEqual(
            NativeRawInputMirrorPolicy.updatedMirror(
                current: "shi",
                key: .highlightCandidateOnCurrentPage(1),
                result: result
            ),
            "shi"
        )
        XCTAssertEqual(
            NativeRawInputMirrorPolicy.updatedMirror(
                current: "shi",
                key: .pageDown,
                result: result
            ),
            "shi"
        )
        XCTAssertEqual(
            NativeRawInputMirrorPolicy.updatedMirror(
                current: "shi",
                key: .pageUp,
                result: result
            ),
            "shi"
        )
    }

    func testNativeRawInputMirrorClearsWhenHandledNativeActionClearsComposition() {
        let result = ConversionEngineResult(
            handled: true,
            commitText: "我",
            snapshot: ConversionEngineSnapshot(rawInput: "", preedit: "", engineName: "rime-native")
        )

        XCTAssertEqual(
            NativeRawInputMirrorPolicy.updatedMirror(
                current: "wo",
                key: .space,
                result: result
            ),
            ""
        )
    }

    func testNativeConfigurationExpandsTildeEnvironmentPaths() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let url = NativeRimeConfiguration.environmentFileURL(
            path: "~/Library/Application Support/KnowType/Rime",
            isDirectory: true
        )

        XCTAssertEqual(
            url.standardizedFileURL.path,
            home
                .appendingPathComponent("Library/Application Support/KnowType/Rime", isDirectory: true)
                .standardizedFileURL
                .path
        )
        XCTAssertTrue(url.hasDirectoryPath)
    }

    func testSourceTreeRimeArtifactsRequireExplicitOptIn() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("knowtype-rime-source-opt-in-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fileManager.removeItem(at: root)
        }
        let libraryDirectory = root.appendingPathComponent("Vendor/Rime/dist/lib", isDirectory: true)
        let sharedDirectory = root.appendingPathComponent("Vendor/Rime/share", isDirectory: true)
        try fileManager.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: sharedDirectory, withIntermediateDirectories: true)
        fileManager.createFile(
            atPath: libraryDirectory.appendingPathComponent("librime.1.dylib").path,
            contents: Data()
        )
        fileManager.createFile(
            atPath: sharedDirectory.appendingPathComponent("pinyin_simp.schema.yaml").path,
            contents: Data()
        )
        let defaultConfiguration = NativeRimeConfiguration.defaultConfiguration(
            environment: [:],
            currentDirectoryURL: root
        )
        XCTAssertNotEqual(
            defaultConfiguration?.libraryURL.standardizedFileURL.path,
            libraryDirectory.appendingPathComponent("librime.1.dylib").standardizedFileURL.path
        )
        XCTAssertNotEqual(
            defaultConfiguration?.sharedDataURL.standardizedFileURL.path,
            sharedDirectory.standardizedFileURL.path
        )

        let optInConfiguration = NativeRimeConfiguration.defaultConfiguration(
            environment: ["KNOWTYPE_RIME_ENABLED": "1"],
            currentDirectoryURL: root
        )
        XCTAssertEqual(
            optInConfiguration?.libraryURL.standardizedFileURL.path,
            libraryDirectory.appendingPathComponent("librime.1.dylib").standardizedFileURL.path
        )
        XCTAssertEqual(
            optInConfiguration?.sharedDataURL.standardizedFileURL.path,
            sharedDirectory.standardizedFileURL.path
        )
    }

    func testNativeRimePrewarmHandlesMissingConfiguration() {
        XCTAssertFalse(RimeConversionEngine.prewarmNativeSession(configuration: nil))
    }

    func testPrewarmCachesAndReusesSessionOnMatchingForegroundCreation() throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-prewarm-cache-reuse")
        defer {
            try? fileManager.removeItem(at: root)
        }
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: root.appendingPathComponent("share", isDirectory: true),
            userDataURL: root.appendingPathComponent("user", isDirectory: true),
            logURL: root.appendingPathComponent("logs", isDirectory: true),
            schemaID: "pinyin_simp"
        )
        let counterLock = NSLock()
        nonisolated(unsafe) var nextTag = 1
        nonisolated(unsafe) var destroyedTags: [Int] = []

        NativeRimeSession.withSessionPointerHooksForTesting(
            create: { _ in
                counterLock.lock()
                defer { counterLock.unlock() }
                let tag = nextTag
                nextTag += 1
                return OpaquePointer(bitPattern: tag)
            },
            destroy: { pointer in
                counterLock.lock()
                defer { counterLock.unlock() }
                destroyedTags.append(Int(bitPattern: pointer))
            }
        ) {
            XCTAssertTrue(RimeConversionEngine.prewarmNativeSession(configuration: configuration))
            let afterPrewarm = NativeRimeSession.prewarmMetricsForTesting()
            XCTAssertEqual(afterPrewarm.sessionCreateCalls, 1)
            XCTAssertEqual(afterPrewarm.prewarmCacheHits, 0)
            XCTAssertTrue(afterPrewarm.hasCachedSession)
            XCTAssertTrue(destroyedTags.isEmpty)

            let firstForeground = NativeRimeSession.createForeground(configuration: configuration)
            guard case .created(let claimedSession) = firstForeground else {
                XCTFail("Expected foreground creation to claim cached prewarmed session")
                return
            }
            let afterFirstClaim = NativeRimeSession.prewarmMetricsForTesting()
            XCTAssertEqual(afterFirstClaim.sessionCreateCalls, 1)
            XCTAssertEqual(afterFirstClaim.prewarmCacheHits, 1)
            XCTAssertFalse(afterFirstClaim.hasCachedSession)
            XCTAssertTrue(destroyedTags.isEmpty)

            let secondForeground = NativeRimeSession.createForeground(configuration: configuration)
            guard case .created(let secondSession) = secondForeground else {
                XCTFail("Expected second foreground creation to create a new session")
                return
            }
            XCTAssertFalse(claimedSession === secondSession)
            let afterSecondClaim = NativeRimeSession.prewarmMetricsForTesting()
            XCTAssertEqual(afterSecondClaim.sessionCreateCalls, 2)
            XCTAssertEqual(afterSecondClaim.prewarmCacheHits, 1)
        }
        XCTAssertEqual(destroyedTags.sorted(), [1, 2])
    }

    func testDefaultUserDBTextSnapshotProviderReadsSnapshotWithoutCreatingNativeSession() async throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-userdb-no-session")
        defer {
            try? fileManager.removeItem(at: root)
        }
        let sharedData = root.appendingPathComponent("share", isDirectory: true)
        let userData = root.appendingPathComponent("user", isDirectory: true)
        let customSync = root.appendingPathComponent("Rime Sync", isDirectory: true)
        let installationSync = customSync.appendingPathComponent("mac-local", isDirectory: true)
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        try fileManager.createDirectory(at: sharedData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: userData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: installationSync, withIntermediateDirectories: true)
        try """
        installation_id: "mac-local" # machine id
        sync_dir: "\(customSync.path)" # shared snapshots
        """.write(
            to: userData.appendingPathComponent("installation.yaml"),
            atomically: true,
            encoding: .utf8
        )
        try """
        schema:
          schema_id: custom_schema
        translator:
          dictionary: fallback_dict
          user_dict: "custom_user_dict" # custom dict comment
        reverse_lookup:
          dictionary: stroke
        """.write(
            to: sharedData.appendingPathComponent("custom_schema.schema.yaml"),
            atomically: true,
            encoding: .utf8
        )
        let snapshotURL = installationSync.appendingPathComponent("custom_user_dict.userdb.txt")
        try "ceshi\t测试\tc=8 d=0\n".write(to: snapshotURL, atomically: true, encoding: .utf8)

        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: sharedData,
            userDataURL: userData,
            logURL: logs,
            schemaID: "custom_schema"
        )
        NativeRimeSession.resetPrewarmStateForTesting()
        let provider = RimeUserDBTextSnapshotProvider(
            configuration: configuration
        )

        let snapshot = try await provider.userDBTextSnapshot(schemaID: "custom_schema")
        let metrics = NativeRimeSession.prewarmMetricsForTesting()

        XCTAssertEqual(snapshot.fileURL.standardizedFileURL.path, snapshotURL.standardizedFileURL.path)
        XCTAssertTrue(snapshot.content.contains("测试"))
        XCTAssertEqual(metrics.sessionCreateCalls, 0)
        XCTAssertFalse(fileManager.fileExists(atPath: logs.path))
    }

    func testNativeRawInputMirrorClearsWhenUnhandledNativeActionHasNoComposition() {
        let emptyResult = ConversionEngineResult(
            handled: false,
            snapshot: ConversionEngineSnapshot(rawInput: "", preedit: "", engineName: "rime-native")
        )

        XCTAssertEqual(
            NativeRawInputMirrorPolicy.updatedMirror(
                current: "stale",
                key: .space,
                result: emptyResult
            ),
            ""
        )
    }

    func testNativeRimePrewarmKeepsFirstProcessUsableWhenArtifactsAreAvailable() throws {
        let environment = ["KNOWTYPE_RIME_ENABLED": "1"]
        guard var configuration = NativeRimeConfiguration.defaultConfiguration(environment: environment) else {
            throw XCTSkip("Pinned librime artifacts are not prepared in Vendor/Rime")
        }
        let sandbox = RimeProcessSandbox.directory
        configuration.userDataURL = sandbox.appendingPathComponent("user", isDirectory: true)
        configuration.logURL = sandbox.appendingPathComponent("logs", isDirectory: true)

        NativeRimeSession.resetPrewarmStateForTesting()
        XCTAssertTrue(RimeConversionEngine.prewarmNativeSession(configuration: configuration))
        XCTAssertEqual(NativeRimeSession.prewarmMetricsForTesting().sessionCreateCalls, 1)
        XCTAssertTrue(NativeRimeSession.prewarmMetricsForTesting().hasCachedSession)

        let engine = RimeConversionEngine(configuration: configuration)
        XCTAssertTrue(engine.process(.text("n")).handled)
        guard engine.isNativeActive else {
            throw XCTSkip("librime could not create a native session")
        }
        let metricsAfterFirstKey = NativeRimeSession.prewarmMetricsForTesting()
        XCTAssertEqual(metricsAfterFirstKey.sessionCreateCalls, 1)
        XCTAssertEqual(metricsAfterFirstKey.prewarmCacheHits, 1)
        XCTAssertFalse(metricsAfterFirstKey.hasCachedSession)
        XCTAssertTrue(engine.process(.text("i")).handled)
        XCTAssertFalse(engine.snapshot.candidates.isEmpty)
    }

    func testNativeRimeSessionSmokeWhenArtifactsAreAvailable() throws {
        let environment = ["KNOWTYPE_RIME_ENABLED": "1"]
        guard var configuration = NativeRimeConfiguration.defaultConfiguration(environment: environment) else {
            throw XCTSkip("Pinned librime artifacts are not prepared in Vendor/Rime")
        }
        let sandbox = RimeProcessSandbox.directory
        configuration.userDataURL = sandbox.appendingPathComponent("user", isDirectory: true)
        configuration.logURL = sandbox.appendingPathComponent("logs", isDirectory: true)

        let engine = RimeConversionEngine(configuration: configuration)
        XCTAssertTrue(engine.process(.text("w")).handled)
        guard engine.isNativeActive else {
            throw XCTSkip("librime could not create a native session")
        }

        XCTAssertTrue(engine.process(.text("o")).handled)
        guard !engine.snapshot.candidates.isEmpty else {
            throw XCTSkip("Rime shared data is not installed")
        }

        let result = engine.process(.space)

        XCTAssertNotNil(result.commitText)
        XCTAssertFalse(result.commitText?.isEmpty ?? true)
    }

    func testNativeRimeModeOptionsApplyOnCreationAndGenerationChangeWhenArtifactsAreAvailable() throws {
        let environment = ["KNOWTYPE_RIME_ENABLED": "1"]
        guard var configuration = NativeRimeConfiguration.defaultConfiguration(environment: environment) else {
            throw XCTSkip("Pinned librime artifacts are not prepared in Vendor/Rime")
        }
        let sandbox = RimeProcessSandbox.directory
        configuration.userDataURL = sandbox.appendingPathComponent("user", isDirectory: true)
        configuration.logURL = sandbox.appendingPathComponent("logs", isDirectory: true)
        let engine = RimeConversionEngine(configuration: configuration)
        let fullWidthASCII = InputModeSnapshot(
            state: InputModeState(
                textMode: .ascii,
                punctuationMode: .english,
                symbolWidth: .fullWidth
            ),
            punctuationSource: .linked,
            generation: 7
        )

        engine.synchronizeInputMode(fullWidthASCII)
        _ = engine.process(.text("a"))
        guard engine.isNativeActive else {
            throw XCTSkip("librime could not create a native session")
        }

        XCTAssertEqual(engine.nativeOptionValue("ascii_mode"), true)
        XCTAssertEqual(engine.nativeOptionValue("ascii_punct"), true)
        XCTAssertEqual(engine.nativeOptionValue("full_shape"), true)

        engine.synchronizeInputMode(
            InputModeSnapshot(
                state: InputModeState(),
                punctuationSource: .linked,
                generation: 8
            )
        )

        XCTAssertEqual(engine.nativeOptionValue("ascii_mode"), false)
        XCTAssertEqual(engine.nativeOptionValue("ascii_punct"), false)
        XCTAssertEqual(engine.nativeOptionValue("full_shape"), false)
    }

    func testNativeRimeModeGenerationChangeAppliesDuringActiveCompositionWhenArtifactsAreAvailable() throws {
        let environment = ["KNOWTYPE_RIME_ENABLED": "1"]
        guard var configuration = NativeRimeConfiguration.defaultConfiguration(environment: environment) else {
            throw XCTSkip("Pinned librime artifacts are not prepared in Vendor/Rime")
        }
        let sandbox = RimeProcessSandbox.directory
        configuration.userDataURL = sandbox.appendingPathComponent("user", isDirectory: true)
        configuration.logURL = sandbox.appendingPathComponent("logs", isDirectory: true)
        let engine = RimeConversionEngine(configuration: configuration)

        XCTAssertTrue(engine.process(.text("n")).handled)
        guard engine.isNativeActive else {
            throw XCTSkip("librime could not create a native session")
        }
        XCTAssertTrue(engine.snapshot.hasComposition)

        engine.synchronizeInputMode(
            InputModeSnapshot(
                state: InputModeState(
                    textMode: .chinese,
                    punctuationMode: .english,
                    symbolWidth: .fullWidth
                ),
                punctuationSource: .manual,
                generation: 1
            )
        )

        XCTAssertEqual(engine.nativeOptionValue("ascii_mode"), false)
        XCTAssertEqual(engine.nativeOptionValue("ascii_punct"), true)
        XCTAssertEqual(engine.nativeOptionValue("full_shape"), true)
        XCTAssertTrue(engine.snapshot.hasComposition)
    }

    func testNativeRimePageDownChangesCurrentPageSnapshotWhenArtifactsAreAvailable() throws {
        let environment = ["KNOWTYPE_RIME_ENABLED": "1"]
        guard var configuration = NativeRimeConfiguration.defaultConfiguration(environment: environment) else {
            throw XCTSkip("Pinned librime artifacts are not prepared in Vendor/Rime")
        }
        let sandbox = RimeProcessSandbox.directory
        configuration.userDataURL = sandbox.appendingPathComponent("user", isDirectory: true)
        configuration.logURL = sandbox.appendingPathComponent("logs", isDirectory: true)

        let engine = RimeConversionEngine(configuration: configuration)
        XCTAssertTrue(engine.process(.text("s")).handled)
        guard engine.isNativeActive else {
            throw XCTSkip("librime could not create a native session")
        }

        for character in "hi" {
            XCTAssertTrue(engine.process(.text(String(character))).handled)
        }
        let firstPage = engine.snapshot.candidates.map(\.text)
        guard !firstPage.isEmpty, !engine.snapshot.isLastPage else {
            throw XCTSkip("Rime shared data did not expose multiple pages for paging smoke input")
        }

        let result = engine.process(.pageDown)

        XCTAssertTrue(result.handled)
        XCTAssertEqual(engine.snapshot.pageNumber, 1)
        XCTAssertNotEqual(engine.snapshot.candidates.map(\.text), firstPage)
    }

    func testNativeNonASCIIBypassPreservesRawWithoutTraditionalFallbackWhenArtifactsAreAvailable() throws {
        let environment = ["KNOWTYPE_RIME_ENABLED": "1"]
        guard var configuration = NativeRimeConfiguration.defaultConfiguration(environment: environment) else {
            throw XCTSkip("Pinned librime artifacts are not prepared in Vendor/Rime")
        }
        let sandbox = RimeProcessSandbox.directory
        configuration.userDataURL = sandbox.appendingPathComponent("user", isDirectory: true)
        configuration.logURL = sandbox.appendingPathComponent("logs", isDirectory: true)

        let engine = RimeConversionEngine(configuration: configuration)
        XCTAssertTrue(engine.process(.text("n")).handled)
        guard engine.isNativeActive else {
            throw XCTSkip("librime could not create a native session")
        }

        XCTAssertTrue(engine.process(.text("i")).handled)
        let existingComposition = engine.snapshot.rawInput.isEmpty
            ? engine.snapshot.preedit
            : engine.snapshot.rawInput
        XCTAssertFalse(existingComposition.isEmpty)

        XCTAssertTrue(engine.process(.text("\u{E9}")).handled)

        XCTAssertFalse(engine.isNativeActive)
        XCTAssertEqual(engine.snapshot.rawInput, "\(existingComposition)\u{E9}")
        XCTAssertTrue(engine.snapshot.candidates.isEmpty)
        XCTAssertEqual(engine.snapshot.engineName, "rime-raw-bypass")
    }

    func testPrewarmReplacementDestroysSupersededBoxPointerExactlyOnce() throws {
        let root = temporaryDirectory(name: "rime-prewarm-single-owner")
        defer { try? FileManager.default.removeItem(at: root) }
        let configA = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-a.dylib"),
            sharedDataURL: root.appendingPathComponent("share-a", isDirectory: true),
            userDataURL: root.appendingPathComponent("user-a", isDirectory: true),
            logURL: root.appendingPathComponent("logs-a", isDirectory: true),
            schemaID: "pinyin_simp"
        )
        let configB = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-b.dylib"),
            sharedDataURL: root.appendingPathComponent("share-b", isDirectory: true),
            userDataURL: root.appendingPathComponent("user-b", isDirectory: true),
            logURL: root.appendingPathComponent("logs-b", isDirectory: true),
            schemaID: "luna_pinyin"
        )
        let lock = NSLock()
        nonisolated(unsafe) var nextTag = 100
        nonisolated(unsafe) var destroyedTags: [Int] = []

        NativeRimeSession.withSessionPointerHooksForTesting(
            create: { _ in
                lock.lock()
                defer { lock.unlock() }
                let tag = nextTag
                nextTag += 1
                return OpaquePointer(bitPattern: tag)
            },
            destroy: { pointer in
                lock.lock()
                defer { lock.unlock() }
                destroyedTags.append(Int(bitPattern: pointer))
            }
        ) {
            XCTAssertTrue(NativeRimeSession.prewarm(configuration: configA))
            // Second prewarm with different configuration replaces cached box and destroys old pointer once.
            XCTAssertTrue(NativeRimeSession.prewarm(configuration: configB))
            // Claiming cached box transfers ownership to NativeRimeSession without destroying it yet.
            guard case .created(let claimed) = NativeRimeSession.createForeground(configuration: configB) else {
                XCTFail("Expected foreground session")
                return
            }
            _ = claimed
        }

        XCTAssertEqual(destroyedTags.sorted(), [100, 101])
    }

    func testUserDBSnapshotProviderIgnoresNestedDictionaryKeysInsideTranslatorSubBlocks() async throws {
        let fileManager = FileManager.default
        let root = temporaryDirectory(name: "rime-translator-indent")
        defer { try? fileManager.removeItem(at: root) }
        let sharedData = root.appendingPathComponent("share", isDirectory: true)
        let userData = root.appendingPathComponent("user", isDirectory: true)
        let syncDir = userData.appendingPathComponent("sync/mac-local", isDirectory: true)
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        try fileManager.createDirectory(at: sharedData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: syncDir, withIntermediateDirectories: true)
        try """
        installation_id: mac-local
        """.write(
            to: userData.appendingPathComponent("installation.yaml"),
            atomically: true,
            encoding: .utf8
        )
        try """
        schema:
          schema_id: nested_schema
        translator:
          comment_format:
            dictionary: wrong_nested_dict
            user_dict: wrong_nested_user_dict
          dictionary: real_top_dict
          nested_after:
            user_dict: wrong_after_user_dict
        """.write(
            to: sharedData.appendingPathComponent("nested_schema.schema.yaml"),
            atomically: true,
            encoding: .utf8
        )
        let expectedURL = syncDir.appendingPathComponent("real_top_dict.userdb.txt")
        try "ceshi\t测试\t5\n".write(to: expectedURL, atomically: true, encoding: .utf8)

        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: sharedData,
            userDataURL: userData,
            logURL: logs,
            schemaID: "nested_schema"
        )
        let provider = RimeUserDBTextSnapshotProvider(configuration: configuration)
        let snapshot = try await provider.userDBTextSnapshot(schemaID: "nested_schema")
        XCTAssertEqual(snapshot.fileURL.lastPathComponent, "real_top_dict.userdb.txt")
    }

    func testTransientCreateForegroundFailureRecoversOnSubsequentReset() throws {
        let root = temporaryDirectory(name: "rime-transient-failure-recovery")
        defer { try? FileManager.default.removeItem(at: root) }
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: root.appendingPathComponent("share", isDirectory: true),
            userDataURL: root.appendingPathComponent("user", isDirectory: true),
            logURL: root.appendingPathComponent("logs", isDirectory: true),
            schemaID: "pinyin_simp"
        )
        let lock = NSLock()
        nonisolated(unsafe) var attempts = 0
        nonisolated(unsafe) var destroyedTags: [Int] = []

        NativeRimeSession.withSessionPointerHooksForTesting(
            create: { _ in
                lock.lock()
                defer { lock.unlock() }
                attempts += 1
                if attempts == 1 {
                    return nil
                }
                return OpaquePointer(bitPattern: 42)
            },
            destroy: { pointer in
                lock.lock()
                defer { lock.unlock() }
                destroyedTags.append(Int(bitPattern: pointer))
            }
        ) {
            let engine = RimeConversionEngine(configuration: configuration)
            // First attempt fails transiently.
            XCTAssertTrue(engine.process(.text("n")).handled)
            XCTAssertFalse(engine.isNativeActive)
            XCTAssertEqual(attempts, 1)

            // Subsequent session after reset retries and recovers instead of staying bricked.
            engine.reset()
            let creation = NativeRimeSession.createForeground(configuration: configuration)
            guard case .created(let recoveredSession) = creation else {
                XCTFail("Expected retry after transient failure to succeed")
                return
            }
            _ = recoveredSession
            XCTAssertEqual(attempts, 2)
        }
        XCTAssertEqual(destroyedTags, [42])
    }

    func testSpeculativePrewarmInFlightExposesCanPreemptPendingNativePrewarm() throws {
        let root = temporaryDirectory(name: "rime-prewarm-in-flight-flag")
        defer { try? FileManager.default.removeItem(at: root) }
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing-librime.dylib"),
            sharedDataURL: root.appendingPathComponent("share", isDirectory: true),
            userDataURL: root.appendingPathComponent("user", isDirectory: true),
            logURL: root.appendingPathComponent("logs", isDirectory: true),
            schemaID: "pinyin_simp"
        )
        let prewarmEntered = DispatchSemaphore(value: 0)
        let releasePrewarm = DispatchSemaphore(value: 0)
        let prewarmFinished = DispatchSemaphore(value: 0)
        let lock = NSLock()
        nonisolated(unsafe) var destroyedTags: [Int] = []

        NativeRimeSession.withSessionPointerHooksForTesting(
            create: { _ in
                prewarmEntered.signal()
                releasePrewarm.wait()
                return OpaquePointer(bitPattern: 77)
            },
            destroy: { pointer in
                lock.lock()
                defer { lock.unlock() }
                destroyedTags.append(Int(bitPattern: pointer))
            }
        ) {
            DispatchQueue.global(qos: .utility).async {
                _ = NativeRimeSession.prewarm(configuration: configuration)
                prewarmFinished.signal()
            }
            XCTAssertEqual(prewarmEntered.wait(timeout: .now() + 2), .success)

            let engine = RimeConversionEngine(configuration: configuration)
            XCTAssertTrue(NativeRimeSession.isSpeculativePrewarmInFlight)
            XCTAssertTrue(engine.canPreemptPendingNativePrewarm)
            XCTAssertTrue(engine.process(.text("n")).handled)
            XCTAssertFalse(engine.isNativeActive)
            XCTAssertTrue(engine.canPreemptPendingNativePrewarm)

            releasePrewarm.signal()
            XCTAssertEqual(prewarmFinished.wait(timeout: .now() + 2), .success)

            // Even after background prewarm completes before the next keystroke,
            // canPreemptPendingNativePrewarm stays true so Space claims the cached session.
            XCTAssertFalse(NativeRimeSession.isSpeculativePrewarmInFlight)
            XCTAssertTrue(NativeRimeSession.hasPrewarmedSession(for: configuration))
            XCTAssertTrue(engine.canPreemptPendingNativePrewarm)
        }
        XCTAssertEqual(destroyedTags, [77])
    }

    func testConversionSnapshotSuggestionResponseSkipsWriteOnlyProtectedRanges() throws {
        let snapshot = ConversionEngineSnapshot(
            rawInput: "api",
            preedit: "api",
            candidates: [
                ConversionEngineCandidate(text: "https://example.com/api_v1", index: 0, source: "rime-native"),
                ConversionEngineCandidate(text: "camelCaseToken", index: 1, source: "rime-native")
            ],
            engineName: "rime-native"
        )

        let response = try XCTUnwrap(snapshot.suggestionResponse(originalRawInput: "api"))

        XCTAssertEqual(response.prefixCandidates.count, 2)
        XCTAssertTrue(response.prefixCandidates.allSatisfy { $0.protectedRanges.isEmpty })
    }

    func testRimeBridgeSerializesConcurrentTypingAndSync() throws {
        let environment = ["KNOWTYPE_RIME_ENABLED": "1"]
        guard var configuration = NativeRimeConfiguration.defaultConfiguration(environment: environment) else {
            throw XCTSkip("Pinned librime artifacts are not prepared in Vendor/Rime")
        }
        let sandbox = RimeProcessSandbox.directory
        configuration.userDataURL = sandbox.appendingPathComponent("user", isDirectory: true)
        configuration.logURL = sandbox.appendingPathComponent("logs", isDirectory: true)

        guard let typingSession = NativeRimeSession(configuration: configuration),
              let syncSession = NativeRimeSession(configuration: configuration) else {
            throw XCTSkip("librime could not create native sessions")
        }

        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            for _ in 0..<25 {
                _ = typingSession.process(.text("n"))
                _ = typingSession.process(.text("i"))
                _ = typingSession.process(.space)
                typingSession.reset()
            }
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            for _ in 0..<3 {
                _ = syncSession.syncUserData()
            }
            group.leave()
        }
        XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
    }

    func testReplayRawInputMirrorAccumulatesCommitTexts() {
        var seen = ""
        let committed = RimeConversionEngine.replayRawInputMirror("ni1hao") { scalar in
            seen += scalar
            if seen == "ni1" {
                seen = ""
                return ConversionEngineResult(handled: true, commitText: "你", snapshot: ConversionEngineSnapshot())
            }
            return ConversionEngineResult(handled: true, snapshot: ConversionEngineSnapshot())
        }
        XCTAssertEqual(committed, "你")
        XCTAssertEqual(seen, "hao")
    }

    func testMapSnapshotCandidatesRemapsHighlightedIndexWhenEmptySkipped() {
        let mapped = NativeRimeSession.mapSnapshotCandidates(
            [
                (text: "", comment: nil, nativeIndex: 0),
                (text: "你", comment: nil, nativeIndex: 1),
                (text: "", comment: nil, nativeIndex: 2),
                (text: "拟", comment: "c", nativeIndex: 3)
            ],
            rawHighlightedIndex: 3
        )
        XCTAssertEqual(mapped.candidates.map(\.text), ["你", "拟"])
        XCTAssertEqual(mapped.candidates.map(\.index), [1, 3])
        XCTAssertEqual(mapped.highlightedIndex, 1)
    }

    func testEmptyUserDataAndLogDirEnvVarsFallBackToDefaults() throws {
        let root = temporaryDirectory(name: "rime-empty-env")
        defer { try? FileManager.default.removeItem(at: root) }
        let lib = root.appendingPathComponent("librime.dylib")
        let shared = root.appendingPathComponent("share", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try Data().write(to: lib)

        let config = try XCTUnwrap(NativeRimeConfiguration.defaultConfiguration(environment: [
            "KNOWTYPE_RIME_LIBRARY_PATH": lib.path,
            "KNOWTYPE_RIME_SHARED_DATA_DIR": shared.path,
            "KNOWTYPE_RIME_USER_DATA_DIR": "",
            "KNOWTYPE_RIME_LOG_DIR": ""
        ]))
        XCTAssertTrue(config.userDataURL.path.hasSuffix("/KnowType/Rime"))
        XCTAssertTrue(config.logURL.path.hasSuffix("/Library/Logs/KnowType/Rime"))

        let customSupport = root.appendingPathComponent("CustomSupport", isDirectory: true)
        let customConfig = try XCTUnwrap(NativeRimeConfiguration.defaultConfiguration(environment: [
            "KNOWTYPE_RIME_LIBRARY_PATH": lib.path,
            "KNOWTYPE_RIME_SHARED_DATA_DIR": shared.path,
            "KNOWTYPE_APP_SUPPORT_DIR": customSupport.path
        ]))
        XCTAssertEqual(
            customConfig.userDataURL.standardizedFileURL,
            customSupport.appendingPathComponent("Rime", isDirectory: true).standardizedFileURL
        )
    }

    func testUserDBSnapshotLocatorSkipsDirectoryAndReturnsDirectRegularFile() throws {
        let root = temporaryDirectory(name: "rime-locator-dir")
        defer { try? FileManager.default.removeItem(at: root) }
        let firstRoot = root.appendingPathComponent("first", isDirectory: true)
        let secondRoot = root.appendingPathComponent("second", isDirectory: true)
        let fakeDir = firstRoot.appendingPathComponent("pinyin_simp.userdb.txt", isDirectory: true)
        let realFile = secondRoot.appendingPathComponent("pinyin_simp.userdb.txt", isDirectory: false)
        try FileManager.default.createDirectory(at: fakeDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondRoot, withIntermediateDirectories: true)
        try Data("test".utf8).write(to: realFile)

        let locator = RimeUserDBSnapshotLocator(fileManager: .default)
        XCTAssertEqual(
            locator.findUserDBTextSnapshot(userDBName: "pinyin_simp", roots: [firstRoot, secondRoot])?.standardizedFileURL,
            realFile.standardizedFileURL
        )
    }

    func testSpeculativePrewarmClearsForegroundRequestFlagAfterCompletion() throws {
        let root = temporaryDirectory(name: "rime-prewarm-flag")
        defer { try? FileManager.default.removeItem(at: root) }
        let configA = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("a.dylib"),
            sharedDataURL: root.appendingPathComponent("shareA", isDirectory: true),
            userDataURL: root.appendingPathComponent("userA", isDirectory: true),
            logURL: root.appendingPathComponent("logsA", isDirectory: true),
            schemaID: "pinyin_simp"
        )
        let configB = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("b.dylib"),
            sharedDataURL: root.appendingPathComponent("shareB", isDirectory: true),
            userDataURL: root.appendingPathComponent("userB", isDirectory: true),
            logURL: root.appendingPathComponent("logsB", isDirectory: true),
            schemaID: "pinyin_simp"
        )
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        NativeRimeSession.withSessionPointerHooksForTesting(
            create: { config in
                if config == configA {
                    entered.signal()
                    release.wait()
                    return OpaquePointer(bitPattern: 101)
                }
                return OpaquePointer(bitPattern: 102)
            },
            destroy: { _ in }
        ) {
            DispatchQueue.global(qos: .utility).async {
                _ = NativeRimeSession.prewarm(configuration: configA)
                finished.signal()
            }
            XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
            let engine = RimeConversionEngine(configuration: configB)
            _ = engine.process(.text("a"))
            release.signal()
            XCTAssertEqual(finished.wait(timeout: .now() + 2), .success)

            // Subsequent speculative prewarm must not remain permanently blocked by foregroundCreationRequested.
            XCTAssertTrue(NativeRimeSession.prewarm(configuration: configB))
        }
    }

    func testRimeConversionEngineUsesReferenceSemantics() {
        let engine = RimeConversionEngine(configuration: nil)
        let alias = engine

        XCTAssertTrue(engine === alias)
        XCTAssertTrue(engine.process(.text("w")).handled)
        XCTAssertEqual(alias.snapshot.rawInput, "w")
    }

    func testClearPrewarmedSessionForShutdownDestroysCachedPointer() throws {
        let root = temporaryDirectory(name: "rime-shutdown-clear-prewarm")
        defer { try? FileManager.default.removeItem(at: root) }
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing.dylib"),
            sharedDataURL: root.appendingPathComponent("share", isDirectory: true),
            userDataURL: root.appendingPathComponent("user", isDirectory: true),
            logURL: root.appendingPathComponent("logs", isDirectory: true),
            schemaID: "pinyin_simp"
        )
        let lock = NSLock()
        nonisolated(unsafe) var destroyedTags: [Int] = []

        NativeRimeSession.withSessionPointerHooksForTesting(
            create: { _ in OpaquePointer(bitPattern: 88) },
            destroy: { pointer in
                lock.lock()
                destroyedTags.append(Int(bitPattern: pointer))
                lock.unlock()
            }
        ) {
            XCTAssertTrue(NativeRimeSession.prewarm(configuration: configuration))
            XCTAssertTrue(NativeRimeSession.hasPrewarmedSession(for: configuration))
            NativeRimeSession.clearPrewarmedSessionForShutdown()
            XCTAssertFalse(NativeRimeSession.hasPrewarmedSession(for: configuration))
        }

        XCTAssertEqual(destroyedTags, [88])
    }

    func testHomebrewLibrimeFallbackCandidatesRequireSourceTreeOptIn() {
        let packagedCandidates = NativeRimeConfiguration.defaultLibraryCandidates(
            includeSourceTreeArtifacts: false,
            fileManager: .default,
            currentDirectoryURL: URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        ).map(\.path)
        XCTAssertFalse(packagedCandidates.contains("/opt/homebrew/opt/librime/lib/librime.1.dylib"))
        XCTAssertFalse(packagedCandidates.contains("/usr/local/opt/librime/lib/librime.1.dylib"))

        let devCandidates = NativeRimeConfiguration.defaultLibraryCandidates(
            includeSourceTreeArtifacts: true,
            fileManager: .default,
            currentDirectoryURL: URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        ).map(\.path)
        XCTAssertTrue(devCandidates.contains("/opt/homebrew/opt/librime/lib/librime.1.dylib"))
        XCTAssertTrue(devCandidates.contains("/usr/local/opt/librime/lib/librime.1.dylib"))
    }

    func testRimeConversionEngineSelfHealsSessionInvalidatedBySyncUserData() throws {
        let environment = ["KNOWTYPE_RIME_ENABLED": "1"]
        guard var configuration = NativeRimeConfiguration.defaultConfiguration(environment: environment) else {
            throw XCTSkip("Pinned librime artifacts are not prepared in Vendor/Rime")
        }
        let sandbox = RimeProcessSandbox.directory
        configuration.userDataURL = sandbox.appendingPathComponent("user", isDirectory: true)
        configuration.logURL = sandbox.appendingPathComponent("logs", isDirectory: true)

        let englishPunctMode = InputModeSnapshot(
            state: InputModeState(
                textMode: .chinese,
                punctuationMode: .english,
                symbolWidth: .halfWidth
            ),
            punctuationSource: .manual,
            generation: 1
        )
        let engine = RimeConversionEngine(configuration: configuration)
        engine.synchronizeInputMode(englishPunctMode)

        XCTAssertTrue(engine.process(.text("n")).handled)
        guard engine.isNativeActive else {
            throw XCTSkip("librime could not create a native session")
        }
        XCTAssertTrue(engine.process(.text("i")).handled)
        XCTAssertFalse(engine.snapshot.candidates.isEmpty)
        XCTAssertEqual(engine.nativeOptionValue("ascii_punct"), true)
        engine.reset()

        guard let syncSession = NativeRimeSession(configuration: configuration) else {
            throw XCTSkip("librime could not create maintenance session")
        }
        XCTAssertTrue(syncSession.syncUserData())

        // Case A: post-commit / idle invalidation (exact v0.3.0 regression)
        let firstKeyAfterSync = engine.process(.text("n"))
        XCTAssertTrue(firstKeyAfterSync.handled)
        XCTAssertTrue(engine.isNativeActive)
        let secondKeyAfterSync = engine.process(.text("i"))
        XCTAssertTrue(secondKeyAfterSync.handled)
        XCTAssertFalse(engine.snapshot.candidates.isEmpty)
        XCTAssertEqual(engine.nativeOptionValue("ascii_punct"), true)
        let commitAfterSync = engine.process(.space)
        XCTAssertNotNil(commitAfterSync.commitText)
        XCTAssertFalse(commitAfterSync.commitText?.isEmpty ?? true)

        // Case B: mid-composition invalidation replays mirrored raw input
        XCTAssertTrue(engine.process(.text("n")).handled)
        XCTAssertTrue(syncSession.syncUserData())
        let resumedKey = engine.process(.text("i"))
        XCTAssertTrue(resumedKey.handled)
        XCTAssertTrue(engine.isNativeActive)
        XCTAssertFalse(engine.snapshot.candidates.isEmpty)
        let midCompositionCommit = engine.process(.space)
        XCTAssertNotNil(midCompositionCommit.commitText)
        XCTAssertFalse(midCompositionCommit.commitText?.isEmpty ?? true)
    }

    func testStalePrewarmedSessionIsDiscardedAndRecreatedOnForegroundClaim() throws {
        let root = temporaryDirectory(name: "rime-stale-prewarm-discard")
        defer { try? FileManager.default.removeItem(at: root) }
        let configuration = NativeRimeConfiguration(
            libraryURL: root.appendingPathComponent("missing.dylib"),
            sharedDataURL: root.appendingPathComponent("share", isDirectory: true),
            userDataURL: root.appendingPathComponent("user", isDirectory: true),
            logURL: root.appendingPathComponent("logs", isDirectory: true),
            schemaID: "pinyin_simp"
        )
        let lock = NSLock()
        nonisolated(unsafe) var nextTag = 100
        nonisolated(unsafe) var destroyedTags: [Int] = []

        NativeRimeSession.withSessionPointerHooksForTesting(
            create: { _ in
                lock.lock()
                defer { lock.unlock() }
                let tag = nextTag
                nextTag += 1
                return OpaquePointer(bitPattern: tag)
            },
            destroy: { pointer in
                lock.lock()
                defer { lock.unlock() }
                destroyedTags.append(Int(bitPattern: pointer))
            },
            isAlive: { pointer in
                pointer != OpaquePointer(bitPattern: 100)
            }
        ) {
            XCTAssertTrue(NativeRimeSession.prewarm(configuration: configuration))
            guard case .created(let recovered) = NativeRimeSession.createForeground(configuration: configuration) else {
                XCTFail("Expected foreground session recreation after stale prewarm")
                return
            }
            XCTAssertTrue(recovered.isAlive)
            let metrics = NativeRimeSession.prewarmMetricsForTesting()
            XCTAssertEqual(metrics.prewarmCacheHits, 0)
            XCTAssertEqual(metrics.sessionCreateCalls, 2)
            _ = recovered
        }

        XCTAssertEqual(destroyedTags.sorted(), [100, 101])
    }

    func testActiveCompositionBlocksBackgroundMaintenanceFlag() {
        let engine = RimeConversionEngine(configuration: nil)
        XCTAssertTrue(RimeConversionEngine.canPerformBackgroundMaintenance())

        _ = engine.process(.text("n"))
        XCTAssertFalse(RimeConversionEngine.canPerformBackgroundMaintenance())

        engine.reset()
        XCTAssertTrue(RimeConversionEngine.canPerformBackgroundMaintenance())
    }
}

private enum RimeProcessSandbox {
    static let directory: URL = {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-rime-test-sandbox-\(UUID().uuidString)", isDirectory: true)
        atexit {
            try? FileManager.default.removeItem(at: RimeProcessSandbox.directory)
        }
        return url
    }()
}

private func temporaryDirectory(name: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
}

private final class FakeRimeUserDBSnapshotSession: RimeUserDBMaintenanceSession, @unchecked Sendable {
    private let syncResult: Bool
    private let userDataDirectoryURL: URL?
    private let userDataSyncDirectoryURL: URL?
    private let dictionaryName: String?
    private(set) var syncCallCount = 0

    init(
        syncResult: Bool,
        userDataDirectory: URL?,
        userDataSyncDirectory: URL?,
        userDictionaryName: String?
    ) {
        self.syncResult = syncResult
        self.userDataDirectoryURL = userDataDirectory
        self.userDataSyncDirectoryURL = userDataSyncDirectory
        self.dictionaryName = userDictionaryName
    }

    func syncUserData() -> Bool {
        syncCallCount += 1
        return syncResult
    }

    func userDataDirectory() -> URL? {
        userDataDirectoryURL
    }

    func userDataSyncDirectory() -> URL? {
        userDataSyncDirectoryURL
    }

    func userDictionaryName(schemaID _: String) -> String? {
        dictionaryName
    }
}

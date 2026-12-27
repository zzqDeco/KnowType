import Foundation
import KnowTypeCore
import KnowTypeProviders
import XCTest
@testable import KnowTypeAI

final class AIStoragePrimitivesTests: XCTestCase {
    // MARK: - AIStoragePrimitives

    func testSecureAtomicWriteCreates0600FileAtomicallyAndCleansUpTempOnFailure() throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let targetURL = directory.appendingPathComponent("secret.json")

        try secureAtomicWrite(Data("v1".utf8), to: targetURL)
        let perms1 = try FileManager.default.attributesOfItem(atPath: targetURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms1?.intValue, 0o600)
        XCTAssertEqual(try String(contentsOf: targetURL, encoding: .utf8), "v1")

        // Atomic replacement keeps 0600 and leaves zero temp files behind.
        try secureAtomicWrite(Data("v2".utf8), to: targetURL)
        let perms2 = try FileManager.default.attributesOfItem(atPath: targetURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms2?.intValue, 0o600)
        XCTAssertEqual(try String(contentsOf: targetURL, encoding: .utf8), "v2")

        // Failure in beforePermissions leaves destination untouched and cleans temp file.
        XCTAssertThrowsError(
            try secureAtomicWrite(
                Data("v3".utf8),
                to: targetURL,
                beforePermissions: { throw CocoaError(.fileWriteNoPermission) }
            )
        )
        XCTAssertEqual(try String(contentsOf: targetURL, encoding: .utf8), "v2")

        // Failure in beforeRename leaves destination untouched and cleans temp file.
        XCTAssertThrowsError(
            try secureAtomicWrite(
                Data("v4".utf8),
                to: targetURL,
                beforeRename: { throw CocoaError(.fileWriteUnknown) }
            )
        )
        XCTAssertEqual(try String(contentsOf: targetURL, encoding: .utf8), "v2")

        let entries = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(entries, ["secret.json"])
    }

    func testCreatePrivateDirectorySets0700OnIntermediateDirectories() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let nestedAI = root
            .appendingPathComponent("Support", isDirectory: true)
            .appendingPathComponent("KnowType", isDirectory: true)
            .appendingPathComponent("AI", isDirectory: true)
            .appendingPathComponent("events", isDirectory: true)

        try createPrivateDirectory(at: nestedAI)

        for createdDir in [
            root.appendingPathComponent("Support"),
            root.appendingPathComponent("Support/KnowType"),
            root.appendingPathComponent("Support/KnowType/AI"),
            nestedAI
        ] {
            let perms = try FileManager.default.attributesOfItem(atPath: createdDir.path)[.posixPermissions] as? NSNumber
            XCTAssertEqual((perms?.intValue ?? 0) & 0o777, 0o700, createdDir.path)
        }
    }

    func testTypingEventStoreInventoryCacheIsBoundedToMaximumEntries() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let limit = TypingEventStore.maximumInventoryCacheEntryCount

        for index in 0..<(limit + 6) {
            let eventsDir = root.appendingPathComponent("events-\(index)", isDirectory: true)
            let store = TypingEventStore(eventsDirectoryURL: eventsDir)
            _ = try store.appendBounded(
                AITypingEvent(
                    appBundleID: "com.apple.TextEdit",
                    appName: "TextEdit",
                    rawInput: "ceshi\(index)",
                    committedText: "测试\(index)",
                    commitKind: .traditional,
                    candidateSource: "rime"
                )
            )
            XCTAssertLessThanOrEqual(TypingEventStore.inventoryCacheCountForTesting, limit)
        }
        XCTAssertEqual(TypingEventStore.inventoryCacheCountForTesting, limit)
    }

    func testWithExistingExclusiveFileLockWorksInReadOnlyDirectoryAndDoubleChecks() throws {
        let directory = makeTempDir()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let lock = NSLock()
        let missingDirLockURL = directory
            .appendingPathComponent("nonexistent", isDirectory: true)
            .appendingPathComponent("store.lock")

        // Missing directory: zero dir or lock file creation.
        let value = try withExistingExclusiveFileLock(inProcessLock: lock, lockURL: missingDirLockURL) {
            "missing-ok"
        }
        XCTAssertEqual(value, "missing-ok")
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingDirLockURL.deletingLastPathComponent().path))

        // 0o500 read-only directory with missing lock file: succeeds without creating anything.
        let roDir = directory.appendingPathComponent("ro-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: roDir, withIntermediateDirectories: true)
        let roLockURL = roDir.appendingPathComponent("store.lock")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: roDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: roDir.path)
        }

        let roMissing = try withExistingExclusiveFileLock(inProcessLock: lock, lockURL: roLockURL) {
            "ro-missing-ok"
        }
        XCTAssertEqual(roMissing, "ro-missing-ok")
        XCTAssertFalse(FileManager.default.fileExists(atPath: roLockURL.path))

        // 0o500 read-only directory with existing 0o400 read-only lock file: O_RDONLY flock succeeds!
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: roDir.path)
        FileManager.default.createFile(atPath: roLockURL.path, contents: nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: roLockURL.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: roDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: roDir.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: roLockURL.path)
        }

        let roExisting = try withExistingExclusiveFileLock(inProcessLock: lock, lockURL: roLockURL) {
            "ro-existing-ok"
        }
        XCTAssertEqual(roExisting, "ro-existing-ok")
    }

    func testSplitJSONLLinesSplitsOnlyOnRaw0x0APreservesUnicodeLineSeparatorsAndIsolatesBadUTF8() throws {
        let first = #"{"text":"line\u2028sep\u2029para\u0085nel"}"#
            .replacingOccurrences(of: #"\u2028"#, with: "\u{2028}")
            .replacingOccurrences(of: #"\u2029"#, with: "\u{2029}")
            .replacingOccurrences(of: #"\u0085"#, with: "\u{0085}")
        let second = #"{"text":"valid-second"}"#
        var payload = Data()
        payload.append(Data(first.utf8))
        payload.append(0x0A)
        payload.append(Data("   \t \r\n".utf8))
        payload.append(Data([0xFF, 0xFE, 0xFD]))
        payload.append(0x0A)
        payload.append(Data(second.utf8))
        payload.append(0x0D)
        payload.append(0x0A)

        let rows = splitJSONLLines(in: payload)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(String(data: rows[0], encoding: .utf8), first)
        XCTAssertEqual(rows[1], Data([0xFF, 0xFE, 0xFD]))
        XCTAssertEqual(String(data: rows[2], encoding: .utf8), second)
    }

    func testAppendJSONLLineChecksFinalByteAndCreates0600FileWhenMissing() throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("records.jsonl")

        try appendJSONLLine(Data(#"{"n":1}"#.utf8), to: fileURL)
        let perms = try FileManager.default.attributesOfItem(atPath: fileURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms?.intValue, 0o600)

        // Overwrite without trailing 0x0A, then append another line.
        try Data(#"{"n":1}"#.utf8).write(to: fileURL)
        try appendJSONLLine(Data(#"{"n":2}"#.utf8), to: fileURL)
        try appendJSONLLine(Data(#"{"n":3}"#.utf8), to: fileURL)

        let raw = try Data(contentsOf: fileURL)
        let rows = splitJSONLLines(in: raw).compactMap { String(data: $0, encoding: .utf8) }
        XCTAssertEqual(rows, [#"{"n":1}"#, #"{"n":2}"#, #"{"n":3}"#])
    }

    // MARK: - ProviderRequestGate Generation Adoption & Waiters

    func testProviderRequestGatePersistedGenerationAdoptionEnforcesStaleAndClearsOnAdvance() async throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateURL = directory.appendingPathComponent("gate.json")
        let clock = TestGateClock()
        let identity = "adopted-provider"

        let seed = ProviderRequestGate(now: clock.now, persistenceURL: stateURL)
        for _ in 0..<3 {
            await seed.recordFailure(
                providerIdentity: identity,
                generation: 1,
                failure: ProviderError.httpStatus(503, "unavailable")
            )
        }

        // Restarted gate adopts generation 5 and persists it in states[key].
        let restarted = ProviderRequestGate(now: clock.now, persistenceURL: stateURL)
        guard case .cooldown = await restarted.preflight(providerIdentity: identity, generation: 5) else {
            return XCTFail("restarted gate must honor persisted cooldown on first observed generation")
        }

        // Older generation 4 must be rejected as stale (states[key].generation == 5 was written).
        let stalePreflight = await restarted.preflight(providerIdentity: identity, generation: 4)
        XCTAssertEqual(stalePreflight, .staleGeneration)

        // Higher generation 6 must clear the old cooldown and become available immediately.
        let bumpedPreflight = await restarted.preflight(providerIdentity: identity, generation: 6)
        XCTAssertEqual(bumpedPreflight, .available)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
    }

    func testProviderRequestGateRecordFailureIgnoresBudgetCancelStaleBeforePersistenceAndAdoptsGeneration() async throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateURL = directory.appendingPathComponent("gate.json")
        try Data("corrupt-json".utf8).write(to: stateURL)
        let clock = TestGateClock()
        let probe = ProviderRequestGateTestProbe()
        let gate = ProviderRequestGate(now: clock.now, persistenceURL: stateURL, testProbe: probe)

        // Budget, cancel, and stale errors must be ignored BEFORE loading/resetting persistence.
        await gate.recordFailure(
            providerIdentity: "p",
            generation: 1,
            failure: ProviderRequestBudgetError(task: .continuation, component: "raw_input", byteCount: 5000, limit: 4096)
        )
        await gate.recordFailure(providerIdentity: "p", generation: 1, failure: CancellationError())
        await gate.recordFailure(providerIdentity: "p", generation: 1, failure: ProviderRequestGateError.staleGeneration)
        XCTAssertEqual(probe.persistenceResetCount, 0)

        // Active persisted rate-limit without hint count is adopted by recordFailure across restart.
        let cleanStateURL = directory.appendingPathComponent("gate-clean.json")
        let seed = ProviderRequestGate(now: clock.now, persistenceURL: cleanStateURL)
        await seed.recordFailure(
            providerIdentity: "rl-provider",
            generation: 1,
            failure: ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 10)
        )
        // First without-hint backoff = 15s. Restart while cooldown is still active (5s elapsed).
        clock.advance(by: 5)

        let restarted = ProviderRequestGate(now: clock.now, persistenceURL: cleanStateURL)
        // Adopting generation 5 preserves active rateLimitWithoutHintCount=1 -> next is 30s.
        await restarted.recordFailure(
            providerIdentity: "rl-provider",
            generation: 5,
            failure: ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 10)
        )
        let secondDeadlineRaw = await restarted.cooldownDeadline(providerIdentity: "rl-provider", generation: 5)
        let secondDeadline = try XCTUnwrap(secondDeadlineRaw)
        XCTAssertEqual(secondDeadline.timeIntervalSince(clock.now()), 30, accuracy: 0.5)

        // Advancing past cooldown expiry drops expired persisted state on restart -> starts fresh at 15s.
        clock.advance(by: 35)
        let afterExpiry = ProviderRequestGate(now: clock.now, persistenceURL: cleanStateURL)
        await afterExpiry.recordFailure(
            providerIdentity: "rl-provider",
            generation: 5,
            failure: ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 10)
        )
        let freshDeadlineRaw = await afterExpiry.cooldownDeadline(providerIdentity: "rl-provider", generation: 5)
        let freshDeadline = try XCTUnwrap(freshDeadlineRaw)
        XCTAssertEqual(freshDeadline.timeIntervalSince(clock.now()), 15, accuracy: 0.5)

        // Advancing to generation 6 clears previous count/cooldown -> next without-hint backoff resets to 15s.
        await afterExpiry.recordFailure(
            providerIdentity: "rl-provider",
            generation: 6,
            failure: ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 10)
        )
        let bumpedDeadlineRaw = await afterExpiry.cooldownDeadline(providerIdentity: "rl-provider", generation: 6)
        let bumpedDeadline = try XCTUnwrap(bumpedDeadlineRaw)
        XCTAssertEqual(bumpedDeadline.timeIntervalSince(clock.now()), 15, accuracy: 0.5)
    }

    func testProviderRequestGateWaitForAvailabilityImmediateOnHigherGenerationAndWaitsOnlyForInFlightTransport() async throws {
        let clock = TestGateClock()
        let gate = ProviderRequestGate(now: clock.now)
        let identity = "waiter-provider"

        // Case 1: Gen 1 in long cooldown, NOT in flight -> gen 2 waitForAvailability returns immediately.
        await gate.recordFailure(
            providerIdentity: identity,
            generation: 1,
            failure: ProviderRateLimitError(retryAfterSeconds: 600, bodyByteCount: 0)
        )
        let start1 = Date()
        await gate.waitForAvailability(providerIdentity: identity, generation: 2)
        XCTAssertLessThan(Date().timeIntervalSince(start1), 1.0)

        // Case 2: Gen 2 in flight AND timed out (long cooldown active) -> gen 3 waits ONLY for transport finish.
        let transportGate = AsyncReleaseGate()
        let transportStarted = AsyncReleaseGate()
        let timedOutTask = Task {
            try? await gate.executeWithHardTimeout(
                providerIdentity: identity,
                generation: 2,
                timeoutNanoseconds: 30_000_000
            ) {
                await transportStarted.release()
                await transportGate.wait()
                return "late"
            }
        }
        await transportStarted.wait()
        // Wait for the 30ms hard timeout to trigger while transport is still in-flight (putting gen 2 into 60s cooldown).
        try await Task.sleep(nanoseconds: 80_000_000)

        let waiterDone = AsyncReleaseGate()
        let waiterTask = Task {
            await gate.waitForAvailability(providerIdentity: identity, generation: 3)
            await waiterDone.release()
        }
        // Give waiter a moment to park on the in-flight attempt.
        try await Task.sleep(nanoseconds: 30_000_000)
        let finishedEarly = await waiterDone.isReleased
        XCTAssertFalse(finishedEarly, "gen 3 waiter must wait for in-flight gen 2 transport")

        // Complete in-flight transport: gen 3 waiter must wake immediately without waiting for gen 2's 60s cooldown!
        let releaseStart = Date()
        await transportGate.release()
        await waiterTask.value
        _ = await timedOutTask.value
        XCTAssertLessThan(Date().timeIntervalSince(releaseStart), 1.0)
    }

    // MARK: - AIRecommendationRuntime Bounded LRU+TTL Cache

    func testRecommendationRuntimeCacheEnforces256EntryLRUAndTTLEviction() async throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = CountingContinuationProvider()
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            correctionStore: CorrectionInstructionStore(fileURL: directory.appendingPathComponent("CORRECTION.md")),
            debounceMilliseconds: 0,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            cacheTTL: 300,
            requestGate: ProviderRequestGate()
        )

        func makeRequest(_ index: Int) -> AIRecommendationRequest {
            AIRecommendationRequest(
                rawInput: "jixu\(index)",
                lockedPrefix: "测试前缀\(index)：",
                appBundleID: "com.apple.TextEdit",
                compositionID: index + 1
            )
        }

        // Fill cache to exact capacity (256).
        for i in 0..<AIRecommendationRuntime.maximumCacheEntryCount {
            let state = await runtime.recommendation(for: makeRequest(i))
            guard case .ready = state else {
                return XCTFail("expected ready state for index \(i), got \(state)")
            }
        }
        let countAtCap = await runtime.cacheCountForTesting()
        XCTAssertEqual(countAtCap, 256)
        let callsAfterFill = await provider.callCount
        XCTAssertEqual(callsAfterFill, 256)

        // Touch entry 0 -> becomes MRU; entry 1 is now LRU.
        _ = await runtime.recommendation(for: makeRequest(0))
        let callsAfterHit0 = await provider.callCount
        XCTAssertEqual(callsAfterHit0, 256)

        // Insert entry 256 -> must evict entry 1 (LRU), keeping entry 0 and capping at 256.
        _ = await runtime.recommendation(for: makeRequest(256))
        let countAfterEvict = await runtime.cacheCountForTesting()
        XCTAssertEqual(countAfterEvict, 256)
        let callsAfter256 = await provider.callCount
        XCTAssertEqual(callsAfter256, 257)

        // Entry 0 must still be a cache hit.
        _ = await runtime.recommendation(for: makeRequest(0))
        let callsAfterReHit0 = await provider.callCount
        XCTAssertEqual(callsAfterReHit0, 257)

        // Entry 1 must have been evicted -> triggers a fresh provider call.
        _ = await runtime.recommendation(for: makeRequest(1))
        let callsAfterMiss1 = await provider.callCount
        XCTAssertEqual(callsAfterMiss1, 258)

        // Short TTL entry expires and is evicted cleanly on next lookup.
        let shortTTLRuntime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV-ttl.md")),
            correctionStore: CorrectionInstructionStore(fileURL: directory.appendingPathComponent("CORRECTION-ttl.md")),
            debounceMilliseconds: 0,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            cacheTTL: 1,
            requestGate: ProviderRequestGate()
        )
        _ = await shortTTLRuntime.recommendation(for: makeRequest(999))
        let countBeforeExpire = await shortTTLRuntime.cacheCountForTesting()
        XCTAssertEqual(countBeforeExpire, 1)
        try await Task.sleep(nanoseconds: 1_100_000_000)
        let callsBeforeExpireCheck = await provider.callCount
        _ = await shortTTLRuntime.recommendation(for: makeRequest(999))
        let callsAfterExpireCheck = await provider.callCount
        XCTAssertEqual(callsAfterExpireCheck, callsBeforeExpireCheck + 1)
    }

    func testLazyRecommendationRuntimeMonotonicGenerationDoesNotDowngradeAfterStaleCompletion() async throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let slowGen1Provider = SuspendedTestLLMProvider(name: "gen1-slow")
        let fastGen2Provider = CountingContinuationProvider()
        let source = MutableLeaseSource(
            revision: 1,
            fingerprint: String(repeating: "1", count: 64),
            provider: slowGen1Provider
        )
        let availability = AIRecommendationProviderAvailabilityState()
        let registry = ProviderRuntimeRegistry(
            revisionLoader: { source.revision },
            runtimeLoader: { source.loadResult() },
            revisionUpdates: { AsyncStream { _ in } },
            capabilityReset: {},
            diagnosticSink: NoopProviderRuntimeDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let lazyRuntime = LazyDefaultAIRecommendationRuntime(
            providerRegistry: registry,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            correctionStore: CorrectionInstructionStore(fileURL: directory.appendingPathComponent("CORRECTION.md")),
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            providerAvailability: availability,
            debounceMilliseconds: 0
        )

        let req1 = AIRecommendationRequest(
            rawInput: "diyici",
            lockedPrefix: "第一代前缀：",
            appBundleID: "com.apple.TextEdit",
            compositionID: 1
        )
        let task1 = Task { await lazyRuntime.recommendation(for: req1) }
        await slowGen1Provider.waitUntilStarted()

        // Advance to generation 2 while generation 1 is in-flight.
        source.update(revision: 2, fingerprint: String(repeating: "2", count: 64), provider: fastGen2Provider)
        let req2 = AIRecommendationRequest(
            rawInput: "dierci",
            lockedPrefix: "第二代前缀：",
            appBundleID: "com.apple.TextEdit",
            compositionID: 2
        )
        let state2 = await lazyRuntime.recommendation(for: req2)
        guard case .ready = state2 else {
            return XCTFail("gen 2 request should succeed, got \(state2)")
        }
        XCTAssertEqual(availability.providerAvailability, .available)

        // Now complete gen 1 -> returns .stale, MUST NOT wipe gen 2's availability or runtime!
        await slowGen1Provider.resume(text: "旧结果")
        let state1 = await task1.value
        XCTAssertEqual(state1, .stale)
        XCTAssertEqual(availability.providerAvailability, .available)
    }

    // MARK: - AIContextMemoryRuntime & TypingEventStore

    func testDeadlineNanosecondsClampsDistantFutureAndHugeIntervalsWithoutOverflow() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(AIContextMemoryRuntime.deadlineNanoseconds(until: .distantFuture, now: now), UInt64.max)
        XCTAssertEqual(AIContextMemoryRuntime.deadlineNanoseconds(until: now.addingTimeInterval(1e12), now: now), UInt64.max)
        XCTAssertEqual(AIContextMemoryRuntime.deadlineNanoseconds(until: now.addingTimeInterval(-10), now: now), 0)
        XCTAssertEqual(AIContextMemoryRuntime.deadlineNanoseconds(until: now, now: now), 0)
        XCTAssertEqual(AIContextMemoryRuntime.deadlineNanoseconds(until: now.addingTimeInterval(2.5), now: now), 2_500_000_000)
    }

    func testTypingEventStoreInventoryCacheDoesNotFalseHitNilMetadataAfterExternalFileCreation() throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eventsDir = directory.appendingPathComponent("events", isDirectory: true)
        let eventsURL = eventsDir.appendingPathComponent("typing-events.jsonl")
        TypingEventStore.resetInventoryCacheForTesting(eventsDirectoryURL: eventsDir)
        let store = TypingEventStore(eventsDirectoryURL: eventsDir)

        // 1. Missing file: inventory is empty and must NOT cache a `nil` metadata entry.
        XCTAssertEqual(try store.inventory().eventCount, 0)

        // 2. Externally create typing-events.jsonl while simulating failed metadata lookup or normal creation.
        try FileManager.default.createDirectory(at: eventsDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let event = AITypingEvent(
            appBundleID: "com.apple.TextEdit",
            appName: "TextEdit",
            rawInput: "nihao",
            committedText: "你好",
            commitKind: .traditional,
            candidateSource: "rime"
        )
        var line = try encoder.encode(event)
        line.append(0x0A)
        try line.write(to: eventsURL, options: .atomic)

        XCTAssertEqual(try store.inventory().eventCount, 1)
    }

    func testContextMemoryProcessIfNeededPreventsReentrancyAcrossGateWaitKeyLeaseAwait() async throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestGateClock()
        let gate = ProviderRequestGate(now: clock.now)

        let provider1 = ConcurrencyTrackingDigestProvider(name: "p1")
        let provider2 = ConcurrencyTrackingDigestProvider(name: "p2")
        let source = MutableLeaseSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: provider1
        )
        let registry = ProviderRuntimeRegistry(
            revisionLoader: { source.revision },
            runtimeLoader: { source.loadResult() },
            revisionUpdates: { AsyncStream { _ in } },
            capabilityReset: {},
            diagnosticSink: NoopProviderRuntimeDiagnosticSink(),
            requestGate: gate
        )

        let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events", isDirectory: true))
        let envStore = EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md"))
        let runtime = AIContextMemoryRuntime(
            providerRegistry: registry,
            eventStore: eventStore,
            environmentStore: envStore,
            batchSize: 1,
            minimumInterval: 1,
            nowProvider: clock.now
        )

        // Seed gen 1 into cooldown so first processIfNeeded installs gateWaitKey.
        let initialLease = await registry.leaseForEligibleDispatch()
        await gate.recordFailure(
            providerIdentity: initialLease.fingerprint,
            generation: initialLease.generation,
            lane: .background,
            failure: ProviderRateLimitError(retryAfterSeconds: 60, bodyByteCount: 0)
        )
        await runtime.record(
            AITypingEvent(
                appBundleID: "com.apple.TextEdit",
                appName: "TextEdit",
                rawInput: "ceshi",
                committedText: "测试事件",
                commitKind: .traditional,
                candidateSource: "rime"
            )
        )

        // Bump provider config to gen 2 while slowing provider2 so any reentrancy overlaps.
        await provider2.setDelayNanoseconds(100_000_000)
        source.update(revision: 2, fingerprint: String(repeating: "b", count: 64), provider: provider2)

        async let call1: Void = runtime.processIfNeeded(now: clock.now())
        async let call2: Void = runtime.processIfNeeded(now: clock.now())
        _ = await (call1, call2)

        // `requestGate.advanceGeneration` inside `leaseForEligibleDispatch()` can wake the
        // background `gateAvailabilityDidWake` task before `call1`/`call2` resume; in that
        // interleaving both explicit callers coalesce onto the in-flight digest and return early
        // while the wake task completes the single digest. Wait until it finishes and archives.
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            let calls = await provider2.totalCalls
            let active = await provider2.activeCalls
            if calls >= 1, active == 0, (try? eventStore.inventory().eventCount) == 0 {
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        let maxConcurrent = await provider2.maxConcurrentCalls
        XCTAssertEqual(maxConcurrent, 1, "processIfNeeded must run exactly one non-overlapping digest")
        let totalCalls = await provider2.totalCalls
        XCTAssertEqual(totalCalls, 1)
        XCTAssertEqual(try eventStore.inventory().eventCount, 0)
    }

    func testContextMemoryCorruptGatePersistenceFailsOpenAndProcessesImmediately() async throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestGateClock()
        let stateURL = directory.appendingPathComponent("gate.json")
        let probe = ProviderRequestGateTestProbe()
        try Data("corrupt".utf8).write(to: stateURL)
        let gate = ProviderRequestGate(now: clock.now, persistenceURL: stateURL, testProbe: probe)

        let provider = ConcurrencyTrackingDigestProvider(name: "fail-open-recovery")
        let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events", isDirectory: true))
        let envStore = EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md"))
        let runtime = AIContextMemoryRuntime(
            provider: provider,
            eventStore: eventStore,
            environmentStore: envStore,
            batchSize: 1,
            minimumInterval: 1,
            diagnosticSink: { _ in },
            requestGate: gate,
            nowProvider: clock.now
        )

        // Corrupt gate cache fails open: resets corrupt file and processes digest immediately.
        await runtime.record(
            AITypingEvent(
                appBundleID: "com.apple.TextEdit",
                appName: "TextEdit",
                rawInput: "huifu",
                committedText: "瞬态恢复测试",
                commitKind: .traditional,
                candidateSource: "rime"
            )
        )

        let calls = await provider.totalCalls
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(probe.persistenceResetCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
        XCTAssertEqual(try eventStore.inventory().eventCount, 0)
    }

    func testContextMemoryStaleGenerationDoesNotWipeNewerGenerationState() async throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestGateClock()
        let gate = ProviderRequestGate(now: clock.now)

        let slowGen1 = SuspendedDigestLLMProvider(name: "digest-gen1")
        let fastGen2 = ConcurrencyTrackingDigestProvider(name: "digest-gen2")
        let source = MutableLeaseSource(
            revision: 1,
            fingerprint: String(repeating: "c", count: 64),
            provider: slowGen1
        )
        let registry = ProviderRuntimeRegistry(
            revisionLoader: { source.revision },
            runtimeLoader: { source.loadResult() },
            revisionUpdates: { AsyncStream { _ in } },
            capabilityReset: {},
            diagnosticSink: NoopProviderRuntimeDiagnosticSink(),
            requestGate: gate
        )
        let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events", isDirectory: true))
        let envStore = EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md"))
        let runtime = AIContextMemoryRuntime(
            providerRegistry: registry,
            eventStore: eventStore,
            environmentStore: envStore,
            batchSize: 1,
            minimumInterval: 1,
            nowProvider: clock.now
        )

        let firstRecord = Task {
            await runtime.record(
                AITypingEvent(
                    appBundleID: "com.apple.TextEdit",
                    appName: "TextEdit",
                    rawInput: "diyige",
                    committedText: "第一条待摘要内容",
                    commitKind: .traditional,
                    candidateSource: "rime"
                )
            )
        }
        await slowGen1.waitUntilStarted()

        // Switch config to gen 2 and record a second event so runtime adopts gen 2 while gen 1 is in-flight.
        source.update(revision: 2, fingerprint: String(repeating: "d", count: 64), provider: fastGen2)
        await runtime.record(
            AITypingEvent(
                appBundleID: "com.apple.TextEdit",
                appName: "TextEdit",
                rawInput: "dierge",
                committedText: "第二条待摘要内容",
                commitKind: .traditional,
                candidateSource: "rime"
            )
        )

        // Release gen 1 -> registry drops stale result, runtime must NOT wipe gen 2 and must rerun gen 2!
        await slowGen1.resume()
        await firstRecord.value

        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            if await fastGen2.totalCalls >= 1 && (try? eventStore.inventory().eventCount) == 0 {
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let gen2Calls = await fastGen2.totalCalls
        XCTAssertGreaterThanOrEqual(gen2Calls, 1)
        XCTAssertEqual(try eventStore.inventory().eventCount, 0)
    }

    // MARK: - KnowTypeAcceptedLearningTool CLI

    private static let acceptedLearningToolBuildLock = NSLock()

    func testAcceptedLearningToolStrictFlagsAndClearJSONStreams() throws {
        let testBundleURL = Bundle(for: Self.self).bundleURL
        let candidateURLs = [
            testBundleURL
                .deletingLastPathComponent()
                .appendingPathComponent("knowtype-accepted-learning-tool"),
            Bundle.main.bundleURL
                .deletingLastPathComponent()
                .appendingPathComponent("knowtype-accepted-learning-tool")
        ]
        let toolURL: URL
        if let existing = candidateURLs.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            toolURL = existing
        } else {
            Self.acceptedLearningToolBuildLock.lock()
            defer { Self.acceptedLearningToolBuildLock.unlock() }
            if let existing = candidateURLs.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
                toolURL = existing
            } else {
                let configuration = testBundleURL.pathComponents.contains(where: {
                    $0.caseInsensitiveCompare("release") == .orderedSame
                }) ? "release" : "debug"
                let repoRoot = URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                let swiftCheck = Process()
                swiftCheck.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                swiftCheck.arguments = ["swift", "--version"]
                swiftCheck.standardOutput = FileHandle.nullDevice
                swiftCheck.standardError = FileHandle.nullDevice
                try swiftCheck.run()
                swiftCheck.waitUntilExit()
                guard swiftCheck.terminationStatus == 0 else {
                    return XCTFail("swift toolchain is unavailable to build knowtype-accepted-learning-tool")
                }
                let buildProcess = Process()
                buildProcess.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                buildProcess.arguments = [
                    "swift", "build", "--package-path", repoRoot.path,
                    "--configuration", configuration,
                    "--product", "knowtype-accepted-learning-tool"
                ]
                try buildProcess.run()
                buildProcess.waitUntilExit()
                guard buildProcess.terminationStatus == 0 else {
                    return XCTFail("swift build --configuration \(configuration) --product knowtype-accepted-learning-tool failed with exit \(buildProcess.terminationStatus)")
                }
                let binProcess = Process()
                let binPipe = Pipe()
                binProcess.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                binProcess.arguments = [
                    "swift", "build", "--package-path", repoRoot.path,
                    "--configuration", configuration,
                    "--show-bin-path"
                ]
                binProcess.standardOutput = binPipe
                try binProcess.run()
                let binData = binPipe.fileHandleForReading.readDataToEndOfFile()
                binProcess.waitUntilExit()
                let binDir = String(decoding: binData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                guard binProcess.terminationStatus == 0, !binDir.isEmpty else {
                    return XCTFail("swift build --show-bin-path failed with exit \(binProcess.terminationStatus)")
                }
                let builtURL = URL(fileURLWithPath: binDir, isDirectory: true)
                    .appendingPathComponent("knowtype-accepted-learning-tool")
                guard FileManager.default.isExecutableFile(atPath: builtURL.path) else {
                    return XCTFail("knowtype-accepted-learning-tool binary not found in \(candidateURLs.map(\.path)) or \(builtURL.path)")
                }
                toolURL = builtURL
            }
        }

        let isolatedHome = makeTempDir()
        defer { try? FileManager.default.removeItem(at: isolatedHome) }

        func runTool(
            _ args: [String],
            extraEnv: [String: String] = [:]
        ) throws -> (exitCode: Int32, stdout: String, stderr: String) {
            let stdoutURL = isolatedHome.appendingPathComponent("stdout-\(UUID().uuidString).txt")
            let stderrURL = isolatedHome.appendingPathComponent("stderr-\(UUID().uuidString).txt")
            FileManager.default.createFile(atPath: stdoutURL.path, contents: nil)
            FileManager.default.createFile(atPath: stderrURL.path, contents: nil)
            defer {
                try? FileManager.default.removeItem(at: stdoutURL)
                try? FileManager.default.removeItem(at: stderrURL)
            }
            let process = Process()
            process.executableURL = toolURL
            process.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["HOME"] = isolatedHome.path
            env.removeValue(forKey: "KNOWTYPE_APP_SUPPORT_DIR")
            for (key, value) in extraEnv {
                env[key] = value
            }
            process.environment = env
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

        // 1. status --yes -> exit 2, stderr error, empty stdout.
        let statusYes = try runTool(["status", "--yes"])
        XCTAssertEqual(statusYes.exitCode, 2)
        XCTAssertTrue(statusYes.stdout.isEmpty)
        XCTAssertTrue(statusYes.stderr.contains("--yes"))

        // 2. rebuild --yes -> exit 2, stderr error, empty stdout.
        let rebuildYes = try runTool(["rebuild", "--yes"])
        XCTAssertEqual(rebuildYes.exitCode, 2)
        XCTAssertTrue(rebuildYes.stdout.isEmpty)
        XCTAssertTrue(rebuildYes.stderr.contains("--yes"))

        // 3. clear --json (without --yes) -> exit 2, valid JSON on stdout, error message on stderr.
        let clearJSON = try runTool(["clear", "--json"])
        XCTAssertEqual(clearJSON.exitCode, 2)
        XCTAssertTrue(clearJSON.stderr.contains("clear requires --yes"))
        let decoded = try JSONDecoder().decode(
            AIAcceptedLearningMaintenanceStatus.self,
            from: Data(clearJSON.stdout.utf8)
        )
        XCTAssertEqual(decoded.schemaVersion, 1)

        // 4. status --json -> exit 0, valid JSON on stdout, empty stderr.
        let statusJSON = try runTool(["status", "--json"])
        XCTAssertEqual(statusJSON.exitCode, 0)
        XCTAssertTrue(statusJSON.stderr.isEmpty)
        let decodedStatus = try JSONDecoder().decode(
            AIAcceptedLearningMaintenanceStatus.self,
            from: Data(statusJSON.stdout.utf8)
        )
        XCTAssertEqual(decodedStatus.schemaVersion, 1)

        // 5. --app-support-dir flag and KNOWTYPE_APP_SUPPORT_DIR env both route paths cleanly.
        let customSupportFlag = isolatedHome.appendingPathComponent("FlagSupport", isDirectory: true)
        let flagStatus = try runTool(["status", "--app-support-dir", customSupportFlag.path, "--json"])
        XCTAssertEqual(flagStatus.exitCode, 0, flagStatus.stderr)
        let flagDecoded = try JSONDecoder().decode(
            AIAcceptedLearningMaintenanceStatus.self,
            from: Data(flagStatus.stdout.utf8)
        )
        XCTAssertEqual(
            flagDecoded.history.path,
            customSupportFlag.appendingPathComponent("AI/accepted-ai-learning.jsonl").path
        )
        XCTAssertEqual(
            flagDecoded.mirror.path,
            customSupportFlag.appendingPathComponent("AI/ACCEPTED_AI_LEARNING.md").path
        )

        let customSupportEnv = isolatedHome.appendingPathComponent("EnvSupport", isDirectory: true)
        let envStatus = try runTool(
            ["status", "--json"],
            extraEnv: ["KNOWTYPE_APP_SUPPORT_DIR": customSupportEnv.path]
        )
        XCTAssertEqual(envStatus.exitCode, 0, envStatus.stderr)
        let envDecoded = try JSONDecoder().decode(
            AIAcceptedLearningMaintenanceStatus.self,
            from: Data(envStatus.stdout.utf8)
        )
        XCTAssertEqual(
            envDecoded.history.path,
            customSupportEnv.appendingPathComponent("AI/accepted-ai-learning.jsonl").path
        )

        // 6. --app-support-dir with missing or empty value -> exit 2.
        let missingAppSupport = try runTool(["status", "--app-support-dir"])
        XCTAssertEqual(missingAppSupport.exitCode, 2)
        let emptyAppSupport = try runTool(["status", "--app-support-dir", ""])
        XCTAssertEqual(emptyAppSupport.exitCode, 2)
    }

    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeBatch4Tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

private final class TestGateClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_700_000_000)

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

private actor AsyncReleaseGate {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var isReleased: Bool { released }

    func wait() async {
        guard !released else { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        guard !released else { return }
        released = true
        let current = waiters
        waiters.removeAll()
        current.forEach { $0.resume() }
    }
}

private actor CountingContinuationProvider: LLMProvider {
    nonisolated let providerName = "counting-continuation"
    private(set) var callCount = 0

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        callCount += 1
        return LLMResponse(candidates: [
            LLMCandidate(text: "继续完成\(callCount)", confidence: 0.9)
        ])
    }
}

private actor ConcurrencyTrackingDigestProvider: LLMProvider {
    nonisolated let providerName: String
    private var delayNanoseconds: UInt64 = 0
    private(set) var activeCalls = 0
    private(set) var maxConcurrentCalls = 0
    private(set) var totalCalls = 0

    init(name: String) {
        self.providerName = name
    }

    func setDelayNanoseconds(_ nanoseconds: UInt64) {
        delayNanoseconds = nanoseconds
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        totalCalls += 1
        activeCalls += 1
        maxConcurrentCalls = max(maxConcurrentCalls, activeCalls)
        defer { activeCalls -= 1 }
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        return LLMResponse(candidates: [
            LLMCandidate(
                text: """
                ## Global Style
                - Concise technical phrasing.

                ## App Habits
                - TextEdit notes.

                ## Recent Work Context
                - Verified digest.
                """,
                confidence: 0.9
            )
        ])
    }
}

private final class MutableLeaseSource: @unchecked Sendable {
    private let lock = NSLock()
    private var currentRevision: UInt64
    private var currentFingerprint: String
    private var currentProvider: (any LLMProvider)?

    init(revision: UInt64, fingerprint: String, provider: (any LLMProvider)?) {
        self.currentRevision = revision
        self.currentFingerprint = fingerprint
        self.currentProvider = provider
    }

    var revision: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return currentRevision
    }

    func loadResult() -> ProviderRuntimeLoadResult {
        lock.lock()
        defer { lock.unlock() }
        return ProviderRuntimeLoadResult(
            revision: currentRevision,
            fingerprint: currentFingerprint,
            provider: currentProvider
        )
    }

    func update(revision: UInt64, fingerprint: String, provider: (any LLMProvider)?) {
        lock.lock()
        currentRevision = revision
        currentFingerprint = fingerprint
        currentProvider = provider
        lock.unlock()
    }
}

private actor SuspendedTestLLMProvider: LLMProvider {
    nonisolated let providerName: String
    private var started = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var responseContinuation: CheckedContinuation<LLMResponse, Error>?

    init(name: String) {
        self.providerName = name
    }

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { continuation in
            startWaiters.append(continuation)
        }
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        started = true
        let waiters = startWaiters
        startWaiters.removeAll()
        waiters.forEach { $0.resume() }
        return try await withCheckedThrowingContinuation { continuation in
            responseContinuation = continuation
        }
    }

    func resume(text: String) {
        responseContinuation?.resume(returning: LLMResponse(candidates: [
            LLMCandidate(text: text, confidence: 0.9)
        ]))
        responseContinuation = nil
    }
}

private actor SuspendedDigestLLMProvider: LLMProvider {
    nonisolated let providerName: String
    private var started = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var responseContinuation: CheckedContinuation<LLMResponse, Error>?

    init(name: String) {
        self.providerName = name
    }

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { continuation in
            startWaiters.append(continuation)
        }
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        started = true
        let waiters = startWaiters
        startWaiters.removeAll()
        waiters.forEach { $0.resume() }
        return try await withCheckedThrowingContinuation { continuation in
            responseContinuation = continuation
        }
    }

    func resume() {
        responseContinuation?.resume(returning: LLMResponse(candidates: [
            LLMCandidate(
                text: """
                ## Global Style
                - Gen 1 stale digest.

                ## App Habits
                - TextEdit.

                ## Recent Work Context
                - Stale.
                """,
                confidence: 0.9
            )
        ]))
        responseContinuation = nil
    }
}

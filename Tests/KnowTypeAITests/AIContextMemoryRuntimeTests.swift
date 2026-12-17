import Darwin
import Foundation
import KnowTypeCore
import KnowTypeProviders
import XCTest
@testable import KnowTypeAI

final class AIContextMemoryRuntimeTests: XCTestCase {
    func testRegistryContextMemorySkipsEventUntilProviderIsUsable() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eventsDirectory = directory.appendingPathComponent("events", isDirectory: true)
        let provider = DigestLLMProvider(generatedMarkdown: "## Global Style\n- Active.")
        let source = MutableRegistrySource(revision: 1, fingerprint: String(repeating: "a", count: 64), provider: nil)
        let registry = ProviderRuntimeRegistry(
            revisionLoader: { source.revision },
            runtimeLoader: { source.loadResult() },
            revisionUpdates: { AsyncStream { _ in } },
            capabilityReset: {},
            diagnosticSink: NoopProviderRuntimeDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let eventStore = TypingEventStore(eventsDirectoryURL: eventsDirectory)
        let runtime = AIContextMemoryRuntime(
            providerRegistry: registry,
            eventStore: eventStore,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            batchSize: 1,
            minimumInterval: 1
        )

        await runtime.record(makeContextEvent(rawInput: "skip", committedText: "跳过"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: eventsDirectory.path))

        source.update(revision: 2, fingerprint: String(repeating: "b", count: 64), provider: provider)
        await runtime.record(makeContextEvent(rawInput: "run", committedText: "运行"))

        let requests = await provider.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(try eventStore.inventory().eventCount, 0)
    }

    func testRecordProcessesBatchAndUpdatesEnvironmentGeneratedSectionPreservingUserNotes() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let environmentURL = directory.appendingPathComponent("ENV.md")
        let initialEnv = EnvironmentDocumentStore.defaultContent + "\n- Keep my personal note.\n"
        try Data(initialEnv.utf8).write(to: environmentURL)

        let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events"))
        let environmentStore = EnvironmentDocumentStore(fileURL: environmentURL)
        let provider = DigestLLMProvider(generatedMarkdown: "## Global Style\n- Concise Chinese with English technical terms.")
        let runtime = AIContextMemoryRuntime(
            provider: provider,
            eventStore: eventStore,
            environmentStore: environmentStore,
            batchSize: 2,
            minimumInterval: 600,
            requestGate: ProviderRequestGate()
        )

        await runtime.record(makeContextEvent(rawInput: "nihao", committedText: "你好"))
        let requestsAfterOne = await provider.requests
        XCTAssertTrue(requestsAfterOne.isEmpty)

        await runtime.record(makeContextEvent(rawInput: "api", committedText: "API 接口"))

        let requests = await provider.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests[0].task, .contextDigest)
        XCTAssertEqual(requests[0].contextDocuments["ENV.md"]?.contains("KnowType Environment"), true)
        XCTAssertEqual(try eventStore.inventory().eventCount, 0)

        let updatedEnv = try String(contentsOf: environmentURL, encoding: .utf8)
        XCTAssertTrue(updatedEnv.contains("- Concise Chinese with English technical terms."))
        XCTAssertTrue(updatedEnv.contains("- Keep my personal note."))
    }

    func testLevelZeroAndSecretsAreSymmetricallyRedactedAndNeverTriggerDigest() async throws {
        let pendingDir = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: pendingDir) }
        let pendingStore = TypingEventStore(eventsDirectoryURL: pendingDir.appendingPathComponent("events"))
        let pendingRuntime = AIContextMemoryRuntime(
            provider: nil,
            eventStore: pendingStore,
            environmentStore: EnvironmentDocumentStore(fileURL: pendingDir.appendingPathComponent("ENV.md")),
            batchSize: 10,
            minimumInterval: 600,
            requestGate: ProviderRequestGate()
        )
        let testEvents = [
            AITypingEvent(
                appBundleID: "com.apple.Notes",
                appName: "Notes",
                rawInput: "wang zhi",
                committedText: "https://example.com/private",
                commitKind: .traditional,
                candidateSource: "traditional"
            ),
            AITypingEvent(
                appBundleID: "com.apple.Notes",
                appName: "Notes",
                rawInput: "mi ma",
                committedText: "https://user:supersecret@db.example.com/prod",
                commitKind: .raw,
                candidateSource: "raw"
            ),
            AITypingEvent(
                appBundleID: "com.apple.Notes",
                appName: "Notes",
                rawInput: "git status",
                committedText: "sk-abcdefghijklmnopqrstuvwxyz123456",
                commitKind: .raw,
                candidateSource: "raw"
            )
        ]

        for event in testEvents {
            await pendingRuntime.record(event)
        }

        let pendingEvents = try await pendingStore.pendingEvents()
        XCTAssertEqual(pendingEvents.count, 3)
        XCTAssertTrue(try pendingStore.inventory().isProtectedOnly)
        XCTAssertEqual(pendingEvents[0].rawInput, "protected:url")
        XCTAssertEqual(pendingEvents[0].committedText, "protected:url")
        XCTAssertEqual(pendingEvents[1].rawInput, "protected:secret")
        XCTAssertEqual(pendingEvents[1].committedText, "protected:secret")
        XCTAssertEqual(pendingEvents[2].rawInput, "protected:secret")
        XCTAssertEqual(pendingEvents[2].committedText, "protected:secret")

        // With a live provider, protected-only events archive locally without calling the provider.
        let liveDir = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: liveDir) }
        let liveEventsDir = liveDir.appendingPathComponent("events")
        let liveStore = TypingEventStore(eventsDirectoryURL: liveEventsDir)
        let provider = DigestLLMProvider(generatedMarkdown: "## Global Style\n- Should never run.")
        let liveRuntime = AIContextMemoryRuntime(
            provider: provider,
            eventStore: liveStore,
            environmentStore: EnvironmentDocumentStore(fileURL: liveDir.appendingPathComponent("ENV.md")),
            batchSize: 1,
            minimumInterval: 1,
            requestGate: ProviderRequestGate()
        )

        for event in testEvents {
            await liveRuntime.record(event)
        }

        let requests = await provider.requests
        XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(try liveStore.inventory().eventCount, 0)
        let processedFiles = try FileManager.default.contentsOfDirectory(
            at: liveEventsDir.appendingPathComponent("processed"),
            includingPropertiesForKeys: nil
        )
        let archivedText = try processedFiles
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")
        XCTAssertFalse(archivedText.contains("supersecret"))
        XCTAssertFalse(archivedText.contains("sk-abcdefghijklmnopqrstuvwxyz123456"))
    }

    func testOrdinaryProseInXcodeAndTerminalIsNotBlankedWhileCommandsAndSecretsStayRedacted() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events"))
        let runtime = AIContextMemoryRuntime(
            provider: nil,
            eventStore: eventStore,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            batchSize: 10,
            minimumInterval: 600,
            requestGate: ProviderRequestGate()
        )

        await runtime.record(AITypingEvent(
            appBundleID: "com.apple.dt.Xcode",
            appName: "Xcode",
            rawInput: "jintian tianqi bucuo",
            committedText: "今天天气不错",
            commitKind: .traditional,
            candidateSource: "traditional"
        ))
        await runtime.record(AITypingEvent(
            appBundleID: "com.apple.Terminal",
            appName: "Terminal",
            rawInput: "wo jue de zhege fangan",
            committedText: "我觉得这个方案可行",
            commitKind: .traditional,
            candidateSource: "traditional"
        ))
        await runtime.record(AITypingEvent(
            appBundleID: "com.apple.Terminal",
            appName: "Terminal",
            rawInput: "git status",
            committedText: "git status",
            commitKind: .raw,
            candidateSource: "raw"
        ))
        await runtime.record(AITypingEvent(
            appBundleID: "com.apple.Terminal",
            appName: "Terminal",
            rawInput: "OPENAI_API_KEY=abcd1234",
            committedText: "OPENAI_API_KEY=abcd1234",
            commitKind: .raw,
            candidateSource: "raw"
        ))
        await runtime.record(AITypingEvent(
            appBundleID: "com.apple.Terminal",
            appName: "Terminal",
            rawInput: nil,
            committedText: nil,
            commitKind: .externalDelete,
            candidateSource: "external-delete",
            deleteCountBeforeCommit: 1
        ))

        let pendingEvents = try await eventStore.pendingEvents()
        XCTAssertEqual(pendingEvents.count, 5)
        XCTAssertEqual(pendingEvents[0].committedText, "今天天气不错")
        XCTAssertEqual(pendingEvents[1].committedText, "我觉得这个方案可行")
        XCTAssertEqual(pendingEvents[2].committedText, "protected:command")
        XCTAssertEqual(pendingEvents[3].committedText, "protected:secret")
        XCTAssertEqual(pendingEvents[4].committedText, "protected:delete")
    }

    func testInitialPendingBelowBatchDrainsAtMaximumPendingAge() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = ManualContextClock()
        let provider = DigestLLMProvider(generatedMarkdown: "## Global Style\n- Aged batch.")
        let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events"))
        let runtime = AIContextMemoryRuntime(
            provider: provider,
            eventStore: eventStore,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            batchSize: 50,
            minimumInterval: 1,
            maximumPendingAge: 1,
            requestGate: ProviderRequestGate(),
            nowProvider: clock.now
        )

        await runtime.record(makeContextEvent(rawInput: "first", committedText: "第一", timestamp: clock.now()))
        let before = await provider.requests
        XCTAssertTrue(before.isEmpty)

        clock.advance(by: 2)
        try await waitUntil { !(await provider.requests).isEmpty }
        try await waitUntil { (try? eventStore.inventory().eventCount) == 0 }
        let after = await provider.requests
        XCTAssertEqual(after.count, 1)
    }

    func testMinimumIntervalAndRolling24hBudgetPersistAcrossRestarts() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = ManualContextClock()
        let eventsDir = directory.appendingPathComponent("events")
        let envURL = directory.appendingPathComponent("ENV.md")
        let provider = DigestLLMProvider(generatedMarkdown: "## Global Style\n- Budgeted.")

        func makeRuntime() -> AIContextMemoryRuntime {
            AIContextMemoryRuntime(
                provider: provider,
                eventStore: TypingEventStore(eventsDirectoryURL: eventsDir, retentionPolicy: .default, now: clock.now),
                environmentStore: EnvironmentDocumentStore(fileURL: envURL),
                batchSize: 1,
                minimumInterval: 6 * 60 * 60,
                maximumPendingAge: 24 * 60 * 60,
                digestBudgetWindow: 24 * 60 * 60,
                maximumDigestsPerWindow: 2,
                requestGate: ProviderRequestGate(now: clock.now),
                nowProvider: clock.now
            )
        }

        // Digest #1 succeeds at t=0.
        let runtime1 = makeRuntime()
        await runtime1.record(makeContextEvent(rawInput: "e1", committedText: "一", timestamp: clock.now()))
        let count1 = await provider.requests.count
        XCTAssertEqual(count1, 1)

        // Restart 1 hour later: minimumInterval (6h) still blocks digest #2.
        clock.advance(by: 3600)
        let runtime2 = makeRuntime()
        await runtime2.record(makeContextEvent(rawInput: "e2", committedText: "二", timestamp: clock.now()))
        let count2 = await provider.requests.count
        XCTAssertEqual(count2, 1)

        // Advance past 6h -> digest #2 runs.
        clock.advance(by: 6 * 3600)
        await runtime2.processIfNeeded(now: clock.now())
        let count3 = await provider.requests.count
        XCTAssertEqual(count3, 2)

        // Advance 7h (> minimumInterval) but still within 24h rolling window (2/2 budget used) -> blocked.
        clock.advance(by: 7 * 3600)
        let runtime3 = makeRuntime()
        await runtime3.record(makeContextEvent(rawInput: "e3", committedText: "三", timestamp: clock.now()))
        let count4 = await provider.requests.count
        XCTAssertEqual(count4, 2)

        // Advance past 24h from digest #1 -> digest #3 runs!
        clock.advance(by: 11 * 3600)
        await runtime3.processIfNeeded(now: clock.now())
        let count5 = await provider.requests.count
        XCTAssertEqual(count5, 3)
    }

    func testCorruptOrFutureScheduleFileFailsOpenResetsAndNeverBlocksRecording() async throws {
        let corruptPayloads: [Data] = [
            Data("{not-valid-json".utf8),
            try JSONEncoder().encode(
                EnvironmentDigestScheduleState(
                    lastDigestAt: Date(timeIntervalSince1970: 1_900_000_000), // far future relative to clock
                    successfulDigestTimestamps: [Date(timeIntervalSince1970: 1_900_000_000)]
                )
            )
        ]

        for payload in corruptPayloads {
            let directory = makeTemporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let clock = ManualContextClock(initial: Date(timeIntervalSince1970: 1_700_000_000))
            let scheduleURL = directory.appendingPathComponent("ENV.digest-schedule.json")
            try payload.write(to: scheduleURL)

            let diagnostics = LockedDiagnosticRecorder()
            let provider = DigestLLMProvider(generatedMarkdown: "## Global Style\n- Fail-open recovered.")
            let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events"))
            let envStore = EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md"))
            let runtime = AIContextMemoryRuntime(
                provider: provider,
                eventStore: eventStore,
                environmentStore: envStore,
                batchSize: 1,
                minimumInterval: 6 * 60 * 60,
                diagnosticSink: { diagnostics.record($0) },
                requestGate: ProviderRequestGate(now: clock.now),
                nowProvider: clock.now
            )

            // Recording must NEVER be blocked or dropped, and digest runs immediately after schedule reset.
            await runtime.record(makeContextEvent(rawInput: "failopen", committedText: "失败开放", timestamp: clock.now()))

            let requests = await provider.requests
            XCTAssertEqual(requests.count, 1)
            XCTAssertEqual(try eventStore.inventory().eventCount, 0)
            XCTAssertTrue(diagnostics.hasStage("context_schedule_reset"))

            // Clean schedule state persisted with current clock timestamp.
            let repairedSchedule = try XCTUnwrap(envStore.loadDigestScheduleState())
            XCTAssertEqual(repairedSchedule.lastDigestAt, clock.now())
            XCTAssertEqual(repairedSchedule.successfulDigestTimestamps, [clock.now()])
        }
    }

    func testDigestArchivesOnlyIncludedPrefixAndLeavesBacklogTailPending() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var policy = TypingEventRetentionPolicy.default
        policy.maximumDigestEventCount = 2
        let eventStore = TypingEventStore(
            eventsDirectoryURL: directory.appendingPathComponent("events"),
            retentionPolicy: policy
        )
        for index in 0..<4 {
            try await eventStore.append(makeContextEvent(rawInput: "raw-\(index)", committedText: "text-\(index)"))
        }

        let provider = DigestLLMProvider(generatedMarkdown: "## Global Style\n- Prefix only.")
        let runtime = AIContextMemoryRuntime(
            provider: provider,
            eventStore: eventStore,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            batchSize: 2,
            minimumInterval: 600,
            requestGate: ProviderRequestGate()
        )

        await runtime.processIfNeeded()

        let requests = await provider.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertTrue(requests[0].rawInput?.contains("raw-0") == true)
        XCTAssertTrue(requests[0].rawInput?.contains("raw-1") == true)
        XCTAssertFalse(requests[0].rawInput?.contains("raw-2") == true)

        let remaining = try await eventStore.pendingEvents()
        XCTAssertEqual(remaining.map(\.rawInput), ["raw-2", "raw-3"])
    }

    func testInvalidMultipartOrEmptyDigestResponseDoesNotArchivePendingEvents() async throws {
        let badResponses = [
            LLMResponse(candidates: []),
            LLMResponse(candidates: [
                LLMCandidate(text: "## Global Style\n- one", confidence: 0.9),
                LLMCandidate(text: "## Global Style\n- two", confidence: 0.8)
            ]),
            LLMResponse(candidates: [
                LLMCandidate(text: "## User Notes\n- forbidden heading", confidence: 0.9)
            ])
        ]

        for badResponse in badResponses {
            let directory = makeTemporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events"))
            let provider = FixedResponseLLMProvider(response: badResponse)
            let runtime = AIContextMemoryRuntime(
                provider: provider,
                eventStore: eventStore,
                environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
                batchSize: 1,
                minimumInterval: 600,
                requestGate: ProviderRequestGate()
            )

            await runtime.record(makeContextEvent(rawInput: "keep", committedText: "保留"))

            let remaining = try await eventStore.pendingEvents()
            XCTAssertEqual(remaining.map(\.rawInput), ["keep"])
        }
    }

    func testProtectedOnlyPendingRegistryBatchDoesNotReadProviderRegistry() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events"))
        try await eventStore.append(AITypingEvent(
            rawInput: "protected:url",
            committedText: "protected:url",
            commitKind: .raw,
            candidateSource: "protected"
        ))
        let loaderCounter = LockedIntCounter()
        let registry = ProviderRuntimeRegistry(
            revisionLoader: { 1 },
            runtimeLoader: {
                loaderCounter.increment()
                return ProviderRuntimeLoadResult(
                    revision: 1,
                    fingerprint: String(repeating: "a", count: 64),
                    provider: nil,
                    isUnconfigured: true
                )
            },
            revisionUpdates: { AsyncStream { _ in } },
            capabilityReset: {},
            diagnosticSink: NoopProviderRuntimeDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        let runtime = AIContextMemoryRuntime(
            providerRegistry: registry,
            eventStore: eventStore,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            batchSize: 1,
            minimumInterval: 1
        )

        await runtime.processIfNeeded()

        XCTAssertEqual(try eventStore.inventory().eventCount, 0)
        XCTAssertEqual(loaderCounter.value, 0)
    }

    func testTypingEventStoreHotPathAppendsWithoutChmodCompactsWithinPolicyAndPrunesArchives() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = ManualContextClock()
        let eventsDir = directory.appendingPathComponent("events", isDirectory: true)
        var policy = TypingEventRetentionPolicy.default
        policy.maximumPendingEventCount = 6
        policy.compactedPendingEventCount = 4
        policy.maximumTextScalarCount = 20
        policy.processedMaximumFileCount = 2

        let store = TypingEventStore(eventsDirectoryURL: eventsDir, retentionPolicy: policy, now: clock.now)
        let eventsURL = eventsDir.appendingPathComponent("typing-events.jsonl")

        // First append creates file with 0600 permissions and truncates oversized scalar counts.
        let longText = String(repeating: "汉", count: 29)
        let firstResult = try store.appendBounded(makeContextEvent(rawInput: longText, committedText: "短"))
        XCTAssertEqual(firstResult.truncatedScalarCount, 9)
        let createdPerms = try FileManager.default.attributesOfItem(atPath: eventsURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(createdPerms?.intValue, 0o600)

        // Subsequent append must NOT chmod existing file.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: eventsURL.path)
        _ = try store.appendBounded(makeContextEvent(rawInput: "two", committedText: "二"))
        let permsAfterAppend = try FileManager.default.attributesOfItem(atPath: eventsURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permsAfterAppend?.intValue, 0o644)

        // Exceeding maximumPendingEventCount compacts atomically back to compactedPendingEventCount with 0600.
        for index in 3...7 {
            _ = try store.appendBounded(makeContextEvent(rawInput: "raw-\(index)", committedText: "text-\(index)"))
        }
        let compacted = try await store.pendingEvents()
        XCTAssertEqual(compacted.map(\.rawInput), ["raw-4", "raw-5", "raw-6", "raw-7"])
        let permsAfterCompact = try FileManager.default.attributesOfItem(atPath: eventsURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permsAfterCompact?.intValue, 0o600)

        // Processed archives are pruned to processedMaximumFileCount.
        for batch in 0..<4 {
            try await store.archivePendingEvents()
            try await store.append(makeContextEvent(rawInput: "archive-\(batch)", committedText: "归档-\(batch)"))
            clock.advance(by: 10)
        }
        try await store.archivePendingEvents()
        let processedFiles = try FileManager.default.contentsOfDirectory(
            at: eventsDir.appendingPathComponent("processed"),
            includingPropertiesForKeys: nil
        )
        XCTAssertLessThanOrEqual(processedFiles.count, 2)
    }

    func testConcurrentTypingEventStoresAppendWithoutDroppingEvents() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eventsDirectory = directory.appendingPathComponent("events", isDirectory: true)
        let firstStore = TypingEventStore(eventsDirectoryURL: eventsDirectory)
        let secondStore = TypingEventStore(eventsDirectoryURL: eventsDirectory)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask {
                    let store = index.isMultiple(of: 2) ? firstStore : secondStore
                    try await store.append(Self.makeContextEvent(rawInput: "raw-\(index)", committedText: "text-\(index)"))
                }
            }
            try await group.waitForAll()
        }

        let events = try await firstStore.pendingEvents()
        XCTAssertEqual(events.count, 40)
        XCTAssertEqual(Set(events.compactMap(\.committedText)).count, 40)
    }

    func testTypingEventStoreToleratesCorruptLineAndMissingTrailingNewline() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eventsDir = directory.appendingPathComponent("events", isDirectory: true)
        try FileManager.default.createDirectory(at: eventsDir, withIntermediateDirectories: true)
        let eventsURL = eventsDir.appendingPathComponent("typing-events.jsonl")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let validLine = try encoder.encode(makeContextEvent(rawInput: "valid1", committedText: "有效一"))
        var raw = Data("not-json\n".utf8)
        raw.append(validLine) // intentionally omit trailing 0x0A
        try raw.write(to: eventsURL, options: .atomic)

        let store = TypingEventStore(eventsDirectoryURL: eventsDir)
        _ = try store.appendBounded(makeContextEvent(rawInput: "valid2", committedText: "有效二"))

        let events = try await store.pendingEvents()
        XCTAssertEqual(events.map(\.rawInput), ["valid1", "valid2"])
    }

    func testTypingEventStoreRespectsCrossProcessFlockAndReportsArchivedFlag() throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eventsDir = directory.appendingPathComponent("events", isDirectory: true)
        try FileManager.default.createDirectory(at: eventsDir, withIntermediateDirectories: true)
        let lockURL = eventsDir.appendingPathComponent("typing-events.lock")

        let externalFD = lockURL.path.withCString { Darwin.open($0, O_CREAT | O_RDWR | O_CLOEXEC, mode_t(0o600)) }
        XCTAssertGreaterThanOrEqual(externalFD, 0)
        defer { _ = Darwin.close(externalFD) }
        XCTAssertEqual(flock(externalFD, LOCK_EX | LOCK_NB), 0)

        let store = TypingEventStore(eventsDirectoryURL: eventsDir)
        let event = makeContextEvent(rawInput: "locked", committedText: "加锁")
        let completed = LockedBoolFlag()
        let appendStarted = DispatchSemaphore(value: 0)
        let appendFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async { [store, event, completed, appendStarted, appendFinished] in
            appendStarted.signal()
            defer { appendFinished.signal() }
            do {
                _ = try store.appendBounded(event)
                completed.setTrue()
            } catch {
                XCTFail("Unexpected appendBounded error while verifying cross-process flock: \(error)")
            }
        }

        XCTAssertEqual(appendStarted.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(appendFinished.wait(timeout: .now() + .milliseconds(50)), .timedOut)
        XCTAssertFalse(completed.value, "TypingEventStore.append must block while another fd holds typing-events.lock")

        XCTAssertEqual(flock(externalFD, LOCK_UN), 0)
        XCTAssertEqual(appendFinished.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(completed.value)

        let snapshot = try store.pendingDigestSnapshot()
        let archived = try store.commitPendingEvents(matching: snapshot) {}
        XCTAssertTrue(archived.archived)

        let missingResult = try store.commitPendingEvents(matching: snapshot) {}
        XCTAssertFalse(missingResult.archived)
        XCTAssertEqual(missingResult, .empty)
    }

    func testStoragePrimitivesRejectSymlinksGuardOverflowAndRetryExistingLockOnThrow() throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let realTarget = directory.appendingPathComponent("target.txt")
        try Data("original".utf8).write(to: realTarget)

        let symlinkLock = directory.appendingPathComponent("symlink.lock")
        try FileManager.default.createSymbolicLink(at: symlinkLock, withDestinationURL: realTarget)
        XCTAssertThrowsError(
            try withExclusiveFileLock(inProcessLock: NSLock(), lockURL: symlinkLock) { () }
        ) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .ELOOP)
        }

        let symlinkJSONL = directory.appendingPathComponent("symlink.jsonl")
        try FileManager.default.createSymbolicLink(at: symlinkJSONL, withDestinationURL: realTarget)
        XCTAssertThrowsError(
            try appendJSONLLine(Data("{}".utf8), to: symlinkJSONL)
        ) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .ELOOP)
        }
        XCTAssertThrowsError(
            try appendPrivateData(Data("x".utf8), to: symlinkJSONL)
        ) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .ELOOP)
        }
        XCTAssertEqual(try String(contentsOf: realTarget, encoding: .utf8), "original")

        // Guard maxBytes + 1 overflow when limit is Int.max.
        XCTAssertEqual(try readBoundedData(at: realTarget, limit: Int.max), Data("original".utf8))
        let prefix = try readFilePrefix(at: realTarget, maxBytes: Int.max)
        XCTAssertEqual(prefix.data, Data("original".utf8))
        XCTAssertFalse(prefix.truncated)

        // withExistingExclusiveFileLock retries body under lock if lock file appears after an unlocked throw.
        let retryLockURL = directory.appendingPathComponent("retry.lock")
        var attempts = 0
        struct TransientRaceError: Error {}
        let result = try withExistingExclusiveFileLock(inProcessLock: NSLock(), lockURL: retryLockURL) { () -> String in
            attempts += 1
            if attempts == 1 {
                FileManager.default.createFile(atPath: retryLockURL.path, contents: nil)
                throw TransientRaceError()
            }
            return "retried-ok"
        }
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(result, "retried-ok")
    }

    func testEmitDeferredDiagnosticClampsNonFiniteAndDistantFutureWithoutTrapping() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = ManualContextClock(initial: .distantFuture)
        let diagnostics = LockedDiagnosticRecorder()
        let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events"))
        let runtime = AIContextMemoryRuntime(
            provider: DigestLLMProvider(generatedMarkdown: "## Global Style\n- Ok."),
            eventStore: eventStore,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            batchSize: 50,
            minimumInterval: 600,
            maximumPendingAge: 86_400,
            diagnosticSink: { diagnostics.record($0) },
            requestGate: ProviderRequestGate(now: clock.now),
            nowProvider: clock.now
        )

        try await eventStore.append(makeContextEvent(rawInput: "far", committedText: "未来", timestamp: .distantFuture))
        await runtime.processIfNeeded(now: .distantFuture)
        XCTAssertTrue(diagnostics.hasStage("context_digest_deferred"))
        if let seconds = diagnostics.lastValue(for: .cooldownRemainingSeconds, inStage: "context_digest_deferred").flatMap(Int.init) {
            XCTAssertGreaterThanOrEqual(seconds, 0)
        } else {
            XCTFail("expected cooldownRemainingSeconds field")
        }
    }

    func testDigestSkipsRecordSuccessWhenPendingFileDeletedDuringLLMCall() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eventsDir = directory.appendingPathComponent("events", isDirectory: true)
        let eventsURL = eventsDir.appendingPathComponent("typing-events.jsonl")
        let envURL = directory.appendingPathComponent("ENV.md")
        let scheduleURL = directory.appendingPathComponent("ENV.digest-schedule.json")
        let eventStore = TypingEventStore(eventsDirectoryURL: eventsDir)
        let envStore = EnvironmentDocumentStore(fileURL: envURL)
        let provider = ControlledDigestProvider()
        let runtime = AIContextMemoryRuntime(
            provider: provider,
            eventStore: eventStore,
            environmentStore: envStore,
            batchSize: 1,
            minimumInterval: 600,
            requestGate: ProviderRequestGate()
        )

        try await eventStore.append(makeContextEvent(rawInput: "gone", committedText: "删除"))
        let task = Task { await runtime.processIfNeeded() }
        await provider.waitForCall(index: 0)
        try FileManager.default.removeItem(at: eventsURL)
        await provider.completeCall(index: 0, result: .success("## Global Style\n- Should not commit."))
        await task.value

        XCTAssertNil(try envStore.loadDigestScheduleState())
        XCTAssertFalse(FileManager.default.fileExists(atPath: scheduleURL.path))
    }

    func testMinorBackwardClockSkewPreservesScheduleAndMarkDigestFailureUsesPostLLMClock() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = ManualContextClock(initial: Date(timeIntervalSince1970: 1_700_000_000))
        let envStore = EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md"))
        let skewedTimestamp = clock.now().addingTimeInterval(30) // within 60s tolerance
        try envStore.saveDigestScheduleState(
            EnvironmentDigestScheduleState(
                lastDigestAt: skewedTimestamp,
                successfulDigestTimestamps: [skewedTimestamp]
            )
        )
        let diagnostics = LockedDiagnosticRecorder()
        let eventStore = TypingEventStore(eventsDirectoryURL: directory.appendingPathComponent("events"))
        let provider = DigestLLMProvider(generatedMarkdown: "## Global Style\n- Deferred.")
        let runtime = AIContextMemoryRuntime(
            provider: provider,
            eventStore: eventStore,
            environmentStore: envStore,
            batchSize: 1,
            minimumInterval: 600,
            diagnosticSink: { diagnostics.record($0) },
            requestGate: ProviderRequestGate(now: clock.now),
            nowProvider: clock.now
        )

        try await eventStore.append(makeContextEvent(rawInput: "skew", committedText: "时钟", timestamp: clock.now()))
        await runtime.processIfNeeded(now: clock.now())
        XCTAssertFalse(diagnostics.hasStage("context_schedule_reset"))
        let requests = await provider.requests
        XCTAssertEqual(requests.count, 0)

        // Post-LLM failure cooldown must anchor at nowProvider() after the slow LLM call completes.
        let failDir = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: failDir) }
        let failClock = ManualContextClock(initial: Date(timeIntervalSince1970: 1_700_000_000))
        let failStore = TypingEventStore(eventsDirectoryURL: failDir.appendingPathComponent("events"))
        let controlled = ControlledDigestProvider()
        let failRuntime = AIContextMemoryRuntime(
            provider: controlled,
            eventStore: failStore,
            environmentStore: EnvironmentDocumentStore(fileURL: failDir.appendingPathComponent("ENV.md")),
            batchSize: 1,
            minimumInterval: 1,
            requestGate: ProviderRequestGate(now: failClock.now),
            nowProvider: failClock.now
        )
        try await failStore.append(makeContextEvent(rawInput: "fail", committedText: "失败", timestamp: failClock.now()))
        let failTask = Task { await failRuntime.processIfNeeded(now: failClock.now()) }
        await controlled.waitForCall(index: 0)
        failClock.advance(by: 120)
        await controlled.completeCall(index: 0, result: .failure(EnvironmentDocumentError.invalidDigestCandidate))
        await failTask.value

        // Immediately after failure at t+120, local 60s cooldown must still be active (no 2nd call).
        await failRuntime.processIfNeeded(now: failClock.now())
        let callCount = await controlled.callCount
        XCTAssertEqual(callCount, 1)
    }

    func testCorruptAndWhitespaceOnlyEventFileArchivesWithoutInfiniteDeferral() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eventsDir = directory.appendingPathComponent("events", isDirectory: true)
        try FileManager.default.createDirectory(at: eventsDir, withIntermediateDirectories: true)
        try Data("not-json\n   \t \n".utf8).write(to: eventsDir.appendingPathComponent("typing-events.jsonl"))

        let provider = DigestLLMProvider(generatedMarkdown: "## Global Style\n- Never called.")
        let eventStore = TypingEventStore(eventsDirectoryURL: eventsDir)
        let runtime = AIContextMemoryRuntime(
            provider: provider,
            eventStore: eventStore,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            batchSize: 50,
            minimumInterval: 600,
            maximumPendingAge: 86_400,
            requestGate: ProviderRequestGate()
        )

        await runtime.processIfNeeded()
        let requests = await provider.requests
        let deadline = await runtime.scheduledDeadlineForTesting()
        XCTAssertEqual(requests.count, 0)
        XCTAssertNil(deadline)
        XCTAssertEqual(try eventStore.inventory().eventCount, 0)
    }

    func testPendingContentChangedAndStaleGenerationScheduleRerun() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eventsDir = directory.appendingPathComponent("events", isDirectory: true)
        let eventsURL = eventsDir.appendingPathComponent("typing-events.jsonl")
        let eventStore = TypingEventStore(eventsDirectoryURL: eventsDir)
        let provider = ControlledDigestProvider()
        let runtime = AIContextMemoryRuntime(
            provider: provider,
            eventStore: eventStore,
            environmentStore: EnvironmentDocumentStore(fileURL: directory.appendingPathComponent("ENV.md")),
            batchSize: 1,
            minimumInterval: 1,
            requestGate: ProviderRequestGate()
        )

        try await eventStore.append(makeContextEvent(rawInput: "first", committedText: "第一"))
        let firstTask = Task { await runtime.processIfNeeded() }
        await provider.waitForCall(index: 0)
        // Rewrite the pending file completely so commitPendingEvents throws pendingContentChanged.
        try FileManager.default.removeItem(at: eventsURL)
        try await eventStore.append(makeContextEvent(rawInput: "second", committedText: "第二"))
        await provider.completeCall(index: 0, result: .success("## Global Style\n- First."))
        await firstTask.value

        await provider.waitForCall(index: 1)
        await provider.completeCall(index: 1, result: .success("## Global Style\n- Second."))
        try await waitUntil { (try? eventStore.inventory().eventCount) == 0 }
        let totalCalls = await provider.callCount
        XCTAssertEqual(totalCalls, 2)

        // Stale generation during providerRegistry digest schedules a rerun on the newer generation.
        let staleDir = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: staleDir) }
        let staleEventsDir = staleDir.appendingPathComponent("events", isDirectory: true)
        let staleStore = TypingEventStore(eventsDirectoryURL: staleEventsDir)
        let gen1Provider = ControlledDigestProvider()
        let gen2Provider = DigestLLMProvider(generatedMarkdown: "## Global Style\n- Gen2.")
        let source = MutableRegistrySource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: gen1Provider
        )
        let gate = ProviderRequestGate()
        let registry = ProviderRuntimeRegistry(
            revisionLoader: { source.revision },
            runtimeLoader: { source.loadResult() },
            revisionUpdates: { AsyncStream { _ in } },
            capabilityReset: {},
            diagnosticSink: NoopProviderRuntimeDiagnosticSink(),
            requestGate: gate
        )
        let staleRuntime = AIContextMemoryRuntime(
            providerRegistry: registry,
            eventStore: staleStore,
            environmentStore: EnvironmentDocumentStore(fileURL: staleDir.appendingPathComponent("ENV.md")),
            batchSize: 1,
            minimumInterval: 1
        )
        try await staleStore.append(makeContextEvent(rawInput: "stale", committedText: "旧代"))
        let staleTask = Task { await staleRuntime.processIfNeeded() }
        await gen1Provider.waitForCall(index: 0)
        // Advance source revision without touching staleRuntime directly, then trigger staleGeneration.
        source.update(revision: 2, fingerprint: String(repeating: "b", count: 64), provider: gen2Provider)
        await gate.invalidate(providerIdentity: String(repeating: "a", count: 64), generation: 1)
        await gen1Provider.completeCall(index: 0, result: .success("## Global Style\n- Gen1."))
        await staleTask.value

        try await waitUntil { (try? staleStore.inventory().eventCount) == 0 }
        let gen2Requests = await gen2Provider.requests
        XCTAssertEqual(gen2Requests.count, 1)
    }

    // MARK: - Helpers

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeContextMemoryTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeContextEvent(
        rawInput: String,
        committedText: String,
        timestamp: Date = Date()
    ) -> AITypingEvent {
        Self.makeContextEvent(rawInput: rawInput, committedText: committedText, timestamp: timestamp)
    }

    private static func makeContextEvent(
        rawInput: String,
        committedText: String,
        timestamp: Date = Date()
    ) -> AITypingEvent {
        AITypingEvent(
            timestamp: timestamp,
            appBundleID: "com.apple.TextEdit",
            appName: "TextEdit",
            rawInput: rawInput,
            committedText: committedText,
            commitKind: .traditional,
            candidateSource: "traditional"
        )
    }

    private func waitUntil(
        timeoutSeconds: TimeInterval = 3.0,
        predicate: @escaping @Sendable () async -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if await predicate() { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let satisfied = await predicate()
        XCTAssertTrue(satisfied, "Timed out waiting for condition")
    }
}

private actor DigestLLMProvider: LLMProvider {
    let providerName = "test-digest"
    private let generatedMarkdown: String
    private(set) var requests: [LLMRequest] = []

    init(generatedMarkdown: String) {
        self.generatedMarkdown = generatedMarkdown
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        requests.append(request)
        return LLMResponse(candidates: [LLMCandidate(text: generatedMarkdown, confidence: 0.9)])
    }
}

private actor FixedResponseLLMProvider: LLMProvider {
    let providerName = "test-fixed"
    private let response: LLMResponse

    init(response: LLMResponse) {
        self.response = response
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        response
    }
}

private final class ManualContextClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(initial: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.current = initial
    }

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

private final class MutableRegistrySource: @unchecked Sendable {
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

    func update(revision: UInt64, fingerprint: String, provider: (any LLMProvider)?) {
        lock.lock()
        currentRevision = revision
        currentFingerprint = fingerprint
        currentProvider = provider
        lock.unlock()
    }

    func loadResult() -> ProviderRuntimeLoadResult {
        lock.lock()
        let revision = currentRevision
        let fingerprint = currentFingerprint
        let provider = currentProvider
        lock.unlock()
        return ProviderRuntimeLoadResult(
            revision: revision,
            fingerprint: fingerprint,
            provider: provider,
            isUnconfigured: provider == nil
        )
    }
}

private final class LockedDiagnosticRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [[InputDebugDiagnostics.Field]] = []

    func record(_ fields: [InputDebugDiagnostics.Field]) {
        lock.lock()
        entries.append(fields)
        lock.unlock()
    }

    func hasStage(_ stage: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries.contains { fields in
            fields.contains { $0.key == .stage && $0.value == stage }
        }
    }

    func lastValue(for key: InputDebugDiagnostics.FieldKey, inStage stage: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return entries.last { fields in
            fields.contains { $0.key == .stage && $0.value == stage }
        }?.first { $0.key == key }?.value
    }
}

private final class LockedBoolFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func setTrue() {
        lock.lock()
        flag = true
        lock.unlock()
    }

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }
}

private actor ControlledDigestProvider: LLMProvider {
    let providerName = "controlled-digest"
    private(set) var callCount = 0
    private var callWaiters: [Int: [CheckedContinuation<Void, Never>]] = [:]
    private var resultContinuations: [Int: CheckedContinuation<String, Error>] = [:]
    private var pendingResults: [Int: Result<String, Error>] = [:]

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        let index = callCount
        callCount += 1
        if let waiters = callWaiters.removeValue(forKey: index) {
            waiters.forEach { $0.resume() }
        }
        let text: String = try await withCheckedThrowingContinuation { continuation in
            if let pending = pendingResults.removeValue(forKey: index) {
                continuation.resume(with: pending)
            } else {
                resultContinuations[index] = continuation
            }
        }
        return LLMResponse(candidates: [LLMCandidate(text: text, confidence: 0.9)])
    }

    func waitForCall(index: Int) async {
        guard callCount <= index else { return }
        await withCheckedContinuation { continuation in
            callWaiters[index, default: []].append(continuation)
        }
    }

    func completeCall(index: Int, result: Result<String, Error>) {
        if let continuation = resultContinuations.removeValue(forKey: index) {
            continuation.resume(with: result)
        } else {
            pendingResults[index] = result
        }
    }
}

private final class LockedIntCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

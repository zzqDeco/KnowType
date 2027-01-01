import Foundation
import XCTest
import KnowTypeAI
import KnowTypeCore
@testable import KnowTypeInputMethod

final class LexicalProfileRuntimeTests: XCTestCase {
    func testScheduledRefreshPersistsAcceptedAISummary() async throws {
        let directory = temporaryDirectory()
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(
            jsonURL: directory.appendingPathComponent("lexical-profile.json"),
            markdownURL: markdownURL
        )
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        await acceptedLearning.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "json",
                acceptedText: "JSON Schema 可以继续推进",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )
        let runtime = LexicalProfileRuntime(
            store: store,
            rimeMaintenanceService: StaticRimeUserDBTextSnapshotProvider(),
            acceptedLearningProvider: acceptedLearning,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )

        runtime.scheduleRefresh(
            reason: "commit",
            schemaID: "pinyin_simp",
            recentCommits: [],
            selectionHistory: []
        )

        let updated = await waitUntil {
            (try? String(contentsOf: markdownURL, encoding: .utf8).contains("accepted-ai-summary: terms=")) == true
        }
        XCTAssertTrue(updated)
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
        XCTAssertTrue(markdown.contains("accepted-ai: terms="))
        XCTAssertTrue(markdown.contains("commits=1"))
        XCTAssertTrue(markdown.contains("JSON"))
    }

    func testAcceptedSummaryReadySchedulesSecondRefreshAfterInitialRace() async throws {
        let directory = temporaryDirectory()
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(
            jsonURL: directory.appendingPathComponent("lexical-profile.json"),
            markdownURL: markdownURL
        )
        let acceptedLearning = AIAcceptedLearningStore(
            historyURL: nil,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 1_200_000_000
        )
        let rimeProvider = StaticRimeUserDBTextSnapshotProvider()
        let runtime = LexicalProfileRuntime(
            store: store,
            rimeMaintenanceService: rimeProvider,
            acceptedLearningProvider: acceptedLearning,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )

        await acceptedLearning.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "json",
                acceptedText: "JSON Schema 可以继续推进",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )
        runtime.scheduleRefresh(
            reason: "commit",
            schemaID: "pinyin_simp",
            recentCommits: ["JSON Schema 可以继续推进"],
            selectionHistory: []
        )

        let initialRefresh = await waitUntil {
            guard let markdown = try? String(contentsOf: markdownURL, encoding: .utf8) else {
                return false
            }
            return markdown.contains("accepted-ai: terms=0 commits=0")
                && !markdown.contains("accepted-ai-summary:")
        }
        XCTAssertTrue(initialRefresh)

        let acceptedRefresh = await waitUntil(timeoutNanoseconds: 3_000_000_000) {
            (try? String(contentsOf: markdownURL, encoding: .utf8).contains("accepted-ai-summary: terms=")) == true
        }
        XCTAssertTrue(acceptedRefresh)
        let requestCount = await rimeProvider.requestCount
        XCTAssertGreaterThanOrEqual(requestCount, 2)
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
        XCTAssertTrue(markdown.contains("accepted-ai: terms="))
        XCTAssertTrue(markdown.contains("commits=1"))
        XCTAssertEqual(markdown.components(separatedBy: "- JSON Schema 可以继续推进\n").count - 1, 1)
    }

    func testSummaryReadyRefreshUsesMostRecentlyScheduledRuntimeContext() async throws {
        let directory = temporaryDirectory()
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(
            jsonURL: directory.appendingPathComponent("lexical-profile.json"),
            markdownURL: markdownURL
        )
        let acceptedLearning = AIAcceptedLearningStore(
            historyURL: nil,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 0
        )
        let sharedGate = LexicalProfileRefreshGate()
        let rimeProvider = StaticRimeUserDBTextSnapshotProvider()
        let staleRuntime = LexicalProfileRuntime(
            store: store,
            rimeMaintenanceService: rimeProvider,
            acceptedLearningProvider: acceptedLearning,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: sharedGate
        )
        let currentRuntime = LexicalProfileRuntime(
            store: store,
            rimeMaintenanceService: rimeProvider,
            acceptedLearningProvider: acceptedLearning,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: sharedGate
        )

        staleRuntime.scheduleRefresh(
            reason: "commit",
            schemaID: "pinyin_simp",
            recentCommits: ["旧提交不应出现"],
            selectionHistory: ["旧选择不应出现"]
        )
        currentRuntime.scheduleRefresh(
            reason: "commit",
            schemaID: "pinyin_simp",
            recentCommits: ["最新提交应该保留"],
            selectionHistory: ["最新选择应该保留"]
        )
        await acceptedLearning.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "json",
                acceptedText: "JSON Schema 可以继续推进",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        let acceptedRefresh = await waitUntil(timeoutNanoseconds: 3_000_000_000) {
            guard let markdown = try? String(contentsOf: markdownURL, encoding: .utf8) else {
                return false
            }
            return markdown.contains("accepted-ai-summary: terms=")
                && markdown.contains("最新提交应该保留")
                && markdown.contains("最新选择应该保留")
        }
        XCTAssertTrue(acceptedRefresh)
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
        XCTAssertFalse(markdown.contains("旧提交不应出现"))
        XCTAssertFalse(markdown.contains("旧选择不应出现"))
    }

    func testPeerInvalidationRefreshesSurvivingSchemaAfterLocalAppendFailure() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let jsonURL = directory.appendingPathComponent("lexical-profile.json")
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let oldRecord = AIAcceptedLearningRecord(
            schemaID: "pinyin_simp",
            acceptedText: "ObsoletePeerToken old accepted commit",
            provider: "ai-test",
            contextVersion: "test",
            candidateSource: "ai:ai-test"
        )
        let retainedRecord = AIAcceptedLearningRecord(
            schemaID: "pinyin_simp",
            acceptedText: "SurvivingPeerToken retained accepted commit",
            provider: "ai-test",
            contextVersion: "test",
            candidateSource: "ai:ai-test"
        )
        let initialHistory = try [oldRecord, retainedRecord].reduce(into: Data()) { data, record in
            data.append(try encoder.encode(record))
            data.append(0x0A)
        }
        try initialHistory.write(to: historyURL, options: .atomic)
        let acceptedLearning = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 0,
            maxRecordCount: 3
        )
        let rimeProvider = StaticRimeUserDBTextSnapshotProvider()
        let runtime = LexicalProfileRuntime(
            store: LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL),
            rimeMaintenanceService: rimeProvider,
            acceptedLearningProvider: acceptedLearning,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )
        defer { runtime.cancelRefresh() }
        runtime.scheduleRefresh(
            reason: "commit",
            schemaID: "pinyin_simp",
            recentCommits: [],
            selectionHistory: []
        )
        let initialRefresh = await waitUntil {
            runtime.currentProfile()?.lexicalContext.terms.contains { $0.text == "ObsoletePeerToken" } == true
        }
        XCTAssertTrue(initialRefresh)

        // Replace directly to model a peer process without in-process notifications.
        var compactedHistory = try encoder.encode(retainedRecord)
        compactedHistory.append(0x0A)
        try compactedHistory.write(to: historyURL, options: .atomic)
        let failedRecord = AIAcceptedLearningRecord(
            schemaID: "pinyin_simp",
            acceptedText: "Unencodable local append",
            provider: "ai-test",
            contextVersion: "test",
            candidateSource: "ai:ai-test",
            extractedTerms: [LexicalContextTerm(text: "InvalidScore", score: .nan, source: "accepted-ai")]
        )
        await acceptedLearning.recordAcceptedAI(failedRecord)
        XCTAssertEqual(try Data(contentsOf: historyURL), compactedHistory)
        XCTAssertEqual(acceptedLearning.snapshot(schemaID: "pinyin_simp")?.acceptedCount, 1)

        // No explicit refresh is scheduled here: the failure-path observer must do it.
        let invalidatedRefresh = await waitUntil {
            guard let context = runtime.currentProfile()?.lexicalContext else {
                return false
            }
            return context.terms.contains { $0.text == "SurvivingPeerToken" }
                && !context.terms.contains { $0.text == "ObsoletePeerToken" }
        }
        XCTAssertTrue(invalidatedRefresh)
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
        XCTAssertFalse(markdown.contains("ObsoletePeerToken"))
        XCTAssertTrue(markdown.contains("SurvivingPeerToken"))
        let requestCount = await rimeProvider.requestCount
        XCTAssertEqual(requestCount, 2)
    }

    func testLexicalContextReloadsScrubbedProfileAsynchronouslyAfterAcceptedLearningClear() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let jsonURL = directory.appendingPathComponent("lexical-profile.json")
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)
        let staleAcceptedContext = LexicalContextSnapshot(
            terms: [
                LexicalContextTerm(text: "JSON", score: 1, source: "accepted-ai"),
                LexicalContextTerm(text: "长期高频", score: 0.9, source: "rime-userdb")
            ],
            recentCommits: ["JSON Schema 可以继续推进", "普通提交保留"],
            toneProfile: ToneProfile(),
            sourceSummary: [
                "accepted-ai-summary: terms=1 commits=1 history=abc123",
                "rime-userdb: 1"
            ]
        )
        try store.save(
            snapshot: staleAcceptedContext,
            schemaID: "pinyin_simp",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil
        )
        let scrubbedContext = LexicalContextSnapshot(
            terms: [LexicalContextTerm(text: "长期高频", score: 0.9, source: "rime-userdb")],
            recentCommits: ["普通提交保留"],
            toneProfile: ToneProfile(),
            sourceSummary: ["rime-userdb: 1"]
        )
        let scrubbedProfile = PersistentLexicalProfile(
            schemaID: "pinyin_simp",
            rimeSnapshotPath: nil,
            rimeSnapshotModifiedAt: nil,
            lexicalContext: scrubbedContext
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(scrubbedProfile).write(to: jsonURL, options: .atomic)
        try Data(scrubbedContext.markdown.utf8).write(to: markdownURL)
        let runtime = LexicalProfileRuntime(
            store: store,
            rimeMaintenanceService: nil,
            acceptedLearningProvider: AIAcceptedLearningStore.inMemory(),
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )

        // Immediate call strips accepted-AI in memory without synchronous disk reload on main thread.
        let immediate = try XCTUnwrap(runtime.lexicalContextSnapshot(
            schemaID: "pinyin_simp",
            recentCommits: [],
            selectionHistory: []
        ))
        XCTAssertFalse(immediate.terms.contains { $0.source == "accepted-ai" })
        XCTAssertFalse(immediate.sourceSummary.contains { $0.hasPrefix("accepted-ai-summary:") })
        XCTAssertFalse(immediate.recentCommits.contains("JSON Schema 可以继续推进"))
        XCTAssertTrue(immediate.terms.contains { $0.text == "长期高频" })

        // Background reload refreshes the store from disk so the persisted profile no longer carries accepted-AI entries,
        // while live recentCommits remains strictly scoped to current-session commits.
        let reloaded = await waitUntil {
            guard let persisted = runtime.currentProfile()?.lexicalContext else {
                return false
            }
            return !persisted.terms.contains { $0.source == "accepted-ai" }
                && !persisted.sourceSummary.contains { $0.hasPrefix("accepted-ai-summary:") }
                && persisted.terms.contains { $0.text == "长期高频" }
        }
        XCTAssertTrue(reloaded)
        let afterReload = try XCTUnwrap(runtime.lexicalContextSnapshot(
            schemaID: "pinyin_simp",
            recentCommits: [],
            selectionHistory: []
        ))
        XCTAssertTrue(afterReload.recentCommits.isEmpty)
        XCTAssertTrue(afterReload.terms.contains { $0.text == "长期高频" })
    }

    func testBackToBackScheduleRefreshCoalescesAndSkipsUserDBReloadWhenMtimeUnchanged() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let userDBURL = directory.appendingPathComponent("pinyin_simp.userdb.txt")
        try Data("高频词\tgao pin ci\t12\n".utf8).write(to: userDBURL)
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(
            jsonURL: directory.appendingPathComponent("lexical-profile.json"),
            markdownURL: markdownURL
        )
        let fileProvider = FileBackedRimeUserDBTextSnapshotProvider(fileURL: userDBURL)
        let runtime = LexicalProfileRuntime(
            store: store,
            rimeMaintenanceService: fileProvider,
            acceptedLearningProvider: nil,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )
        defer { runtime.cancelRefresh() }

        // Simulate back-to-back selection + commit refresh from a single commit.
        runtime.scheduleRefresh(reason: "selection", schemaID: "pinyin_simp", recentCommits: [], selectionHistory: ["词一"])
        runtime.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: ["第一条提交"], selectionHistory: ["词一"])

        let firstDone = await waitUntil {
            (try? String(contentsOf: markdownURL, encoding: .utf8).contains("第一条提交")) == true
        }
        XCTAssertTrue(firstDone)
        let countAfterCoalesced = await fileProvider.requestCount
        XCTAssertEqual(countAfterCoalesced, 1, "Back-to-back selection+commit must coalesce into one userdb load")

        // Second refresh with unchanged userdb file mtime must reuse cached parse without calling provider.
        runtime.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: ["第一条提交", "第二条提交"], selectionHistory: ["词一"])
        let secondDone = await waitUntil {
            (try? String(contentsOf: markdownURL, encoding: .utf8).contains("第二条提交")) == true
        }
        XCTAssertTrue(secondDone)
        let countAfterUnchangedMtime = await fileProvider.requestCount
        XCTAssertEqual(countAfterUnchangedMtime, 1, "Unchanged .userdb.txt mtime must skip re-walk and re-parse")

        // Updating .userdb.txt invalidates the stat cache and triggers a fresh load + parse.
        try Data("更新词\tgeng xin ci\t30\n".utf8).write(to: userDBURL, options: .atomic)
        runtime.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: ["第三条提交"], selectionHistory: [])
        let thirdDone = await waitUntil {
            (try? String(contentsOf: markdownURL, encoding: .utf8).contains("更新词")) == true
        }
        XCTAssertTrue(thirdDone)
        let countAfterFileChange = await fileProvider.requestCount
        XCTAssertEqual(countAfterFileChange, 2)
    }

    func testUserDBReplacementWithIdenticalMtimeReparsesWhenSizeOrInodeChanges() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let userDBURL = directory.appendingPathComponent("pinyin_simp.userdb.txt")
        let fixedMtime = Date(timeIntervalSince1970: 1_700_000_000)
        try Data("初始词\tchu shi ci\t12\n".utf8).write(to: userDBURL)
        try FileManager.default.setAttributes([.modificationDate: fixedMtime], ofItemAtPath: userDBURL.path)

        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(
            jsonURL: directory.appendingPathComponent("lexical-profile.json"),
            markdownURL: markdownURL
        )
        let fileProvider = FileBackedRimeUserDBTextSnapshotProvider(fileURL: userDBURL)
        let runtime = LexicalProfileRuntime(
            store: store,
            rimeMaintenanceService: fileProvider,
            acceptedLearningProvider: nil,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )
        defer { runtime.cancelRefresh() }

        runtime.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: ["第一轮"], selectionHistory: [])
        let firstDone = await waitUntil {
            (try? String(contentsOf: markdownURL, encoding: .utf8).contains("初始词")) == true
        }
        XCTAssertTrue(firstDone)
        let count1 = await fileProvider.requestCount
        XCTAssertEqual(count1, 1)

        // Atomically replace file (new inode + new size) while preserving the EXACT same mtime.
        try Data("同时间戳新词条目\ttong shi jian chuo xin ci\t40\n".utf8).write(to: userDBURL, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: fixedMtime], ofItemAtPath: userDBURL.path)

        runtime.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: ["第二轮"], selectionHistory: [])
        let secondDone = await waitUntil {
            guard let text = try? String(contentsOf: markdownURL, encoding: .utf8) else { return false }
            return text.contains("同时间戳新词条目") && !text.contains("初始词")
        }
        XCTAssertTrue(secondDone)
        let count2 = await fileProvider.requestCount
        XCTAssertEqual(count2, 2)

        // Rewrite in place (same inode, different size) while preserving the EXACT same mtime.
        let handle = try FileHandle(forWritingTo: userDBURL)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("原位改写词条\tyuan wei gai xie\t55\n".utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: fixedMtime], ofItemAtPath: userDBURL.path)

        runtime.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: ["第三轮"], selectionHistory: [])
        let thirdDone = await waitUntil {
            guard let text = try? String(contentsOf: markdownURL, encoding: .utf8) else { return false }
            return text.contains("原位改写词条") && !text.contains("同时间戳新词条目")
        }
        XCTAssertTrue(thirdDone)
        let count3 = await fileProvider.requestCount
        XCTAssertEqual(count3, 3)
    }

    func testCancelRefreshClearsSummaryReadyContext() async throws {
        let directory = temporaryDirectory()
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(
            jsonURL: directory.appendingPathComponent("lexical-profile.json"),
            markdownURL: markdownURL
        )
        let acceptedLearning = AIAcceptedLearningStore(
            historyURL: nil,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 0
        )
        let rimeProvider = StaticRimeUserDBTextSnapshotProvider()
        let runtime = LexicalProfileRuntime(
            store: store,
            rimeMaintenanceService: rimeProvider,
            acceptedLearningProvider: acceptedLearning,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )

        runtime.scheduleRefresh(
            reason: "commit",
            schemaID: "pinyin_simp",
            recentCommits: ["关闭后的提交不应写入"],
            selectionHistory: []
        )
        runtime.cancelRefresh()
        await acceptedLearning.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "json",
                acceptedText: "JSON Schema 可以继续推进",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: markdownURL.path))
        let requestCount = await rimeProvider.requestCount
        XCTAssertEqual(requestCount, 0)
    }

    func testMultipleProvidersMaintainIndependentSummaryReadyObservers() async throws {
        let dirA = temporaryDirectory()
        let dirB = temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }
        let markdownA = dirA.appendingPathComponent("LEXICAL_PROFILE.md")
        let markdownB = dirB.appendingPathComponent("LEXICAL_PROFILE.md")
        let providerA = AIAcceptedLearningStore(
            historyURL: nil,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 0
        )
        let providerB = AIAcceptedLearningStore(
            historyURL: nil,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 0
        )
        let runtimeA = LexicalProfileRuntime(
            store: LexicalProfileStore(jsonURL: dirA.appendingPathComponent("profile.json"), markdownURL: markdownA),
            rimeMaintenanceService: StaticRimeUserDBTextSnapshotProvider(),
            acceptedLearningProvider: providerA,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )
        let runtimeB = LexicalProfileRuntime(
            store: LexicalProfileStore(jsonURL: dirB.appendingPathComponent("profile.json"), markdownURL: markdownB),
            rimeMaintenanceService: StaticRimeUserDBTextSnapshotProvider(),
            acceptedLearningProvider: providerB,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )
        defer {
            runtimeA.cancelRefresh()
            runtimeB.cancelRefresh()
        }

        runtimeA.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: ["AlphaCommit"], selectionHistory: [])
        runtimeB.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: ["BetaCommit"], selectionHistory: [])

        await providerA.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "alpha",
                acceptedText: "AlphaToken 独立更新",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )
        await providerB.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "beta",
                acceptedText: "BetaToken 独立更新",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        let bothRefreshed = await waitUntil(timeoutNanoseconds: 3_000_000_000) {
            let textA = (try? String(contentsOf: markdownA, encoding: .utf8)) ?? ""
            let textB = (try? String(contentsOf: markdownB, encoding: .utf8)) ?? ""
            return textA.contains("AlphaToken") && textB.contains("BetaToken")
        }
        XCTAssertTrue(bothRefreshed)
    }

    func testDeinitCancelsScheduledRefreshTask() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let rimeProvider = StaticRimeUserDBTextSnapshotProvider()

        do {
            let runtime = LexicalProfileRuntime(
                store: LexicalProfileStore(
                    jsonURL: directory.appendingPathComponent("profile.json"),
                    markdownURL: markdownURL
                ),
                rimeMaintenanceService: rimeProvider,
                acceptedLearningProvider: nil,
                diagnosticSink: NoopAIRecommendationDiagnosticSink(),
                refreshGate: LexicalProfileRefreshGate()
            )
            runtime.scheduleRefresh(
                reason: "commit",
                schemaID: "pinyin_simp",
                recentCommits: ["释放后不应写入"],
                selectionHistory: []
            )
        }

        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: markdownURL.path))
        let requestCount = await rimeProvider.requestCount
        XCTAssertEqual(requestCount, 0)
    }

    func testHigherPriorityLocatedSnapshotURLInvalidatesUserDBCache() async throws {
        let directory = temporaryDirectory()
        let lowURL = directory.appendingPathComponent("low.userdb.txt")
        let highURL = directory.appendingPathComponent("high.userdb.txt")
        try "低优词\tdi you ci\t5\n".write(to: lowURL, atomically: true, encoding: .utf8)
        try "高优词\tgao you ci\t5\n".write(to: highURL, atomically: true, encoding: .utf8)

        let provider = SwitchableLocatingRimeUserDBProvider(initialURL: lowURL)
        let store = LexicalProfileStore(
            jsonURL: directory.appendingPathComponent("lexical-profile.json"),
            markdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )
        let runtime = LexicalProfileRuntime(
            store: store,
            rimeMaintenanceService: provider,
            acceptedLearningProvider: nil,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )
        runtime.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: [], selectionHistory: [])
        let loadedFirst = await waitUntil { provider.requestCount == 1 }
        XCTAssertTrue(loadedFirst)

        provider.switchURL(to: highURL)
        runtime.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: [], selectionHistory: [])
        let loadedSecond = await waitUntil { provider.requestCount == 2 }
        XCTAssertTrue(loadedSecond)
    }

    func testRimeMaintenanceServiceThrottlesSyncForMissingAndStaleSnapshots() async throws {
        let directory = temporaryDirectory()
        let snapshotURL = directory.appendingPathComponent("pinyin_simp.userdb.txt")
        let clockLock = NSLock()
        nonisolated(unsafe) var currentTime = Date(timeIntervalSince1970: 10_000)
        let now: @Sendable () -> Date = {
            clockLock.withLock { currentTime }
        }
        let provider = MockSyncingRimeUserDBProvider(
            fileURL: snapshotURL,
            now: now
        )
        let service = RimeMaintenanceService(
            snapshotProvider: provider,
            syncInterval: 900,
            now: now
        )

        // 1. Missing snapshot triggers one sync and creates the snapshot file.
        let initial = try await service.userDBTextSnapshot(schemaID: "pinyin_simp")
        XCTAssertTrue(initial.content.contains("首次同步"))
        let syncCount1 = await provider.syncCallCount
        let readCount1 = await provider.readCallCount
        XCTAssertEqual(syncCount1, 1)
        XCTAssertEqual(readCount1, 0)

        // 2. Fresh snapshot (< 900s old) reads without syncing.
        clockLock.withLock { currentTime = currentTime.addingTimeInterval(300) }
        _ = try await service.userDBTextSnapshot(schemaID: "pinyin_simp")
        let syncCount2 = await provider.syncCallCount
        let readCount2 = await provider.readCallCount
        XCTAssertEqual(syncCount2, 1)
        XCTAssertEqual(readCount2, 1)

        // 3. Stale snapshot (>= 900s old) triggers sync again.
        clockLock.withLock { currentTime = currentTime.addingTimeInterval(700) }
        let synced = try await service.userDBTextSnapshot(schemaID: "pinyin_simp")
        XCTAssertTrue(synced.content.contains("同步2"))
        let syncCount3 = await provider.syncCallCount
        XCTAssertEqual(syncCount3, 2)

        // 4. Even if sync fails on a stale snapshot later, service falls back to existing snapshot and throttles retries.
        clockLock.withLock { currentTime = currentTime.addingTimeInterval(1_000) }
        await provider.setFailSync(true)
        let fallback = try await service.userDBTextSnapshot(schemaID: "pinyin_simp")
        XCTAssertTrue(fallback.content.contains("同步2"))
        let syncCount4 = await provider.syncCallCount
        XCTAssertEqual(syncCount4, 3)

        // Within 900s of failed sync attempt, repeat call stays throttled (no 4th sync).
        clockLock.withLock { currentTime = currentTime.addingTimeInterval(60) }
        _ = try await service.userDBTextSnapshot(schemaID: "pinyin_simp")
        let syncCount5 = await provider.syncCallCount
        XCTAssertEqual(syncCount5, 3)
    }

    func testLexicalProfileRuntimeBypassesCacheWhenMaintenanceServiceSchedulesStaleSync() async throws {
        let directory = temporaryDirectory()
        let snapshotURL = directory.appendingPathComponent("pinyin_simp.userdb.txt")
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let clockLock = NSLock()
        nonisolated(unsafe) var currentTime = Date(timeIntervalSince1970: 20_000)
        let now: @Sendable () -> Date = {
            clockLock.withLock { currentTime }
        }
        try Data("旧词条\tjiu ci tiao\t10\n".utf8).write(to: snapshotURL)
        try FileManager.default.setAttributes([.modificationDate: currentTime], ofItemAtPath: snapshotURL.path)

        let provider = MockSyncingRimeUserDBProvider(fileURL: snapshotURL, now: now)
        let service = RimeMaintenanceService(
            snapshotProvider: provider,
            syncInterval: 900,
            now: now
        )
        let store = LexicalProfileStore(
            jsonURL: directory.appendingPathComponent("lexical-profile.json"),
            markdownURL: markdownURL
        )
        let runtime = LexicalProfileRuntime(
            store: store,
            rimeMaintenanceService: service,
            acceptedLearningProvider: nil,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            refreshGate: LexicalProfileRefreshGate()
        )
        defer { runtime.cancelRefresh() }

        // First refresh: file is fresh -> reads without syncing and caches parse.
        runtime.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: ["一"], selectionHistory: [])
        let loadedFresh = await waitUntil {
            (try? String(contentsOf: markdownURL, encoding: .utf8).contains("旧词条")) == true
        }
        XCTAssertTrue(loadedFresh)
        let freshSyncCount = await provider.syncCallCount
        let freshReadCount = await provider.readCallCount
        XCTAssertEqual(freshSyncCount, 0)
        XCTAssertEqual(freshReadCount, 1)

        // Advance clock past 15 minutes without touching file on disk -> cache bypassed and sync runs.
        clockLock.withLock { currentTime = currentTime.addingTimeInterval(901) }
        runtime.scheduleRefresh(reason: "commit", schemaID: "pinyin_simp", recentCommits: ["二"], selectionHistory: [])
        let loadedSynced = await waitUntil {
            (try? String(contentsOf: markdownURL, encoding: .utf8).contains("首次同步")) == true
        }
        XCTAssertTrue(loadedSynced)
        let staleSyncCount = await provider.syncCallCount
        XCTAssertEqual(staleSyncCount, 1)
    }

    func testRimeMaintenanceServiceDefersSyncWhileInProcessSyncDisallowed() async throws {
        let directory = temporaryDirectory()
        let snapshotURL = directory.appendingPathComponent("pinyin_simp.userdb.txt")
        let clockLock = NSLock()
        nonisolated(unsafe) var currentTime = Date(timeIntervalSince1970: 30_000)
        nonisolated(unsafe) var allowSync = false
        let now: @Sendable () -> Date = {
            clockLock.withLock { currentTime }
        }
        try Data("旧词条\tjiu ci tiao\t10\n".utf8).write(to: snapshotURL)
        let staleDate = currentTime.addingTimeInterval(-1_800)
        try FileManager.default.setAttributes([.modificationDate: staleDate], ofItemAtPath: snapshotURL.path)

        let provider = MockSyncingRimeUserDBProvider(fileURL: snapshotURL, now: now)
        let service = RimeMaintenanceService(
            snapshotProvider: provider,
            syncInterval: 900,
            now: now,
            canAttemptInProcessSync: {
                clockLock.withLock { allowSync }
            }
        )

        let deferred = try await service.userDBTextSnapshot(schemaID: "pinyin_simp")
        XCTAssertTrue(deferred.content.contains("旧词条"))
        let deferredSyncCount = await provider.syncCallCount
        let deferredReadCount = await provider.readCallCount
        XCTAssertEqual(deferredSyncCount, 0)
        XCTAssertEqual(deferredReadCount, 1)

        // Flipping allowSync to true without advancing clock should immediately sync
        // because the deferred attempt did not consume the 900s throttle window.
        clockLock.withLock { allowSync = true }
        let synced = try await service.userDBTextSnapshot(schemaID: "pinyin_simp")
        XCTAssertTrue(synced.content.contains("首次同步"))
        let activeSyncCount = await provider.syncCallCount
        XCTAssertEqual(activeSyncCount, 1)
    }

    private func temporaryDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeLexicalProfileRuntimeTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }
}

private actor StaticRimeUserDBTextSnapshotProvider: RimeUserDBTextSnapshotProviding {
    private var count = 0

    func userDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        count += 1
        return RimeUserDBTextSnapshot(
            schemaID: schemaID,
            fileURL: URL(fileURLWithPath: "/tmp/\(schemaID).userdb.txt"),
            content: "长期高频\tchang qi gao pin\t5\n"
        )
    }

    var requestCount: Int {
        count
    }
}

private actor FileBackedRimeUserDBTextSnapshotProvider: RimeUserDBTextSnapshotProviding {
    private let fileURL: URL
    private var count = 0

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func userDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        count += 1
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let modifiedAt = attributes?[.modificationDate] as? Date
        let content = try String(contentsOf: fileURL, encoding: .utf8)
        return RimeUserDBTextSnapshot(
            schemaID: schemaID,
            fileURL: fileURL,
            modifiedAt: modifiedAt,
            content: content
        )
    }

    var requestCount: Int {
        count
    }
}

private final class SwitchableLocatingRimeUserDBProvider: RimeUserDBTextSnapshotProviding, RimeUserDBTextSnapshotLocating, @unchecked Sendable {
    private let lock = NSLock()
    private var currentURL: URL
    private var count = 0

    init(initialURL: URL) {
        currentURL = initialURL
    }

    func switchURL(to url: URL) {
        lock.lock()
        currentURL = url
        lock.unlock()
    }

    func locateUserDBTextSnapshot(schemaID _: String) -> RimeUserDBSnapshotLocation {
        lock.lock()
        defer { lock.unlock() }
        return .found(currentURL)
    }

    func userDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        let url = lock.withLock {
            count += 1
            return currentURL
        }
        let content = try String(contentsOf: url, encoding: .utf8)
        return RimeUserDBTextSnapshot(schemaID: schemaID, fileURL: url, content: content)
    }

    var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

private actor MockSyncingRimeUserDBProvider: RimeUserDBTextSnapshotProviding, RimeUserDBTextSnapshotLocating, RimeUserDBTextSnapshotSyncing {
    private let fileURL: URL
    private let now: @Sendable () -> Date
    private(set) var readCallCount = 0
    private(set) var syncCallCount = 0
    private var shouldFailSync = false

    init(fileURL: URL, now: @escaping @Sendable () -> Date) {
        self.fileURL = fileURL
        self.now = now
    }

    func setFailSync(_ fail: Bool) {
        shouldFailSync = fail
    }

    func locateUserDBTextSnapshot(schemaID _: String) async -> RimeUserDBSnapshotLocation {
        FileManager.default.fileExists(atPath: fileURL.path) ? .found(fileURL) : .notFound
    }

    func userDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        readCallCount += 1
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw RimeUserDBTextSnapshotProviderError.snapshotNotFound(schemaID: schemaID)
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let modifiedAt = attributes?[.modificationDate] as? Date
        let content = try String(contentsOf: fileURL, encoding: .utf8)
        return RimeUserDBTextSnapshot(
            schemaID: schemaID,
            fileURL: fileURL,
            modifiedAt: modifiedAt,
            content: content
        )
    }

    func syncedUserDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        syncCallCount += 1
        if shouldFailSync {
            throw RimeUserDBTextSnapshotProviderError.syncFailed
        }
        let label = syncCallCount == 1 ? "首次同步" : "同步\(syncCallCount)"
        let content = "\(label)\ttong bu\t20\n"
        try Data(content.utf8).write(to: fileURL, options: .atomic)
        let timestamp = now()
        try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: fileURL.path)
        return RimeUserDBTextSnapshot(
            schemaID: schemaID,
            fileURL: fileURL,
            modifiedAt: timestamp,
            content: content
        )
    }
}

private func waitUntil(
    timeoutNanoseconds: UInt64 = 2_000_000_000,
    predicate: () -> Bool
) async -> Bool {
    let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
    while DispatchTime.now().uptimeNanoseconds < deadline {
        if predicate() {
            return true
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    return predicate()
}

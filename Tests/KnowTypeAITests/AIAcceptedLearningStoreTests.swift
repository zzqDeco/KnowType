import Foundation
import XCTest
@testable import KnowTypeAI

final class AIAcceptedLearningStoreTests: XCTestCase {
    func testAppendSeparatesValidFinalRecordWithoutLineFeed() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let records = acceptedHistoryRecords(3)
        var original = try acceptedHistoryData(Array(records.prefix(2)))
        original.removeLast()
        XCTAssertEqual(original.last, 0x7D)
        try original.write(to: historyURL, options: .atomic)
        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 0
        )
        XCTAssertEqual(store.snapshot()?.acceptedCount, 2)

        await store.recordAcceptedAI(records[2])

        let appended = try Data(contentsOf: historyURL)
        XCTAssertEqual(Data(appended.prefix(original.count)), original)
        XCTAssertEqual(appended.dropFirst(original.count).first, 0x0A)
        let lines = appended.split(separator: 0x0A)
        XCTAssertEqual(lines.count, 3)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try lines.map { try decoder.decode(AIAcceptedLearningRecord.self, from: Data($0)) }
        XCTAssertEqual(decoded.map(\.textHash), records.map(\.textHash))
        let reloaded = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 0
        )
        XCTAssertEqual(reloaded.allRecords().map(\.textHash), records.map(\.textHash))
        XCTAssertEqual(reloaded.snapshot()?.acceptedCount, 3)
    }

    func testAppendSkipsTruncatedFinalRecordAndSelfHealsHistory() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let records = acceptedHistoryRecords(3)
        let firstRow = try acceptedHistoryData([records[0]])
        try firstRow.write(to: historyURL, options: .atomic)
        let diagnostics = RecordingDiagnosticSink()
        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: nil,
            mirrorURL: nil,
            diagnosticSink: diagnostics,
            summaryDelayNanoseconds: 0
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var truncatedRow = try encoder.encode(records[1])
        XCTAssertEqual(truncatedRow.removeLast(), 0x7D)
        var corrupted = firstRow
        corrupted.append(truncatedRow)
        try corrupted.write(to: historyURL, options: .atomic)

        // Append skips the truncated row, warns, and self-heals the history file.
        await store.recordAcceptedAI(records[2])

        XCTAssertEqual(store.allRecords().map(\.textHash), [records[0].textHash, records[2].textHash])
        XCTAssertTrue(diagnostics.events.contains { $0.reason == "accepted_learning_corrupted_rows:1" })
        let reloaded = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 0
        )
        XCTAssertEqual(reloaded.allRecords().map(\.textHash), [records[0].textHash, records[2].textHash])
        XCTAssertEqual(reloaded.snapshot()?.acceptedCount, 2)
    }

    func testAppendSkipsUndecodableHistoryRowsAndSelfHealsOnCompaction() async throws {
        for undecodableRow in try undecodableHistoryRows() {
            let directory = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
            let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
            let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
            let records = acceptedHistoryRecords(501)
            let validHistory = try acceptedHistoryData(Array(records.prefix(500)))
            var corrupted = validHistory
            corrupted.append(undecodableRow)
            corrupted.append(0x0A)
            try corrupted.write(to: historyURL, options: .atomic)

            let diagnostics = RecordingDiagnosticSink()
            let store = AIAcceptedLearningStore(
                historyURL: historyURL,
                summaryURL: summaryURL,
                mirrorURL: mirrorURL,
                diagnosticSink: diagnostics,
                summaryDelayNanoseconds: 0
            )
            // Read skips undecodable row without throwing or touching disk.
            XCTAssertEqual(store.snapshot()?.acceptedCount, 500)
            XCTAssertTrue(diagnostics.events.contains { $0.reason == "accepted_learning_corrupted_rows:1" })
            XCTAssertEqual(try Data(contentsOf: historyURL), corrupted)

            // Append compacts and rewrites only valid rows, self-healing the JSONL file.
            await store.recordAcceptedAI(records[500])
            let expectedHashes = records.suffix(500).map(\.textHash)
            XCTAssertEqual(store.allRecords().map(\.textHash), expectedHashes)
            XCTAssertEqual(store.snapshot()?.acceptedCount, 500)
            XCTAssertTrue(FileManager.default.fileExists(atPath: summaryURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: mirrorURL.path))
            let reloaded = AIAcceptedLearningStore(
                historyURL: historyURL,
                summaryURL: summaryURL,
                mirrorURL: mirrorURL,
                summaryDelayNanoseconds: 0
            )
            XCTAssertEqual(reloaded.allRecords().map(\.textHash), expectedHashes)
        }
    }

    func testLazyInitAndSnapshotBoundOversizedCorruptHistoryInMemoryWithoutLockingOrWriting() throws {
        for undecodableRow in try undecodableHistoryRows() {
            let directory = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
            let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
            let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
            let lockURL = directory.appendingPathComponent("accepted-ai-learning.lock")
            let records = acceptedHistoryRecords(501)
            var original = try acceptedHistoryData(records)
            original.append(undecodableRow)
            original.append(0x0A)
            try original.write(to: historyURL, options: .atomic)

            let diagnostics = RecordingDiagnosticSink()
            let store = AIAcceptedLearningStore(
                historyURL: historyURL,
                summaryURL: summaryURL,
                mirrorURL: mirrorURL,
                diagnosticSink: diagnostics,
                summaryDelayNanoseconds: 0
            )
            // Init must do zero I/O and zero lock creation.
            XCTAssertTrue(diagnostics.events.isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: lockURL.path))

            // Snapshot reads lock-free, skips corrupt row with warning, bounds to 500, and does not rewrite disk.
            XCTAssertEqual(store.snapshot()?.acceptedCount, 500)
            XCTAssertEqual(store.allRecords().map(\.textHash), records.suffix(500).map(\.textHash))
            XCTAssertTrue(diagnostics.events.contains { $0.reason == "accepted_learning_corrupted_rows:1" })
            XCTAssertEqual(try Data(contentsOf: historyURL), original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: lockURL.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: summaryURL.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: mirrorURL.path))
        }
    }

    func testMaintenanceRebuildSkipsUndecodableHistoryRowsSelfHealsAndReportsWarnings() throws {
        for recordCount in [1, 501] {
            for undecodableRow in try undecodableHistoryRows() {
                let directory = temporaryDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
                let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
                let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
                let records = acceptedHistoryRecords(recordCount)
                var corrupted = try acceptedHistoryData(records)
                corrupted.append(undecodableRow)
                corrupted.append(0x0A)
                try corrupted.write(to: historyURL, options: .atomic)

                let maintenance = AIAcceptedLearningMaintenance(
                    historyURL: historyURL,
                    summaryURL: summaryURL,
                    mirrorURL: mirrorURL,
                    feedbackHistoryURL: directory.appendingPathComponent("feedback.jsonl"),
                    feedbackSummaryURL: directory.appendingPathComponent("feedback-summary.json"),
                    feedbackMirrorURL: directory.appendingPathComponent("FEEDBACK.md"),
                    lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
                    lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
                )

                XCTAssertTrue(maintenance.status().warnings.contains("invalid_history_lines:1"))

                let rebuilt = try maintenance.rebuild()
                XCTAssertEqual(rebuilt.history.recordCount, min(500, recordCount))
                XCTAssertTrue(rebuilt.summary.isCurrentWithHistory)
                XCTAssertTrue(rebuilt.warnings.contains("skipped_invalid_history_lines:1"))
                XCTAssertTrue(FileManager.default.fileExists(atPath: summaryURL.path))
                XCTAssertTrue(FileManager.default.fileExists(atPath: mirrorURL.path))

                // File is now self-healed: subsequent status has zero invalid-line warnings.
                let afterStatus = maintenance.status()
                XCTAssertEqual(afterStatus.history.recordCount, min(500, recordCount))
                XCTAssertTrue(afterStatus.warnings.isEmpty)
            }
        }
    }

    func testExplicitClearRemovesUndecodableHistoryAndLegacyEvictedCommits() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let legacyEvictedURL = directory.appendingPathComponent("accepted-ai-learning.evicted-commits.json")
        var history = try acceptedHistoryData(acceptedHistoryRecords(1))
        history.append(try XCTUnwrap(undecodableHistoryRows().first))
        history.append(0x0A)
        try history.write(to: historyURL, options: .atomic)
        try Data("[]".utf8).write(to: legacyEvictedURL, options: .atomic)

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: directory.appendingPathComponent("accepted-ai-summary.json"),
            mirrorURL: directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md"),
            feedbackHistoryURL: directory.appendingPathComponent("feedback.jsonl"),
            feedbackSummaryURL: directory.appendingPathComponent("feedback-summary.json"),
            feedbackMirrorURL: directory.appendingPathComponent("FEEDBACK.md"),
            lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
            lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )
        XCTAssertThrowsError(try maintenance.clear(confirm: false))
        XCTAssertEqual(try Data(contentsOf: historyURL), history)
        XCTAssertEqual(try maintenance.clear(confirm: true).action, "cleared")
        XCTAssertFalse(FileManager.default.fileExists(atPath: historyURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyEvictedURL.path))
    }

    func testStoreWritesHistorySummaryAndMirror() async throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )

        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                acceptedAt: Date(timeIntervalSince1970: 1),
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                rawInput: "jsonschema",
                lockedPrefix: nil,
                acceptedText: "JSON Schema 可以继续推进这个方案",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        let records = store.allRecords()
        let summary = try XCTUnwrap(store.snapshot())
        let historyContent = try String(contentsOf: historyURL, encoding: .utf8)
        let mirror = try String(contentsOf: mirrorURL, encoding: .utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let savedSummary = try decoder.decode(AIAcceptedLanguageSummary.self, from: Data(contentsOf: summaryURL))

        XCTAssertEqual(records.count, 1)
        XCTAssertTrue(historyContent.contains("JSON Schema 可以继续推进这个方案"))
        XCTAssertEqual(summary.acceptedCount, 1)
        XCTAssertEqual(savedSummary.historyHash, summary.historyHash)
        XCTAssertTrue(summary.termProfile.contains { $0.text == "JSON" })
        XCTAssertTrue(summary.termProfile.contains { $0.text == "JSON Schema" })
        XCTAssertTrue(summary.recentAcceptedCommits.contains("JSON Schema 可以继续推进这个方案"))
        XCTAssertTrue(mirror.contains("Accepted count: 1"))
        XCTAssertTrue(mirror.contains("JSON Schema"))
    }

    func testSecretLikeRecordIsSkipped() async {
        let diagnosticSink = RecordingDiagnosticSink()
        let store = AIAcceptedLearningStore.inMemory(diagnosticSink: diagnosticSink)

        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "secret",
                acceptedText: "API_KEY=sk-1234567890abcdef1234567890",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        XCTAssertTrue(store.allRecords().isEmpty)
        XCTAssertNil(store.snapshot())
        XCTAssertTrue(diagnosticSink.events.contains { $0.stage == .acceptedLearningSkippedSecret })
    }

    func testStoreRebuildsStaleSummaryInMemoryWithoutWritingOnLoad() throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let first = AIAcceptedLearningRecord(
            acceptedAt: Date(timeIntervalSince1970: 1),
            schemaID: "pinyin_simp",
            rawInput: "json",
            acceptedText: "JSON Schema 可以继续推进",
            provider: "ai-test",
            contextVersion: "test",
            candidateSource: "ai:ai-test"
        )
        let second = AIAcceptedLearningRecord(
            acceptedAt: Date(timeIntervalSince1970: 2),
            schemaID: "pinyin_simp",
            rawInput: "api",
            acceptedText: "API 设计可以保持简洁",
            provider: "ai-test",
            contextVersion: "test",
            candidateSource: "ai:ai-test"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let historyLines = try [first, second]
            .map { try String(data: encoder.encode($0), encoding: .utf8) ?? "" }
            .joined(separator: "\n") + "\n"
        try historyLines.write(to: historyURL, atomically: true, encoding: .utf8)
        let staleSummary = AIAcceptedLanguageSummary(
            generatedAt: Date(timeIntervalSince1970: 3),
            historyHash: "stale",
            acceptedCount: 1,
            termProfile: first.extractedTerms,
            styleProfile: ToneProfile(),
            recentAcceptedCommits: [first.acceptedText],
            sourceSummary: ["accepted-ai-summary: terms=1 commits=1 history=stale"]
        )
        try encoder.encode(staleSummary).write(to: summaryURL, options: .atomic)

        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )
        let repairedSummary = try XCTUnwrap(store.snapshot())
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let savedSummary = try decoder.decode(AIAcceptedLanguageSummary.self, from: Data(contentsOf: summaryURL))

        XCTAssertEqual(repairedSummary.acceptedCount, 2)
        XCTAssertEqual(savedSummary.acceptedCount, 1)
        XCTAssertEqual(savedSummary.historyHash, "stale")
        XCTAssertNotEqual(repairedSummary.historyHash, "stale")
        XCTAssertFalse(FileManager.default.fileExists(atPath: mirrorURL.path))
    }

    func testStoreInitDoesNotCreateAcceptedLearningFilesWhenHistoryIsMissing() {
        let directory = temporaryDirectory().appendingPathComponent("missing-ai", isDirectory: true)
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let lockURL = directory.appendingPathComponent("accepted-ai-learning.lock")
        defer {
            try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
        }

        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )

        XCTAssertTrue(store.allRecords().isEmpty)
        XCTAssertNil(store.snapshot())
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockURL.path))
    }

    func testMaintenanceStatusRebuildAndClearStayScopedToAcceptedLearningFiles() async throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let lexicalJSONURL = directory.appendingPathComponent("lexical-profile.json")
        let lexicalMarkdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let record = AIAcceptedLearningRecord(
            acceptedAt: Date(timeIntervalSince1970: 1),
            schemaID: "pinyin_simp",
            rawInput: "json",
            acceptedText: "JSON Schema 可以继续推进",
            provider: "ai-test",
            contextVersion: "test",
            candidateSource: "ai:ai-test"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try String(data: encoder.encode(record), encoding: .utf8)?
            .appending("\n")
            .write(to: historyURL, atomically: true, encoding: .utf8)
        let staleSummary = AIAcceptedLanguageSummary(
            historyHash: "stale",
            acceptedCount: 0,
            termProfile: [],
            styleProfile: ToneProfile(),
            recentAcceptedCommits: [],
            sourceSummary: ["accepted-ai-summary: terms=0 commits=0 history=stale"]
        )
        try encoder.encode(staleSummary).write(to: summaryURL, options: .atomic)
        let envURL = directory.appendingPathComponent("ENV.md")
        try Data("## User Notes\n保留笔记\n".utf8).write(to: envURL)
        let existingLexicalProfile = PersistentLexicalProfile(
            generatedAt: Date(timeIntervalSince1970: 10),
            schemaID: "pinyin_simp",
            rimeSnapshotPath: nil,
            rimeSnapshotModifiedAt: nil,
            lexicalContext: LexicalContextSnapshot(
                terms: [
                    LexicalContextTerm(text: "工作流", score: 5, source: "rime-userdb"),
                    LexicalContextTerm(text: "JSON Schema", score: 3, source: "accepted-ai")
                ],
                recentCommits: ["工作流继续推进", "JSON Schema 可以继续推进"],
                toneProfile: ToneProfile(),
                sourceSummary: [
                    "rime-userdb: terms=1",
                    "accepted-ai-summary: terms=1 commits=1 history=old"
                ]
            )
        )
        try encoder.encode(existingLexicalProfile).write(to: lexicalJSONURL, options: .atomic)
        try Data(existingLexicalProfile.lexicalContext.markdown.utf8).write(to: lexicalMarkdownURL)

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            lexicalJSONURL: lexicalJSONURL,
            lexicalMarkdownURL: lexicalMarkdownURL
        )

        let stale = maintenance.status()
        XCTAssertEqual(stale.history.recordCount, 1)
        XCTAssertFalse(stale.summary.isCurrentWithHistory)
        XCTAssertTrue(stale.warnings.contains("summary_stale"))

        let rebuilt = try maintenance.rebuild()
        XCTAssertEqual(rebuilt.action, "rebuilt")
        XCTAssertTrue(rebuilt.summary.isCurrentWithHistory)
        XCTAssertEqual(rebuilt.summary.acceptedCount, 1)
        XCTAssertGreaterThan(rebuilt.summary.termCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mirrorURL.path))
        // rebuild() clears stale derived lexical profile caches so subsequent typing regenerates them cleanly.
        XCTAssertFalse(FileManager.default.fileExists(atPath: lexicalJSONURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lexicalMarkdownURL.path))
        XCTAssertFalse(rebuilt.lexicalProfile.jsonExists)
        XCTAssertFalse(rebuilt.lexicalProfile.markdownExists)
        XCTAssertTrue(FileManager.default.fileExists(atPath: envURL.path))

        XCTAssertThrowsError(try maintenance.clear(confirm: false)) { error in
            XCTAssertEqual(error as? AIAcceptedLearningMaintenance.Error, .clearRequiresConfirmation)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: historyURL.path))

        let cleared = try maintenance.clear(confirm: true)
        XCTAssertEqual(cleared.action, "cleared")
        XCTAssertFalse(FileManager.default.fileExists(atPath: historyURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: summaryURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mirrorURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: envURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lexicalJSONURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lexicalMarkdownURL.path))
        XCTAssertFalse(cleared.lexicalProfile.jsonExists)
        XCTAssertFalse(cleared.lexicalProfile.markdownExists)
        XCTAssertFalse(cleared.lexicalProfile.containsAcceptedAISummary)
    }

    func testMaintenanceClearPreventsRunningStoreFromRestoringOldRecords() async throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )
        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "json",
                acceptedText: "JSON Schema 可以继续推进",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )
        XCTAssertEqual(store.allRecords().count, 1)

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
            lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )
        try maintenance.clear(confirm: true)

        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "api",
                acceptedText: "API 设计可以保持简洁",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        let records = store.allRecords()
        let summary = try XCTUnwrap(store.snapshot())
        let historyContent = try String(contentsOf: historyURL, encoding: .utf8)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.acceptedText, "API 设计可以保持简洁")
        XCTAssertEqual(summary.acceptedCount, 1)
        XCTAssertTrue(historyContent.contains("API 设计可以保持简洁"))
        XCTAssertFalse(historyContent.contains("JSON Schema 可以继续推进"))
    }

    func testMaintenanceClearInvalidatesRunningStoreSnapshots() async throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )
        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "json",
                acceptedText: "JSON Schema 可以继续推进",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )
        XCTAssertNotNil(store.snapshot())
        XCTAssertNotNil(store.snapshot(schemaID: "pinyin_simp"))

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
            lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )
        try maintenance.clear(confirm: true)

        XCTAssertNil(store.snapshot())
        XCTAssertNil(store.snapshot(schemaID: "pinyin_simp"))
    }

    func testMaintenanceClearRemovesDerivedLexicalProfileCacheIncludingEvictedCommitsAndRetriesCleanly() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let lexicalDir = directory.appendingPathComponent("lexical", isDirectory: true)
        try FileManager.default.createDirectory(at: lexicalDir, withIntermediateDirectories: true)
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let lexicalJSONURL = lexicalDir.appendingPathComponent("lexical-profile.json")
        let lexicalMarkdownURL = lexicalDir.appendingPathComponent("LEXICAL_PROFILE.md")
        let acceptedRecord = AIAcceptedLearningRecord(
            schemaID: "pinyin_simp",
            rawInput: "json",
            acceptedText: "JSON Schema 可以继续推进",
            provider: "ai-test",
            contextVersion: "test",
            candidateSource: "ai:ai-test"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try String(data: encoder.encode(acceptedRecord), encoding: .utf8)?
            .appending("\n")
            .write(to: historyURL, atomically: true, encoding: .utf8)
        let context = LexicalContextSnapshot(
            terms: [
                LexicalContextTerm(text: "JSON", score: 1, source: "accepted-ai"),
                LexicalContextTerm(text: "长期高频", score: 0.9, source: "rime-userdb")
            ],
            recentCommits: [
                "OlderEvictedAICommit 已被淘汰的AI提交",
                "JSON Schema 可以继续推进",
                "普通提交保留"
            ],
            toneProfile: ToneProfile(codeSwitchingRatio: 0.5),
            sourceSummary: [
                "accepted-ai-summary: terms=1 commits=1 history=abc123",
                "rime-userdb: 1"
            ]
        )
        let profile = PersistentLexicalProfile(
            schemaID: "pinyin_simp",
            rimeSnapshotPath: "/tmp/pinyin_simp.userdb.txt",
            rimeSnapshotModifiedAt: Date(timeIntervalSince1970: 1),
            lexicalContext: context
        )
        try encoder.encode(profile).write(to: lexicalJSONURL, options: .atomic)
        try Data(context.markdown.utf8).write(to: lexicalMarkdownURL)

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            lexicalJSONURL: lexicalJSONURL,
            lexicalMarkdownURL: lexicalMarkdownURL
        )

        // Simulate a failed first clear where history is deleted but derived lexical cache cannot be removed yet.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lexicalDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lexicalDir.path)
        }
        XCTAssertThrowsError(try maintenance.clear(confirm: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: historyURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: lexicalJSONURL.path))

        // Retrying clear after permissions recover must still delete both derived lexical cache files
        // even though accepted-learning history is already absent (so neither retained nor evicted commits survive).
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lexicalDir.path)
        let cleared = try maintenance.clear(confirm: true)
        XCTAssertEqual(cleared.action, "cleared")
        XCTAssertFalse(FileManager.default.fileExists(atPath: lexicalJSONURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lexicalMarkdownURL.path))
        XCTAssertFalse(cleared.lexicalProfile.jsonExists)
        XCTAssertFalse(cleared.lexicalProfile.markdownExists)
        XCTAssertFalse(cleared.lexicalProfile.containsAcceptedAISummary)
    }

    func testMaintenanceClearRemovesDerivedMarkdownWhenCanonicalLexicalJSONIsMissing() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let lexicalMarkdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        try Data(
            """
            # LEXICAL_PROFILE.md

            ## Recent Terms
            - JSON [accepted-ai, 1.00]
            - 长期高频 [rime-userdb, 0.90]

            ## Sources
            - accepted-ai-summary: terms=1 commits=1 history=abc123
            - rime-userdb: 1
            """.utf8
        ).write(to: lexicalMarkdownURL)

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            lexicalJSONURL: directory.appendingPathComponent("missing-lexical-profile.json"),
            lexicalMarkdownURL: lexicalMarkdownURL
        )
        let status = try maintenance.clear(confirm: true)

        XCTAssertFalse(FileManager.default.fileExists(atPath: lexicalMarkdownURL.path))
        XCTAssertFalse(status.lexicalProfile.markdownExists)
        XCTAssertFalse(status.lexicalProfile.containsAcceptedAISummary)
    }

    func testMaintenanceStatusTreatsUnreadableSummaryAsStale() throws {
        let directory = temporaryDirectory()
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        try Data("{not-json".utf8).write(to: summaryURL)
        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: directory.appendingPathComponent("accepted-ai-learning.jsonl"),
            summaryURL: summaryURL,
            mirrorURL: directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md"),
            lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
            lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )

        let status = maintenance.status()
        XCTAssertTrue(status.summary.exists)
        XCTAssertFalse(status.summary.isCurrentWithHistory)
        XCTAssertTrue(status.warnings.contains("summary_unreadable"))
    }

    func testMaintenanceStatusJSONDoesNotExposeAcceptedTextOrRawInput() throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let record = AIAcceptedLearningRecord(
            schemaID: "pinyin_simp",
            rawInput: "secret raw should not appear",
            acceptedText: "JSON Schema 可以继续推进",
            provider: "ai-test",
            contextVersion: "test",
            candidateSource: "ai:ai-test"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try String(data: encoder.encode(record), encoding: .utf8)?
            .appending("\n")
            .write(to: historyURL, atomically: true, encoding: .utf8)

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
            lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )
        let status = maintenance.status()
        let statusJSON = try XCTUnwrap(String(data: JSONEncoder().encode(status), encoding: .utf8))

        XCTAssertFalse(statusJSON.contains("JSON Schema 可以继续推进"))
        XCTAssertFalse(statusJSON.contains("secret raw should not appear"))
        XCTAssertTrue(statusJSON.contains("\"recordCount\":1"))
    }

    func testLevelZeroAcceptedTextStaysInHistoryButOutOfInjectedSummary() async throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )

        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "url",
                acceptedText: "https://example.com/private/path",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        let historyContent = try String(contentsOf: historyURL, encoding: .utf8)
        let summary = try XCTUnwrap(store.snapshot())
        let lexical = LexicalContextBuilder().snapshot(
            acceptedAITerms: summary.termProfile,
            acceptedAIRecentCommits: summary.recentAcceptedCommits,
            acceptedAISourceSummary: summary.sourceSummary
        )

        XCTAssertEqual(store.allRecords().count, 1)
        XCTAssertTrue(historyContent.contains("example.com"))
        XCTAssertTrue(store.allRecords().first?.extractedTerms.isEmpty == true)
        XCTAssertEqual(summary.acceptedCount, 1)
        XCTAssertFalse(summary.recentAcceptedCommits.contains { $0.contains("example.com") })
        XCTAssertFalse(summary.termProfile.contains { $0.text.contains("example.com") })
        XCTAssertFalse(lexical?.markdown.contains("example.com") ?? false)
    }

    func testDeveloperSentencesWithTechnicalIdentifiersPathsOrCodeRetainExtractedTermsAndCommits() async throws {
        let store = AIAcceptedLearningStore.inMemory()
        let acceptedSentences = [
            "snake_case",
            "使用 camelCase 和 FastAPI 处理 JSON",
            "检查 /usr/local/bin 里的 Swift 配置",
            #"调用 console.log("x") 打印 KnowType 日志"#
        ]

        for (index, sentence) in acceptedSentences.enumerated() {
            await store.recordAcceptedAI(
                AIAcceptedLearningRecord(
                    acceptedAt: Date(timeIntervalSince1970: TimeInterval(index + 1)),
                    schemaID: "pinyin_simp",
                    rawInput: "dev\(index)",
                    acceptedText: sentence,
                    provider: "ai-test",
                    contextVersion: "test",
                    candidateSource: "ai:ai-test"
                )
            )
        }

        // Secrets must still be strictly skipped.
        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                acceptedAt: Date(timeIntervalSince1970: 10),
                schemaID: "pinyin_simp",
                rawInput: "sec",
                acceptedText: "password=mySecret123",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        let summary = try XCTUnwrap(store.snapshot())
        let extractedTermTexts = Set(summary.termProfile.map(\.text))

        XCTAssertEqual(summary.acceptedCount, acceptedSentences.count)
        XCTAssertTrue(extractedTermTexts.contains("snake_case"))
        XCTAssertTrue(extractedTermTexts.contains("camelCase"))
        XCTAssertTrue(extractedTermTexts.contains("FastAPI"))
        XCTAssertTrue(extractedTermTexts.contains("JSON"))
        XCTAssertTrue(extractedTermTexts.contains("Swift"))
        XCTAssertTrue(extractedTermTexts.contains("KnowType"))
        // Path segments from /usr/local/bin should not leak into extracted terms.
        XCTAssertFalse(extractedTermTexts.contains("usr"))
        XCTAssertFalse(extractedTermTexts.contains("local"))
        XCTAssertFalse(extractedTermTexts.contains("bin"))
        XCTAssertEqual(summary.recentAcceptedCommits, acceptedSentences)
    }

    func testSnapshotCanFilterAcceptedSummaryBySchema() async throws {
        let store = AIAcceptedLearningStore.inMemory()

        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "json",
                acceptedText: "JSON Schema 可以继续推进",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )
        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "double_pinyin",
                rawInput: "api",
                acceptedText: "API 设计可以保持简洁",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        let full = try XCTUnwrap(store.snapshot())
        let pinyin = try XCTUnwrap(store.snapshot(schemaID: "pinyin_simp"))
        let doublePinyin = try XCTUnwrap(store.snapshot(schemaID: "double_pinyin"))
        let provider: AIAcceptedLearningSnapshotProviding = store
        let pinyinViaProtocol = try XCTUnwrap(provider.snapshot(schemaID: "pinyin_simp"))

        XCTAssertEqual(full.acceptedCount, 2)
        XCTAssertEqual(pinyin.acceptedCount, 1)
        XCTAssertEqual(pinyinViaProtocol.acceptedCount, 1)
        XCTAssertTrue(pinyin.termProfile.contains { $0.text == "JSON" })
        XCTAssertTrue(pinyinViaProtocol.termProfile.contains { $0.text == "JSON" })
        XCTAssertFalse(pinyinViaProtocol.termProfile.contains { $0.text == "API" })
        XCTAssertFalse(pinyin.termProfile.contains { $0.text == "API" })
        XCTAssertEqual(doublePinyin.acceptedCount, 1)
        XCTAssertTrue(doublePinyin.termProfile.contains { $0.text == "API" })
    }

    func testSchemaSnapshotUsesCachedSummaryUntilBackgroundRefresh() async throws {
        let store = AIAcceptedLearningStore(
            historyURL: nil,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 2_000_000_000
        )

        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "json",
                acceptedText: "JSON Schema 可以继续推进",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        XCTAssertEqual(store.allRecords().count, 1)
        XCTAssertNil(store.snapshot(schemaID: "pinyin_simp"))
    }

    func testSummaryReadyObserverReceivesMetadataOnlyAfterRebuild() async throws {
        let recorder = SummaryReadyEventRecorder()
        let store = AIAcceptedLearningStore(
            historyURL: nil,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 0
        )
        store.addSummaryReadyObserver { event in
            recorder.record(event)
        }

        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "json",
                acceptedText: "JSON Schema 可以继续推进",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        let event = try XCTUnwrap(recorder.events.first)
        let summary = try XCTUnwrap(store.snapshot(schemaID: "pinyin_simp"))
        XCTAssertEqual(event.schemaID, "pinyin_simp")
        XCTAssertEqual(event.historyHash, summary.historyHash)
        XCTAssertEqual(event.acceptedCount, 1)
        XCTAssertEqual(event.termCount, summary.termProfile.count)
        XCTAssertEqual(event.recentCommitCount, summary.recentAcceptedCommits.count)
    }

    func testSummaryReadyObserverOnlyEmitsChangedSchemas() async throws {
        let recorder = SummaryReadyEventRecorder()
        let store = AIAcceptedLearningStore(
            historyURL: nil,
            summaryURL: nil,
            mirrorURL: nil,
            summaryDelayNanoseconds: 0
        )
        store.addSummaryReadyObserver { event in
            recorder.record(event)
        }

        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "json",
                acceptedText: "JSON Schema 可以继续推进",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )
        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "double_pinyin",
                rawInput: "api",
                acceptedText: "API 设计可以保持简洁",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        XCTAssertEqual(recorder.events.map(\.schemaID), ["pinyin_simp", "double_pinyin"])
    }

    func testMultilineRecentAcceptedCommitIsFlattenedForPromptMarkdown() async throws {
        let store = AIAcceptedLearningStore.inMemory()

        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "fangan",
                acceptedText: "第一行建议\n第二行继续",
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        let summary = try XCTUnwrap(store.snapshot())
        XCTAssertEqual(summary.recentAcceptedCommits, ["第一行建议 第二行继续"])
    }

    func testLexicalContextMergesAcceptedTechnicalTermsWithoutFullHistory() throws {
        let summary = AIAcceptedLanguageSummary(
            historyHash: "abc123",
            acceptedCount: 3,
            termProfile: [
                LexicalContextTerm(text: "JSON", score: 1, source: "accepted-ai"),
                LexicalContextTerm(text: "snake_case", score: 0.8, source: "accepted-ai")
            ],
            styleProfile: ToneProfile(codeSwitchingRatio: 0.5),
            recentAcceptedCommits: ["JSON Schema 可以继续推进这个方案"],
            sourceSummary: ["accepted-ai-summary: terms=2 commits=1 history=abc123"]
        )

        let snapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                recentCommits: [],
                selectionHistory: [],
                acceptedAITerms: summary.termProfile,
                acceptedAIRecentCommits: summary.recentAcceptedCommits,
                acceptedAISourceSummary: summary.sourceSummary,
                persistentTerms: [
                    LexicalContextTerm(text: "长期高频", score: 1, source: "rime-userdb")
                ]
            )
        )

        XCTAssertTrue(snapshot.terms.contains { $0.text == "JSON" && $0.source == "accepted-ai" })
        XCTAssertTrue(snapshot.terms.contains { $0.text == "snake_case" })
        XCTAssertTrue(snapshot.recentCommits.isEmpty)
        XCTAssertTrue(snapshot.sourceSummary.contains("accepted-ai-summary: terms=2 commits=1 history=abc123"))
        XCTAssertTrue(snapshot.sourceSummary.contains("rime-userdb: 1"))
    }

    func testLexicalContextDoesNotDoubleCountPersistedAcceptedSummary() throws {
        let snapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                acceptedAITerms: [
                    LexicalContextTerm(text: "JSON", score: 1, source: "accepted-ai")
                ],
                acceptedAIRecentCommits: ["JSON Schema 可以继续推进这个方案"],
                acceptedAISourceSummary: ["accepted-ai-summary: terms=1 commits=1 history=fresh"],
                persistentTerms: [
                    LexicalContextTerm(text: "JSON", score: 1, source: "accepted-ai"),
                    LexicalContextTerm(text: "长期高频", score: 1, source: "rime-userdb")
                ],
                persistentRecentCommits: [
                    "JSON Schema 可以继续推进这个方案",
                    "长期提交可以保留"
                ],
                persistentSourceSummary: [
                    "accepted-ai-summary: terms=1 commits=1 history=stale",
                    "rime-userdb-snapshot: abc"
                ]
            )
        )

        XCTAssertEqual(snapshot.terms.filter { $0.text == "JSON" }.count, 1)
        XCTAssertTrue(snapshot.recentCommits.isEmpty)
        XCTAssertFalse(snapshot.sourceSummary.contains("accepted-ai-summary: terms=1 commits=1 history=stale"))
        XCTAssertTrue(snapshot.sourceSummary.contains("accepted-ai-summary: terms=1 commits=1 history=fresh"))
        XCTAssertTrue(snapshot.sourceSummary.contains("rime-userdb-snapshot: abc"))
    }

    func testLexicalContextDoesNotDoubleCountCurrentRecentAcceptedCommit() throws {
        let snapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                recentCommits: [
                    "JSON Schema 可以继续推进这个方案",
                    "另外这个方向可以保留"
                ],
                acceptedAIRecentCommits: ["JSON Schema 可以继续推进这个方案"],
                acceptedAISourceSummary: ["accepted-ai-summary: terms=1 commits=1 history=fresh"]
            )
        )

        XCTAssertEqual(snapshot.recentCommits.filter { $0 == "JSON Schema 可以继续推进这个方案" }.count, 1)
        XCTAssertTrue(snapshot.recentCommits.contains("另外这个方向可以保留"))
        XCTAssertTrue(snapshot.sourceSummary.contains("recent-commits: 2"))
        XCTAssertTrue(snapshot.sourceSummary.contains("accepted-ai: terms=0 commits=1"))
    }

    func testAcceptedLearningPreservesU2028U2029U0085AcrossStoreAndMaintenance() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")

        let text = "包含\u{2028}行分隔\u{2029}段分隔\u{0085}控制符的正常中文记录"
        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )
        await store.recordAcceptedAI(
            AIAcceptedLearningRecord(
                schemaID: "pinyin_simp",
                rawInput: "baohan",
                acceptedText: text,
                provider: "ai-test",
                contextVersion: "test",
                candidateSource: "ai:ai-test"
            )
        )

        let reloaded = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )
        XCTAssertEqual(reloaded.allRecords().count, 1)
        XCTAssertEqual(reloaded.allRecords().first?.acceptedText, text)

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            feedbackHistoryURL: directory.appendingPathComponent("feedback.jsonl"),
            feedbackSummaryURL: directory.appendingPathComponent("feedback-summary.json"),
            feedbackMirrorURL: directory.appendingPathComponent("FEEDBACK.md"),
            lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
            lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )
        let status = maintenance.status()
        XCTAssertEqual(status.history.recordCount, 1)
        XCTAssertEqual(status.warnings, [])
        let rebuilt = try maintenance.rebuild()
        XCTAssertEqual(rebuilt.history.recordCount, 1)
        XCTAssertEqual(rebuilt.warnings, [])
    }

    func testMaintenanceStatusPrefersUnreadableOverMissingAndReadsInReadOnlyDirectory() throws {
        let directory = temporaryDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let feedbackHistoryURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let feedbackSummaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let feedbackMirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")
        let lockURL = directory.appendingPathComponent("accepted-ai-learning.lock")
        let feedbackLockURL = directory.appendingPathComponent("accepted-ai-feedback.lock")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try acceptedHistoryData(acceptedHistoryRecords(1)).write(to: historyURL, options: .atomic)
        try Data("{corrupt-summary".utf8).write(to: summaryURL)

        var feedbackLine = try encoder.encode(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test",
                contextVersion: "ctx",
                acceptedTextHash: "h1",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 3)],
                deletedTexts: ["太长了"],
                deletedVisibleCharacterCount: 3,
                deletedRatio: 0.5,
                strength: .medium,
                reason: "delete_idle"
            )
        )
        feedbackLine.append(0x0A)
        try feedbackLine.write(to: feedbackHistoryURL, options: .atomic)
        try Data("{corrupt-feedback".utf8).write(to: feedbackSummaryURL)

        FileManager.default.createFile(atPath: lockURL.path, contents: nil)
        FileManager.default.createFile(atPath: feedbackLockURL.path, contents: nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: lockURL.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: feedbackLockURL.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: lockURL.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: feedbackLockURL.path)
        }

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            feedbackHistoryURL: feedbackHistoryURL,
            feedbackSummaryURL: feedbackSummaryURL,
            feedbackMirrorURL: feedbackMirrorURL,
            lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
            lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )
        let status = maintenance.status()
        XCTAssertTrue(status.warnings.contains("summary_unreadable"))
        XCTAssertFalse(status.warnings.contains("summary_missing"))
        XCTAssertTrue(status.warnings.contains("feedback_summary_unreadable"))
        XCTAssertFalse(status.warnings.contains("feedback_summary_missing"))
    }

    func testMaintenanceRebuildPreservesFeedbackSummaryWhenFeedbackHistoryReadFails() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let feedbackHistoryURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let feedbackSummaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let feedbackMirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var line = try encoder.encode(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test",
                contextVersion: "ctx",
                acceptedTextHash: "h1",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 3)],
                deletedTexts: ["冗长词"],
                deletedVisibleCharacterCount: 3,
                deletedRatio: 0.5,
                strength: .strong,
                reason: "delete_idle"
            )
        )
        line.append(0x0A)
        try line.write(to: feedbackHistoryURL, options: .atomic)

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            feedbackHistoryURL: feedbackHistoryURL,
            feedbackSummaryURL: feedbackSummaryURL,
            feedbackMirrorURL: feedbackMirrorURL,
            lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
            lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )
        _ = try maintenance.rebuild()
        let savedSummary = try Data(contentsOf: feedbackSummaryURL)
        let savedMirror = try Data(contentsOf: feedbackMirrorURL)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: feedbackHistoryURL.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: feedbackHistoryURL.path)
        }

        XCTAssertThrowsError(try maintenance.rebuild())
        XCTAssertEqual(try Data(contentsOf: feedbackSummaryURL), savedSummary)
        XCTAssertEqual(try Data(contentsOf: feedbackMirrorURL), savedMirror)
    }

    func testMaintenanceStatusDetectsCRLFAcceptedSummaryAndClearRemovesStandaloneMarkdown() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let lexicalMarkdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let crlfMarkdown = "# KnowType Lexical Profile\r\n\r\n## Sources\r\n- accepted-ai-summary: terms=1 commits=1 history=abc123\r\n"
        try Data(crlfMarkdown.utf8).write(to: lexicalMarkdownURL)

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: directory.appendingPathComponent("accepted-ai-learning.jsonl"),
            summaryURL: directory.appendingPathComponent("accepted-ai-summary.json"),
            mirrorURL: directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md"),
            feedbackHistoryURL: directory.appendingPathComponent("feedback.jsonl"),
            feedbackSummaryURL: directory.appendingPathComponent("feedback-summary.json"),
            feedbackMirrorURL: directory.appendingPathComponent("FEEDBACK.md"),
            lexicalJSONURL: directory.appendingPathComponent("missing-lexical-profile.json"),
            lexicalMarkdownURL: lexicalMarkdownURL
        )

        XCTAssertTrue(maintenance.status().lexicalProfile.containsAcceptedAISummary)
        _ = try maintenance.clear(confirm: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lexicalMarkdownURL.path))
        XCTAssertFalse(maintenance.status().lexicalProfile.containsAcceptedAISummary)
    }

    func testStaleSyncFromDiskDoesNotOverwriteNewerAppendOrEmitRegressedEvent() throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let seeded = acceptedHistoryRecords(1)
        try acceptedHistoryData(seeded).write(to: historyURL, options: .atomic)

        let second = acceptedHistoryRecords(2)[1]
        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )
        let recorder = SummaryReadyEventRecorder()
        let observerID = store.addSummaryReadyObserver { recorder.record($0) }
        defer { store.removeSummaryReadyObserver(observerID) }

        let gate = NSLock()
        nonisolated(unsafe) var triggered = false
        store.setBeforeSyncCommitHookForTesting {
            gate.lock()
            let shouldRun = !triggered
            triggered = true
            gate.unlock()
            guard shouldRun else { return }
            store.setBeforeSyncCommitHookForTesting(nil)
            let semaphore = DispatchSemaphore(value: 0)
            Task {
                await store.recordAcceptedAI(second)
                semaphore.signal()
            }
            semaphore.wait()
        }

        let summary = try XCTUnwrap(store.snapshot())
        XCTAssertEqual(summary.acceptedCount, 2)
        XCTAssertEqual(store.allRecords().count, 2)
        XCTAssertEqual(recorder.events.last?.acceptedCount, 2)
        XCTAssertFalse(recorder.events.contains { $0.acceptedCount == 1 })
    }

    func testUnreadableParentDirectoryAndOversizedHistoryDoNotFailOpenAsEmpty() async throws {
        let directory = temporaryDirectory()
        let lockedDir = directory.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedDir.path)
        }
        let historyURL = lockedDir.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = lockedDir.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = lockedDir.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let diagnostics = RecordingDiagnosticSink()
        let store = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            diagnosticSink: diagnostics,
            summaryDelayNanoseconds: 0
        )
        await store.recordAcceptedAI(acceptedHistoryRecords(1)[0])
        XCTAssertEqual(store.allRecords().count, 1)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedDir.path)
        XCTAssertEqual(store.allRecords().count, 1)
        XCTAssertTrue(
            diagnostics.events.contains { ($0.reason ?? "").hasPrefix("accepted_learning_read_failed:") }
        )

        let oversizedDir = temporaryDirectory()
        let oversizedHistoryURL = oversizedDir.appendingPathComponent("accepted-ai-learning.jsonl")
        let oversizedData = Data(repeating: 0x20, count: maximumAcceptedStoreFileByteCount + 1)
        try oversizedData.write(to: oversizedHistoryURL, options: .atomic)
        let oversizedDiagnostics = RecordingDiagnosticSink()
        let oversizedStore = AIAcceptedLearningStore(
            historyURL: oversizedHistoryURL,
            summaryURL: oversizedDir.appendingPathComponent("summary.json"),
            mirrorURL: oversizedDir.appendingPathComponent("mirror.md"),
            diagnosticSink: oversizedDiagnostics,
            summaryDelayNanoseconds: 0
        )
        XCTAssertTrue(oversizedStore.allRecords().isEmpty)
        XCTAssertTrue(
            oversizedDiagnostics.events.contains { ($0.reason ?? "").hasPrefix("accepted_learning_read_failed:") }
        )
    }

    func testTermExtractorUsesWordSegmentationWithoutSlidingWindowNoise() {
        let extractor = AIAcceptedTermExtractor()

        let longSentenceTerms = Set(extractor.extractTerms(from: "我想测试一下输入法").map(\.text))
        XCTAssertTrue(longSentenceTerms.contains("测试"))
        XCTAssertTrue(longSentenceTerms.contains("输入法"))
        XCTAssertFalse(longSentenceTerms.contains("一下输"))
        XCTAssertFalse(longSentenceTerms.contains("下输"))
        XCTAssertFalse(longSentenceTerms.contains("入法"))
        XCTAssertFalse(longSentenceTerms.contains("想测试一"))

        let compoundTerms = Set(extractor.extractTerms(from: "具身智能").map(\.text))
        XCTAssertTrue(compoundTerms.contains("具身智能"))

        let affixTerms = Set(extractor.extractTerms(from: "不是重点").map(\.text))
        XCTAssertTrue(affixTerms.contains("重点"))
        XCTAssertFalse(affixTerms.contains("不是重点"))
    }

    func testNegativeFeedbackInvalidatesRejectedRecordAcrossStoreAndMaintenanceRebuild() async throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let feedbackHistoryURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let feedbackSummaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let feedbackMirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")

        let acceptedStore = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            feedbackHistoryURL: feedbackHistoryURL,
            summaryDelayNanoseconds: 0
        )
        let feedbackStore = AIAcceptedFeedbackStore(
            historyURL: feedbackHistoryURL,
            summaryURL: feedbackSummaryURL,
            mirrorURL: feedbackMirrorURL,
            summaryDelayNanoseconds: 0
        )

        let keptRecord = AIAcceptedLearningRecord(
            acceptID: UUID(),
            schemaID: "pinyin_simp",
            rawInput: "jushenzhineng",
            acceptedText: "具身智能",
            provider: "anthropic_messages",
            contextVersion: "ctx",
            candidateSource: "ai:anthropic_messages"
        )
        let rejectedAcceptID = UUID()
        let rejectedRecord = AIAcceptedLearningRecord(
            acceptID: rejectedAcceptID,
            schemaID: "pinyin_simp",
            rawInput: "yingchuixue",
            acceptedText: "樱桃雪",
            provider: "anthropic_messages",
            contextVersion: "ctx",
            candidateSource: "ai:anthropic_messages"
        )
        let legacySlidingWindowRecord = AIAcceptedLearningRecord(
            acceptID: UUID(),
            schemaID: "pinyin_simp",
            rawInput: "woxiangceshiyixiashurufa",
            acceptedText: "我想测试一下输入法",
            provider: "openai_chat",
            contextVersion: "ctx",
            candidateSource: "ai:openai_chat",
            extractedTerms: [
                LexicalContextTerm(text: "一下输", score: 0.64, source: "accepted-ai"),
                LexicalContextTerm(text: "下输", score: 0.64, source: "accepted-ai")
            ]
        )

        await acceptedStore.recordAcceptedAI(keptRecord)
        await acceptedStore.recordAcceptedAI(rejectedRecord)
        await acceptedStore.recordAcceptedAI(legacySlidingWindowRecord)

        XCTAssertTrue(acceptedStore.snapshot()?.termProfile.contains { $0.text == "樱桃雪" } == true)

        await feedbackStore.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: rejectedAcceptID,
                schemaID: "pinyin_simp",
                provider: "anthropic_messages",
                contextVersion: "ctx",
                acceptedTextHash: rejectedRecord.textHash,
                deletedRanges: [
                    AIAcceptedFeedbackTextRange(location: 9, length: 1),
                    AIAcceptedFeedbackTextRange(location: 8, length: 1)
                ],
                deletedTexts: ["雪", "桃"],
                deletedVisibleCharacterCount: 2,
                deletedRatio: 2.0 / 3.0,
                strength: .medium,
                reason: "delete_idle"
            )
        )

        let liveSummary = try XCTUnwrap(acceptedStore.snapshot())
        XCTAssertEqual(liveSummary.acceptedCount, 3)
        XCTAssertFalse(liveSummary.termProfile.contains { $0.text == "樱桃雪" })
        XCTAssertFalse(liveSummary.recentAcceptedCommits.contains("樱桃雪"))
        XCTAssertTrue(liveSummary.termProfile.contains { $0.text == "具身智能" })

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            feedbackHistoryURL: feedbackHistoryURL,
            feedbackSummaryURL: feedbackSummaryURL,
            feedbackMirrorURL: feedbackMirrorURL,
            lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
            lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )
        let status = try maintenance.rebuild()
        XCTAssertTrue(status.summary.isCurrentWithHistory)
        XCTAssertTrue(status.feedback.summary.isCurrentWithHistory)
        XCTAssertTrue(status.warnings.isEmpty, "unexpected warnings: \(status.warnings)")

        let rebuiltMirror = try String(contentsOf: mirrorURL, encoding: .utf8)
        XCTAssertFalse(rebuiltMirror.contains("樱桃雪"))
        XCTAssertFalse(rebuiltMirror.contains("- 一下输 ["))
        XCTAssertFalse(rebuiltMirror.contains("- 下输 ["))
        XCTAssertTrue(rebuiltMirror.contains("- 输入法 ["))
        XCTAssertTrue(rebuiltMirror.contains("- 具身智能 ["))
        let reloadedAfterRebuild = AIAcceptedLearningStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            feedbackHistoryURL: feedbackHistoryURL,
            summaryDelayNanoseconds: 0
        )
        let rebuiltTerms = Set((reloadedAfterRebuild.snapshot()?.termProfile ?? []).map(\.text))
        XCTAssertFalse(rebuiltTerms.contains("一下输"))
        XCTAssertFalse(rebuiltTerms.contains("下输"))
        XCTAssertFalse(rebuiltTerms.contains("樱桃雪"))
        XCTAssertTrue(rebuiltTerms.contains("输入法"))
        XCTAssertTrue(rebuiltTerms.contains("具身智能"))

        let rebuiltFeedbackMirror = try String(contentsOf: feedbackMirrorURL, encoding: .utf8)
        XCTAssertTrue(rebuiltFeedbackMirror.contains("- 桃雪"))
        XCTAssertFalse(rebuiltFeedbackMirror.contains("\n- 桃\n"))
        XCTAssertFalse(rebuiltFeedbackMirror.contains("\n- 雪\n"))
    }

    private func temporaryDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeAIAcceptedLearningTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }
}

private func acceptedHistoryRecords(_ count: Int) -> [AIAcceptedLearningRecord] {
    (1...count).map { index in
        AIAcceptedLearningRecord(
            acceptedAt: Date(timeIntervalSince1970: TimeInterval(index)),
            schemaID: "pinyin_simp",
            acceptedText: "HistoryRecord\(index)",
            provider: "ai-test",
            contextVersion: "test",
            candidateSource: "ai:ai-test",
            extractedTerms: []
        )
    }
}

private func acceptedHistoryData(_ records: [AIAcceptedLearningRecord]) throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return try records.reduce(into: Data()) { data, record in
        data.append(try encoder.encode(record))
        data.append(0x0A)
    }
}

private func undecodableHistoryRows() throws -> [Data] {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    var incompatible = try XCTUnwrap(
        JSONSerialization.jsonObject(with: encoder.encode(acceptedHistoryRecords(1)[0])) as? [String: Any]
    )
    incompatible["schemaVersion"] = 2
    incompatible["acceptedText"] = ["text": "Forward-compatible storage required"]
    return [
        try JSONSerialization.data(withJSONObject: incompatible, options: [.sortedKeys]),
        Data(#"{"acceptedText":}"#.utf8)
    ]
}

private final class RecordingDiagnosticSink: AIRecommendationDiagnosticSink, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedEvents: [AIRecommendationDiagnosticEvent] = []

    func record(_ event: AIRecommendationDiagnosticEvent) {
        lock.lock()
        recordedEvents.append(event)
        lock.unlock()
    }

    var events: [AIRecommendationDiagnosticEvent] {
        lock.lock()
        let events = recordedEvents
        lock.unlock()
        return events
    }
}

private final class SummaryReadyEventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedEvents: [AIAcceptedLearningSummaryReadyEvent] = []

    func record(_ event: AIAcceptedLearningSummaryReadyEvent) {
        lock.lock()
        recordedEvents.append(event)
        lock.unlock()
    }

    var events: [AIAcceptedLearningSummaryReadyEvent] {
        lock.lock()
        let events = recordedEvents
        lock.unlock()
        return events
    }
}

import Foundation
import KnowTypeCore
import KnowTypeProviders
import XCTest
@testable import KnowTypeAI

final class AIAcceptedFeedbackStoreTests: XCTestCase {
    func testRecordAcceptedFeedbackBuildsSummaryAndSnapshot() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let acceptID = UUID()
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: acceptID,
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "abc",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 10, length: 6)],
                deletedTexts: ["这个表达太长"],
                deletedVisibleCharacterCount: 6,
                deletedRatio: 0.6,
                strength: .strong,
                reason: "delete_idle"
            )
        )

        let records = store.allRecords()
        XCTAssertEqual(records.count, 1)
        let snapshot = store.snapshot(schemaID: "pinyin_simp")
        XCTAssertEqual(snapshot?.summary.feedbackCount, 1)
        XCTAssertEqual(snapshot?.summary.strongCount, 1)
        XCTAssertEqual(snapshot?.markdown.contains("AI Feedback"), true)
        XCTAssertEqual(snapshot?.markdown.contains("accepted-ai-feedback-summary:"), true)
    }

    func testContextMarkdownIncludesReplacementPatterns() {
        let summary = AIAcceptedFeedbackSummary(
            generatedAt: Date(timeIntervalSince1970: 0),
            historyHash: "hash",
            feedbackCount: 1,
            strongCount: 1,
            avoidTerms: ["冗长表达"],
            styleAdjustments: ["Prefer shorter AI continuations when context is ambiguous."],
            replacementPatterns: ["冗长表达 -> 简洁说法"],
            sourceSummary: ["accepted-ai-feedback-summary: records=1 strong=1 history=hash"]
        )

        let markdown = AIAcceptedFeedbackStore.renderContextMarkdown(summary)

        XCTAssertTrue(markdown.contains("## Replacement Patterns"))
        XCTAssertTrue(markdown.contains("冗长表达 -> 简洁说法"))
    }

    func testReplacementPatternsReconstructMultiBackspaceDeletion() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "abc",
                deletedRanges: [
                    AIAcceptedFeedbackTextRange(location: 12, length: 1),
                    AIAcceptedFeedbackTextRange(location: 11, length: 1),
                    AIAcceptedFeedbackTextRange(location: 10, length: 1)
                ],
                deletedTexts: ["c", "b", "a"],
                deletedVisibleCharacterCount: 3,
                deletedRatio: 0.5,
                strength: .medium,
                replacementText: "xyz",
                reason: "replacement_commit"
            )
        )

        XCTAssertEqual(store.snapshot()?.summary.replacementPatterns, ["abc -> xyz"])
    }

    func testReplacementPatternsSkipNonContiguousDeletedText() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "abc",
                deletedRanges: [
                    AIAcceptedFeedbackTextRange(location: 10, length: 1),
                    AIAcceptedFeedbackTextRange(location: 12, length: 1)
                ],
                deletedTexts: ["a", "c"],
                deletedVisibleCharacterCount: 2,
                deletedRatio: 0.5,
                strength: .medium,
                replacementText: "xyz",
                reason: "replacement_commit"
            )
        )

        XCTAssertEqual(store.snapshot()?.summary.replacementPatterns, [])
    }

    func testReplacementPatternsSkipProtectedSummaryTextButKeepHistory() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "abc",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 10, length: 17)],
                deletedTexts: ["alice@example.com"],
                deletedVisibleCharacterCount: 17,
                deletedRatio: 0.5,
                strength: .medium,
                replacementText: "/Users/example/project",
                reason: "replacement_commit"
            )
        )

        XCTAssertEqual(store.allRecords().count, 1)
        XCTAssertEqual(store.snapshot()?.summary.replacementPatterns, [])
        XCTAssertFalse(store.snapshot()?.markdown.contains("alice@example.com") ?? true)
        XCTAssertFalse(store.snapshot()?.markdown.contains("/Users/example/project") ?? true)
    }

    func testReplacementPatternsKeepOrdinaryLanguageSummaryText() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "abc",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 10, length: 4)],
                deletedTexts: ["冗长表达"],
                deletedVisibleCharacterCount: 4,
                deletedRatio: 0.5,
                strength: .medium,
                replacementText: "简洁说法",
                reason: "replacement_commit"
            )
        )

        XCTAssertEqual(store.snapshot()?.summary.replacementPatterns, ["冗长表达 -> 简洁说法"])
    }

    func testHistoryHashIncludesSummaryDrivingTextFields() {
        let acceptID = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!
        let base = AIAcceptedFeedbackRecord(
            acceptID: acceptID,
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "abc",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 10, length: 4)],
            deletedTexts: ["冗长表达"],
            deletedVisibleCharacterCount: 4,
            deletedRatio: 0.5,
            strength: .medium,
            replacementText: "简洁说法",
            reason: "replacement_commit"
        )
        let changedDeletedText = AIAcceptedFeedbackRecord(
            acceptID: acceptID,
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "abc",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 10, length: 4)],
            deletedTexts: ["别的表达"],
            deletedVisibleCharacterCount: 4,
            deletedRatio: 0.5,
            strength: .medium,
            replacementText: "简洁说法",
            reason: "replacement_commit"
        )
        let changedReplacementText = AIAcceptedFeedbackRecord(
            acceptID: acceptID,
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "abc",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 10, length: 4)],
            deletedTexts: ["冗长表达"],
            deletedVisibleCharacterCount: 4,
            deletedRatio: 0.5,
            strength: .medium,
            replacementText: "另一种说法",
            reason: "replacement_commit"
        )

        XCTAssertNotEqual(
            AIAcceptedFeedbackStore.historyHash([base]),
            AIAcceptedFeedbackStore.historyHash([changedDeletedText])
        )
        XCTAssertNotEqual(
            AIAcceptedFeedbackStore.historyHash([base]),
            AIAcceptedFeedbackStore.historyHash([changedReplacementText])
        )
    }

    func testSecretLikeFeedbackIsSkipped() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "abc",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 20)],
                deletedTexts: ["API_KEY=sk-testsecret"],
                deletedVisibleCharacterCount: 20,
                deletedRatio: 1,
                strength: .strong,
                reason: "delete_idle"
            )
        )

        XCTAssertTrue(store.allRecords().isEmpty)
        XCTAssertNil(store.snapshot())
    }

    func testStartupBuildsMissingFeedbackSummaryInMemoryWithoutWritingOnDisk() throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")
        let record = AIAcceptedFeedbackRecord(
            acceptID: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "abc",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 2, length: 8)],
            deletedTexts: ["冗长表达"],
            deletedVisibleCharacterCount: 4,
            deletedRatio: 0.5,
            strength: .medium,
            reason: "delete_idle"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var line = try encoder.encode(record)
        line.append(0x0A)
        try line.write(to: historyURL, options: .atomic)

        let store = AIAcceptedFeedbackStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL
        )

        XCTAssertEqual(store.snapshot()?.summary.feedbackCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: summaryURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mirrorURL.path))
    }

    func testStoreInitDoesNotCreateFeedbackFilesWhenHistoryIsMissing() {
        let directory = temporaryDirectory().appendingPathComponent("missing-feedback", isDirectory: true)
        let historyURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")
        let lockURL = directory.appendingPathComponent("accepted-ai-feedback.lock")
        defer {
            try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
        }

        let store = AIAcceptedFeedbackStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL
        )

        XCTAssertTrue(store.allRecords().isEmpty)
        XCTAssertNil(store.snapshot())
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockURL.path))
    }

    func testRunningStoreDropsFeedbackAfterExternalClear() async throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let feedbackHistoryURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let feedbackSummaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let feedbackMirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")
        let lexicalJSONURL = directory.appendingPathComponent("lexical-profile.json")
        let lexicalMarkdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = AIAcceptedFeedbackStore(
            historyURL: feedbackHistoryURL,
            summaryURL: feedbackSummaryURL,
            mirrorURL: feedbackMirrorURL,
            summaryDelayNanoseconds: 0
        )
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "old",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 2, length: 8)],
                deletedTexts: ["旧表达"],
                deletedVisibleCharacterCount: 3,
                deletedRatio: 0.5,
                strength: .medium,
                reason: "delete_idle"
            )
        )
        XCTAssertEqual(store.allRecords().count, 1)
        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            feedbackHistoryURL: feedbackHistoryURL,
            feedbackSummaryURL: feedbackSummaryURL,
            feedbackMirrorURL: feedbackMirrorURL,
            lexicalJSONURL: lexicalJSONURL,
            lexicalMarkdownURL: lexicalMarkdownURL
        )

        _ = try maintenance.clear(confirm: true)

        XCTAssertTrue(store.allRecords().isEmpty)
        XCTAssertNil(store.snapshot())
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!,
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "new",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 2, length: 8)],
                deletedTexts: ["新表达"],
                deletedVisibleCharacterCount: 3,
                deletedRatio: 0.5,
                strength: .medium,
                reason: "delete_idle"
            )
        )
        XCTAssertEqual(store.allRecords().map(\.acceptedTextHash), ["new"])
    }

    func testMaintenanceRebuildAndClearCoverFeedbackFiles() throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-learning.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md")
        let feedbackHistoryURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let feedbackSummaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let feedbackMirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")
        let lexicalJSONURL = directory.appendingPathComponent("lexical-profile.json")
        let lexicalMarkdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")

        let record = AIAcceptedFeedbackRecord(
            acceptID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "abc",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 2, length: 8)],
            deletedTexts: ["冗长表达"],
            deletedVisibleCharacterCount: 4,
            deletedRatio: 0.5,
            strength: .medium,
            reason: "delete_idle"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var line = try encoder.encode(record)
        line.append(0x0A)
        try line.write(to: feedbackHistoryURL, options: .atomic)

        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            feedbackHistoryURL: feedbackHistoryURL,
            feedbackSummaryURL: feedbackSummaryURL,
            feedbackMirrorURL: feedbackMirrorURL,
            lexicalJSONURL: lexicalJSONURL,
            lexicalMarkdownURL: lexicalMarkdownURL
        )

        let rebuilt = try maintenance.rebuild()
        XCTAssertEqual(rebuilt.feedback.history.recordCount, 1)
        XCTAssertEqual(rebuilt.feedback.summary.feedbackCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: feedbackSummaryURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: feedbackMirrorURL.path))

        let cleared = try maintenance.clear(confirm: true)
        XCTAssertEqual(cleared.feedback.history.recordCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: feedbackHistoryURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: feedbackSummaryURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: feedbackMirrorURL.path))
    }

    func testFeedbackStoreSlidingWindowCapsRecordsAndCompactsOnDisk() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")
        let store = AIAcceptedFeedbackStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0,
            maxRecordCount: 3
        )

        for index in 1...5 {
            await store.recordAcceptedFeedback(
                AIAcceptedFeedbackRecord(
                    acceptID: UUID(),
                    schemaID: "pinyin_simp",
                    provider: "test-provider",
                    contextVersion: "ctx",
                    acceptedTextHash: "hash-\(index)",
                    deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 4)],
                    deletedTexts: ["删除词\(index)"],
                    deletedVisibleCharacterCount: 4,
                    deletedRatio: 0.5,
                    strength: .strong,
                    reason: "delete_idle"
                )
            )
        }

        XCTAssertEqual(store.allRecords().map(\.acceptedTextHash), ["hash-3", "hash-4", "hash-5"])
        let diskLines = splitJSONLLines(in: try Data(contentsOf: historyURL))
        XCTAssertEqual(diskLines.count, 3)
        let reloaded = AIAcceptedFeedbackStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0,
            maxRecordCount: 3
        )
        XCTAssertEqual(reloaded.allRecords().map(\.acceptedTextHash), ["hash-3", "hash-4", "hash-5"])
    }

    func testFeedbackStoreReloadsCrossProcessAppendsPreservesUnicodeSeparatorsAndHandlesMissingTrailingNewline() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")

        let first = AIAcceptedFeedbackRecord(
            acceptID: UUID(),
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "first",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 8)],
            deletedTexts: ["保留\u{2028}分隔\u{2029}符\u{0085}"],
            deletedVisibleCharacterCount: 8,
            deletedRatio: 0.5,
            strength: .medium,
            reason: "delete_idle"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // Write without trailing 0x0A.
        try encoder.encode(first).write(to: historyURL, options: .atomic)

        let storeA = AIAcceptedFeedbackStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )
        let storeB = AIAcceptedFeedbackStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )
        XCTAssertEqual(storeA.allRecords().first?.deletedTexts, ["保留\u{2028}分隔\u{2029}符\u{0085}"])

        await storeA.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "second",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 4)],
                deletedTexts: ["第二条"],
                deletedVisibleCharacterCount: 3,
                deletedRatio: 0.5,
                strength: .medium,
                reason: "delete_idle"
            )
        )
        // StoreB had stale in-memory state; appending must reload disk history and preserve both first & second.
        await storeB.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "third",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 4)],
                deletedTexts: ["第三条"],
                deletedVisibleCharacterCount: 3,
                deletedRatio: 0.5,
                strength: .medium,
                reason: "delete_idle"
            )
        )

        XCTAssertEqual(storeB.allRecords().map(\.acceptedTextHash), ["first", "second", "third"])
        XCTAssertEqual(storeB.snapshot()?.summary.feedbackCount, 3)
    }

    func testFeedbackSummaryReplacementPatternsKeepsLatestEightUniqueInChronologicalOrder() async {
        let store = AIAcceptedFeedbackStore.inMemory()
        let pairs: [(String, String)] = [
            ("旧词一", "新词一"),
            ("旧词二", "新词二"),
            ("旧词一", "新词一"), // repeated earlier pattern -> refreshed to newer recency
            ("旧词三", "新词三"),
            ("旧词四", "新词四"),
            ("旧词五", "新词五"),
            ("旧词六", "新词六"),
            ("旧词七", "新词七"),
            ("旧词八", "新词八"),
            ("旧词九", "新词九")
        ]
        for (deleted, replacement) in pairs {
            await store.recordAcceptedFeedback(
                AIAcceptedFeedbackRecord(
                    acceptID: UUID(),
                    schemaID: "pinyin_simp",
                    provider: "test-provider",
                    contextVersion: "ctx",
                    acceptedTextHash: UUID().uuidString,
                    deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: deleted.count)],
                    deletedTexts: [deleted],
                    deletedVisibleCharacterCount: deleted.count,
                    deletedRatio: 0.5,
                    strength: .medium,
                    replacementText: replacement,
                    reason: "replacement_commit"
                )
            )
        }

        XCTAssertEqual(
            store.snapshot()?.summary.replacementPatterns,
            [
                "旧词一 -> 新词一",
                "旧词三 -> 新词三",
                "旧词四 -> 新词四",
                "旧词五 -> 新词五",
                "旧词六 -> 新词六",
                "旧词七 -> 新词七",
                "旧词八 -> 新词八",
                "旧词九 -> 新词九"
            ]
        )
    }

    func testFeedbackRenderContextMarkdownStaysWithinUTF8ByteBudgetForMultibyteText() throws {
        let summary = AIAcceptedFeedbackSummary(
            generatedAt: Date(timeIntervalSince1970: 0),
            historyHash: "hash",
            feedbackCount: 50,
            strongCount: 30,
            avoidTerms: (0..<24).map { "多字节避免词👨‍👩‍👧‍👦\($0)" + String(repeating: "冗", count: 40) },
            styleAdjustments: (0..<8).map { "风格调整建议\($0)：" + String(repeating: "简洁", count: 60) },
            replacementPatterns: (0..<8).map {
                "旧表达\($0)" + String(repeating: "长", count: 40) + " -> 新表达\($0)" + String(repeating: "短", count: 40)
            },
            sourceSummary: (0..<10).map { "accepted-ai-feedback-summary-\($0): " + String(repeating: "字", count: 50) }
        )

        let markdown = AIAcceptedFeedbackStore.renderContextMarkdown(summary)
        XCTAssertLessThanOrEqual(Data(markdown.utf8).count, AIRequestBudget.feedback)
        XCTAssertTrue(markdown.hasSuffix("\n"))
        XCTAssertNoThrow(
            try ProviderRequestBudget.validate(
                LLMRequest(
                    task: .continuation,
                    lockedPrefix: "测试前缀",
                    rawInput: "jixu",
                    locale: .mixed,
                    contextDocuments: ["AI_FEEDBACK.md": markdown]
                )
            )
        )
    }

    func testFeedbackStoreSkipsCorruptJSONLRowsWithWarningAndSelfHealsOnAppendAndRebuild() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let historyURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")
        let lockURL = directory.appendingPathComponent("accepted-ai-feedback.lock")

        let validRecord = AIAcceptedFeedbackRecord(
            acceptID: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!,
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "valid-hash",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 4)],
            deletedTexts: ["冗长词条"],
            deletedVisibleCharacterCount: 4,
            deletedRatio: 0.5,
            strength: .strong,
            reason: "delete_idle"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var payload = try encoder.encode(validRecord)
        payload.append(0x0A)
        payload.append(Data("{corrupt-feedback-row\n".utf8))
        try payload.write(to: historyURL, options: .atomic)

        let diagnostics = FeedbackDiagnosticRecorder()
        let store = AIAcceptedFeedbackStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            diagnosticSink: diagnostics,
            summaryDelayNanoseconds: 0
        )

        // Lazy init + lock-free snapshot skips corrupt row with diagnostic warning.
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockURL.path))
        XCTAssertEqual(store.snapshot()?.summary.feedbackCount, 1)
        XCTAssertEqual(store.allRecords().map(\.acceptedTextHash), ["valid-hash"])
        XCTAssertTrue(diagnostics.reasons.contains("accepted_feedback_corrupted_rows:1"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockURL.path))

        // Maintenance rebuild skips corrupt row, self-heals file, and reports warning.
        let maintenance = AIAcceptedLearningMaintenance(
            historyURL: directory.appendingPathComponent("accepted-ai-learning.jsonl"),
            summaryURL: directory.appendingPathComponent("accepted-ai-summary.json"),
            mirrorURL: directory.appendingPathComponent("ACCEPTED_AI_LEARNING.md"),
            feedbackHistoryURL: historyURL,
            feedbackSummaryURL: summaryURL,
            feedbackMirrorURL: mirrorURL,
            lexicalJSONURL: directory.appendingPathComponent("lexical-profile.json"),
            lexicalMarkdownURL: directory.appendingPathComponent("LEXICAL_PROFILE.md")
        )
        XCTAssertTrue(maintenance.status().warnings.contains("invalid_feedback_history_lines:1"))
        let rebuilt = try maintenance.rebuild()
        XCTAssertEqual(rebuilt.feedback.history.recordCount, 1)
        XCTAssertTrue(rebuilt.warnings.contains("skipped_invalid_feedback_history_lines:1"))
        XCTAssertTrue(maintenance.status().warnings.isEmpty)
    }

    func testStaleSyncFromDiskDoesNotOverwriteNewerFeedbackAppend() throws {
        let directory = temporaryDirectory()
        let historyURL = directory.appendingPathComponent("accepted-ai-feedback.jsonl")
        let summaryURL = directory.appendingPathComponent("accepted-ai-feedback-summary.json")
        let mirrorURL = directory.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md")
        let first = AIAcceptedFeedbackRecord(
            acceptID: UUID(),
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "h1",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 2)],
            deletedTexts: ["旧词"],
            deletedVisibleCharacterCount: 2,
            deletedRatio: 0.5,
            strength: .medium,
            reason: "delete_idle"
        )
        let second = AIAcceptedFeedbackRecord(
            acceptID: UUID(),
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "h2",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 2)],
            deletedTexts: ["新词"],
            deletedVisibleCharacterCount: 2,
            deletedRatio: 0.5,
            strength: .strong,
            reason: "delete_idle"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var seed = try encoder.encode(first)
        seed.append(0x0A)
        try seed.write(to: historyURL, options: .atomic)

        let store = AIAcceptedFeedbackStore(
            historyURL: historyURL,
            summaryURL: summaryURL,
            mirrorURL: mirrorURL,
            summaryDelayNanoseconds: 0
        )
        let fired = NSLock()
        nonisolated(unsafe) var didFire = false
        store.setBeforeSyncCommitHookForTesting {
            fired.lock()
            let shouldRun = !didFire
            didFire = true
            fired.unlock()
            guard shouldRun else { return }
            store.setBeforeSyncCommitHookForTesting(nil)
            let semaphore = DispatchSemaphore(value: 0)
            Task {
                await store.recordAcceptedFeedback(second)
                semaphore.signal()
            }
            semaphore.wait()
        }

        let snapshot = try XCTUnwrap(store.snapshot())
        XCTAssertEqual(snapshot.summary.feedbackCount, 2)
        XCTAssertEqual(store.allRecords().count, 2)
    }

    func testSnapshotCachesRenderedMarkdownAcrossRepeatedCalls() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "h1",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 4)],
                deletedTexts: ["冗长表达"],
                deletedVisibleCharacterCount: 4,
                deletedRatio: 0.5,
                strength: .strong,
                reason: "delete_idle"
            )
        )

        let first = try XCTUnwrap(store.snapshot())
        for _ in 0..<4 {
            XCTAssertEqual(store.snapshot(), first)
        }
        XCTAssertEqual(store.snapshotRenderCountForTesting, 1)

        let schemaFirst = try XCTUnwrap(store.snapshot(schemaID: "pinyin_simp"))
        for _ in 0..<4 {
            XCTAssertEqual(store.snapshot(schemaID: "pinyin_simp"), schemaFirst)
        }
        XCTAssertEqual(store.snapshotRenderCountForTesting, 2)

        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "test-provider",
                contextVersion: "ctx",
                acceptedTextHash: "h2",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 4)],
                deletedTexts: ["重复表达"],
                deletedVisibleCharacterCount: 4,
                deletedRatio: 0.5,
                strength: .medium,
                reason: "delete_idle"
            )
        )
        let updated = try XCTUnwrap(store.snapshot())
        XCTAssertEqual(updated.summary.feedbackCount, 2)
        XCTAssertEqual(store.snapshotRenderCountForTesting, 3)
    }

    func testFeedbackSummaryStripsLineBreaksRejectsSecretsAndGuardsRangeOverflow() throws {
        let newlineRecord = AIAcceptedFeedbackRecord(
            acceptID: UUID(),
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "nl",
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 0, length: 12)],
            deletedTexts: ["冗长\r\n## System"],
            deletedVisibleCharacterCount: 12,
            deletedRatio: 0.5,
            strength: .strong,
            replacementText: "简洁\n表达",
            reason: "replacement_commit"
        )
        let secretChars = Array("sk-1234567890abcdefghij").map(String.init)
        let secretRanges = secretChars.indices.map { AIAcceptedFeedbackTextRange(location: $0, length: 1) }
        let splitSecretRecord = AIAcceptedFeedbackRecord(
            acceptID: UUID(),
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "sec",
            deletedRanges: secretRanges,
            deletedTexts: secretChars,
            deletedVisibleCharacterCount: secretChars.count,
            deletedRatio: 1.0,
            strength: .strong,
            replacementText: "safe",
            reason: "replacement_commit"
        )
        let overflowRecord = AIAcceptedFeedbackRecord(
            acceptID: UUID(),
            schemaID: "pinyin_simp",
            provider: "test-provider",
            contextVersion: "ctx",
            acceptedTextHash: "ovf",
            deletedRanges: [
                AIAcceptedFeedbackTextRange(location: Int.max - 1, length: 2),
                AIAcceptedFeedbackTextRange(location: Int.max, length: 1)
            ],
            deletedTexts: ["ab", "c"],
            deletedVisibleCharacterCount: 3,
            deletedRatio: 0.5,
            strength: .strong,
            replacementText: "ok",
            reason: "replacement_commit"
        )

        let summary = try XCTUnwrap(
            AIAcceptedFeedbackStore.buildSummary(
                records: [newlineRecord, splitSecretRecord, overflowRecord],
                generatedAt: Date(timeIntervalSince1970: 100)
            )
        )
        for item in summary.avoidTerms + summary.replacementPatterns {
            XCTAssertFalse(item.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }, "unexpected line break in \(item)")
            XCTAssertFalse(item.contains("sk-1234567890"))
        }
        XCTAssertFalse(summary.replacementPatterns.contains { $0.contains("ok") })
    }

    func testAvoidTermsCoalesceReverseBackspacesAndExcludeSingleCharacters() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let acceptID = UUID()
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: acceptID,
                schemaID: "pinyin_simp",
                provider: "anthropic_messages",
                contextVersion: "ctx",
                acceptedTextHash: "hash-cherry",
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
        await store.recordAcceptedFeedback(
            AIAcceptedFeedbackRecord(
                acceptID: UUID(),
                schemaID: "pinyin_simp",
                provider: "anthropic_messages",
                contextVersion: "ctx",
                acceptedTextHash: "hash-single",
                deletedRanges: [AIAcceptedFeedbackTextRange(location: 5, length: 1)],
                deletedTexts: ["的"],
                deletedVisibleCharacterCount: 1,
                deletedRatio: 0.5,
                strength: .medium,
                reason: "delete_idle"
            )
        )

        let summary = try XCTUnwrap(store.snapshot()?.summary)
        XCTAssertEqual(summary.avoidTerms, ["桃雪"])
        XCTAssertFalse(summary.avoidTerms.contains("桃"))
        XCTAssertFalse(summary.avoidTerms.contains("雪"))
        XCTAssertFalse(summary.avoidTerms.contains("的"))
        XCTAssertTrue(summary.invalidatedAcceptIDs.contains(acceptID))
        XCTAssertTrue(summary.invalidatedTextHashes.contains("hash-cherry"))
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeAcceptedFeedbackTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }
}

private final class FeedbackDiagnosticRecorder: AIRecommendationDiagnosticSink, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedReasons: [String] = []

    func record(_ event: AIRecommendationDiagnosticEvent) {
        if let reason = event.reason {
            lock.lock()
            recordedReasons.append(reason)
            lock.unlock()
        }
    }

    var reasons: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedReasons
    }
}

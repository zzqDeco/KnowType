import CryptoKit
import Foundation
import KnowTypeCore
import NaturalLanguage

func acceptedLearningLockURL(historyURL: URL?) -> URL? {
    historyURL?.deletingLastPathComponent().appendingPathComponent("accepted-ai-learning.lock")
}

func acceptedLearningClearMarkerURL(historyURL: URL?) -> URL? {
    historyURL?.deletingLastPathComponent().appendingPathComponent("accepted-ai-learning.clear.json")
}

func withAcceptedLearningFileLock<T>(
    lockURL: URL?,
    fileManager: FileManager = .default,
    _ body: () throws -> T
) throws -> T {
    try withExclusiveFileLock(
        inProcessLock: acceptedLearningFileLock,
        lockURL: lockURL,
        fileManager: fileManager,
        body
    )
}

func withExistingAcceptedLearningFileLock<T>(
    lockURL: URL?,
    fileManager: FileManager = .default,
    _ body: () throws -> T
) throws -> T {
    try withExistingExclusiveFileLock(
        inProcessLock: acceptedLearningFileLock,
        lockURL: lockURL,
        fileManager: fileManager,
        body
    )
}

public struct AIAcceptedLearningRecord: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var acceptedAt: Date
    public var acceptID: UUID?
    public var schemaID: String
    public var appBundleID: String?
    public var rawInput: String?
    public var lockedPrefix: String?
    public var acceptedText: String
    public var provider: String
    public var contextVersion: String
    public var textHash: String
    public var commitKind: String
    public var candidateSource: String
    public var extractedTerms: [LexicalContextTerm]

    public init(
        schemaVersion: Int = 1,
        acceptedAt: Date = Date(),
        acceptID: UUID? = nil,
        schemaID: String,
        appBundleID: String? = nil,
        rawInput: String? = nil,
        lockedPrefix: String? = nil,
        acceptedText: String,
        provider: String,
        contextVersion: String,
        textHash: String? = nil,
        commitKind: String = "ai",
        candidateSource: String,
        extractedTerms: [LexicalContextTerm]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.acceptedAt = acceptedAt
        self.acceptID = acceptID
        self.schemaID = schemaID
        self.appBundleID = appBundleID
        self.rawInput = rawInput
        self.lockedPrefix = lockedPrefix
        self.acceptedText = acceptedText
        self.provider = provider
        self.contextVersion = contextVersion
        self.textHash = textHash ?? Self.hash(acceptedText)
        self.commitKind = commitKind
        self.candidateSource = candidateSource
        self.extractedTerms = extractedTerms ?? AIAcceptedTermExtractor().extractTerms(from: acceptedText)
    }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

public struct AIAcceptedLanguageSummary: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var generatedAt: Date
    public var historyHash: String
    public var acceptedCount: Int
    public var termProfile: [LexicalContextTerm]
    public var styleProfile: ToneProfile
    public var recentAcceptedCommits: [String]
    public var sourceSummary: [String]

    public init(
        schemaVersion: Int = 1,
        generatedAt: Date = Date(),
        historyHash: String,
        acceptedCount: Int,
        termProfile: [LexicalContextTerm],
        styleProfile: ToneProfile,
        recentAcceptedCommits: [String],
        sourceSummary: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.historyHash = historyHash
        self.acceptedCount = acceptedCount
        self.termProfile = termProfile
        self.styleProfile = styleProfile
        self.recentAcceptedCommits = recentAcceptedCommits
        self.sourceSummary = sourceSummary
    }
}

public protocol AIAcceptedLearningRecording: Sendable {
    func recordAcceptedAI(_ record: AIAcceptedLearningRecord) async
}

public protocol AIAcceptedLearningSnapshotProviding: Sendable {
    func snapshot() -> AIAcceptedLanguageSummary?
    func snapshot(schemaID: String?) -> AIAcceptedLanguageSummary?
}

public struct AIAcceptedLearningSummaryReadyEvent: Sendable, Equatable {
    public var schemaID: String
    public var historyHash: String
    public var acceptedCount: Int
    public var termCount: Int
    public var recentCommitCount: Int

    public init(
        schemaID: String,
        historyHash: String,
        acceptedCount: Int,
        termCount: Int,
        recentCommitCount: Int
    ) {
        self.schemaID = schemaID
        self.historyHash = historyHash
        self.acceptedCount = acceptedCount
        self.termCount = termCount
        self.recentCommitCount = recentCommitCount
    }
}

public protocol AIAcceptedLearningSummaryObserving: Sendable {
    @discardableResult
    func addSummaryReadyObserver(
        _ observer: @escaping @Sendable (AIAcceptedLearningSummaryReadyEvent) -> Void
    ) -> UUID
    func removeSummaryReadyObserver(_ id: UUID)
}

public extension AIAcceptedLearningSnapshotProviding {
    func snapshot(schemaID _: String?) -> AIAcceptedLanguageSummary? {
        snapshot()
    }
}

public struct AIAcceptedTermExtractor: Sendable {
    private static let technicalTokenRegex = try! NSRegularExpression(
        pattern: #"\b[A-Za-z][A-Za-z0-9_+.-]{1,}\b"#,
        options: []
    )
    private static let hanRunRegex = try! NSRegularExpression(
        pattern: #"\p{Han}+"#,
        options: []
    )
    private static let uppercaseOrUnderscoreRegex = try! NSRegularExpression(
        pattern: #"[A-Z_]"#,
        options: []
    )
    private static let maskedRangeReasons: Set<String> = ["url", "email", "file_path"]
    private static let stopHanTerms: Set<String> = [
        "这个", "那个", "这些", "那些", "这种", "那种", "就是", "然后", "所以", "但是",
        "不过", "而且", "以及", "或者", "如果", "因为", "虽然", "可以", "需要", "觉得",
        "感觉", "我们", "你们", "他们", "自己", "一个", "一下", "一些", "一点", "这里",
        "那里", "什么", "怎么", "为什么", "不是", "没有", "已经", "还是", "可能", "应该",
        "不会", "不能", "不要", "现在", "目前"
    ]
    private static let functionalCompoundAffixes: [String] = [
        "不是", "这个", "那个", "这些", "那些", "这种", "可以", "没有", "不要", "不能",
        "不会", "一个", "一下"
    ]

    public var maxTerms: Int

    public init(maxTerms: Int = 24) {
        self.maxTerms = max(1, maxTerms)
    }

    public func extractTerms(from text: String) -> [LexicalContextTerm] {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              !TextProtection.containsSecretLikeContent(clean) else {
            return []
        }

        let extractable = Self.maskLevelZeroProtectedSpans(in: clean)
        var counts: [String: Int] = [:]
        addTechnicalTerms(from: extractable, to: &counts)
        addHanTerms(from: extractable, to: &counts)

        return counts
            .map { term, count in
                LexicalContextTerm(
                    text: term,
                    score: min(1, 0.52 + Double(count) * 0.12),
                    source: "accepted-ai"
                )
            }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.text < rhs.text
                }
                return lhs.score > rhs.score
            }
            .prefix(maxTerms)
            .map { $0 }
    }

    private func addTechnicalTerms(from text: String, to counts: inout [String: Int]) {
        let tokens = matches(Self.technicalTokenRegex, in: text)
            .map { token -> String in
                TextProtection.canonicalTechnicalToken(token) ?? token
            }
            .filter { token in
                token.count >= 2 && token.count <= 32
            }

        for token in tokens where isInjectableToken(token) {
            counts[token, default: 0] += 1
        }

        for index in tokens.indices.dropLast() {
            let phrase = "\(tokens[index]) \(tokens[index + 1])"
            guard phrase.count <= 40,
                  Self.containsUppercaseOrUnderscore(phrase) else {
                continue
            }
            counts[phrase, default: 0] += 1
        }
    }

    private func addHanTerms(from text: String, to counts: inout [String: Int]) {
        for run in matches(Self.hanRunRegex, in: text) {
            let chars = Array(run)
            if (2...4).contains(chars.count),
               !Self.hasFunctionalCompoundAffix(run) {
                if isUsefulHanTerm(run) {
                    counts[run, default: 0] += 1
                }
                continue
            }
            guard chars.count >= 2 else {
                continue
            }
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = run
            tokenizer.enumerateTokens(in: run.startIndex..<run.endIndex) { range, _ in
                let token = String(run[range])
                if (2...8).contains(token.count), isUsefulHanTerm(token) {
                    counts[token, default: 0] += 1
                }
                return true
            }
        }
    }

    private static func hasFunctionalCompoundAffix(_ text: String) -> Bool {
        functionalCompoundAffixes.contains { affix in
            text.hasPrefix(affix) || text.hasSuffix(affix)
        }
    }

    private func isInjectableToken(_ token: String) -> Bool {
        guard LexicalContextBuilder.sanitizedAcceptedProfileText(token) != nil else {
            return false
        }
        if TextProtection.canonicalTechnicalToken(token) != nil {
            return true
        }
        return Self.containsUppercaseOrUnderscore(token) || token.count >= 3
    }

    private func isUsefulHanTerm(_ term: String) -> Bool {
        !Self.stopHanTerms.contains(term)
            && LexicalContextBuilder.sanitizedAcceptedProfileText(term) != nil
    }

    private static func containsUppercaseOrUnderscore(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return uppercaseOrUnderscoreRegex.firstMatch(in: text, options: [], range: range) != nil
    }

    static func maskLevelZeroProtectedSpans(in text: String) -> String {
        let protectedSpans = TextProtection.detectProtectedRanges(in: text).filter {
            maskedRangeReasons.contains($0.reason)
        }
        guard !protectedSpans.isEmpty else {
            return text
        }
        var characters = Array(text)
        for span in protectedSpans {
            let lower = max(0, min(span.start, characters.count))
            let upper = max(lower, min(span.start + span.length, characters.count))
            for index in lower..<upper {
                characters[index] = " "
            }
        }
        return String(characters)
    }

    private func matches(_ regex: NSRegularExpression, in text: String) -> [String] {
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: nsRange).compactMap { match in
            guard let range = Range(match.range, in: text) else {
                return nil
            }
            return String(text[range])
        }
    }
}

private final class LiveAcceptedLearningStoreRegistry: @unchecked Sendable {
    static let shared = LiveAcceptedLearningStoreRegistry()

    private struct Entry {
        weak var store: AIAcceptedLearningStore?
        var feedbackKey: String?
    }

    private let lock = NSLock()
    private var entriesByKey: [String: [Entry]] = [:]

    func register(_ store: AIAcceptedLearningStore, historyURL: URL?, feedbackHistoryURL: URL?) {
        guard let key = Self.canonicalKey(for: historyURL) else {
            return
        }
        let feedbackKey = Self.canonicalKey(for: feedbackHistoryURL)
        lock.lock()
        defer { lock.unlock() }
        var entries = entriesByKey[key, default: []].filter { $0.store != nil && $0.store !== store }
        entries.append(Entry(store: store, feedbackKey: feedbackKey))
        entriesByKey[key] = entries
    }

    func peerStores(
        for historyURL: URL?,
        excluding excludedStore: AIAcceptedLearningStore? = nil
    ) -> [AIAcceptedLearningStore] {
        guard let key = Self.canonicalKey(for: historyURL) else {
            return []
        }
        lock.lock()
        defer { lock.unlock() }
        guard let entries = entriesByKey[key] else {
            return []
        }
        let liveEntries = entries.filter { $0.store != nil }
        if liveEntries.isEmpty {
            entriesByKey.removeValue(forKey: key)
            return []
        }
        entriesByKey[key] = liveEntries
        return liveEntries.compactMap { entry in
            guard let store = entry.store, store !== excludedStore else {
                return nil
            }
            return store
        }
    }

    func storesWatchingFeedback(for feedbackHistoryURL: URL?) -> [AIAcceptedLearningStore] {
        guard let feedbackKey = Self.canonicalKey(for: feedbackHistoryURL) else {
            return []
        }
        lock.lock()
        defer { lock.unlock() }
        var matched: [AIAcceptedLearningStore] = []
        for (key, entries) in entriesByKey {
            let liveEntries = entries.filter { $0.store != nil }
            if liveEntries.isEmpty {
                entriesByKey.removeValue(forKey: key)
                continue
            }
            entriesByKey[key] = liveEntries
            for entry in liveEntries where entry.feedbackKey == feedbackKey {
                if let store = entry.store {
                    matched.append(store)
                }
            }
        }
        return matched
    }

    private static func canonicalKey(for url: URL?) -> String? {
        url?.standardizedFileURL.resolvingSymlinksInPath().path
    }
}

func notifyAcceptedLearningStoresForFeedbackChange(for feedbackHistoryURL: URL?) {
    let stores = LiveAcceptedLearningStoreRegistry.shared.storesWatchingFeedback(
        for: feedbackHistoryURL
    )
    for store in stores {
        store.invalidateForFeedbackUpdate()
    }
}

func synchronizePeerAcceptedLearningStores(
    for historyURL: URL?,
    excluding excludedStore: AIAcceptedLearningStore? = nil
) {
    let peers = LiveAcceptedLearningStoreRegistry.shared.peerStores(
        for: historyURL,
        excluding: excludedStore
    )
    for peer in peers {
        peer.synchronizeWithDiskState()
    }
}

public final class AIAcceptedLearningStore:
    AIAcceptedLearningRecording,
    AIAcceptedLearningSnapshotProviding,
    AIAcceptedLearningSummaryObserving,
    @unchecked Sendable
{
    public static let defaultMaxRecordCount = 500

    private struct DiskStateStamp: Equatable, Sendable {
        var history: FileStatStamp?
        var clearMarker: FileStatStamp?
        var feedbackHistory: FileStatStamp?
        var feedbackClearMarker: FileStatStamp?
    }

    public let maxRecordCount: Int
    private let historyURL: URL?
    private let summaryURL: URL?
    private let mirrorURL: URL?
    private let feedbackHistoryURL: URL?
    private let fileManager: FileManager
    private let diagnosticSink: any AIRecommendationDiagnosticSink
    private let summaryDelayNanoseconds: UInt64
    private let lock = NSLock()
    private var records: [AIAcceptedLearningRecord] = []
    private var summary: AIAcceptedLanguageSummary?
    private var schemaSummaries: [String: AIAcceptedLanguageSummary] = [:]
    private var pendingSummarySchemaIDs: Set<String> = []
    private var summaryTask: Task<Void, Never>?
    private var summaryObservers: [UUID: @Sendable (AIAcceptedLearningSummaryReadyEvent) -> Void] = [:]
    private var hasLoadedDiskState: Bool
    private var lastDiskStateStamp: DiskStateStamp?
    private var lastLoadHadCorruptedRows = false
    private var stateGeneration: UInt64 = 0
    private var beforeSyncCommitHook: (@Sendable () -> Void)?

    public init(
        historyURL: URL? = AIAcceptedLearningStore.defaultHistoryURL(),
        summaryURL: URL? = AIAcceptedLearningStore.defaultSummaryURL(),
        mirrorURL: URL? = AIUserDirectory.defaultDirectory().acceptedLearningMirrorURL,
        feedbackHistoryURL: URL? = nil,
        fileManager: FileManager = .default,
        diagnosticSink: any AIRecommendationDiagnosticSink = NoopAIRecommendationDiagnosticSink(),
        summaryDelayNanoseconds: UInt64 = 2_000_000_000,
        maxRecordCount: Int = AIAcceptedLearningStore.defaultMaxRecordCount
    ) {
        let resolvedFeedbackHistoryURL = feedbackHistoryURL
            ?? historyURL?.deletingLastPathComponent().appendingPathComponent("accepted-ai-feedback.jsonl", isDirectory: false)
        self.maxRecordCount = max(1, maxRecordCount)
        self.historyURL = historyURL
        self.summaryURL = summaryURL
        self.mirrorURL = mirrorURL
        self.feedbackHistoryURL = resolvedFeedbackHistoryURL
        self.fileManager = fileManager
        self.diagnosticSink = diagnosticSink
        self.summaryDelayNanoseconds = summaryDelayNanoseconds
        self.hasLoadedDiskState = (historyURL == nil)
        LiveAcceptedLearningStoreRegistry.shared.register(
            self,
            historyURL: historyURL,
            feedbackHistoryURL: resolvedFeedbackHistoryURL
        )
    }

    deinit {
        summaryTask?.cancel()
    }

    public static func inMemory(
        diagnosticSink: any AIRecommendationDiagnosticSink = NoopAIRecommendationDiagnosticSink(),
        maxRecordCount: Int = AIAcceptedLearningStore.defaultMaxRecordCount
    ) -> AIAcceptedLearningStore {
        AIAcceptedLearningStore(
            historyURL: nil,
            summaryURL: nil,
            mirrorURL: nil,
            diagnosticSink: diagnosticSink,
            summaryDelayNanoseconds: 0,
            maxRecordCount: maxRecordCount
        )
    }

    public static func defaultHistoryURL(fileManager: FileManager = .default) -> URL {
        defaultApplicationSupportAIDirectory(fileManager: fileManager)
            .appendingPathComponent("accepted-ai-learning.jsonl", isDirectory: false)
    }

    public static func defaultSummaryURL(fileManager: FileManager = .default) -> URL {
        defaultApplicationSupportAIDirectory(fileManager: fileManager)
            .appendingPathComponent("accepted-ai-summary.json", isDirectory: false)
    }

    public func recordAcceptedAI(_ record: AIAcceptedLearningRecord) async {
        let protectedValues = [record.rawInput, record.lockedPrefix, record.acceptedText].compactMap { $0 }
        guard !protectedValues.contains(where: TextProtection.containsSecretLikeContent) else {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .acceptedLearningSkippedSecret,
                    rawLength: record.rawInput?.count,
                    candidateCount: record.extractedTerms.count,
                    reason: "secret_like_text"
                )
            )
            return
        }

        do {
            try append(record)
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .acceptedLearningRecorded,
                    rawLength: record.rawInput?.count,
                    candidateCount: record.extractedTerms.count,
                    reason: "text_hash=\(String(record.textHash.prefix(8)))"
                )
            )
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .acceptedLearningTermsExtracted,
                    candidateCount: record.extractedTerms.count,
                    reason: "source=ai-accepted"
                )
            )
        } catch {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .lexicalProfileFallback,
                    reason: "accepted_learning_write_failed:\(String(describing: type(of: error)))"
                )
            )
        }
    }

    public func snapshot() -> AIAcceptedLanguageSummary? {
        syncFromDiskIfNeeded(notifyOnChange: true)
        lock.lock()
        let current = summary
        lock.unlock()
        return current
    }

    public func snapshot(schemaID: String?) -> AIAcceptedLanguageSummary? {
        guard let schemaID else {
            return snapshot()
        }
        syncFromDiskIfNeeded(notifyOnChange: true)
        lock.lock()
        let current = schemaSummaries[schemaID]
        lock.unlock()
        return current
    }

    public func allRecords() -> [AIAcceptedLearningRecord] {
        syncFromDiskIfNeeded(notifyOnChange: true)
        lock.lock()
        let current = records
        lock.unlock()
        return current
    }

    @discardableResult
    public func addSummaryReadyObserver(
        _ observer: @escaping @Sendable (AIAcceptedLearningSummaryReadyEvent) -> Void
    ) -> UUID {
        let id = UUID()
        lock.lock()
        summaryObservers[id] = observer
        lock.unlock()
        return id
    }

    public func removeSummaryReadyObserver(_ id: UUID) {
        lock.lock()
        summaryObservers.removeValue(forKey: id)
        lock.unlock()
    }

    func setBeforeSyncCommitHookForTesting(_ hook: (@Sendable () -> Void)?) {
        lock.lock()
        beforeSyncCommitHook = hook
        lock.unlock()
    }

    fileprivate func synchronizeWithDiskState() {
        syncFromDiskIfNeeded(notifyOnChange: true)
    }

    fileprivate func invalidateForFeedbackUpdate() {
        lock.lock()
        lastDiskStateStamp = nil
        pendingSummarySchemaIDs.formUnion(records.map(\.schemaID))
        pendingSummarySchemaIDs.formUnion(schemaSummaries.keys)
        lock.unlock()
        scheduleSummaryRebuild()
    }

    // MARK: - Lock-Free Stat-Cached Read Sync

    private func syncFromDiskIfNeeded(notifyOnChange: Bool) {
        guard let historyURL else { return }
        let currentStamp = Self.diskStateStamp(
            historyURL: historyURL,
            feedbackHistoryURL: feedbackHistoryURL
        )
        lock.lock()
        let isUpToDate = hasLoadedDiskState && lastDiskStateStamp == currentStamp
        let observedGeneration = stateGeneration
        let hook = beforeSyncCommitHook
        lock.unlock()
        guard !isUpToDate else { return }

        let decoder = Self.makeDecoder()
        let loaded: DecodedJSONLRecords<AIAcceptedLearningRecord>
        do {
            loaded = try Self.loadRecordsFailOpen(from: historyURL, decoder: decoder)
        } catch {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .lexicalProfileFallback,
                    reason: "accepted_learning_read_failed:\(String(describing: type(of: error)))"
                )
            )
            return
        }

        if loaded.corruptedLineCount > 0 {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .lexicalProfileFallback,
                    reason: "accepted_learning_corrupted_rows:\(loaded.corruptedLineCount)"
                )
            )
        }

        let invalidations = Self.loadFeedbackInvalidations(
            from: feedbackHistoryURL,
            decoder: decoder
        )
        let afterStamp = Self.diskStateStamp(
            historyURL: historyURL,
            feedbackHistoryURL: feedbackHistoryURL
        )
        let boundedRecords = Array(loaded.records.suffix(maxRecordCount))
        let generatedAt = Date()
        let loadedSummary = Self.loadSummary(from: summaryURL, decoder: decoder)
        let nextSummary: AIAcceptedLanguageSummary?
        if loaded.records.count <= maxRecordCount,
           invalidations.acceptIDs.isEmpty,
           invalidations.textHashes.isEmpty,
           Self.summary(loadedSummary, matches: boundedRecords) {
            nextSummary = loadedSummary
        } else {
            nextSummary = Self.buildSummary(
                records: boundedRecords,
                invalidatedAcceptIDs: invalidations.acceptIDs,
                invalidatedTextHashes: invalidations.textHashes,
                generatedAt: generatedAt
            )
        }
        let nextSchemaSummaries = Self.buildSchemaSummaries(
            records: boundedRecords,
            invalidatedAcceptIDs: invalidations.acceptIDs,
            invalidatedTextHashes: invalidations.textHashes,
            generatedAt: generatedAt
        )

        hook?()

        let events: [AIAcceptedLearningSummaryReadyEvent]
        lock.lock()
        guard stateGeneration == observedGeneration else {
            lock.unlock()
            return
        }
        stateGeneration &+= 1
        let wasLoaded = hasLoadedDiskState
        let previousRecords = records
        let previousSchemaSummaries = schemaSummaries
        records = boundedRecords
        summary = nextSummary
        schemaSummaries = nextSchemaSummaries
        hasLoadedDiskState = true
        lastLoadHadCorruptedRows = loaded.corruptedLineCount > 0
        lastDiskStateStamp = (afterStamp == currentStamp) ? currentStamp : nil
        if wasLoaded {
            var changedSchemaIDs = pendingSummarySchemaIDs
            let allSchemas = Set(previousRecords.map(\.schemaID))
                .union(boundedRecords.map(\.schemaID))
                .union(previousSchemaSummaries.keys)
                .union(nextSchemaSummaries.keys)
            for schemaID in allSchemas {
                let prev = previousRecords.filter { $0.schemaID == schemaID }
                let next = boundedRecords.filter { $0.schemaID == schemaID }
                if prev != next
                    || Self.schemaSummaryChanged(previousSchemaSummaries[schemaID], nextSchemaSummaries[schemaID]) {
                    changedSchemaIDs.insert(schemaID)
                }
            }
            pendingSummarySchemaIDs.removeAll()
            events = Self.summaryReadyEvents(from: nextSchemaSummaries, changedSchemaIDs: changedSchemaIDs)
        } else {
            events = []
        }
        lock.unlock()

        if notifyOnChange {
            notifySummaryReady(events)
        }
    }

    // MARK: - Incremental Write & Debounced Summary Rebuild

    private func append(_ record: AIAcceptedLearningRecord) throws {
        var externalEvents: [AIAcceptedLearningSummaryReadyEvent] = []
        var didCompleteAppend = false
        defer {
            if !didCompleteAppend {
                notifySummaryReady(externalEvents)
            }
        }

        var didCompact = false
        try withAcceptedLearningFileLock(
            lockURL: acceptedLearningLockURL(historyURL: historyURL),
            fileManager: fileManager
        ) {
            var nextRecords: [AIAcceptedLearningRecord]
            var hadCorruptedRows = false

            if let historyURL {
                let currentStamp = Self.diskStateStamp(
                    historyURL: historyURL,
                    feedbackHistoryURL: feedbackHistoryURL
                )
                lock.lock()
                let canUseCachedWindow = hasLoadedDiskState
                    && lastDiskStateStamp == currentStamp
                    && !lastLoadHadCorruptedRows
                let cachedRecords = records
                lock.unlock()

                if canUseCachedWindow {
                    nextRecords = cachedRecords
                } else {
                    let loaded = try Self.loadRecordsFailOpen(
                        from: historyURL,
                        decoder: Self.makeDecoder()
                    )
                    hadCorruptedRows = loaded.corruptedLineCount > 0
                    if loaded.corruptedLineCount > 0 {
                        diagnosticSink.record(
                            AIRecommendationDiagnosticEvent(
                                stage: .lexicalProfileFallback,
                                reason: "accepted_learning_corrupted_rows:\(loaded.corruptedLineCount)"
                            )
                        )
                    }
                    let boundedDiskRecords = Array(loaded.records.suffix(maxRecordCount))
                    let invalidations = Self.loadFeedbackInvalidations(
                        from: feedbackHistoryURL,
                        decoder: Self.makeDecoder()
                    )
                    externalEvents = applyExternalDiskReloadLocked(
                        reloadedRecords: boundedDiskRecords,
                        stamp: currentStamp,
                        hadCorruptedRows: hadCorruptedRows,
                        invalidatedAcceptIDs: invalidations.acceptIDs,
                        invalidatedTextHashes: invalidations.textHashes
                    )
                    nextRecords = loaded.records
                }
            } else {
                lock.lock()
                nextRecords = records
                lock.unlock()
            }

            nextRecords.append(record)
            let evictedSchemaIDs: Set<String>
            if nextRecords.count > maxRecordCount {
                let overflowCount = nextRecords.count - maxRecordCount
                evictedSchemaIDs = Set(nextRecords.prefix(overflowCount).map(\.schemaID))
                nextRecords = Array(nextRecords.suffix(maxRecordCount))
                didCompact = true
            } else {
                evictedSchemaIDs = []
                didCompact = hadCorruptedRows
            }

            if let historyURL {
                let encoder = Self.makeEncoder()
                if didCompact {
                    try Self.writeRecords(
                        nextRecords,
                        to: historyURL,
                        encoder: encoder,
                        fileManager: fileManager
                    )
                } else {
                    let data = try encoder.encode(record)
                    try appendJSONLLine(data, to: historyURL, fileManager: fileManager)
                }
            }

            let updatedStamp = historyURL.map {
                Self.diskStateStamp(historyURL: $0, feedbackHistoryURL: feedbackHistoryURL)
            }
            let invalidations = didCompact
                ? Self.loadFeedbackInvalidations(from: feedbackHistoryURL, decoder: Self.makeDecoder())
                : (acceptIDs: Set<UUID>(), textHashes: Set<String>())
            lock.lock()
            stateGeneration &+= 1
            records = nextRecords
            hasLoadedDiskState = true
            lastDiskStateStamp = updatedStamp
            lastLoadHadCorruptedRows = false
            if didCompact {
                let generatedAt = Date()
                if summary != nil {
                    summary = Self.buildSummary(
                        records: nextRecords,
                        invalidatedAcceptIDs: invalidations.acceptIDs,
                        invalidatedTextHashes: invalidations.textHashes,
                        generatedAt: generatedAt
                    )
                }
                for evictedSchemaID in evictedSchemaIDs where schemaSummaries[evictedSchemaID] != nil {
                    let retained = nextRecords.filter { $0.schemaID == evictedSchemaID }
                    schemaSummaries[evictedSchemaID] = Self.buildSummary(
                        records: retained,
                        invalidatedAcceptIDs: invalidations.acceptIDs,
                        invalidatedTextHashes: invalidations.textHashes,
                        generatedAt: generatedAt
                    )
                }
            }
            pendingSummarySchemaIDs.insert(record.schemaID)
            pendingSummarySchemaIDs.formUnion(evictedSchemaIDs)
            lock.unlock()
        }

        didCompleteAppend = true
        notifySummaryReady(externalEvents)
        if didCompact {
            synchronizePeerAcceptedLearningStores(for: historyURL, excluding: self)
        }
        scheduleSummaryRebuild()
    }

    private func applyExternalDiskReloadLocked(
        reloadedRecords: [AIAcceptedLearningRecord],
        stamp: DiskStateStamp,
        hadCorruptedRows: Bool,
        invalidatedAcceptIDs: Set<UUID>,
        invalidatedTextHashes: Set<String>
    ) -> [AIAcceptedLearningSummaryReadyEvent] {
        let generatedAt = Date()
        let nextSummary = Self.buildSummary(
            records: reloadedRecords,
            invalidatedAcceptIDs: invalidatedAcceptIDs,
            invalidatedTextHashes: invalidatedTextHashes,
            generatedAt: generatedAt
        )
        let nextSchemaSummaries = Self.buildSchemaSummaries(
            records: reloadedRecords,
            invalidatedAcceptIDs: invalidatedAcceptIDs,
            invalidatedTextHashes: invalidatedTextHashes,
            generatedAt: generatedAt
        )

        lock.lock()
        stateGeneration &+= 1
        let wasLoaded = hasLoadedDiskState
        let previousRecords = records
        let previousSchemaSummaries = schemaSummaries
        records = reloadedRecords
        summary = nextSummary
        schemaSummaries = nextSchemaSummaries
        hasLoadedDiskState = true
        lastDiskStateStamp = stamp
        lastLoadHadCorruptedRows = hadCorruptedRows
        let events: [AIAcceptedLearningSummaryReadyEvent]
        if wasLoaded {
            var changedSchemaIDs = pendingSummarySchemaIDs
            let allSchemas = Set(previousRecords.map(\.schemaID))
                .union(reloadedRecords.map(\.schemaID))
                .union(previousSchemaSummaries.keys)
                .union(nextSchemaSummaries.keys)
            for schemaID in allSchemas {
                let prev = previousRecords.filter { $0.schemaID == schemaID }
                let next = reloadedRecords.filter { $0.schemaID == schemaID }
                if prev != next
                    || Self.schemaSummaryChanged(previousSchemaSummaries[schemaID], nextSchemaSummaries[schemaID]) {
                    changedSchemaIDs.insert(schemaID)
                }
            }
            pendingSummarySchemaIDs.removeAll()
            events = Self.summaryReadyEvents(from: nextSchemaSummaries, changedSchemaIDs: changedSchemaIDs)
        } else {
            events = []
        }
        lock.unlock()
        return events
    }

    private func scheduleSummaryRebuild() {
        if summaryDelayNanoseconds == 0 {
            lock.lock()
            summaryTask?.cancel()
            summaryTask = nil
            lock.unlock()
            rebuildSummary()
            return
        }

        lock.lock()
        summaryTask?.cancel()
        let delay = summaryDelayNanoseconds
        summaryTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self.rebuildSummary()
        }
        lock.unlock()
    }

    private func rebuildSummary() {
        var changedSchemaIDsForRetry: Set<String> = []
        do {
            let events = try withAcceptedLearningFileLock(
                lockURL: acceptedLearningLockURL(historyURL: historyURL),
                fileManager: fileManager
            ) { () -> [AIAcceptedLearningSummaryReadyEvent] in
                var currentRecords: [AIAcceptedLearningRecord]
                var updatedStamp: DiskStateStamp?

                if let historyURL {
                    let currentStamp = Self.diskStateStamp(
                        historyURL: historyURL,
                        feedbackHistoryURL: feedbackHistoryURL
                    )
                    lock.lock()
                    let canReuseInMemory = hasLoadedDiskState
                        && lastDiskStateStamp == currentStamp
                        && !lastLoadHadCorruptedRows
                    let cachedRecords = records
                    lock.unlock()

                    if canReuseInMemory {
                        currentRecords = cachedRecords
                        updatedStamp = currentStamp
                    } else {
                        let loaded = try Self.loadRecordsFailOpen(
                            from: historyURL,
                            decoder: Self.makeDecoder()
                        )
                        if loaded.corruptedLineCount > 0 {
                            diagnosticSink.record(
                                AIRecommendationDiagnosticEvent(
                                    stage: .lexicalProfileFallback,
                                    reason: "accepted_learning_corrupted_rows:\(loaded.corruptedLineCount)"
                                )
                            )
                        }
                        if loaded.records.count > maxRecordCount || loaded.corruptedLineCount > 0 {
                            let overflowCount = max(0, loaded.records.count - maxRecordCount)
                            changedSchemaIDsForRetry.formUnion(loaded.records.prefix(overflowCount).map(\.schemaID))
                            currentRecords = Array(loaded.records.suffix(maxRecordCount))
                            try Self.writeRecords(
                                currentRecords,
                                to: historyURL,
                                encoder: Self.makeEncoder(),
                                fileManager: fileManager
                            )
                            updatedStamp = Self.diskStateStamp(
                                historyURL: historyURL,
                                feedbackHistoryURL: feedbackHistoryURL
                            )
                        } else {
                            currentRecords = loaded.records
                            updatedStamp = currentStamp
                        }
                    }
                } else {
                    lock.lock()
                    currentRecords = Array(records.suffix(maxRecordCount))
                    lock.unlock()
                }

                let invalidations = Self.loadFeedbackInvalidations(
                    from: feedbackHistoryURL,
                    decoder: Self.makeDecoder()
                )
                let generatedAt = Date()
                let nextSummary = Self.buildSummary(
                    records: currentRecords,
                    invalidatedAcceptIDs: invalidations.acceptIDs,
                    invalidatedTextHashes: invalidations.textHashes,
                    generatedAt: generatedAt
                )
                let nextSchemaSummaries = Self.buildSchemaSummaries(
                    records: currentRecords,
                    invalidatedAcceptIDs: invalidations.acceptIDs,
                    invalidatedTextHashes: invalidations.textHashes,
                    generatedAt: generatedAt
                )

                lock.lock()
                stateGeneration &+= 1
                let previousRecords = records
                let previousSchemaSummaries = schemaSummaries
                var changedSchemaIDs = pendingSummarySchemaIDs.union(changedSchemaIDsForRetry)
                let allSchemas = Set(previousRecords.map(\.schemaID))
                    .union(currentRecords.map(\.schemaID))
                    .union(previousSchemaSummaries.keys)
                    .union(nextSchemaSummaries.keys)
                for schemaID in allSchemas {
                    let prev = previousRecords.filter { $0.schemaID == schemaID }
                    let next = currentRecords.filter { $0.schemaID == schemaID }
                    if prev != next
                        || Self.schemaSummaryChanged(previousSchemaSummaries[schemaID], nextSchemaSummaries[schemaID]) {
                        changedSchemaIDs.insert(schemaID)
                    }
                }
                changedSchemaIDsForRetry = changedSchemaIDs
                pendingSummarySchemaIDs.removeAll()
                records = currentRecords
                summary = nextSummary
                schemaSummaries = nextSchemaSummaries
                hasLoadedDiskState = true
                lastDiskStateStamp = updatedStamp
                lastLoadHadCorruptedRows = false
                lock.unlock()

                try persistSummary(nextSummary)
                return Self.summaryReadyEvents(
                    from: nextSchemaSummaries,
                    changedSchemaIDs: changedSchemaIDs
                )
            }
            notifySummaryReady(events)
            synchronizePeerAcceptedLearningStores(for: historyURL, excluding: self)
        } catch {
            if !changedSchemaIDsForRetry.isEmpty {
                lock.lock()
                pendingSummarySchemaIDs.formUnion(changedSchemaIDsForRetry)
                stateGeneration &+= 1
                lock.unlock()
            }
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .lexicalProfileFallback,
                    reason: "accepted_learning_summary_write_failed:\(String(describing: type(of: error)))"
                )
            )
        }
    }

    private func notifySummaryReady(_ events: [AIAcceptedLearningSummaryReadyEvent]) {
        guard !events.isEmpty else { return }
        lock.lock()
        let observers = Array(summaryObservers.values)
        lock.unlock()
        guard !observers.isEmpty else { return }
        for event in events {
            for observer in observers {
                observer(event)
            }
        }
    }

    // MARK: - Summary Building & Rendering

    public static func buildSummary(
        records: [AIAcceptedLearningRecord],
        generatedAt: Date
    ) -> AIAcceptedLanguageSummary? {
        buildSummary(
            records: records,
            invalidatedAcceptIDs: [],
            invalidatedTextHashes: [],
            generatedAt: generatedAt
        )
    }

    public static func buildSummary(
        records: [AIAcceptedLearningRecord],
        invalidatedAcceptIDs: Set<UUID>,
        invalidatedTextHashes: Set<String>,
        generatedAt: Date
    ) -> AIAcceptedLanguageSummary? {
        guard !records.isEmpty else {
            return nil
        }

        let activeRecords = records.filter { record in
            if let acceptID = record.acceptID, invalidatedAcceptIDs.contains(acceptID) {
                return false
            }
            if invalidatedTextHashes.contains(record.textHash) {
                return false
            }
            return true
        }

        var termScores: [String: (score: Double, source: String)] = [:]
        for record in activeRecords {
            guard !TextProtection.containsSecretLikeContent(record.acceptedText) else {
                continue
            }
            for term in record.extractedTerms {
                guard let clean = LexicalContextBuilder.sanitizedAcceptedProfileText(term.text),
                      clean.count >= 2 else {
                    continue
                }
                let nextScore = min(1, max(0, term.score))
                if let existing = termScores[clean] {
                    termScores[clean] = (
                        score: min(1, existing.score + nextScore * 0.18),
                        source: existing.source
                    )
                } else {
                    termScores[clean] = (score: nextScore, source: "accepted-ai")
                }
            }
        }

        let terms = termScores
            .map { text, value in
                LexicalContextTerm(text: text, score: value.score, source: value.source)
            }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.text < rhs.text
                }
                return lhs.score > rhs.score
            }
            .prefix(32)
            .map { $0 }

        let recentCommits = activeRecords
            .suffix(16)
            .compactMap { boundedCommit($0.acceptedText) }
            .suffix(8)

        let style = LexicalContextBuilder().acceptedStyleProfile(from: Array(recentCommits))
        let historyHash = Self.historyHash(records)
        return AIAcceptedLanguageSummary(
            generatedAt: generatedAt,
            historyHash: historyHash,
            acceptedCount: records.count,
            termProfile: terms,
            styleProfile: style,
            recentAcceptedCommits: Array(recentCommits),
            sourceSummary: [
                "accepted-ai-summary: terms=\(terms.count) commits=\(recentCommits.count) history=\(String(historyHash.prefix(8)))"
            ]
        )
    }

    private static func buildSchemaSummaries(
        records: [AIAcceptedLearningRecord],
        invalidatedAcceptIDs: Set<UUID>,
        invalidatedTextHashes: Set<String>,
        generatedAt: Date
    ) -> [String: AIAcceptedLanguageSummary] {
        Dictionary(
            uniqueKeysWithValues: Dictionary(grouping: records, by: \.schemaID).compactMap { schemaID, schemaRecords in
                guard let summary = buildSummary(
                    records: schemaRecords,
                    invalidatedAcceptIDs: invalidatedAcceptIDs,
                    invalidatedTextHashes: invalidatedTextHashes,
                    generatedAt: generatedAt
                ) else {
                    return nil
                }
                return (schemaID, summary)
            }
        )
    }

    private static func schemaSummaryChanged(
        _ previous: AIAcceptedLanguageSummary?,
        _ next: AIAcceptedLanguageSummary?
    ) -> Bool {
        previous?.historyHash != next?.historyHash
            || previous?.acceptedCount != next?.acceptedCount
            || previous?.termProfile != next?.termProfile
            || previous?.recentAcceptedCommits != next?.recentAcceptedCommits
    }

    private static func loadFeedbackInvalidations(
        from feedbackHistoryURL: URL?,
        decoder: JSONDecoder
    ) -> (acceptIDs: Set<UUID>, textHashes: Set<String>) {
        guard let feedbackHistoryURL,
              let data = try? readBoundedData(
                  at: feedbackHistoryURL,
                  limit: maximumAcceptedStoreFileByteCount
              ) else {
            return ([], [])
        }
        let decoded = decodeJSONLLines(
            AIAcceptedFeedbackRecord.self,
            from: data,
            decoder: decoder
        )
        return AIAcceptedFeedbackStore.invalidatedIdentifiers(from: decoded.records)
    }

    private static func summaryReadyEvents(
        from schemaSummaries: [String: AIAcceptedLanguageSummary],
        changedSchemaIDs: Set<String>
    ) -> [AIAcceptedLearningSummaryReadyEvent] {
        changedSchemaIDs.sorted().map { schemaID in
            if let summary = schemaSummaries[schemaID] {
                return AIAcceptedLearningSummaryReadyEvent(
                    schemaID: schemaID,
                    historyHash: summary.historyHash,
                    acceptedCount: summary.acceptedCount,
                    termCount: summary.termProfile.count,
                    recentCommitCount: summary.recentAcceptedCommits.count
                )
            }
            return AIAcceptedLearningSummaryReadyEvent(
                schemaID: schemaID,
                historyHash: "",
                acceptedCount: 0,
                termCount: 0,
                recentCommitCount: 0
            )
        }
    }

    private static func summary(
        _ summary: AIAcceptedLanguageSummary?,
        matches records: [AIAcceptedLearningRecord]
    ) -> Bool {
        guard !records.isEmpty else {
            return summary == nil
        }
        guard let summary else {
            return false
        }
        return summary.acceptedCount == records.count
            && summary.historyHash == historyHash(records)
    }

    private static func boundedCommit(_ text: String) -> String? {
        let clean = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        guard !clean.isEmpty,
              !TextProtection.containsSecretLikeContent(clean),
              !AIAcceptedTermExtractor.maskLevelZeroProtectedSpans(in: clean)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty else {
            return nil
        }
        if clean.count <= 48 {
            return clean
        }
        return String(clean.prefix(48)) + "..."
    }

    public static func historyHash(_ records: [AIAcceptedLearningRecord]) -> String {
        let joined = records.map(\.textHash).joined(separator: "\n")
        return SHA256.hash(data: Data(joined.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    public static func renderMarkdown(
        _ summary: AIAcceptedLanguageSummary,
        maxRecordCount: Int = defaultMaxRecordCount
    ) -> String {
        let clampedMaxRecordCount = max(1, maxRecordCount)
        let recordCountDescription = clampedMaxRecordCount == 1
            ? "1 record"
            : "\(clampedMaxRecordCount) records"
        var lines: [String] = [
            "# KnowType Accepted AI Learning",
            "",
            "This is a local summary of AI recommendations the user explicitly accepted. Retained history (a sliding window of the latest \(recordCountDescription)) stays local and is not injected into provider requests.",
            "",
            "## Stats",
            "- Accepted count: \(summary.acceptedCount)",
            "- History hash: \(summary.historyHash)",
            "- Generated at: \(ISO8601DateFormatter().string(from: summary.generatedAt))",
            "",
            "## Style",
            "- Register: \(summary.styleProfile.register)",
            "- Technical density: \(String(format: "%.2f", summary.styleProfile.technicalDensity))",
            "- Code switching ratio: \(String(format: "%.2f", summary.styleProfile.codeSwitchingRatio))",
            "- Punctuation style: \(summary.styleProfile.punctuationStyle)"
        ]
        if !summary.styleProfile.connectors.isEmpty {
            lines.append("- Connectors: \(summary.styleProfile.connectors.joined(separator: ", "))")
        }
        if !summary.styleProfile.endings.isEmpty {
            lines.append("- Common endings: \(summary.styleProfile.endings.joined(separator: ", "))")
        }
        lines.append("")
        lines.append("## Accepted Terms")
        if summary.termProfile.isEmpty {
            lines.append("- No accepted AI terms yet.")
        } else {
            for term in summary.termProfile {
                lines.append("- \(term.text) [\(term.source), \(String(format: "%.2f", term.score))]")
            }
        }
        lines.append("")
        lines.append("## Recent Accepted Commits")
        if summary.recentAcceptedCommits.isEmpty {
            lines.append("- No recent accepted AI commits yet.")
        } else {
            summary.recentAcceptedCommits.forEach { lines.append("- \($0)") }
        }
        lines.append("")
        lines.append("## Sources")
        summary.sourceSummary.forEach { lines.append("- \($0)") }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Persistence Helpers

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func loadRecordsFailOpen(
        from url: URL,
        decoder: JSONDecoder
    ) throws -> DecodedJSONLRecords<AIAcceptedLearningRecord> {
        let data: Data
        do {
            data = try readBoundedData(at: url, limit: maximumAcceptedStoreFileByteCount)
        } catch {
            if isStorageNoSuchFileError(error) {
                return DecodedJSONLRecords(records: [], corruptedLineCount: 0)
            }
            throw error
        }
        return decodeJSONLLines(AIAcceptedLearningRecord.self, from: data, decoder: decoder)
    }

    private static func loadSummary(
        from url: URL?,
        decoder: JSONDecoder
    ) -> AIAcceptedLanguageSummary? {
        guard let url,
              let data = try? readBoundedData(at: url, limit: maximumAcceptedStoreFileByteCount) else {
            return nil
        }
        return try? decoder.decode(AIAcceptedLanguageSummary.self, from: data)
    }

    private static func diskStateStamp(
        historyURL: URL,
        feedbackHistoryURL: URL?
    ) -> DiskStateStamp {
        DiskStateStamp(
            history: fileStatStamp(at: historyURL),
            clearMarker: acceptedLearningClearMarkerURL(historyURL: historyURL).flatMap(fileStatStamp(at:)),
            feedbackHistory: feedbackHistoryURL.flatMap(fileStatStamp(at:)),
            feedbackClearMarker: feedbackHistoryURL
                .flatMap { acceptedFeedbackClearMarkerURL(historyURL: $0) }
                .flatMap(fileStatStamp(at:))
        )
    }

    private static func writeRecords(
        _ records: [AIAcceptedLearningRecord],
        to url: URL,
        encoder: JSONEncoder,
        fileManager: FileManager
    ) throws {
        var buffer = Data()
        for record in records {
            let data = try encoder.encode(record)
            buffer.append(data)
            buffer.append(0x0A)
        }
        try secureAtomicWrite(buffer, to: url, fileManager: fileManager)
    }

    private func persistSummary(_ summary: AIAcceptedLanguageSummary?) throws {
        if let summary {
            if let summaryURL {
                try secureAtomicWrite(try Self.makeEncoder().encode(summary), to: summaryURL, fileManager: fileManager)
            }
            if let mirrorURL {
                try secureAtomicWrite(
                    Data(Self.renderMarkdown(summary, maxRecordCount: maxRecordCount).utf8),
                    to: mirrorURL,
                    fileManager: fileManager
                )
            }
            return
        }
        if let summaryURL, fileManager.fileExists(atPath: summaryURL.path) {
            try fileManager.removeItem(at: summaryURL)
        }
        if let mirrorURL, fileManager.fileExists(atPath: mirrorURL.path) {
            try fileManager.removeItem(at: mirrorURL)
        }
    }

    private static func defaultApplicationSupportAIDirectory(fileManager: FileManager) -> URL {
        let root = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )) ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return root
            .appendingPathComponent("KnowType", isDirectory: true)
            .appendingPathComponent("AI", isDirectory: true)
    }
}

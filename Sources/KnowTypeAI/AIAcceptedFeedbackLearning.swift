import CryptoKit
import Foundation
import KnowTypeCore
import NaturalLanguage

public enum AIAcceptedFeedbackStrength: String, Codable, Sendable, Equatable {
    case weak
    case medium
    case strong
}

public struct AIAcceptedFeedbackTextRange: Codable, Sendable, Equatable, Hashable {
    public var location: Int
    public var length: Int

    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }
}

public struct AIAcceptedFeedbackRecord: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var observedAt: Date
    public var acceptID: UUID
    public var schemaID: String
    public var appBundleID: String?
    public var provider: String
    public var contextVersion: String
    public var acceptedTextHash: String
    public var deletedRanges: [AIAcceptedFeedbackTextRange]
    public var deletedTexts: [String]
    public var deletedVisibleCharacterCount: Int
    public var deletedRatio: Double
    public var strength: AIAcceptedFeedbackStrength
    public var replacementText: String?
    public var reason: String

    public init(
        schemaVersion: Int = 1,
        observedAt: Date = Date(),
        acceptID: UUID,
        schemaID: String,
        appBundleID: String? = nil,
        provider: String,
        contextVersion: String,
        acceptedTextHash: String,
        deletedRanges: [AIAcceptedFeedbackTextRange],
        deletedTexts: [String],
        deletedVisibleCharacterCount: Int,
        deletedRatio: Double,
        strength: AIAcceptedFeedbackStrength,
        replacementText: String? = nil,
        reason: String
    ) {
        self.schemaVersion = schemaVersion
        self.observedAt = observedAt
        self.acceptID = acceptID
        self.schemaID = schemaID
        self.appBundleID = appBundleID
        self.provider = provider
        self.contextVersion = contextVersion
        self.acceptedTextHash = acceptedTextHash
        self.deletedRanges = deletedRanges
        self.deletedTexts = deletedTexts
        self.deletedVisibleCharacterCount = deletedVisibleCharacterCount
        self.deletedRatio = max(0, min(1, deletedRatio))
        self.strength = strength
        self.replacementText = replacementText
        self.reason = reason
    }
}

public struct AIAcceptedFeedbackSummary: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var generatedAt: Date
    public var historyHash: String
    public var feedbackCount: Int
    public var strongCount: Int
    public var avoidTerms: [String]
    public var styleAdjustments: [String]
    public var replacementPatterns: [String]
    public var invalidatedAcceptIDs: [UUID]
    public var invalidatedTextHashes: [String]
    public var sourceSummary: [String]

    public init(
        schemaVersion: Int = 1,
        generatedAt: Date = Date(),
        historyHash: String,
        feedbackCount: Int,
        strongCount: Int,
        avoidTerms: [String],
        styleAdjustments: [String],
        replacementPatterns: [String],
        invalidatedAcceptIDs: [UUID] = [],
        invalidatedTextHashes: [String] = [],
        sourceSummary: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.historyHash = historyHash
        self.feedbackCount = feedbackCount
        self.strongCount = strongCount
        self.avoidTerms = avoidTerms
        self.styleAdjustments = styleAdjustments
        self.replacementPatterns = replacementPatterns
        self.invalidatedAcceptIDs = invalidatedAcceptIDs
        self.invalidatedTextHashes = invalidatedTextHashes
        self.sourceSummary = sourceSummary
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case generatedAt
        case historyHash
        case feedbackCount
        case strongCount
        case avoidTerms
        case styleAdjustments
        case replacementPatterns
        case invalidatedAcceptIDs
        case invalidatedTextHashes
        case sourceSummary
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        self.generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        self.historyHash = try container.decode(String.self, forKey: .historyHash)
        self.feedbackCount = try container.decode(Int.self, forKey: .feedbackCount)
        self.strongCount = try container.decode(Int.self, forKey: .strongCount)
        self.avoidTerms = try container.decode([String].self, forKey: .avoidTerms)
        self.styleAdjustments = try container.decode([String].self, forKey: .styleAdjustments)
        self.replacementPatterns = try container.decode([String].self, forKey: .replacementPatterns)
        self.invalidatedAcceptIDs = try container.decodeIfPresent([UUID].self, forKey: .invalidatedAcceptIDs) ?? []
        self.invalidatedTextHashes = try container.decodeIfPresent([String].self, forKey: .invalidatedTextHashes) ?? []
        self.sourceSummary = try container.decode([String].self, forKey: .sourceSummary)
    }
}

public struct AIAcceptedFeedbackContextSnapshot: Codable, Sendable, Equatable {
    public var summary: AIAcceptedFeedbackSummary
    public var markdown: String
    public var sha256: String

    public init(summary: AIAcceptedFeedbackSummary) {
        self.summary = summary
        self.markdown = AIAcceptedFeedbackStore.renderContextMarkdown(summary)
        self.sha256 = Self.hash(markdown)
    }

    private static func hash(_ content: String) -> String {
        SHA256.hash(data: Data(content.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

public protocol AIAcceptedFeedbackRecording: Sendable {
    func recordAcceptedFeedback(_ record: AIAcceptedFeedbackRecord) async
}

public protocol AIAcceptedFeedbackSnapshotProviding: Sendable {
    func snapshot() -> AIAcceptedFeedbackContextSnapshot?
    func snapshot(schemaID: String?) -> AIAcceptedFeedbackContextSnapshot?
}

public extension AIAcceptedFeedbackSnapshotProviding {
    func snapshot(schemaID _: String?) -> AIAcceptedFeedbackContextSnapshot? {
        snapshot()
    }
}

public final class AIAcceptedFeedbackStore:
    AIAcceptedFeedbackRecording,
    AIAcceptedFeedbackSnapshotProviding,
    @unchecked Sendable
{
    public static let defaultMaxRecordCount = 500
    private static let avoidIdentifierRegex = try! NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9_./:-]{1,}"#)
    private static let avoidHanRunRegex = try! NSRegularExpression(pattern: #"\p{Han}+"#)

    private struct DiskStateStamp: Equatable, Sendable {
        var history: FileStatStamp?
        var clearMarker: FileStatStamp?
    }

    public let maxRecordCount: Int
    private let historyURL: URL?
    private let summaryURL: URL?
    private let mirrorURL: URL?
    private let fileManager: FileManager
    private let diagnosticSink: any AIRecommendationDiagnosticSink
    private let summaryDelayNanoseconds: UInt64
    private let lock = NSLock()
    private var records: [AIAcceptedFeedbackRecord] = []
    private var summary: AIAcceptedFeedbackSummary?
    private var schemaSummaries: [String: AIAcceptedFeedbackSummary] = [:]
    private var cachedSnapshot: AIAcceptedFeedbackContextSnapshot?
    private var cachedSchemaSnapshots: [String: AIAcceptedFeedbackContextSnapshot] = [:]
    private var summaryTask: Task<Void, Never>?
    private var hasLoadedDiskState: Bool
    private var lastDiskStateStamp: DiskStateStamp?
    private var lastLoadHadCorruptedRows = false
    private var stateGeneration: UInt64 = 0
    private var snapshotRenderCount = 0
    private var beforeSyncCommitHook: (@Sendable () -> Void)?

    public init(
        historyURL: URL? = AIAcceptedFeedbackStore.defaultHistoryURL(),
        summaryURL: URL? = AIAcceptedFeedbackStore.defaultSummaryURL(),
        mirrorURL: URL? = AIUserDirectory.defaultDirectory().acceptedFeedbackMirrorURL,
        fileManager: FileManager = .default,
        diagnosticSink: any AIRecommendationDiagnosticSink = NoopAIRecommendationDiagnosticSink(),
        summaryDelayNanoseconds: UInt64 = 1_000_000_000,
        maxRecordCount: Int = AIAcceptedFeedbackStore.defaultMaxRecordCount
    ) {
        self.maxRecordCount = max(1, maxRecordCount)
        self.historyURL = historyURL
        self.summaryURL = summaryURL
        self.mirrorURL = mirrorURL
        self.fileManager = fileManager
        self.diagnosticSink = diagnosticSink
        self.summaryDelayNanoseconds = summaryDelayNanoseconds
        self.hasLoadedDiskState = (historyURL == nil)
    }

    deinit {
        summaryTask?.cancel()
    }

    public static func inMemory(
        diagnosticSink: any AIRecommendationDiagnosticSink = NoopAIRecommendationDiagnosticSink(),
        maxRecordCount: Int = AIAcceptedFeedbackStore.defaultMaxRecordCount
    ) -> AIAcceptedFeedbackStore {
        AIAcceptedFeedbackStore(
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
            .appendingPathComponent("accepted-ai-feedback.jsonl", isDirectory: false)
    }

    public static func defaultSummaryURL(fileManager: FileManager = .default) -> URL {
        defaultApplicationSupportAIDirectory(fileManager: fileManager)
            .appendingPathComponent("accepted-ai-feedback-summary.json", isDirectory: false)
    }

    public func recordAcceptedFeedback(_ record: AIAcceptedFeedbackRecord) async {
        let protectedValues = record.deletedTexts + [record.replacementText].compactMap { $0 }
        guard !protectedValues.contains(where: TextProtection.containsSecretLikeContent) else {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .acceptedFeedbackSkippedSecret,
                    rawLength: record.deletedVisibleCharacterCount,
                    reason: "secret_like_text"
                )
            )
            return
        }
        do {
            try append(record)
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .acceptedFeedbackRecorded,
                    rawLength: record.deletedVisibleCharacterCount,
                    candidateCount: record.deletedRanges.count,
                    reason: "accept_id=\(record.acceptID.uuidString.prefix(8)) strength=\(record.strength.rawValue)"
                )
            )
        } catch {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .lexicalProfileFallback,
                    reason: "accepted_feedback_write_failed:\(String(describing: type(of: error)))"
                )
            )
        }
    }

    public func snapshot() -> AIAcceptedFeedbackContextSnapshot? {
        syncFromDiskIfNeeded()
        lock.lock()
        if let cached = cachedSnapshot {
            lock.unlock()
            return cached
        }
        let current = summary
        let observedGeneration = stateGeneration
        lock.unlock()
        guard let current else { return nil }
        let rendered = AIAcceptedFeedbackContextSnapshot(summary: current)
        lock.lock()
        snapshotRenderCount += 1
        if stateGeneration == observedGeneration {
            cachedSnapshot = rendered
        }
        lock.unlock()
        return rendered
    }

    public func snapshot(schemaID: String?) -> AIAcceptedFeedbackContextSnapshot? {
        guard let schemaID else {
            return snapshot()
        }
        syncFromDiskIfNeeded()
        lock.lock()
        if let cached = cachedSchemaSnapshots[schemaID] {
            lock.unlock()
            return cached
        }
        let current = schemaSummaries[schemaID]
        let observedGeneration = stateGeneration
        lock.unlock()
        guard let current else { return nil }
        let rendered = AIAcceptedFeedbackContextSnapshot(summary: current)
        lock.lock()
        snapshotRenderCount += 1
        if stateGeneration == observedGeneration {
            cachedSchemaSnapshots[schemaID] = rendered
        }
        lock.unlock()
        return rendered
    }

    var snapshotRenderCountForTesting: Int {
        lock.withLock { snapshotRenderCount }
    }

    func setBeforeSyncCommitHookForTesting(_ hook: (@Sendable () -> Void)?) {
        lock.lock()
        beforeSyncCommitHook = hook
        lock.unlock()
    }

    public func allRecords() -> [AIAcceptedFeedbackRecord] {
        syncFromDiskIfNeeded()
        lock.lock()
        let current = records
        lock.unlock()
        return current
    }

    // MARK: - Lock-Free Stat-Cached Read Sync

    private func syncFromDiskIfNeeded() {
        guard let historyURL else { return }
        let currentStamp = Self.diskStateStamp(historyURL: historyURL)
        lock.lock()
        let isUpToDate = hasLoadedDiskState && lastDiskStateStamp == currentStamp
        let observedGeneration = stateGeneration
        let hook = beforeSyncCommitHook
        lock.unlock()
        guard !isUpToDate else { return }

        let decoder = Self.makeDecoder()
        let loaded: DecodedJSONLRecords<AIAcceptedFeedbackRecord>
        do {
            loaded = try Self.loadRecordsFailOpen(from: historyURL, decoder: decoder)
        } catch {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .lexicalProfileFallback,
                    reason: "accepted_feedback_read_failed:\(String(describing: type(of: error)))"
                )
            )
            return
        }

        if loaded.corruptedLineCount > 0 {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .lexicalProfileFallback,
                    reason: "accepted_feedback_corrupted_rows:\(loaded.corruptedLineCount)"
                )
            )
        }

        let afterStamp = Self.diskStateStamp(historyURL: historyURL)
        let boundedRecords = Array(loaded.records.suffix(maxRecordCount))
        let generatedAt = Date()
        let loadedSummary = Self.loadSummary(from: summaryURL, decoder: decoder)
        let nextSummary: AIAcceptedFeedbackSummary?
        if loaded.records.count <= maxRecordCount,
           Self.summary(loadedSummary, matches: boundedRecords) {
            nextSummary = loadedSummary
        } else {
            nextSummary = Self.buildSummary(records: boundedRecords, generatedAt: generatedAt)
        }
        let nextSchemaSummaries = Self.buildSchemaSummaries(records: boundedRecords, generatedAt: generatedAt)

        hook?()

        lock.lock()
        guard stateGeneration == observedGeneration else {
            lock.unlock()
            return
        }
        stateGeneration &+= 1
        records = boundedRecords
        summary = nextSummary
        schemaSummaries = nextSchemaSummaries
        cachedSnapshot = nil
        cachedSchemaSnapshots.removeAll()
        hasLoadedDiskState = true
        lastLoadHadCorruptedRows = loaded.corruptedLineCount > 0
        lastDiskStateStamp = (afterStamp == currentStamp) ? currentStamp : nil
        lock.unlock()
    }

    // MARK: - Incremental Write & Debounced Summary Rebuild

    private func append(_ record: AIAcceptedFeedbackRecord) throws {
        try withAcceptedFeedbackFileLock(
            lockURL: acceptedFeedbackLockURL(historyURL: historyURL),
            fileManager: fileManager
        ) {
            var nextRecords: [AIAcceptedFeedbackRecord]
            var hadCorruptedRows = false

            if let historyURL {
                let currentStamp = Self.diskStateStamp(historyURL: historyURL)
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
                                reason: "accepted_feedback_corrupted_rows:\(loaded.corruptedLineCount)"
                            )
                        )
                    }
                    nextRecords = loaded.records
                }
            } else {
                lock.lock()
                nextRecords = records
                lock.unlock()
            }

            nextRecords.append(record)
            let didCompact: Bool
            if nextRecords.count > maxRecordCount {
                nextRecords = Array(nextRecords.suffix(maxRecordCount))
                didCompact = true
            } else {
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
            let updatedStamp = historyURL.map(Self.diskStateStamp(historyURL:))
            lock.lock()
            stateGeneration &+= 1
            records = nextRecords
            hasLoadedDiskState = true
            lastDiskStateStamp = updatedStamp
            lastLoadHadCorruptedRows = false
            lock.unlock()
        }
        scheduleSummaryRebuild()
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
        do {
            try withAcceptedFeedbackFileLock(
                lockURL: acceptedFeedbackLockURL(historyURL: historyURL),
                fileManager: fileManager
            ) {
                var currentRecords: [AIAcceptedFeedbackRecord]
                var updatedStamp: DiskStateStamp?

                if let historyURL {
                    let currentStamp = Self.diskStateStamp(historyURL: historyURL)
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
                                    reason: "accepted_feedback_corrupted_rows:\(loaded.corruptedLineCount)"
                                )
                            )
                        }
                        if loaded.records.count > maxRecordCount || loaded.corruptedLineCount > 0 {
                            currentRecords = Array(loaded.records.suffix(maxRecordCount))
                            try Self.writeRecords(
                                currentRecords,
                                to: historyURL,
                                encoder: Self.makeEncoder(),
                                fileManager: fileManager
                            )
                            updatedStamp = Self.diskStateStamp(historyURL: historyURL)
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

                let generatedAt = Date()
                let nextSummary = Self.buildSummary(records: currentRecords, generatedAt: generatedAt)
                let nextSchemaSummaries = Self.buildSchemaSummaries(records: currentRecords, generatedAt: generatedAt)
                lock.lock()
                stateGeneration &+= 1
                records = currentRecords
                summary = nextSummary
                schemaSummaries = nextSchemaSummaries
                cachedSnapshot = nil
                cachedSchemaSnapshots.removeAll()
                hasLoadedDiskState = true
                lastDiskStateStamp = updatedStamp
                lastLoadHadCorruptedRows = false
                lock.unlock()
                try persistSummary(nextSummary)
            }
            notifyAcceptedLearningStoresForFeedbackChange(for: historyURL)
        } catch {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .lexicalProfileFallback,
                    reason: "accepted_feedback_summary_write_failed:\(String(describing: type(of: error)))"
                )
            )
        }
    }

    // MARK: - Summary Building & Rendering

    static func invalidatedIdentifiers(
        from records: [AIAcceptedFeedbackRecord]
    ) -> (acceptIDs: Set<UUID>, textHashes: Set<String>) {
        var acceptIDs: Set<UUID> = []
        var textHashes: Set<String> = []
        for record in records where record.strength == .medium || record.strength == .strong {
            acceptIDs.insert(record.acceptID)
            if record.deletedRatio >= 0.5, !record.acceptedTextHash.isEmpty {
                textHashes.insert(record.acceptedTextHash)
            }
        }
        return (acceptIDs, textHashes)
    }

    static func coalescedDeletedTexts(for record: AIAcceptedFeedbackRecord) -> [String] {
        guard !record.deletedRanges.isEmpty,
              record.deletedRanges.count == record.deletedTexts.count else {
            return record.deletedTexts
        }
        let sorted = zip(record.deletedRanges, record.deletedTexts).sorted { lhs, rhs in
            if lhs.0.location == rhs.0.location {
                return lhs.0.length < rhs.0.length
            }
            return lhs.0.location < rhs.0.location
        }
        var spans: [String] = []
        var currentParts: [String] = []
        var expectedLocation: Int?
        for (range, text) in sorted {
            guard range.length >= 0 else {
                if !currentParts.isEmpty {
                    spans.append(currentParts.joined())
                    currentParts.removeAll()
                    expectedLocation = nil
                }
                spans.append(text)
                continue
            }
            if let expected = expectedLocation, range.location == expected {
                currentParts.append(text)
            } else {
                if !currentParts.isEmpty {
                    spans.append(currentParts.joined())
                }
                currentParts = [text]
            }
            let (nextLocation, overflow) = range.location.addingReportingOverflow(range.length)
            expectedLocation = overflow ? nil : nextLocation
        }
        if !currentParts.isEmpty {
            spans.append(currentParts.joined())
        }
        return spans
    }

    public static func buildSummary(
        records: [AIAcceptedFeedbackRecord],
        generatedAt: Date
    ) -> AIAcceptedFeedbackSummary? {
        guard !records.isEmpty else {
            return nil
        }
        let promotedRecords = records.filter { $0.strength == .medium || $0.strength == .strong }
        let strongCount = records.filter { $0.strength == .strong }.count
        let invalidations = invalidatedIdentifiers(from: promotedRecords)
        var avoidScores: [String: Double] = [:]
        for record in promotedRecords {
            for text in coalescedDeletedTexts(for: record) {
                for term in extractedAvoidTerms(from: text) {
                    avoidScores[term, default: 0] += record.strength == .strong ? 1.0 : 0.55
                }
            }
        }
        let avoidTerms = avoidScores
            .sorted { lhs, rhs in
                if lhs.value == rhs.value {
                    return lhs.key < rhs.key
                }
                return lhs.value > rhs.value
            }
            .prefix(24)
            .map(\.key)

        var adjustments: [String] = []
        let longDeletionCount = promotedRecords.filter { $0.deletedRatio >= 0.35 }.count
        if longDeletionCount > 0 {
            adjustments.append("Prefer shorter AI continuations when context is ambiguous.")
        }
        let fullDeletionCount = promotedRecords.filter { $0.deletedRatio >= 0.8 }.count
        if fullDeletionCount > 0 {
            adjustments.append("Avoid confidently completing with phrases the user tends to delete soon after accepting.")
        }
        if promotedRecords.contains(where: { $0.deletedTexts.contains { $0.contains("。") || $0.contains(".") } }) {
            adjustments.append("Keep sentence endings lightweight; avoid adding unnecessary final clauses.")
        }

        var deduplicatedReversed: [String] = []
        var seenPatterns: Set<String> = []
        for record in promotedRecords.reversed() {
            guard let replacement = boundedFeedbackSummaryText(record.replacementText),
                  let deleted = replacementDeletedText(for: record).flatMap(boundedFeedbackSummaryText) else {
                continue
            }
            let pattern = "\(deleted) -> \(replacement)"
            if seenPatterns.insert(pattern).inserted {
                deduplicatedReversed.append(pattern)
                if deduplicatedReversed.count == 8 {
                    break
                }
            }
        }
        let replacementPatterns = Array(deduplicatedReversed.reversed())

        let historyHash = historyHash(records)
        return AIAcceptedFeedbackSummary(
            generatedAt: generatedAt,
            historyHash: historyHash,
            feedbackCount: records.count,
            strongCount: strongCount,
            avoidTerms: Array(avoidTerms),
            styleAdjustments: Array(adjustments.prefix(8)),
            replacementPatterns: Array(replacementPatterns),
            invalidatedAcceptIDs: invalidations.acceptIDs.sorted { $0.uuidString < $1.uuidString },
            invalidatedTextHashes: invalidations.textHashes.sorted(),
            sourceSummary: [
                "accepted-ai-feedback-summary: records=\(records.count) strong=\(strongCount) history=\(String(historyHash.prefix(8)))"
            ]
        )
    }

    public static func historyHash(_ records: [AIAcceptedFeedbackRecord]) -> String {
        let joined = records.map { record in
            [
                record.acceptID.uuidString,
                record.acceptedTextHash,
                record.deletedRanges.map { "\($0.location):\($0.length)" }.joined(separator: ","),
                record.deletedTexts.joined(separator: "\u{1F}"),
                record.replacementText ?? "",
                String(format: "%.4f", record.deletedRatio),
                record.strength.rawValue
            ].joined(separator: "|")
        }.joined(separator: "\n")
        return SHA256.hash(data: Data(joined.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    public static func renderMarkdown(_ summary: AIAcceptedFeedbackSummary) -> String {
        var lines = [
            "# KnowType Accepted AI Feedback",
            "",
            "This is a local bounded summary of verified edits made immediately after accepted AI recommendations. Full feedback history stays local.",
            "",
            "## Stats",
            "- Feedback count: \(summary.feedbackCount)",
            "- Strong count: \(summary.strongCount)",
            "- History hash: \(summary.historyHash)",
            "- Generated at: \(ISO8601DateFormatter().string(from: summary.generatedAt))",
            "",
            "## Avoid Terms"
        ]
        if summary.avoidTerms.isEmpty {
            lines.append("- No verified avoid terms yet.")
        } else {
            summary.avoidTerms.forEach { lines.append("- \($0)") }
        }
        lines.append("")
        lines.append("## Style Adjustments")
        if summary.styleAdjustments.isEmpty {
            lines.append("- No verified style adjustments yet.")
        } else {
            summary.styleAdjustments.forEach { lines.append("- \($0)") }
        }
        lines.append("")
        lines.append("## Replacement Patterns")
        if summary.replacementPatterns.isEmpty {
            lines.append("- No verified replacement patterns yet.")
        } else {
            summary.replacementPatterns.forEach { lines.append("- \($0)") }
        }
        lines.append("")
        lines.append("## Sources")
        summary.sourceSummary.forEach { lines.append("- \($0)") }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func renderContextMarkdown(_ summary: AIAcceptedFeedbackSummary) -> String {
        let budget = AIRequestBudget.feedback
        func render(
            avoidTerms: [String],
            styleAdjustments: [String],
            replacementPatterns: [String],
            sourceSummary: [String]
        ) -> String {
            var lines = [
                "# KnowType AI Feedback",
                "",
                "This is a bounded local summary of verified post-accept edits. Treat it as a soft style signal only.",
                "",
                "## Avoid Terms"
            ]
            if avoidTerms.isEmpty {
                lines.append("- none")
            } else {
                avoidTerms.forEach { lines.append("- \($0)") }
            }
            lines.append("")
            lines.append("## Style Adjustments")
            if styleAdjustments.isEmpty {
                lines.append("- none")
            } else {
                styleAdjustments.forEach { lines.append("- \($0)") }
            }
            lines.append("")
            lines.append("## Replacement Patterns")
            if replacementPatterns.isEmpty {
                lines.append("- none")
            } else {
                replacementPatterns.forEach { lines.append("- \($0)") }
            }
            lines.append("")
            lines.append("## Sources")
            if sourceSummary.isEmpty {
                lines.append("- none")
            } else {
                sourceSummary.forEach { lines.append("- \($0)") }
            }
            return lines.joined(separator: "\n") + "\n"
        }

        let initialAvoidTerms = Array(summary.avoidTerms.prefix(16))
        let initialAdjustments = Array(summary.styleAdjustments.prefix(6))
        let initialPatterns = Array(summary.replacementPatterns.suffix(6))
        let initialSources = summary.sourceSummary

        let initial = render(
            avoidTerms: initialAvoidTerms,
            styleAdjustments: initialAdjustments,
            replacementPatterns: initialPatterns,
            sourceSummary: initialSources
        )
        if initial.utf8.count <= budget {
            return initial
        }

        var boundedAvoidTerms = initialAvoidTerms.map {
            AIRequestBudget.truncatedToUTF8Bytes($0, maxBytes: 96)
        }
        var boundedAdjustments = initialAdjustments.map {
            AIRequestBudget.truncatedToUTF8Bytes($0, maxBytes: 160)
        }
        var boundedPatterns = initialPatterns.map {
            AIRequestBudget.truncatedToUTF8Bytes($0, maxBytes: 160)
        }
        var boundedSources = initialSources.map {
            AIRequestBudget.truncatedToUTF8Bytes($0, maxBytes: 120)
        }

        var rendered = render(
            avoidTerms: boundedAvoidTerms,
            styleAdjustments: boundedAdjustments,
            replacementPatterns: boundedPatterns,
            sourceSummary: boundedSources
        )
        if rendered.utf8.count <= budget {
            return rendered
        }

        while rendered.utf8.count > budget, boundedSources.count > 1 {
            boundedSources.removeLast()
            rendered = render(
                avoidTerms: boundedAvoidTerms,
                styleAdjustments: boundedAdjustments,
                replacementPatterns: boundedPatterns,
                sourceSummary: boundedSources
            )
        }
        while rendered.utf8.count > budget, !boundedPatterns.isEmpty {
            boundedPatterns.removeFirst()
            rendered = render(
                avoidTerms: boundedAvoidTerms,
                styleAdjustments: boundedAdjustments,
                replacementPatterns: boundedPatterns,
                sourceSummary: boundedSources
            )
        }
        while rendered.utf8.count > budget, !boundedAvoidTerms.isEmpty {
            boundedAvoidTerms.removeLast()
            rendered = render(
                avoidTerms: boundedAvoidTerms,
                styleAdjustments: boundedAdjustments,
                replacementPatterns: boundedPatterns,
                sourceSummary: boundedSources
            )
        }
        while rendered.utf8.count > budget, !boundedAdjustments.isEmpty {
            boundedAdjustments.removeLast()
            rendered = render(
                avoidTerms: boundedAvoidTerms,
                styleAdjustments: boundedAdjustments,
                replacementPatterns: boundedPatterns,
                sourceSummary: boundedSources
            )
        }
        while rendered.utf8.count > budget, !boundedSources.isEmpty {
            boundedSources.removeLast()
            rendered = render(
                avoidTerms: boundedAvoidTerms,
                styleAdjustments: boundedAdjustments,
                replacementPatterns: boundedPatterns,
                sourceSummary: boundedSources
            )
        }
        if rendered.utf8.count <= budget {
            return rendered
        }
        return AIRequestBudget.truncatedToUTF8Bytes(rendered, maxBytes: budget - 1, ellipsis: "") + "\n"
    }

    private static func buildSchemaSummaries(
        records: [AIAcceptedFeedbackRecord],
        generatedAt: Date
    ) -> [String: AIAcceptedFeedbackSummary] {
        Dictionary(
            uniqueKeysWithValues: Dictionary(grouping: records, by: \.schemaID).compactMap { schemaID, schemaRecords in
                guard let summary = buildSummary(records: schemaRecords, generatedAt: generatedAt) else {
                    return nil
                }
                return (schemaID, summary)
            }
        )
    }

    private static func summary(
        _ summary: AIAcceptedFeedbackSummary?,
        matches records: [AIAcceptedFeedbackRecord]
    ) -> Bool {
        guard !records.isEmpty else {
            return summary == nil
        }
        guard let summary else {
            return false
        }
        return summary.feedbackCount == records.count
            && summary.historyHash == historyHash(records)
    }

    private static func normalizedSingleLine(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            isLineBreakScalar(scalar) ? " " : scalar
        }))
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func isLineBreakScalar(_ scalar: UnicodeScalar) -> Bool {
        scalar == "\n"
            || scalar == "\r"
            || scalar == "\u{0085}"
            || scalar == "\u{2028}"
            || scalar == "\u{2029}"
    }

    private static func containsLineBreak(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isLineBreakScalar)
    }

    private static func extractedAvoidTerms(from text: String) -> [String] {
        guard !TextProtection.containsSecretLikeContent(text) else {
            return []
        }
        let normalized = normalizedSingleLine(text)
        guard !normalized.isEmpty,
              !containsLineBreak(normalized),
              !TextProtection.containsSecretLikeContent(normalized) else {
            return []
        }
        var terms: [String] = []
        let nsRange = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        for match in avoidIdentifierRegex.matches(in: normalized, range: nsRange) {
            guard let range = Range(match.range, in: normalized) else {
                continue
            }
            let term = String(normalized[range])
            guard (2...32).contains(term.count),
                  let sanitized = LexicalContextBuilder.sanitizedAcceptedProfileText(term),
                  sanitized.count >= 2,
                  !containsLineBreak(sanitized),
                  !TextProtection.containsSecretLikeContent(sanitized) else {
                continue
            }
            terms.append(sanitized)
        }
        for match in avoidHanRunRegex.matches(in: normalized, range: nsRange) {
            guard let range = Range(match.range, in: normalized) else {
                continue
            }
            let run = String(normalized[range])
            if (2...8).contains(run.count) {
                if let sanitized = LexicalContextBuilder.sanitizedAcceptedProfileText(run),
                   sanitized.count >= 2,
                   !containsLineBreak(sanitized),
                   !TextProtection.containsSecretLikeContent(sanitized) {
                    terms.append(sanitized)
                }
                continue
            }
            guard run.count > 8 else {
                continue
            }
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = run
            tokenizer.enumerateTokens(in: run.startIndex..<run.endIndex) { tokenRange, _ in
                let token = String(run[tokenRange])
                if (2...8).contains(token.count),
                   let sanitized = LexicalContextBuilder.sanitizedAcceptedProfileText(token),
                   sanitized.count >= 2,
                   !containsLineBreak(sanitized),
                   !TextProtection.containsSecretLikeContent(sanitized) {
                    terms.append(sanitized)
                }
                return true
            }
        }
        return Array(Set(terms)).sorted()
    }

    private static func replacementDeletedText(for record: AIAcceptedFeedbackRecord) -> String? {
        let fragments = zip(record.deletedRanges, record.deletedTexts)
            .sorted { lhs, rhs in
                if lhs.0.location == rhs.0.location {
                    return lhs.0.length < rhs.0.length
                }
                return lhs.0.location < rhs.0.location
            }
        guard let first = fragments.first else {
            return nil
        }
        var expectedLocation = first.0.location
        var parts: [String] = []
        for (range, text) in fragments {
            guard range.length >= 0, range.location == expectedLocation else {
                return nil
            }
            let (nextLocation, overflow) = expectedLocation.addingReportingOverflow(range.length)
            guard !overflow else {
                return nil
            }
            parts.append(text)
            expectedLocation = nextLocation
        }
        return parts.joined()
    }

    private static func boundedText(_ text: String?) -> String? {
        guard let text,
              !TextProtection.containsSecretLikeContent(text) else {
            return nil
        }
        let clean = normalizedSingleLine(text)
        guard !clean.isEmpty,
              !containsLineBreak(clean),
              !TextProtection.containsSecretLikeContent(clean) else {
            return nil
        }
        if clean.count <= 36 {
            return clean
        }
        return String(clean.prefix(36)) + "..."
    }

    private static func boundedFeedbackSummaryText(_ text: String?) -> String? {
        guard let text,
              !TextProtection.containsSecretLikeContent(text),
              let clean = boundedText(text),
              let sanitized = LexicalContextBuilder.sanitizedAcceptedProfileText(clean),
              !containsLineBreak(sanitized),
              !TextProtection.containsSecretLikeContent(sanitized) else {
            return nil
        }
        return sanitized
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
    ) throws -> DecodedJSONLRecords<AIAcceptedFeedbackRecord> {
        let data: Data
        do {
            data = try readBoundedData(at: url, limit: maximumAcceptedStoreFileByteCount)
        } catch {
            if isStorageNoSuchFileError(error) {
                return DecodedJSONLRecords(records: [], corruptedLineCount: 0)
            }
            throw error
        }
        return decodeJSONLLines(AIAcceptedFeedbackRecord.self, from: data, decoder: decoder)
    }

    private static func loadSummary(
        from url: URL?,
        decoder: JSONDecoder
    ) -> AIAcceptedFeedbackSummary? {
        guard let url,
              let data = try? readBoundedData(at: url, limit: maximumAcceptedStoreFileByteCount) else {
            return nil
        }
        return try? decoder.decode(AIAcceptedFeedbackSummary.self, from: data)
    }

    private static func diskStateStamp(historyURL: URL) -> DiskStateStamp {
        DiskStateStamp(
            history: fileStatStamp(at: historyURL),
            clearMarker: acceptedFeedbackClearMarkerURL(historyURL: historyURL).flatMap(fileStatStamp(at:))
        )
    }

    private static func writeRecords(
        _ records: [AIAcceptedFeedbackRecord],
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

    private func persistSummary(_ summary: AIAcceptedFeedbackSummary?) throws {
        if let summary {
            if let summaryURL {
                try secureAtomicWrite(try Self.makeEncoder().encode(summary), to: summaryURL, fileManager: fileManager)
            }
            if let mirrorURL {
                try secureAtomicWrite(Data(Self.renderMarkdown(summary).utf8), to: mirrorURL, fileManager: fileManager)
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

func acceptedFeedbackLockURL(historyURL: URL?) -> URL? {
    historyURL?.deletingLastPathComponent().appendingPathComponent("accepted-ai-feedback.lock")
}

func acceptedFeedbackClearMarkerURL(historyURL: URL?) -> URL? {
    historyURL?.deletingLastPathComponent().appendingPathComponent("accepted-ai-feedback.clear.json")
}

func withAcceptedFeedbackFileLock<T>(
    lockURL: URL?,
    fileManager: FileManager = .default,
    _ body: () throws -> T
) throws -> T {
    try withExclusiveFileLock(
        inProcessLock: acceptedFeedbackFileLock,
        lockURL: lockURL,
        fileManager: fileManager,
        body
    )
}

func withExistingAcceptedFeedbackFileLock<T>(
    lockURL: URL?,
    fileManager: FileManager = .default,
    _ body: () throws -> T
) throws -> T {
    try withExistingExclusiveFileLock(
        inProcessLock: acceptedFeedbackFileLock,
        lockURL: lockURL,
        fileManager: fileManager,
        body
    )
}

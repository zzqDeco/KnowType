import Foundation

public struct AIAcceptedLearningMaintenanceStatus: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var action: String?
    public var history: AIAcceptedLearningHistoryStatus
    public var summary: AIAcceptedLearningSummaryStatus
    public var mirror: AIAcceptedLearningMirrorStatus
    public var feedback: AIAcceptedFeedbackMaintenanceStatus
    public var lexicalProfile: AIAcceptedLearningLexicalProfileStatus
    public var warnings: [String]
}

public struct AIAcceptedLearningHistoryStatus: Codable, Equatable, Sendable {
    public var path: String
    public var exists: Bool
    public var recordCount: Int
    public var historyHash: String?
    public var mtime: String?
}

public struct AIAcceptedLearningSummaryStatus: Codable, Equatable, Sendable {
    public var path: String
    public var exists: Bool
    public var acceptedCount: Int
    public var historyHash: String?
    public var termCount: Int
    public var recentCommitCount: Int
    public var generatedAt: String?
    public var mtime: String?
    public var isCurrentWithHistory: Bool
}

public struct AIAcceptedLearningMirrorStatus: Codable, Equatable, Sendable {
    public var path: String
    public var exists: Bool
    public var mtime: String?
}

public struct AIAcceptedLearningLexicalProfileStatus: Codable, Equatable, Sendable {
    public var jsonPath: String
    public var markdownPath: String
    public var jsonExists: Bool
    public var markdownExists: Bool
    public var containsAcceptedAISummary: Bool
    public var mtime: String?
}

public struct AIAcceptedFeedbackMaintenanceStatus: Codable, Equatable, Sendable {
    public var history: AIAcceptedFeedbackHistoryStatus
    public var summary: AIAcceptedFeedbackSummaryStatus
    public var mirror: AIAcceptedLearningMirrorStatus
}

public struct AIAcceptedFeedbackHistoryStatus: Codable, Equatable, Sendable {
    public var path: String
    public var exists: Bool
    public var recordCount: Int
    public var historyHash: String?
    public var mtime: String?
}

public struct AIAcceptedFeedbackSummaryStatus: Codable, Equatable, Sendable {
    public var path: String
    public var exists: Bool
    public var feedbackCount: Int
    public var strongCount: Int
    public var avoidTermCount: Int
    public var generatedAt: String?
    public var historyHash: String?
    public var mtime: String?
    public var isCurrentWithHistory: Bool
}

public struct AIAcceptedLearningMaintenance {
    public enum Error: LocalizedError, Equatable {
        case clearRequiresConfirmation
        case undecodableHistoryRows

        public var errorDescription: String? {
            switch self {
            case .clearRequiresConfirmation:
                return "clear requires --yes to delete accepted AI learning history"
            case .undecodableHistoryRows:
                return "rebuild refused: accepted AI learning history contains undecodable rows"
            }
        }
    }

    private struct ClearMarker: Codable {
        var schemaVersion: Int = 1
        var clearedAt: String
        var pendingEvictedCommitEntries: [String]?
    }

    public var historyURL: URL
    public var summaryURL: URL
    public var mirrorURL: URL
    public var feedbackHistoryURL: URL
    public var feedbackSummaryURL: URL
    public var feedbackMirrorURL: URL
    public var lexicalJSONURL: URL
    public var lexicalMarkdownURL: URL
    public var clearMarkerURL: URL
    public var evictedCommitsURL: URL
    public var feedbackClearMarkerURL: URL
    public var lockURL: URL
    public var maxRecordCount: Int {
        didSet {
            if maxRecordCount < 1 {
                maxRecordCount = 1
            }
        }
    }
    public var fileManager: FileManager

    public init(
        historyURL: URL = AIAcceptedLearningStore.defaultHistoryURL(),
        summaryURL: URL = AIAcceptedLearningStore.defaultSummaryURL(),
        mirrorURL: URL = AIUserDirectory.defaultDirectory().acceptedLearningMirrorURL,
        feedbackHistoryURL: URL = AIAcceptedFeedbackStore.defaultHistoryURL(),
        feedbackSummaryURL: URL = AIAcceptedFeedbackStore.defaultSummaryURL(),
        feedbackMirrorURL: URL = AIUserDirectory.defaultDirectory().acceptedFeedbackMirrorURL,
        lexicalJSONURL: URL = LexicalProfileStore.defaultJSONURL(),
        lexicalMarkdownURL: URL = AIUserDirectory.defaultDirectory().lexicalProfileURL,
        maxRecordCount: Int = AIAcceptedLearningStore.defaultMaxRecordCount,
        fileManager: FileManager = .default
    ) {
        self.historyURL = historyURL
        self.summaryURL = summaryURL
        self.mirrorURL = mirrorURL
        self.feedbackHistoryURL = feedbackHistoryURL
        self.feedbackSummaryURL = feedbackSummaryURL
        self.feedbackMirrorURL = feedbackMirrorURL
        self.lexicalJSONURL = lexicalJSONURL
        self.lexicalMarkdownURL = lexicalMarkdownURL
        self.clearMarkerURL = acceptedLearningClearMarkerURL(historyURL: historyURL)
            ?? historyURL.deletingLastPathComponent().appendingPathComponent("accepted-ai-learning.clear.json")
        self.evictedCommitsURL = acceptedLearningEvictedCommitsURL(historyURL: historyURL)
            ?? historyURL.deletingLastPathComponent().appendingPathComponent("accepted-ai-learning.evicted-commits.json")
        self.feedbackClearMarkerURL = acceptedFeedbackClearMarkerURL(historyURL: feedbackHistoryURL)
            ?? feedbackHistoryURL.deletingLastPathComponent().appendingPathComponent("accepted-ai-feedback.clear.json")
        self.lockURL = acceptedLearningLockURL(historyURL: historyURL)
            ?? historyURL.deletingLastPathComponent().appendingPathComponent("accepted-ai-learning.lock")
        self.maxRecordCount = max(1, maxRecordCount)
        self.fileManager = fileManager
    }

    public func status(action: String? = nil) -> AIAcceptedLearningMaintenanceStatus {
        let feedbackLockURL = acceptedFeedbackLockURL(historyURL: feedbackHistoryURL)
        let lexicalLockURL = lexicalProfileLockURL(
            jsonURL: lexicalJSONURL,
            markdownURL: lexicalMarkdownURL
        )
        let collectStatus: () -> AIAcceptedLearningMaintenanceStatus = {
            let effectiveMaxRecordCount = max(1, maxRecordCount)
            let loaded = loadRecords()
            let records = loaded.records
            let historyHash = records.isEmpty ? nil : AIAcceptedLearningStore.historyHash(records)
            let loadedSummary = loadSummary()
            let summary = loadedSummary.summary
            let historyExists = fileManager.fileExists(atPath: historyURL.path)
            let historyMtime = modificationDateString(historyURL)
            let summaryExists = loadedSummary.exists
            let summaryMtime = modificationDateString(summaryURL)
            let mirrorExists = fileManager.fileExists(atPath: mirrorURL.path)
            let mirrorMtime = modificationDateString(mirrorURL)

            let collectFeedback = {
                let loadedFeedback = loadFeedbackRecords()
                let feedbackRecords = loadedFeedback.records
                let feedbackHistoryHash = feedbackRecords.isEmpty
                    ? nil
                    : AIAcceptedFeedbackStore.historyHash(feedbackRecords)
                let loadedFeedbackSummary = loadFeedbackSummary()
                let feedbackSummary = loadedFeedbackSummary.summary
                let feedbackHistoryExists = fileManager.fileExists(atPath: feedbackHistoryURL.path)
                let feedbackHistoryMtime = modificationDateString(feedbackHistoryURL)
                let feedbackSummaryExists = loadedFeedbackSummary.exists
                let feedbackSummaryMtime = modificationDateString(feedbackSummaryURL)
                let feedbackMirrorExists = fileManager.fileExists(atPath: feedbackMirrorURL.path)
                let feedbackMirrorMtime = modificationDateString(feedbackMirrorURL)
                return (
                    loadedFeedback,
                    feedbackRecords,
                    feedbackHistoryHash,
                    feedbackSummary,
                    feedbackHistoryExists,
                    feedbackHistoryMtime,
                    feedbackSummaryExists,
                    feedbackSummaryMtime,
                    feedbackMirrorExists,
                    feedbackMirrorMtime
                )
            }
            let feedbackSnapshot = (try? withExistingAcceptedFeedbackFileLock(
                lockURL: feedbackLockURL,
                fileManager: fileManager,
                collectFeedback
            )) ?? collectFeedback()

            let collectLexical = {
                (
                    jsonExists: fileManager.fileExists(atPath: lexicalJSONURL.path),
                    markdownExists: fileManager.fileExists(atPath: lexicalMarkdownURL.path),
                    containsAcceptedAISummary: markdownContainsAcceptedAISummary(),
                    mtime: modificationDateString(lexicalMarkdownURL)
                )
            }
            let lexicalSnapshot = (try? withExistingLexicalProfileFileLock(
                lockURL: lexicalLockURL,
                fileManager: fileManager,
                collectLexical
            )) ?? collectLexical()

            let (
                loadedFeedback,
                feedbackRecords,
                feedbackHistoryHash,
                feedbackSummary,
                feedbackHistoryExists,
                feedbackHistoryMtime,
                feedbackSummaryExists,
                feedbackSummaryMtime,
                feedbackMirrorExists,
                feedbackMirrorMtime
            ) = feedbackSnapshot

            let summaryIsCurrent: Bool
            if records.isEmpty, !summaryExists {
                summaryIsCurrent = summary == nil
            } else {
                summaryIsCurrent = records.count <= effectiveMaxRecordCount
                    && summary?.acceptedCount == records.count
                    && summary?.historyHash == historyHash
            }

            var warnings = loaded.warnings + loadedFeedback.warnings
            if summaryExists, summary == nil {
                warnings.append("summary_unreadable")
            } else if !records.isEmpty, summary == nil {
                warnings.append("summary_missing")
            } else if !summaryIsCurrent {
                warnings.append("summary_stale")
            }

            let feedbackSummaryIsCurrent: Bool
            if feedbackRecords.isEmpty, !feedbackSummaryExists {
                feedbackSummaryIsCurrent = feedbackSummary == nil
            } else {
                feedbackSummaryIsCurrent = feedbackSummary?.feedbackCount == feedbackRecords.count
                    && feedbackSummary?.historyHash == feedbackHistoryHash
            }
            if feedbackSummaryExists, feedbackSummary == nil {
                warnings.append("feedback_summary_unreadable")
            } else if !feedbackRecords.isEmpty, feedbackSummary == nil {
                warnings.append("feedback_summary_missing")
            } else if !feedbackSummaryIsCurrent {
                warnings.append("feedback_summary_stale")
            }

            return AIAcceptedLearningMaintenanceStatus(
                schemaVersion: 1,
                action: action,
                history: AIAcceptedLearningHistoryStatus(
                    path: historyURL.path,
                    exists: historyExists,
                    recordCount: records.count,
                    historyHash: historyHash,
                    mtime: historyMtime
                ),
                summary: AIAcceptedLearningSummaryStatus(
                    path: summaryURL.path,
                    exists: summaryExists,
                    acceptedCount: summary?.acceptedCount ?? 0,
                    historyHash: summary?.historyHash,
                    termCount: summary?.termProfile.count ?? 0,
                    recentCommitCount: summary?.recentAcceptedCommits.count ?? 0,
                    generatedAt: summary.map { dateString($0.generatedAt) },
                    mtime: summaryMtime,
                    isCurrentWithHistory: summaryIsCurrent
                ),
                mirror: AIAcceptedLearningMirrorStatus(
                    path: mirrorURL.path,
                    exists: mirrorExists,
                    mtime: mirrorMtime
                ),
                feedback: AIAcceptedFeedbackMaintenanceStatus(
                    history: AIAcceptedFeedbackHistoryStatus(
                        path: feedbackHistoryURL.path,
                        exists: feedbackHistoryExists,
                        recordCount: feedbackRecords.count,
                        historyHash: feedbackHistoryHash,
                        mtime: feedbackHistoryMtime
                    ),
                    summary: AIAcceptedFeedbackSummaryStatus(
                        path: feedbackSummaryURL.path,
                        exists: feedbackSummaryExists,
                        feedbackCount: feedbackSummary?.feedbackCount ?? 0,
                        strongCount: feedbackSummary?.strongCount ?? 0,
                        avoidTermCount: feedbackSummary?.avoidTerms.count ?? 0,
                        generatedAt: feedbackSummary.map { dateString($0.generatedAt) },
                        historyHash: feedbackSummary?.historyHash,
                        mtime: feedbackSummaryMtime,
                        isCurrentWithHistory: feedbackSummaryIsCurrent
                    ),
                    mirror: AIAcceptedLearningMirrorStatus(
                        path: feedbackMirrorURL.path,
                        exists: feedbackMirrorExists,
                        mtime: feedbackMirrorMtime
                    )
                ),
                lexicalProfile: AIAcceptedLearningLexicalProfileStatus(
                    jsonPath: lexicalJSONURL.path,
                    markdownPath: lexicalMarkdownURL.path,
                    jsonExists: lexicalSnapshot.jsonExists,
                    markdownExists: lexicalSnapshot.markdownExists,
                    containsAcceptedAISummary: lexicalSnapshot.containsAcceptedAISummary,
                    mtime: lexicalSnapshot.mtime
                ),
                warnings: warnings
            )
        }
        return (try? withExistingAcceptedLearningFileLock(
            lockURL: lockURL,
            fileManager: fileManager,
            collectStatus
        )) ?? collectStatus()
    }

    @discardableResult
    public func rebuild() throws -> AIAcceptedLearningMaintenanceStatus {
        let effectiveMaxRecordCount = max(1, maxRecordCount)
        try withAcceptedLearningFileLock(lockURL: lockURL, fileManager: fileManager) {
            let loaded = try loadRecordsOrThrow()
            guard loaded.warnings.isEmpty else {
                throw Error.undecodableHistoryRows
            }
            let loadedRecords = loaded.records
            let records: [AIAcceptedLearningRecord]
            if loadedRecords.count > effectiveMaxRecordCount {
                let overflowCount = loadedRecords.count - effectiveMaxRecordCount
                try recordAcceptedLearningEvictedCommits(
                    Array(loadedRecords.prefix(overflowCount)),
                    historyURL: historyURL,
                    evictedCommitsURL: evictedCommitsURL,
                    fileManager: fileManager
                )
                records = Array(loadedRecords.suffix(effectiveMaxRecordCount))
                try writeHistoryRecords(records)
            } else {
                records = loadedRecords
            }
            let summary = AIAcceptedLearningStore.buildSummary(records: records, generatedAt: Date())
            if let summary {
                try atomicWrite(encode(summary), to: summaryURL)
                try atomicWrite(
                    Data(AIAcceptedLearningStore.renderMarkdown(summary, maxRecordCount: effectiveMaxRecordCount).utf8),
                    to: mirrorURL
                )
            } else {
                try removeIfExists(summaryURL)
                try removeIfExists(mirrorURL)
            }
            try withAcceptedFeedbackFileLock(
                lockURL: acceptedFeedbackLockURL(historyURL: feedbackHistoryURL),
                fileManager: fileManager
            ) {
                let loadedFeedback = try loadFeedbackRecordsOrThrow()
                guard loadedFeedback.warnings.isEmpty else {
                    throw Error.undecodableHistoryRows
                }
                let feedbackRecords = loadedFeedback.records
                let feedbackSummary = AIAcceptedFeedbackStore.buildSummary(records: feedbackRecords, generatedAt: Date())
                if let feedbackSummary {
                    try atomicWrite(encode(feedbackSummary), to: feedbackSummaryURL)
                    try atomicWrite(Data(AIAcceptedFeedbackStore.renderMarkdown(feedbackSummary).utf8), to: feedbackMirrorURL)
                } else {
                    try removeIfExists(feedbackSummaryURL)
                    try removeIfExists(feedbackMirrorURL)
                }
            }
        }
        synchronizePeerAcceptedLearningStores(for: historyURL)
        return status(action: "rebuilt")
    }

    @discardableResult
    public func clear(confirm: Bool) throws -> AIAcceptedLearningMaintenanceStatus {
        guard confirm else {
            throw Error.clearRequiresConfirmation
        }
        var didWriteClearMarkers = false
        defer {
            if didWriteClearMarkers {
                synchronizePeerAcceptedLearningStores(for: historyURL)
            }
        }
        try withAcceptedLearningFileLock(lockURL: lockURL, fileManager: fileManager) {
            let currentRecords = try loadRecordsOrThrow().records
            let acceptedCommitTexts = acceptedCommitTextVariants(from: currentRecords)
            let preClearEvictedEntries = Set(
                try loadAcceptedLearningEvictedCommitListOrThrow(
                    from: evictedCommitsURL,
                    fileManager: fileManager
                )
            )
            let pendingClearEntries = try pendingClearEvictedCommitEntries()
            let currentRecordDigests = acceptedLearningCommitDigestVariants(from: currentRecords)
            let evictedCommitEntries = pendingClearEntries
                .union(preClearEvictedEntries)
                .union(currentRecordDigests)
            // Persist scrub inputs before any ledger or history mutation.
            try atomicWrite(clearMarkerPayload(pendingEvictedCommitEntries: evictedCommitEntries), to: clearMarkerURL)
            didWriteClearMarkers = true
            if !currentRecords.isEmpty {
                try recordAcceptedLearningEvictedCommits(
                    currentRecords,
                    historyURL: historyURL,
                    evictedCommitsURL: evictedCommitsURL,
                    maxEntries: preClearEvictedEntries.count + currentRecordDigests.count,
                    fileManager: fileManager
                )
            }
            try removeIfExists(historyURL)
            try removeIfExists(summaryURL)
            try removeIfExists(mirrorURL)
            try withAcceptedFeedbackFileLock(
                lockURL: acceptedFeedbackLockURL(historyURL: feedbackHistoryURL),
                fileManager: fileManager
            ) {
                try removeIfExists(feedbackHistoryURL)
                try removeIfExists(feedbackSummaryURL)
                try removeIfExists(feedbackMirrorURL)
                try atomicWrite(clearMarkerPayload(), to: feedbackClearMarkerURL)
            }
            try scrubAcceptedAIFromLexicalProfile(
                acceptedCommitTexts: acceptedCommitTexts,
                evictedCommitEntries: evictedCommitEntries
            )
            try removeIfExists(evictedCommitsURL)
            try atomicWrite(clearMarkerPayload(), to: clearMarkerURL)
        }
        return status(action: "cleared")
    }

    private func loadRecordsOrThrow() throws -> (records: [AIAcceptedLearningRecord], warnings: [String]) {
        let data: Data
        do {
            data = try Data(contentsOf: historyURL)
        } catch {
            if isAcceptedLearningNoSuchFileError(error) || !fileManager.fileExists(atPath: historyURL.path) {
                return ([], [])
            }
            throw error
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var records: [AIAcceptedLearningRecord] = []
        var invalidLineCount = 0
        for row in splitJSONLLines(in: data) {
            guard let record = try? decoder.decode(AIAcceptedLearningRecord.self, from: row) else {
                invalidLineCount += 1
                continue
            }
            records.append(record)
        }

        let warnings = invalidLineCount > 0 ? ["invalid_history_lines:\(invalidLineCount)"] : []
        return (records, warnings)
    }

    private func loadRecords() -> (records: [AIAcceptedLearningRecord], warnings: [String]) {
        (try? loadRecordsOrThrow()) ?? ([], [])
    }

    private func loadSummary() -> (exists: Bool, summary: AIAcceptedLanguageSummary?) {
        let exists = fileManager.fileExists(atPath: summaryURL.path)
        guard let data = try? Data(contentsOf: summaryURL) else {
            return (exists, nil)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (exists, try? decoder.decode(AIAcceptedLanguageSummary.self, from: data))
    }

    private func loadFeedbackRecordsOrThrow() throws -> (records: [AIAcceptedFeedbackRecord], warnings: [String]) {
        let data: Data
        do {
            data = try Data(contentsOf: feedbackHistoryURL)
        } catch {
            if isAcceptedLearningNoSuchFileError(error) || !fileManager.fileExists(atPath: feedbackHistoryURL.path) {
                return ([], [])
            }
            throw error
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var records: [AIAcceptedFeedbackRecord] = []
        var invalidLineCount = 0
        for row in splitJSONLLines(in: data) {
            guard let record = try? decoder.decode(AIAcceptedFeedbackRecord.self, from: row) else {
                invalidLineCount += 1
                continue
            }
            records.append(record)
        }

        let warnings = invalidLineCount > 0 ? ["invalid_feedback_history_lines:\(invalidLineCount)"] : []
        return (records, warnings)
    }

    private func loadFeedbackRecords() -> (records: [AIAcceptedFeedbackRecord], warnings: [String]) {
        (try? loadFeedbackRecordsOrThrow()) ?? ([], [])
    }

    private func loadFeedbackSummary() -> (exists: Bool, summary: AIAcceptedFeedbackSummary?) {
        let exists = fileManager.fileExists(atPath: feedbackSummaryURL.path)
        guard let data = try? Data(contentsOf: feedbackSummaryURL) else {
            return (exists, nil)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (exists, try? decoder.decode(AIAcceptedFeedbackSummary.self, from: data))
    }

    private func markdownContainsAcceptedAISummary() -> Bool {
        guard let content = try? String(contentsOf: lexicalMarkdownURL, encoding: .utf8) else {
            return false
        }
        for rawLine in content.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let trimmedCR = line.hasSuffix("\r") ? line.dropLast() : Substring(line)
            if trimmedCR.hasPrefix("- accepted-ai-summary:") {
                return true
            }
        }
        return false
    }

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }

    private func writeHistoryRecords(_ records: [AIAcceptedLearningRecord]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var buffer = Data()
        for record in records {
            let data = try encoder.encode(record)
            buffer.append(data)
            buffer.append(0x0A)
        }
        try atomicWrite(buffer, to: historyURL)
    }

    private func atomicWrite(_ data: Data, to url: URL) throws {
        try secureAtomicWrite(data, to: url, fileManager: fileManager)
    }

    private func removeIfExists(_ url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else {
            return
        }
        try fileManager.removeItem(at: url)
    }

    private func pendingClearEvictedCommitEntries() throws -> Set<String> {
        let data: Data
        do {
            data = try Data(contentsOf: clearMarkerURL)
        } catch {
            if isAcceptedLearningNoSuchFileError(error) || !fileManager.fileExists(atPath: clearMarkerURL.path) {
                return []
            }
            throw error
        }
        let marker = try JSONDecoder().decode(ClearMarker.self, from: data)
        return Set(marker.pendingEvictedCommitEntries ?? [])
    }

    private func clearMarkerPayload(pendingEvictedCommitEntries: Set<String> = []) throws -> Data {
        try encode(ClearMarker(
            clearedAt: dateString(Date()),
            pendingEvictedCommitEntries: pendingEvictedCommitEntries.isEmpty
                ? nil
                : pendingEvictedCommitEntries.sorted()
        ))
    }

    private func scrubAcceptedAIFromLexicalProfile(
        acceptedCommitTexts: Set<String>,
        evictedCommitEntries: Set<String>
    ) throws {
        let lexicalLockURL = lexicalProfileLockURL(
            jsonURL: lexicalJSONURL,
            markdownURL: lexicalMarkdownURL
        )
        let hasLexicalFilesOrLock = try withExistingLexicalProfileFileLock(
            lockURL: lexicalLockURL,
            fileManager: fileManager
        ) {
            fileManager.fileExists(atPath: lexicalJSONURL.path)
                || fileManager.fileExists(atPath: lexicalMarkdownURL.path)
                || (lexicalLockURL.map { fileManager.fileExists(atPath: $0.path) } ?? false)
        }
        guard hasLexicalFilesOrLock else {
            return
        }
        try withLexicalProfileFileLock(
            lockURL: lexicalLockURL,
            fileManager: fileManager
        ) {
            try scrubAcceptedAIFromLexicalProfileLocked(
                acceptedCommitTexts: acceptedCommitTexts,
                evictedCommitEntries: evictedCommitEntries
            )
        }
    }

    private func scrubAcceptedAIFromLexicalProfileLocked(
        acceptedCommitTexts: Set<String>,
        evictedCommitEntries: Set<String>
    ) throws {
        guard fileManager.fileExists(atPath: lexicalJSONURL.path) else {
            if fileManager.fileExists(atPath: lexicalMarkdownURL.path) {
                try scrubAcceptedAIFromLexicalMarkdownOnly(
                    acceptedCommitTexts: acceptedCommitTexts,
                    evictedCommitEntries: evictedCommitEntries
                )
            }
            return
        }
        let data: Data
        do {
            data = try Data(contentsOf: lexicalJSONURL)
        } catch {
            if fileManager.fileExists(atPath: lexicalMarkdownURL.path) {
                try? scrubAcceptedAIFromLexicalMarkdownOnly(
                    acceptedCommitTexts: acceptedCommitTexts,
                    evictedCommitEntries: evictedCommitEntries
                )
            }
            throw error
        }
        if let jsonObject = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           jsonObject.isEmpty {
            if fileManager.fileExists(atPath: lexicalMarkdownURL.path) {
                try scrubAcceptedAIFromLexicalMarkdownOnly(
                    acceptedCommitTexts: acceptedCommitTexts,
                    evictedCommitEntries: evictedCommitEntries
                )
            }
            return
        }
        let profile: PersistentLexicalProfile
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            profile = try decoder.decode(PersistentLexicalProfile.self, from: data)
        } catch {
            if fileManager.fileExists(atPath: lexicalMarkdownURL.path) {
                try? scrubAcceptedAIFromLexicalMarkdownOnly(
                    acceptedCommitTexts: acceptedCommitTexts,
                    evictedCommitEntries: evictedCommitEntries
                )
            }
            throw error
        }

        let hadAcceptedSource = profile.lexicalContext.sourceSummary.contains {
            $0.hasPrefix("accepted-ai")
        } || profile.lexicalContext.terms.contains { $0.source == "accepted-ai" }
        let scrubbedRecentCommits = profile.lexicalContext.recentCommits.filter {
            !matchesAcceptedCommit(
                $0,
                acceptedCommitTexts: acceptedCommitTexts,
                evictedCommitEntries: evictedCommitEntries
            )
        }
        let hadMatchingRecentCommit = scrubbedRecentCommits.count != profile.lexicalContext.recentCommits.count
        guard hadAcceptedSource || hadMatchingRecentCommit else {
            if fileManager.fileExists(atPath: lexicalMarkdownURL.path) {
                try scrubAcceptedAIFromLexicalMarkdownOnly(
                    acceptedCommitTexts: acceptedCommitTexts,
                    evictedCommitEntries: evictedCommitEntries
                )
            }
            return
        }
        let scrubbedContext = LexicalContextSnapshot(
            terms: profile.lexicalContext.terms.filter { $0.source != "accepted-ai" },
            recentCommits: scrubbedRecentCommits,
            toneProfile: profile.lexicalContext.toneProfile,
            sourceSummary: profile.lexicalContext.sourceSummary.filter { !$0.hasPrefix("accepted-ai") }
        )
        let scrubbedProfile = PersistentLexicalProfile(
            generatedAt: Date(),
            schemaID: profile.schemaID,
            rimeSnapshotPath: profile.rimeSnapshotPath,
            rimeSnapshotModifiedAt: profile.rimeSnapshotModifiedAt,
            lexicalContext: scrubbedContext
        )
        try atomicWrite(encode(scrubbedProfile), to: lexicalJSONURL)
        try atomicWrite(Data(scrubbedContext.markdown.utf8), to: lexicalMarkdownURL)
    }

    private func scrubAcceptedAIFromLexicalMarkdownOnly(
        acceptedCommitTexts: Set<String>,
        evictedCommitEntries: Set<String>
    ) throws {
        guard fileManager.fileExists(atPath: lexicalMarkdownURL.path) else {
            return
        }
        let content: String
        do {
            content = try String(contentsOf: lexicalMarkdownURL, encoding: .utf8)
        } catch {
            if isAcceptedLearningNoSuchFileError(error) || !fileManager.fileExists(atPath: lexicalMarkdownURL.path) {
                return
            }
            throw error
        }

        enum MarkdownSection {
            case header
            case recentTerms
            case recentCommits
            case sources
            case other
        }

        let normalizedContent = content.replacingOccurrences(of: "\r\n", with: "\n")
        let hadTrailingNewline = normalizedContent.hasSuffix("\n")
        let stripped = hadTrailingNewline ? String(normalizedContent.dropLast()) : normalizedContent
        let lines = stripped.isEmpty
            ? []
            : stripped.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var output: [String] = []
        var section: MarkdownSection = .header
        var didModify = false
        var removedInSection = false
        var remainingItemsInSection = 0

        func finalizeSectionIfNeeded(beforeHeading: Bool) {
            guard removedInSection, remainingItemsInSection == 0 else { return }
            let placeholder: String?
            switch section {
            case .recentTerms:
                placeholder = "- No stable terms yet."
            case .recentCommits:
                placeholder = "- No recent committed text yet."
            case .sources:
                placeholder = "- none"
            case .header, .other:
                placeholder = nil
            }
            guard let placeholder else { return }
            var trailingBlanks = 0
            while output.last == "" {
                output.removeLast()
                trailingBlanks += 1
            }
            output.append(placeholder)
            if beforeHeading {
                for _ in 0..<max(1, trailingBlanks) {
                    output.append("")
                }
            } else if trailingBlanks > 0 {
                for _ in 0..<trailingBlanks {
                    output.append("")
                }
            }
        }

        for line in lines {
            let trimmedCR = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if trimmedCR.hasPrefix("## ") {
                finalizeSectionIfNeeded(beforeHeading: true)
                switch trimmedCR {
                case "## Recent Terms":
                    section = .recentTerms
                case "## Recent Commits":
                    section = .recentCommits
                case "## Sources":
                    section = .sources
                default:
                    section = .other
                }
                removedInSection = false
                remainingItemsInSection = 0
                output.append(line)
                continue
            }

            switch section {
            case .recentTerms:
                if trimmedCR.hasPrefix("- ") {
                    if Self.isAcceptedAITermMarkdownLine(trimmedCR) {
                        didModify = true
                        removedInSection = true
                        continue
                    }
                    remainingItemsInSection += 1
                }
            case .recentCommits:
                if trimmedCR.hasPrefix("- ") {
                    let commit = String(trimmedCR.dropFirst(2))
                    if matchesAcceptedCommit(
                        commit,
                        acceptedCommitTexts: acceptedCommitTexts,
                        evictedCommitEntries: evictedCommitEntries
                    ) {
                        didModify = true
                        removedInSection = true
                        continue
                    }
                    remainingItemsInSection += 1
                }
            case .sources:
                if trimmedCR.hasPrefix("- ") {
                    if Self.isAcceptedAISourceMarkdownLine(trimmedCR, allowAnyAcceptedAIPrefix: true) {
                        didModify = true
                        removedInSection = true
                        continue
                    }
                    remainingItemsInSection += 1
                }
            case .header:
                if Self.isAcceptedAISourceMarkdownLine(trimmedCR, allowAnyAcceptedAIPrefix: false) {
                    didModify = true
                    removedInSection = true
                    continue
                }
            case .other:
                break
            }
            output.append(line)
        }
        finalizeSectionIfNeeded(beforeHeading: false)

        guard didModify else {
            return
        }
        let rendered = output.isEmpty ? "" : output.joined(separator: "\n") + "\n"
        try atomicWrite(Data(rendered.utf8), to: lexicalMarkdownURL)
    }

    private static func isAcceptedAITermMarkdownLine(_ line: String) -> Bool {
        guard line.hasPrefix("- "), line.hasSuffix("]") else {
            return false
        }
        guard let bracketRange = line.range(of: " [", options: .backwards) else {
            return false
        }
        let metadata = line[bracketRange.upperBound..<line.index(before: line.endIndex)]
        return metadata.hasPrefix("accepted-ai,") || metadata == "accepted-ai"
    }

    private static func isAcceptedAISourceMarkdownLine(
        _ line: String,
        allowAnyAcceptedAIPrefix: Bool
    ) -> Bool {
        if allowAnyAcceptedAIPrefix {
            return line.hasPrefix("- accepted-ai")
        }
        return line.hasPrefix("- accepted-ai:") || line.hasPrefix("- accepted-ai-summary:")
    }

    private func matchesAcceptedCommit(
        _ text: String,
        acceptedCommitTexts: Set<String>,
        evictedCommitEntries: Set<String>
    ) -> Bool {
        let normalized = normalizedCommitText(text)
        guard !normalized.isEmpty else {
            return false
        }
        if acceptedCommitTexts.contains(normalized) || evictedCommitEntries.contains(normalized) {
            return true
        }
        return evictedCommitEntries.contains(acceptedLearningCommitTextDigest(normalized))
    }

    private func acceptedCommitTextVariants(from records: [AIAcceptedLearningRecord]) -> Set<String> {
        Set(
            records.flatMap { record in
                let clean = normalizedCommitText(record.acceptedText)
                guard !clean.isEmpty else {
                    return [String]()
                }
                if clean.count <= 48 {
                    return [clean]
                }
                return [clean, String(clean.prefix(48)) + "..."]
            }
        )
    }

    private func normalizedCommitText(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private func modificationDateString(_ url: URL) -> String? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let date = attributes[.modificationDate] as? Date else {
            return nil
        }
        return dateString(date)
    }

    private func dateString(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}

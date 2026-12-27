import Darwin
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
    public var readError: String?

    public init(
        path: String,
        exists: Bool,
        recordCount: Int,
        historyHash: String? = nil,
        mtime: String? = nil,
        readError: String? = nil
    ) {
        self.path = path
        self.exists = exists
        self.recordCount = recordCount
        self.historyHash = historyHash
        self.mtime = mtime
        self.readError = readError
    }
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
    public var readError: String?

    public init(
        path: String,
        exists: Bool,
        recordCount: Int,
        historyHash: String? = nil,
        mtime: String? = nil,
        readError: String? = nil
    ) {
        self.path = path
        self.exists = exists
        self.recordCount = recordCount
        self.historyHash = historyHash
        self.mtime = mtime
        self.readError = readError
    }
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

        public var errorDescription: String? {
            switch self {
            case .clearRequiresConfirmation:
                return "clear requires --yes to delete accepted AI learning history"
            }
        }
    }

    private struct ClearMarker: Codable {
        var schemaVersion: Int = 1
        var clearedAt: String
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
        applicationSupportDirectory supportURL: URL,
        maxRecordCount: Int = AIAcceptedLearningStore.defaultMaxRecordCount,
        fileManager: FileManager = .default
    ) {
        let aiDirectory = AIUserDirectory.forApplicationSupportDirectory(supportURL)
        self.init(
            historyURL: aiDirectory.rootURL.appendingPathComponent("accepted-ai-learning.jsonl", isDirectory: false),
            summaryURL: aiDirectory.rootURL.appendingPathComponent("accepted-ai-summary.json", isDirectory: false),
            mirrorURL: aiDirectory.acceptedLearningMirrorURL,
            feedbackHistoryURL: aiDirectory.rootURL.appendingPathComponent("accepted-ai-feedback.jsonl", isDirectory: false),
            feedbackSummaryURL: aiDirectory.rootURL.appendingPathComponent("accepted-ai-feedback-summary.json", isDirectory: false),
            feedbackMirrorURL: aiDirectory.acceptedFeedbackMirrorURL,
            lexicalJSONURL: aiDirectory.rootURL.appendingPathComponent("lexical-profile.json", isDirectory: false),
            lexicalMarkdownURL: aiDirectory.lexicalProfileURL,
            maxRecordCount: maxRecordCount,
            fileManager: fileManager
        )
    }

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
            if loaded.readError != nil {
                summaryIsCurrent = false
            } else if records.isEmpty, !summaryExists {
                summaryIsCurrent = summary == nil
            } else {
                summaryIsCurrent = records.count <= effectiveMaxRecordCount
                    && summary?.acceptedCount == records.count
                    && summary?.historyHash == historyHash
            }

            var warnings = loaded.warnings + loadedFeedback.warnings
            if summaryExists, summary == nil {
                warnings.append("summary_unreadable")
            } else if loaded.readError == nil {
                if !records.isEmpty, summary == nil {
                    warnings.append("summary_missing")
                } else if !summaryIsCurrent {
                    warnings.append("summary_stale")
                }
            }

            let feedbackSummaryIsCurrent: Bool
            if loadedFeedback.readError != nil {
                feedbackSummaryIsCurrent = false
            } else if feedbackRecords.isEmpty, !feedbackSummaryExists {
                feedbackSummaryIsCurrent = feedbackSummary == nil
            } else {
                feedbackSummaryIsCurrent = feedbackRecords.count <= effectiveMaxRecordCount
                    && feedbackSummary?.feedbackCount == feedbackRecords.count
                    && feedbackSummary?.historyHash == feedbackHistoryHash
            }
            if feedbackSummaryExists, feedbackSummary == nil {
                warnings.append("feedback_summary_unreadable")
            } else if loadedFeedback.readError == nil {
                if !feedbackRecords.isEmpty, feedbackSummary == nil {
                    warnings.append("feedback_summary_missing")
                } else if !feedbackSummaryIsCurrent {
                    warnings.append("feedback_summary_stale")
                }
            }

            return AIAcceptedLearningMaintenanceStatus(
                schemaVersion: 1,
                action: action,
                history: AIAcceptedLearningHistoryStatus(
                    path: historyURL.path,
                    exists: historyExists,
                    recordCount: records.count,
                    historyHash: historyHash,
                    mtime: historyMtime,
                    readError: loaded.readError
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
                        mtime: feedbackHistoryMtime,
                        readError: loadedFeedback.readError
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
        var rebuildWarnings: [String] = []

        try withAcceptedLearningFileLock(lockURL: lockURL, fileManager: fileManager) {
            let loaded = try loadRecordsOrThrow()
            let extractor = AIAcceptedTermExtractor()
            let retainedRecords: [AIAcceptedLearningRecord]
            var needsHistoryRewrite = false
            if loaded.corruptedLineCount > 0 || loaded.records.count > effectiveMaxRecordCount {
                retainedRecords = Array(loaded.records.suffix(effectiveMaxRecordCount))
                needsHistoryRewrite = true
                if loaded.corruptedLineCount > 0 {
                    rebuildWarnings.append("skipped_invalid_history_lines:\(loaded.corruptedLineCount)")
                }
            } else {
                retainedRecords = loaded.records
            }

            var records = retainedRecords
            for index in records.indices {
                let reextracted = extractor.extractTerms(from: records[index].acceptedText)
                if records[index].extractedTerms != reextracted {
                    records[index].extractedTerms = reextracted
                    needsHistoryRewrite = true
                }
            }
            if needsHistoryRewrite {
                try writeHistoryRecords(records)
            }

            let invalidations = try withAcceptedFeedbackFileLock(
                lockURL: acceptedFeedbackLockURL(historyURL: feedbackHistoryURL),
                fileManager: fileManager
            ) { () -> (acceptIDs: Set<UUID>, textHashes: Set<String>) in
                let loadedFeedback = try loadFeedbackRecordsOrThrow()
                let feedbackRecords: [AIAcceptedFeedbackRecord]
                if loadedFeedback.corruptedLineCount > 0 || loadedFeedback.records.count > effectiveMaxRecordCount {
                    feedbackRecords = Array(loadedFeedback.records.suffix(effectiveMaxRecordCount))
                    try writeFeedbackRecords(feedbackRecords)
                    if loadedFeedback.corruptedLineCount > 0 {
                        rebuildWarnings.append("skipped_invalid_feedback_history_lines:\(loadedFeedback.corruptedLineCount)")
                    }
                } else {
                    feedbackRecords = loadedFeedback.records
                }

                let feedbackSummary = AIAcceptedFeedbackStore.buildSummary(records: feedbackRecords, generatedAt: Date())
                if let feedbackSummary {
                    try atomicWrite(encode(feedbackSummary), to: feedbackSummaryURL)
                    try atomicWrite(
                        Data(AIAcceptedFeedbackStore.renderMarkdown(feedbackSummary).utf8),
                        to: feedbackMirrorURL
                    )
                } else {
                    try removeIfExists(feedbackSummaryURL)
                    try removeIfExists(feedbackMirrorURL)
                }
                return AIAcceptedFeedbackStore.invalidatedIdentifiers(from: feedbackRecords)
            }

            let summary = AIAcceptedLearningStore.buildSummary(
                records: records,
                invalidatedAcceptIDs: invalidations.acceptIDs,
                invalidatedTextHashes: invalidations.textHashes,
                generatedAt: Date()
            )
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

            try removeDerivedLexicalProfileCache()
        }
        synchronizePeerAcceptedLearningStores(for: historyURL)
        var result = status(action: "rebuilt")
        result.warnings.append(contentsOf: rebuildWarnings)
        return result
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
            try removeIfExists(historyURL)
            try removeIfExists(summaryURL)
            try removeIfExists(mirrorURL)
            let legacyEvictedURL = historyURL
                .deletingLastPathComponent()
                .appendingPathComponent("accepted-ai-learning.evicted-commits.json")
            try? removeIfExists(legacyEvictedURL)
            try atomicWrite(clearMarkerPayload(), to: clearMarkerURL)
            didWriteClearMarkers = true

            try withAcceptedFeedbackFileLock(
                lockURL: acceptedFeedbackLockURL(historyURL: feedbackHistoryURL),
                fileManager: fileManager
            ) {
                try removeIfExists(feedbackHistoryURL)
                try removeIfExists(feedbackSummaryURL)
                try removeIfExists(feedbackMirrorURL)
                try atomicWrite(clearMarkerPayload(), to: feedbackClearMarkerURL)
            }

            try removeDerivedLexicalProfileCache()
        }
        return status(action: "cleared")
    }

    // MARK: - Private Helpers

    private func loadRecordsOrThrow() throws -> (
        records: [AIAcceptedLearningRecord],
        corruptedLineCount: Int,
        warnings: [String]
    ) {
        let data: Data
        do {
            data = try readBoundedData(at: historyURL, limit: maximumAcceptedStoreFileByteCount)
        } catch {
            if isStorageNoSuchFileError(error) {
                return ([], 0, [])
            }
            throw error
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = decodeJSONLLines(AIAcceptedLearningRecord.self, from: data, decoder: decoder)
        let warnings = decoded.corruptedLineCount > 0
            ? ["invalid_history_lines:\(decoded.corruptedLineCount)"]
            : []
        return (decoded.records, decoded.corruptedLineCount, warnings)
    }

    private func loadRecords() -> (
        records: [AIAcceptedLearningRecord],
        corruptedLineCount: Int,
        readError: String?,
        warnings: [String]
    ) {
        do {
            let loaded = try loadRecordsOrThrow()
            return (loaded.records, loaded.corruptedLineCount, nil, loaded.warnings)
        } catch {
            return ([], 0, readErrorSummary(error), ["history_unreadable"])
        }
    }

    private func loadSummary() -> (exists: Bool, summary: AIAcceptedLanguageSummary?) {
        let exists = fileManager.fileExists(atPath: summaryURL.path)
        guard let data = try? readBoundedData(at: summaryURL, limit: maximumAcceptedStoreFileByteCount) else {
            return (exists, nil)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (exists, try? decoder.decode(AIAcceptedLanguageSummary.self, from: data))
    }

    private func loadFeedbackRecordsOrThrow() throws -> (
        records: [AIAcceptedFeedbackRecord],
        corruptedLineCount: Int,
        warnings: [String]
    ) {
        let data: Data
        do {
            data = try readBoundedData(at: feedbackHistoryURL, limit: maximumAcceptedStoreFileByteCount)
        } catch {
            if isStorageNoSuchFileError(error) {
                return ([], 0, [])
            }
            throw error
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = decodeJSONLLines(AIAcceptedFeedbackRecord.self, from: data, decoder: decoder)
        let warnings = decoded.corruptedLineCount > 0
            ? ["invalid_feedback_history_lines:\(decoded.corruptedLineCount)"]
            : []
        return (decoded.records, decoded.corruptedLineCount, warnings)
    }

    private func loadFeedbackRecords() -> (
        records: [AIAcceptedFeedbackRecord],
        corruptedLineCount: Int,
        readError: String?,
        warnings: [String]
    ) {
        do {
            let loaded = try loadFeedbackRecordsOrThrow()
            return (loaded.records, loaded.corruptedLineCount, nil, loaded.warnings)
        } catch {
            return ([], 0, readErrorSummary(error), ["feedback_history_unreadable"])
        }
    }

    private func readErrorSummary(_ error: any Swift.Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain)(\(nsError.code))"
    }

    private func loadFeedbackSummary() -> (exists: Bool, summary: AIAcceptedFeedbackSummary?) {
        let exists = fileManager.fileExists(atPath: feedbackSummaryURL.path)
        guard let data = try? readBoundedData(at: feedbackSummaryURL, limit: maximumAcceptedStoreFileByteCount) else {
            return (exists, nil)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (exists, try? decoder.decode(AIAcceptedFeedbackSummary.self, from: data))
    }

    private func markdownContainsAcceptedAISummary() -> Bool {
        guard let data = try? readBoundedData(at: lexicalMarkdownURL, limit: maximumAcceptedStoreFileByteCount),
              let content = String(data: data, encoding: .utf8) else {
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

    private func removeDerivedLexicalProfileCache() throws {
        let lexicalLockURL = lexicalProfileLockURL(
            jsonURL: lexicalJSONURL,
            markdownURL: lexicalMarkdownURL
        )
        try withLexicalProfileFileLock(lockURL: lexicalLockURL, fileManager: fileManager) {
            let hasLexicalFiles = pathExistsOrIsSymlink(lexicalJSONURL)
                || pathExistsOrIsSymlink(lexicalMarkdownURL)
            guard hasLexicalFiles else { return }
            var firstError: (any Swift.Error)?
            do {
                try removeIfExists(lexicalJSONURL)
            } catch {
                firstError = error
            }
            do {
                try removeIfExists(lexicalMarkdownURL)
            } catch {
                if firstError == nil { firstError = error }
            }
            if let firstError {
                throw firstError
            }
        }
    }

    private func pathExistsOrIsSymlink(_ url: URL) -> Bool {
        var metadata = stat()
        return url.path.withCString { lstat($0, &metadata) } == 0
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

    private func writeFeedbackRecords(_ records: [AIAcceptedFeedbackRecord]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var buffer = Data()
        for record in records {
            let data = try encoder.encode(record)
            buffer.append(data)
            buffer.append(0x0A)
        }
        try atomicWrite(buffer, to: feedbackHistoryURL)
    }

    private func atomicWrite(_ data: Data, to url: URL) throws {
        try secureAtomicWrite(data, to: url, fileManager: fileManager)
    }

    private func removeIfExists(_ url: URL) throws {
        do {
            try fileManager.removeItem(at: url)
        } catch {
            if isStorageNoSuchFileError(error) {
                return
            }
            throw error
        }
    }

    private func clearMarkerPayload() throws -> Data {
        try encode(ClearMarker(clearedAt: dateString(Date())))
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

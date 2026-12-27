import CryptoKit
import Foundation
import KnowTypeCore

public struct AIUserDirectory: Sendable, Equatable {
    public var rootURL: URL

    public init(rootURL: URL) { self.rootURL = rootURL }

    public static func applicationSupportDirectory(
        explicitPath: String? = nil,
        homeDirectoryURL: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL {
        if let rawExplicit = explicitPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawExplicit.isEmpty {
            let expanded = (rawExplicit as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        }
        return KnowTypeApplicationSupport.directoryURL(
            environment: environment,
            fileManager: fileManager,
            homeDirectoryURL: homeDirectoryURL,
            create: false
        )
    }

    public static func forApplicationSupportDirectory(_ supportURL: URL) -> AIUserDirectory {
        AIUserDirectory(rootURL: supportURL.appendingPathComponent("AI", isDirectory: true))
    }

    public static func defaultDirectory(
        fileManager: FileManager = .default,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AIUserDirectory {
        let supportURL = KnowTypeApplicationSupport.directoryURL(
            environment: environment,
            fileManager: fileManager,
            create: false
        )
        return forApplicationSupportDirectory(supportURL)
    }

    public var environmentURL: URL { rootURL.appendingPathComponent("ENV.md") }
    public var correctionInstructionURL: URL { rootURL.appendingPathComponent("CORRECTION.md") }
    public var eventsDirectoryURL: URL { rootURL.appendingPathComponent("events", isDirectory: true) }
    public var lexicalProfileURL: URL { rootURL.appendingPathComponent("LEXICAL_PROFILE.md") }
    public var acceptedLearningMirrorURL: URL { rootURL.appendingPathComponent("ACCEPTED_AI_LEARNING.md") }
    public var acceptedFeedbackMirrorURL: URL { rootURL.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md") }
    public var environmentBackupsDirectoryURL: URL { rootURL.appendingPathComponent("backups", isDirectory: true) }
    public var environmentDigestScheduleURL: URL { rootURL.appendingPathComponent("ENV.digest-schedule.json") }
}

public struct AIDocumentSnapshot: Sendable, Equatable {
    public var content: String
    public var sha256: String

    public init(content: String) {
        self.content = content
        self.sha256 = Self.hash(content)
    }

    static func hash(_ content: String) -> String {
        let digest = SHA256.hash(data: Data(content.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public struct EnvironmentDigestScheduleState: Codable, Sendable, Equatable {
    public var lastDigestAt: Date?
    public var successfulDigestTimestamps: [Date]

    private enum CodingKeys: String, CodingKey {
        case lastDigestAt
        case lastSuccessfulDigestAt
        case successfulDigestTimestamps
    }

    public init(
        lastDigestAt: Date? = nil,
        successfulDigestTimestamps: [Date] = []
    ) {
        self.lastDigestAt = lastDigestAt
        self.successfulDigestTimestamps = successfulDigestTimestamps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let currentLastDigestAt = try container.decodeIfPresent(Date.self, forKey: .lastDigestAt)
        let legacyLastDigestAt = try container.decodeIfPresent(Date.self, forKey: .lastSuccessfulDigestAt)
        self.lastDigestAt = currentLastDigestAt ?? legacyLastDigestAt
        self.successfulDigestTimestamps = try container.decodeIfPresent(
            [Date].self,
            forKey: .successfulDigestTimestamps
        ) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(lastDigestAt, forKey: .lastDigestAt)
        try container.encode(successfulDigestTimestamps, forKey: .successfulDigestTimestamps)
    }
}

public enum EnvironmentDocumentError: Error, Sendable, Equatable {
    case scanLimitExceeded
    case invalidUTF8
    case invalidDigestCandidate
}

private final class DocumentSnapshotCache: @unchecked Sendable {
    private let lock = NSLock()
    private var cachedStamp: FileStatStamp?
    private var cachedSnapshot: AIDocumentSnapshot?

    func snapshot(for stamp: FileStatStamp) -> AIDocumentSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard cachedStamp == stamp else { return nil }
        return cachedSnapshot
    }

    func store(_ snapshot: AIDocumentSnapshot, for stamp: FileStatStamp) {
        lock.lock()
        cachedStamp = stamp
        cachedSnapshot = snapshot
        lock.unlock()
    }

    func invalidate() {
        lock.lock()
        cachedStamp = nil
        cachedSnapshot = nil
        lock.unlock()
    }
}

public struct EnvironmentDocumentStore: @unchecked Sendable {
    public static let generatedStart = "<!-- KNOWTYPE:BEGIN GENERATED -->"
    public static let generatedEnd = "<!-- KNOWTYPE:END GENERATED -->"
    public static let documentTitle = "# KnowType Environment"
    public static let userNotesTitle = "## User Notes"
    public static let maximumScanByteCount = 1 * 1_024 * 1_024

    public static let defaultContent = """
    # KnowType Environment

    <!-- KNOWTYPE:BEGIN GENERATED -->
    ## Global Style
    - No stable preference has been learned yet.

    ## App Habits
    - No app-specific habits have been learned yet.

    ## Recent Work Context
    - No recent work context has been summarized yet.
    <!-- KNOWTYPE:END GENERATED -->

    ## User Notes
    """

    private static let maximumBackupFileCount = 10

    private let fileURL: URL
    private let fileManager: FileManager
    private let legacyHomeURL: URL?
    private let cache = DocumentSnapshotCache()
    private let onRead: (@Sendable () -> Void)?

    public init(
        fileManager: FileManager = .default,
        legacyHomeURL: URL? = nil
    ) {
        self.fileURL = AIUserDirectory.defaultDirectory(fileManager: fileManager).environmentURL
        self.fileManager = fileManager
        self.legacyHomeURL = legacyHomeURL ?? fileManager.homeDirectoryForCurrentUser
        self.onRead = nil
    }

    public init(
        fileURL: URL,
        fileManager: FileManager = .default,
        legacyHomeURL: URL? = nil
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.legacyHomeURL = legacyHomeURL
        self.onRead = nil
    }

    init(
        fileURL: URL,
        fileManager: FileManager = .default,
        legacyHomeURL: URL? = nil,
        onRead: (@Sendable () -> Void)?
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.legacyHomeURL = legacyHomeURL
        self.onRead = onRead
    }

    public func loadSnapshot() throws -> AIDocumentSnapshot {
        if let stamp = fileStatStamp(at: fileURL),
           let cached = cache.snapshot(for: stamp) {
            return cached
        }
        if !fileManager.fileExists(atPath: fileURL.path) {
            do {
                try ensureExists(defaultContent: Self.defaultContent)
            } catch where isStorageReadOnlyOrPermissionError(error) {
                guard fileManager.fileExists(atPath: fileURL.path) else {
                    return AIDocumentSnapshot(content: Self.defaultContent)
                }
            }
        }

        let beforeStamp = fileStatStamp(at: fileURL)
        onRead?()
        let data = try readEnvironmentData(at: fileURL)
        guard let content = String(data: data, encoding: .utf8) else {
            throw EnvironmentDocumentError.invalidUTF8
        }
        let parsed = Self.parse(content)
        let projected = Self.projectedDocument(
            generated: parsed.generated,
            userNotes: parsed.userNotes
        )
        let snapshot = AIDocumentSnapshot(content: projected)
        let afterStamp = fileStatStamp(at: fileURL)
        if let beforeStamp, beforeStamp == afterStamp {
            cache.store(snapshot, for: beforeStamp)
        }
        return snapshot
    }

    public func replaceGeneratedSection(with generatedMarkdown: String) throws -> AIDocumentSnapshot {
        try Self.validateGeneratedMarkdown(generatedMarkdown)
        let trimmedGenerated = generatedMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)

        if !fileManager.fileExists(atPath: fileURL.path) {
            _ = try? migrateLegacyKnowTypeFileIfNeeded(
                filename: "ENV.md",
                to: fileURL,
                legacyHomeURL: legacyHomeURL,
                fileManager: fileManager
            )
        }

        let rawUserNotes: String
        if fileManager.fileExists(atPath: fileURL.path) {
            let data = try readEnvironmentData(at: fileURL)
            guard let content = String(data: data, encoding: .utf8) else {
                try? backup(data: data)
                throw EnvironmentDocumentError.invalidUTF8
            }
            let parsed = Self.parse(content)
            if parsed.requiresBackup {
                try? backup(data: data)
            }
            rawUserNotes = parsed.userNotes
        } else {
            rawUserNotes = ""
        }

        let persisted = Self.formattedDocument(
            generated: trimmedGenerated,
            userNotes: rawUserNotes
        )
        try secureAtomicWrite(Data(persisted.utf8), to: fileURL, fileManager: fileManager)
        cache.invalidate()

        let projected = Self.projectedDocument(
            generated: trimmedGenerated,
            userNotes: rawUserNotes
        )
        return AIDocumentSnapshot(content: projected)
    }

    public func loadDigestScheduleState() throws -> EnvironmentDigestScheduleState? {
        guard fileManager.fileExists(atPath: scheduleURL.path) else { return nil }
        let data = try readBoundedData(at: scheduleURL, limit: 16 * 1_024)
        return try JSONDecoder().decode(EnvironmentDigestScheduleState.self, from: data)
    }

    public func saveDigestScheduleState(_ state: EnvironmentDigestScheduleState) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try secureAtomicWrite(encoder.encode(state), to: scheduleURL, fileManager: fileManager)
    }

    public func clearDigestScheduleState() throws {
        do {
            try fileManager.removeItem(at: scheduleURL)
        } catch {
            guard isStorageNoSuchFileError(error) else { throw error }
        }
    }

    public static func validateGeneratedMarkdown(_ candidate: String) throws {
        let value = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              Data(value.utf8).count <= AIRequestBudget.generated,
              value.components(separatedBy: "\n").count <= 200 else {
            throw EnvironmentDocumentError.invalidDigestCandidate
        }
        let forbidden = [generatedStart, generatedEnd, documentTitle, userNotesTitle]
        guard forbidden.allSatisfy({ !value.contains($0) }) else {
            throw EnvironmentDocumentError.invalidDigestCandidate
        }
    }

    public static func generatedSection(from content: String) -> String? {
        let lines = content.components(separatedBy: "\n")
        guard let markers = structuredGeneratedMarkerIndices(in: lines) else { return nil }
        return lines[(markers.start + 1)..<markers.end]
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func generatedSectionHash(from content: String) -> String? {
        generatedSection(from: content).map(AIDocumentSnapshot.hash)
    }

    public static func replacingGeneratedSection(in content: String, with generatedMarkdown: String) -> String {
        let repaired = repairingGeneratedSectionMarkers(in: content)
        let generated = generatedMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = repaired.components(separatedBy: "\n")
        guard let markers = structuredGeneratedMarkerIndices(in: lines) else {
            let preserved = repaired.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(documentTitle)\n\n\(generatedStart)\n\(generated)\n\(generatedEnd)\n\n\(preserved)"
        }
        lines.replaceSubrange(
            (markers.start + 1)..<markers.end,
            with: generated.components(separatedBy: "\n")
        )
        return lines.joined(separator: "\n")
    }

    public static func repairingGeneratedSectionMarkers(in content: String) -> String {
        let lines = content.components(separatedBy: "\n")
        var repaired: [String] = []
        var index = 0
        var completedFirstSection = false
        var reachedUserNotes = false
        while index < lines.count {
            let line = lines[index]
            let marker = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !completedFirstSection {
                repaired.append(line)
                if marker == generatedStart {
                    index += 1
                    while index < lines.count {
                        let generatedLine = lines[index]
                        let generatedMarker = generatedLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        if generatedMarker == generatedEnd {
                            repaired.append(generatedLine)
                            completedFirstSection = true
                            break
                        } else if generatedMarker != generatedStart {
                            repaired.append(generatedLine)
                        }
                        index += 1
                    }
                }
                index += 1
                continue
            }
            if marker == userNotesTitle { reachedUserNotes = true }
            if !reachedUserNotes, marker == generatedStart,
               let duplicateEnd = matchingGeneratedEndIndex(in: lines, from: index + 1) {
                removeTrailingDuplicateEnvironmentHeader(from: &repaired)
                index = duplicateEnd + 1
                continue
            }
            repaired.append(line)
            index += 1
        }
        return completedFirstSection ? repaired.joined(separator: "\n") : content
    }

    // MARK: - Fail-Open Parsing & Budget Projection

    private struct ParsedDocument {
        var generated: String
        var userNotes: String
        var requiresBackup: Bool
    }

    private static func parse(_ content: String) -> ParsedDocument {
        let lines = content.components(separatedBy: "\n")
        let starts = lines.indices.filter {
            lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == generatedStart
        }
        let ends = lines.indices.filter {
            lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == generatedEnd
        }
        let notes = lines.indices.filter {
            lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == userNotesTitle
        }

        // Case 1: Markerless document -> preserve everything as user notes.
        if starts.isEmpty && ends.isEmpty {
            return ParsedDocument(
                generated: defaultGeneratedMarkdown,
                userNotes: markerlessUserNotesBody(in: content),
                requiresBackup: false
            )
        }

        // Case 2: Clean single BEGIN/END marker pair.
        if starts.count == 1, ends.count == 1, starts[0] < ends[0] {
            let start = starts[0]
            let end = ends[0]
            let insideLines = Array(lines[(start + 1)..<end])
            let innerNoteOffset = insideLines.firstIndex {
                $0.trimmingCharacters(in: .whitespacesAndNewlines) == userNotesTitle
            }
            let candidateGeneratedLines: ArraySlice<String>
            let salvagedInnerNotes: ArraySlice<String>
            var requiresBackup = false
            if let innerNoteOffset {
                candidateGeneratedLines = insideLines[..<innerNoteOffset]
                salvagedInnerNotes = insideLines[(innerNoteOffset + 1)...]
                requiresBackup = true
            } else {
                candidateGeneratedLines = insideLines[...]
                salvagedInnerNotes = []
            }

            let candidateGenerated = candidateGeneratedLines
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let titlesBeforeNotes = lines.indices.filter { index in
                let beforeNotes = notes.first.map { index < $0 } ?? true
                return beforeNotes && lines[index].trimmingCharacters(in: .whitespacesAndNewlines) == documentTitle
            }.count

            let generated: String
            if isUsableGeneratedText(candidateGenerated) && titlesBeforeNotes <= 1 {
                generated = candidateGenerated
            } else {
                generated = defaultGeneratedMarkdown
                requiresBackup = true
            }

            let outsideBefore = Array(lines[..<start])
            let outsideAfter = end + 1 < lines.count ? Array(lines[(end + 1)...]) : []
            let hasOnlyStructuralBefore = outsideBefore.allSatisfy { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty || trimmed == documentTitle
            }

            if salvagedInnerNotes.isEmpty,
               notes.count == 1,
               let noteIdx = notes.first,
               noteIdx > end,
               hasOnlyStructuralBefore,
               lines[(end + 1)..<noteIdx].allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                return ParsedDocument(
                    generated: generated,
                    userNotes: bodyAfterHeading(in: content, lineIndex: noteIdx),
                    requiresBackup: requiresBackup
                )
            }

            if notes.count > 1 || notes.contains(where: { $0 < end }) {
                requiresBackup = true
            }
            let combinedNotes = (outsideBefore + Array(salvagedInnerNotes) + outsideAfter)
                .filter { line in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed != documentTitle && trimmed != userNotesTitle
                }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            return ParsedDocument(
                generated: generated,
                userNotes: combinedNotes,
                requiresBackup: requiresBackup
            )
        }

        // Case 3: Duplicate sequential pairs or disturbed/unbalanced markers.
        // Fall back to default generated section and salvage all usable user notes.
        let lastMarkerIndex = (starts + ends).max() ?? -1
        if notes.count == 1, let noteIdx = notes.first, noteIdx > lastMarkerIndex {
            return ParsedDocument(
                generated: defaultGeneratedMarkdown,
                userNotes: bodyAfterHeading(in: content, lineIndex: noteIdx),
                requiresBackup: true
            )
        }
        if let firstAfterMarkerNote = notes.first(where: { $0 > lastMarkerIndex }) {
            let tailLines = (firstAfterMarkerNote + 1) < lines.count
                ? Array(lines[(firstAfterMarkerNote + 1)...])
                : []
            let extracted = tailLines
                .filter { line in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed != userNotesTitle && trimmed != generatedStart && trimmed != generatedEnd
                }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return ParsedDocument(
                generated: defaultGeneratedMarkdown,
                userNotes: extracted,
                requiresBackup: true
            )
        }
        if let firstNote = notes.first {
            let tailLines = (firstNote + 1) < lines.count ? Array(lines[(firstNote + 1)...]) : []
            let extracted = tailLines
                .filter { line in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed != userNotesTitle
                        && trimmed != documentTitle
                        && trimmed != generatedStart
                        && trimmed != generatedEnd
                }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return ParsedDocument(
                generated: defaultGeneratedMarkdown,
                userNotes: extracted,
                requiresBackup: true
            )
        }

        let salvaged = linesOutsideMatchedMarkerPairs(in: lines)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed != documentTitle
                    && trimmed != userNotesTitle
                    && trimmed != generatedStart
                    && trimmed != generatedEnd
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedDocument(
            generated: defaultGeneratedMarkdown,
            userNotes: salvaged,
            requiresBackup: true
        )
    }

    private static func isUsableGeneratedText(_ candidate: String) -> Bool {
        guard !candidate.isEmpty else { return false }
        let forbidden = [generatedStart, generatedEnd, documentTitle, userNotesTitle]
        return forbidden.allSatisfy { !candidate.contains($0) }
    }

    private static func formattedDocument(generated: String, userNotes: String) -> String {
        var result = "\(documentTitle)\n\n\(generatedStart)\n\(generated)\n\(generatedEnd)\n\n\(userNotesTitle)"
        if !userNotes.isEmpty {
            result += "\n\(userNotes)"
        }
        return result
    }

    private static func projectedDocument(generated: String, userNotes: String) -> String {
        let boundedGenerated = AIRequestBudget.truncatedToUTF8Bytes(
            generated.trimmingCharacters(in: .whitespacesAndNewlines),
            maxBytes: AIRequestBudget.generated
        )
        let skeleton = formattedDocument(generated: boundedGenerated, userNotes: "")
        let skeletonBytes = skeleton.utf8.count
        let separatorBytes = userNotes.isEmpty ? 0 : 1
        let availableForNotes = max(
            0,
            AIRequestBudget.digestEnvironmentProjection - skeletonBytes - separatorBytes
        )
        let notesBudget = min(AIRequestBudget.userNotes, availableForNotes)
        let boundedNotes = userNotes.isEmpty
            ? ""
            : AIRequestBudget.truncatedToUTF8Bytes(userNotes, maxBytes: notesBudget)
        return formattedDocument(generated: boundedGenerated, userNotes: boundedNotes)
    }

    private static var defaultGeneratedMarkdown: String {
        let start = defaultContent.range(of: generatedStart)!
        let end = defaultContent.range(of: generatedEnd, range: start.upperBound..<defaultContent.endIndex)!
        return String(defaultContent[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func markerlessUserNotesBody(in content: String) -> String {
        content
            .components(separatedBy: "\n")
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed != userNotesTitle && trimmed != documentTitle
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func linesOutsideMatchedMarkerPairs(in lines: [String]) -> [String] {
        var result: [String] = []
        var index = 0
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == generatedStart,
               let matchingEnd = matchingGeneratedEndIndex(in: lines, from: index + 1) {
                index = matchingEnd + 1
                continue
            }
            result.append(lines[index])
            index += 1
        }
        return result
    }

    private static func structuredGeneratedMarkerIndices(in lines: [String]) -> (start: Int, end: Int)? {
        let starts = lines.indices.filter {
            lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == generatedStart
        }
        let ends = lines.indices.filter {
            lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == generatedEnd
        }
        guard starts.count == 1, ends.count == 1, starts[0] < ends[0] else { return nil }
        return (starts[0], ends[0])
    }

    private static func bodyAfterHeading(in content: String, lineIndex: Int) -> String {
        let lines = content.components(separatedBy: "\n")
        guard lineIndex >= 0, lineIndex + 1 < lines.count else { return "" }
        return lines[(lineIndex + 1)...].joined(separator: "\n")
    }

    private static func matchingGeneratedEndIndex(in lines: [String], from startIndex: Int) -> Int? {
        var index = startIndex
        while index < lines.count {
            let marker = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if marker == generatedEnd { return index }
            if marker == generatedStart { return nil }
            index += 1
        }
        return nil
    }

    private static func removeTrailingDuplicateEnvironmentHeader(from lines: inout [String]) {
        var cursor = lines.count
        while cursor > 0, lines[cursor - 1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { cursor -= 1 }
        guard cursor > 0, lines[cursor - 1].trimmingCharacters(in: .whitespacesAndNewlines) == documentTitle else { return }
        lines.removeSubrange((cursor - 1)..<lines.count)
    }

    private var scheduleURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("ENV.digest-schedule.json")
    }

    private func ensureExists(defaultContent: String) throws {
        let directory = fileURL.deletingLastPathComponent()
        try createPrivateDirectory(at: directory, fileManager: fileManager)
        guard !fileManager.fileExists(atPath: fileURL.path) else { return }
        if try migrateLegacyKnowTypeFileIfNeeded(
            filename: "ENV.md",
            to: fileURL,
            legacyHomeURL: legacyHomeURL,
            fileManager: fileManager
        ) {
            return
        }
        guard !fileManager.fileExists(atPath: fileURL.path) else { return }
        try secureAtomicWrite(Data(defaultContent.utf8), to: fileURL, fileManager: fileManager)
    }

    private func readEnvironmentData(at url: URL) throws -> Data {
        do {
            return try readBoundedData(at: url, limit: Self.maximumScanByteCount)
        } catch let error as CocoaError where error.code == .fileReadTooLarge {
            throw EnvironmentDocumentError.scanLimitExceeded
        }
    }

    private func backup(data: Data) throws {
        let directory = fileURL.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
        try createPrivateDirectory(at: directory, fileManager: fileManager)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let destination = directory.appendingPathComponent("ENV-\(digest).md")
        if !fileManager.fileExists(atPath: destination.path) {
            try secureAtomicWrite(data, to: destination, fileManager: fileManager)
        }
        pruneBackups(in: directory, protecting: destination)
    }

    private func pruneBackups(in directory: URL, protecting protectedURL: URL) {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let protectedPath = protectedURL.standardizedFileURL.path
        struct BackupEntry {
            var url: URL
            var modifiedAt: Date
        }
        var otherBackups: [BackupEntry] = []
        var totalMatchingBackups = 0
        for url in urls {
            guard url.lastPathComponent.hasPrefix("ENV-"),
                  url.pathExtension == "md",
                  let values = try? url.resourceValues(forKeys: [
                      .contentModificationDateKey,
                      .isRegularFileKey,
                      .isSymbolicLinkKey
                  ]),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true else {
                continue
            }
            totalMatchingBackups += 1
            guard url.standardizedFileURL.path != protectedPath else {
                continue
            }
            otherBackups.append(
                BackupEntry(
                    url: url,
                    modifiedAt: values.contentModificationDate ?? .distantPast
                )
            )
        }
        guard totalMatchingBackups > Self.maximumBackupFileCount else {
            return
        }
        otherBackups.sort { lhs, rhs in
            if lhs.modifiedAt == rhs.modifiedAt {
                return lhs.url.lastPathComponent > rhs.url.lastPathComponent
            }
            return lhs.modifiedAt > rhs.modifiedAt
        }
        let retainedOtherCount = max(0, Self.maximumBackupFileCount - 1)
        for entry in otherBackups.dropFirst(retainedOtherCount) {
            try? fileManager.removeItem(at: entry.url)
        }
    }
}

public struct CorrectionInstructionStore: @unchecked Sendable {
    public static let defaultContent = """
    # KnowType Correction Instructions

    - 用户可能点到键盘临近键。
    - 用户可能少打一个或多个字符。
    - 用户可能多打一个或多个字符。
    - 保留技术词、变量名、URL、路径、命令、邮箱。
    - 不改写用户已经确认上屏的内容。
    """

    private let fileURL: URL
    private let fileManager: FileManager
    private let legacyHomeURL: URL?
    private let cache = DocumentSnapshotCache()
    private let onRead: (@Sendable () -> Void)?

    public init(
        fileManager: FileManager = .default,
        legacyHomeURL: URL? = nil
    ) {
        self.fileURL = AIUserDirectory.defaultDirectory(fileManager: fileManager).correctionInstructionURL
        self.fileManager = fileManager
        self.legacyHomeURL = legacyHomeURL ?? fileManager.homeDirectoryForCurrentUser
        self.onRead = nil
    }

    public init(
        fileURL: URL,
        fileManager: FileManager = .default,
        legacyHomeURL: URL? = nil
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.legacyHomeURL = legacyHomeURL
        self.onRead = nil
    }

    init(
        fileURL: URL,
        fileManager: FileManager = .default,
        legacyHomeURL: URL? = nil,
        onRead: (@Sendable () -> Void)?
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.legacyHomeURL = legacyHomeURL
        self.onRead = onRead
    }

    public func loadSnapshot() throws -> AIDocumentSnapshot {
        if let stamp = fileStatStamp(at: fileURL),
           let cached = cache.snapshot(for: stamp) {
            return cached
        }
        if !fileManager.fileExists(atPath: fileURL.path) {
            do {
                try ensureExists()
            } catch where isStorageReadOnlyOrPermissionError(error) {
                guard fileManager.fileExists(atPath: fileURL.path) else {
                    return AIDocumentSnapshot(content: Self.defaultContent)
                }
            }
        }

        let beforeStamp = fileStatStamp(at: fileURL)
        onRead?()
        let budget = AIRequestBudget.correction
        let (data, truncated) = try readFilePrefix(at: fileURL, maxBytes: budget + 64)
        guard let decoded = Self.decodeUTF8(data, allowIncompleteTrailingSequence: truncated) else {
            throw EnvironmentDocumentError.invalidUTF8
        }
        let content = (truncated || decoded.utf8.count > budget)
            ? AIRequestBudget.truncatedToUTF8Bytes(decoded, maxBytes: budget)
            : decoded
        let snapshot = AIDocumentSnapshot(content: content)
        let afterStamp = fileStatStamp(at: fileURL)
        if let beforeStamp, beforeStamp == afterStamp {
            cache.store(snapshot, for: beforeStamp)
        }
        return snapshot
    }

    private func ensureExists() throws {
        let directory = fileURL.deletingLastPathComponent()
        try createPrivateDirectory(at: directory, fileManager: fileManager)
        guard !fileManager.fileExists(atPath: fileURL.path) else { return }
        if try migrateLegacyKnowTypeFileIfNeeded(
            filename: "CORRECTION.md",
            to: fileURL,
            legacyHomeURL: legacyHomeURL,
            fileManager: fileManager
        ) {
            return
        }
        guard !fileManager.fileExists(atPath: fileURL.path) else { return }
        try secureAtomicWrite(Data(Self.defaultContent.utf8), to: fileURL, fileManager: fileManager)
    }

    private static func decodeUTF8(
        _ data: Data,
        allowIncompleteTrailingSequence: Bool
    ) -> String? {
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        guard allowIncompleteTrailingSequence else {
            return nil
        }
        // When a valid UTF-8 file was sliced at a fixed byte cap, at most 3 trailing
        // bytes can belong to an incomplete multi-byte UTF-8 scalar.
        for dropCount in 1...min(3, data.count) {
            let splitIndex = data.index(data.endIndex, offsetBy: -dropCount)
            let tail = data[splitIndex...]
            guard isIncompleteUTF8Sequence(tail) else { continue }
            if let text = String(data: data[..<splitIndex], encoding: .utf8) {
                return text
            }
        }
        return nil
    }

    private static func isIncompleteUTF8Sequence(_ bytes: Data.SubSequence) -> Bool {
        guard let first = bytes.first else { return false }
        let expectedLength: Int
        let secondByteRange: ClosedRange<UInt8>
        switch first {
        case 0xC2...0xDF:
            expectedLength = 2
            secondByteRange = 0x80...0xBF
        case 0xE0:
            expectedLength = 3
            secondByteRange = 0xA0...0xBF
        case 0xE1...0xEC, 0xEE...0xEF:
            expectedLength = 3
            secondByteRange = 0x80...0xBF
        case 0xED:
            expectedLength = 3
            secondByteRange = 0x80...0x9F
        case 0xF0:
            expectedLength = 4
            secondByteRange = 0x90...0xBF
        case 0xF1...0xF3:
            expectedLength = 4
            secondByteRange = 0x80...0xBF
        case 0xF4:
            expectedLength = 4
            secondByteRange = 0x80...0x8F
        default:
            return false
        }
        guard bytes.count < expectedLength else { return false }
        let rest = bytes.dropFirst()
        if let second = rest.first, !secondByteRange.contains(second) {
            return false
        }
        return rest.dropFirst().allSatisfy { ($0 & 0xC0) == 0x80 }
    }
}

private func isStorageReadOnlyOrPermissionError(_ error: Error) -> Bool {
    var current: NSError? = error as NSError
    var visited: Set<ObjectIdentifier> = []
    while let nsError = current {
        guard visited.insert(ObjectIdentifier(nsError)).inserted else { return false }
        if nsError.domain == NSCocoaErrorDomain {
            if nsError.code == NSFileWriteNoPermissionError
                || nsError.code == NSFileWriteVolumeReadOnlyError {
                return true
            }
        } else if nsError.domain == NSPOSIXErrorDomain {
            if nsError.code == Int(POSIXErrorCode.EACCES.rawValue)
                || nsError.code == Int(POSIXErrorCode.EROFS.rawValue) {
                return true
            }
        }
        current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return false
}

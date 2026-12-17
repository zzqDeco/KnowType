import Foundation

public struct RimeUserDBTextSnapshot: Sendable, Equatable {
    public var schemaID: String
    public var fileURL: URL
    public var modifiedAt: Date?
    public var content: String

    public init(
        schemaID: String,
        fileURL: URL,
        modifiedAt: Date? = nil,
        content: String
    ) {
        self.schemaID = schemaID
        self.fileURL = fileURL
        self.modifiedAt = modifiedAt
        self.content = content
    }
}

public protocol RimeUserDBTextSnapshotProviding: Sendable {
    func userDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot
}

public struct RimeUserDBTextParser: Sendable {
    public var maxTerms: Int

    public init(maxTerms: Int = 64) {
        self.maxTerms = max(1, maxTerms)
    }

    public func parse(_ snapshot: RimeUserDBTextSnapshot) -> [LexicalContextTerm] {
        parse(snapshot.content)
    }

    public func parse(_ content: String) -> [LexicalContextTerm] {
        var bestFrequencyByText: [String: Double] = [:]
        for rawLine in content.unicodeScalars.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = String(rawLine)
            let stripped = line.trimmingCharacters(in: .whitespaces)
            guard !stripped.isEmpty, !stripped.hasPrefix("#") else {
                continue
            }
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard let row = parsedRow(columns: columns),
                  row.frequency.isFinite,
                  row.frequency > 0 else {
                continue
            }
            bestFrequencyByText[row.text] = max(bestFrequencyByText[row.text] ?? 0, row.frequency)
        }

        let maxFrequency = max(bestFrequencyByText.values.max() ?? 1, 1)
        return bestFrequencyByText
            .map { text, frequency in
                LexicalContextTerm(
                    text: text,
                    score: min(1, frequency / maxFrequency),
                    source: "rime-userdb"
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

    private func parsedRow(columns: [Substring]) -> (text: String, frequency: Double)? {
        guard columns.count >= 3 else {
            return nil
        }
        let thirdColumn = columns[2].trimmingCharacters(in: .whitespacesAndNewlines)
        if let frequency = Double(thirdColumn),
           frequency.isFinite,
           frequency > 0,
           let text = LexicalContextBuilder.sanitizedProfileText(String(columns[0])) {
            return (text, frequency)
        }

        let metadata = columns[2...]
            .map { String($0) }
            .joined(separator: " ")
        guard let frequency = metadataFrequency(metadata),
              frequency.isFinite,
              frequency > 0,
              let text = metadataRowText(columns[0], columns[1]) else {
            return nil
        }
        return (text, frequency)
    }

    private func metadataRowText(_ firstColumn: Substring, _ secondColumn: Substring) -> String? {
        [firstColumn, secondColumn]
            .enumerated()
            .compactMap { index, column -> (text: String, score: Int, index: Int)? in
                let raw = String(column).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let text = LexicalContextBuilder.sanitizedProfileText(raw) else {
                    return nil
                }
                return (text, metadataTextScore(raw, columnIndex: index), index)
            }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.index < rhs.index
                }
                return lhs.score > rhs.score
            }
            .first { $0.score >= 0 }?
            .text
    }

    private func looksLikeRimeCode(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            let value = scalar.value
            return (97...122).contains(value)
                || (48...57).contains(value)
                || value == 0x20
                || value == 0x27
                || value == 0x2D
                || value == 0x5F
        }
    }

    private func metadataTextScore(_ value: String, columnIndex: Int) -> Int {
        var score = 0
        if value.range(of: #"\p{Han}"#, options: .regularExpression) != nil {
            score += 6
        }
        if value.unicodeScalars.contains(where: { $0.value > 127 }) {
            score += 2
        }
        if columnIndex == 0, looksLikeRimeCode(value) {
            score -= 4
        }
        return score
    }

    private func metadataFrequency(_ metadata: String) -> Double? {
        for token in metadata.split(whereSeparator: \.isWhitespace) {
            guard token.hasPrefix("c=") else {
                continue
            }
            guard let frequency = Double(token.dropFirst(2)),
                  frequency.isFinite,
                  frequency > 0 else {
                return nil
            }
            return frequency
        }
        return nil
    }
}

public struct PersistentLexicalProfile: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var schemaID: String
    public var rimeSnapshotPath: String?
    public var rimeSnapshotModifiedAt: Date?
    public var lexicalContext: LexicalContextSnapshot
    public var sha256: String

    public init(
        generatedAt: Date = Date(),
        schemaID: String,
        rimeSnapshotPath: String?,
        rimeSnapshotModifiedAt: Date?,
        lexicalContext: LexicalContextSnapshot
    ) {
        self.generatedAt = generatedAt
        self.schemaID = schemaID
        self.rimeSnapshotPath = rimeSnapshotPath
        self.rimeSnapshotModifiedAt = rimeSnapshotModifiedAt
        self.lexicalContext = lexicalContext
        self.sha256 = lexicalContext.sha256
    }
}

public final class LexicalProfileStore: @unchecked Sendable {
    private let jsonURL: URL?
    private let markdownURL: URL?
    private let fileManager: FileManager
    private let lock = NSLock()
    private var profile: PersistentLexicalProfile?
    private var hasLoadedFromDisk: Bool
    private var lastDiskStamp: FileStatStamp?
    private var stateGeneration: UInt64 = 0
    private var beforeLoadCommitHook: (@Sendable () -> Void)?

    public init(
        jsonURL: URL = LexicalProfileStore.defaultJSONURL(),
        markdownURL: URL = AIUserDirectory.defaultDirectory().lexicalProfileURL,
        fileManager: FileManager = .default
    ) {
        self.jsonURL = jsonURL
        self.markdownURL = markdownURL
        self.fileManager = fileManager
        self.profile = nil
        self.hasLoadedFromDisk = false
    }

    private init(fileManager: FileManager = .default) {
        self.jsonURL = nil
        self.markdownURL = nil
        self.fileManager = fileManager
        self.profile = nil
        self.hasLoadedFromDisk = true
    }

    public static func inMemory() -> LexicalProfileStore {
        LexicalProfileStore()
    }

    public static func defaultJSONURL(fileManager: FileManager = .default) -> URL {
        let root = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )) ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return root
            .appendingPathComponent("KnowType", isDirectory: true)
            .appendingPathComponent("AI", isDirectory: true)
            .appendingPathComponent("lexical-profile.json", isDirectory: false)
    }

    public func currentProfile() -> PersistentLexicalProfile? {
        guard let jsonURL else {
            lock.lock()
            let current = profile
            lock.unlock()
            return current
        }
        let currentStamp = fileStatStamp(at: jsonURL)
        lock.lock()
        if hasLoadedFromDisk && lastDiskStamp == currentStamp {
            let current = profile
            lock.unlock()
            return current
        }
        let observedGeneration = stateGeneration
        let hook = beforeLoadCommitHook
        lock.unlock()

        return loadAndCommitFromDisk(
            jsonURL: jsonURL,
            beforeStamp: currentStamp,
            observedGeneration: observedGeneration,
            beforeCommitHook: hook
        )
    }

    public func currentSnapshot() -> LexicalContextSnapshot? {
        currentProfile()?.lexicalContext
    }

    public func reloadFromDisk() -> PersistentLexicalProfile? {
        guard let jsonURL else {
            return currentProfile()
        }
        let currentStamp = fileStatStamp(at: jsonURL)
        lock.lock()
        let observedGeneration = stateGeneration
        let hook = beforeLoadCommitHook
        lock.unlock()

        return loadAndCommitFromDisk(
            jsonURL: jsonURL,
            beforeStamp: currentStamp,
            observedGeneration: observedGeneration,
            beforeCommitHook: hook
        )
    }

    func setBeforeLoadCommitHookForTesting(_ hook: (@Sendable () -> Void)?) {
        lock.lock()
        beforeLoadCommitHook = hook
        lock.unlock()
    }

    @discardableResult
    public func save(
        snapshot: LexicalContextSnapshot,
        schemaID: String,
        rimeSnapshotURL: URL?,
        rimeSnapshotModifiedAt: Date?,
        generatedAt: Date = Date()
    ) throws -> PersistentLexicalProfile {
        try saveIfCurrent(
            snapshot: snapshot,
            schemaID: schemaID,
            rimeSnapshotURL: rimeSnapshotURL,
            rimeSnapshotModifiedAt: rimeSnapshotModifiedAt,
            generatedAt: generatedAt,
            shouldCommit: { true }
        )!
    }

    @discardableResult
    public func saveIfCurrent(
        snapshot: LexicalContextSnapshot,
        schemaID: String,
        rimeSnapshotURL: URL?,
        rimeSnapshotModifiedAt: Date?,
        generatedAt: Date = Date(),
        shouldCommit: () -> Bool
    ) throws -> PersistentLexicalProfile? {
        guard shouldCommit() else {
            return nil
        }
        let next = PersistentLexicalProfile(
            generatedAt: generatedAt,
            schemaID: schemaID,
            rimeSnapshotPath: rimeSnapshotURL?.path,
            rimeSnapshotModifiedAt: rimeSnapshotModifiedAt,
            lexicalContext: snapshot
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonData = jsonURL != nil ? try encoder.encode(next) : nil
        let markdownData = markdownURL != nil ? Data(snapshot.markdown.utf8) : nil

        return try withLexicalProfileFileLock(
            lockURL: lexicalProfileLockURL(jsonURL: jsonURL, markdownURL: markdownURL),
            fileManager: fileManager
        ) {
            lock.lock()
            defer { lock.unlock() }
            guard shouldCommit() else {
                return nil
            }
            if let jsonURL, let jsonData {
                try secureAtomicWrite(jsonData, to: jsonURL, fileManager: fileManager)
            }
            if let markdownURL, let markdownData {
                try secureAtomicWrite(markdownData, to: markdownURL, fileManager: fileManager)
            }
            profile = next
            hasLoadedFromDisk = true
            lastDiskStamp = jsonURL.flatMap(fileStatStamp(at:))
            stateGeneration &+= 1
            return next
        }
    }

    private func loadAndCommitFromDisk(
        jsonURL: URL,
        beforeStamp: FileStatStamp?,
        observedGeneration: UInt64,
        beforeCommitHook: (@Sendable () -> Void)?
    ) -> PersistentLexicalProfile? {
        let loaded = beforeStamp != nil ? Self.loadProfile(from: jsonURL) : nil
        let afterStamp = fileStatStamp(at: jsonURL)
        beforeCommitHook?()
        lock.lock()
        if stateGeneration == observedGeneration {
            profile = loaded
            let stampUnchanged = (afterStamp == beforeStamp)
            hasLoadedFromDisk = stampUnchanged
            lastDiskStamp = stampUnchanged ? beforeStamp : nil
            stateGeneration &+= 1
        }
        let current = profile
        lock.unlock()
        return current
    }

    private static func loadProfile(from url: URL) -> PersistentLexicalProfile? {
        guard let data = try? readBoundedData(at: url, limit: maximumAcceptedStoreFileByteCount) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PersistentLexicalProfile.self, from: data)
    }
}

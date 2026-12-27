import CryptoKit
import Foundation

public enum TypingEventStoreError: Error, Equatable {
    case pendingContentChanged
}

struct TypingEventInventory: Sendable, Equatable {
    var eventCount: Int
    var byteCount: Int
    var protectedEventCount: Int
    var unprotectedEventCount: Int
    var oldestEventTimestamp: Date?
    var endsWithNewline: Bool = true

    static let empty = TypingEventInventory(
        eventCount: 0,
        byteCount: 0,
        protectedEventCount: 0,
        unprotectedEventCount: 0,
        oldestEventTimestamp: nil,
        endsWithNewline: true
    )

    var isProtectedOnly: Bool {
        protectedEventCount > 0 && unprotectedEventCount == 0
    }
}

struct TypingEventSnapshot: Sendable, Equatable {
    var rawData: Data
    var requestData: Data
    var events: [AITypingEvent]
    var claimedEventCount: Int

    var rawContent: String {
        String(decoding: rawData, as: UTF8.self)
    }

    var byteCount: Int {
        rawData.count
    }

    var requestContent: String {
        String(decoding: requestData, as: UTF8.self)
    }
}

struct TypingEventRetentionPolicy: Sendable, Equatable {
    var maximumPendingEventCount: Int = 500
    var maximumPendingByteCount: Int = 1_048_576
    var compactedPendingEventCount: Int = 450
    var compactedPendingByteCount: Int = 786_432
    var maximumDigestEventCount: Int = 50
    var maximumDigestByteCount: Int = 48 * 1_024
    var maximumTextScalarCount: Int = 2_048
    var processedMaximumAge: TimeInterval = 7 * 24 * 60 * 60
    var processedMaximumFileCount: Int = 100
    var processedMaximumByteCount: Int = 10 * 1_048_576

    static let `default` = TypingEventRetentionPolicy()
}

struct TypingEventAppendResult: Sendable, Equatable {
    var inventory: TypingEventInventory
    var truncatedScalarCount: Int
    var droppedEventCount: Int
    var droppedByteCount: Int
}

struct TypingEventArchiveResult: Sendable, Equatable {
    var deletedFileCount: Int
    var deletedByteCount: Int
    var archived: Bool = false

    static let empty = TypingEventArchiveResult(
        deletedFileCount: 0,
        deletedByteCount: 0,
        archived: false
    )
}

private struct TypingEventInventoryCacheEntry: Sendable {
    var stamp: FileStatStamp
    var inventory: TypingEventInventory
}

private final class TypingEventInventoryCache: @unchecked Sendable {
    static let maximumEntryCount = 16

    private let lock = NSLock()
    private var entries: [String: TypingEventInventoryCacheEntry] = [:]
    private var accessOrder: [String] = []

    func inventory(forKey key: String, matching stamp: FileStatStamp) -> TypingEventInventory? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key], entry.stamp == stamp else {
            return nil
        }
        touch(key)
        return entry.inventory
    }

    func store(_ inventory: TypingEventInventory, stamp: FileStatStamp, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        entries[key] = TypingEventInventoryCacheEntry(stamp: stamp, inventory: inventory)
        touch(key)
        while entries.count > Self.maximumEntryCount, let oldestKey = accessOrder.first {
            accessOrder.removeFirst()
            entries.removeValue(forKey: oldestKey)
        }
    }

    func remove(forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        entries.removeValue(forKey: key)
        accessOrder.removeAll { $0 == key }
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    private func touch(_ key: String) {
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
    }
}

private let typingEventInventoryCache = TypingEventInventoryCache()

public final class TypingEventStore: @unchecked Sendable {
    private let eventsFileURL: URL
    private let lockFileURL: URL
    private let processedDirectoryURL: URL
    private let fileManager: FileManager
    private let retentionPolicy: TypingEventRetentionPolicy
    private let now: @Sendable () -> Date
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        eventsDirectoryURL: URL = AIUserDirectory.defaultDirectory().eventsDirectoryURL,
        fileManager: FileManager = .default
    ) {
        self.eventsFileURL = eventsDirectoryURL.appendingPathComponent("typing-events.jsonl")
        self.lockFileURL = eventsDirectoryURL.appendingPathComponent("typing-events.lock")
        self.processedDirectoryURL = eventsDirectoryURL.appendingPathComponent("processed", isDirectory: true)
        self.fileManager = fileManager
        self.retentionPolicy = .default
        self.now = Date.init
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.decoder.dateDecodingStrategy = .iso8601
    }

    init(
        eventsDirectoryURL: URL,
        fileManager: FileManager = .default,
        retentionPolicy: TypingEventRetentionPolicy,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.eventsFileURL = eventsDirectoryURL.appendingPathComponent("typing-events.jsonl")
        self.lockFileURL = eventsDirectoryURL.appendingPathComponent("typing-events.lock")
        self.processedDirectoryURL = eventsDirectoryURL.appendingPathComponent("processed", isDirectory: true)
        self.fileManager = fileManager
        self.retentionPolicy = retentionPolicy
        self.now = now
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.decoder.dateDecodingStrategy = .iso8601
    }

    public func append(_ event: AITypingEvent) async throws {
        _ = try appendBounded(event)
    }

    func appendBounded(_ event: AITypingEvent) throws -> TypingEventAppendResult {
        try withTypingEventFileLock {
            var boundedEvent = event
            let rawResult = boundedText(event.rawInput)
            let committedResult = boundedText(event.committedText)
            let appBundleIDResult = boundedText(event.appBundleID)
            let appNameResult = boundedText(event.appName)
            let candidateSourceResult = boundedText(event.candidateSource)
            boundedEvent.rawInput = rawResult.text
            boundedEvent.committedText = committedResult.text
            boundedEvent.appBundleID = appBundleIDResult.text
            boundedEvent.appName = appNameResult.text
            boundedEvent.candidateSource = candidateSourceResult.text

            let existingInventory = try inventorySynchronously()
            let encoded = try encoder.encode(boundedEvent)
            let appendedByteCount = try appendJSONLLine(encoded, to: eventsFileURL, fileManager: fileManager)

            var inventory = existingInventory
            inventory.eventCount += 1
            inventory.byteCount += appendedByteCount
            inventory.endsWithNewline = true
            if Self.isProtectedOnlyEvent(boundedEvent) {
                inventory.protectedEventCount += 1
            } else {
                inventory.unprotectedEventCount += 1
            }
            if boundedEvent.timestamp.timeIntervalSince1970.isFinite {
                if let oldestEventTimestamp = inventory.oldestEventTimestamp {
                    inventory.oldestEventTimestamp = min(oldestEventTimestamp, boundedEvent.timestamp)
                } else {
                    inventory.oldestEventTimestamp = boundedEvent.timestamp
                }
            }
            cacheInventory(inventory)

            var droppedEventCount = 0
            var droppedByteCount = 0
            if inventory.eventCount > retentionPolicy.maximumPendingEventCount
                || inventory.byteCount > retentionPolicy.maximumPendingByteCount {
                let compaction = try compactPendingSynchronously(originalEventCount: inventory.eventCount)
                inventory = compaction.inventory
                droppedEventCount = compaction.droppedEventCount
                droppedByteCount = compaction.droppedByteCount
            }

            return TypingEventAppendResult(
                inventory: inventory,
                truncatedScalarCount: rawResult.removedScalarCount
                    + committedResult.removedScalarCount
                    + appBundleIDResult.removedScalarCount
                    + appNameResult.removedScalarCount
                    + candidateSourceResult.removedScalarCount,
                droppedEventCount: droppedEventCount,
                droppedByteCount: droppedByteCount
            )
        }
    }

    func inventory() throws -> TypingEventInventory {
        try withTypingEventFileLock {
            try inventorySynchronously()
        }
    }

    public func pendingEvents() async throws -> [AITypingEvent] {
        try withTypingEventFileLock {
            try fullSnapshotSynchronously().events
        }
    }

    public func pendingRawContent() async throws -> String {
        try withTypingEventFileLock {
            try fullSnapshotSynchronously().rawContent
        }
    }

    public func pendingSnapshot() async throws -> (rawContent: String, events: [AITypingEvent]) {
        try withTypingEventFileLock {
            let snapshot = try fullSnapshotSynchronously()
            return (snapshot.rawContent, snapshot.events)
        }
    }

    func pendingDigestSnapshot() throws -> TypingEventSnapshot {
        try withTypingEventFileLock {
            guard fileManager.fileExists(atPath: eventsFileURL.path) else {
                return TypingEventSnapshot(
                    rawData: Data(),
                    requestData: Data(),
                    events: [],
                    claimedEventCount: 0
                )
            }
            let rawData = try readDigestPrefixSynchronously()
            return decodeSnapshot(
                rawData,
                requestByteLimit: retentionPolicy.maximumDigestByteCount
            )
        }
    }

    func pendingFullSnapshot() throws -> TypingEventSnapshot {
        try withTypingEventFileLock {
            try fullSnapshotSynchronously()
        }
    }

    public func archivePendingEvents() async throws {
        try withTypingEventFileLock {
            let rawData = try fullSnapshotSynchronously().rawData
            _ = try archivePendingEventsSynchronously(matchingRawData: rawData)
        }
    }

    public func archivePendingEvents(matchingRawContent rawContent: String) async throws {
        try withTypingEventFileLock {
            _ = try archivePendingEventsSynchronously(matchingRawData: Data(rawContent.utf8))
        }
    }

    public func commitPendingEvents(
        matchingRawContent rawContent: String,
        beforeArchive: @Sendable () throws -> Void
    ) throws {
        try withTypingEventFileLock {
            _ = try archivePendingEventsSynchronously(
                matchingRawData: Data(rawContent.utf8),
                beforeArchive: beforeArchive
            )
        }
    }

    func commitPendingEvents(
        matching snapshot: TypingEventSnapshot,
        beforeArchive: @Sendable () throws -> Void
    ) throws -> TypingEventArchiveResult {
        try withTypingEventFileLock {
            try archivePendingEventsSynchronously(
                matchingRawData: snapshot.rawData,
                beforeArchive: beforeArchive
            )
        }
    }

    @discardableResult
    func archivePendingEvents(matching snapshot: TypingEventSnapshot) throws -> TypingEventArchiveResult {
        try withTypingEventFileLock {
            if snapshot.events.isEmpty,
               snapshot.claimedEventCount > 0,
               snapshot.rawData.count >= retentionPolicy.maximumDigestByteCount {
                return try archiveOversizedDigestLineSynchronously(expectedRawData: snapshot.rawData)
            }
            return try archivePendingEventsSynchronously(matchingRawData: snapshot.rawData)
        }
    }

    static func resetInventoryCacheForTesting(eventsDirectoryURL: URL) {
        let eventsFileURL = eventsDirectoryURL.appendingPathComponent("typing-events.jsonl")
        typingEventInventoryCache.remove(forKey: normalizedPath(for: eventsFileURL))
    }

    static var inventoryCacheCountForTesting: Int {
        typingEventInventoryCache.count
    }

    static let maximumInventoryCacheEntryCount = TypingEventInventoryCache.maximumEntryCount

    static func isProtectedOnlyEvent(_ event: AITypingEvent) -> Bool {
        guard event.candidateSource == "protected" else {
            return false
        }
        let protectedValues = [event.rawInput, event.committedText].compactMap { $0 }
        return !protectedValues.isEmpty
            && protectedValues.allSatisfy { $0.hasPrefix("protected:") }
    }

    // MARK: - Private Storage Helpers

    private func withTypingEventFileLock<T>(_ body: () throws -> T) throws -> T {
        try withExclusiveFileLock(
            inProcessLock: typingEventFileLock,
            lockURL: lockFileURL,
            fileManager: fileManager,
            body
        )
    }

    private func boundedText(_ text: String?) -> (text: String?, removedScalarCount: Int) {
        guard let text else {
            return (nil, 0)
        }
        let scalars = text.unicodeScalars
        guard scalars.count > retentionPolicy.maximumTextScalarCount else {
            return (text, 0)
        }
        let prefix = String(String.UnicodeScalarView(scalars.prefix(retentionPolicy.maximumTextScalarCount)))
        return (prefix, scalars.count - retentionPolicy.maximumTextScalarCount)
    }

    private func boundedText(_ text: String) -> (text: String, removedScalarCount: Int) {
        let result = boundedText(Optional(text))
        return (result.text ?? "", result.removedScalarCount)
    }

    private func inventorySynchronously() throws -> TypingEventInventory {
        let key = Self.normalizedPath(for: eventsFileURL)
        guard let stamp = fileStatStamp(at: eventsFileURL) else {
            typingEventInventoryCache.remove(forKey: key)
            return .empty
        }
        if stamp.size > Int64(retentionPolicy.maximumPendingByteCount) {
            return try compactPendingSynchronously(originalEventCount: nil).inventory
        }
        if let cached = typingEventInventoryCache.inventory(forKey: key, matching: stamp) {
            return cached
        }

        let data: Data
        do {
            data = try readBoundedData(at: eventsFileURL, limit: retentionPolicy.maximumPendingByteCount)
        } catch let error as CocoaError where error.code == .fileReadTooLarge {
            return try compactPendingSynchronously(originalEventCount: nil).inventory
        } catch {
            if isStorageNoSuchFileError(error) {
                typingEventInventoryCache.remove(forKey: key)
                return .empty
            }
            throw error
        }

        let inventory = inventory(for: data)
        if inventory.eventCount > retentionPolicy.maximumPendingEventCount
            || inventory.byteCount > retentionPolicy.maximumPendingByteCount {
            return try compactPendingSynchronously(originalEventCount: inventory.eventCount).inventory
        }
        if let latestStamp = fileStatStamp(at: eventsFileURL), latestStamp == stamp {
            typingEventInventoryCache.store(inventory, stamp: stamp, forKey: key)
        } else {
            typingEventInventoryCache.remove(forKey: key)
        }
        return inventory
    }

    private func cacheInventory(_ inventory: TypingEventInventory) {
        let key = Self.normalizedPath(for: eventsFileURL)
        if let stamp = fileStatStamp(at: eventsFileURL) {
            typingEventInventoryCache.store(inventory, stamp: stamp, forKey: key)
        } else {
            typingEventInventoryCache.remove(forKey: key)
        }
    }

    private func compactPendingSynchronously(
        originalEventCount: Int?
    ) throws -> (
        inventory: TypingEventInventory,
        droppedEventCount: Int,
        droppedByteCount: Int
    ) {
        let handle = try FileHandle(forReadingFrom: eventsFileURL)
        defer { try? handle.close() }
        let fileLength = try handle.seekToEnd()
        guard fileLength <= UInt64(Int.max) else {
            throw TypingEventStoreError.pendingContentChanged
        }
        let originalByteCount = Int(fileLength)
        let compactedEventLimit = min(
            retentionPolicy.compactedPendingEventCount,
            retentionPolicy.maximumPendingEventCount
        )
        let compactedByteLimit = min(
            retentionPolicy.compactedPendingByteCount,
            retentionPolicy.maximumPendingByteCount
        )
        let suffixStart = max(0, originalByteCount - compactedByteLimit)
        var tailData = try readSlice(
            from: handle,
            offset: suffixStart,
            byteCount: max(0, originalByteCount - suffixStart)
        )
        if suffixStart > 0 {
            let precedingByte = try readSlice(from: handle, offset: suffixStart - 1, byteCount: 1).first
            if precedingByte != 0x0A {
                if let newline = tailData.firstIndex(of: 0x0A) {
                    tailData = Data(tailData[tailData.index(after: newline)...])
                } else {
                    tailData = Data()
                }
            }
        }
        let tailLines = Self.lines(in: tailData)
        var retainedReversed: [Data] = []
        var retainedByteCount = 0
        for line in tailLines.reversed() {
            guard retainedReversed.count < compactedEventLimit else {
                break
            }
            guard line.count <= retentionPolicy.maximumDigestByteCount else {
                continue
            }
            guard retainedByteCount + line.count <= compactedByteLimit else {
                continue
            }
            retainedReversed.append(line)
            retainedByteCount += line.count
        }
        var retainedData = Data(capacity: retainedByteCount)
        for line in retainedReversed.reversed() {
            retainedData.append(line)
        }
        try secureAtomicWrite(retainedData, to: eventsFileURL, fileManager: fileManager)
        let retainedInventory = inventory(for: retainedData)
        cacheInventory(retainedInventory)
        return (
            retainedInventory,
            originalEventCount.map { max(0, $0 - retainedInventory.eventCount) }
                ?? (originalByteCount > retainedData.count ? 1 : 0),
            max(0, originalByteCount - retainedData.count)
        )
    }

    private func fullSnapshotSynchronously() throws -> TypingEventSnapshot {
        guard fileManager.fileExists(atPath: eventsFileURL.path) else {
            return TypingEventSnapshot(
                rawData: Data(),
                requestData: Data(),
                events: [],
                claimedEventCount: 0
            )
        }
        let data: Data
        do {
            data = try readBoundedData(at: eventsFileURL, limit: retentionPolicy.maximumPendingByteCount)
        } catch let error as CocoaError where error.code == .fileReadTooLarge {
            _ = try compactPendingSynchronously(originalEventCount: nil)
            data = try readBoundedData(at: eventsFileURL, limit: retentionPolicy.maximumPendingByteCount)
        }
        return decodeSnapshot(data)
    }

    private func readDigestPrefixSynchronously() throws -> Data {
        let handle = try FileHandle(forReadingFrom: eventsFileURL)
        defer { try? handle.close() }
        var buffer = Data()
        let chunkSize = 64 * 1_024
        while true {
            let remainingByteBudget = max(1, retentionPolicy.maximumDigestByteCount - buffer.count)
            let chunk = try handle.read(upToCount: min(chunkSize, remainingByteBudget)) ?? Data()
            let reachedEnd = chunk.isEmpty
            buffer.append(chunk)
            let prefix = digestPrefixLength(in: buffer, reachedEnd: reachedEnd)
            if prefix.shouldStop {
                return Data(buffer.prefix(prefix.byteCount))
            }
            if reachedEnd {
                return buffer
            }
        }
    }

    private func readSlice(from handle: FileHandle, offset: Int, byteCount: Int) throws -> Data {
        guard byteCount > 0 else { return Data() }
        try handle.seek(toOffset: UInt64(offset))
        var data = Data()
        data.reserveCapacity(byteCount)
        while data.count < byteCount {
            let remaining = byteCount - data.count
            let chunk = try handle.read(upToCount: min(64 * 1_024, remaining)) ?? Data()
            guard !chunk.isEmpty else { break }
            data.append(chunk)
        }
        return data
    }

    private func digestPrefixLength(in data: Data, reachedEnd: Bool) -> (byteCount: Int, shouldStop: Bool) {
        var claimedCount = 0
        var claimedByteCount = 0
        var lineStart = data.startIndex
        for index in data.indices where data[index] == 0x0A {
            let lineEnd = data.index(after: index)
            let lineByteCount = data.distance(from: lineStart, to: lineEnd)
            if claimedCount > 0,
               (claimedCount >= retentionPolicy.maximumDigestEventCount
                || claimedByteCount + lineByteCount > retentionPolicy.maximumDigestByteCount) {
                return (claimedByteCount, true)
            }
            claimedCount += 1
            claimedByteCount += lineByteCount
            lineStart = lineEnd
            if claimedCount >= retentionPolicy.maximumDigestEventCount
                || claimedByteCount >= retentionPolicy.maximumDigestByteCount {
                return (claimedByteCount, true)
            }
        }
        if reachedEnd, lineStart < data.endIndex {
            let trailingByteCount = data.distance(from: lineStart, to: data.endIndex)
            if claimedCount == 0 {
                claimedByteCount += min(trailingByteCount, retentionPolicy.maximumDigestByteCount)
            } else if claimedCount < retentionPolicy.maximumDigestEventCount
                && claimedByteCount + trailingByteCount <= retentionPolicy.maximumDigestByteCount {
                claimedByteCount += trailingByteCount
            }
            return (claimedByteCount, true)
        }
        if data.count >= retentionPolicy.maximumDigestByteCount {
            return (
                claimedByteCount > 0 ? claimedByteCount : retentionPolicy.maximumDigestByteCount,
                true
            )
        }
        return (claimedByteCount, false)
    }

    private func decodeSnapshot(
        _ rawData: Data,
        requestByteLimit: Int? = nil
    ) -> TypingEventSnapshot {
        let lines = Self.lines(in: rawData)
        var events: [AITypingEvent] = []
        var requestData = Data()
        for line in lines {
            guard let event = decodeEvent(line) else {
                continue
            }
            var requestLine = line
            if requestLine.last != 0x0A {
                requestLine.append(0x0A)
            }
            if let requestByteLimit,
               requestData.count + requestLine.count > requestByteLimit {
                continue
            }
            events.append(event)
            requestData.append(requestLine)
        }
        return TypingEventSnapshot(
            rawData: rawData,
            requestData: requestData,
            events: events,
            claimedEventCount: lines.count
        )
    }

    private func inventory(for data: Data) -> TypingEventInventory {
        let lines = Self.lines(in: data)
        var protectedCount = 0
        var unprotectedCount = 0
        var oldestEventTimestamp: Date?
        for line in lines {
            guard let event = decodeEvent(line) else {
                continue
            }
            if Self.isProtectedOnlyEvent(event) {
                protectedCount += 1
            } else {
                unprotectedCount += 1
            }
            if event.timestamp.timeIntervalSince1970.isFinite {
                oldestEventTimestamp = oldestEventTimestamp.map {
                    min($0, event.timestamp)
                } ?? event.timestamp
            }
        }
        return TypingEventInventory(
            eventCount: lines.count,
            byteCount: data.count,
            protectedEventCount: protectedCount,
            unprotectedEventCount: unprotectedCount,
            oldestEventTimestamp: oldestEventTimestamp,
            endsWithNewline: data.isEmpty || data.last == 0x0A
        )
    }

    private func decodeEvent(_ line: Data) -> AITypingEvent? {
        var payload = line
        if payload.last == 0x0A { payload.removeLast() }
        if payload.last == 0x0D { payload.removeLast() }
        guard !payload.isEmpty else { return nil }
        return try? decoder.decode(AITypingEvent.self, from: payload)
    }

    private func archivePendingEventsSynchronously(
        matchingRawData rawData: Data,
        beforeArchive: @Sendable () throws -> Void = {}
    ) throws -> TypingEventArchiveResult {
        guard !rawData.isEmpty,
              fileManager.fileExists(atPath: eventsFileURL.path) else {
            return .empty
        }
        let currentData: Data
        do {
            currentData = try readBoundedData(at: eventsFileURL, limit: retentionPolicy.maximumPendingByteCount)
        } catch let error as CocoaError where error.code == .fileReadTooLarge {
            throw TypingEventStoreError.pendingContentChanged
        }
        guard currentData.starts(with: rawData) else {
            throw TypingEventStoreError.pendingContentChanged
        }
        try beforeArchive()
        try createPrivateDirectory(at: processedDirectoryURL, fileManager: fileManager)
        let destination = processedDirectoryURL.appendingPathComponent(archiveFilename(for: rawData))
        try secureAtomicWrite(rawData, to: destination, fileManager: fileManager)
        let pruneResult = pruneProcessedArchivesSynchronously(protecting: destination)

        var remainingOffset = rawData.count
        if rawData.last != 0x0A,
           remainingOffset < currentData.count,
           currentData[currentData.index(currentData.startIndex, offsetBy: remainingOffset)] == 0x0A {
            remainingOffset += 1
        }
        let remainingData = Data(currentData.dropFirst(remainingOffset))
        if remainingData.isEmpty {
            try fileManager.removeItem(at: eventsFileURL)
        } else {
            try secureAtomicWrite(remainingData, to: eventsFileURL, fileManager: fileManager)
        }
        cacheInventory(inventory(for: remainingData))
        var result = pruneResult
        result.archived = true
        return result
    }

    private func archiveOversizedDigestLineSynchronously(expectedRawData: Data) throws -> TypingEventArchiveResult {
        guard fileManager.fileExists(atPath: eventsFileURL.path) else { return .empty }
        let currentData: Data
        do {
            currentData = try readBoundedData(at: eventsFileURL, limit: retentionPolicy.maximumPendingByteCount)
        } catch let error as CocoaError where error.code == .fileReadTooLarge {
            throw TypingEventStoreError.pendingContentChanged
        }
        guard currentData.starts(with: expectedRawData), !currentData.isEmpty else {
            throw TypingEventStoreError.pendingContentChanged
        }
        let lineEnd = currentData.firstIndex(of: 0x0A).map { currentData.index(after: $0) } ?? currentData.endIndex
        let line = Data(currentData[..<lineEnd])
        try createPrivateDirectory(at: processedDirectoryURL, fileManager: fileManager)
        let destination = processedDirectoryURL.appendingPathComponent(archiveFilename(for: line))
        try secureAtomicWrite(line, to: destination, fileManager: fileManager)
        let pruneResult = pruneProcessedArchivesSynchronously(protecting: destination)

        let remainingData = Data(currentData[lineEnd...])
        if remainingData.isEmpty {
            try fileManager.removeItem(at: eventsFileURL)
        } else {
            try secureAtomicWrite(remainingData, to: eventsFileURL, fileManager: fileManager)
        }
        cacheInventory(inventory(for: remainingData))
        var result = pruneResult
        result.archived = true
        return result
    }

    private func archiveFilename(for data: Data) -> String {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return "typing-events-\(digest).jsonl"
    }

    private func pruneProcessedArchivesSynchronously(
        protecting protectedArchiveURL: URL
    ) -> TypingEventArchiveResult {
        let protectedArchivePath = Self.normalizedPath(for: protectedArchiveURL)
        guard let urls = try? fileManager.contentsOfDirectory(
            at: processedDirectoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return .empty
        }
        struct Archive {
            var url: URL
            var date: Date
            var byteCount: Int
        }
        var archives = urls.compactMap { url -> Archive? in
            guard url.lastPathComponent.hasPrefix("typing-events-"),
                  url.pathExtension == "jsonl",
                  let values = try? url.resourceValues(forKeys: [
                      .contentModificationDateKey,
                      .fileSizeKey,
                      .isRegularFileKey
                  ]),
                  values.isRegularFile != false else {
                return nil
            }
            return Archive(
                url: url,
                date: values.contentModificationDate ?? .distantPast,
                byteCount: values.fileSize ?? 0
            )
        }
        archives.sort { lhs, rhs in
            if lhs.date == rhs.date {
                return lhs.url.lastPathComponent < rhs.url.lastPathComponent
            }
            return lhs.date < rhs.date
        }

        let cutoff = now().addingTimeInterval(-retentionPolicy.processedMaximumAge)
        var remainingCount = archives.count
        var remainingBytes = archives.reduce(0) { $0 + $1.byteCount }
        var deletedCount = 0
        var deletedBytes = 0
        for archive in archives {
            guard Self.normalizedPath(for: archive.url) != protectedArchivePath else {
                continue
            }
            let expired = archive.date < cutoff
            let overCount = remainingCount > retentionPolicy.processedMaximumFileCount
            let overBytes = remainingBytes > retentionPolicy.processedMaximumByteCount
            guard expired || overCount || overBytes else {
                continue
            }
            do {
                try fileManager.removeItem(at: archive.url)
                remainingCount -= 1
                remainingBytes -= archive.byteCount
                deletedCount += 1
                deletedBytes += archive.byteCount
            } catch {
                continue
            }
        }
        return TypingEventArchiveResult(
            deletedFileCount: deletedCount,
            deletedByteCount: deletedBytes
        )
    }

    private static func normalizedPath(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func lines(in data: Data) -> [Data] {
        guard !data.isEmpty else { return [] }
        var lines: [Data] = []
        var start = data.startIndex
        for index in data.indices where data[index] == 0x0A {
            let end = data.index(after: index)
            if start < end {
                lines.append(Data(data[start..<end]))
            }
            start = end
        }
        if start < data.endIndex {
            lines.append(Data(data[start..<data.endIndex]))
        }
        return lines.filter { line in
            line.contains { $0 != 0x0A && $0 != 0x0D }
        }
    }
}

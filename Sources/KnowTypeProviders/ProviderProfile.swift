import Foundation
import KnowTypeCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct ProviderProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var displayName: String
    public var kind: ProviderKind
    public var baseURL: URL
    public var model: String
    public var timeoutSeconds: TimeInterval
    public var headers: [String: String]
    public var secretName: String?
    public var customBodyTemplate: String?
    public var customResponsePath: String?
    public var isDefault: Bool

    public init(
        id: String = UUID().uuidString,
        displayName: String,
        kind: ProviderKind,
        baseURL: URL,
        model: String,
        timeoutSeconds: TimeInterval = 20,
        headers: [String: String] = [:],
        secretName: String? = nil,
        customBodyTemplate: String? = nil,
        customResponsePath: String? = nil,
        isDefault: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.baseURL = baseURL
        self.model = model
        self.timeoutSeconds = timeoutSeconds
        self.headers = headers
        self.secretName = secretName
        self.customBodyTemplate = customBodyTemplate
        self.customResponsePath = customResponsePath
        self.isDefault = isDefault
    }
}

public struct ProviderProfilesFile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var revision: UInt64
    public var profiles: [ProviderProfile]

    public init(
        schemaVersion: Int = ProviderProfilesFile.currentSchemaVersion,
        revision: UInt64 = 0,
        profiles: [ProviderProfile] = []
    ) {
        self.schemaVersion = schemaVersion
        self.revision = revision
        self.profiles = profiles
    }

    public var isUninitializedEmpty: Bool {
        revision == 0 && profiles.isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case revision
        case profiles
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        guard (1...Self.currentSchemaVersion).contains(schemaVersion) else {
            throw ProviderProfileStoreError.unsupportedSchemaVersion(schemaVersion)
        }

        self.schemaVersion = schemaVersion
        if schemaVersion == 1 {
            self.revision = try container.decodeIfPresent(UInt64.self, forKey: .revision) ?? 0
        } else {
            self.revision = try container.decode(UInt64.self, forKey: .revision)
        }
        self.profiles = try container.decode([ProviderProfile].self, forKey: .profiles)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(revision, forKey: .revision)
        try container.encode(profiles, forKey: .profiles)
    }
}

public protocol ProviderProfileStore: Sendable {
    func loadProfiles() throws -> ProviderProfilesFile
    func withSharedLock<T>(_ body: (ProviderProfilesFile) throws -> T) throws -> T
    func saveProfiles(_ profiles: ProviderProfilesFile) throws
    func transactProfiles(
        expectedRevision: UInt64,
        _ mutation: (ProviderProfilesFile) throws -> ProviderProfilesFile
    ) throws -> ProviderProfilesFile
    func transactProfiles(
        expectedRevision: UInt64,
        _ mutation: (ProviderProfilesFile) throws -> ProviderProfilesFile,
        onCommitFailure: () -> Void
    ) throws -> ProviderProfilesFile
    func deleteSecretIfUnreferenced(
        _ secretName: String,
        from secretStore: any SecretStore
    ) throws
}

public extension ProviderProfileStore {
    func withSharedLock<T>(_ body: (ProviderProfilesFile) throws -> T) throws -> T {
        try body(try loadProfiles())
    }

    func transactProfiles(
        expectedRevision: UInt64,
        _ mutation: (ProviderProfilesFile) throws -> ProviderProfilesFile
    ) throws -> ProviderProfilesFile {
        let current = try loadProfiles()
        guard current.revision == expectedRevision else {
            throw ProviderProfileStoreError.revisionConflict(
                expected: expectedRevision,
                actual: current.revision
            )
        }
        guard current.revision < UInt64.max else {
            throw ProviderProfileStoreError.revisionOverflow
        }

        var updated = try mutation(current)
        updated.schemaVersion = ProviderProfilesFile.currentSchemaVersion
        updated.revision = current.revision + 1
        try saveProfiles(updated)
        return updated
    }

    func transactProfiles(
        expectedRevision: UInt64,
        _ mutation: (ProviderProfilesFile) throws -> ProviderProfilesFile,
        onCommitFailure: () -> Void
    ) throws -> ProviderProfilesFile {
        var enteredMutation = false
        do {
            return try transactProfiles(expectedRevision: expectedRevision) { current in
                enteredMutation = true
                return try mutation(current)
            }
        } catch {
            if enteredMutation {
                onCommitFailure()
            }
            throw error
        }
    }

    func deleteSecretIfUnreferenced(
        _ secretName: String,
        from secretStore: any SecretStore
    ) throws {
        let current = try loadProfiles()
        guard !current.profiles.contains(where: { $0.secretName == secretName }) else {
            return
        }
        try secretStore.deleteSecret(named: secretName)
    }
}

public enum ProviderProfileStoreError: Error, Equatable, LocalizedError {
    case unsupportedSchemaVersion(Int)
    case revisionConflict(expected: UInt64, actual: UInt64)
    case revisionOverflow
    case lockFailed(path: String, code: Int32)
    case filePermissionUpdateFailed(path: String, code: Int32)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let version):
            return "Unsupported provider profile schema version: \(version)"
        case .revisionConflict(let expected, let actual):
            return "Provider profile revision conflict (expected \(expected), found \(actual))"
        case .revisionOverflow:
            return "Provider profile revision cannot be incremented"
        case .lockFailed(let path, let code):
            return "Could not lock provider profiles at \(path) (errno \(code))"
        case .filePermissionUpdateFailed(let path, let code):
            return "Could not restrict provider profile file permissions at \(path) (errno \(code))"
        }
    }
}

public enum LegacyProviderProfileStorageState: String, Sendable, Equatable {
    case unmanaged
    case absent
    case configuration
    case tombstone
}

private struct LegacyProviderProfilesEnvelope: Decodable {
    var schemaVersion: Int
    var revision: UInt64
    var profiles: [ProviderProfile]

    public var isUninitializedEmpty: Bool {
        revision == 0 && profiles.isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case revision
        case profiles
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        revision = try container.decodeIfPresent(UInt64.self, forKey: .revision) ?? 0
        profiles = try container.decode([ProviderProfile].self, forKey: .profiles)
    }
}

public protocol ProviderProfileRevisionSignaling: Sendable {
    func postProviderProfilesChanged(revision: UInt64)
}

public struct DistributedProviderProfileRevisionSignal: ProviderProfileRevisionSignaling {
    public static let notificationName = Notification.Name(
        "com.knowtype.provider-profiles.revision-changed"
    )

    public init() {}

    public func postProviderProfilesChanged(revision: UInt64) {
        #if os(macOS)
        DistributedNotificationCenter.default().postNotificationName(
            Self.notificationName,
            object: nil,
            userInfo: ["revision": NSNumber(value: revision)],
            deliverImmediately: true
        )
        #endif
    }

    public func revisionUpdates() -> AsyncStream<UInt64> {
        #if os(macOS)
        return AsyncStream { continuation in
            let observation = DistributedProviderProfileRevisionObservation(
                continuation: continuation
            )
            continuation.onTermination = { _ in
                observation.cancel()
            }
        }
        #else
        return AsyncStream { _ in }
        #endif
    }

    static func validatedRevision(from userInfo: [AnyHashable: Any]?) -> UInt64? {
        guard let rawValue = userInfo?["revision"] else {
            return nil
        }
        return JSONValueTyping.nonNegativeUInt64(rawValue)
    }
}

#if os(macOS)
private final class DistributedProviderProfileRevisionObservation: @unchecked Sendable {
    private let lock = NSLock()
    private var token: NSObjectProtocol?

    init(continuation: AsyncStream<UInt64>.Continuation) {
        token = DistributedNotificationCenter.default().addObserver(
            forName: DistributedProviderProfileRevisionSignal.notificationName,
            object: nil,
            queue: nil
        ) { notification in
            guard let revision = DistributedProviderProfileRevisionSignal.validatedRevision(
                from: notification.userInfo
            ) else {
                return
            }
            continuation.yield(revision)
        }
    }

    func cancel() {
        lock.lock()
        let token = self.token
        self.token = nil
        lock.unlock()
        if let token {
            DistributedNotificationCenter.default().removeObserver(token)
        }
    }

    deinit {
        cancel()
    }
}
#endif

public struct FileProviderProfileStore: ProviderProfileStore {
    public static let canonicalFilename = "providers.v2.json"
    public static let legacyFilename = "providers.json"
    public static let legacySnapshotFilename = "providers.legacy.json"
    public static let legacyTombstoneSchemaVersion = "migrated-to-providers.v2.json"

    public let fileURL: URL
    public let lockFileURL: URL
    public let legacyFileURL: URL?
    public let legacySnapshotURL: URL?
    private let revisionSignal: any ProviderProfileRevisionSignaling

    public init(
        fileURL: URL,
        legacyFileURL: URL? = nil,
        legacySnapshotURL: URL? = nil,
        revisionSignal: any ProviderProfileRevisionSignaling = DistributedProviderProfileRevisionSignal()
    ) {
        self.fileURL = fileURL
        self.lockFileURL = fileURL.appendingPathExtension("lock")
        self.legacyFileURL = legacyFileURL
        self.legacySnapshotURL = legacySnapshotURL
        self.revisionSignal = revisionSignal
    }

    public static func defaultStore(createDirectory: Bool = true) throws -> FileProviderProfileStore {
        let directory = KnowTypeApplicationSupport.directoryURL(create: false)
        if createDirectory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return FileProviderProfileStore(
            fileURL: directory.appendingPathComponent(Self.canonicalFilename),
            legacyFileURL: directory.appendingPathComponent(Self.legacyFilename),
            legacySnapshotURL: directory.appendingPathComponent(Self.legacySnapshotFilename)
        )
    }

    public static func defaultStore(
        applicationSupportDirectory base: URL,
        createDirectory: Bool = true
    ) throws -> FileProviderProfileStore {
        let directory = base.appendingPathComponent("KnowType", isDirectory: true)
        if createDirectory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return FileProviderProfileStore(
            fileURL: directory.appendingPathComponent(Self.canonicalFilename),
            legacyFileURL: directory.appendingPathComponent(Self.legacyFilename),
            legacySnapshotURL: directory.appendingPathComponent(Self.legacySnapshotFilename)
        )
    }

    public func loadProfiles() throws -> ProviderProfilesFile {
        try withSharedLock { $0 }
    }

    public func withSharedLock<T>(
        _ body: (ProviderProfilesFile) throws -> T
    ) throws -> T {
        let directory = lockFileURL.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return try body(ProviderProfilesFile())
        }
        return try withSharedReadLock(
            read: { try loadProfilesWithoutLock() },
            body: body
        )
    }

    public func saveProfiles(_ profiles: ProviderProfilesFile) throws {
        _ = try transactProfiles(expectedRevision: profiles.revision) { _ in profiles }
    }

    public func legacyStorageState() -> LegacyProviderProfileStorageState {
        legacyStorageStateWithoutLock()
    }

    public func transactProfiles(
        expectedRevision: UInt64,
        _ mutation: (ProviderProfilesFile) throws -> ProviderProfilesFile
    ) throws -> ProviderProfilesFile {
        try transactProfiles(expectedRevision: expectedRevision, mutation, onCommitFailure: {})
    }

    public func transactProfiles(
        expectedRevision: UInt64,
        _ mutation: (ProviderProfilesFile) throws -> ProviderProfilesFile,
        onCommitFailure: () -> Void
    ) throws -> ProviderProfilesFile {
        let committed = try withFileLock(operation: LOCK_EX, createDirectory: true) {
            let canonicalExisted = FileManager.default.fileExists(atPath: fileURL.path)
            let legacyState = legacyStorageStateWithoutLock()
            let current = try loadProfilesWithoutLock()
            guard current.revision == expectedRevision else {
                throw ProviderProfileStoreError.revisionConflict(
                    expected: expectedRevision,
                    actual: current.revision
                )
            }
            guard current.revision < UInt64.max else {
                throw ProviderProfileStoreError.revisionOverflow
            }

            do {
                var updated = try mutation(current)
                updated.schemaVersion = ProviderProfilesFile.currentSchemaVersion
                updated.revision = current.revision + 1

                let migratingLegacy = !canonicalExisted && legacyState == .configuration
                if migratingLegacy,
                   let legacyFileURL,
                   let legacyData = try? Data(contentsOf: legacyFileURL) {
                    try writeLegacySnapshot(legacyData)
                }

                try writeProfilesWithoutLock(updated)

                if let legacyFileURL, migratingLegacy || legacyState == .tombstone {
                    try? FileManager.default.removeItem(at: legacyFileURL)
                }
                return updated
            } catch {
                onCommitFailure()
                throw error
            }
        }
        revisionSignal.postProviderProfilesChanged(revision: committed.revision)
        return committed
    }

    public func deleteSecretIfUnreferenced(
        _ secretName: String,
        from secretStore: any SecretStore
    ) throws {
        try withFileLock(operation: LOCK_EX, createDirectory: true) {
            let current = try loadProfilesWithoutLock()
            guard !current.profiles.contains(where: { $0.secretName == secretName }) else {
                return
            }
            try secretStore.deleteSecret(named: secretName)
        }
    }

    @discardableResult
    public func backupCorruptFileAndReset(
        to profiles: [ProviderProfile],
        minimumRevision: UInt64 = 0,
        timestamp: Date = Date()
    ) throws -> (file: ProviderProfilesFile, backupURL: URL?) {
        let result: (file: ProviderProfilesFile, backupURL: URL?) = try withFileLock(
            operation: LOCK_EX,
            createDirectory: true
        ) {
            let corruptFileURL: URL?
            if FileManager.default.fileExists(atPath: fileURL.path) {
                corruptFileURL = fileURL
            } else if let legacyFileURL, legacyStorageStateWithoutLock() == .configuration {
                corruptFileURL = legacyFileURL
            } else {
                corruptFileURL = nil
            }

            let extractedRevision = corruptFileURL
                .flatMap { try? Data(contentsOf: $0) }
                .map(Self.extractRevisionHint(from:)) ?? 0
            let nextRevision = try Self.monotonicResetRevision(
                extractedRevision: extractedRevision,
                minimumRevision: minimumRevision,
                timestamp: timestamp
            )

            let timestampString = Self.backupTimestampString(date: timestamp)
            let backupURL = try corruptFileURL.map {
                try Self.moveCorruptFileToBackup($0, timestamp: timestampString)
            }

            if let legacyFileURL, legacyStorageStateWithoutLock() == .tombstone {
                try? FileManager.default.removeItem(at: legacyFileURL)
            }

            let resetFile = ProviderProfilesFile(
                schemaVersion: ProviderProfilesFile.currentSchemaVersion,
                revision: nextRevision,
                profiles: profiles
            )
            try writeProfilesWithoutLock(resetFile)
            return (resetFile, backupURL)
        }
        revisionSignal.postProviderProfilesChanged(revision: result.file.revision)
        return result
    }

    public static func backupTimestampString(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    private func loadProfilesWithoutLock() throws -> ProviderProfilesFile {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode(ProviderProfilesFile.self, from: data)
        }
        if let legacyFileURL, legacyStorageStateWithoutLock() == .configuration {
            let data = try Data(contentsOf: legacyFileURL)
            let legacy = try JSONDecoder().decode(LegacyProviderProfilesEnvelope.self, from: data)
            guard (1...ProviderProfilesFile.currentSchemaVersion).contains(legacy.schemaVersion) else {
                throw ProviderProfileStoreError.unsupportedSchemaVersion(legacy.schemaVersion)
            }
            return ProviderProfilesFile(
                schemaVersion: legacy.schemaVersion,
                revision: legacy.revision,
                profiles: legacy.profiles
            )
        }
        return ProviderProfilesFile()
    }

    private func writeProfilesWithoutLock(_ profiles: ProviderProfilesFile) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(profiles)
        try Self.writeAtomicallyRestricted(data, to: fileURL)
    }

    private func legacyStorageStateWithoutLock() -> LegacyProviderProfileStorageState {
        guard let legacyFileURL else {
            return .unmanaged
        }
        guard let data = try? Data(contentsOf: legacyFileURL) else {
            return FileManager.default.fileExists(atPath: legacyFileURL.path) ? .configuration : .absent
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["schemaVersion"] as? String == Self.legacyTombstoneSchemaVersion,
              object["canonicalFile"] as? String == Self.canonicalFilename else {
            return .configuration
        }
        return .tombstone
    }

    private func writeLegacySnapshot(_ data: Data) throws {
        guard let legacySnapshotURL else {
            return
        }
        try Self.writeAtomicallyRestricted(data, to: legacySnapshotURL)
    }

    private static func extractRevisionHint(from data: Data) -> UInt64 {
        let text = String(decoding: data, as: UTF8.self)
        guard let regex = try? NSRegularExpression(pattern: #""revision"\s*:\s*(\d+)"#) else {
            return 0
        }
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var highest: UInt64 = 0
        for match in regex.matches(in: text, range: fullRange) {
            guard match.numberOfRanges > 1,
                  let valueRange = Range(match.range(at: 1), in: text),
                  let parsed = UInt64(text[valueRange]),
                  parsed < UInt64.max else {
                continue
            }
            if parsed > highest {
                highest = parsed
            }
        }
        return highest
    }

    private static func monotonicResetRevision(
        extractedRevision: UInt64,
        minimumRevision: UInt64,
        timestamp: Date
    ) throws -> UInt64 {
        let priorRevision = max(extractedRevision, minimumRevision)
        guard priorRevision < UInt64.max else {
            throw ProviderProfileStoreError.revisionOverflow
        }
        let seconds = timestamp.timeIntervalSince1970
        let timeFloor: UInt64
        if !seconds.isFinite || seconds < 1 {
            timeFloor = 1
        } else if seconds >= Double(Int64.max) {
            timeFloor = UInt64(Int64.max)
        } else {
            timeFloor = UInt64(Int64(seconds))
        }
        return max(priorRevision + 1, timeFloor)
    }

    private static func moveCorruptFileToBackup(_ sourceURL: URL, timestamp: String) throws -> URL {
        let directory = sourceURL.deletingLastPathComponent()
        var candidate = directory.appendingPathComponent(
            "\(sourceURL.lastPathComponent).corrupt.\(timestamp).bak"
        )
        if FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent(
                "\(sourceURL.lastPathComponent).corrupt.\(timestamp)-\(UUID().uuidString.prefix(8)).bak"
            )
        }
        try FileManager.default.moveItem(at: sourceURL, to: candidate)
        restrictFilePermissionsBestEffort(candidate)
        return candidate
    }

    private static func restrictFilePermissionsBestEffort(_ url: URL) {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            return
        }
        defer { _ = close(descriptor) }
        _ = fchmod(descriptor, S_IRUSR | S_IWUSR)
    }

    private static func writeTempRestrictedFile(
        data: Data,
        in directory: URL,
        prefix: String = ".knowtype-tmp."
    ) throws -> URL {
        let tempURL = directory.appendingPathComponent("\(prefix)\(UUID().uuidString)")
        let descriptor = open(
            tempURL.path,
            O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC,
            S_IRUSR | S_IWUSR
        )
        guard descriptor >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        var completed = false
        defer {
            _ = close(descriptor)
            if !completed {
                _ = unlink(tempURL.path)
            }
        }
        guard fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else {
            throw ProviderProfileStoreError.filePermissionUpdateFailed(path: tempURL.path, code: errno)
        }
        try writeAll(data, to: descriptor)
        try fsyncDescriptor(descriptor)
        completed = true
        return tempURL
    }

    private static func writeAtomicallyRestricted(_ data: Data, to destinationURL: URL) throws {
        let directory = destinationURL.deletingLastPathComponent()
        let tempURL = try writeTempRestrictedFile(data: data, in: directory)
        if rename(tempURL.path, destinationURL.path) != 0 {
            let code = errno
            _ = unlink(tempURL.path)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }

    private static func writeAll(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else {
                return
            }
            var written = 0
            while written < rawBuffer.count {
                let result = write(
                    descriptor,
                    baseAddress.advanced(by: written),
                    rawBuffer.count - written
                )
                if result < 0 {
                    if errno == EINTR {
                        continue
                    }
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                if result == 0 {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
                }
                written += result
            }
        }
    }

    private static func fsyncDescriptor(_ descriptor: Int32) throws {
        while fsync(descriptor) != 0 {
            if errno == EINTR {
                continue
            }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    private func withFileLock<T>(
        operation: Int32,
        createDirectory: Bool,
        _ body: () throws -> T
    ) throws -> T {
        try withLock(
            at: lockFileURL,
            operation: operation,
            createDirectory: createDirectory,
            body
        )
    }

    private func withSharedReadLock<ReadValue, ResultValue>(
        read: () throws -> ReadValue,
        body: (ReadValue) throws -> ResultValue
    ) throws -> ResultValue {
        let descriptor = open(lockFileURL.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        if descriptor >= 0 {
            return try runHoldingLock(
                descriptor: descriptor,
                lockURL: lockFileURL,
                operation: LOCK_SH
            ) {
                try body(try read())
            }
        }
        let firstErrno = errno
        guard firstErrno == ENOENT else {
            throw ProviderProfileStoreError.lockFailed(path: lockFileURL.path, code: firstErrno)
        }

        let unlockedReadResult = Result { try read() }

        let recheckDescriptor = open(lockFileURL.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        if recheckDescriptor >= 0 {
            return try runHoldingLock(
                descriptor: recheckDescriptor,
                lockURL: lockFileURL,
                operation: LOCK_SH
            ) {
                try body(try read())
            }
        }
        let secondErrno = errno
        guard secondErrno == ENOENT else {
            throw ProviderProfileStoreError.lockFailed(path: lockFileURL.path, code: secondErrno)
        }
        return try body(try unlockedReadResult.get())
    }

    private func withLock<T>(
        at lockURL: URL,
        operation: Int32,
        createDirectory: Bool,
        _ body: () throws -> T
    ) throws -> T {
        if operation == LOCK_SH {
            let descriptor = open(lockURL.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
            if descriptor >= 0 {
                return try runHoldingLock(
                    descriptor: descriptor,
                    lockURL: lockURL,
                    operation: operation,
                    body
                )
            }
            let firstErrno = errno
            guard firstErrno == ENOENT else {
                throw ProviderProfileStoreError.lockFailed(path: lockURL.path, code: firstErrno)
            }
            return try body()
        }

        let directory = lockURL.deletingLastPathComponent()
        if createDirectory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let descriptor = open(
            lockURL.path,
            O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW,
            S_IRUSR | S_IWUSR
        )
        guard descriptor >= 0 else {
            throw ProviderProfileStoreError.lockFailed(path: lockURL.path, code: errno)
        }
        return try runHoldingLock(
            descriptor: descriptor,
            lockURL: lockURL,
            operation: operation,
            body
        )
    }

    private func runHoldingLock<T>(
        descriptor: Int32,
        lockURL: URL,
        operation: Int32,
        _ body: () throws -> T
    ) throws -> T {
        defer {
            _ = flock(descriptor, LOCK_UN)
            _ = close(descriptor)
        }
        while flock(descriptor, operation) != 0 {
            guard errno == EINTR else {
                throw ProviderProfileStoreError.lockFailed(path: lockURL.path, code: errno)
            }
        }
        return try body()
    }
}

public protocol SecretStore: Sendable {
    func secret(named name: String) throws -> String?
    func setSecret(_ value: String, named name: String) throws
    func deleteSecret(named name: String) throws
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private var values: [String: String]
    private let lock = NSLock()

    public init(values: [String: String] = [:]) {
        self.values = values
    }

    public func secret(named name: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return values[name]
    }

    public func setSecret(_ value: String, named name: String) throws {
        lock.lock()
        defer { lock.unlock() }
        values[name] = value
    }

    public func deleteSecret(named name: String) throws {
        lock.lock()
        defer { lock.unlock() }
        values.removeValue(forKey: name)
    }
}

public struct DictionarySecretStore: SecretStore {
    private let values: [String: String]

    public init(values: [String: String]) {
        self.values = values
    }

    public func secret(named name: String) throws -> String? {
        values[name]
    }

    public func setSecret(_ value: String, named name: String) throws {
        throw ProviderError.invalidResponse("DictionarySecretStore is read-only")
    }

    public func deleteSecret(named name: String) throws {
        throw ProviderError.invalidResponse("DictionarySecretStore is read-only")
    }
}

public struct ProviderProfileResolver {
    public let secretStore: any SecretStore

    public init(secretStore: any SecretStore) {
        self.secretStore = secretStore
    }

    public func configuration(for profile: ProviderProfile) throws -> ProviderConfiguration {
        guard ProviderEndpointURLPolicy.isAllowedRuntimeURL(profile.baseURL) else {
            throw ProviderError.invalidResponse("provider base URL contains unsupported credentials or fragment")
        }
        guard profile.timeoutSeconds.isFinite, profile.timeoutSeconds > 0 else {
            throw ProviderError.invalidResponse("provider timeout must be a finite positive number")
        }
        let apiKey: String?
        if let secretName = profile.secretName {
            guard let resolvedSecret = try secretStore.secret(named: secretName)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !resolvedSecret.isEmpty else {
                throw ProviderError.missingAPIKey
            }
            apiKey = resolvedSecret
        } else {
            apiKey = nil
        }

        return ProviderConfiguration(
            kind: profile.kind,
            baseURL: profile.baseURL,
            apiKey: apiKey,
            model: profile.model,
            timeoutSeconds: profile.timeoutSeconds,
            headers: profile.headers,
            customBodyTemplate: profile.customBodyTemplate,
            customResponsePath: profile.customResponsePath
        )
    }
}

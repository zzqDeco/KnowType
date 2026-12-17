import CryptoKit
import Foundation
import KnowTypeCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if canImport(Security)
import Security
#endif

public struct ProviderRuntimeLoadResult: Sendable {
    public var revision: UInt64
    public var fingerprint: String
    public var provider: (any LLMProvider)?
    public var isUnconfigured: Bool

    public init(
        revision: UInt64,
        fingerprint: String,
        provider: (any LLMProvider)?,
        isUnconfigured: Bool = false
    ) {
        self.revision = revision
        self.fingerprint = fingerprint
        self.provider = provider
        self.isUnconfigured = provider == nil && isUnconfigured
    }
}

final class StatCachedProviderRevisionReader: @unchecked Sendable {
    private struct FileSignature: Equatable {
        var exists: Bool
        var device: UInt64
        var inode: UInt64
        var size: Int64
        var mtimeSeconds: Int
        var mtimeNanoseconds: Int
        var ctimeSeconds: Int
        var ctimeNanoseconds: Int

        static let missing = FileSignature(
            exists: false,
            device: 0,
            inode: 0,
            size: 0,
            mtimeSeconds: 0,
            mtimeNanoseconds: 0,
            ctimeSeconds: 0,
            ctimeNanoseconds: 0
        )
    }

    private struct CombinedSignature: Equatable {
        var canonical: FileSignature
        var legacy: FileSignature
    }

    private let lock = NSLock()
    private let storeProvider: @Sendable () throws -> FileProviderProfileStore
    private var resolvedStore: FileProviderProfileStore?
    private var cachedSignature: CombinedSignature?
    private var cachedRevision: UInt64?
    private var fullLoads = 0

    init(store: FileProviderProfileStore) {
        self.storeProvider = { store }
        self.resolvedStore = store
    }

    init(storeProvider: @escaping @Sendable () throws -> FileProviderProfileStore) {
        self.storeProvider = storeProvider
        self.resolvedStore = nil
    }

    var fullLoadCountForTesting: Int {
        lock.withLock { fullLoads }
    }

    func readRevision() -> UInt64? {
        guard let store = resolveStore() else {
            return nil
        }
        let preSignature = Self.combinedSignature(for: store)
        if let preSignature,
           let cached = lock.withLock({ cachedSignature == preSignature ? cachedRevision : nil }) {
            return cached
        }

        let revision = try? store.loadProfiles().revision
        let postSignature = preSignature != nil ? Self.combinedSignature(for: store) : nil
        lock.withLock {
            fullLoads += 1
            if let revision, let preSignature, postSignature == preSignature {
                cachedSignature = preSignature
                cachedRevision = revision
            } else {
                cachedSignature = nil
                cachedRevision = nil
            }
        }
        return revision
    }

    private func resolveStore() -> FileProviderProfileStore? {
        if let existing = lock.withLock({ resolvedStore }) {
            return existing
        }
        guard let store = try? storeProvider() else {
            return nil
        }
        lock.withLock {
            if resolvedStore == nil {
                resolvedStore = store
            }
        }
        return store
    }

    private static func combinedSignature(for store: FileProviderProfileStore) -> CombinedSignature? {
        guard let canonical = fileSignature(at: store.fileURL) else {
            return nil
        }
        let legacy: FileSignature
        if let legacyFileURL = store.legacyFileURL {
            guard let resolvedLegacy = fileSignature(at: legacyFileURL) else {
                return nil
            }
            legacy = resolvedLegacy
        } else {
            legacy = .missing
        }
        return CombinedSignature(canonical: canonical, legacy: legacy)
    }

    private static func fileSignature(at url: URL) -> FileSignature? {
        var metadata = stat()
        let result = url.path.withCString { cPath in
            stat(cPath, &metadata)
        }
        guard result == 0 else {
            return errno == ENOENT ? .missing : nil
        }
        #if canImport(Darwin)
        let mtimeSec = metadata.st_mtimespec.tv_sec
        let mtimeNsec = metadata.st_mtimespec.tv_nsec
        let ctimeSec = metadata.st_ctimespec.tv_sec
        let ctimeNsec = metadata.st_ctimespec.tv_nsec
        #else
        let mtimeSec = metadata.st_mtim.tv_sec
        let mtimeNsec = metadata.st_mtim.tv_nsec
        let ctimeSec = metadata.st_ctim.tv_sec
        let ctimeNsec = metadata.st_ctim.tv_nsec
        #endif
        return FileSignature(
            exists: true,
            device: UInt64(bitPattern: Int64(metadata.st_dev)),
            inode: UInt64(metadata.st_ino),
            size: Int64(metadata.st_size),
            mtimeSeconds: mtimeSec,
            mtimeNanoseconds: mtimeNsec,
            ctimeSeconds: ctimeSec,
            ctimeNanoseconds: ctimeNsec
        )
    }
}

public struct ProviderRuntimeLoader: Sendable {
    public typealias ProviderBuilder = @Sendable (ProviderConfiguration) throws -> any LLMProvider

    private let profileStore: any ProviderProfileStore
    private let secretStore: any SecretStore
    private let providerBuilder: ProviderBuilder
    private let loadDefaultsWhenEmpty: Bool

    public init(
        profileStore: any ProviderProfileStore,
        secretStore: any SecretStore,
        loadDefaultsWhenEmpty: Bool = true,
        providerBuilder: @escaping ProviderBuilder = { configuration in
            try ProviderFactory.makeProvider(configuration: configuration)
        }
    ) {
        self.profileStore = profileStore
        self.secretStore = secretStore
        self.providerBuilder = providerBuilder
        self.loadDefaultsWhenEmpty = loadDefaultsWhenEmpty
    }

    public func loadDefaultProvider() -> (any LLMProvider)? {
        loadDefaultProviderRuntime()?.provider
    }

    public func loadProviderRevision() -> UInt64? {
        try? profileStore.loadProfiles().revision
    }

    private enum LockedLoadSnapshot {
        case needsRetiredModelMigration
        case resolved(
            revision: UInt64,
            defaultProfile: ProviderProfile?,
            usingSeededDefaults: Bool,
            configurationResult: Result<ProviderConfiguration, Error>?
        )
    }

    public func loadDefaultProviderRuntime() -> ProviderRuntimeLoadResult? {
        do {
            let snapshot = try loadLockedSnapshot(allowRetiredModelMigration: false)

            guard case .resolved(
                let revision,
                let defaultProfile,
                let usingSeededDefaults,
                let configurationResult
            ) = snapshot else {
                return nil
            }

            guard let defaultProfile, let configurationResult else {
                return ProviderRuntimeLoadResult(
                    revision: revision,
                    fingerprint: Self.fingerprint(for: nil),
                    provider: nil,
                    isUnconfigured: true
                )
            }

            do {
                let configuration = try configurationResult.get()
                return ProviderRuntimeLoadResult(
                    revision: revision,
                    fingerprint: Self.fingerprint(for: configuration),
                    provider: try providerBuilder(configuration),
                    isUnconfigured: false
                )
            } catch {
                var profileForFingerprint = defaultProfile
                if usingSeededDefaults {
                    profileForFingerprint.id = "seeded-default"
                }
                return ProviderRuntimeLoadResult(
                    revision: revision,
                    fingerprint: Self.fingerprint(for: profileForFingerprint),
                    provider: nil,
                    isUnconfigured: Self.isMissingCredentialError(error)
                )
            }
        } catch {
            return nil
        }
    }

    private func loadLockedSnapshot(allowRetiredModelMigration: Bool) throws -> LockedLoadSnapshot {
        try profileStore.withSharedLock { profilesFile in
            let migratedProfiles = ProviderProfileTemplates.migratingRetiredModels(
                in: profilesFile.profiles
            )
            if allowRetiredModelMigration && migratedProfiles != profilesFile.profiles {
                return .needsRetiredModelMigration
            }

            let usingSeededDefaults = profilesFile.isUninitializedEmpty && loadDefaultsWhenEmpty
            let profiles = usingSeededDefaults
                ? ProviderProfileTemplates.defaultProfiles()
                : migratedProfiles
            guard let defaultProfile = profiles.first(where: \.isDefault) else {
                return .resolved(
                    revision: profilesFile.revision,
                    defaultProfile: nil,
                    usingSeededDefaults: usingSeededDefaults,
                    configurationResult: nil
                )
            }

            let configurationResult = Result {
                try ProviderProfileResolver(secretStore: secretStore)
                    .configuration(for: defaultProfile)
            }
            return .resolved(
                revision: profilesFile.revision,
                defaultProfile: defaultProfile,
                usingSeededDefaults: usingSeededDefaults,
                configurationResult: configurationResult
            )
        }
    }

    public static func loadDefaultProvider(createProfileDirectory: Bool = true) -> (any LLMProvider)? {
        loadDefaultProviderRuntime(createProfileDirectory: createProfileDirectory)?.provider
    }

    public static func loadDefaultProviderRuntime(
        createProfileDirectory: Bool = true
    ) -> ProviderRuntimeLoadResult? {
        do {
            let profileStore = try FileProviderProfileStore.defaultStore(createDirectory: createProfileDirectory)
            return defaultLoader(profileStore: profileStore).loadDefaultProviderRuntime()
        } catch {
            return nil
        }
    }

    public static func loadDefaultProviderRevision(createProfileDirectory: Bool = true) -> UInt64? {
        do {
            let profileStore = try FileProviderProfileStore.defaultStore(createDirectory: createProfileDirectory)
            return defaultLoader(profileStore: profileStore).loadProviderRevision()
        } catch {
            return nil
        }
    }

    public static func makeDefaultRevisionLoader(
        createProfileDirectory: Bool = false
    ) -> @Sendable () -> UInt64? {
        let reader = StatCachedProviderRevisionReader {
            try FileProviderProfileStore.defaultStore(createDirectory: createProfileDirectory)
        }
        return { reader.readRevision() }
    }

    public static func makeStatCachedRevisionLoader(
        for store: FileProviderProfileStore
    ) -> @Sendable () -> UInt64? {
        let reader = StatCachedProviderRevisionReader(store: store)
        return { reader.readRevision() }
    }

    private static func defaultLoader(profileStore: any ProviderProfileStore) -> ProviderRuntimeLoader {
        #if canImport(Security)
        return ProviderRuntimeLoader(
            profileStore: profileStore,
            secretStore: KeychainSecretStore()
        )
        #else
        return ProviderRuntimeLoader(
            profileStore: profileStore,
            secretStore: DictionarySecretStore(values: [:])
        )
        #endif
    }

    private static func isMissingCredentialError(_ error: Error) -> Bool {
        if case ProviderError.missingAPIKey = error {
            return true
        }
        #if canImport(Security)
        if case KeychainError.osStatus(let status) = error, status == errSecItemNotFound {
            return true
        }
        #endif
        return false
    }

    private static func fingerprint(for configuration: ProviderConfiguration?) -> String {
        guard let configuration else {
            return fingerprint(data: Data("provider:none".utf8))
        }
        guard let data = try? JSONEncoder.sorted.encode(configuration) else {
            return fingerprint(data: Data("provider:configuration-encode-error".utf8))
        }
        return fingerprint(data: data)
    }

    private static func fingerprint(for profile: ProviderProfile) -> String {
        let data = (try? JSONEncoder.sorted.encode(profile)) ?? Data("provider:invalid".utf8)
        return fingerprint(data: data)
    }

    private static func fingerprint(data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

private extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Infinity",
            negativeInfinity: "-Infinity",
            nan: "NaN"
        )
        return encoder
    }
}

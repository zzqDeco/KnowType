import CryptoKit
import Darwin
import Foundation
import KnowTypeAI
import KnowTypeCore

final class LexicalProfileRuntime: @unchecked Sendable {
    private static let summaryReadyObserverRegistry = AcceptedSummaryRefreshObserverRegistry()

    private struct UserDBFileStamp: Equatable, Sendable {
        var device: dev_t
        var inode: UInt64
        var size: Int64
        var mtimeSeconds: Int
        var mtimeNanoseconds: Int

        static func read(at url: URL) -> UserDBFileStamp? {
            var metadata = stat()
            guard url.path.withCString({ stat($0, &metadata) }) == 0 else {
                return nil
            }
            return UserDBFileStamp(
                device: metadata.st_dev,
                inode: metadata.st_ino,
                size: metadata.st_size,
                mtimeSeconds: metadata.st_mtimespec.tv_sec,
                mtimeNanoseconds: metadata.st_mtimespec.tv_nsec
            )
        }
    }

    private struct CachedUserDBParse: Sendable {
        var schemaID: String
        var fileURL: URL
        var fileStamp: UserDBFileStamp?
        var modifiedAt: Date?
        var terms: [LexicalContextTerm]
    }

    private let store: LexicalProfileStore
    private let rimeMaintenanceService: (any RimeUserDBTextSnapshotProviding)?
    private let acceptedLearningProvider: (any AIAcceptedLearningSnapshotProviding)?
    private let acceptedLearningProviderID: ObjectIdentifier?
    private let diagnosticSink: any AIRecommendationDiagnosticSink
    private let builder = LexicalContextBuilder()
    private let refreshGate: LexicalProfileRefreshGate
    private let stateLock = NSLock()
    private var refreshTask: Task<Void, Never>?
    private var backgroundReloadTask: Task<Void, Never>?
    private var backgroundReloadToken: UInt64 = 0
    private var latestRefreshContext: LexicalProfileRefreshContext?
    private var latestRefreshReason: String?
    private var pendingRefreshGeneration: Int?
    private var isDebouncePending = false
    private var cachedUserDBParse: CachedUserDBParse?

    init(
        store: LexicalProfileStore,
        rimeMaintenanceService: (any RimeUserDBTextSnapshotProviding)?,
        acceptedLearningProvider: (any AIAcceptedLearningSnapshotProviding)? = nil,
        diagnosticSink: any AIRecommendationDiagnosticSink,
        refreshGate: LexicalProfileRefreshGate
    ) {
        self.store = store
        self.rimeMaintenanceService = rimeMaintenanceService
        self.acceptedLearningProvider = acceptedLearningProvider
        let observer = acceptedLearningProvider as? (any AIAcceptedLearningSummaryObserving & AnyObject)
        self.acceptedLearningProviderID = observer.map(ObjectIdentifier.init)
        self.diagnosticSink = diagnosticSink
        self.refreshGate = refreshGate
        if let observer {
            Self.summaryReadyObserverRegistry.ensureObserver(provider: observer)
        }
        diagnosticSink.record(
            AIRecommendationDiagnosticEvent(
                stage: .lexicalProfileLoad,
                reason: "deferred"
            )
        )
    }

    deinit {
        stateLock.lock()
        refreshTask?.cancel()
        refreshTask = nil
        backgroundReloadTask?.cancel()
        backgroundReloadTask = nil
        backgroundReloadToken &+= 1
        latestRefreshContext = nil
        latestRefreshReason = nil
        pendingRefreshGeneration = nil
        isDebouncePending = false
        stateLock.unlock()
        Self.summaryReadyObserverRegistry.unregister(
            runtime: self,
            providerID: acceptedLearningProviderID
        )
    }

    func currentProfile() -> PersistentLexicalProfile? {
        store.currentProfile()
    }

    func lexicalContextSnapshot(
        schemaID: String,
        recentCommits: [String],
        selectionHistory: [String]
    ) -> LexicalContextSnapshot? {
        let acceptedSummary = acceptedLearningProvider?.snapshot(schemaID: schemaID)
        let persisted = store.currentProfile()
        let persistedLexicalContext = persisted?.schemaID == schemaID ? persisted?.lexicalContext : nil
        let persistedStillHasAcceptedAI = acceptedSummary == nil && Self.containsAcceptedAI(persistedLexicalContext)
        if persistedStillHasAcceptedAI {
            // Never block the main thread with synchronous disk reload; refresh in the background
            // while stripping accepted-AI entries from the in-memory view immediately.
            scheduleBackgroundStoreReload()
        }
        let persistentTerms = (persistedLexicalContext?.terms ?? []).filter { $0.source != "accepted-ai" }
        let persistentRecentCommits = persistedStillHasAcceptedAI ? [] : (persistedLexicalContext?.recentCommits ?? [])
        let persistentSourceSummary = (persistedLexicalContext?.sourceSummary ?? []).filter { !$0.hasPrefix("accepted-ai") }
        return builder.snapshot(
            recentCommits: recentCommits,
            selectionHistory: selectionHistory,
            acceptedAITerms: acceptedSummary?.termProfile ?? [],
            acceptedAIRecentCommits: acceptedSummary?.recentAcceptedCommits ?? [],
            acceptedAISourceSummary: acceptedSummary?.sourceSummary ?? [],
            persistentTerms: persistentTerms,
            persistentRecentCommits: persistentRecentCommits,
            persistentSourceSummary: persistentSourceSummary
        )
    }

    func cancelRefresh() {
        stateLock.lock()
        refreshTask?.cancel()
        refreshTask = nil
        backgroundReloadTask?.cancel()
        backgroundReloadTask = nil
        backgroundReloadToken &+= 1
        latestRefreshContext = nil
        latestRefreshReason = nil
        pendingRefreshGeneration = nil
        isDebouncePending = false
        stateLock.unlock()
        Self.summaryReadyObserverRegistry.unregister(
            runtime: self,
            providerID: acceptedLearningProviderID
        )
    }

    func scheduleRefresh(
        reason: String,
        schemaID: String,
        recentCommits: [String],
        selectionHistory: [String]
    ) {
        let context = LexicalProfileRefreshContext(
            schemaID: schemaID,
            recentCommits: recentCommits,
            selectionHistory: selectionHistory
        )

        if let observer = acceptedLearningProvider as? (any AIAcceptedLearningSummaryObserving & AnyObject) {
            Self.summaryReadyObserverRegistry.markCurrent(self, provider: observer)
        }
        stateLock.lock()
        scheduleRefreshLocked(
            reason: reason,
            context: context
        )
        stateLock.unlock()
    }

    private func scheduleBackgroundStoreReload() {
        let store = store
        stateLock.lock()
        if backgroundReloadTask != nil {
            stateLock.unlock()
            return
        }
        backgroundReloadToken &+= 1
        let token = backgroundReloadToken
        backgroundReloadTask = Task.detached(priority: .utility) { [weak self] in
            _ = store.reloadFromDisk()
            self?.clearBackgroundReloadTask(token: token)
        }
        stateLock.unlock()
    }

    private func clearBackgroundReloadTask(token: UInt64) {
        stateLock.lock()
        if backgroundReloadToken == token {
            backgroundReloadTask = nil
        }
        stateLock.unlock()
    }

    private func claimPendingRefreshState(
        expectedGeneration: Int,
        fallbackReason: String
    ) -> (context: LexicalProfileRefreshContext, reason: String, generation: Int, cachedParse: CachedUserDBParse?)? {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard pendingRefreshGeneration == expectedGeneration,
              let latestContext = latestRefreshContext else {
            return nil
        }
        isDebouncePending = false
        return (latestContext, latestRefreshReason ?? fallbackReason, expectedGeneration, cachedUserDBParse)
    }

    private func storeCachedUserDBParse(_ parse: CachedUserDBParse, expectedGeneration: Int) {
        guard !Task.isCancelled, refreshGate.isCurrent(expectedGeneration) else {
            return
        }
        stateLock.lock()
        defer { stateLock.unlock() }
        guard !Task.isCancelled, refreshGate.isCurrent(expectedGeneration) else {
            return
        }
        cachedUserDBParse = parse
    }

    private func scheduleRefreshLocked(
        reason: String,
        context: LexicalProfileRefreshContext
    ) {
        guard let rimeMaintenanceService else {
            latestRefreshContext = nil
            latestRefreshReason = nil
            pendingRefreshGeneration = nil
            isDebouncePending = false
            return
        }

        // Coalesce back-to-back calls (e.g. selection + commit from one commit action)
        // into the single pending debounce window instead of cancelling and respawning tasks.
        latestRefreshContext = context
        latestRefreshReason = reason
        if isDebouncePending,
           let existingGeneration = pendingRefreshGeneration,
           refreshGate.isCurrent(existingGeneration) {
            return
        }

        let generation = refreshGate.next()
        pendingRefreshGeneration = generation
        isDebouncePending = true
        refreshTask?.cancel()

        let store = store
        let diagnosticSink = diagnosticSink
        let builder = builder
        let parser = RimeUserDBTextParser(maxTerms: 64)
        let refreshGate = refreshGate
        let acceptedLearningProvider = acceptedLearningProvider

        let task = Task.detached(priority: .utility) { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 500_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else {
                return
            }

            guard let claimed = self.claimPendingRefreshState(
                expectedGeneration: generation,
                fallbackReason: reason
            ) else {
                return
            }
            let activeContext = claimed.context
            let activeReason = claimed.reason
            let activeGeneration = claimed.generation
            let cachedParse = claimed.cachedParse

            do {
                let terms: [LexicalContextTerm]
                let snapshotURL: URL
                let snapshotModifiedAt: Date?

                let location: RimeUserDBSnapshotLocation
                if let locator = rimeMaintenanceService as? any RimeUserDBTextSnapshotLocating {
                    location = await locator.locateUserDBTextSnapshot(schemaID: activeContext.schemaID)
                    guard !Task.isCancelled else {
                        return
                    }
                } else {
                    location = .unsupported
                }
                let cacheMatchesLocatedURL: Bool
                let preReadURL: URL?
                switch location {
                case .found(let locatedURL):
                    cacheMatchesLocatedURL = cachedParse?.fileURL.standardizedFileURL == locatedURL.standardizedFileURL
                    preReadURL = locatedURL
                case .notFound:
                    cacheMatchesLocatedURL = false
                    preReadURL = nil
                case .unsupported:
                    cacheMatchesLocatedURL = true
                    preReadURL = cachedParse?.schemaID == activeContext.schemaID ? cachedParse?.fileURL : nil
                }

                let shouldSkipCacheForSync: Bool
                if let syncScheduler = rimeMaintenanceService as? any RimeUserDBTextSnapshotSyncScheduling {
                    shouldSkipCacheForSync = await syncScheduler.shouldSyncUserDBTextSnapshot(
                        schemaID: activeContext.schemaID,
                        locatedURL: preReadURL
                    )
                    guard !Task.isCancelled else {
                        return
                    }
                } else {
                    shouldSkipCacheForSync = false
                }

                if !shouldSkipCacheForSync,
                   cacheMatchesLocatedURL,
                   let cached = cachedParse,
                   cached.schemaID == activeContext.schemaID,
                   let cachedStamp = cached.fileStamp,
                   UserDBFileStamp.read(at: cached.fileURL) == cachedStamp {
                    terms = cached.terms
                    snapshotURL = cached.fileURL
                    snapshotModifiedAt = cached.modifiedAt
                } else {
                    let preReadStamp = preReadURL.flatMap(UserDBFileStamp.read(at:))
                    diagnosticSink.record(
                        AIRecommendationDiagnosticEvent(
                            stage: .rimeUserDBSnapshotLoadStart,
                            candidateCount: activeContext.recentCommits.count + activeContext.selectionHistory.count,
                            reason: activeReason
                        )
                    )
                    let snapshot = try await rimeMaintenanceService.userDBTextSnapshot(schemaID: activeContext.schemaID)
                    guard !Task.isCancelled else {
                        return
                    }
                    diagnosticSink.record(
                        AIRecommendationDiagnosticEvent(
                            stage: .rimeUserDBSnapshotLoadEnd,
                            reason: "path_hash=\(Self.pathHash(snapshot.fileURL.path))"
                        )
                    )
                    let postReadStamp = UserDBFileStamp.read(at: snapshot.fileURL)
                    terms = parser.parse(snapshot)
                    diagnosticSink.record(
                        AIRecommendationDiagnosticEvent(
                            stage: .rimeUserDBParse,
                            candidateCount: terms.count,
                            reason: "schema=\(snapshot.schemaID)"
                        )
                    )
                    let postParseStamp = UserDBFileStamp.read(at: snapshot.fileURL)
                    snapshotURL = snapshot.fileURL
                    snapshotModifiedAt = snapshot.modifiedAt
                    let verifiedStamp: UserDBFileStamp?
                    if shouldSkipCacheForSync {
                        verifiedStamp = (postReadStamp != nil && postReadStamp == postParseStamp)
                            ? postParseStamp
                            : nil
                    } else if let preReadURL,
                       preReadURL.standardizedFileURL == snapshotURL.standardizedFileURL {
                        verifiedStamp = (preReadStamp != nil
                            && preReadStamp == postReadStamp
                            && postReadStamp == postParseStamp)
                            ? postParseStamp
                            : nil
                    } else if case .unsupported = location {
                        verifiedStamp = (postReadStamp != nil && postReadStamp == postParseStamp)
                            ? postParseStamp
                            : nil
                    } else {
                        verifiedStamp = nil
                    }
                    self.storeCachedUserDBParse(
                        CachedUserDBParse(
                            schemaID: activeContext.schemaID,
                            fileURL: snapshotURL,
                            fileStamp: verifiedStamp,
                            modifiedAt: snapshotModifiedAt,
                            terms: terms
                        ),
                        expectedGeneration: activeGeneration
                    )
                }

                let acceptedSummary = acceptedLearningProvider?.snapshot(schemaID: activeContext.schemaID)
                guard let lexical = builder.snapshot(
                    recentCommits: activeContext.recentCommits,
                    selectionHistory: activeContext.selectionHistory,
                    acceptedAITerms: acceptedSummary?.termProfile ?? [],
                    acceptedAIRecentCommits: acceptedSummary?.recentAcceptedCommits ?? [],
                    acceptedAISourceSummary: acceptedSummary?.sourceSummary ?? [],
                    persistentTerms: terms,
                    persistentSourceSummary: [
                        "rime-userdb-snapshot: \(Self.pathHash(snapshotURL.path))"
                    ]
                ) else {
                    diagnosticSink.record(
                        AIRecommendationDiagnosticEvent(
                            stage: .lexicalProfileFallback,
                            candidateCount: 0,
                            reason: "empty_after_parse"
                        )
                    )
                    return
                }
                guard !Task.isCancelled else {
                    return
                }
                guard let _ = try store.saveIfCurrent(
                    snapshot: lexical,
                    schemaID: activeContext.schemaID,
                    rimeSnapshotURL: snapshotURL,
                    rimeSnapshotModifiedAt: snapshotModifiedAt,
                    shouldCommit: {
                        !Task.isCancelled && refreshGate.isCurrent(activeGeneration)
                    }
                ) else {
                    return
                }
                diagnosticSink.record(
                    AIRecommendationDiagnosticEvent(
                        stage: .lexicalProfileUpdated,
                        candidateCount: lexical.terms.count,
                        reason: "generation=\(activeGeneration)"
                    )
                )
            } catch {
                diagnosticSink.record(
                    AIRecommendationDiagnosticEvent(
                        stage: .lexicalProfileFallback,
                        reason: String(describing: type(of: error))
                    )
                )
            }
        }
        refreshTask = task
    }

    fileprivate func handleAcceptedSummaryReady(_ event: AIAcceptedLearningSummaryReadyEvent) {
        stateLock.lock()
        guard let context = latestRefreshContext,
              context.schemaID == event.schemaID else {
            stateLock.unlock()
            return
        }
        scheduleRefreshLocked(
            reason: "accepted-ai-summary",
            context: context
        )
        stateLock.unlock()
    }

    private static func pathHash(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8))
            .prefix(6)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func containsAcceptedAI(_ context: LexicalContextSnapshot?) -> Bool {
        guard let context else {
            return false
        }
        return context.terms.contains { $0.source == "accepted-ai" }
            || context.sourceSummary.contains { $0.hasPrefix("accepted-ai") }
    }
}

private final class AcceptedSummaryRefreshObserverRegistry: @unchecked Sendable {
    private struct Registration {
        weak var provider: (any AIAcceptedLearningSummaryObserving & AnyObject)?
        var observerID: UUID
        weak var currentRuntime: LexicalProfileRuntime?
    }

    private let lock = NSLock()
    private var registrations: [ObjectIdentifier: Registration] = [:]

    func ensureObserver(provider: any AIAcceptedLearningSummaryObserving & AnyObject) {
        let providerID = ObjectIdentifier(provider)
        lock.lock()
        pruneDeallocatedProvidersLocked()
        if let existing = registrations[providerID], existing.provider === provider {
            lock.unlock()
            return
        }
        lock.unlock()

        let observerID = provider.addSummaryReadyObserver { [weak self] event in
            self?.handle(event, providerID: providerID)
        }

        var duplicateObserverToRemove: UUID?
        lock.lock()
        pruneDeallocatedProvidersLocked()
        if let existing = registrations[providerID], existing.provider === provider {
            duplicateObserverToRemove = observerID
        } else {
            registrations[providerID] = Registration(
                provider: provider,
                observerID: observerID,
                currentRuntime: nil
            )
        }
        lock.unlock()

        if let duplicateObserverToRemove {
            provider.removeSummaryReadyObserver(duplicateObserverToRemove)
        }
    }

    func markCurrent(
        _ runtime: LexicalProfileRuntime,
        provider: any AIAcceptedLearningSummaryObserving & AnyObject
    ) {
        ensureObserver(provider: provider)
        let providerID = ObjectIdentifier(provider)
        lock.lock()
        if var registration = registrations[providerID], registration.provider === provider {
            registration.currentRuntime = runtime
            registrations[providerID] = registration
        }
        lock.unlock()
    }

    func unregister(runtime: LexicalProfileRuntime, providerID: ObjectIdentifier?) {
        lock.lock()
        pruneDeallocatedProvidersLocked()
        if let providerID,
           var registration = registrations[providerID],
           registration.currentRuntime === runtime {
            registration.currentRuntime = nil
            registrations[providerID] = registration
        } else if providerID == nil {
            for (key, var registration) in registrations where registration.currentRuntime === runtime {
                registration.currentRuntime = nil
                registrations[key] = registration
            }
        }
        lock.unlock()
    }

    private func handle(
        _ event: AIAcceptedLearningSummaryReadyEvent,
        providerID: ObjectIdentifier
    ) {
        lock.lock()
        pruneDeallocatedProvidersLocked()
        let runtime = registrations[providerID]?.currentRuntime
        lock.unlock()
        runtime?.handleAcceptedSummaryReady(event)
    }

    private func pruneDeallocatedProvidersLocked() {
        registrations = registrations.filter { $0.value.provider != nil }
    }
}

private struct LexicalProfileRefreshContext: Equatable, Sendable {
    var schemaID: String
    var recentCommits: [String]
    var selectionHistory: [String]
}

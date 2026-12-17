import Foundation
import KnowTypeCore
import KnowTypeProviders

public actor AIContextMemoryRuntime: AIContextEventRecording {
    private static let defaultMinimumInterval: TimeInterval = 6 * 60 * 60
    private static let defaultMaximumPendingAge: TimeInterval = 24 * 60 * 60
    private static let defaultDigestBudgetWindow: TimeInterval = 24 * 60 * 60
    private static let maximumScheduleInterval: TimeInterval = 24 * 60 * 60
    private static let maximumBudgetWindow: TimeInterval = 7 * 24 * 60 * 60
    private static let localFailureCooldownInterval: TimeInterval = 60
    private static let backwardClockSkewTolerance: TimeInterval = 60

    private struct GateWaitKey: Equatable {
        var identity: String
        var generation: UInt64
    }

    private enum DigestDeferralReason: String {
        case maximumPendingAge = "pending_age"
        case minimumInterval = "minimum_interval"
        case rollingBudget = "rolling_budget"
        case providerCooldown = "provider_cooldown"
    }

    private struct DigestEligibility {
        var isEligible: Bool
        var deadline: Date?
        var reason: DigestDeferralReason?
    }

    private let provider: (any LLMProvider)?
    private let providerRegistry: ProviderRuntimeRegistry?
    private let eventStore: TypingEventStore
    private let environmentStore: EnvironmentDocumentStore
    private let batchSize: Int
    private let minimumInterval: TimeInterval
    private let maximumPendingAge: TimeInterval
    private let digestBudgetWindow: TimeInterval
    private let maximumDigestsPerWindow: Int
    private let diagnosticSink: @Sendable ([InputDebugDiagnostics.Field]) -> Void
    private let requestGate: ProviderRequestGate
    private let nowProvider: @Sendable () -> Date
    private let hardTimeoutNanoseconds: UInt64

    private var providerIdentity: String
    private var lastDigestAt: Date?
    private var successfulDigestTimestamps: [Date] = []
    private var scheduleStateLoaded = false
    private var lastDigestFailureAt: Date?
    private var deferredDiagnosticKey: String?
    private var digestInFlight = false
    private var digestRerunRequested = false
    private var digestRerunScheduled = false
    private var providerGeneration: UInt64?
    private var providerLeaseHasProvider = false
    private var invalidatedProviderGeneration: UInt64?
    private var deadlineTask: Task<Void, Never>?
    private var deadlineToken: UInt64 = 0
    private var scheduledDeadlineAt: Date?
    private var gateWaitKey: GateWaitKey?

    public init(
        provider: (any LLMProvider)?,
        eventStore: TypingEventStore = TypingEventStore(),
        environmentStore: EnvironmentDocumentStore = EnvironmentDocumentStore(),
        batchSize: Int = 50,
        minimumInterval: TimeInterval = 6 * 60 * 60,
        maximumPendingAge: TimeInterval = 24 * 60 * 60,
        digestBudgetWindow: TimeInterval = 24 * 60 * 60,
        maximumDigestsPerWindow: Int = 4,
        requestGate: ProviderRequestGate = .shared,
        nowProvider: @escaping @Sendable () -> Date = Date.init,
        providerIdentity: String? = nil
    ) {
        self.init(
            provider: provider, providerRegistry: nil, eventStore: eventStore, environmentStore: environmentStore,
            batchSize: batchSize, minimumInterval: minimumInterval, maximumPendingAge: maximumPendingAge,
            digestBudgetWindow: digestBudgetWindow, maximumDigestsPerWindow: maximumDigestsPerWindow,
            requestGate: requestGate, nowProvider: nowProvider, providerIdentity: providerIdentity
        )
    }

    public init(
        providerRegistry: ProviderRuntimeRegistry,
        eventStore: TypingEventStore = TypingEventStore(),
        environmentStore: EnvironmentDocumentStore = EnvironmentDocumentStore(),
        batchSize: Int = 50,
        minimumInterval: TimeInterval = 6 * 60 * 60,
        maximumPendingAge: TimeInterval = 24 * 60 * 60,
        digestBudgetWindow: TimeInterval = 24 * 60 * 60,
        maximumDigestsPerWindow: Int = 4,
        nowProvider: @escaping @Sendable () -> Date = Date.init
    ) {
        self.init(
            provider: nil, providerRegistry: providerRegistry, eventStore: eventStore, environmentStore: environmentStore,
            batchSize: batchSize, minimumInterval: minimumInterval, maximumPendingAge: maximumPendingAge,
            digestBudgetWindow: digestBudgetWindow, maximumDigestsPerWindow: maximumDigestsPerWindow,
            requestGate: providerRegistry.requestGate, nowProvider: nowProvider, providerIdentity: nil
        )
    }

    init(
        provider: (any LLMProvider)? = nil,
        providerRegistry: ProviderRuntimeRegistry? = nil,
        eventStore: TypingEventStore,
        environmentStore: EnvironmentDocumentStore,
        batchSize: Int,
        minimumInterval: TimeInterval,
        maximumPendingAge: TimeInterval = 24 * 60 * 60,
        digestBudgetWindow: TimeInterval = 24 * 60 * 60,
        maximumDigestsPerWindow: Int = 4,
        hardTimeoutMilliseconds: Int = AIRecommendationRuntime.Defaults.hardTimeoutMilliseconds,
        diagnosticSink: @escaping @Sendable ([InputDebugDiagnostics.Field]) -> Void = {
            InputDebugDiagnostics.emit(category: .ai, fields: $0)
        },
        requestGate: ProviderRequestGate = .shared,
        nowProvider: @escaping @Sendable () -> Date = Date.init,
        providerIdentity: String? = nil
    ) {
        self.provider = provider
        self.providerRegistry = providerRegistry
        self.eventStore = eventStore
        self.environmentStore = environmentStore
        self.batchSize = max(1, batchSize)
        self.minimumInterval = Self.boundedInterval(minimumInterval, defaultValue: Self.defaultMinimumInterval, maximum: Self.maximumScheduleInterval)
        self.maximumPendingAge = Self.boundedInterval(maximumPendingAge, defaultValue: Self.defaultMaximumPendingAge, maximum: Self.maximumBudgetWindow)
        self.digestBudgetWindow = Self.boundedInterval(digestBudgetWindow, defaultValue: Self.defaultDigestBudgetWindow, maximum: Self.maximumBudgetWindow)
        self.maximumDigestsPerWindow = min(max(1, maximumDigestsPerWindow), 64)
        self.requestGate = providerRegistry?.requestGate ?? requestGate
        self.nowProvider = nowProvider
        self.hardTimeoutNanoseconds = min(UInt64(max(1, hardTimeoutMilliseconds)), UInt64.max / 1_000_000) * 1_000_000
        self.providerIdentity = providerIdentity ?? provider?.providerName ?? "context-digest"
        self.diagnosticSink = diagnosticSink
    }

    deinit {
        deadlineTask?.cancel()
    }

    func scheduledDeadlineForTesting() -> Date? {
        scheduledDeadlineAt
    }

    public func record(_ event: AITypingEvent) async {
        if digestInFlight { digestRerunRequested = true }

        let sanitizedEvent = sanitized(event)
        var lease: ProviderRuntimeLease?
        if let providerRegistry {
            let loaded = await providerRegistry.leaseForEligibleDispatch()
            guard loaded.provider != nil else { return }
            if applyProviderLease(loaded) { lease = loaded }
        }
        if digestInFlight { digestRerunRequested = true }

        do {
            let result = try eventStore.appendBounded(sanitizedEvent)
            emitAppendDiagnostics(result)
            await processIfNeeded(now: nowProvider(), dispatchLease: lease)
        } catch {
            return
        }
    }

    public func processIfNeeded(now: Date = Date()) async {
        await processIfNeeded(now: now, dispatchLease: nil)
    }

    private func processIfNeeded(now: Date, dispatchLease: ProviderRuntimeLease?) async {
        guard provider != nil || providerRegistry != nil else { return }
        if digestInFlight {
            digestRerunRequested = true
            return
        }
        guard !digestRerunScheduled else { return }

        digestInFlight = true
        defer {
            digestInFlight = false
            if digestRerunRequested {
                digestRerunRequested = false
                if gateWaitKey == nil || deadlineTask == nil {
                    scheduleCoalescedRerun()
                }
            }
        }

        var dispatchLease = dispatchLease
        if gateWaitKey != nil {
            if let providerRegistry {
                let loaded = if let dispatchLease { dispatchLease } else {
                    await providerRegistry.leaseForEligibleDispatch()
                }
                dispatchLease = applyProviderLease(loaded) ? loaded : nil
            }
            if gateWaitKey != nil {
                if let inventory = try? eventStore.inventory(), inventory.eventCount > 0, !inventory.isProtectedOnly {
                    let remaining = max(0, scheduledDeadlineAt?.timeIntervalSince(now) ?? digestCooldownRemaining(at: now) ?? 0)
                    emitDeferredDiagnostic(inventory: inventory, cooldownRemaining: remaining, reason: .providerCooldown)
                }
                return
            }
        }

        loadScheduleStateIfNeeded(now: now)

        let inventory: TypingEventInventory
        do { inventory = try eventStore.inventory() } catch { return }
        guard inventory.eventCount > 0 else {
            cancelDeadline()
            return
        }

        if inventory.isProtectedOnly || inventory.unprotectedEventCount == 0 {
            if let snapshot = try? eventStore.pendingFullSnapshot(),
               (try? eventStore.archivePendingEvents(matching: snapshot)) != nil {
                rescheduleAfterLocalArchive(now: now)
            }
            return
        }

        let eligibility = digestEligibility(for: inventory, now: now)
        guard eligibility.isEligible else {
            if let deferredDeadline = eligibility.deadline, let reason = eligibility.reason {
                scheduleDeadline(at: deferredDeadline)
                emitDeferredDiagnostic(
                    inventory: inventory,
                    cooldownRemaining: deferredDeadline.timeIntervalSince(now),
                    reason: reason
                )
            }
            return
        }

        let lease: ProviderRuntimeLease?
        let activeProvider: (any LLMProvider)?
        if let providerRegistry {
            let loaded = if let dispatchLease { dispatchLease } else {
                await providerRegistry.leaseForEligibleDispatch()
            }
            guard let resolvedProvider = loaded.provider else { return }
            guard applyProviderLease(loaded) else {
                digestRerunRequested = true
                return
            }
            lease = loaded
            activeProvider = resolvedProvider
        } else {
            lease = nil
            activeProvider = provider
        }
        guard let activeProvider else { return }

        let requestIdentity = lease?.fingerprint ?? providerIdentity
        let requestGeneration = lease?.generation ?? (providerGeneration ?? 0)
        switch await requestGate.preflight(providerIdentity: requestIdentity, generation: requestGeneration, lane: .background) {
        case .available, .busy:
            break
        case .cooldown(let deadline, _):
            deferForGate(identity: requestIdentity, generation: requestGeneration, deadline: deadline, inventory: inventory, now: now)
            return
        case .staleGeneration:
            invalidateProviderRuntimeState(forGeneration: requestGeneration, identity: requestIdentity)
            if providerRegistry != nil {
                digestRerunRequested = true
            }
            return
        }
        guard isCurrentProviderAttempt(identity: requestIdentity, generation: requestGeneration) else {
            digestRerunRequested = true
            return
        }
        if let remaining = digestCooldownRemaining(at: now) {
            scheduleDeadline(at: now.addingTimeInterval(remaining))
            emitDeferredDiagnostic(inventory: inventory, cooldownRemaining: remaining, reason: .providerCooldown)
            return
        }

        // Step 1: Read bounded pending event batch (<= 50 events / 48 KiB).
        let snapshot: TypingEventSnapshot
        do { snapshot = try eventStore.pendingDigestSnapshot() } catch { return }
        guard !snapshot.rawData.isEmpty else { return }
        if snapshot.events.isEmpty
            || snapshot.events.allSatisfy(TypingEventStore.isProtectedOnlyEvent)
            || snapshot.requestContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if (try? eventStore.archivePendingEvents(matching: snapshot)) != nil {
                rescheduleAfterLocalArchive(now: now)
            }
            return
        }

        // Step 2: Call LLM provider on background lane and atomically update ENV.md.
        // Step 3: Archive processed events and best-effort update ENV.digest-schedule.json.
        do {
            let currentEnvironment = try environmentStore.loadSnapshot()
            let request = LLMRequest(
                task: .contextDigest,
                rawInput: snapshot.requestContent,
                locale: .mixed,
                appContext: "KnowTypeContextMemory",
                maxCandidates: 1,
                contextDocuments: ["ENV.md": currentEnvironment.content]
            )
            try ProviderRequestBudget.validate(request)

            let registry = providerRegistry
            let generated: String = try await requestGate.executeWithHardTimeout(
                providerIdentity: requestIdentity,
                generation: requestGeneration,
                lane: .background,
                timeoutNanoseconds: hardTimeoutNanoseconds
            ) {
                let response: LLMResponse = if let registry, let lease {
                    try await registry.perform(using: lease) { try await $0.complete(request) }
                } else {
                    try await activeProvider.complete(request)
                }
                guard response.candidates.count == 1,
                      let candidate = response.candidates.first?.text else {
                    throw EnvironmentDocumentError.invalidDigestCandidate
                }
                try EnvironmentDocumentStore.validateGeneratedMarkdown(candidate)
                return candidate
            }

            let persistSuccess: @Sendable () throws -> TypingEventArchiveResult = {
                try self.eventStore.commitPendingEvents(matching: snapshot) {
                    _ = try self.environmentStore.replaceGeneratedSection(with: generated)
                }
            }
            let archiveResult: TypingEventArchiveResult = if let providerRegistry, let lease {
                try await providerRegistry.commitIfCurrent(using: lease) { try persistSuccess() }
            } else {
                try persistSuccess()
            }

            if archiveResult.archived {
                recordDigestSuccess(at: nowProvider())
                emitArchiveDiagnostic(archiveResult)
            } else {
                rescheduleAfterLocalArchive(now: nowProvider())
            }
        } catch is ProviderRequestBudgetError {
            scheduleDeadline(at: now.addingTimeInterval(minimumInterval))
        } catch ProviderRuntimeRegistryError.staleGeneration, ProviderRequestGateError.staleGeneration {
            invalidateProviderRuntimeState(forGeneration: requestGeneration, identity: requestIdentity)
            if providerRegistry != nil {
                digestRerunRequested = true
            }
        } catch ProviderRequestGateError.cooldown(let deadline, _) {
            deferForGate(identity: requestIdentity, generation: requestGeneration, deadline: deadline, inventory: inventory, now: now)
        } catch ProviderRequestGateError.busy {
            deferForGate(identity: requestIdentity, generation: requestGeneration, deadline: nil, inventory: inventory, now: now)
        } catch TypingEventStoreError.pendingContentChanged {
            digestRerunRequested = true
            return
        } catch is CancellationError {
            if !isCurrentProviderAttempt(identity: requestIdentity, generation: requestGeneration) {
                digestRerunRequested = true
            }
            return
        } catch {
            await markDigestFailure(at: nowProvider(), providerIdentity: requestIdentity, generation: requestGeneration)
        }
    }

    // MARK: - Fail-Open Schedule State & Eligibility

    private func loadScheduleStateIfNeeded(now: Date) {
        guard !scheduleStateLoaded else { return }
        scheduleStateLoaded = true
        do {
            guard let state = try environmentStore.loadDigestScheduleState() else { return }
            let maxAcceptedTimestamp = now.addingTimeInterval(Self.backwardClockSkewTolerance)
            let timestampsValid = state.successfulDigestTimestamps.count <= 64
                && state.successfulDigestTimestamps.allSatisfy {
                    $0.timeIntervalSince1970.isFinite && $0 <= maxAcceptedTimestamp
                }
            let lastDigestValid = state.lastDigestAt.map {
                $0.timeIntervalSince1970.isFinite && $0 <= maxAcceptedTimestamp
            } ?? true
            guard timestampsValid && lastDigestValid else {
                resetScheduleState(reason: "invalid_or_future_timestamp")
                return
            }
            var history = state.successfulDigestTimestamps
            if history.isEmpty, let lastDigest = state.lastDigestAt { history = [lastDigest] }
            successfulDigestTimestamps = normalizedSuccessfulDigestHistory(history, relativeTo: now)
            lastDigestAt = state.lastDigestAt ?? successfulDigestTimestamps.last
        } catch {
            resetScheduleState(reason: "decode_failed:\(String(describing: type(of: error)))")
        }
    }

    private func resetScheduleState(reason: String) {
        lastDigestAt = nil
        successfulDigestTimestamps = []
        try? environmentStore.clearDigestScheduleState()
        emitDiagnostic(stage: "context_schedule_reset", fields: [.init(.reason, reason)])
    }

    private func recordDigestSuccess(at completionNow: Date) {
        lastDigestAt = completionNow
        let history = Array(
            normalizedSuccessfulDigestHistory(successfulDigestTimestamps + [completionNow], relativeTo: completionNow)
                .suffix(maximumDigestsPerWindow)
        )
        successfulDigestTimestamps = history
        lastDigestFailureAt = nil
        deferredDiagnosticKey = nil

        try? environmentStore.saveDigestScheduleState(
            EnvironmentDigestScheduleState(lastDigestAt: completionNow, successfulDigestTimestamps: history)
        )
        rescheduleAfterLocalArchive(now: completionNow)
    }

    private func rescheduleAfterLocalArchive(now: Date) {
        guard let inventory = try? eventStore.inventory(), inventory.eventCount > 0 else {
            cancelDeadline()
            return
        }
        let eligibility = digestEligibility(for: inventory, now: now)
        scheduleDeadline(at: eligibility.deadline ?? now)
    }

    private func digestEligibility(for inventory: TypingEventInventory, now: Date) -> DigestEligibility {
        let recentDigests = normalizedSuccessfulDigestHistory(successfulDigestTimestamps, relativeTo: now)
        var constraints: [(deadline: Date, reason: DigestDeferralReason)] = []
        if inventory.eventCount < batchSize, let oldestEventTimestamp = inventory.oldestEventTimestamp {
            let pendingAnchor = Self.boundedPendingTimestamp(oldestEventTimestamp, noLaterThan: now) ?? now
            constraints.append((pendingAnchor.addingTimeInterval(maximumPendingAge), .maximumPendingAge))
        }
        if let lastSuccessful = recentDigests.last ?? lastDigestAt {
            constraints.append((lastSuccessful.addingTimeInterval(minimumInterval), .minimumInterval))
        }
        if recentDigests.count >= maximumDigestsPerWindow {
            let blockingIndex = recentDigests.count - maximumDigestsPerWindow
            constraints.append((recentDigests[blockingIndex].addingTimeInterval(digestBudgetWindow), .rollingBudget))
        }
        guard let deferred = constraints.filter({ $0.deadline > now }).max(by: { $0.deadline < $1.deadline }) else {
            return DigestEligibility(isEligible: true, deadline: nil, reason: nil)
        }
        return DigestEligibility(isEligible: false, deadline: deferred.deadline, reason: deferred.reason)
    }

    private func normalizedSuccessfulDigestHistory(_ timestamps: [Date], relativeTo now: Date) -> [Date] {
        let cutoff = now.addingTimeInterval(-digestBudgetWindow)
        let maxAccepted = now.addingTimeInterval(Self.backwardClockSkewTolerance)
        return timestamps.filter {
            $0.timeIntervalSince1970.isFinite && $0 > cutoff && $0 <= maxAccepted
        }.sorted()
    }

    // MARK: - Provider Generation & Cooldown Scheduling

    @discardableResult
    private func applyProviderLease(_ lease: ProviderRuntimeLease) -> Bool {
        if let invalidated = invalidatedProviderGeneration, lease.generation <= invalidated { return false }
        let leaseHasProvider = lease.provider != nil
        if let currentGeneration = providerGeneration {
            if lease.generation < currentGeneration { return false }
            if lease.generation == currentGeneration, providerLeaseHasProvider, !leaseHasProvider { return false }
        }
        let changed = providerGeneration != lease.generation
            || providerIdentity != lease.fingerprint
            || providerLeaseHasProvider != leaseHasProvider
        providerGeneration = lease.generation
        providerIdentity = lease.fingerprint
        providerLeaseHasProvider = leaseHasProvider
        if changed {
            if gateWaitKey != nil { cancelDeadline() }
            lastDigestFailureAt = nil
            deferredDiagnosticKey = nil
        }
        return true
    }

    private func isCurrentProviderAttempt(identity: String, generation: UInt64) -> Bool {
        let currentGen = providerRegistry != nil ? providerGeneration : (providerGeneration ?? 0)
        return currentGen == generation && providerIdentity == identity
    }

    private func invalidateProviderRuntimeState(forGeneration generation: UInt64, identity: String) {
        if providerRegistry != nil {
            invalidatedProviderGeneration = max(invalidatedProviderGeneration ?? generation, generation)
        }
        guard isCurrentProviderAttempt(identity: identity, generation: generation) else {
            digestRerunRequested = true
            return
        }
        if gateWaitKey != nil { cancelDeadline() }
        lastDigestFailureAt = nil
        deferredDiagnosticKey = nil
        providerGeneration = nil
        providerLeaseHasProvider = false
        providerIdentity = "context-digest"
    }

    private func deferForGate(
        identity: String,
        generation: UInt64,
        deadline: Date?,
        inventory: TypingEventInventory,
        now: Date
    ) {
        guard isCurrentProviderAttempt(identity: identity, generation: generation) else {
            digestRerunRequested = true
            return
        }
        scheduleGateAvailabilityWake(
            for: GateWaitKey(identity: identity, generation: generation),
            observedDeadline: deadline
        )
        if let deadline {
            emitDeferredDiagnostic(
                inventory: inventory,
                cooldownRemaining: deadline.timeIntervalSince(now),
                reason: .providerCooldown
            )
        }
    }

    private func markDigestFailure(at now: Date, providerIdentity: String, generation: UInt64) async {
        guard isCurrentProviderAttempt(identity: providerIdentity, generation: generation) else {
            digestRerunRequested = true
            return
        }
        lastDigestFailureAt = now
        deferredDiagnosticKey = nil
        let gateDeadline = await requestGate.cooldownDeadline(
            providerIdentity: providerIdentity,
            generation: generation,
            lane: .background
        )
        guard isCurrentProviderAttempt(identity: providerIdentity, generation: generation) else {
            digestRerunRequested = true
            return
        }
        if let gateDeadline {
            scheduleGateAvailabilityWake(
                for: GateWaitKey(identity: providerIdentity, generation: generation),
                observedDeadline: gateDeadline
            )
        } else {
            scheduleDeadline(at: now.addingTimeInterval(Self.localFailureCooldownInterval))
        }
    }

    private func digestCooldownRemaining(at now: Date) -> TimeInterval? {
        guard let lastDigestFailureAt else { return nil }
        let remaining = Self.localFailureCooldownInterval - now.timeIntervalSince(lastDigestFailureAt)
        return remaining > 0 ? remaining : nil
    }

    private func scheduleDeadline(at date: Date) {
        cancelDeadline()
        scheduledDeadlineAt = date
        let token = deadlineToken
        let delay = Self.deadlineNanoseconds(until: date, now: nowProvider())
        deadlineTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            guard !Task.isCancelled, let self else { return }
            await self.deadlineDidFire(token: token)
        }
    }

    private func deadlineDidFire(token: UInt64) async {
        guard deadlineToken == token else { return }
        clearDeadlineHandleWithoutCancelling()
        await processIfNeeded(now: nowProvider())
    }

    private func scheduleCoalescedRerun() {
        guard !digestRerunScheduled else { return }
        cancelDeadline()
        digestRerunScheduled = true
        let token = deadlineToken
        deadlineTask = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            await self.runCoalescedRerun(token: token)
        }
    }

    private func runCoalescedRerun(token: UInt64) async {
        guard digestRerunScheduled, deadlineToken == token else { return }
        clearDeadlineHandleWithoutCancelling()
        await processIfNeeded(now: nowProvider(), dispatchLease: nil)
    }

    private func scheduleGateAvailabilityWake(for key: GateWaitKey, observedDeadline: Date? = nil) {
        if gateWaitKey == key, deadlineTask != nil {
            if let observedDeadline { scheduledDeadlineAt = observedDeadline }
            return
        }
        cancelDeadline()
        gateWaitKey = key
        scheduledDeadlineAt = observedDeadline
        let token = deadlineToken
        let gate = requestGate
        deadlineTask = Task { [weak self] in
            await gate.waitForAvailability(
                providerIdentity: key.identity,
                generation: key.generation,
                lane: .background
            )
            guard !Task.isCancelled, let self else { return }
            await self.gateAvailabilityDidWake(key, token: token)
        }
    }

    private func clearDeadlineHandleWithoutCancelling() {
        gateWaitKey = nil
        digestRerunScheduled = false
        deadlineTask = nil
        scheduledDeadlineAt = nil
    }

    private func cancelDeadline() {
        deadlineToken &+= 1
        gateWaitKey = nil
        digestRerunScheduled = false
        deadlineTask?.cancel()
        deadlineTask = nil
        scheduledDeadlineAt = nil
    }

    private func gateAvailabilityDidWake(_ key: GateWaitKey, token: UInt64) async {
        guard gateWaitKey == key, deadlineToken == token else { return }
        clearDeadlineHandleWithoutCancelling()
        await processIfNeeded(now: nowProvider())
    }

    // MARK: - Diagnostics & Event Sanitization

    static func deadlineNanoseconds(until deadline: Date, now: Date) -> UInt64 {
        let interval = deadline.timeIntervalSince(now)
        guard interval.isFinite, interval > 0 else { return 0 }
        let nanoseconds = (interval * 1_000_000_000).rounded(.up)
        guard nanoseconds.isFinite, nanoseconds < Double(UInt64.max) else { return UInt64.max }
        return UInt64(max(1, nanoseconds))
    }

    private static func boundedInterval(_ interval: TimeInterval, defaultValue: TimeInterval, maximum: TimeInterval) -> TimeInterval {
        guard interval.isFinite else { return defaultValue }
        return min(max(1, interval), maximum)
    }

    private static func boundedPendingTimestamp(_ timestamp: Date?, noLaterThan now: Date) -> Date? {
        guard let timestamp, timestamp.timeIntervalSince1970.isFinite, timestamp <= now else { return nil }
        return timestamp
    }

    private func emitAppendDiagnostics(_ result: TypingEventAppendResult) {
        if result.truncatedScalarCount > 0 {
            emitDiagnostic(stage: "context_event_truncated", fields: [
                .init(.eventCount, result.inventory.eventCount),
                .init(.byteCount, result.inventory.byteCount),
                .init(.truncatedScalarCount, result.truncatedScalarCount)
            ])
        }
        if result.droppedEventCount > 0 || result.droppedByteCount > 0 {
            emitDiagnostic(stage: "context_backlog_trimmed", fields: [
                .init(.eventCount, result.inventory.eventCount),
                .init(.byteCount, result.inventory.byteCount),
                .init(.droppedCount, result.droppedEventCount)
            ])
        }
    }

    private func emitDeferredDiagnostic(inventory: TypingEventInventory, cooldownRemaining: TimeInterval, reason: DigestDeferralReason) {
        let safeRemaining: TimeInterval = if cooldownRemaining.isFinite {
            min(max(0, cooldownRemaining), Double(Int.max / 2))
        } else {
            cooldownRemaining > 0 ? Double(Int.max / 2) : 0
        }
        let deadline = nowProvider().addingTimeInterval(safeRemaining)
        let deadlineSeconds = Self.clampedSeconds(deadline.timeIntervalSince1970.rounded())
        let key = "\(reason.rawValue):\(deadlineSeconds)"
        guard deferredDiagnosticKey != key else { return }
        deferredDiagnosticKey = key
        let cooldownRemainingSeconds = Self.clampedSeconds(ceil(safeRemaining))
        emitDiagnostic(stage: "context_digest_deferred", fields: [
            .init(.eventCount, inventory.eventCount),
            .init(.byteCount, inventory.byteCount),
            .init(.probeCount, successfulDigestTimestamps.count),
            .init(.reason, reason.rawValue),
            .init(.cooldownRemainingSeconds, cooldownRemainingSeconds)
        ])
    }

    private static func clampedSeconds(_ value: Double) -> Int {
        guard value.isFinite else {
            return value > 0 ? Int.max / 2 : 0
        }
        return Int(min(max(0, value), Double(Int.max / 2)))
    }

    private func emitArchiveDiagnostic(_ result: TypingEventArchiveResult) {
        guard result.deletedFileCount > 0 else { return }
        emitDiagnostic(stage: "context_archive_pruned", fields: [
            .init(.byteCount, result.deletedByteCount),
            .init(.deletedFileCount, result.deletedFileCount)
        ])
    }

    private func emitDiagnostic(stage: String, fields: [InputDebugDiagnostics.Field]) {
        diagnosticSink([.init(.stage, stage), .init(.providerGeneration, providerGeneration ?? 0)] + fields)
    }

    private func sanitized(_ event: AITypingEvent) -> AITypingEvent {
        var event = event
        let originalRawInput = event.rawInput
        let originalCommittedText = event.committedText

        if event.commitKind == .externalDelete, originalRawInput == nil, originalCommittedText == nil,
           TextProtection.isProtectedAppBundleID(event.appBundleID) {
            event.rawInput = "protected:delete"
            event.committedText = "protected:delete"
            event.candidateSource = "protected"
            return event
        }

        let rawIsSecret = originalRawInput.map(TextProtection.containsSecretLikeContent) ?? false
        let committedIsSecret = originalCommittedText.map(TextProtection.containsSecretLikeContent) ?? false
        if rawIsSecret || committedIsSecret {
            event.rawInput = "protected:secret"
            event.committedText = "protected:secret"
            event.candidateSource = "protected"
            return event
        }

        let rawIsProtected = originalRawInput.map {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && TextProtection.requiresNoCorrection($0)
        } ?? false
        let committedIsProtected = originalCommittedText.map {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && TextProtection.requiresNoCorrection($0)
        } ?? false

        if rawIsProtected || committedIsProtected {
            let labelSource: String
            if rawIsProtected, let originalRawInput {
                labelSource = originalRawInput
            } else if committedIsProtected, let originalCommittedText {
                labelSource = originalCommittedText
            } else {
                labelSource = originalRawInput ?? originalCommittedText ?? ""
            }
            let label = protectedLabel(for: labelSource)
            event.rawInput = label
            event.committedText = label
            event.candidateSource = "protected"
        }
        return event
    }

    private func protectedLabel(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if TextProtection.containsSecretLikeContent(trimmed) { return "protected:secret" }
        let reasons = Set(TextProtection.detectProtectedRanges(in: trimmed).map(\.reason))
        if trimmed.contains("://") || reasons.contains("url") { return "protected:url" }
        if trimmed.contains("/") || reasons.contains("file_path") { return "protected:path" }
        if trimmed.contains("@") || reasons.contains("email") { return "protected:email" }
        return "protected:command"
    }
}

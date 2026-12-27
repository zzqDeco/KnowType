import Foundation
import KnowTypeCore
import KnowTypeProviders

public actor LazyDefaultAIRecommendationRuntime: AIRecommendationProviding {
    private static let sharedLegacyRequestGate = ProviderRequestGate.shared

    private let providerRegistry: ProviderRuntimeRegistry?
    private let providerLoader: (@Sendable () -> (any LLMProvider)?)?
    private let legacyRequestGate: ProviderRequestGate?
    private let diagnosticSink: any AIRecommendationDiagnosticSink
    private let providerAvailability: AIRecommendationProviderAvailabilityState
    private let debounceMilliseconds: Int
    private let environmentStore: EnvironmentDocumentStore
    private let correctionStore: CorrectionInstructionStore
    private var runtime: AIRecommendationRuntime?
    private var runtimeGeneration: UInt64?
    private var highestObservedGeneration: UInt64?
    private var highestInvalidatedGeneration: UInt64?

    public init(
        providerRegistry: ProviderRuntimeRegistry = .shared,
        diagnosticSink: any AIRecommendationDiagnosticSink = OSLogAIRecommendationDiagnosticSink(),
        providerAvailability: AIRecommendationProviderAvailabilityState = AIRecommendationProviderAvailabilityState(),
        debounceMilliseconds: Int = AIRecommendationRuntime.Defaults.debounceMilliseconds
    ) {
        self.providerRegistry = providerRegistry
        self.providerLoader = nil
        self.legacyRequestGate = nil
        self.diagnosticSink = diagnosticSink
        self.providerAvailability = providerAvailability
        self.debounceMilliseconds = debounceMilliseconds
        self.environmentStore = EnvironmentDocumentStore()
        self.correctionStore = CorrectionInstructionStore()
    }

    init(
        providerRegistry: ProviderRuntimeRegistry,
        environmentStore: EnvironmentDocumentStore,
        correctionStore: CorrectionInstructionStore,
        diagnosticSink: any AIRecommendationDiagnosticSink = OSLogAIRecommendationDiagnosticSink(),
        providerAvailability: AIRecommendationProviderAvailabilityState = AIRecommendationProviderAvailabilityState(),
        debounceMilliseconds: Int = AIRecommendationRuntime.Defaults.debounceMilliseconds
    ) {
        self.providerRegistry = providerRegistry
        self.providerLoader = nil
        self.legacyRequestGate = nil
        self.diagnosticSink = diagnosticSink
        self.providerAvailability = providerAvailability
        self.debounceMilliseconds = debounceMilliseconds
        self.environmentStore = environmentStore
        self.correctionStore = correctionStore
    }

    public init(
        providerLoader: @escaping @Sendable () -> (any LLMProvider)?,
        diagnosticSink: any AIRecommendationDiagnosticSink = OSLogAIRecommendationDiagnosticSink(),
        providerAvailability: AIRecommendationProviderAvailabilityState = AIRecommendationProviderAvailabilityState(),
        debounceMilliseconds: Int = AIRecommendationRuntime.Defaults.debounceMilliseconds
    ) {
        self.providerRegistry = nil
        self.providerLoader = providerLoader
        self.legacyRequestGate = Self.sharedLegacyRequestGate
        self.diagnosticSink = diagnosticSink
        self.providerAvailability = providerAvailability
        self.debounceMilliseconds = debounceMilliseconds
        self.environmentStore = EnvironmentDocumentStore()
        self.correctionStore = CorrectionInstructionStore()
    }

    init(
        providerLoader: @escaping @Sendable () -> (any LLMProvider)?,
        environmentStore: EnvironmentDocumentStore,
        correctionStore: CorrectionInstructionStore,
        diagnosticSink: any AIRecommendationDiagnosticSink = OSLogAIRecommendationDiagnosticSink(),
        providerAvailability: AIRecommendationProviderAvailabilityState = AIRecommendationProviderAvailabilityState(),
        debounceMilliseconds: Int = AIRecommendationRuntime.Defaults.debounceMilliseconds
    ) {
        self.providerRegistry = nil
        self.providerLoader = providerLoader
        self.legacyRequestGate = Self.sharedLegacyRequestGate
        self.diagnosticSink = diagnosticSink
        self.providerAvailability = providerAvailability
        self.debounceMilliseconds = debounceMilliseconds
        self.environmentStore = environmentStore
        self.correctionStore = correctionStore
    }

    init(
        providerLoader: @escaping @Sendable () -> (any LLMProvider)?,
        diagnosticSink: any AIRecommendationDiagnosticSink = OSLogAIRecommendationDiagnosticSink(),
        providerAvailability: AIRecommendationProviderAvailabilityState = AIRecommendationProviderAvailabilityState(),
        debounceMilliseconds: Int = AIRecommendationRuntime.Defaults.debounceMilliseconds,
        requestGate: ProviderRequestGate
    ) {
        self.providerRegistry = nil
        self.providerLoader = providerLoader
        self.legacyRequestGate = requestGate
        self.diagnosticSink = diagnosticSink
        self.providerAvailability = providerAvailability
        self.debounceMilliseconds = debounceMilliseconds
        self.environmentStore = EnvironmentDocumentStore()
        self.correctionStore = CorrectionInstructionStore()
    }

    public func recommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        AIRecommendationRuntime.noteTransportDispatched(requestID: request.requestID)
        defer {
            AIRecommendationRuntime.clearDispatchedRequest(requestID: request.requestID)
        }
        guard AIRecommendationRuntime.isEligibleForProviderDispatch(request) else {
            return await makeRuntime(provider: nil).recommendation(for: request)
        }
        if let providerRegistry {
            return await registryRecommendation(for: request, registry: providerRegistry)
        }
        return await legacyRecommendation(for: request)
    }

    private func registryRecommendation(
        for request: AIRecommendationRequest,
        registry: ProviderRuntimeRegistry
    ) async -> AIRecommendationState {
        let lease = await registry.leaseForEligibleDispatch()
        if let observed = highestObservedGeneration, lease.generation < observed {
            return .stale
        }
        if let invalidated = highestInvalidatedGeneration, lease.generation <= invalidated {
            return .stale
        }
        highestObservedGeneration = max(highestObservedGeneration ?? lease.generation, lease.generation)
        guard let provider = lease.provider else {
            if self.runtime == nil || (runtimeGeneration ?? 0) < lease.generation {
                runtime = nil
                runtimeGeneration = nil
                providerAvailability.update(.unavailable)
            }
            return await makeRuntime(provider: nil).recommendation(for: request)
        }
        providerAvailability.update(.available)
        let runtime: AIRecommendationRuntime
        if let cached = self.runtime, runtimeGeneration == lease.generation {
            runtime = cached
        } else {
            runtime = makeRuntime(
                provider: provider,
                providerIdentity: lease.fingerprint,
                providerGeneration: lease.generation,
                requestGate: registry.requestGate
            )
            self.runtime = runtime
            runtimeGeneration = lease.generation
        }
        do {
            let state = try await registry.perform(using: lease) { _ in
                await runtime.recommendation(for: request)
            }
            if case .stale = state {
                highestInvalidatedGeneration = max(highestInvalidatedGeneration ?? lease.generation, lease.generation)
                if self.runtime === runtime, runtimeGeneration == lease.generation {
                    self.runtime = nil
                    runtimeGeneration = nil
                    providerAvailability.update(.unknown)
                }
            }
            return state
        } catch ProviderRuntimeRegistryError.staleGeneration {
            highestInvalidatedGeneration = max(highestInvalidatedGeneration ?? lease.generation, lease.generation)
            if self.runtime === runtime, runtimeGeneration == lease.generation {
                self.runtime = nil
                runtimeGeneration = nil
                providerAvailability.update(.unknown)
            }
            return .stale
        } catch {
            return .idle
        }
    }

    private func legacyRecommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        if let runtime {
            return await runtime.recommendation(for: request)
        }
        let requestGate = legacyRequestGate ?? Self.sharedLegacyRequestGate
        let provider = providerLoader?()
        guard provider != nil else {
            providerAvailability.update(.unavailable)
            return await makeRuntime(provider: nil, requestGate: requestGate).recommendation(for: request)
        }
        providerAvailability.update(.available)
        let runtime = makeRuntime(provider: provider, requestGate: requestGate)
        self.runtime = runtime
        return await runtime.recommendation(for: request)
    }

    private func makeRuntime(
        provider: (any LLMProvider)?,
        providerIdentity: String? = nil,
        providerGeneration: UInt64 = 0,
        requestGate: ProviderRequestGate = .shared
    ) -> AIRecommendationRuntime {
        AIRecommendationRuntime(
            provider: provider,
            environmentStore: environmentStore,
            correctionStore: correctionStore,
            debounceMilliseconds: debounceMilliseconds,
            diagnosticSink: diagnosticSink,
            requestGate: requestGate,
            providerIdentity: providerIdentity,
            providerGeneration: providerGeneration
        )
    }
}

public actor AIRecommendationRuntime: AIRecommendationProviding {
    public enum Defaults {
        public static let debounceMilliseconds = 0
        public static let hardTimeoutMilliseconds = 10_000
        public static let cancellingDrainGraceMilliseconds = 100
    }

    private final class AttemptCompletionSignal: @unchecked Sendable {
        private struct Waiter {
            var continuation: CheckedContinuation<Void, Never>
            var timeoutTask: Task<Void, Never>?
        }

        private let lock = NSLock()
        private var completed = false
        private var waiters: [UUID: Waiter] = [:]
        private var cancelledWaiterIDs: Set<UUID> = []

        func markCompleted() {
            lock.lock()
            guard !completed else {
                lock.unlock()
                return
            }
            completed = true
            let currentWaiters = Array(waiters.values)
            waiters.removeAll()
            cancelledWaiterIDs.removeAll()
            lock.unlock()
            for waiter in currentWaiters {
                waiter.timeoutTask?.cancel()
                waiter.continuation.resume()
            }
        }

        @discardableResult
        func wait(timeoutNanoseconds: UInt64) async -> Bool {
            guard !isCompleted() else { return true }
            let waiterID = UUID()

            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    guard self.registerWaiter(id: waiterID, continuation: continuation) else {
                        continuation.resume()
                        return
                    }
                    let timeoutTask = Task { [weak self] in
                        do {
                            try await Task.sleep(nanoseconds: timeoutNanoseconds)
                        } catch {
                            return
                        }
                        guard !Task.isCancelled, let self else { return }
                        self.removeWaiter(waiterID)?.resume()
                    }
                    self.attachTimeoutTask(timeoutTask, for: waiterID)
                }
            } onCancel: {
                self.cancelWaiter(waiterID)?.resume()
            }
            return isCompleted()
        }

        func isCompleted() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return completed
        }

        private func registerWaiter(
            id: UUID,
            continuation: CheckedContinuation<Void, Never>
        ) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !completed, !cancelledWaiterIDs.contains(id) else {
                cancelledWaiterIDs.remove(id)
                return false
            }
            waiters[id] = Waiter(continuation: continuation, timeoutTask: nil)
            return true
        }

        private func attachTimeoutTask(_ task: Task<Void, Never>, for id: UUID) {
            lock.lock()
            if var waiter = waiters[id] {
                waiter.timeoutTask = task
                waiters[id] = waiter
                lock.unlock()
                return
            }
            lock.unlock()
            task.cancel()
        }

        private func cancelWaiter(_ id: UUID) -> CheckedContinuation<Void, Never>? {
            lock.lock()
            let waiter = waiters.removeValue(forKey: id)
            if waiter == nil && !completed {
                cancelledWaiterIDs.insert(id)
            }
            lock.unlock()
            waiter?.timeoutTask?.cancel()
            return waiter?.continuation
        }

        private func removeWaiter(_ id: UUID) -> CheckedContinuation<Void, Never>? {
            lock.lock()
            cancelledWaiterIDs.remove(id)
            let waiter = waiters.removeValue(forKey: id)
            lock.unlock()
            waiter?.timeoutTask?.cancel()
            return waiter?.continuation
        }
    }

    private struct CancellingTrackerKey: Hashable {
        let gateID: ObjectIdentifier
        let providerIdentity: String
    }

    private final class InFlightAttempt: @unchecked Sendable {
        private let lock = NSLock()
        let attemptID: UUID
        let payloadFingerprint: String
        let task: Task<LLMResponse, Error>
        let completionSignal: AttemptCompletionSignal
        private var waiterIDs: Set<UUID>
        private var waiterContinuations: [UUID: CheckedContinuation<LLMResponse, Error>] = [:]
        private var completedResult: Result<LLMResponse, Error>?
        private var cancelledAllWaiters = false

        init(
            attemptID: UUID,
            payloadFingerprint: String,
            task: Task<LLMResponse, Error>,
            completionSignal: AttemptCompletionSignal,
            initialWaiterID: UUID
        ) {
            self.attemptID = attemptID
            self.payloadFingerprint = payloadFingerprint
            self.task = task
            self.completionSignal = completionSignal
            self.waiterIDs = [initialWaiterID]
            Task { [weak self] in
                let result = await task.result
                self?.finish(with: result)
            }
        }

        var hasActiveWaiters: Bool {
            lock.lock()
            defer { lock.unlock() }
            return !cancelledAllWaiters && !waiterIDs.isEmpty
        }

        func addWaiter(_ waiterID: UUID) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !cancelledAllWaiters, !waiterIDs.isEmpty else { return false }
            if case .failure(let error) = completedResult,
               error is CancellationError || AIRecommendationRuntime.isCancellation(error) {
                return false
            }
            waiterIDs.insert(waiterID)
            return true
        }

        func removeWaiter(_ waiterID: UUID) {
            lock.lock()
            defer { lock.unlock() }
            waiterIDs.remove(waiterID)
            waiterContinuations.removeValue(forKey: waiterID)
        }

        func waitForResponse(waiterID: UUID) async throws -> LLMResponse {
            let response = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<LLMResponse, Error>) in
                lock.lock()
                if let completedResult {
                    lock.unlock()
                    continuation.resume(with: completedResult)
                    return
                }
                guard waiterIDs.contains(waiterID) else {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiterContinuations[waiterID] = continuation
                lock.unlock()
            }
            try Task.checkCancellation()
            return response
        }

        @discardableResult
        func cancelWaiter(
            _ waiterID: UUID,
            onLastWaiterCancelled: () -> Void = {}
        ) -> Bool {
            lock.lock()
            waiterIDs.remove(waiterID)
            let cancelledContinuation = waiterContinuations.removeValue(forKey: waiterID)
            let shouldCancel = !cancelledAllWaiters && completedResult == nil && waiterIDs.isEmpty
            if shouldCancel {
                cancelledAllWaiters = true
            }
            lock.unlock()
            if shouldCancel {
                task.cancel()
                onLastWaiterCancelled()
            }
            cancelledContinuation?.resume(throwing: CancellationError())
            return shouldCancel
        }

        private func finish(with result: Result<LLMResponse, Error>) {
            lock.lock()
            guard completedResult == nil else {
                lock.unlock()
                return
            }
            completedResult = result
            let continuations = Array(waiterContinuations.values)
            waiterContinuations.removeAll()
            lock.unlock()
            continuations.forEach { $0.resume(with: result) }
        }
    }

    private final class CancellingAttemptTracker: @unchecked Sendable {
        private let lock = NSLock()
        private var signalsByKey: [CancellingTrackerKey: [UUID: AttemptCompletionSignal]] = [:]
        private var dispatchedRequestIDs: Set<UUID> = []
        private var keyByRequestID: [UUID: CancellingTrackerKey] = [:]
        private var drainingRequestIDs: Set<UUID> = []
        private var admittedRequestIDs: Set<UUID> = []

        func track(key: CancellingTrackerKey, attemptID: UUID, signal: AttemptCompletionSignal) {
            lock.lock()
            guard !signal.isCompleted() else {
                lock.unlock()
                return
            }
            signalsByKey[key, default: [:]][attemptID] = signal
            lock.unlock()
        }

        func completeAndRemove(
            key: CancellingTrackerKey,
            attemptID: UUID,
            signal: AttemptCompletionSignal
        ) {
            lock.lock()
            signal.markCompleted()
            signalsByKey[key]?[attemptID] = nil
            if signalsByKey[key]?.isEmpty == true {
                signalsByKey[key] = nil
            }
            lock.unlock()
        }

        func remove(key: CancellingTrackerKey, attemptID: UUID) {
            lock.lock()
            signalsByKey[key]?[attemptID] = nil
            if signalsByKey[key]?.isEmpty == true {
                signalsByKey[key] = nil
            }
            lock.unlock()
        }

        func takeSnapshot(key: CancellingTrackerKey) -> [UUID: AttemptCompletionSignal] {
            lock.lock()
            defer { lock.unlock() }
            return signalsByKey[key] ?? [:]
        }

        func noteDispatched(requestID: UUID?) {
            guard let requestID else { return }
            lock.lock()
            if !admittedRequestIDs.contains(requestID) {
                dispatchedRequestIDs.insert(requestID)
            }
            lock.unlock()
        }

        func bindRequest(requestID: UUID?, key: CancellingTrackerKey) {
            guard let requestID else { return }
            lock.lock()
            if !admittedRequestIDs.contains(requestID) {
                dispatchedRequestIDs.insert(requestID)
                keyByRequestID[requestID] = key
            }
            lock.unlock()
        }

        func beginDraining(requestID: UUID?) {
            guard let requestID else { return }
            lock.lock()
            if !admittedRequestIDs.contains(requestID) {
                drainingRequestIDs.insert(requestID)
            }
            lock.unlock()
        }

        func markAdmitted(requestID: UUID?) {
            guard let requestID else { return }
            lock.lock()
            dispatchedRequestIDs.remove(requestID)
            keyByRequestID.removeValue(forKey: requestID)
            drainingRequestIDs.remove(requestID)
            admittedRequestIDs.insert(requestID)
            lock.unlock()
        }

        func clearRequest(requestID: UUID?) {
            guard let requestID else { return }
            lock.lock()
            dispatchedRequestIDs.remove(requestID)
            keyByRequestID.removeValue(forKey: requestID)
            drainingRequestIDs.remove(requestID)
            admittedRequestIDs.remove(requestID)
            lock.unlock()
        }

        func isWaitingForGateDrainage(requestID: UUID) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if admittedRequestIDs.contains(requestID) {
                return false
            }
            if drainingRequestIDs.contains(requestID) {
                return true
            }
            if let key = keyByRequestID[requestID] {
                return signalsByKey[key]?.values.contains { !$0.isCompleted() } ?? false
            }
            if dispatchedRequestIDs.contains(requestID) {
                return signalsByKey.values.contains { attempts in
                    attempts.values.contains { !$0.isCompleted() }
                }
            }
            return false
        }
    }

    private static let cancellingAttemptTracker = CancellingAttemptTracker()

    public static func noteTransportDispatched(requestID: UUID?) {
        cancellingAttemptTracker.noteDispatched(requestID: requestID)
    }

    public static func clearDispatchedRequest(requestID: UUID?) {
        cancellingAttemptTracker.clearRequest(requestID: requestID)
    }

    public static func isWaitingForGateDrainage(requestID: UUID) -> Bool {
        cancellingAttemptTracker.isWaitingForGateDrainage(requestID: requestID)
    }

    private struct CacheKey: Hashable {
        var lockedPrefix: String?
        var precedingContext: String?
        var rawInput: String
        var preedit: String?
        var appBundleID: String
        var localeRawValue: String
        var environmentHash: String
        var correctionHash: String
        var lexicalHash: String
        var feedbackHash: String
        var payloadFingerprint: String
    }

    static let maximumCacheEntryCount = 256

    private struct CacheEntry {
        var candidate: AIRecommendationCandidate
        var expiresAt: Date
        var lastAccessedOrder: UInt64
    }

    private let provider: (any LLMProvider)?
    private let environmentStore: EnvironmentDocumentStore
    private let correctionStore: CorrectionInstructionStore
    private let debounceNanoseconds: UInt64
    private let hardTimeoutNanoseconds: UInt64
    private let cancellingDrainGraceNanoseconds: UInt64
    private let diagnosticSink: any AIRecommendationDiagnosticSink
    private let cacheTTL: TimeInterval
    private let requestGate: ProviderRequestGate
    private let providerIdentity: String
    private let providerGeneration: UInt64
    private var cache: [CacheKey: CacheEntry] = [:]
    private var cacheAccessSequence: UInt64 = 0
    private var inFlight: [String: InFlightAttempt] = [:]

    public init(
        provider: (any LLMProvider)?,
        environmentStore: EnvironmentDocumentStore = EnvironmentDocumentStore(),
        correctionStore: CorrectionInstructionStore = CorrectionInstructionStore(),
        debounceMilliseconds: Int = Defaults.debounceMilliseconds,
        hardTimeoutMilliseconds: Int = Defaults.hardTimeoutMilliseconds,
        cancellingDrainGraceMilliseconds: Int = Defaults.cancellingDrainGraceMilliseconds,
        diagnosticSink: any AIRecommendationDiagnosticSink = OSLogAIRecommendationDiagnosticSink(),
        cacheTTL: TimeInterval = 300,
        requestGate: ProviderRequestGate = .shared,
        providerIdentity: String? = nil,
        providerGeneration: UInt64 = 0
    ) {
        self.provider = provider
        self.environmentStore = environmentStore
        self.correctionStore = correctionStore
        self.debounceNanoseconds = Self.nanoseconds(fromMilliseconds: debounceMilliseconds, minimum: 0)
        self.hardTimeoutNanoseconds = Self.nanoseconds(fromMilliseconds: hardTimeoutMilliseconds, minimum: 1)
        self.cancellingDrainGraceNanoseconds = Self.nanoseconds(fromMilliseconds: cancellingDrainGraceMilliseconds, minimum: 0)
        self.diagnosticSink = diagnosticSink
        self.cacheTTL = max(1, cacheTTL)
        self.requestGate = requestGate
        self.providerIdentity = providerIdentity ?? provider?.providerName ?? "knowtype-provider"
        self.providerGeneration = providerGeneration
    }

    public func recommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        let startedAt = Date()
        let requestID = request.requestID
        let trackerKey = CancellingTrackerKey(
            gateID: ObjectIdentifier(requestGate),
            providerIdentity: providerIdentity
        )
        Self.cancellingAttemptTracker.bindRequest(requestID: requestID, key: trackerKey)
        defer {
            Self.cancellingAttemptTracker.clearRequest(requestID: requestID)
        }
        guard !request.rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              Self.hasUsableRecommendationContext(in: request) else {
            record(
                .skippedIneligible,
                request: request,
                providerName: provider?.providerName,
                elapsedSince: startedAt,
                reason: "empty_raw_or_context"
            )
            return .ineligible(reason: "AI 不适用")
        }
        guard Self.isWithinInputByteBudget(request) else {
            record(
                .skippedIneligible,
                request: request,
                providerName: provider?.providerName,
                elapsedSince: startedAt,
                reason: "request_budget_exceeded"
            )
            return .ineligible(reason: "AI 输入过长")
        }
        if Self.containsSecretLikeRecommendationText(request) {
            record(
                .skippedProtectedText,
                request: request,
                providerName: provider?.providerName,
                elapsedSince: startedAt,
                reason: "secret_like_text"
            )
            return .ineligible(reason: "AI 已禁用")
        }
        let triggerDecision = AIRecommendationTriggerPolicy.default.decision(
            rawInput: request.rawInput,
            lockedPrefix: request.lockedPrefix
        )
        guard triggerDecision.isEligible else {
            record(
                .skippedPrefixTooShort,
                request: request,
                providerName: provider?.providerName,
                elapsedSince: startedAt,
                reason: triggerDecision.rejectionReason?.rawValue ?? "prefix_too_short"
            )
            return .ineligible(reason: "AI 无推荐")
        }
        guard let provider else {
            record(
                .skippedNoProvider,
                request: request,
                elapsedSince: startedAt,
                reason: "missing_provider"
            )
            return .unavailable(reason: "AI 未配置")
        }
        switch await requestGate.preflight(
            providerIdentity: providerIdentity,
            generation: providerGeneration,
            lane: .interactive
        ) {
        case .available, .busy:
            break
        case .cooldown:
            record(
                .cooldownActive,
                request: request,
                providerName: provider.providerName,
                elapsedSince: startedAt,
                reason: "provider_cooldown"
            )
            return .unavailable(reason: "AI 暂不可用")
        case .staleGeneration:
            record(
                .cancelled,
                request: request,
                providerName: provider.providerName,
                elapsedSince: startedAt,
                reason: "stale_generation"
            )
            return .stale
        }

        var waitingForIdle = false
        do {
            if debounceNanoseconds > 0 {
                waitingForIdle = true
                record(
                    .debounceStart,
                    request: request,
                    providerName: provider.providerName,
                    elapsedSince: startedAt,
                    reason: "waiting_for_idle"
                )
                try await Task.sleep(nanoseconds: debounceNanoseconds)
                waitingForIdle = false
                record(
                    .debounceEnd,
                    request: request,
                    providerName: provider.providerName,
                    elapsedSince: startedAt
                )
            }
            try Task.checkCancellation()
            let environment = try environmentStore.loadSnapshot()
            let correction = try correctionStore.loadSnapshot()
            record(
                .contextLoaded,
                request: request,
                providerName: provider.providerName,
                elapsedSince: startedAt
            )
            var contextDocuments = [
                "ENV.md": environment.content,
                "CORRECTION.md": correction.content
            ]
            if let lexicalContext = request.lexicalContext {
                contextDocuments["LEXICAL_PROFILE.md"] = lexicalContext.markdown
            }
            if let feedbackContext = request.feedbackContext {
                contextDocuments["AI_FEEDBACK.md"] = feedbackContext.markdown
            }

            let sanitizedPrecedingContext = request.precedingContext.flatMap {
                TextProtection.containsSecretLikeContent($0) ? nil : $0
            }
            let sanitizedCandidateHints = request.candidateHints.filter { hint in
                !TextProtection.containsSecretLikeContent(hint.text)
                    && !(hint.comment.map(TextProtection.containsSecretLikeContent) ?? false)
            }
            let llmRequest = LLMRequest(
                task: .continuation,
                lockedPrefix: request.lockedPrefix,
                precedingContext: sanitizedPrecedingContext,
                rawInput: request.rawInput,
                preedit: request.preedit,
                candidateHints: sanitizedCandidateHints.map(\.llmHint),
                locale: request.locale,
                appContext: request.appBundleID,
                maxCandidates: 1,
                lengthLevel: .medium,
                contextDocuments: contextDocuments
            )
            let payloadFingerprint = try AIRequestBudget.fingerprint(for: llmRequest)
            let key = CacheKey(
                lockedPrefix: request.lockedPrefix,
                precedingContext: sanitizedPrecedingContext,
                rawInput: request.rawInput,
                preedit: request.preedit,
                appBundleID: request.appBundleID ?? "",
                localeRawValue: request.locale.rawValue,
                environmentHash: environment.sha256,
                correctionHash: correction.sha256,
                lexicalHash: request.lexicalContext?.sha256 ?? "",
                feedbackHash: request.feedbackContext?.sha256 ?? "",
                payloadFingerprint: payloadFingerprint
            )
            if let cached = cachedCandidate(for: key, now: Date()) {
                record(.cacheHit, request: request, providerName: provider.providerName, elapsedSince: startedAt, candidateCount: 1, acceptedCount: 1)
                return .ready(cached)
            }
            record(.cacheMiss, request: request, providerName: provider.providerName, elapsedSince: startedAt)
            let drainGraceNanoseconds = min(hardTimeoutNanoseconds, cancellingDrainGraceNanoseconds)
            let (rawDrainDeadline, overflow) = DispatchTime.now().uptimeNanoseconds
                .addingReportingOverflow(drainGraceNanoseconds)
            let drainDeadlineNanoseconds = overflow ? UInt64.max : rawDrainDeadline
            var drainedAttemptIDs: Set<UUID> = []
            await drainCancellingAttempts(
                requestID: requestID,
                alreadyDrained: &drainedAttemptIDs,
                deadlineNanoseconds: drainDeadlineNanoseconds
            )
            try Task.checkCancellation()
            record(
                .structuredSchemaRequest,
                request: request,
                providerName: provider.providerName,
                elapsedSince: startedAt,
                reason: "json_schema_preferred"
            )
            record(
                .providerRequestStart,
                request: request,
                providerName: provider.providerName,
                elapsedSince: startedAt
            )
            let providerStartedAt = Date()
            let joined = try await performOrJoinInFlight(
                requestID: requestID,
                payloadFingerprint: payloadFingerprint,
                provider: provider,
                request: llmRequest,
                alreadyDrained: &drainedAttemptIDs,
                drainDeadlineNanoseconds: drainDeadlineNanoseconds
            )
            defer {
                finishInFlightWaiter(
                    payloadFingerprint: payloadFingerprint,
                    attemptID: joined.attemptID,
                    waiterID: joined.waiterID
                )
            }
            let response = joined.response
            record(
                .providerResponse,
                request: request,
                providerName: provider.providerName,
                elapsedSince: providerStartedAt,
                candidateCount: response.candidates.count
            )
            for diagnostic in response.diagnostics {
                if diagnostic == "structured_schema_unsupported"
                    || diagnostic == "structured_schema_unsupported_cached" {
                    record(
                        .structuredSchemaUnsupported,
                        request: request,
                        providerName: provider.providerName,
                        elapsedSince: startedAt,
                        reason: diagnostic
                    )
                }
            }
            let result = Self.makeCandidate(
                response: response,
                lockedPrefix: request.lockedPrefix,
                precedingContext: sanitizedPrecedingContext,
                rawInput: request.rawInput,
                candidateHints: sanitizedCandidateHints,
                providerName: provider.providerName,
                contextVersion: [
                    environment.sha256.prefix(12),
                    correction.sha256.prefix(12),
                    request.lexicalContext?.sha256.prefix(12),
                    request.feedbackContext?.sha256.prefix(12)
                ]
                .compactMap { $0.map(String.init) }
                .joined(separator: ":")
            )
            if result.repairedCount > 0 {
                record(
                    .sanitizeRepair,
                    request: request,
                    providerName: provider.providerName,
                    elapsedSince: startedAt,
                    candidateCount: response.candidates.count,
                    acceptedCount: result.acceptedCount,
                    reason: ContinuationSanitizationReason.repeatedPrefixRepaired.rawValue
                )
            }
            guard let candidate = result.candidate else {
                let rejectionReason = Self.rejectionSummary(result.rejectionReasons)
                record(
                    .sanitizeReject,
                    request: request,
                    providerName: provider.providerName,
                    elapsedSince: startedAt,
                    candidateCount: response.candidates.count,
                    acceptedCount: 0,
                    reason: "sanitize_reject_\(rejectionReason)"
                )
                record(
                    .sanitizeEmpty,
                    request: request,
                    providerName: provider.providerName,
                    elapsedSince: startedAt,
                    candidateCount: response.candidates.count,
                    acceptedCount: 0,
                    reason: rejectionReason
                )
                return .ineligible(reason: "AI 无推荐")
            }
            storeCachedCandidate(candidate, for: key, now: Date())
            record(
                .ready,
                request: request,
                providerName: provider.providerName,
                elapsedSince: startedAt,
                candidateCount: response.candidates.count,
                acceptedCount: result.acceptedCount
            )
            return .ready(candidate)
        } catch let error as ProviderRequestBudgetError {
            record(.skippedIneligible, request: request, providerName: provider.providerName, elapsedSince: startedAt, reason: "request_budget_\(error.component)")
            return .ineligible(reason: "AI 请求过大")
        } catch ProviderRequestGateError.staleGeneration {
            record(.cancelled, request: request, providerName: provider.providerName, elapsedSince: startedAt, reason: "stale_generation")
            return .stale
        } catch is CancellationError {
            record(
                .cancelled,
                request: request,
                providerName: provider.providerName,
                elapsedSince: startedAt,
                reason: waitingForIdle ? "debounce_cancelled_by_new_input" : "task_cancelled"
            )
            return .idle
        } catch {
            if Self.isCancellation(error) {
                record(
                    .cancelled,
                    request: request,
                    providerName: provider.providerName,
                    elapsedSince: startedAt,
                    reason: "transport_cancelled"
                )
                return .idle
            }
            if let gateError = error as? ProviderRequestGateError {
                switch gateError {
                case .cooldown:
                    record(.cooldownActive, request: request, providerName: provider.providerName, elapsedSince: startedAt, reason: "provider_cooldown")
                    return .unavailable(reason: "AI 暂不可用")
                case .busy:
                    record(.cooldownActive, request: request, providerName: provider.providerName, elapsedSince: startedAt, reason: "provider_busy")
                    return .idle
                case .staleGeneration:
                    record(.cancelled, request: request, providerName: provider.providerName, elapsedSince: startedAt, reason: "stale_generation")
                    return .stale
                }
            }
            if error is TimeoutError {
                record(
                    .timeout,
                    request: request,
                    providerName: provider.providerName,
                    elapsedSince: startedAt,
                    reason: "hard_timeout"
                )
                return .unavailable(reason: "AI 请求超时")
            }
            if Self.diagnosticReason(for: error).hasPrefix("structured_decode_error") {
                record(
                    .structuredDecodeError,
                    request: request,
                    providerName: provider.providerName,
                    elapsedSince: startedAt,
                    reason: Self.diagnosticReason(for: error)
                )
            }
            record(
                .providerError,
                request: request,
                providerName: provider.providerName,
                elapsedSince: startedAt,
                reason: Self.diagnosticReason(for: error)
            )
            return .unavailable(reason: "AI 暂不可用")
        }
    }

    func cacheCountForTesting() -> Int {
        cache.count
    }

    private func cachedCandidate(for key: CacheKey, now: Date) -> AIRecommendationCandidate? {
        guard var entry = cache[key] else {
            return nil
        }
        guard entry.expiresAt > now else {
            cache.removeValue(forKey: key)
            return nil
        }
        cacheAccessSequence &+= 1
        entry.lastAccessedOrder = cacheAccessSequence
        cache[key] = entry
        return entry.candidate
    }

    private func storeCachedCandidate(
        _ candidate: AIRecommendationCandidate,
        for key: CacheKey,
        now: Date
    ) {
        cache = cache.filter { $0.value.expiresAt > now }
        cacheAccessSequence &+= 1
        cache[key] = CacheEntry(
            candidate: candidate,
            expiresAt: now.addingTimeInterval(cacheTTL),
            lastAccessedOrder: cacheAccessSequence
        )
        while cache.count > Self.maximumCacheEntryCount {
            guard let oldestKey = cache.min(by: { $0.value.lastAccessedOrder < $1.value.lastAccessedOrder })?.key else {
                break
            }
            cache.removeValue(forKey: oldestKey)
        }
    }

    private func drainCancellingAttempts(
        requestID: UUID?,
        alreadyDrained: inout Set<UUID>,
        deadlineNanoseconds: UInt64
    ) async {
        let trackerKey = CancellingTrackerKey(
            gateID: ObjectIdentifier(requestGate),
            providerIdentity: providerIdentity
        )
        let snapshot = Self.cancellingAttemptTracker.takeSnapshot(key: trackerKey)
        let pendingSignals = snapshot.filter { !alreadyDrained.contains($0.key) && !$0.value.isCompleted() }
        guard !pendingSignals.isEmpty else { return }
        Self.cancellingAttemptTracker.beginDraining(requestID: requestID)
        for (attemptID, signal) in pendingSignals {
            guard !Task.isCancelled else { break }
            let now = DispatchTime.now().uptimeNanoseconds
            guard deadlineNanoseconds > now else { break }
            alreadyDrained.insert(attemptID)
            let remainingNanoseconds = deadlineNanoseconds - now
            if await signal.wait(timeoutNanoseconds: remainingNanoseconds) {
                Self.cancellingAttemptTracker.remove(key: trackerKey, attemptID: attemptID)
            }
        }
    }

    private func performOrJoinInFlight(
        requestID: UUID?,
        payloadFingerprint: String,
        provider: any LLMProvider,
        request: LLMRequest,
        alreadyDrained: inout Set<UUID>,
        drainDeadlineNanoseconds: UInt64
    ) async throws -> (response: LLMResponse, attemptID: UUID, waiterID: UUID) {
        await drainCancellingAttempts(
            requestID: requestID,
            alreadyDrained: &alreadyDrained,
            deadlineNanoseconds: drainDeadlineNanoseconds
        )
        try Task.checkCancellation()
        Self.cancellingAttemptTracker.markAdmitted(requestID: requestID)

        let waiterID = UUID()
        let trackerKey = CancellingTrackerKey(
            gateID: ObjectIdentifier(requestGate),
            providerIdentity: providerIdentity
        )
        let attempt: InFlightAttempt
        if let existing = inFlight[payloadFingerprint], existing.addWaiter(waiterID) {
            attempt = existing
        } else {
            let newAttemptID = UUID()
            let completionSignal = AttemptCompletionSignal()
            let task = makeProviderAttemptTask(
                attemptID: newAttemptID,
                trackerKey: trackerKey,
                completionSignal: completionSignal,
                provider: provider,
                request: request
            )
            let created = InFlightAttempt(
                attemptID: newAttemptID,
                payloadFingerprint: payloadFingerprint,
                task: task,
                completionSignal: completionSignal,
                initialWaiterID: waiterID
            )
            inFlight[payloadFingerprint] = created
            attempt = created
        }

        do {
            let response = try await withTaskCancellationHandler {
                try await attempt.waitForResponse(waiterID: waiterID)
            } onCancel: {
                attempt.cancelWaiter(waiterID) {
                    Self.cancellingAttemptTracker.track(
                        key: trackerKey,
                        attemptID: attempt.attemptID,
                        signal: attempt.completionSignal
                    )
                }
            }
            return (response: response, attemptID: attempt.attemptID, waiterID: waiterID)
        } catch {
            finishInFlightWaiter(
                payloadFingerprint: payloadFingerprint,
                attemptID: attempt.attemptID,
                waiterID: waiterID
            )
            throw error
        }
    }

    private func finishInFlightWaiter(
        payloadFingerprint: String,
        attemptID: UUID,
        waiterID: UUID
    ) {
        guard let current = inFlight[payloadFingerprint],
              current.attemptID == attemptID else {
            return
        }
        current.removeWaiter(waiterID)
        if !current.hasActiveWaiters {
            inFlight[payloadFingerprint] = nil
        }
    }

    private func makeProviderAttemptTask(
        attemptID: UUID,
        trackerKey: CancellingTrackerKey,
        completionSignal: AttemptCompletionSignal,
        provider: any LLMProvider,
        request: LLMRequest
    ) -> Task<LLMResponse, Error> {
        let gate = requestGate
        let identity = providerIdentity
        let generation = providerGeneration
        let timeout = hardTimeoutNanoseconds
        return Task<LLMResponse, Error> {
            try await gate.executeWithHardTimeout(
                providerIdentity: identity,
                generation: generation,
                lane: .interactive,
                timeoutNanoseconds: timeout,
                onAttemptCompletion: {
                    Self.cancellingAttemptTracker.completeAndRemove(
                        key: trackerKey,
                        attemptID: attemptID,
                        signal: completionSignal
                    )
                }
            ) {
                try await provider.complete(request)
            }
        }
    }

    private static func nanoseconds(fromMilliseconds milliseconds: Int, minimum: Int) -> UInt64 {
        min(UInt64(max(minimum, milliseconds)), UInt64.max / 1_000_000) * 1_000_000
    }

    private static func isWithinInputByteBudget(_ request: AIRecommendationRequest) -> Bool {
        request.rawInput.utf8.count <= ProviderRequestBudget.rawInput
            && request.preedit.map({ $0.utf8.count <= ProviderRequestBudget.preedit }) ?? true
            && request.lockedPrefix.map({ $0.utf8.count <= ProviderRequestBudget.lockedPrefix }) ?? true
            && request.precedingContext.map({ $0.utf8.count <= ProviderRequestBudget.precedingContext }) ?? true
    }

    static func isEligibleForProviderDispatch(_ request: AIRecommendationRequest) -> Bool {
        guard !request.rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              hasUsableRecommendationContext(in: request),
              isWithinInputByteBudget(request),
              !containsSecretLikeRecommendationText(request) else {
            return false
        }
        return AIRecommendationTriggerPolicy.default.decision(
            rawInput: request.rawInput,
            lockedPrefix: request.lockedPrefix
        ).isEligible
    }

    private static func makeCandidate(
        response: LLMResponse,
        lockedPrefix: String?,
        precedingContext: String? = nil,
        rawInput: String = "",
        candidateHints: [AICandidateHint] = [],
        providerName: String,
        contextVersion: String
    ) -> CandidateBuildResult {
        var acceptedCount = 0
        var firstCandidate: AIRecommendationCandidate?
        var rejectionReasons: [String] = []
        var repairedCount = 0
        for rawCandidate in response.candidates {
            let displayText: String
            let continuation: String?
            let prefixText: String
            if let lockedPrefix,
               !lockedPrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let sanitized = PrefixContinuationEngine.sanitizeContinuationDetailed(
                    rawCandidate.text,
                    lockedPrefix: lockedPrefix
                )
                guard let sanitizedContinuation = sanitized.text else {
                    rejectionReasons.append(sanitized.reason.rawValue)
                    continue
                }
                if sanitized.reason == .repeatedPrefixRepaired {
                    repairedCount += 1
                }
                let joined = join(prefix: lockedPrefix, continuation: sanitizedContinuation)
                guard joined.hasPrefix(lockedPrefix) else {
                    rejectionReasons.append(ContinuationSanitizationReason.stillRepeatsPrefix.rawValue)
                    continue
                }
                displayText = joined
                continuation = sanitizedContinuation
                prefixText = lockedPrefix
            } else {
                let sanitized = stripEchoedPrecedingContext(
                    rawCandidate.text,
                    precedingContext: precedingContext,
                    rawInput: rawInput,
                    candidateHints: candidateHints
                )
                guard let cleaned = sanitized.text else {
                    rejectionReasons.append(sanitized.reason.rawValue)
                    continue
                }
                if sanitized.reason == .repeatedPrefixRepaired {
                    repairedCount += 1
                }
                displayText = cleaned
                continuation = nil
                prefixText = ""
            }
            acceptedCount += 1
            if firstCandidate == nil {
                firstCandidate = AIRecommendationCandidate(
                    prefixText: prefixText,
                    continuationText: continuation,
                    displayText: displayText,
                    confidence: rawCandidate.confidence ?? 0.7,
                    provider: providerName,
                    contextVersion: contextVersion
                )
            }
        }
        return CandidateBuildResult(
            candidate: firstCandidate,
            acceptedCount: acceptedCount,
            rejectionReasons: rejectionReasons,
            repairedCount: repairedCount
        )
    }

    private static let echoBoundaryCharacters: Set<Character> = [
        ",", "，", ".", "。", ";", "；", ":", "：", "!", "！", "?", "？", "\n", "\r"
    ]

    private static func stripEchoedPrecedingContext(
        _ rawText: String,
        precedingContext: String?,
        rawInput: String,
        candidateHints: [AICandidateHint]
    ) -> ContinuationSanitizationResult {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ContinuationSanitizationResult(text: nil, reason: .empty)
        }
        guard let cleanPreceding = precedingContext?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cleanPreceding.isEmpty else {
            return ContinuationSanitizationResult(text: trimmed, reason: .accepted)
        }

        let echoPrefixes = precedingEchoCandidates(from: cleanPreceding)
        let normalizedRawInput = rawInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hintTexts = candidateHints
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for echoPrefix in echoPrefixes {
            let lowerEcho = echoPrefix.lowercased()
            if !normalizedRawInput.isEmpty, normalizedRawInput.hasPrefix(lowerEcho) {
                continue
            }
            if hintTexts.contains(where: { $0.hasPrefix(echoPrefix) }) {
                continue
            }
            if trimmed == echoPrefix {
                return ContinuationSanitizationResult(text: nil, reason: .sameAsPrefix)
            }
            if trimmed.hasPrefix(echoPrefix) {
                var remainder = String(trimmed.dropFirst(echoPrefix.count))
                if let prefixLast = echoPrefix.last,
                   let remainderFirst = remainder.first,
                   prefixLast == remainderFirst,
                   echoBoundaryCharacters.contains(remainderFirst) {
                    remainder.removeFirst()
                }
                let cleanedRemainder = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanedRemainder.isEmpty else {
                    return ContinuationSanitizationResult(text: nil, reason: .noUsableSuffix)
                }
                return ContinuationSanitizationResult(text: cleanedRemainder, reason: .repeatedPrefixRepaired)
            }
        }
        return ContinuationSanitizationResult(text: trimmed, reason: .accepted)
    }

    private static func precedingEchoCandidates(from cleanPreceding: String) -> [String] {
        var candidates: [String] = [cleanPreceding]
        var seen: Set<String> = [cleanPreceding]
        var index = cleanPreceding.startIndex
        while index < cleanPreceding.endIndex {
            let character = cleanPreceding[index]
            let nextIndex = cleanPreceding.index(after: index)
            if echoBoundaryCharacters.contains(character), nextIndex < cleanPreceding.endIndex {
                let suffix = String(cleanPreceding[nextIndex...]).trimmingCharacters(in: .whitespacesAndNewlines)
                let visibleCount = suffix.filter { !$0.isWhitespace && !$0.isNewline }.count
                if visibleCount >= 4, seen.insert(suffix).inserted {
                    candidates.append(suffix)
                }
            }
            index = nextIndex
        }
        return candidates.sorted { $0.count > $1.count }
    }

    static func join(prefix: String, continuation: String) -> String {
        if let lastPrefixCharacter = prefix.last,
           lastPrefixCharacter.unicodeScalars.contains(where: { $0.properties.isIdeographic }),
           let firstContinuationScalar = continuation.unicodeScalars.first,
           Self.isASCIIAlphanumeric(firstContinuationScalar) {
            return "\(prefix) \(continuation)"
        }
        return "\(prefix)\(continuation)"
    }

    private static func isASCIIAlphanumeric(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A:
            return true
        default:
            return false
        }
    }

    private func record(
        _ stage: AIRecommendationDiagnosticStage,
        request: AIRecommendationRequest,
        providerName: String? = nil,
        elapsedSince start: Date? = nil,
        candidateCount: Int? = nil,
        acceptedCount: Int? = nil,
        reason: String? = nil
    ) {
        diagnosticSink.record(
            AIRecommendationDiagnosticEvent(
                stage: stage,
                requestID: request.requestID,
                compositionID: request.compositionID,
                rawLength: request.rawInput.count,
                prefixLength: request.lockedPrefix?.count ?? 0,
                appBundleID: request.appBundleID,
                providerName: providerName,
                elapsedMilliseconds: start.map(Self.elapsedMilliseconds(since:)),
                candidateCount: candidateCount,
                acceptedCount: acceptedCount,
                reason: reason
            )
        )
    }

    private static func elapsedMilliseconds(since start: Date) -> Int {
        max(0, Int(Date().timeIntervalSince(start) * 1_000))
    }

    private static func diagnosticReason(for error: Error) -> String {
        guard let providerError = error as? ProviderError else {
            return String(describing: type(of: error))
        }
        switch providerError {
        case .httpStatus(let status, _):
            return "http_\(status)"
        case .invalidResponse(let message):
            if message.hasPrefix("structured_decode_error") {
                return message
            }
            return "invalid_response"
        case .missingAPIKey:
            return "missing_api_key"
        case .invalidTemplate:
            return "invalid_template"
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain
            && nsError.code == NSURLErrorCancelled
    }

    private static func hasUsableRecommendationContext(in request: AIRecommendationRequest) -> Bool {
        if request.lockedPrefix?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            return true
        }
        return !request.rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func containsSecretLikeRecommendationText(_ request: AIRecommendationRequest) -> Bool {
        if TextProtection.containsSecretLikeContent(request.rawInput) {
            return true
        }
        if let preedit = request.preedit,
           TextProtection.containsSecretLikeContent(preedit) {
            return true
        }
        if let lockedPrefix = request.lockedPrefix,
           TextProtection.containsSecretLikeContent(lockedPrefix) {
            return true
        }
        return false
    }

    private static func rejectionSummary(_ reasons: [String]) -> String {
        guard !reasons.isEmpty else {
            return "no_usable_continuation"
        }
        let priority = [
            ContinuationSanitizationReason.empty.rawValue,
            ContinuationSanitizationReason.sameAsPrefix.rawValue,
            ContinuationSanitizationReason.stillRepeatsPrefix.rawValue,
            ContinuationSanitizationReason.noUsableSuffix.rawValue,
            ContinuationSanitizationReason.repeatedPrefixRepaired.rawValue,
            ContinuationSanitizationReason.accepted.rawValue
        ]
        return priority.first(where: { reasons.contains($0) }) ?? reasons[0]
    }
}

private struct CandidateBuildResult {
    var candidate: AIRecommendationCandidate?
    var acceptedCount: Int
    var rejectionReasons: [String]
    var repairedCount: Int
}

func withTimeout<T: Sendable>(
    nanoseconds: UInt64,
    onTimeout: @escaping @Sendable (@escaping @Sendable () -> Bool) async throws -> Bool,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let race = TimeoutRace<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            guard race.setContinuation(continuation) else {
                return
            }
            let operationTask = Task {
                do {
                    let value = try await operation()
                    race.complete(.success(value))
                } catch {
                    race.complete(.failure(error))
                }
            }
            let timeoutTask = Task {
                var resolved = false
                defer {
                    if !resolved {
                        race.releaseClaimedTimeoutIfNeeded(error: nil)
                    }
                }
                do {
                    try await Task.sleep(nanoseconds: nanoseconds)
                    if try await onTimeout(race.claimTimeout) {
                        resolved = true
                        race.completeClaimedTimeout(.failure(TimeoutError()))
                    } else {
                        resolved = true
                        race.releaseClaimedTimeoutIfNeeded(error: nil)
                    }
                } catch {
                    resolved = true
                    if error is CancellationError {
                        race.releaseClaimedTimeoutIfNeeded(error: error)
                    } else {
                        race.releaseClaimedTimeoutIfNeeded(error: error)
                        race.complete(.failure(error))
                    }
                }
            }
            race.setTasks([operationTask, timeoutTask])
        }
    } onCancel: {
        race.cancel()
    }
}

private final class TimeoutRace<T: Sendable>: @unchecked Sendable {
    private enum State {
        case idle
        case claimingTimeout
        case completed(Result<T, Error>)
    }

    private let lock = NSLock()
    private var state: State = .idle
    private var continuation: CheckedContinuation<T, Error>?
    private var tasks: [Task<Void, Never>] = []
    private var deferredResultWhileClaiming: Result<T, Error>?
    private var cancelRequestedWhileClaiming = false

    func setContinuation(_ continuation: CheckedContinuation<T, Error>) -> Bool {
        lock.lock()
        if case .completed(let result) = state {
            lock.unlock()
            continuation.resume(with: result)
            return false
        }
        self.continuation = continuation
        lock.unlock()
        return true
    }

    func setTasks(_ tasks: [Task<Void, Never>]) {
        lock.lock()
        if case .completed = state {
            lock.unlock()
            tasks.forEach { $0.cancel() }
            return
        }
        self.tasks = tasks
        lock.unlock()
    }

    func complete(_ result: Result<T, Error>) {
        lock.lock()
        switch state {
        case .idle:
            state = .completed(result)
            let continuation = self.continuation
            self.continuation = nil
            let tasks = self.tasks
            self.tasks = []
            lock.unlock()
            tasks.forEach { $0.cancel() }
            continuation?.resume(with: result)
        case .claimingTimeout:
            if deferredResultWhileClaiming == nil {
                deferredResultWhileClaiming = result
            }
            lock.unlock()
        case .completed:
            lock.unlock()
        }
    }

    func claimTimeout() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard case .idle = state else { return false }
        state = .claimingTimeout
        return true
    }

    func completeClaimedTimeout(_ result: Result<T, Error>) {
        lock.lock()
        guard case .claimingTimeout = state else {
            lock.unlock()
            return
        }
        state = .completed(result)
        let continuation = self.continuation
        self.continuation = nil
        let tasks = self.tasks
        self.tasks = []
        deferredResultWhileClaiming = nil
        cancelRequestedWhileClaiming = false
        lock.unlock()

        tasks.forEach { $0.cancel() }
        continuation?.resume(with: result)
    }

    func releaseClaimedTimeoutIfNeeded(error: Error?) {
        lock.lock()
        guard case .claimingTimeout = state else {
            lock.unlock()
            return
        }
        let resolvedResult: Result<T, Error>?
        if cancelRequestedWhileClaiming {
            resolvedResult = .failure(CancellationError())
        } else if let deferred = deferredResultWhileClaiming {
            resolvedResult = deferred
        } else if let error, !(error is CancellationError) {
            resolvedResult = .failure(error)
        } else {
            resolvedResult = nil
        }

        deferredResultWhileClaiming = nil
        cancelRequestedWhileClaiming = false

        guard let resolvedResult else {
            state = .idle
            lock.unlock()
            return
        }

        state = .completed(resolvedResult)
        let continuation = self.continuation
        self.continuation = nil
        let tasks = self.tasks
        self.tasks = []
        lock.unlock()

        tasks.forEach { $0.cancel() }
        continuation?.resume(with: resolvedResult)
    }

    func cancel() {
        lock.lock()
        switch state {
        case .idle:
            state = .completed(.failure(CancellationError()))
            let continuation = self.continuation
            self.continuation = nil
            let tasks = self.tasks
            self.tasks = []
            lock.unlock()
            tasks.forEach { $0.cancel() }
            continuation?.resume(throwing: CancellationError())
        case .claimingTimeout:
            cancelRequestedWhileClaiming = true
            lock.unlock()
        case .completed:
            lock.unlock()
        }
    }
}

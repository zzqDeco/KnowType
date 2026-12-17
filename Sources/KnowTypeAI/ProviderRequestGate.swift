import CryptoKit
import Darwin
import Foundation
import KnowTypeProviders
import OSLog

public struct TimeoutError: Error, Sendable, Equatable {
    public init() {}
}

public enum ProviderRequestLane: String, Codable, Sendable, Equatable, CaseIterable {
    case interactive
    case background
}

public enum ProviderRequestFailureClass: String, Codable, Sendable, Equatable {
    case transport
    case timeout
    case server5xx = "5xx"
    case auth
    case rateLimit = "429"
    case invalidOutput
    case localCommit
}

public enum ProviderRequestGateError: Error, Sendable, Equatable {
    case busy
    case cooldown(deadline: Date, failureClass: ProviderRequestFailureClass)
    case staleGeneration
}

enum ProviderRequestGatePreflightState: Sendable, Equatable {
    case available
    case busy
    case cooldown(deadline: Date, failureClass: ProviderRequestFailureClass)
    case staleGeneration
}

final class ProviderRequestGateTestProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var failedPermissionChangesRemaining = 0
    private var failedReadsRemaining = 0
    private var failedWritesRemaining = 0
    private var admittedAttempts = 0
    private var preflightChecks = 0
    private var rejectedTransportStarts = 0
    private var persistenceResets = 0
    private var persistenceWriteFailures = 0

    var admittedAttemptCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return admittedAttempts
    }

    var preflightCheckCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return preflightChecks
    }

    var rejectedTransportStartCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return rejectedTransportStarts
    }

    var persistenceResetCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return persistenceResets
    }

    var persistenceWriteFailureCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return persistenceWriteFailures
    }

    func failNextPermissionChanges(_ count: Int) {
        lock.lock()
        failedPermissionChangesRemaining = max(0, count)
        lock.unlock()
    }

    func failNextReads(_ count: Int) {
        lock.lock()
        failedReadsRemaining = max(0, count)
        lock.unlock()
    }

    func failNextWrites(_ count: Int) {
        lock.lock()
        failedWritesRemaining = max(0, count)
        lock.unlock()
    }

    fileprivate func recordAttemptAdmission() {
        lock.lock()
        admittedAttempts += 1
        lock.unlock()
    }

    fileprivate func recordPreflightCheck() {
        lock.lock()
        preflightChecks += 1
        lock.unlock()
    }

    fileprivate func recordRejectedTransportStart() {
        lock.lock()
        rejectedTransportStarts += 1
        lock.unlock()
    }

    fileprivate func recordPersistenceReset() {
        lock.lock()
        persistenceResets += 1
        lock.unlock()
    }

    fileprivate func recordPersistenceWriteFailure() {
        lock.lock()
        persistenceWriteFailures += 1
        lock.unlock()
    }

    fileprivate func shouldFailPermissionChange() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard failedPermissionChangesRemaining > 0 else { return false }
        failedPermissionChangesRemaining -= 1
        return true
    }

    fileprivate func shouldFailRead() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard failedReadsRemaining > 0 else { return false }
        failedReadsRemaining -= 1
        return true
    }

    fileprivate func shouldFailWrite() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard failedWritesRemaining > 0 else { return false }
        failedWritesRemaining -= 1
        return true
    }
}

private enum ProviderRequestTimeoutOwnership: Sendable {
    case beforeTransport
    case transportStarted
}

private enum ProviderRequestAttemptAbortReason: Sendable, Equatable {
    case cancellation
    case invalidation
}

private enum ProviderRequestTransportStartResult: Sendable, Equatable {
    case started
    case abortedByCancellation
    case abortedByInvalidation
    case unavailable
}

private final class ProviderRequestAttemptFence: @unchecked Sendable {
    private enum Phase: Equatable {
        case admitted
        case transportStarted
        case timeoutOwnedBeforeTransport
        case timeoutOwnedTransport
        case abortedByCancellation
        case abortedByInvalidation
    }

    private let lock = NSLock()
    private var phase = Phase.admitted

    func beginTransport() -> ProviderRequestTransportStartResult {
        lock.lock()
        defer { lock.unlock() }
        switch phase {
        case .admitted:
            phase = .transportStarted
            return .started
        case .abortedByCancellation:
            return .abortedByCancellation
        case .abortedByInvalidation:
            return .abortedByInvalidation
        case .transportStarted, .timeoutOwnedBeforeTransport, .timeoutOwnedTransport:
            return .unavailable
        }
    }

    func claimTimeoutOwnership(
        _ claimingTimeout: @Sendable () -> Bool
    ) -> ProviderRequestTimeoutOwnership? {
        lock.lock()
        defer { lock.unlock() }
        switch phase {
        case .admitted:
            guard claimingTimeout() else { return nil }
            phase = .timeoutOwnedBeforeTransport
            return .beforeTransport
        case .transportStarted:
            guard claimingTimeout() else { return nil }
            phase = .timeoutOwnedTransport
            return .transportStarted
        case .timeoutOwnedBeforeTransport, .timeoutOwnedTransport,
             .abortedByCancellation, .abortedByInvalidation:
            return nil
        }
    }

    func abortBeforeTransportIfPossible(
        reason: ProviderRequestAttemptAbortReason = .cancellation
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        switch phase {
        case .admitted:
            phase = reason == .invalidation ? .abortedByInvalidation : .abortedByCancellation
            return true
        case .timeoutOwnedBeforeTransport, .abortedByCancellation, .abortedByInvalidation:
            return true
        case .transportStarted, .timeoutOwnedTransport:
            return false
        }
    }
}

private final class ProviderRequestAttemptCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private let callback: @Sendable () async -> Void
    private var completed = false

    init(callback: @escaping @Sendable () async -> Void) {
        self.callback = callback
    }

    func run() async {
        guard claim() else { return }
        await callback()
    }

    private func claim() -> Bool {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return false
        }
        completed = true
        lock.unlock()
        return true
    }
}

public actor ProviderRequestGate {
    public static let shared = ProviderRequestGate(persistenceURL: defaultPersistenceURL())

    private static let maximumPersistenceByteCount = 64 * 1_024
    private static let maximumPersistedEntryCount = 256
    private static let minimumRateLimitHintInterval: TimeInterval = 1
    public static let maximumCooldownInterval: TimeInterval = 30 * 60
    private static let retryableFailureThreshold = 3
    private static let retryableBackoff: [TimeInterval] = [15, 30, 60, 180]
    private static let authFailureThreshold = 2
    private static let authCooldownInterval: TimeInterval = 60
    private static let rateLimitWithoutHintBackoff: [TimeInterval] = [15, 30, 60, 180, 300]
    private static let rateLimitWithoutHintDecayWindow: TimeInterval = 5 * 60
    private static let logger = Logger(
        subsystem: "com.knowtype.inputmethod.KnowType",
        category: "ai"
    )

    private struct LaneKey: Hashable, Sendable {
        var identityHash: String
        var lane: ProviderRequestLane
    }

    private struct PersistedEntryKey: Hashable, Sendable {
        var identityHash: String
        var lane: ProviderRequestLane?
    }

    private struct Attempt: Sendable {
        let id: UUID
        let identityHash: String
        let lane: ProviderRequestLane
        let generation: UInt64
        let fence: ProviderRequestAttemptFence
        let completion: ProviderRequestAttemptCompletion

        var laneKey: LaneKey {
            LaneKey(identityHash: identityHash, lane: lane)
        }
    }

    private struct LaneState {
        var activeAttemptID: UUID?
        var timedOutAttemptID: UUID?
        var consecutiveRetryableFailures = 0
        var cooldownUntil: Date?
        var failureClass: ProviderRequestFailureClass?

        var inFlight: Bool { activeAttemptID != nil }
    }

    private struct IdentityState {
        var generation: UInt64 = 0
        var authFailureCount = 0
        var invalidOutputCount = 0
        var rateLimitWithoutHintCount = 0
        var rateLimitEscalationExpiresAt: Date?
        var sharedCooldownUntil: Date?
        var sharedFailureClass: ProviderRequestFailureClass?
        var lanes: [ProviderRequestLane: LaneState] = [:]
    }

    private struct PersistedEntry: Codable {
        var identityHash: String
        var lane: ProviderRequestLane?
        var deadline: Date
        var failureClass: ProviderRequestFailureClass
        var failureCount: Int
        var rateLimitWithoutHintCount: Int?
    }

    private struct PersistedState: Codable {
        var entries: [PersistedEntry]
    }

    private struct LoadedPersistedState {
        var entries: [PersistedEntryKey: PersistedEntry]
        var needsRewrite: Bool
    }

    private struct AvailabilityWaiter {
        var continuation: CheckedContinuation<Void, Never>
        var deadlineTask: Task<Void, Never>?
    }

    private var states: [String: IdentityState] = [:]
    private var activeAttempts: [LaneKey: Attempt] = [:]
    private let now: @Sendable () -> Date
    private let persistenceURL: URL?
    private let fileManager: FileManager
    private let testProbe: ProviderRequestGateTestProbe?
    private let afterAttemptAdmission: (@Sendable () async -> Void)?
    private var persistedEntries: [PersistedEntryKey: PersistedEntry] = [:]
    private var persistenceLoaded = false
    private var availabilityWaiters: [LaneKey: [UUID: AvailabilityWaiter]] = [:]

    public init(
        now: @escaping @Sendable () -> Date = Date.init,
        persistenceURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.now = now
        self.persistenceURL = persistenceURL
        self.fileManager = fileManager
        self.testProbe = nil
        self.afterAttemptAdmission = nil
    }

    init(
        now: @escaping @Sendable () -> Date = Date.init,
        persistenceURL: URL? = nil,
        fileManager: FileManager = .default,
        testProbe: ProviderRequestGateTestProbe,
        afterAttemptAdmission: (@Sendable () async -> Void)? = nil
    ) {
        self.now = now
        self.persistenceURL = persistenceURL
        self.fileManager = fileManager
        self.testProbe = testProbe
        self.afterAttemptAdmission = afterAttemptAdmission
    }

    public static func identityHash(_ identity: String) -> String {
        let digest = SHA256.hash(data: Data(identity.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func invalidate(providerIdentity: String, generation: UInt64) async {
        await invalidate(
            providerIdentity: providerIdentity,
            expectedGeneration: generation,
            newGeneration: generation &+ 1
        )
    }

    func invalidate(
        providerIdentity: String,
        expectedGeneration: UInt64,
        newGeneration: UInt64
    ) async {
        let key = Self.identityHash(providerIdentity)
        loadPersistenceIfNeeded(identityHash: key, generation: newGeneration)
        var state = state(for: key)
        guard expectedGeneration >= state.generation else { return }

        let abortedCompletions = applyGenerationChange(
            for: key,
            state: &state,
            newGeneration: newGeneration
        )
        for completion in abortedCompletions {
            await completion.run()
        }
    }

    public func cooldownDeadline(
        providerIdentity: String,
        generation: UInt64,
        lane: ProviderRequestLane = .interactive
    ) -> Date? {
        let key = Self.identityHash(providerIdentity)
        loadPersistenceIfNeeded(identityHash: key, generation: generation)
        var state = state(for: key)
        adoptPersistedGenerationIfNeeded(for: key, state: &state, generation: generation)
        guard state.generation <= generation else { return nil }
        if generation > state.generation {
            return nil
        }
        return Self.activeCooldown(in: state, lane: lane, at: now())?.deadline
    }

    func preflight(
        providerIdentity: String,
        generation: UInt64,
        lane: ProviderRequestLane = .interactive
    ) -> ProviderRequestGatePreflightState {
        testProbe?.recordPreflightCheck()
        let key = Self.identityHash(providerIdentity)
        loadPersistenceIfNeeded(identityHash: key, generation: generation)
        var state = state(for: key)
        adoptPersistedGenerationIfNeeded(for: key, state: &state, generation: generation)
        if generation < state.generation { return .staleGeneration }
        if generation > state.generation {
            scheduleAbortedCompletions(
                applyGenerationChange(for: key, state: &state, newGeneration: generation)
            )
        }
        if state.lanes[lane]?.inFlight == true { return .busy }
        if let active = Self.activeCooldown(in: state, lane: lane, at: now()) {
            return .cooldown(
                deadline: active.deadline,
                failureClass: active.failureClass
            )
        }
        return .available
    }

    public func waitForAvailability(
        providerIdentity: String,
        generation: UInt64,
        lane: ProviderRequestLane = .interactive
    ) async {
        let key = Self.identityHash(providerIdentity)
        let laneKey = LaneKey(identityHash: key, lane: lane)
        while !Task.isCancelled {
            loadPersistenceIfNeeded(identityHash: key, generation: generation)
            var state = state(for: key)
            adoptPersistedGenerationIfNeeded(for: key, state: &state, generation: generation)
            if generation < state.generation {
                return
            }
            let laneInFlight = state.lanes[lane]?.inFlight == true
            if generation > state.generation {
                if !laneInFlight {
                    return
                }
            } else if !laneInFlight && Self.activeCooldown(in: state, lane: lane, at: now()) == nil {
                return
            }
            let waiterID = UUID()
            await withTaskCancellationHandler(operation: {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    registerAvailabilityWaiter(
                        continuation,
                        for: laneKey,
                        id: waiterID,
                        generation: generation
                    )
                }
            }, onCancel: {
                Task { await self.cancelAvailabilityWaiter(for: laneKey, id: waiterID) }
            })
        }
    }

    public func execute<T: Sendable>(
        providerIdentity: String,
        generation: UInt64,
        lane: ProviderRequestLane = .interactive,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let fence = ProviderRequestAttemptFence()
        let completion = ProviderRequestAttemptCompletion(callback: {})
        let attempt = try beginAttempt(
            providerIdentity: providerIdentity,
            generation: generation,
            lane: lane,
            fence: fence,
            completion: completion
        )
        return try await withTaskCancellationHandler {
            do {
                await afterAttemptAdmission?()
                try Task.checkCancellation()
                switch attempt.fence.beginTransport() {
                case .started:
                    break
                case .abortedByInvalidation:
                    throw ProviderRequestGateError.staleGeneration
                case .abortedByCancellation, .unavailable:
                    throw CancellationError()
                }
                return try await perform(attempt: attempt, operation: operation)
            } catch {
                if Self.isCancellation(error) {
                    if attempt.fence.abortBeforeTransportIfPossible() {
                        abortAttempt(attempt)
                    }
                }
                throw error
            }
        } onCancel: {
            guard attempt.fence.abortBeforeTransportIfPossible() else { return }
            Task { await self.abortAttempt(attempt) }
        }
    }

    func executeWithHardTimeout<T: Sendable>(
        providerIdentity: String,
        generation: UInt64,
        lane: ProviderRequestLane = .interactive,
        timeoutNanoseconds: UInt64,
        onAttemptCompletion: @escaping @Sendable () async -> Void = {},
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let completion = ProviderRequestAttemptCompletion(callback: onAttemptCompletion)
        let fence = ProviderRequestAttemptFence()
        let attempt: Attempt
        do {
            attempt = try beginAttempt(
                providerIdentity: providerIdentity,
                generation: generation,
                lane: lane,
                fence: fence,
                completion: completion
            )
        } catch {
            await completion.run()
            throw error
        }
        let afterAttemptAdmission = self.afterAttemptAdmission
        let testProbe = self.testProbe
        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                return try await withTimeout(
                    nanoseconds: timeoutNanoseconds,
                    onTimeout: { claimTimeout in
                        guard let ownership = try await self.recordTimeout(
                            for: attempt,
                            claimingTimeout: claimTimeout
                        ) else { return false }
                        if case .beforeTransport = ownership {
                            await completion.run()
                        }
                        return true
                    }
                ) {
                    await afterAttemptAdmission?()
                    switch attempt.fence.beginTransport() {
                    case .started:
                        break
                    case .abortedByInvalidation:
                        testProbe?.recordRejectedTransportStart()
                        await completion.run()
                        throw ProviderRequestGateError.staleGeneration
                    case .abortedByCancellation, .unavailable:
                        testProbe?.recordRejectedTransportStart()
                        throw CancellationError()
                    }
                    do {
                        let value = try await self.perform(attempt: attempt, operation: operation)
                        await completion.run()
                        return value
                    } catch {
                        await completion.run()
                        throw error
                    }
                }
            } catch {
                if Self.isCancellation(error) {
                    if attempt.fence.abortBeforeTransportIfPossible() {
                        abortAttempt(attempt)
                        await completion.run()
                    }
                }
                throw error
            }
        } onCancel: {
            guard attempt.fence.abortBeforeTransportIfPossible() else { return }
            Task {
                await self.abortAttempt(attempt)
                await completion.run()
            }
        }
    }

    private func beginAttempt(
        providerIdentity: String,
        generation: UInt64,
        lane: ProviderRequestLane,
        fence: ProviderRequestAttemptFence,
        completion: ProviderRequestAttemptCompletion
    ) throws -> Attempt {
        let key = Self.identityHash(providerIdentity)
        loadPersistenceIfNeeded(identityHash: key, generation: generation)
        var state = state(for: key)
        adoptPersistedGenerationIfNeeded(for: key, state: &state, generation: generation)
        if generation < state.generation { throw ProviderRequestGateError.staleGeneration }
        if generation > state.generation {
            scheduleAbortedCompletions(
                applyGenerationChange(for: key, state: &state, newGeneration: generation)
            )
        }
        var laneState = state.lanes[lane, default: LaneState()]
        if laneState.inFlight { throw ProviderRequestGateError.busy }
        if let active = Self.activeCooldown(in: state, lane: lane, at: now()) {
            throw ProviderRequestGateError.cooldown(
                deadline: active.deadline,
                failureClass: active.failureClass
            )
        }
        let attempt = Attempt(
            id: UUID(),
            identityHash: key,
            lane: lane,
            generation: generation,
            fence: fence,
            completion: completion
        )
        laneState.activeAttemptID = attempt.id
        laneState.timedOutAttemptID = nil
        state.lanes[lane] = laneState
        states[key] = state
        activeAttempts[attempt.laneKey] = attempt
        testProbe?.recordAttemptAdmission()
        return attempt
    }

    private func perform<T: Sendable>(
        attempt: Attempt,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        if var currentState = states[attempt.identityHash],
           currentState.generation != attempt.generation {
            if var laneState = currentState.lanes[attempt.lane],
               laneState.activeAttemptID == attempt.id {
                laneState.activeAttemptID = nil
                if laneState.timedOutAttemptID == attempt.id {
                    laneState.timedOutAttemptID = nil
                }
                currentState.lanes[attempt.lane] = laneState
                states[attempt.identityHash] = currentState
                removeActiveAttemptIfMatching(attempt)
                resumeAvailabilityWaiters(for: attempt.laneKey)
            }
            testProbe?.recordRejectedTransportStart()
            throw ProviderRequestGateError.staleGeneration
        }
        let result: Result<T, Error>
        do {
            result = .success(try await operation())
        } catch {
            result = .failure(error)
        }
        switch result {
        case .success(let value):
            return try finishSuccess(value, attempt: attempt)
        case .failure(let error):
            throw finishFailure(error, attempt: attempt)
        }
    }

    private func applyGenerationChange(
        for key: String,
        state: inout IdentityState,
        newGeneration: UInt64
    ) -> [ProviderRequestAttemptCompletion] {
        var abortedCompletions: [ProviderRequestAttemptCompletion] = []
        for lane in ProviderRequestLane.allCases {
            let laneKey = LaneKey(identityHash: key, lane: lane)
            if let activeAttempt = activeAttempts[laneKey] {
                var laneState = state.lanes[lane, default: LaneState()]
                if let completion = closePreTransportAttemptIfMatching(
                    activeAttempt,
                    laneState: &laneState,
                    reason: .invalidation
                ) {
                    abortedCompletions.append(completion)
                }
                state.lanes[lane] = laneState
            }
        }
        Self.resetForGenerationChange(&state, newGeneration: newGeneration)
        states[key] = state
        clearAllPersistedEntries(for: key)
        resumeAllAvailabilityWaiters(for: key)
        return abortedCompletions
    }

    private func scheduleAbortedCompletions(_ completions: [ProviderRequestAttemptCompletion]) {
        guard !completions.isEmpty else { return }
        Task.detached {
            for completion in completions {
                await completion.run()
            }
        }
    }

    private func closePreTransportAttemptIfMatching(
        _ attempt: Attempt,
        laneState: inout LaneState,
        reason: ProviderRequestAttemptAbortReason
    ) -> ProviderRequestAttemptCompletion? {
        guard laneState.activeAttemptID == attempt.id,
              activeAttempts[attempt.laneKey]?.id == attempt.id,
              attempt.fence.abortBeforeTransportIfPossible(reason: reason) else { return nil }
        laneState.activeAttemptID = nil
        if laneState.timedOutAttemptID == attempt.id {
            laneState.timedOutAttemptID = nil
        }
        activeAttempts[attempt.laneKey] = nil
        return attempt.completion
    }

    private func removeActiveAttemptIfMatching(_ attempt: Attempt) {
        guard activeAttempts[attempt.laneKey]?.id == attempt.id else { return }
        activeAttempts[attempt.laneKey] = nil
    }

    private func abortAttempt(_ attempt: Attempt) {
        var state = states[attempt.identityHash, default: IdentityState()]
        var laneState = state.lanes[attempt.lane, default: LaneState()]
        guard laneState.timedOutAttemptID != attempt.id else { return }
        guard closePreTransportAttemptIfMatching(attempt, laneState: &laneState, reason: .cancellation) != nil else { return }
        state.lanes[attempt.lane] = laneState
        states[attempt.identityHash] = state
        resumeAvailabilityWaiters(for: attempt.laneKey)
    }

    private func recordTimeout(
        for attempt: Attempt,
        claimingTimeout: @Sendable () -> Bool
    ) async throws -> ProviderRequestTimeoutOwnership? {
        var state = states[attempt.identityHash, default: IdentityState()]
        var laneState = state.lanes[attempt.lane, default: LaneState()]
        guard state.generation == attempt.generation else {
            let completion = closePreTransportAttemptIfMatching(
                attempt,
                laneState: &laneState,
                reason: .invalidation
            )
            if completion != nil {
                state.lanes[attempt.lane] = laneState
                states[attempt.identityHash] = state
                resumeAvailabilityWaiters(for: attempt.laneKey)
            }
            await completion?.run()
            throw ProviderRequestGateError.staleGeneration
        }
        guard laneState.activeAttemptID == attempt.id else { return nil }
        guard laneState.timedOutAttemptID != attempt.id,
              let ownership = attempt.fence.claimTimeoutOwnership(claimingTimeout) else { return nil }

        let currentDate = now()
        let updatedCooldown = Self.applyFailure(
            to: &state,
            lane: attempt.lane,
            failureClass: .timeout,
            retryAfter: nil,
            now: currentDate
        )
        laneState = state.lanes[attempt.lane, default: LaneState()]
        switch ownership {
        case .beforeTransport:
            laneState.activeAttemptID = nil
            laneState.timedOutAttemptID = nil
            removeActiveAttemptIfMatching(attempt)
        case .transportStarted:
            laneState.timedOutAttemptID = attempt.id
        }
        state.lanes[attempt.lane] = laneState
        states[attempt.identityHash] = state
        if updatedCooldown {
            persist(state, for: attempt.identityHash, lane: attempt.lane)
        }
        if case .beforeTransport = ownership {
            resumeAvailabilityWaiters(for: attempt.laneKey)
        }
        return ownership
    }

    private func finishSuccess<T: Sendable>(_ value: T, attempt: Attempt) throws -> T {
        var state = states[attempt.identityHash, default: IdentityState()]
        var laneState = state.lanes[attempt.lane, default: LaneState()]
        guard laneState.activeAttemptID == attempt.id else {
            throw ProviderRequestGateError.staleGeneration
        }
        laneState.activeAttemptID = nil
        removeActiveAttemptIfMatching(attempt)
        let timedOut = laneState.timedOutAttemptID == attempt.id
        laneState.timedOutAttemptID = nil
        state.lanes[attempt.lane] = laneState
        guard state.generation == attempt.generation else {
            states[attempt.identityHash] = state
            resumeAvailabilityWaiters(for: attempt.laneKey)
            throw ProviderRequestGateError.staleGeneration
        }
        if timedOut {
            states[attempt.identityHash] = state
            resumeAvailabilityWaiters(for: attempt.laneKey)
            throw TimeoutError()
        }

        let currentDate = now()
        laneState.consecutiveRetryableFailures = 0
        laneState.cooldownUntil = nil
        laneState.failureClass = nil
        state.lanes[attempt.lane] = laneState
        clearPersistedEntry(for: PersistedEntryKey(identityHash: attempt.identityHash, lane: attempt.lane))

        let hasActiveSharedCooldown = state.sharedCooldownUntil.map { $0 > currentDate } ?? false
        if !hasActiveSharedCooldown {
            state.authFailureCount = 0
            state.rateLimitWithoutHintCount = 0
            state.rateLimitEscalationExpiresAt = nil
            state.sharedCooldownUntil = nil
            state.sharedFailureClass = nil
            clearPersistedEntry(for: PersistedEntryKey(identityHash: attempt.identityHash, lane: nil))
        }
        states[attempt.identityHash] = state
        if hasActiveSharedCooldown {
            resumeAvailabilityWaiters(for: attempt.laneKey)
        } else {
            resumeAllAvailabilityWaiters(for: attempt.identityHash)
        }
        return value
    }

    private func finishFailure(_ error: Error, attempt: Attempt) -> Error {
        var state = states[attempt.identityHash, default: IdentityState()]
        var laneState = state.lanes[attempt.lane, default: LaneState()]
        guard laneState.activeAttemptID == attempt.id else {
            return ProviderRequestGateError.staleGeneration
        }
        laneState.activeAttemptID = nil
        removeActiveAttemptIfMatching(attempt)
        let timedOut = laneState.timedOutAttemptID == attempt.id
        laneState.timedOutAttemptID = nil
        state.lanes[attempt.lane] = laneState
        if state.generation != attempt.generation {
            states[attempt.identityHash] = state
            resumeAvailabilityWaiters(for: attempt.laneKey)
            return ProviderRequestGateError.staleGeneration
        }
        if timedOut {
            states[attempt.identityHash] = state
            resumeAvailabilityWaiters(for: attempt.laneKey)
            return TimeoutError()
        }
        if Task.isCancelled || Self.isCancellation(error) || Self.isStale(error) {
            states[attempt.identityHash] = state
            resumeAvailabilityWaiters(for: attempt.laneKey)
            return error
        }
        if error is ProviderRequestBudgetError {
            states[attempt.identityHash] = state
            resumeAvailabilityWaiters(for: attempt.laneKey)
            return error
        }
        let failureClass = Self.classify(error)
        let currentDate = now()
        let updatedCooldown = Self.applyFailure(
            to: &state,
            lane: attempt.lane,
            failureClass: failureClass,
            retryAfter: (error as? ProviderRateLimitError)?.retryAfterSeconds,
            now: currentDate
        )
        states[attempt.identityHash] = state
        if failureClass == .invalidOutput {
            emitInvalidOutputDiagnostic(
                identityHash: attempt.identityHash,
                generation: state.generation,
                lane: attempt.lane,
                count: state.invalidOutputCount
            )
        }
        if updatedCooldown {
            persist(state, for: attempt.identityHash, lane: attempt.lane)
        }
        resumeAvailabilityWaiters(for: attempt.laneKey)
        return error
    }

    public func recordFailure(
        providerIdentity: String,
        generation: UInt64,
        lane: ProviderRequestLane = .interactive,
        failure: Error,
        forcedClass: ProviderRequestFailureClass? = nil
    ) {
        guard !(failure is ProviderRequestBudgetError),
              !Self.isCancellation(failure),
              !Self.isStale(failure) else {
            return
        }
        let key = Self.identityHash(providerIdentity)
        loadPersistenceIfNeeded(identityHash: key, generation: generation)
        var state = state(for: key)
        adoptPersistedGenerationIfNeeded(for: key, state: &state, generation: generation)
        guard state.generation <= generation else { return }
        if generation > state.generation {
            scheduleAbortedCompletions(
                applyGenerationChange(for: key, state: &state, newGeneration: generation)
            )
        }
        let failureClass = forcedClass ?? Self.classify(failure)
        let updatedCooldown = Self.applyFailure(
            to: &state,
            lane: lane,
            failureClass: failureClass,
            retryAfter: (failure as? ProviderRateLimitError)?.retryAfterSeconds,
            now: now()
        )
        states[key] = state
        if failureClass == .invalidOutput {
            emitInvalidOutputDiagnostic(
                identityHash: key,
                generation: state.generation,
                lane: lane,
                count: state.invalidOutputCount
            )
        }
        if updatedCooldown {
            persist(state, for: key, lane: lane)
        }
        resumeAvailabilityWaiters(for: LaneKey(identityHash: key, lane: lane))
    }

    private static func resetForGenerationChange(
        _ state: inout IdentityState,
        newGeneration: UInt64
    ) {
        state.generation = newGeneration
        state.authFailureCount = 0
        state.invalidOutputCount = 0
        state.rateLimitWithoutHintCount = 0
        state.rateLimitEscalationExpiresAt = nil
        state.sharedCooldownUntil = nil
        state.sharedFailureClass = nil
        for lane in ProviderRequestLane.allCases {
            if var laneState = state.lanes[lane] {
                laneState.timedOutAttemptID = nil
                laneState.consecutiveRetryableFailures = 0
                laneState.cooldownUntil = nil
                laneState.failureClass = nil
                state.lanes[lane] = laneState
            }
        }
    }

    private static func activeCooldown(
        in state: IdentityState,
        lane: ProviderRequestLane,
        at now: Date
    ) -> (deadline: Date, failureClass: ProviderRequestFailureClass)? {
        let shared: (deadline: Date, failureClass: ProviderRequestFailureClass)?
        if let deadline = state.sharedCooldownUntil, deadline > now {
            shared = (deadline, state.sharedFailureClass ?? .rateLimit)
        } else {
            shared = nil
        }

        let laneCooldown: (deadline: Date, failureClass: ProviderRequestFailureClass)?
        if let laneState = state.lanes[lane],
           let deadline = laneState.cooldownUntil,
           deadline > now {
            laneCooldown = (deadline, laneState.failureClass ?? .transport)
        } else {
            laneCooldown = nil
        }

        switch (shared, laneCooldown) {
        case (nil, nil):
            return nil
        case (let shared?, nil):
            return shared
        case (nil, let laneCooldown?):
            return laneCooldown
        case (let shared?, let laneCooldown?):
            return shared.deadline >= laneCooldown.deadline ? shared : laneCooldown
        }
    }

    @discardableResult
    private static func applyFailure(
        to state: inout IdentityState,
        lane: ProviderRequestLane,
        failureClass: ProviderRequestFailureClass,
        retryAfter: TimeInterval?,
        now: Date
    ) -> Bool {
        if let escalationExpiresAt = state.rateLimitEscalationExpiresAt,
           now >= escalationExpiresAt {
            state.rateLimitWithoutHintCount = 0
            state.rateLimitEscalationExpiresAt = nil
        }

        switch failureClass {
        case .invalidOutput:
            state.invalidOutputCount = min(1_000, state.invalidOutputCount + 1)
            return false

        case .localCommit:
            return false

        case .rateLimit:
            state.authFailureCount = 0
            let hasValidRateLimitHint = retryAfter.map { $0.isFinite && $0 >= 0 } ?? false
            let delay: TimeInterval
            if hasValidRateLimitHint, let retryAfter {
                state.rateLimitWithoutHintCount = 0
                state.rateLimitEscalationExpiresAt = nil
                delay = min(maximumCooldownInterval, max(minimumRateLimitHintInterval, retryAfter))
            } else {
                state.rateLimitWithoutHintCount = min(
                    rateLimitWithoutHintBackoff.count,
                    state.rateLimitWithoutHintCount + 1
                )
                let index = min(
                    rateLimitWithoutHintBackoff.count - 1,
                    max(0, state.rateLimitWithoutHintCount - 1)
                )
                delay = rateLimitWithoutHintBackoff[index]
            }
            let candidateDeadline = now.addingTimeInterval(delay)
            let effectiveDeadline: Date
            if let existing = state.sharedCooldownUntil,
               existing > now,
               existing > candidateDeadline {
                effectiveDeadline = existing
            } else {
                effectiveDeadline = candidateDeadline
                state.sharedFailureClass = .rateLimit
            }
            state.sharedCooldownUntil = effectiveDeadline
            if !hasValidRateLimitHint {
                let candidateEscalationExpiry = effectiveDeadline.addingTimeInterval(
                    rateLimitWithoutHintDecayWindow
                )
                if let existingExpiry = state.rateLimitEscalationExpiresAt,
                   existingExpiry > candidateEscalationExpiry {
                    state.rateLimitEscalationExpiresAt = existingExpiry
                } else {
                    state.rateLimitEscalationExpiresAt = candidateEscalationExpiry
                }
            }
            return true

        case .auth:
            state.rateLimitWithoutHintCount = 0
            state.rateLimitEscalationExpiresAt = nil
            state.authFailureCount = min(16, state.authFailureCount + 1)
            guard state.authFailureCount >= authFailureThreshold else {
                return false
            }
            let deadline = now.addingTimeInterval(authCooldownInterval)
            if state.sharedCooldownUntil == nil || (state.sharedCooldownUntil ?? .distantPast) <= deadline {
                state.sharedFailureClass = .auth
                state.sharedCooldownUntil = deadline
            }
            return true

        case .timeout, .server5xx, .transport:
            state.rateLimitWithoutHintCount = 0
            state.rateLimitEscalationExpiresAt = nil
            var laneState = state.lanes[lane, default: LaneState()]
            laneState.consecutiveRetryableFailures = min(16, laneState.consecutiveRetryableFailures + 1)
            guard laneState.consecutiveRetryableFailures >= retryableFailureThreshold else {
                state.lanes[lane] = laneState
                return false
            }
            let index = min(
                retryableBackoff.count - 1,
                laneState.consecutiveRetryableFailures - retryableFailureThreshold
            )
            let candidateDeadline = now.addingTimeInterval(retryableBackoff[index])
            if let existing = laneState.cooldownUntil,
               existing > now,
               existing > candidateDeadline {
                laneState.cooldownUntil = existing
            } else {
                laneState.failureClass = failureClass
                laneState.cooldownUntil = candidateDeadline
            }
            state.lanes[lane] = laneState
            return true
        }
    }

    private static func classify(_ error: Error) -> ProviderRequestFailureClass {
        if error is TimeoutError { return .timeout }
        if error is EnvironmentDocumentError { return .invalidOutput }
        if let rateLimit = error as? ProviderRateLimitError, rateLimit.statusCode == 429 {
            return .rateLimit
        }
        if case ProviderError.httpStatus(let status, _) = error {
            if status == 429 { return .rateLimit }
            if status == 401 || status == 403 { return .auth }
            if (500...599).contains(status) { return .server5xx }
            return .transport
        }
        if case ProviderError.missingAPIKey = error { return .auth }
        if case ProviderError.invalidResponse = error { return .invalidOutput }
        return .transport
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    private static func isStale(_ error: Error) -> Bool {
        if error is ProviderRuntimeRegistryError { return true }
        guard let error = error as? ProviderRequestGateError else { return false }
        if case .staleGeneration = error { return true }
        return false
    }

    private static func defaultPersistenceURL() -> URL {
        AIUserDirectory.defaultDirectory().rootURL.appendingPathComponent("provider-request-gate.json")
    }

    private func hasAnyPersistedEntry(for identityHash: String) -> Bool {
        if persistedEntries[PersistedEntryKey(identityHash: identityHash, lane: nil)] != nil {
            return true
        }
        return ProviderRequestLane.allCases.contains { lane in
            persistedEntries[PersistedEntryKey(identityHash: identityHash, lane: lane)] != nil
        }
    }

    private func adoptPersistedGenerationIfNeeded(
        for key: String,
        state: inout IdentityState,
        generation: UInt64
    ) {
        if states[key] == nil, hasAnyPersistedEntry(for: key) {
            state.generation = generation
            states[key] = state
        }
    }

    private func state(for key: String) -> IdentityState {
        var state = states[key, default: IdentityState()]
        let currentDate = now()
        var mutated = false

        if let deadline = state.sharedCooldownUntil {
            if let bounded = Self.boundedCooldownDeadline(deadline, relativeTo: currentDate) {
                if bounded != deadline {
                    state.sharedCooldownUntil = bounded
                    mutated = true
                }
            } else {
                state.sharedCooldownUntil = nil
                state.sharedFailureClass = nil
                mutated = true
                clearPersistedEntry(for: PersistedEntryKey(identityHash: key, lane: nil))
            }
        }
        if let escalationExpiresAt = state.rateLimitEscalationExpiresAt {
            let maxEscalationInterval = Self.maximumCooldownInterval + Self.rateLimitWithoutHintDecayWindow
            if let bounded = Self.boundedCooldownDeadline(
                escalationExpiresAt,
                relativeTo: currentDate,
                maximumInterval: maxEscalationInterval
            ) {
                if bounded != escalationExpiresAt {
                    state.rateLimitEscalationExpiresAt = bounded
                    mutated = true
                }
            } else {
                state.rateLimitWithoutHintCount = 0
                state.rateLimitEscalationExpiresAt = nil
                mutated = true
            }
        }
        for lane in ProviderRequestLane.allCases {
            guard var laneState = state.lanes[lane], let deadline = laneState.cooldownUntil else {
                continue
            }
            if let bounded = Self.boundedCooldownDeadline(deadline, relativeTo: currentDate) {
                if bounded != deadline {
                    laneState.cooldownUntil = bounded
                    state.lanes[lane] = laneState
                    mutated = true
                }
            } else {
                laneState.cooldownUntil = nil
                laneState.failureClass = nil
                state.lanes[lane] = laneState
                mutated = true
                clearPersistedEntry(for: PersistedEntryKey(identityHash: key, lane: lane))
            }
        }

        let sharedKey = PersistedEntryKey(identityHash: key, lane: nil)
        if state.sharedCooldownUntil == nil, let persisted = persistedEntries[sharedKey] {
            if let bounded = Self.boundedCooldownDeadline(persisted.deadline, relativeTo: currentDate) {
                state.sharedCooldownUntil = bounded
                state.sharedFailureClass = persisted.failureClass
                if persisted.failureClass == .rateLimit {
                    let count = persisted.rateLimitWithoutHintCount ?? 0
                    state.rateLimitWithoutHintCount = count
                    if count > 0 {
                        state.rateLimitEscalationExpiresAt = bounded.addingTimeInterval(
                            Self.rateLimitWithoutHintDecayWindow
                        )
                    }
                } else if persisted.failureClass == .auth {
                    state.authFailureCount = max(state.authFailureCount, persisted.failureCount)
                }
            } else {
                clearPersistedEntry(for: sharedKey)
            }
        }

        for lane in ProviderRequestLane.allCases {
            let lanePersistedKey = PersistedEntryKey(identityHash: key, lane: lane)
            if state.lanes[lane]?.cooldownUntil == nil,
               let persisted = persistedEntries[lanePersistedKey] {
                if let bounded = Self.boundedCooldownDeadline(persisted.deadline, relativeTo: currentDate) {
                    var laneState = state.lanes[lane, default: LaneState()]
                    laneState.cooldownUntil = bounded
                    laneState.failureClass = persisted.failureClass
                    laneState.consecutiveRetryableFailures = max(
                        laneState.consecutiveRetryableFailures,
                        persisted.failureCount
                    )
                    state.lanes[lane] = laneState
                } else {
                    clearPersistedEntry(for: lanePersistedKey)
                }
            }
        }

        if mutated {
            states[key] = state
        }
        return state
    }

    private func loadPersistenceIfNeeded(
        identityHash: String? = nil,
        generation: UInt64? = nil
    ) {
        guard !persistenceLoaded else { return }
        persistenceLoaded = true
        guard let persistenceURL else { return }

        do {
            let loaded = try readPersistedState(at: persistenceURL)
            persistedEntries = loaded.entries
            if loaded.needsRewrite {
                writePersistedStateBestEffort(
                    identityHash: identityHash,
                    generation: generation
                )
            }
        } catch {
            persistedEntries = [:]
            bestEffortRemoveCorruptPersistenceFile(at: persistenceURL)
            testProbe?.recordPersistenceReset()
            emitPersistenceResetDiagnostic(
                reason: "load_failed",
                identityHash: identityHash,
                generation: generation
            )
        }
    }

    private func readPersistedState(at persistenceURL: URL) throws -> LoadedPersistedState {
        do {
            let attributes = try fileManager.attributesOfItem(atPath: persistenceURL.path)
            guard (attributes[.type] as? FileAttributeType) == .typeRegular else {
                throw CocoaError(.fileReadCorruptFile)
            }
        } catch {
            if isStorageNoSuchFileError(error) {
                return LoadedPersistedState(entries: [:], needsRewrite: false)
            }
            throw error
        }

        let data = try boundedData(
            at: persistenceURL,
            limit: Self.maximumPersistenceByteCount
        )
        let decoded = try JSONDecoder().decode(PersistedState.self, from: data)
        let currentDate = now()
        var validEntries: [PersistedEntryKey: PersistedEntry] = [:]
        var needsRewrite = false

        for rawEntry in decoded.entries {
            var entry = rawEntry
            let rateLimitWithoutHintCount = entry.rateLimitWithoutHintCount ?? 0
            guard entry.identityHash.count == 64,
                  entry.identityHash.allSatisfy(\.isHexDigit),
                  entry.failureCount >= 1,
                  entry.failureCount <= 16,
                  rateLimitWithoutHintCount >= 0,
                  rateLimitWithoutHintCount <= Self.rateLimitWithoutHintBackoff.count,
                  rateLimitWithoutHintCount == 0 || entry.failureClass == .rateLimit else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let interval = entry.deadline.timeIntervalSince(currentDate)
            guard interval.isFinite else {
                throw CocoaError(.fileReadCorruptFile)
            }

            // Never honor non-cooldown classes from older caches.
            if entry.failureClass == .invalidOutput || entry.failureClass == .localCommit {
                needsRewrite = true
                continue
            }

            // Drop expired cooldowns cleanly so stale backoffs never linger across restarts.
            guard interval > 0 else {
                needsRewrite = true
                continue
            }

            let normalizedLane: ProviderRequestLane?
            switch entry.failureClass {
            case .rateLimit, .auth:
                normalizedLane = nil
            case .timeout, .server5xx, .transport:
                normalizedLane = entry.lane ?? .interactive
            case .invalidOutput, .localCommit:
                continue
            }
            if entry.lane != normalizedLane {
                entry.lane = normalizedLane
                needsRewrite = true
            }

            let entryKey = PersistedEntryKey(
                identityHash: entry.identityHash,
                lane: normalizedLane
            )
            guard validEntries[entryKey] == nil else {
                throw CocoaError(.fileReadCorruptFile)
            }

            let boundedDeadline = interval <= Self.maximumCooldownInterval
                ? entry.deadline
                : currentDate.addingTimeInterval(Self.maximumCooldownInterval)
            if boundedDeadline != entry.deadline {
                entry.deadline = boundedDeadline
                needsRewrite = true
            }
            validEntries[entryKey] = entry
        }

        return LoadedPersistedState(
            entries: validEntries,
            needsRewrite: needsRewrite
                || validEntries.count != decoded.entries.count
                || validEntries.isEmpty
                || validEntries.count > Self.maximumPersistedEntryCount
        )
    }

    private func persist(
        _ state: IdentityState,
        for key: String,
        lane: ProviderRequestLane
    ) {
        let currentDate = now()

        let sharedKey = PersistedEntryKey(identityHash: key, lane: nil)
        if let sharedClass = state.sharedFailureClass,
           (sharedClass == .rateLimit || sharedClass == .auth),
           let sharedDeadline = state.sharedCooldownUntil.flatMap({
               Self.boundedCooldownDeadline($0, relativeTo: currentDate)
           }) {
            let count = sharedClass == .auth
                ? max(1, state.authFailureCount)
                : max(1, state.rateLimitWithoutHintCount)
            persistedEntries[sharedKey] = PersistedEntry(
                identityHash: key,
                lane: nil,
                deadline: sharedDeadline,
                failureClass: sharedClass,
                failureCount: min(16, count),
                rateLimitWithoutHintCount: sharedClass == .rateLimit && state.rateLimitWithoutHintCount > 0
                    ? state.rateLimitWithoutHintCount
                    : nil
            )
        } else {
            persistedEntries.removeValue(forKey: sharedKey)
        }

        let laneKey = PersistedEntryKey(identityHash: key, lane: lane)
        if let laneState = state.lanes[lane],
           let laneClass = laneState.failureClass,
           (laneClass == .timeout || laneClass == .server5xx || laneClass == .transport),
           let laneDeadline = laneState.cooldownUntil.flatMap({
               Self.boundedCooldownDeadline($0, relativeTo: currentDate)
           }) {
            persistedEntries[laneKey] = PersistedEntry(
                identityHash: key,
                lane: lane,
                deadline: laneDeadline,
                failureClass: laneClass,
                failureCount: min(16, max(1, laneState.consecutiveRetryableFailures)),
                rateLimitWithoutHintCount: nil
            )
        } else {
            persistedEntries.removeValue(forKey: laneKey)
        }

        writePersistedStateBestEffort(identityHash: key, generation: state.generation)
    }

    private func clearPersistedEntry(for entryKey: PersistedEntryKey) {
        guard persistedEntries.removeValue(forKey: entryKey) != nil else { return }
        writePersistedStateBestEffort(
            identityHash: entryKey.identityHash,
            generation: states[entryKey.identityHash]?.generation
        )
    }

    private func clearAllPersistedEntries(for identityHash: String) {
        var removedAny = persistedEntries.removeValue(
            forKey: PersistedEntryKey(identityHash: identityHash, lane: nil)
        ) != nil
        for lane in ProviderRequestLane.allCases {
            if persistedEntries.removeValue(
                forKey: PersistedEntryKey(identityHash: identityHash, lane: lane)
            ) != nil {
                removedAny = true
            }
        }
        guard removedAny else { return }
        writePersistedStateBestEffort(
            identityHash: identityHash,
            generation: states[identityHash]?.generation
        )
    }

    private func writePersistedStateBestEffort(
        identityHash: String?,
        generation: UInt64?
    ) {
        guard let persistenceURL else { return }
        do {
            try writePersistedState(to: persistenceURL)
        } catch {
            testProbe?.recordPersistenceWriteFailure()
            emitPersistenceResetDiagnostic(
                reason: "write_failed",
                identityHash: identityHash,
                generation: generation
            )
        }
    }

    private func writePersistedState(to persistenceURL: URL) throws {
        let currentDate = now()
        var entries = persistedEntries.values
            .compactMap { entry -> PersistedEntry? in
                let rateLimitWithoutHintCount = entry.rateLimitWithoutHintCount ?? 0
                guard let boundedDeadline = Self.boundedCooldownDeadline(
                    entry.deadline,
                    relativeTo: currentDate
                ),
                      entry.identityHash.count == 64,
                      entry.identityHash.allSatisfy(\.isHexDigit),
                      entry.failureCount >= 1,
                      entry.failureCount <= 16,
                      rateLimitWithoutHintCount >= 0,
                      rateLimitWithoutHintCount <= Self.rateLimitWithoutHintBackoff.count,
                      rateLimitWithoutHintCount == 0 || entry.failureClass == .rateLimit else {
                    return nil
                }
                var normalized = entry
                normalized.deadline = boundedDeadline
                return normalized
            }
            .sorted {
                if $0.deadline != $1.deadline { return $0.deadline > $1.deadline }
                if $0.identityHash != $1.identityHash { return $0.identityHash < $1.identityHash }
                return ($0.lane?.rawValue ?? "") < ($1.lane?.rawValue ?? "")
            }

        if entries.count > Self.maximumPersistedEntryCount {
            entries.removeLast(entries.count - Self.maximumPersistedEntryCount)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(PersistedState(entries: entries))
        while data.count > Self.maximumPersistenceByteCount, !entries.isEmpty {
            entries.removeLast()
            data = try encoder.encode(PersistedState(entries: entries))
        }
        persistedEntries = Dictionary(
            uniqueKeysWithValues: entries.map {
                (PersistedEntryKey(identityHash: $0.identityHash, lane: $0.lane), $0)
            }
        )
        if entries.isEmpty {
            do {
                let attributes = try fileManager.attributesOfItem(atPath: persistenceURL.path)
                guard (attributes[.type] as? FileAttributeType) == .typeRegular else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try fileManager.removeItem(at: persistenceURL)
            } catch {
                guard isStorageNoSuchFileError(error) else { throw error }
            }
            return
        }
        guard data.count <= Self.maximumPersistenceByteCount else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try secureAtomicWrite(
            data,
            to: persistenceURL,
            fileManager: fileManager,
            beforeWrite: {
                if self.testProbe?.shouldFailWrite() == true {
                    throw CocoaError(.fileWriteUnknown)
                }
            },
            beforePermissions: {
                if self.testProbe?.shouldFailPermissionChange() == true {
                    throw CocoaError(.fileWriteNoPermission)
                }
            },
            beforeRename: {
                do {
                    let attributes = try self.fileManager.attributesOfItem(atPath: persistenceURL.path)
                    guard (attributes[.type] as? FileAttributeType) == .typeRegular else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                } catch {
                    guard isStorageNoSuchFileError(error) else { throw error }
                }
            }
        )
    }

    private func bestEffortRemoveCorruptPersistenceFile(at url: URL) {
        // unlink(2) safely removes regular files and symlinks without recursing into directories.
        _ = url.path.withCString { Darwin.unlink($0) }
    }

    private func emitPersistenceResetDiagnostic(
        reason: String,
        identityHash: String?,
        generation: UInt64?
    ) {
        let fingerprint = identityHash.map { String($0.prefix(12)) } ?? "-"
        Self.logger.notice(
            "stage=provider_gate_persistence_reset providerGeneration=\(generation ?? 0, privacy: .public) providerFingerprint=\(fingerprint, privacy: .public) reason=\(reason, privacy: .public)"
        )
    }

    private func emitInvalidOutputDiagnostic(
        identityHash: String,
        generation: UInt64,
        lane: ProviderRequestLane,
        count: Int
    ) {
        let fingerprint = String(identityHash.prefix(12))
        Self.logger.notice(
            "stage=provider_gate_invalid_output providerGeneration=\(generation, privacy: .public) providerFingerprint=\(fingerprint, privacy: .public) lane=\(lane.rawValue, privacy: .public) invalidOutputCount=\(count, privacy: .public)"
        )
    }

    private func boundedData(at url: URL, limit: Int) throws -> Data {
        if testProbe?.shouldFailRead() == true {
            throw CocoaError(.fileReadUnknown)
        }
        return try readBoundedData(at: url, limit: limit)
    }

    private static func nanoseconds(until deadline: Date, now: Date) -> UInt64 {
        let interval = deadline.timeIntervalSince(now)
        guard interval.isFinite, interval > 0 else { return 0 }
        let value = interval * 1_000_000_000
        guard value.isFinite, value < Double(UInt64.max) else {
            return UInt64.max
        }
        return UInt64(max(1, value.rounded(.up)))
    }

    private static func boundedCooldownDeadline(
        _ deadline: Date,
        relativeTo now: Date,
        maximumInterval: TimeInterval = maximumCooldownInterval
    ) -> Date? {
        let interval = deadline.timeIntervalSince(now)
        guard interval.isFinite, interval > 0 else { return nil }
        if interval <= maximumInterval {
            return deadline
        }
        return now.addingTimeInterval(maximumInterval)
    }

    private func registerAvailabilityWaiter(
        _ continuation: CheckedContinuation<Void, Never>,
        for laneKey: LaneKey,
        id: UUID,
        generation: UInt64
    ) {
        if Task.isCancelled {
            continuation.resume()
            return
        }
        var state = state(for: laneKey.identityHash)
        adoptPersistedGenerationIfNeeded(for: laneKey.identityHash, state: &state, generation: generation)
        if generation < state.generation {
            continuation.resume()
            return
        }
        let laneInFlight = state.lanes[laneKey.lane]?.inFlight == true
        if generation > state.generation {
            if !laneInFlight {
                continuation.resume()
                return
            }
            availabilityWaiters[laneKey, default: [:]][id] = AvailabilityWaiter(
                continuation: continuation,
                deadlineTask: nil
            )
            return
        }
        let currentDate = now()
        let activeCooldown = Self.activeCooldown(in: state, lane: laneKey.lane, at: currentDate)
        if !laneInFlight && activeCooldown == nil {
            continuation.resume()
            return
        }
        let deadlineTask: Task<Void, Never>?
        if !laneInFlight, let deadline = activeCooldown?.deadline, deadline > currentDate {
            let delay = Self.nanoseconds(until: deadline, now: currentDate)
            deadlineTask = Task { [weak self] in
                do {
                    try await Task.sleep(nanoseconds: delay)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                await self?.resumeAvailabilityWaiter(for: laneKey, id: id)
            }
        } else {
            deadlineTask = nil
        }
        availabilityWaiters[laneKey, default: [:]][id] = AvailabilityWaiter(
            continuation: continuation,
            deadlineTask: deadlineTask
        )
    }

    private func resumeAllAvailabilityWaiters(for identityHash: String) {
        for lane in ProviderRequestLane.allCases {
            resumeAvailabilityWaiters(for: LaneKey(identityHash: identityHash, lane: lane))
        }
    }

    private func resumeAvailabilityWaiters(for laneKey: LaneKey) {
        guard let waiterMap = availabilityWaiters.removeValue(forKey: laneKey) else { return }
        waiterMap.values.forEach {
            $0.deadlineTask?.cancel()
            $0.continuation.resume()
        }
    }

    private func resumeAvailabilityWaiter(for laneKey: LaneKey, id: UUID) {
        guard let waiter = availabilityWaiters[laneKey]?.removeValue(forKey: id) else { return }
        if availabilityWaiters[laneKey]?.isEmpty == true { availabilityWaiters[laneKey] = nil }
        waiter.deadlineTask?.cancel()
        waiter.continuation.resume()
    }

    private func cancelAvailabilityWaiter(for laneKey: LaneKey, id: UUID) {
        resumeAvailabilityWaiter(for: laneKey, id: id)
    }
}

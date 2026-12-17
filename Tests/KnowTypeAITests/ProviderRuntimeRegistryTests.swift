import Darwin
import Foundation
import Security
import XCTest
@testable import KnowTypeAI
import KnowTypeCore
@testable import KnowTypeProviders

final class ProviderRuntimeRegistryTests: XCTestCase {
    func testLeaseIncludesRevisionGenerationFingerprintAndProvider() async {
        let provider = NamedLLMProvider(name: "provider-a", responseText: "A result")
        let source = ProviderRuntimeTestSource(
            revision: 7,
            fingerprint: String(repeating: "a", count: 64),
            provider: provider
        )
        let registry = makeRegistry(source: source)

        let lease = await registry.leaseForEligibleDispatch()

        XCTAssertEqual(lease.revision, 7)
        XCTAssertEqual(lease.generation, 1)
        XCTAssertEqual(lease.fingerprint, String(repeating: "a", count: 64))
        XCTAssertEqual(lease.provider?.providerName, "provider-a")
    }

    func testRecommendationReloadsAtoBWithoutRestartAndClearsGenerationCache() async {
        let providerA = NamedLLMProvider(name: "provider-a", responseText: "A result")
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B result")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: providerA
        )
        let signal = TestProviderRevisionSignal()
        let registry = makeRegistry(source: source, signal: signal)
        let runtime = makeLazyRecommendationRuntime(providerRegistry: registry)
        let request = AIRecommendationRequest(rawInput: "nihao", compositionID: 1)

        let first = await runtime.recommendation(for: request)
        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        signal.send(2)
        let second = await runtime.recommendation(for: request)
        let providerACount = await providerA.requestCount
        let providerBCount = await providerB.requestCount

        XCTAssertEqual(first.readyDisplayText, "A result")
        XCTAssertEqual(second.readyDisplayText, "B result")
        XCTAssertEqual(providerACount, 1)
        XCTAssertEqual(providerBCount, 1)
    }

    func testEligibleDispatchUsesDiskRevisionFallbackWhenNotificationIsMissed() async {
        let providerA = NamedLLMProvider(name: "provider-a", responseText: "A")
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: providerA
        )
        let registry = makeRegistry(source: source)
        let first = await registry.leaseForEligibleDispatch()

        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        let second = await registry.leaseForEligibleDispatch()

        XCTAssertEqual(first.generation, 1)
        XCTAssertEqual(second.generation, 2)
        XCTAssertEqual(second.revision, 2)
        XCTAssertEqual(second.provider?.providerName, "provider-b")
    }

    func testConcurrentRefreshCoalescesLinearizedGenerationInvalidation() async throws {
        let fingerprintA = String(repeating: "a", count: 64)
        let fingerprintB = String(repeating: "b", count: 64)
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: fingerprintA,
            provider: NamedLLMProvider(name: "provider-a", responseText: "A")
        )
        let gateProbe = ProviderRequestGateTestProbe()
        let admissionPause = GateAttemptAdmissionPause()
        let completionPause = GateAttemptCompletionPause()
        let staleOperationProbe = RequestGateProbe()
        let resetProbe = RequestGateProbe()
        let gate = ProviderRequestGate(
            testProbe: gateProbe,
            afterAttemptAdmission: {
                await admissionPause.suspendIfNeeded()
            }
        )
        let registry = makeRegistry(
            source: source,
            capabilityReset: { await resetProbe.markStarted() },
            requestGate: gate
        )
        let initialLease = await registry.leaseForEligibleDispatch()
        let initialResetCount = await resetProbe.startCount
        XCTAssertEqual(initialLease.generation, 1)
        XCTAssertEqual(initialResetCount, 1)

        let staleAttempt = Task<Int, Error> {
            try await gate.executeWithHardTimeout(
                providerIdentity: fingerprintA,
                generation: initialLease.generation,
                timeoutNanoseconds: 60_000_000_000,
                onAttemptCompletion: {
                    await completionPause.suspendAndRecord()
                }
            ) {
                await staleOperationProbe.markStarted()
                return 1
            }
        }
        do {
            try await waitUntil { await admissionPause.hasEntered }
        } catch {
            staleAttempt.cancel()
            await admissionPause.release()
            await completionPause.release()
            _ = try? await staleAttempt.value
            throw error
        }

        source.set(
            revision: 2,
            fingerprint: fingerprintB,
            provider: NamedLLMProvider(name: "provider-b", responseText: "B")
        )
        let firstRefresh = Task { await registry.leaseForEligibleDispatch() }
        do {
            try await waitUntil { await completionPause.hasEntered }
        } catch {
            staleAttempt.cancel()
            firstRefresh.cancel()
            await admissionPause.release()
            await completionPause.release()
            _ = try? await staleAttempt.value
            _ = await firstRefresh.value
            throw error
        }

        let transitionWaitProbe = RegistryGenerationTransitionWaitProbe()
        await registry.setGenerationTransitionWaitObserverForTesting {
            transitionWaitProbe.recordWait()
        }
        let secondRefresh = Task { await registry.leaseForEligibleDispatch() }
        do {
            try await waitUntil { transitionWaitProbe.waitCount == 1 }
        } catch {
            staleAttempt.cancel()
            firstRefresh.cancel()
            secondRefresh.cancel()
            await admissionPause.release()
            await completionPause.release()
            _ = try? await staleAttempt.value
            _ = await firstRefresh.value
            _ = await secondRefresh.value
            throw error
        }

        let generationBeforeLinearizedOwnerCompletes = await registry.currentGeneration()
        XCTAssertEqual(generationBeforeLinearizedOwnerCompletes, 1)
        await completionPause.release()

        let firstLease = await firstRefresh.value
        let secondLease = await secondRefresh.value
        let currentGeneration = await registry.currentGeneration()
        let resetCount = await resetProbe.startCount
        let completionCount = await completionPause.completionCount
        XCTAssertEqual(currentGeneration, 2)
        XCTAssertEqual(firstLease.generation, 2)
        XCTAssertEqual(secondLease.generation, 2)
        XCTAssertEqual(firstLease.revision, 2)
        XCTAssertEqual(secondLease.revision, 2)
        XCTAssertEqual(resetCount, 2)
        XCTAssertEqual(completionCount, 1)
        let secondLeaseIsCurrent = try await registry.commitIfCurrent(
            using: secondLease
        ) { true }
        XCTAssertTrue(secondLeaseIsCurrent)

        await admissionPause.release()
        do {
            _ = try await staleAttempt.value
            XCTFail("invalidated pre-transport work must not start")
        } catch is CancellationError {
            // The invalidated attempt observes its closed phase after the pause.
        } catch ProviderRequestGateError.staleGeneration {
            // A stale fence is also valid if generation observation wins first.
        } catch {
            XCTFail("unexpected invalidated-attempt error: \(error)")
        }
        let staleProviderStarts = await staleOperationProbe.startCount
        let finalCompletionCount = await completionPause.completionCount
        XCTAssertEqual(staleProviderStarts, 0)
        XCTAssertEqual(finalCompletionCount, 1)
        XCTAssertEqual(gateProbe.rejectedTransportStartCount, 1)
    }

    func testSameRevisionSignalBeforeAndAfterTransitionClearsOnlyOnce() async throws {
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: NamedLLMProvider(name: "provider-a", responseText: "A")
        )
        let signal = TestProviderRevisionSignal()
        let resetProbe = RegistryCapabilityResetPause()
        let registry = makeRegistry(
            source: source,
            signal: signal,
            capabilityReset: { await resetProbe.reset() }
        )

        _ = await registry.leaseForEligibleDispatch()
        let revisionProbe = RegistryRevisionObservationProbe()
        await registry.setRevisionObservationObserverForTesting {
            revisionProbe.record($0)
        }
        await resetProbe.pauseNextReset()
        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        signal.send(2)
        try await waitUntil { await resetProbe.hasEntered }

        signal.send(2)
        await resetProbe.release()
        try await waitUntil { revisionProbe.observedCount == 2 }
        try await waitUntil { await registry.currentGeneration() == 2 }

        let lease = await registry.leaseForEligibleDispatch()
        XCTAssertEqual(lease.generation, 2)
        XCTAssertEqual(lease.revision, 2)
        XCTAssertEqual(lease.provider?.providerName, "provider-b")
        let resetCountAfterFirstLease = await resetProbe.resetCount
        XCTAssertEqual(resetCountAfterFirstLease, 2)

        signal.send(2)
        try await waitUntil { revisionProbe.observedCount == 3 }
        _ = await registry.leaseForEligibleDispatch()
        let resetCountAfterDuplicateSignal = await resetProbe.resetCount
        XCTAssertEqual(resetCountAfterDuplicateSignal, 2)
    }

    func testColdStartAndConfigChangeLoadRuntimeOnlyOnceWithoutDoubleLoad() async {
        let providerA = NamedLLMProvider(name: "provider-a", responseText: "A")
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B")
        let source = ProviderRuntimeTestSource(
            revision: 0,
            fingerprint: String(repeating: "a", count: 64),
            provider: providerA
        )
        let registry = makeRegistry(source: source)

        let first = await registry.leaseForEligibleDispatch()
        XCTAssertEqual(first.generation, 1)
        XCTAssertEqual(first.provider?.providerName, "provider-a")
        XCTAssertEqual(source.runtimeLoadCount, 1)

        // Repeated steady-state lookup uses fast-path with zero runtime loads.
        _ = await registry.leaseForEligibleDispatch()
        XCTAssertEqual(source.runtimeLoadCount, 1)

        // Revision change reloads runtime only once.
        source.set(
            revision: 1,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        let second = await registry.leaseForEligibleDispatch()
        XCTAssertEqual(second.generation, 2)
        XCTAssertEqual(second.provider?.providerName, "provider-b")
        XCTAssertEqual(source.runtimeLoadCount, 2)
    }

    func testSteadyStateNilProviderTakesFastPathWithoutRepeatedRuntimeLoads() async {
        // 1. Genuinely unconfigured (no default profile -> isUnconfigured == true) stays on the fast path.
        let unconfiguredStore = StaticProviderProfileStore(
            file: ProviderProfilesFile(revision: 2, profiles: [])
        )
        let unconfiguredLoader = ProviderRuntimeLoader(
            profileStore: unconfiguredStore,
            secretStore: DictionarySecretStore(values: [:]),
            loadDefaultsWhenEmpty: false
        )
        let unconfiguredLoadCounter = AtomicIntCounter()
        let unconfiguredRegistry = ProviderRuntimeRegistry(
            revisionLoader: { 2 },
            runtimeLoader: {
                unconfiguredLoadCounter.increment()
                return unconfiguredLoader.loadDefaultProviderRuntime()
            },
            revisionUpdates: { AsyncStream { _ in } },
            capabilityReset: {},
            diagnosticSink: NoopProviderRuntimeDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )

        let firstUnconfigured = await unconfiguredRegistry.leaseForEligibleDispatch()
        XCTAssertEqual(firstUnconfigured.revision, 2)
        XCTAssertEqual(firstUnconfigured.generation, 1)
        XCTAssertNil(firstUnconfigured.provider)
        XCTAssertTrue(firstUnconfigured.isUnconfigured)
        XCTAssertEqual(unconfiguredLoadCounter.value, 1)

        for _ in 0..<5 {
            let cached = await unconfiguredRegistry.leaseForEligibleDispatch()
            XCTAssertEqual(cached.generation, 1)
            XCTAssertNil(cached.provider)
            XCTAssertTrue(cached.isUnconfigured)
        }
        XCTAssertEqual(
            unconfiguredLoadCounter.value,
            1,
            "Genuinely unconfigured setup must stay on the fast path at the same revision"
        )

        // 2. Transient credential/Keychain failure (default profile exists -> isUnconfigured == false)
        // must retry runtimeLoader on subsequent dispatches and recover at the same revision.
        let cloudProfile = ProviderProfile(
            displayName: "Cloud",
            kind: .openAIChat,
            baseURL: URL(string: "https://api.example.com/v1")!,
            model: "gpt-4.1-mini",
            secretName: "cloud-secret",
            isDefault: true
        )
        let flakySecrets = FlakySecretStore(
            secretName: "cloud-secret",
            value: "recovered-api-key",
            failuresRemaining: 2
        )
        let recoveringLoader = ProviderRuntimeLoader(
            profileStore: StaticProviderProfileStore(
                file: ProviderProfilesFile(revision: 2, profiles: [cloudProfile])
            ),
            secretStore: flakySecrets,
            loadDefaultsWhenEmpty: false,
            providerBuilder: { configuration in
                NamedLLMProvider(name: "recovered-\(configuration.model)", responseText: "ok")
            }
        )
        let recoveringLoadCounter = AtomicIntCounter()
        let recoveringRegistry = ProviderRuntimeRegistry(
            revisionLoader: { 2 },
            runtimeLoader: {
                recoveringLoadCounter.increment()
                return recoveringLoader.loadDefaultProviderRuntime()
            },
            revisionUpdates: { AsyncStream { _ in } },
            capabilityReset: {},
            diagnosticSink: NoopProviderRuntimeDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )

        let failedFirst = await recoveringRegistry.leaseForEligibleDispatch()
        XCTAssertEqual(failedFirst.revision, 2)
        XCTAssertEqual(failedFirst.generation, 1)
        XCTAssertNil(failedFirst.provider)
        XCTAssertFalse(failedFirst.isUnconfigured)
        XCTAssertEqual(recoveringLoadCounter.value, 1)

        // Second lookup still fails Keychain -> retries runtimeLoader without bumping generation.
        let failedSecond = await recoveringRegistry.leaseForEligibleDispatch()
        XCTAssertEqual(failedSecond.revision, 2)
        XCTAssertEqual(failedSecond.generation, 1)
        XCTAssertNil(failedSecond.provider)
        XCTAssertFalse(failedSecond.isUnconfigured)
        XCTAssertEqual(recoveringLoadCounter.value, 2)

        // Third lookup sees Keychain restored at the SAME revision -> recovers provider & advances generation.
        let recovered = await recoveringRegistry.leaseForEligibleDispatch()
        XCTAssertEqual(recovered.revision, 2)
        XCTAssertEqual(recovered.generation, 2)
        XCTAssertEqual(recovered.provider?.providerName, "recovered-gpt-4.1-mini")
        XCTAssertFalse(recovered.isUnconfigured)
        XCTAssertEqual(recoveringLoadCounter.value, 3)

        // Once recovered, subsequent dispatches at the same revision take the fast path.
        for _ in 0..<3 {
            let cachedRecovered = await recoveringRegistry.leaseForEligibleDispatch()
            XCTAssertEqual(cachedRecovered.generation, 2)
            XCTAssertEqual(cachedRecovered.provider?.providerName, "recovered-gpt-4.1-mini")
        }
        XCTAssertEqual(recoveringLoadCounter.value, 3)

        // 3. Revision bump on an unconfigured registry still loads a newly configured provider.
        let source = ProviderRuntimeTestSource(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: nil,
            isUnconfigured: true
        )
        let registry = makeRegistry(source: source)
        let initial = await registry.leaseForEligibleDispatch()
        XCTAssertEqual(initial.generation, 1)
        XCTAssertNil(initial.provider)
        XCTAssertEqual(source.runtimeLoadCount, 1)

        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B")
        source.set(
            revision: 3,
            fingerprint: String(repeating: "c", count: 64),
            provider: providerB
        )
        let updated = await registry.leaseForEligibleDispatch()
        XCTAssertEqual(updated.generation, 2)
        XCTAssertEqual(updated.provider?.providerName, "provider-b")
        XCTAssertEqual(source.runtimeLoadCount, 2)
    }

    func testSameRevisionFingerprintReplacementFencesOldLeaseOnRevisionBump() async throws {
        let fingerprintF1 = String(repeating: "b", count: 64)
        let fingerprintF2 = String(repeating: "c", count: 64)
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B")
        let source = ProviderRuntimeTestSource(
            revision: 2,
            fingerprint: fingerprintF1,
            provider: nil
        )
        let registry = makeRegistry(source: source)
        let oldLease = await registry.leaseForEligibleDispatch()

        source.set(
            revision: 3,
            fingerprint: fingerprintF2,
            provider: providerB
        )
        let currentLease = await registry.leaseForEligibleDispatch()

        XCTAssertEqual(oldLease.revision, 2)
        XCTAssertEqual(oldLease.generation, 1)
        XCTAssertEqual(oldLease.fingerprint, fingerprintF1)
        XCTAssertNil(oldLease.provider)
        XCTAssertEqual(currentLease.generation, 2)
        XCTAssertEqual(currentLease.fingerprint, fingerprintF2)
        XCTAssertEqual(currentLease.provider?.providerName, "provider-b")

        do {
            try await registry.commitIfCurrent(using: oldLease) {
                XCTFail("old lease must not commit after revision bump")
            }
            XCTFail("expected stale generation")
        } catch ProviderRuntimeRegistryError.staleGeneration {
            // Expected.
        }
    }

    func testHigherRevisionDuringDiskRefreshCannotPublishOldLease() async throws {
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B")
        let providerC = NamedLLMProvider(name: "provider-c", responseText: "C")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: NamedLLMProvider(name: "provider-a", responseText: "A")
        )
        let signal = TestProviderRevisionSignal()
        let resetProbe = RegistryCapabilityResetPause()
        let registry = makeRegistry(
            source: source,
            signal: signal,
            capabilityReset: { await resetProbe.reset() }
        )
        let oldLease = await registry.leaseForEligibleDispatch()
        let revisionProbe = RegistryRevisionObservationProbe()
        await registry.setRevisionObservationObserverForTesting {
            revisionProbe.record($0)
        }

        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        source.setRuntimeOverride(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        await resetProbe.pauseNextReset()
        let refresh = Task { await registry.leaseForEligibleDispatch() }
        try await waitUntil { await resetProbe.hasEntered }

        source.set(
            revision: 3,
            fingerprint: String(repeating: "c", count: 64),
            provider: providerC
        )
        signal.send(3)
        try await waitUntil { revisionProbe.observedCount == 1 }
        await resetProbe.release()

        let unavailable = await refresh.value
        XCTAssertEqual(unavailable.generation, 3)
        XCTAssertEqual(unavailable.revision, 3)
        XCTAssertNil(unavailable.provider)
        let resetCountAfterStaleLoad = await resetProbe.resetCount
        XCTAssertEqual(resetCountAfterStaleLoad, 3)

        source.clearRuntimeOverride()
        let current = await registry.leaseForEligibleDispatch()
        XCTAssertEqual(current.generation, 3)
        XCTAssertEqual(current.revision, 3)
        XCTAssertEqual(current.provider?.providerName, "provider-c")
        let resetCountAfterRecovery = await resetProbe.resetCount
        XCTAssertEqual(resetCountAfterRecovery, 3)

        do {
            try await registry.commitIfCurrent(using: oldLease) {
                XCTFail("old lease must not commit after a higher revision transition")
            }
            XCTFail("expected stale generation")
        } catch ProviderRuntimeRegistryError.staleGeneration {
            // Expected.
        }
    }

    func testNewDiskRevisionFailsClosedWhenRuntimeReloadIsTransientlyUnavailable() async {
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: NamedLLMProvider(name: "provider-a", responseText: "A")
        )
        let registry = makeRegistry(source: source)
        _ = await registry.leaseForEligibleDispatch()

        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        source.setRuntimeLoadEnabled(false)
        let unavailable = await registry.leaseForEligibleDispatch()

        XCTAssertEqual(unavailable.revision, 2)
        XCTAssertNil(unavailable.provider)

        source.setRuntimeLoadEnabled(true)
        let recovered = await registry.leaseForEligibleDispatch()
        XCTAssertEqual(recovered.provider?.providerName, "provider-b")
    }

    func testGenerationChangeClearsProviderHealthAndCapabilityState() async {
        let providerA = AlwaysFailingGenerationLLMProvider(name: "provider-a")
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B result")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: providerA
        )
        let registry = makeRegistry(
            source: source,
            capabilityReset: { await ProviderRuntimeCapabilityState.reset() }
        )
        let runtime = makeLazyRecommendationRuntime(providerRegistry: registry)
        let request = AIRecommendationRequest(rawInput: "nihao", compositionID: 1)

        for _ in 0..<3 {
            _ = await runtime.recommendation(for: request)
        }
        await StructuredOutputCapabilityCache.shared.markUnsupported("old", mode: .promptOnly)
        let oldCapability = await StructuredOutputCapabilityCache.shared.fallbackMode(for: "old")
        XCTAssertNotNil(oldCapability)

        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        let current = await runtime.recommendation(for: request)
        let capability = await StructuredOutputCapabilityCache.shared.fallbackMode(for: "old")

        XCTAssertEqual(current.readyDisplayText, "B result")
        XCTAssertNil(capability)
    }

    func testGenerationChangeCancelsInFlightRecommendationAndDropsOldResult() async throws {
        let providerA = SuspendedGenerationLLMProvider(name: "provider-a")
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B result")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: providerA
        )
        let signal = TestProviderRevisionSignal()
        let registry = makeRegistry(source: source, signal: signal)
        let runtime = makeLazyRecommendationRuntime(providerRegistry: registry)
        let request = AIRecommendationRequest(rawInput: "nihao", compositionID: 1)

        let oldRequest = Task { await runtime.recommendation(for: request) }
        try await waitUntil { await providerA.requestCount == 1 }
        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        signal.send(2)
        try await waitUntil { await registry.currentGeneration() == 2 }
        try await waitUntil { await providerA.cancellationCount == 1 }
        let cancellationCount = await providerA.cancellationCount
        XCTAssertEqual(cancellationCount, 1)
        await providerA.finish(responseText: "A stale result")
        let oldState = await oldRequest.value

        XCTAssertEqual(oldState, .stale)
        let current = await runtime.recommendation(for: request)
        XCTAssertEqual(current.readyDisplayText, "B result")
    }

    func testStaleOldRuntimeCannotClearNewRuntimeInstalledDuringActorReentry() async throws {
        let providerA = SuspendedGenerationLLMProvider(name: "provider-a")
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B result")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: providerA
        )
        let runtime = makeLazyRecommendationRuntime(
            providerRegistry: makeRegistry(source: source)
        )
        let request = AIRecommendationRequest(rawInput: "nihao", compositionID: 1)

        let oldRequest = Task { await runtime.recommendation(for: request) }
        try await waitUntil { await providerA.requestCount == 1 }
        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )

        let newState = await runtime.recommendation(for: request)
        XCTAssertEqual(newState.readyDisplayText, "B result")
        await providerA.finish(responseText: "A stale result")
        let oldState = await oldRequest.value
        XCTAssertEqual(oldState, .stale)

        let cachedState = await runtime.recommendation(for: request)
        XCTAssertEqual(cachedState.readyDisplayText, "B result")
        let providerBCount = await providerB.requestCount
        XCTAssertEqual(providerBCount, 1)
    }

    func testMissedNotificationRevisionChangeDropsSuspendedWork() async throws {
        let providerA = SuspendedGenerationLLMProvider(name: "provider-a")
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B result")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: providerA
        )
        let registry = makeRegistry(source: source)
        let runtime = makeLazyRecommendationRuntime(providerRegistry: registry)
        let request = AIRecommendationRequest(rawInput: "nihao", compositionID: 1)

        let oldRequest = Task { await runtime.recommendation(for: request) }
        try await waitUntil { await providerA.requestCount == 1 }
        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        await providerA.finish(responseText: "A stale result")

        let oldState = await oldRequest.value
        XCTAssertEqual(oldState, .stale)
        let current = await runtime.recommendation(for: request)
        XCTAssertEqual(current.readyDisplayText, "B result")
    }

    func testMissedNotificationRevisionChangeDropsSuspendedFailure() async throws {
        let providerA = SuspendedGenerationLLMProvider(name: "provider-a")
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B result")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: providerA
        )
        let registry = makeRegistry(source: source)
        let runtime = makeLazyRecommendationRuntime(providerRegistry: registry)
        let request = AIRecommendationRequest(rawInput: "nihao", compositionID: 1)

        let oldRequest = Task { await runtime.recommendation(for: request) }
        try await waitUntil { await providerA.requestCount == 1 }
        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )
        await providerA.finishWithFailure()

        let oldState = await oldRequest.value
        XCTAssertEqual(oldState, .stale)
        let current = await runtime.recommendation(for: request)
        XCTAssertEqual(current.readyDisplayText, "B result")
    }

    func testMissedNotificationRevisionChangeRejectsCommitAfterPerform() async throws {
        let providerB = NamedLLMProvider(name: "provider-b", responseText: "B result")
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: NamedLLMProvider(name: "provider-a", responseText: "A result")
        )
        let registry = makeRegistry(source: source)
        let lease = await registry.leaseForEligibleDispatch()

        let performed = try await registry.perform(using: lease) { _ in "performed" }
        XCTAssertEqual(performed, "performed")
        source.set(
            revision: 2,
            fingerprint: String(repeating: "b", count: 64),
            provider: providerB
        )

        do {
            try await registry.commitIfCurrent(using: lease) {
                XCTFail("stale provider work must not commit")
            }
            XCTFail("expected stale generation")
        } catch {
            XCTAssertEqual(error as? ProviderRuntimeRegistryError, .staleGeneration)
        }
        let current = await registry.leaseForEligibleDispatch()
        XCTAssertEqual(current.provider?.providerName, "provider-b")
    }

    func testIneligibleRecommendationDoesNotReadProviderRevisionOrProfiles() async {
        let source = ProviderRuntimeTestSource(
            revision: 1,
            fingerprint: String(repeating: "a", count: 64),
            provider: NamedLLMProvider(name: "provider-a", responseText: "unused")
        )
        let runtime = makeLazyRecommendationRuntime(
            providerRegistry: makeRegistry(source: source)
        )

        let state = await runtime.recommendation(
            for: AIRecommendationRequest(rawInput: "ni", compositionID: 1)
        )

        XCTAssertEqual(state, .ineligible(reason: "AI 无推荐"))
        XCTAssertEqual(source.revisionReadCount, 0)
        XCTAssertEqual(source.runtimeLoadCount, 0)
    }

    func testProviderFingerprintAndDiagnosticsDoNotExposeConfigurationSecrets() async throws {
        let profile = ProviderProfile(
            displayName: "Private",
            kind: .openAIResponses,
            baseURL: URL(string: "https://user:pass@example.com/v1?api_key=URL_SECRET")!,
            model: "private-model",
            secretName: "private-secret",
            isDefault: true
        )
        let loader = ProviderRuntimeLoader(
            profileStore: StaticProviderProfileStore(
                file: ProviderProfilesFile(revision: 9, profiles: [profile])
            ),
            secretStore: DictionarySecretStore(values: ["private-secret": "KEY_SECRET"]),
            providerBuilder: { configuration in
                NamedLLMProvider(name: configuration.kind.rawValue, responseText: "unused")
            }
        )
        let loaded = try XCTUnwrap(loader.loadDefaultProviderRuntime())
        let event = ProviderRuntimeDiagnosticEvent(
            stage: .loaded,
            revision: loaded.revision,
            generation: 3,
            fingerprint: loaded.fingerprint,
            providerConfigured: loaded.provider != nil
        )
        let line = InputDebugDiagnostics.formatLine(
            category: .ai,
            fields: InputDebugProviderRuntimeDiagnosticSink.fields(for: event)
        )

        XCTAssertEqual(loaded.fingerprint.count, 64)
        XCTAssertTrue(loaded.fingerprint.allSatisfy(\.isHexDigit))
        XCTAssertFalse(line.contains("example.com"))
        XCTAssertFalse(line.contains("URL_SECRET"))
        XCTAssertFalse(line.contains("KEY_SECRET"))
        XCTAssertFalse(line.contains("private-model"))
        XCTAssertTrue(line.contains("providerFingerprint=\(loaded.fingerprint.prefix(12))"))
    }

    func testSharedRequestGateClampsRetryAfterAndFencesGeneration() async throws {
        let now = Date()
        let gate = ProviderRequestGate(now: { now })
        do {
            _ = try await gate.execute(providerIdentity: "provider-config-secret", generation: 1) {
                throw ProviderRateLimitError(retryAfterSeconds: 1, bodyByteCount: 24)
            } as LLMResponse
            XCTFail("expected rate limit")
        } catch is ProviderRateLimitError {
            // Expected.
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        let deadline = await gate.cooldownDeadline(providerIdentity: "provider-config-secret", generation: 1)
        let unwrappedDeadline = try XCTUnwrap(deadline)
        XCTAssertEqual(unwrappedDeadline.timeIntervalSince(now), 1, accuracy: 0.001)
        do {
            _ = try await gate.execute(providerIdentity: "provider-config-secret", generation: 1) {
                LLMResponse(candidates: [])
            } as LLMResponse
            XCTFail("expected cooldown")
        } catch ProviderRequestGateError.cooldown {
            // Expected.
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        await gate.invalidate(providerIdentity: "provider-config-secret", generation: 1)
        do {
            _ = try await gate.execute(providerIdentity: "provider-config-secret", generation: 1) {
                LLMResponse(candidates: [])
            } as LLMResponse
            XCTFail("expected stale generation")
        } catch ProviderRequestGateError.staleGeneration {
            // Expected.
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testRequestGateClampsRateLimitHintToThirtyMinutesAcrossRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateURL = directory.appendingPathComponent("gate.json")
        let clock = ProviderGateClock()
        let identity = "long-rate-limit"
        let gate = ProviderRequestGate(now: clock.now, persistenceURL: stateURL)

        await gate.recordFailure(
            providerIdentity: identity,
            generation: 0,
            failure: ProviderRateLimitError(
                retryAfterSeconds: 85 * 60 * 60,
                bodyByteCount: 128
            )
        )

        let loadedDeadline = await gate.cooldownDeadline(
            providerIdentity: identity,
            generation: 0
        )
        let deadline = try XCTUnwrap(loadedDeadline)
        XCTAssertEqual(deadline.timeIntervalSince(clock.now()), 30 * 60, accuracy: 0.001)

        let restarted = ProviderRequestGate(now: clock.now, persistenceURL: stateURL)
        let loadedRestartedDeadline = await restarted.cooldownDeadline(
            providerIdentity: identity,
            generation: 0
        )
        let restartedDeadline = try XCTUnwrap(loadedRestartedDeadline)
        XCTAssertEqual(
            restartedDeadline.timeIntervalSince(clock.now()),
            30 * 60,
            accuracy: 0.001
        )
    }

    func testRequestGateUsesBoundedRateLimitBackoffWithoutHintAndResetsAfterExpiry() async throws {
        let clock = ProviderGateClock()
        let identity = "rate-limit-without-hint"
        let gate = ProviderRequestGate(now: clock.now)
        let expected: [TimeInterval] = [15, 30, 60, 180, 300, 300]

        for delay in expected {
            await gate.recordFailure(
                providerIdentity: identity,
                generation: 0,
                failure: ProviderRateLimitError(
                    retryAfterSeconds: nil,
                    bodyByteCount: 0
                )
            )
            let loadedDeadline = await gate.cooldownDeadline(
                providerIdentity: identity,
                generation: 0
            )
            let deadline = try XCTUnwrap(loadedDeadline)
            XCTAssertEqual(deadline.timeIntervalSince(clock.now()), delay, accuracy: 0.001)
            clock.advance(by: delay + 1)
        }

        // Hours later after cooldown naturally expires, rateLimitWithoutHintCount resets to 0 -> fresh 15s!
        clock.advance(by: 2 * 60 * 60)
        await gate.recordFailure(
            providerIdentity: identity,
            generation: 0,
            failure: ProviderRateLimitError(
                retryAfterSeconds: nil,
                bodyByteCount: 0
            )
        )
        let rawFreshDeadline = await gate.cooldownDeadline(providerIdentity: identity, generation: 0)
        let freshDeadline = try XCTUnwrap(rawFreshDeadline)
        XCTAssertEqual(freshDeadline.timeIntervalSince(clock.now()), 15, accuracy: 0.001)
    }

    func testRateLimitWithoutHintSequenceResetsAfterInterveningFailures() async throws {
        let clock = ProviderGateClock()
        let cases: [(String, ProviderRequestFailureClass)] = [
            ("transport", .transport),
            ("auth", .auth),
            ("timeout", .timeout)
        ]
        for (identity, failureClass) in cases {
            let gate = ProviderRequestGate(now: clock.now)
            await gate.recordFailure(
                providerIdentity: identity,
                generation: 0,
                failure: ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 0)
            )
            await gate.recordFailure(
                providerIdentity: identity,
                generation: 0,
                failure: NSError(domain: "KnowTypeTests", code: 1),
                forcedClass: failureClass
            )
            await gate.recordFailure(
                providerIdentity: identity,
                generation: 0,
                failure: ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 0)
            )
            let loadedDeadline = await gate.cooldownDeadline(
                providerIdentity: identity,
                generation: 0
            )
            let deadline = try XCTUnwrap(loadedDeadline)
            XCTAssertEqual(deadline.timeIntervalSince(clock.now()), 15, accuracy: 0.001)
        }

        let hintedIdentity = "hinted-rate-limit"
        let hintedGate = ProviderRequestGate(now: clock.now)
        await hintedGate.recordFailure(
            providerIdentity: hintedIdentity,
            generation: 0,
            failure: ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 0)
        )
        // Advance past the 15s cooldown (still well within the 5-minute escalation decay window),
        // then record a valid hinted 429 which resets the no-hint counter.
        clock.advance(by: 16)
        await hintedGate.recordFailure(
            providerIdentity: hintedIdentity,
            generation: 0,
            failure: ProviderRateLimitError(retryAfterSeconds: 10, bodyByteCount: 1)
        )
        clock.advance(by: 11)
        await hintedGate.recordFailure(
            providerIdentity: hintedIdentity,
            generation: 0,
            failure: ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 0)
        )
        let loadedHintedDeadline = await hintedGate.cooldownDeadline(
            providerIdentity: hintedIdentity,
            generation: 0
        )
        let hintedDeadline = try XCTUnwrap(loadedHintedDeadline)
        XCTAssertEqual(hintedDeadline.timeIntervalSince(clock.now()), 15, accuracy: 0.001)
    }

    func testRetryableAuthAndInvalidOutputFailureThresholdsAndBackoffs() async throws {
        let clock = ProviderGateClock()
        let gate = ProviderRequestGate(now: clock.now)

        // 1. Retryable (.server5xx / .timeout / .transport): threshold=3, then 15s -> 30s -> 60s -> 180s -> 180s.
        let retryableID = "retryable-provider"
        for _ in 0..<2 {
            await gate.recordFailure(
                providerIdentity: retryableID,
                generation: 0,
                failure: ProviderError.httpStatus(503, "unavailable")
            )
            let noneYet = await gate.cooldownDeadline(providerIdentity: retryableID, generation: 0)
            XCTAssertNil(noneYet)
        }
        let expectedRetryable: [TimeInterval] = [15, 30, 60, 180, 180]
        for delay in expectedRetryable {
            await gate.recordFailure(
                providerIdentity: retryableID,
                generation: 0,
                failure: ProviderError.httpStatus(503, "unavailable")
            )
            let rawDeadline = await gate.cooldownDeadline(providerIdentity: retryableID, generation: 0)
            let deadline = try XCTUnwrap(rawDeadline)
            XCTAssertEqual(deadline.timeIntervalSince(clock.now()), delay, accuracy: 0.001)
        }

        // 2. .invalidOutput NEVER triggers cooldown even after repeated failures.
        let invalidOutputID = "invalid-output-provider"
        for _ in 0..<10 {
            await gate.recordFailure(
                providerIdentity: invalidOutputID,
                generation: 0,
                failure: ProviderError.invalidResponse("structured_decode_error: invalid JSON object")
            )
            let deadline = await gate.cooldownDeadline(providerIdentity: invalidOutputID, generation: 0)
            XCTAssertNil(deadline)
        }

        // 3. .auth (401/403/missingAPIKey): threshold=2 -> 60s shared cooldown, cleared immediately on generation bump.
        let authID = "auth-provider"
        await gate.recordFailure(
            providerIdentity: authID,
            generation: 0,
            failure: ProviderError.httpStatus(401, "unauthorized")
        )
        let authAfterFirst = await gate.cooldownDeadline(providerIdentity: authID, generation: 0)
        XCTAssertNil(authAfterFirst)

        await gate.recordFailure(
            providerIdentity: authID,
            generation: 0,
            failure: ProviderError.httpStatus(403, "forbidden")
        )
        let rawAuthInteractive = await gate.cooldownDeadline(providerIdentity: authID, generation: 0, lane: .interactive)
        let authDeadlineInteractive = try XCTUnwrap(rawAuthInteractive)
        let rawAuthBackground = await gate.cooldownDeadline(providerIdentity: authID, generation: 0, lane: .background)
        let authDeadlineBackground = try XCTUnwrap(rawAuthBackground)
        XCTAssertEqual(authDeadlineInteractive.timeIntervalSince(clock.now()), 60, accuracy: 0.001)
        XCTAssertEqual(authDeadlineBackground.timeIntervalSince(clock.now()), 60, accuracy: 0.001)

        await gate.invalidate(providerIdentity: authID, generation: 0)
        let authAfterGenChange = await gate.preflight(providerIdentity: authID, generation: 1, lane: .interactive)
        XCTAssertEqual(authAfterGenChange, .available)
    }

    func testLaneIsolationSeparatesInFlightAndRetryableCooldownWhileSharingRateLimitAndAuth() async throws {
        let clock = ProviderGateClock()
        let gate = ProviderRequestGate(now: clock.now)
        let identity = "lane-isolated-provider"

        // 1. Background in-flight attempt must NEVER block interactive lane with .busy.
        let backgroundOp = SuspendedGateOperation()
        let backgroundTask = Task {
            try await gate.execute(providerIdentity: identity, generation: 0, lane: .background) {
                await backgroundOp.run()
                return "bg-ok"
            }
        }
        try await waitUntil { await backgroundOp.started }

        let bgPreflight = await gate.preflight(providerIdentity: identity, generation: 0, lane: .background)
        let fgPreflight = await gate.preflight(providerIdentity: identity, generation: 0, lane: .interactive)
        XCTAssertEqual(bgPreflight, .busy)
        XCTAssertEqual(fgPreflight, .available)

        let fgValue = try await gate.execute(providerIdentity: identity, generation: 0, lane: .interactive) {
            "fg-ok"
        }
        XCTAssertEqual(fgValue, "fg-ok")
        await backgroundOp.finish()
        let bgValue = try await backgroundTask.value
        XCTAssertEqual(bgValue, "bg-ok")

        // 2. Retryable cooldown in .background does NOT cool down .interactive.
        for _ in 0..<3 {
            await gate.recordFailure(
                providerIdentity: identity,
                generation: 0,
                lane: .background,
                failure: TimeoutError()
            )
        }
        guard case .cooldown(_, let bgClass) = await gate.preflight(
            providerIdentity: identity,
            generation: 0,
            lane: .background
        ) else {
            return XCTFail("expected .background lane cooldown")
        }
        XCTAssertEqual(bgClass, .timeout)
        let interactiveDuringBgCooldown = await gate.preflight(
            providerIdentity: identity,
            generation: 0,
            lane: .interactive
        )
        XCTAssertEqual(interactiveDuringBgCooldown, .available)

        // 3. Rate-limit (429) in .background IS shared with .interactive.
        await gate.recordFailure(
            providerIdentity: identity,
            generation: 0,
            lane: .background,
            failure: ProviderRateLimitError(retryAfterSeconds: 45, bodyByteCount: 0)
        )
        guard case .cooldown(let fgDeadline, let fgClass) = await gate.preflight(
            providerIdentity: identity,
            generation: 0,
            lane: .interactive
        ) else {
            return XCTFail("expected shared 429 cooldown on .interactive lane")
        }
        XCTAssertEqual(fgClass, .rateLimit)
        XCTAssertEqual(fgDeadline.timeIntervalSince(clock.now()), 45, accuracy: 0.001)
    }

    func testConcurrentInteractiveAndBackgroundRateLimitsPreserveLongerSharedCooldown() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateURL = directory.appendingPathComponent("concurrent-429-gate.json")
        let clock = ProviderGateClock()
        let gate = ProviderRequestGate(now: clock.now, persistenceURL: stateURL)
        let identity = "concurrent-429-provider"

        // Start both interactive and background requests concurrently before either fails.
        let interactiveOp = SuspendedGateOperation()
        let backgroundOp = SuspendedGateOperation()
        let interactiveTask = Task {
            try await gate.execute(providerIdentity: identity, generation: 0, lane: .interactive) {
                await interactiveOp.run()
                throw ProviderRateLimitError(retryAfterSeconds: 1_800, bodyByteCount: 16)
            } as String
        }
        let backgroundTask = Task {
            try await gate.execute(providerIdentity: identity, generation: 0, lane: .background) {
                await backgroundOp.run()
                throw ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 0)
            } as String
        }
        try await waitUntil {
            let interactiveStarted = await interactiveOp.started
            let backgroundStarted = await backgroundOp.started
            return interactiveStarted && backgroundStarted
        }

        // Interactive fails first with a 30-minute Retry-After hint.
        await interactiveOp.finish()
        do {
            _ = try await interactiveTask.value
            XCTFail("expected interactive 429 failure")
        } catch is ProviderRateLimitError {}

        // Background fails second with no hint (would compute 15s); must NOT shorten the 30-minute cooldown.
        await backgroundOp.finish()
        do {
            _ = try await backgroundTask.value
            XCTFail("expected background 429 failure")
        } catch is ProviderRateLimitError {}

        for lane in ProviderRequestLane.allCases {
            guard case .cooldown(let deadline, let failureClass) = await gate.preflight(
                providerIdentity: identity,
                generation: 0,
                lane: lane
            ) else {
                return XCTFail("expected active shared cooldown on \(lane) lane")
            }
            XCTAssertEqual(failureClass, .rateLimit)
            XCTAssertEqual(deadline.timeIntervalSince(clock.now()), 1_800, accuracy: 0.001)
        }

        // Reload from disk to ensure persisted state also retained the longer 30-minute deadline.
        let reloadedGate = ProviderRequestGate(now: clock.now, persistenceURL: stateURL)
        let reloadedDeadline = await reloadedGate.cooldownDeadline(
            providerIdentity: identity,
            generation: 0,
            lane: .interactive
        )
        let persistedDeadline = try XCTUnwrap(reloadedDeadline)
        XCTAssertEqual(persistedDeadline.timeIntervalSince(clock.now()), 1_800, accuracy: 0.001)

        // Reverse order: shorter no-hint 429 first (15s), longer 30-minute hint second -> extends to 1,800s.
        let reverseIdentity = "concurrent-429-reverse-provider"
        let firstOp = SuspendedGateOperation()
        let secondOp = SuspendedGateOperation()
        let firstTask = Task {
            try await gate.execute(providerIdentity: reverseIdentity, generation: 0, lane: .background) {
                await firstOp.run()
                throw ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 0)
            } as String
        }
        let secondTask = Task {
            try await gate.execute(providerIdentity: reverseIdentity, generation: 0, lane: .interactive) {
                await secondOp.run()
                throw ProviderRateLimitError(retryAfterSeconds: 1_800, bodyByteCount: 16)
            } as String
        }
        try await waitUntil {
            let firstStarted = await firstOp.started
            let secondStarted = await secondOp.started
            return firstStarted && secondStarted
        }

        await firstOp.finish()
        do {
            _ = try await firstTask.value
            XCTFail("expected background 429 failure")
        } catch is ProviderRateLimitError {}

        await secondOp.finish()
        do {
            _ = try await secondTask.value
            XCTFail("expected interactive 429 failure")
        } catch is ProviderRateLimitError {}

        let reverseRaw = await gate.cooldownDeadline(
            providerIdentity: reverseIdentity,
            generation: 0,
            lane: .background
        )
        let reverseDeadline = try XCTUnwrap(reverseRaw)
        XCTAssertEqual(reverseDeadline.timeIntervalSince(clock.now()), 1_800, accuracy: 0.001)
    }

    func testPersistedDistantFutureCooldownIsBoundedAndWaiterDoesNotTrap() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateURL = directory.appendingPathComponent("gate.json")
        let clock = ProviderGateClock()
        let identity = "distant-future-cooldown"
        let identityHash = ProviderRequestGate.identityHash(identity)
        let state: [String: Any] = [
            "entries": [[
                "identityHash": identityHash,
                "deadline": Date.distantFuture.timeIntervalSinceReferenceDate,
                "failureClass": ProviderRequestFailureClass.rateLimit.rawValue,
                "failureCount": 1
            ]]
        ]
        try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
            .write(to: stateURL, options: .atomic)

        let gate = ProviderRequestGate(now: clock.now, persistenceURL: stateURL)
        let loadedDeadline = await gate.cooldownDeadline(
            providerIdentity: identity,
            generation: 0
        )
        let deadline = try XCTUnwrap(loadedDeadline)
        let maximumCooldown: TimeInterval = 30 * 60
        XCTAssertEqual(
            deadline.timeIntervalSince(clock.now()),
            maximumCooldown,
            accuracy: 0.001
        )

        let rewrittenData = try Data(contentsOf: stateURL)
        let rewrittenObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: rewrittenData) as? [String: Any]
        )
        let rewrittenEntries = try XCTUnwrap(
            rewrittenObject["entries"] as? [[String: Any]]
        )
        let rewrittenDeadlineValue = try XCTUnwrap(
            rewrittenEntries.first?["deadline"] as? NSNumber
        )
        let rewrittenDeadline = Date(
            timeIntervalSinceReferenceDate: rewrittenDeadlineValue.doubleValue
        )
        XCTAssertEqual(
            rewrittenDeadline.timeIntervalSince(clock.now()),
            maximumCooldown,
            accuracy: 0.001
        )

        let waiter = Task {
            await gate.waitForAvailability(
                providerIdentity: identity,
                generation: 0
            )
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        waiter.cancel()
        await waiter.value
    }

    func testRequestGateDoesNotCooldownLocalBudgetFailure() async throws {
        let now = Date()
        let gate = ProviderRequestGate(now: { now })
        let budget = ProviderRequestBudgetError(
            task: .continuation,
            component: "raw_input",
            byteCount: 4_097,
            limit: 4 * 1_024
        )

        do {
            _ = try await gate.execute(providerIdentity: "budget-provider", generation: 0) {
                throw budget
            } as LLMResponse
            XCTFail("expected local budget rejection")
        } catch let error as ProviderRequestBudgetError {
            XCTAssertEqual(error, budget)
        }
        await gate.recordFailure(
            providerIdentity: "budget-provider",
            generation: 0,
            failure: budget
        )
        let cooldown = await gate.cooldownDeadline(providerIdentity: "budget-provider", generation: 0)
        XCTAssertNil(cooldown)
        _ = try await gate.execute(providerIdentity: "budget-provider", generation: 0) {
            LLMResponse(candidates: [])
        } as LLMResponse
    }

    func testPersistentGateStateIsHashedBoundedAndClearsOnInvalidate() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateURL = directory.appendingPathComponent("gate.json")
        let now = Date()
        let identity = "provider-with-secret-and-model"
        let gate = ProviderRequestGate(now: { now }, persistenceURL: stateURL)

        do {
            _ = try await gate.execute(providerIdentity: identity, generation: 0) {
                throw ProviderRateLimitError(retryAfterSeconds: 30, bodyByteCount: 12)
            } as LLMResponse
            XCTFail("expected rate limit")
        } catch is ProviderRateLimitError {
            // Expected.
        }

        let persisted = try Data(contentsOf: stateURL)
        XCTAssertFalse(String(decoding: persisted, as: UTF8.self).contains(identity))
        let permissions = try FileManager.default.attributesOfItem(atPath: stateURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue ?? 0, 0o600)

        let reloaded = ProviderRequestGate(now: { now }, persistenceURL: stateURL)
        let reloadedDeadline = await reloaded.cooldownDeadline(providerIdentity: identity, generation: 0)
        XCTAssertNotNil(reloadedDeadline)
        await reloaded.invalidate(providerIdentity: identity, generation: 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
    }

    func testPersistentGateTreatsMissingFileErrorVariantsAsEmptyState() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let errors: [NSError] = [
            NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError),
            NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT)),
            NSError(
                domain: NSCocoaErrorDomain,
                code: NSFileReadUnknownError,
                userInfo: [
                    NSUnderlyingErrorKey: NSError(
                        domain: NSPOSIXErrorDomain,
                        code: Int(ENOENT)
                    )
                ]
            )
        ]

        for (index, error) in errors.enumerated() {
            let stateURL = directory.appendingPathComponent("gate-\(index).json")
            let fileManager = ProviderGateAttributesErrorFileManager(
                targetURL: stateURL,
                error: error
            )
            let gate = ProviderRequestGate(
                persistenceURL: stateURL,
                fileManager: fileManager
            )

            let preflight = await gate.preflight(
                providerIdentity: "missing-file-provider-\(index)",
                generation: 0
            )
            XCTAssertEqual(
                preflight,
                .available,
                "missing file error must be treated as empty state: \(error)"
            )
            let value = try await gate.execute(
                providerIdentity: "missing-file-provider-\(index)",
                generation: 0
            ) { 1 }
            XCTAssertEqual(value, 1)
        }
    }

    func testPersistentGateReadPathDoesNotCallChmodAndFailsOpenOnCorruptOversizedNonRegularOrReadWriteErrors() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = ProviderGateClock()

        // 1. Valid file with failNextPermissionChanges(1): read path must NOT call chmod, so cooldown still loads cleanly.
        let validURL = directory.appendingPathComponent("valid-gate.json")
        let seed = ProviderRequestGate(now: clock.now, persistenceURL: validURL)
        await seed.recordFailure(
            providerIdentity: "read-no-chmod",
            generation: 0,
            failure: ProviderRateLimitError(retryAfterSeconds: 60, bodyByteCount: 0)
        )
        let readNoChmodProbe = ProviderRequestGateTestProbe()
        readNoChmodProbe.failNextPermissionChanges(1)
        let readNoChmodGate = ProviderRequestGate(
            now: clock.now,
            persistenceURL: validURL,
            testProbe: readNoChmodProbe
        )
        guard case .cooldown = await readNoChmodGate.preflight(
            providerIdentity: "read-no-chmod",
            generation: 0
        ) else {
            return XCTFail("read path must not fail when permission changes would fail")
        }
        XCTAssertEqual(readNoChmodProbe.persistenceResetCount, 0)

        // 2. Corrupt JSON fails open, removes corrupt file, records reset, and executes normally.
        let corruptURL = directory.appendingPathComponent("corrupt-gate.json")
        try Data("not-valid-json".utf8).write(to: corruptURL)
        let corruptProbe = ProviderRequestGateTestProbe()
        let corruptGate = ProviderRequestGate(
            now: clock.now,
            persistenceURL: corruptURL,
            testProbe: corruptProbe
        )
        let corruptResult = try await corruptGate.execute(providerIdentity: "corrupt-id", generation: 0) { 1 }
        XCTAssertEqual(corruptResult, 1)
        XCTAssertEqual(corruptProbe.persistenceResetCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: corruptURL.path))

        // 3. Oversized (>64KB) file fails open and removes oversized cache.
        let oversizedURL = directory.appendingPathComponent("oversized-gate.json")
        try Data(repeating: 0x20, count: 64 * 1_024 + 16).write(to: oversizedURL)
        let oversizedProbe = ProviderRequestGateTestProbe()
        let oversizedGate = ProviderRequestGate(
            now: clock.now,
            persistenceURL: oversizedURL,
            testProbe: oversizedProbe
        )
        let oversizedResult = try await oversizedGate.execute(providerIdentity: "oversized-id", generation: 0) { 2 }
        XCTAssertEqual(oversizedResult, 2)
        XCTAssertEqual(oversizedProbe.persistenceResetCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oversizedURL.path))

        // 4. Non-regular symlink is safely unlinked without deleting target, and proceeds normally.
        let targetURL = directory.appendingPathComponent("target-do-not-delete.txt")
        try Data("keep".utf8).write(to: targetURL)
        let symlinkURL = directory.appendingPathComponent("symlink-gate.json")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: targetURL)
        let symlinkProbe = ProviderRequestGateTestProbe()
        let symlinkGate = ProviderRequestGate(
            now: clock.now,
            persistenceURL: symlinkURL,
            testProbe: symlinkProbe
        )
        let symlinkResult = try await symlinkGate.execute(providerIdentity: "symlink-id", generation: 0) { 3 }
        XCTAssertEqual(symlinkResult, 3)
        XCTAssertEqual(symlinkProbe.persistenceResetCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: symlinkURL.path))

        // 5. Non-regular directory fails open without deleting the directory.
        let dirURL = directory.appendingPathComponent("dir-gate.json")
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let dirProbe = ProviderRequestGateTestProbe()
        let dirGate = ProviderRequestGate(
            now: clock.now,
            persistenceURL: dirURL,
            testProbe: dirProbe
        )
        let dirResult = try await dirGate.execute(providerIdentity: "dir-id", generation: 0) { 4 }
        XCTAssertEqual(dirResult, 4)
        XCTAssertEqual(dirProbe.persistenceResetCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dirURL.path))

        // 6. Invalid entry schema fails open and removes invalid cache.
        let invalidEntryURL = directory.appendingPathComponent("invalid-entry-gate.json")
        try Data(#"{"entries":[{"identityHash":"bad","deadline":0,"failureClass":"429","failureCount":1}]}"#.utf8)
            .write(to: invalidEntryURL)
        let invalidEntryProbe = ProviderRequestGateTestProbe()
        let invalidEntryGate = ProviderRequestGate(
            now: clock.now,
            persistenceURL: invalidEntryURL,
            testProbe: invalidEntryProbe
        )
        let invalidEntryResult = try await invalidEntryGate.execute(providerIdentity: "invalid-entry-id", generation: 0) { 5 }
        XCTAssertEqual(invalidEntryResult, 5)
        XCTAssertEqual(invalidEntryProbe.persistenceResetCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: invalidEntryURL.path))

        // 7. Read failure fails open and proceeds normally.
        let readFailURL = directory.appendingPathComponent("read-fail-gate.json")
        try Data(#"{"entries":[]}"#.utf8).write(to: readFailURL)
        let readFailProbe = ProviderRequestGateTestProbe()
        readFailProbe.failNextReads(1)
        let readFailGate = ProviderRequestGate(
            now: clock.now,
            persistenceURL: readFailURL,
            testProbe: readFailProbe
        )
        let readFailResult = try await readFailGate.execute(providerIdentity: "read-fail-id", generation: 0) { 6 }
        XCTAssertEqual(readFailResult, 6)
        XCTAssertEqual(readFailProbe.persistenceResetCount, 1)

        // 8. Write failure does NOT block subsequent in-memory gate operations; active cooldown stays enforced in memory.
        let writeFailURL = directory.appendingPathComponent("write-fail-gate.json")
        let writeFailProbe = ProviderRequestGateTestProbe()
        writeFailProbe.failNextWrites(1)
        let writeFailGate = ProviderRequestGate(
            now: clock.now,
            persistenceURL: writeFailURL,
            testProbe: writeFailProbe
        )
        await writeFailGate.recordFailure(
            providerIdentity: "write-fail-id",
            generation: 0,
            failure: ProviderRateLimitError(retryAfterSeconds: 30, bodyByteCount: 0)
        )
        XCTAssertEqual(writeFailProbe.persistenceWriteFailureCount, 1)
        guard case .cooldown(let deadline, let failureClass) = await writeFailGate.preflight(
            providerIdentity: "write-fail-id",
            generation: 0
        ) else {
            return XCTFail("in-memory cooldown must remain active even when disk write fails")
        }
        XCTAssertEqual(failureClass, .rateLimit)
        XCTAssertEqual(deadline.timeIntervalSince(clock.now()), 30, accuracy: 0.001)
        let otherResult = try await writeFailGate.execute(providerIdentity: "other-healthy-id", generation: 0) { 7 }
        XCTAssertEqual(otherResult, 7)
    }

    func testGatePreflightDistinguishesAvailableBusyCooldownAndStaleWithoutAdmission() async throws {
        let now = Date()
        let identity = "preflight-private-provider"
        let gate = ProviderRequestGate(now: { now })

        let available = await gate.preflight(providerIdentity: identity, generation: 0)
        XCTAssertEqual(available, .available)

        for _ in 0..<3 {
            await gate.recordFailure(
                providerIdentity: identity,
                generation: 0,
                failure: ProviderError.httpStatus(503, "unavailable")
            )
        }
        let coolingDown = await gate.preflight(providerIdentity: identity, generation: 0)
        guard case .cooldown(let deadline, let failureClass) = coolingDown else {
            return XCTFail("expected cooldown preflight")
        }
        XCTAssertEqual(deadline.timeIntervalSince(now), 15, accuracy: 0.001)
        XCTAssertEqual(failureClass, .server5xx)

        await gate.invalidate(providerIdentity: identity, generation: 0)
        let stale = await gate.preflight(providerIdentity: identity, generation: 0)
        XCTAssertEqual(stale, .staleGeneration)
    }

    func testRequestGateSerializesSameIdentityButAllowsDifferentIdentity() async throws {
        let gate = ProviderRequestGate()
        let probe = RequestGateProbe()
        let first = Task {
            try await gate.execute(providerIdentity: "shared-provider", generation: 0) {
                await probe.markStarted()
                try await Task.sleep(nanoseconds: 200_000_000)
                return 1
            }
        }

        var started = false
        let deadline = Date().addingTimeInterval(2)
        while !started, Date() < deadline {
            started = await probe.hasStarted
            if !started { try await Task.sleep(nanoseconds: 10_000_000) }
        }
        XCTAssertTrue(started)

        do {
            _ = try await gate.execute(providerIdentity: "shared-provider", generation: 0) {
                2
            }
            XCTFail("same identity must be single-flight")
        } catch ProviderRequestGateError.busy {
            // Expected.
        }

        let different = try await gate.execute(providerIdentity: "different-provider", generation: 0) {
            3
        }
        XCTAssertEqual(different, 3)
        let firstValue = try await first.value
        XCTAssertEqual(firstValue, 1)
    }

    func testCooldownAvailabilityWaitIsReleasedImmediatelyByGenerationInvalidate() async throws {
        let now = Date()
        let gate = ProviderRequestGate(now: { now })
        do {
            _ = try await gate.execute(providerIdentity: "cooldown-provider", generation: 0) {
                throw ProviderRateLimitError(retryAfterSeconds: 15 * 60, bodyByteCount: 1)
            } as LLMResponse
            XCTFail("expected rate limit")
        } catch is ProviderRateLimitError {
            // Expected.
        }

        let probe = RequestGateProbe()
        let waiter = Task {
            await gate.waitForAvailability(providerIdentity: "cooldown-provider", generation: 0)
            await probe.markAvailabilityFinished()
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        let availabilityFinishedBeforeInvalidate = await probe.availabilityFinished
        XCTAssertFalse(availabilityFinishedBeforeInvalidate)

        await gate.invalidate(providerIdentity: "cooldown-provider", generation: 0)
        try await waitUntil { await probe.availabilityFinished }
        await waiter.value
    }

    func testNewGenerationWaiterWakesWhenOldOperationFinishesStale() async throws {
        let gate = ProviderRequestGate()
        let operation = SuspendedGateOperation()
        let completionProbe = GateAttemptCompletionProbe()
        let oldRequest = Task {
            do {
                _ = try await gate.executeWithHardTimeout(
                    providerIdentity: "generation-provider",
                    generation: 0,
                    timeoutNanoseconds: 5_000_000_000,
                    onAttemptCompletion: {
                        await completionProbe.recordCompletion()
                    }
                ) {
                    await operation.run()
                    return 1
                }
                XCTFail("old operation must be stale after invalidation")
            } catch ProviderRequestGateError.staleGeneration {
                // Expected after the old provider operation actually finishes.
            } catch {
                XCTFail("unexpected error: \(error)")
            }
        }
        try await waitUntil { await operation.started }

        await gate.invalidate(providerIdentity: "generation-provider", generation: 0)
        let preflightWhileOldTransportRuns = await gate.preflight(
            providerIdentity: "generation-provider",
            generation: 1
        )
        XCTAssertEqual(preflightWhileOldTransportRuns, .busy)
        let completionCountBeforeOldTransportFinishes = await completionProbe.completionCount
        XCTAssertEqual(completionCountBeforeOldTransportFinishes, 0)
        let waiterProbe = RequestGateProbe()
        let waiter = Task {
            await gate.waitForAvailability(providerIdentity: "generation-provider", generation: 1)
            await waiterProbe.markAvailabilityFinished()
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        let finishedBeforeOldOperation = await waiterProbe.availabilityFinished
        XCTAssertFalse(finishedBeforeOldOperation)

        await operation.finish()
        await oldRequest.value
        try await waitUntil { await waiterProbe.availabilityFinished }
        await waiter.value
        let finalCompletionCount = await completionProbe.completionCount
        XCTAssertEqual(finalCompletionCount, 1)
    }

    func testTimedOutGateAttemptRecordsOneFailureWhenCancelledOperationLaterFails() async throws {
        let now = Date()
        let identity = "timeout-owner"
        let gate = ProviderRequestGate(now: { now })
        for _ in 0..<2 {
            await gate.recordFailure(providerIdentity: identity, generation: 0, failure: TimeoutError())
        }
        let operation = SuspendedFailingGateOperation()
        let owner = Task {
            do {
                let _: Int = try await gate.executeWithHardTimeout(
                    providerIdentity: identity,
                    generation: 0,
                    timeoutNanoseconds: 20_000_000
                ) {
                    try await operation.run()
                }
                XCTFail("expected timeout")
            } catch is TimeoutError {
                // The gate records the owning attempt before exposing the timeout.
            } catch {
                XCTFail("unexpected error: \(error)")
            }
        }

        try await waitUntil { await operation.started }
        await owner.value
        let timeoutDeadline = await gate.cooldownDeadline(
            providerIdentity: identity,
            generation: 0
        )
        let unwrappedTimeoutDeadline = try XCTUnwrap(timeoutDeadline)
        XCTAssertEqual(unwrappedTimeoutDeadline.timeIntervalSince(now), 15, accuracy: 0.001)

        await operation.finish()
        var releasedWithCooldown = false
        let releaseDeadline = Date().addingTimeInterval(2)
        while !releasedWithCooldown, Date() < releaseDeadline {
            do {
                _ = try await gate.execute(providerIdentity: identity, generation: 0) { 1 }
                XCTFail("late provider error must preserve the timeout cooldown")
                break
            } catch ProviderRequestGateError.busy {
                try await Task.sleep(nanoseconds: 10_000_000)
            } catch ProviderRequestGateError.cooldown {
                releasedWithCooldown = true
            }
        }
        XCTAssertTrue(releasedWithCooldown)
        let finalDeadline = await gate.cooldownDeadline(
            providerIdentity: identity,
            generation: 0
        )
        let unwrappedFinalDeadline = try XCTUnwrap(finalDeadline)
        XCTAssertEqual(unwrappedFinalDeadline.timeIntervalSince(now), 15, accuracy: 0.001)
    }

    func testTimeoutAttemptOwnsFailureBeforeCancellationTriggeredLateErrorReleasesLease() async throws {
        let now = Date()
        let identity = "timeout-release-race"
        let gate = ProviderRequestGate(now: { now })
        for _ in 0..<2 {
            await gate.recordFailure(providerIdentity: identity, generation: 0, failure: TimeoutError())
        }
        let operation = CancellationTriggeredFailingGateOperation()

        do {
            let _: Int = try await gate.executeWithHardTimeout(
                providerIdentity: identity,
                generation: 0,
                timeoutNanoseconds: 20_000_000
            ) {
                try await operation.run()
            }
            XCTFail("expected timeout")
        } catch is TimeoutError {
            // Expected.
        }

        try await waitUntil { await operation.finished }
        let deadline = await gate.cooldownDeadline(
            providerIdentity: identity,
            generation: 0
        )
        let unwrappedDeadline = try XCTUnwrap(deadline)
        XCTAssertEqual(unwrappedDeadline.timeIntervalSince(now), 15, accuracy: 0.001)
        do {
            _ = try await gate.execute(providerIdentity: identity, generation: 0) { 1 }
            XCTFail("late 5xx must retain the owning timeout cooldown")
        } catch ProviderRequestGateError.cooldown {
            // Expected after the cancellation-triggered completion releases the lease.
        }
    }

    func testHardTimeoutBeforeTransportPreventsLateProviderStart() async throws {
        let identity = "timeout-before-transport"
        let clock = ProviderGateClock()
        let testProbe = ProviderRequestGateTestProbe()
        let admissionPause = GateAttemptAdmissionPause()
        let operationProbe = RequestGateProbe()
        let completionProbe = GateAttemptCompletionProbe()
        let gate = ProviderRequestGate(
            now: clock.now,
            testProbe: testProbe,
            afterAttemptAdmission: {
                await admissionPause.suspendIfNeeded()
            }
        )
        for _ in 0..<2 {
            await gate.recordFailure(providerIdentity: identity, generation: 0, failure: TimeoutError())
        }
        let request = Task<Int, Error> {
            try await gate.executeWithHardTimeout(
                providerIdentity: identity,
                generation: 0,
                timeoutNanoseconds: 20_000_000,
                onAttemptCompletion: {
                    await completionProbe.recordCompletion()
                }
            ) {
                await operationProbe.markStarted()
                return 1
            }
        }

        do {
            try await waitUntil { await admissionPause.hasEntered }
        } catch {
            request.cancel()
            await admissionPause.release()
            _ = try? await request.value
            throw error
        }
        let entered = await admissionPause.hasEntered
        guard entered else {
            request.cancel()
            await admissionPause.release()
            _ = try? await request.value
            return
        }

        var observedTimeout = false
        do {
            _ = try await request.value
            XCTFail("expected timeout before transport start")
        } catch is TimeoutError {
            observedTimeout = true
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        XCTAssertTrue(observedTimeout)

        let startCountBeforeRelease = await operationProbe.startCount
        let completionCountAtTimeout = await completionProbe.completionCount
        XCTAssertEqual(startCountBeforeRelease, 0)
        XCTAssertEqual(completionCountAtTimeout, 1)

        let preflight = await gate.preflight(providerIdentity: identity, generation: 0)
        switch preflight {
        case .cooldown(let deadline, let failureClass):
            XCTAssertEqual(failureClass, .timeout)
            XCTAssertEqual(deadline.timeIntervalSince(clock.now()), 15, accuracy: 0.001)
        default:
            XCTFail("pre-transport timeout must release busy ownership into cooldown")
        }

        await admissionPause.release()
        try await waitUntil { testProbe.rejectedTransportStartCount == 1 }
        let rejectedStarts = testProbe.rejectedTransportStartCount
        let providerStartsAfterRelease = await operationProbe.startCount
        let finalCompletionCount = await completionProbe.completionCount
        XCTAssertEqual(rejectedStarts, 1)
        XCTAssertEqual(providerStartsAfterRelease, 0)
        XCTAssertEqual(finalCompletionCount, 1)

        clock.advance(by: 16)
        let replacementProbe = RequestGateProbe()
        let replacement = try await gate.execute(
            providerIdentity: identity,
            generation: 0
        ) {
            await replacementProbe.markStarted()
            return 2
        }
        let replacementStartCount = await replacementProbe.startCount
        XCTAssertEqual(replacement, 2)
        XCTAssertEqual(replacementStartCount, 1)
        XCTAssertEqual(testProbe.admittedAttemptCount, 2)
    }

    func testGenerationInvalidateBeforeTransportAbortsOnlyStaleAttempt() async throws {
        let identity = "invalidate-before-transport"
        let testProbe = ProviderRequestGateTestProbe()
        let admissionPause = GateAttemptAdmissionPause()
        let staleOperationProbe = RequestGateProbe()
        let completionProbe = GateAttemptCompletionProbe()
        let gate = ProviderRequestGate(
            testProbe: testProbe,
            afterAttemptAdmission: {
                await admissionPause.suspendIfNeeded()
            }
        )
        let staleRequest = Task<Int, Error> {
            try await gate.executeWithHardTimeout(
                providerIdentity: identity,
                generation: 0,
                timeoutNanoseconds: 1_000_000_000,
                onAttemptCompletion: {
                    await completionProbe.recordCompletion()
                }
            ) {
                await staleOperationProbe.markStarted()
                return 1
            }
        }

        do {
            try await waitUntil { await admissionPause.hasEntered }
        } catch {
            staleRequest.cancel()
            await admissionPause.release()
            _ = try? await staleRequest.value
            throw error
        }
        let entered = await admissionPause.hasEntered
        guard entered else {
            staleRequest.cancel()
            await admissionPause.release()
            _ = try? await staleRequest.value
            return
        }

        await gate.invalidate(providerIdentity: identity, generation: 0)
        let completionCountAfterInvalidate = await completionProbe.completionCount
        let staleStartsAfterInvalidate = await staleOperationProbe.startCount
        XCTAssertEqual(completionCountAfterInvalidate, 1)
        XCTAssertEqual(staleStartsAfterInvalidate, 0)

        let replacementOperation = SuspendedGateOperation()
        let replacement = Task<Int, Error> {
            try await gate.execute(providerIdentity: identity, generation: 1) {
                await replacementOperation.run()
                return 2
            }
        }
        do {
            try await waitUntil { await replacementOperation.started }
        } catch {
            staleRequest.cancel()
            replacement.cancel()
            await admissionPause.release()
            await replacementOperation.finish()
            _ = try? await staleRequest.value
            _ = try? await replacement.value
            throw error
        }
        let replacementStarted = await replacementOperation.started
        guard replacementStarted else {
            staleRequest.cancel()
            replacement.cancel()
            await admissionPause.release()
            await replacementOperation.finish()
            _ = try? await staleRequest.value
            _ = try? await replacement.value
            return
        }

        var observedStaleGeneration = false
        do {
            _ = try await staleRequest.value
            XCTFail("expected stale generation after pre-transport invalidation")
        } catch ProviderRequestGateError.staleGeneration {
            observedStaleGeneration = true
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        XCTAssertTrue(observedStaleGeneration)

        let newAttemptStillBusy = await gate.preflight(
            providerIdentity: identity,
            generation: 1
        )
        XCTAssertEqual(newAttemptStillBusy, .busy)

        await admissionPause.release()
        do {
            try await waitUntil { testProbe.rejectedTransportStartCount == 1 }
        } catch {
            replacement.cancel()
            await replacementOperation.finish()
            _ = try? await replacement.value
            throw error
        }
        let rejectedStarts = testProbe.rejectedTransportStartCount
        let staleProviderStarts = await staleOperationProbe.startCount
        let finalCompletionCount = await completionProbe.completionCount
        XCTAssertEqual(rejectedStarts, 1)
        XCTAssertEqual(staleProviderStarts, 0)
        XCTAssertEqual(finalCompletionCount, 1)

        await replacementOperation.finish()
        let replacementValue = try await replacement.value
        XCTAssertEqual(replacementValue, 2)
        XCTAssertEqual(testProbe.admittedAttemptCount, 2)
        let cooldown = await gate.cooldownDeadline(
            providerIdentity: identity,
            generation: 1
        )
        XCTAssertNil(cooldown)
    }

    func testHardTimeoutAttemptCallerCancellationBeforeDeadlineDoesNotRecordFailure() async throws {
        let gate = ProviderRequestGate()
        let operation = SuspendedFailingGateOperation()
        let request = Task {
            try await gate.executeWithHardTimeout(
                providerIdentity: "cancel-before-timeout",
                generation: 0,
                timeoutNanoseconds: 1_000_000_000
            ) {
                try await operation.run()
            }
        }

        try await waitUntil { await operation.started }
        request.cancel()
        do {
            _ = try await request.value
            XCTFail("expected caller cancellation")
        } catch is CancellationError {
            // Expected before the hard-timeout task can claim the attempt.
        }
        await operation.finish()

        var released = false
        let releaseDeadline = Date().addingTimeInterval(2)
        while !released, Date() < releaseDeadline {
            do {
                let value = try await gate.execute(
                    providerIdentity: "cancel-before-timeout",
                    generation: 0
                ) { 2 }
                XCTAssertEqual(value, 2)
                released = true
            } catch ProviderRequestGateError.busy {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }
        XCTAssertTrue(released)
        let cooldown = await gate.cooldownDeadline(
            providerIdentity: "cancel-before-timeout",
            generation: 0
        )
        XCTAssertNil(cooldown)
    }

    func testCallerCancellationAfterAdmissionBeforeTransportAbortsAttempt() async throws {
        let identity = "cancel-after-admission"
        let testProbe = ProviderRequestGateTestProbe()
        let admissionPause = GateAttemptAdmissionPause()
        let operationProbe = RequestGateProbe()
        let gate = ProviderRequestGate(
            testProbe: testProbe,
            afterAttemptAdmission: {
                await admissionPause.suspendIfNeeded()
            }
        )
        let request = Task<Int, Error> {
            try await gate.executeWithHardTimeout(
                providerIdentity: identity,
                generation: 0,
                timeoutNanoseconds: 1_000_000_000
            ) {
                await operationProbe.markStarted()
                return 1
            }
        }

        try await waitUntil { await admissionPause.hasEntered }
        let entered = await admissionPause.hasEntered
        guard entered else {
            request.cancel()
            await admissionPause.release()
            _ = try? await request.value
            return
        }
        request.cancel()
        let cancelledOperationStarted = await operationProbe.hasStarted
        XCTAssertFalse(cancelledOperationStarted)
        let replacement = Task<Int, Error> {
            await gate.waitForAvailability(providerIdentity: identity, generation: 0)
            return try await gate.execute(providerIdentity: identity, generation: 0) {
                await operationProbe.markStarted()
                return 2
            }
        }
        try await waitUntil { await operationProbe.hasStarted }
        let replacementStarted = await operationProbe.hasStarted
        guard replacementStarted else {
            await admissionPause.release()
            replacement.cancel()
            _ = try? await replacement.value
            _ = try? await request.value
            return
        }
        let value = try await replacement.value
        XCTAssertEqual(value, 2)

        await admissionPause.release()
        do {
            _ = try await request.value
            XCTFail("expected caller cancellation")
        } catch is CancellationError {
            // The matching admitted attempt is aborted before transport starts.
        }

        let cooldown = await gate.cooldownDeadline(
            providerIdentity: identity,
            generation: 0
        )
        XCTAssertNil(cooldown)
        XCTAssertEqual(testProbe.admittedAttemptCount, 2)
        let finalStartCount = await operationProbe.startCount
        XCTAssertEqual(finalStartCount, 1)
    }

    func testCallerCancellationDoesNotCountCancellationResistantLateFailure() async throws {
        let gate = ProviderRequestGate()
        let operation = SuspendedFailingGateOperation()
        let request = Task {
            try await gate.execute(providerIdentity: "caller-cancel", generation: 0) {
                try await operation.run()
            }
        }

        try await waitUntil { await operation.started }
        request.cancel()
        await operation.finish()
        do {
            _ = try await request.value
            XCTFail("expected late provider failure")
        } catch {
            guard case ProviderError.httpStatus(let status, _) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertEqual(status, 503)
        }

        let cooldown = await gate.cooldownDeadline(
            providerIdentity: "caller-cancel",
            generation: 0
        )
        XCTAssertNil(cooldown)
        let value = try await gate.execute(providerIdentity: "caller-cancel", generation: 0) { 2 }
        XCTAssertEqual(value, 2)
    }

    func testFailureCountClampsAtSixteenAndPersistsMaximumCooldown() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateURL = directory.appendingPathComponent("gate.json")
        let now = Date()
        let identity = "clamped-provider"
        let gate = ProviderRequestGate(now: { now }, persistenceURL: stateURL)

        for _ in 0..<17 {
            await gate.recordFailure(
                providerIdentity: identity,
                generation: 0,
                failure: ProviderError.httpStatus(503, "unavailable")
            )
        }

        let data = try Data(contentsOf: stateURL)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try XCTUnwrap(object["entries"] as? [[String: Any]])
        let failureCount = try XCTUnwrap(entries.first?["failureCount"] as? NSNumber)
        XCTAssertEqual(failureCount.intValue, 16)

        let reloaded = ProviderRequestGate(now: { now }, persistenceURL: stateURL)
        let deadline = await reloaded.cooldownDeadline(
            providerIdentity: identity,
            generation: 0
        )
        let unwrappedDeadline = try XCTUnwrap(deadline)
        XCTAssertEqual(unwrappedDeadline.timeIntervalSince(now), 180, accuracy: 0.001)
    }

    func testPersistentGateWriterTrimsDeterministicallyAndExpiresAcrossRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateURL = directory.appendingPathComponent("gate.json")
        let now = Date()
        let identities = (0..<300).map { "provider-\($0)" }
        let gate = ProviderRequestGate(now: { now }, persistenceURL: stateURL)

        for identity in identities {
            await gate.recordFailure(
                providerIdentity: identity,
                generation: 0,
                failure: ProviderRateLimitError(retryAfterSeconds: 60, bodyByteCount: 0)
            )
        }

        let data = try Data(contentsOf: stateURL)
        XCTAssertLessThanOrEqual(data.count, 64 * 1_024)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try XCTUnwrap(object["entries"] as? [[String: Any]])
        XCTAssertLessThanOrEqual(entries.count, 256)

        let ordered = identities.sorted {
            ProviderRequestGate.identityHash($0) < ProviderRequestGate.identityHash($1)
        }
        let retainedIdentity = try XCTUnwrap(ordered.first)
        let trimmedIdentity = try XCTUnwrap(ordered.last)
        let reloaded = ProviderRequestGate(now: { now }, persistenceURL: stateURL)
        let includedDeadline = await reloaded.cooldownDeadline(
            providerIdentity: retainedIdentity,
            generation: 0
        )
        let excludedDeadline = await reloaded.cooldownDeadline(
            providerIdentity: trimmedIdentity,
            generation: 0
        )
        XCTAssertNotNil(includedDeadline)
        XCTAssertNil(excludedDeadline)

        let expired = ProviderRequestGate(
            now: { now.addingTimeInterval(61) },
            persistenceURL: stateURL
        )
        _ = await expired.cooldownDeadline(
            providerIdentity: retainedIdentity,
            generation: 0
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
    }

    func testStatCachedProviderRevisionReaderDoesNotCacheNilOrNonENOENTStatError() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let appSupport = directory.appendingPathComponent("AppSupport", isDirectory: true)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        let store = try FileProviderProfileStore.defaultStore(
            applicationSupportDirectory: appSupport,
            createDirectory: true
        )
        let knowTypeDir = store.fileURL.deletingLastPathComponent()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: knowTypeDir.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let reader = StatCachedProviderRevisionReader(store: store)
        // Missing file (ENOENT) -> cached as revision 0.
        XCTAssertEqual(reader.readRevision(), 0)
        XCTAssertEqual(reader.fullLoadCountForTesting, 1)

        // chmod 0o000 on knowTypeDir causes EACCES on stat (NOT ENOENT): must NOT hit cached .missing entry.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: knowTypeDir.path)
        XCTAssertNil(reader.readRevision())
        XCTAssertEqual(reader.fullLoadCountForTesting, 2)
        XCTAssertNil(reader.readRevision())
        XCTAssertEqual(reader.fullLoadCountForTesting, 3)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: knowTypeDir.path)

        // Corrupt providers.v2.json -> nil revision must NOT be cached across repeated reads.
        try Data("{corrupt".utf8).write(to: store.fileURL, options: .atomic)
        XCTAssertNil(reader.readRevision())
        XCTAssertEqual(reader.fullLoadCountForTesting, 4)
        XCTAssertNil(reader.readRevision())
        XCTAssertEqual(reader.fullLoadCountForTesting, 5)

        // Writing valid revision 1 recovers and caches cleanly.
        try FileManager.default.removeItem(at: store.fileURL)
        _ = try store.transactProfiles(expectedRevision: 0) { $0 }
        XCTAssertEqual(reader.readRevision(), 1)
        XCTAssertEqual(reader.fullLoadCountForTesting, 6)
        XCTAssertEqual(reader.readRevision(), 1)
        XCTAssertEqual(reader.fullLoadCountForTesting, 6)
    }

    func testMissingAPIKeyHitsFastPathWhileTransientKeychainErrorRetries() async throws {
        let cloudProfile = ProviderProfile(
            displayName: "Cloud",
            kind: .openAIChat,
            baseURL: URL(string: "https://api.example.com/v1")!,
            model: "gpt-4.1-mini",
            secretName: "cloud-secret",
            isDefault: true
        )
        let profileStore = StaticProviderProfileStore(
            file: ProviderProfilesFile(revision: 3, profiles: [cloudProfile])
        )
        let missingLoader = ProviderRuntimeLoader(
            profileStore: profileStore,
            secretStore: DictionarySecretStore(values: [:]),
            loadDefaultsWhenEmpty: false
        )
        let missingCounter = AtomicIntCounter()
        let missingRegistry = ProviderRuntimeRegistry(
            revisionLoader: { 3 },
            runtimeLoader: {
                missingCounter.increment()
                return missingLoader.loadDefaultProviderRuntime()
            },
            revisionUpdates: { AsyncStream { _ in } },
            capabilityReset: {},
            diagnosticSink: NoopProviderRuntimeDiagnosticSink(),
            requestGate: ProviderRequestGate()
        )
        for _ in 0..<4 {
            let lease = await missingRegistry.leaseForEligibleDispatch()
            XCTAssertNil(lease.provider)
            XCTAssertTrue(lease.isUnconfigured)
        }
        XCTAssertEqual(missingCounter.value, 1)

        // Keychain item-not-found is also deterministic unconfigured.
        let notFoundLoader = ProviderRuntimeLoader(
            profileStore: profileStore,
            secretStore: ErroringSecretStore(error: KeychainError.osStatus(errSecItemNotFound)),
            loadDefaultsWhenEmpty: false
        )
        XCTAssertTrue(try XCTUnwrap(notFoundLoader.loadDefaultProviderRuntime()).isUnconfigured)

        // Transient Keychain error remains isUnconfigured == false and retries.
        let authFailedLoader = ProviderRuntimeLoader(
            profileStore: profileStore,
            secretStore: ErroringSecretStore(error: KeychainError.osStatus(errSecAuthFailed)),
            loadDefaultsWhenEmpty: false
        )
        XCTAssertFalse(try XCTUnwrap(authFailedLoader.loadDefaultProviderRuntime()).isUnconfigured)
    }

    func testPreTransportInvalidationAndImplicitGenerationAdvanceThrowStaleGeneration() async throws {
        let identity = "implicit-advance"
        let pause = GateAttemptAdmissionPause()
        let operationProbe = RequestGateProbe()
        let gate = ProviderRequestGate(
            testProbe: ProviderRequestGateTestProbe(),
            afterAttemptAdmission: {
                await pause.suspendIfNeeded()
            }
        )
        let staleExecute = Task<Int, Error> {
            try await gate.execute(providerIdentity: identity, generation: 0) {
                await operationProbe.markStarted()
                return 1
            }
        }
        try await waitUntil { await pause.hasEntered }
        await gate.invalidate(providerIdentity: identity, generation: 0)
        await pause.release()
        do {
            _ = try await staleExecute.value
            XCTFail("expected staleGeneration")
        } catch ProviderRequestGateError.staleGeneration {
            // Expected instead of CancellationError.
        }
        let startedCount = await operationProbe.startCount
        XCTAssertEqual(startedCount, 0)

        // Implicit advance via preflight, beginAttempt (execute), and recordFailure closes pre-transport attempt.
        for (index, trigger) in ["preflight", "execute", "recordFailure"].enumerated() {
            let caseID = "implicit-\(trigger)"
            let casePause = GateAttemptAdmissionPause()
            let caseOp = RequestGateProbe()
            let caseCompletion = GateAttemptCompletionProbe()
            let caseGate = ProviderRequestGate(
                testProbe: ProviderRequestGateTestProbe(),
                afterAttemptAdmission: {
                    await casePause.suspendIfNeeded()
                }
            )
            let oldGen = UInt64(index)
            let newGen = oldGen + 1
            let task = Task<Int, Error> {
                try await caseGate.executeWithHardTimeout(
                    providerIdentity: caseID,
                    generation: oldGen,
                    timeoutNanoseconds: 5_000_000_000,
                    onAttemptCompletion: { await caseCompletion.recordCompletion() }
                ) {
                    await caseOp.markStarted()
                    return 1
                }
            }
            try await waitUntil { await casePause.hasEntered }
            switch trigger {
            case "preflight":
                let preflight = await caseGate.preflight(providerIdentity: caseID, generation: newGen)
                XCTAssertEqual(preflight, .available)
            case "execute":
                let nextValue = try await caseGate.execute(providerIdentity: caseID, generation: newGen) { 2 }
                XCTAssertEqual(nextValue, 2)
            default:
                await caseGate.recordFailure(
                    providerIdentity: caseID,
                    generation: newGen,
                    failure: ProviderError.httpStatus(500, "err")
                )
            }
            await casePause.release()
            do {
                _ = try await task.value
                XCTFail("expected staleGeneration for \(trigger)")
            } catch ProviderRequestGateError.staleGeneration {
                // Expected.
            }
            let starts = await caseOp.startCount
            let completions = await caseCompletion.completionCount
            XCTAssertEqual(starts, 0, "\(trigger) must not invoke stale operation")
            XCTAssertEqual(completions, 1, "\(trigger) must complete aborted attempt once")
        }
    }

    func testGateRetryableMaxCooldownLocalCommitBoundedEscalationAndSingleTimeoutPersist() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateURL = directory.appendingPathComponent("gate.json")
        let clock = ProviderGateClock()
        let probe = ProviderRequestGateTestProbe()
        let gate = ProviderRequestGate(now: clock.now, persistenceURL: stateURL, testProbe: probe)
        let identity = "retryable-max"

        // localCommit never sets a cooldown or writes persistence.
        for _ in 0..<5 {
            await gate.recordFailure(
                providerIdentity: identity,
                generation: 0,
                failure: CocoaError(.fileWriteUnknown),
                forcedClass: .localCommit
            )
        }
        let localCooldown = await gate.cooldownDeadline(providerIdentity: identity, generation: 0)
        XCTAssertNil(localCooldown)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))

        // Retryable failures must not shorten a longer existing active cooldown.
        for _ in 0..<4 {
            await gate.recordFailure(
                providerIdentity: identity,
                generation: 0,
                failure: ProviderError.httpStatus(503, "down")
            )
        }
        let expectedLongerRaw = await gate.cooldownDeadline(providerIdentity: identity, generation: 0)
        let expectedLonger = try XCTUnwrap(expectedLongerRaw)
        clock.advance(by: -50)
        await gate.recordFailure(
            providerIdentity: identity,
            generation: 0,
            failure: ProviderError.httpStatus(503, "down")
        )
        let afterEarlierClockRaw = await gate.cooldownDeadline(providerIdentity: identity, generation: 0)
        let afterEarlierClock = try XCTUnwrap(afterEarlierClockRaw)
        XCTAssertEqual(afterEarlierClock, expectedLonger)

        // Restart reading valid persisted deadline within maximumCooldownInterval must not trigger rewrite.
        clock.advance(by: 50.1)
        let readProbe = ProviderRequestGateTestProbe()
        readProbe.failNextWrites(1)
        let reloaded = ProviderRequestGate(now: clock.now, persistenceURL: stateURL, testProbe: readProbe)
        let reloadedDeadline = await reloaded.cooldownDeadline(providerIdentity: identity, generation: 0)
        XCTAssertEqual(reloadedDeadline, expectedLonger)
        XCTAssertEqual(readProbe.persistenceWriteFailureCount, 0)

        // Rate-limit escalation expiry is bounded when the clock jumps far backward.
        let rlID = "rl-escalation-bound"
        await gate.recordFailure(
            providerIdentity: rlID,
            generation: 0,
            failure: ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 0)
        )
        clock.advance(by: -100_000)
        _ = await gate.cooldownDeadline(providerIdentity: rlID, generation: 0)
        clock.advance(by: ProviderRequestGate.maximumCooldownInterval + 5 * 60 + 1)
        await gate.recordFailure(
            providerIdentity: rlID,
            generation: 0,
            failure: ProviderRateLimitError(retryAfterSeconds: nil, bodyByteCount: 0)
        )
        let resetDeadlineRaw = await gate.cooldownDeadline(providerIdentity: rlID, generation: 0)
        let resetDeadline = try XCTUnwrap(resetDeadlineRaw)
        XCTAssertEqual(resetDeadline.timeIntervalSince(clock.now()), 15, accuracy: 0.5)

        // Timeout below threshold does not persist; timeout reaching threshold persists once (not duplicated on late finish).
        let timeoutURL = directory.appendingPathComponent("timeout-gate.json")
        let timeoutProbe = ProviderRequestGateTestProbe()
        timeoutProbe.failNextWrites(10)
        let timeoutGate = ProviderRequestGate(now: clock.now, persistenceURL: timeoutURL, testProbe: timeoutProbe)
        let op1 = SuspendedGateOperation()
        do {
            _ = try await timeoutGate.executeWithHardTimeout(
                providerIdentity: "timeout-id",
                generation: 0,
                timeoutNanoseconds: 20_000_000
            ) {
                await op1.run()
                return 1
            }
            XCTFail("expected timeout")
        } catch is TimeoutError {}
        await op1.finish()
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(timeoutProbe.persistenceWriteFailureCount, 0)

        await timeoutGate.recordFailure(providerIdentity: "timeout-id", generation: 0, failure: TimeoutError())
        let op3 = SuspendedGateOperation()
        do {
            _ = try await timeoutGate.executeWithHardTimeout(
                providerIdentity: "timeout-id",
                generation: 0,
                timeoutNanoseconds: 20_000_000
            ) {
                await op3.run()
                return 3
            }
            XCTFail("expected timeout")
        } catch is TimeoutError {}
        await op3.finish()
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(timeoutProbe.persistenceWriteFailureCount, 1)
    }

    private func makeLazyRecommendationRuntime(
        providerRegistry: ProviderRuntimeRegistry
    ) -> LazyDefaultAIRecommendationRuntime {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return LazyDefaultAIRecommendationRuntime(
            providerRegistry: providerRegistry,
            environmentStore: EnvironmentDocumentStore(
                fileURL: directory.appendingPathComponent("ENV.md")
            ),
            correctionStore: CorrectionInstructionStore(
                fileURL: directory.appendingPathComponent("CORRECTION.md")
            ),
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceMilliseconds: 0
        )
    }
}

private actor RequestGateProbe {
    private var started = false
    private var starts = 0
    private var didFinishAvailabilityWait = false

    func markStarted() {
        started = true
        starts += 1
    }

    var hasStarted: Bool {
        started
    }

    var startCount: Int {
        starts
    }

    func markAvailabilityFinished() {
        didFinishAvailabilityWait = true
    }

    var availabilityFinished: Bool {
        didFinishAvailabilityWait
    }
}

private actor GateAttemptAdmissionPause {
    private var entered = false
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?

    var hasEntered: Bool {
        entered
    }

    func suspendIfNeeded() async {
        guard !entered else { return }
        entered = true
        guard !released else { return }
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

private actor GateAttemptCompletionProbe {
    private var completions = 0

    func recordCompletion() {
        completions += 1
    }

    var completionCount: Int {
        completions
    }
}

private actor GateAttemptCompletionPause {
    private var entered = false
    private var released = false
    private var completions = 0
    private var continuation: CheckedContinuation<Void, Never>?

    var hasEntered: Bool {
        entered
    }

    var completionCount: Int {
        completions
    }

    func suspendAndRecord() async {
        completions += 1
        entered = true
        guard !released else { return }
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                self.continuation = continuation
            }
        }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

private actor RegistryCapabilityResetPause {
    private var pausesNextReset = false
    private var entered = false
    private var released = false
    private var resets = 0
    private var continuation: CheckedContinuation<Void, Never>?

    var hasEntered: Bool {
        entered
    }

    var resetCount: Int {
        resets
    }

    func pauseNextReset() {
        pausesNextReset = true
        entered = false
        released = false
    }

    func reset() async {
        resets += 1
        guard pausesNextReset else { return }
        pausesNextReset = false
        entered = true
        guard !released else { return }
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                self.continuation = continuation
            }
        }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

private final class RegistryGenerationTransitionWaitProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var waits = 0

    var waitCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return waits
    }

    func recordWait() {
        lock.lock()
        waits += 1
        lock.unlock()
    }
}

private final class RegistryRevisionObservationProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var revisions: [UInt64] = []

    var observedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return revisions.count
    }

    func record(_ revision: UInt64) {
        lock.lock()
        revisions.append(revision)
        lock.unlock()
    }
}

private final class ProviderGateClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_000_000)

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by interval: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(interval)
        lock.unlock()
    }
}

private actor SuspendedGateOperation {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var started = false

    func run() async {
        started = true
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func finish() {
        continuation?.resume()
        continuation = nil
    }
}

private actor SuspendedFailingGateOperation {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var started = false

    func run() async throws -> Int {
        started = true
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
        throw ProviderError.httpStatus(503, "late failure")
    }

    func finish() {
        continuation?.resume()
        continuation = nil
    }
}

private actor CancellationTriggeredFailingGateOperation {
    private(set) var finished = false

    func run() async throws -> Int {
        while !Task.isCancelled {
            await Task.yield()
        }
        finished = true
        throw ProviderError.httpStatus(503, "late cancellation failure")
    }
}

final class ProviderRuntimeTestSource: @unchecked Sendable {
    private let lock = NSLock()
    private var revision: UInt64
    private var fingerprint: String
    private var provider: (any LLMProvider)?
    private var isUnconfigured: Bool
    private var runtimeOverride: ProviderRuntimeLoadResult?
    private var runtimeSequence: [ProviderRuntimeLoadResult?] = []
    private var runtimeLoadEnabled = true
    private var revisionReads = 0
    private var runtimeLoads = 0

    init(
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

    func loadRevision() -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        revisionReads += 1
        return revision
    }

    func loadRuntime() -> ProviderRuntimeLoadResult? {
        lock.lock()
        defer { lock.unlock() }
        runtimeLoads += 1
        guard runtimeLoadEnabled else {
            return nil
        }
        if !runtimeSequence.isEmpty {
            return runtimeSequence.removeFirst()
        }
        return runtimeOverride ?? ProviderRuntimeLoadResult(
            revision: revision,
            fingerprint: fingerprint,
            provider: provider,
            isUnconfigured: isUnconfigured
        )
    }

    func set(
        revision: UInt64,
        fingerprint: String,
        provider: (any LLMProvider)?,
        isUnconfigured: Bool = false
    ) {
        lock.lock()
        self.revision = revision
        self.fingerprint = fingerprint
        self.provider = provider
        self.isUnconfigured = provider == nil && isUnconfigured
        lock.unlock()
    }

    func setRuntimeLoadEnabled(_ enabled: Bool) {
        lock.lock()
        runtimeLoadEnabled = enabled
        lock.unlock()
    }

    func setRuntimeOverride(
        revision: UInt64,
        fingerprint: String,
        provider: (any LLMProvider)?
    ) {
        lock.lock()
        runtimeOverride = ProviderRuntimeLoadResult(
            revision: revision,
            fingerprint: fingerprint,
            provider: provider
        )
        lock.unlock()
    }

    func clearRuntimeOverride() {
        lock.lock()
        runtimeOverride = nil
        lock.unlock()
    }

    func setRuntimeSequence(_ results: [ProviderRuntimeLoadResult?]) {
        lock.lock()
        runtimeSequence = results
        lock.unlock()
    }

    var revisionReadCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return revisionReads
    }

    var runtimeLoadCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return runtimeLoads
    }
}

final class TestProviderRevisionSignal: @unchecked Sendable {
    let stream: AsyncStream<UInt64>
    private let continuation: AsyncStream<UInt64>.Continuation

    init() {
        let pair = Self.makeStream()
        self.stream = pair.stream
        self.continuation = pair.continuation
    }

    func send(_ revision: UInt64) {
        continuation.yield(revision)
    }

    private static func makeStream() -> (
        stream: AsyncStream<UInt64>,
        continuation: AsyncStream<UInt64>.Continuation
    ) {
        var continuation: AsyncStream<UInt64>.Continuation?
        let stream = AsyncStream<UInt64> { continuation = $0 }
        return (stream, continuation!)
    }
}

actor NamedLLMProvider: LLMProvider {
    nonisolated let providerName: String
    private let responseText: String
    private var requests: [LLMRequest] = []

    init(name: String, responseText: String) {
        self.providerName = name
        self.responseText = responseText
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        requests.append(request)
        return LLMResponse(candidates: [LLMCandidate(text: responseText, confidence: 0.9)])
    }

    var requestCount: Int { requests.count }
    var recordedRequests: [LLMRequest] { requests }
}

actor SuspendedGenerationLLMProvider: LLMProvider {
    nonisolated let providerName: String
    private var continuation: CheckedContinuation<LLMResponse, Error>?
    private(set) var requestCount = 0
    private(set) var cancellationCount = 0

    init(name: String) {
        self.providerName = name
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        requestCount += 1
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
            }
        } onCancel: {
            Task { await self.recordCancellation() }
        }
    }

    func finish(responseText: String) {
        continuation?.resume(
            returning: LLMResponse(candidates: [LLMCandidate(text: responseText, confidence: 0.9)])
        )
        continuation = nil
    }

    func finishWithFailure() {
        continuation?.resume(throwing: ProviderError.httpStatus(503, "unavailable"))
        continuation = nil
    }

    private func recordCancellation() {
        cancellationCount += 1
    }
}

func makeRegistry(
    source: ProviderRuntimeTestSource,
    signal: TestProviderRevisionSignal = TestProviderRevisionSignal(),
    capabilityReset: @escaping ProviderRuntimeRegistry.CapabilityReset = {},
    diagnosticSink: any ProviderRuntimeDiagnosticSink = NoopProviderRuntimeDiagnosticSink(),
    requestGate: ProviderRequestGate = ProviderRequestGate()
) -> ProviderRuntimeRegistry {
    ProviderRuntimeRegistry(
        revisionLoader: { source.loadRevision() },
        runtimeLoader: { source.loadRuntime() },
        revisionUpdates: { signal.stream },
        capabilityReset: capabilityReset,
        diagnosticSink: diagnosticSink,
        requestGate: requestGate
    )
}

actor AlwaysFailingGenerationLLMProvider: LLMProvider {
    nonisolated let providerName: String

    init(name: String) {
        self.providerName = name
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        throw ProviderError.httpStatus(503, "unavailable")
    }
}

func waitUntil(
    timeout: TimeInterval = 2,
    condition: @escaping @Sendable () async -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() {
            return
        }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("condition was not satisfied before timeout")
}

private struct StaticProviderProfileStore: ProviderProfileStore {
    let file: ProviderProfilesFile

    func loadProfiles() throws -> ProviderProfilesFile { file }
    func saveProfiles(_ profiles: ProviderProfilesFile) throws {}
}

private extension AIRecommendationState {
    var readyDisplayText: String? {
        guard case .ready(let candidate) = self else {
            return nil
        }
        return candidate.displayText
    }
}

private final class ProviderGateAttributesErrorFileManager: FileManager, @unchecked Sendable {
    private let targetPath: String
    private let error: NSError

    init(targetURL: URL, error: NSError) {
        self.targetPath = targetURL.path
        self.error = error
        super.init()
    }

    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        if path == targetPath { throw error }
        return try super.attributesOfItem(atPath: path)
    }
}

private final class AtomicIntCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

private final class FlakySecretStore: SecretStore, @unchecked Sendable {
    private struct TransientKeychainError: Error {}

    private let lock = NSLock()
    private let secretName: String
    private let value: String
    private var failuresRemaining: Int

    init(secretName: String, value: String, failuresRemaining: Int) {
        self.secretName = secretName
        self.value = value
        self.failuresRemaining = failuresRemaining
    }

    func secret(named name: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        if failuresRemaining > 0 {
            failuresRemaining -= 1
            throw TransientKeychainError()
        }
        return name == secretName ? value : nil
    }

    func setSecret(_ value: String, named name: String) throws {}
    func deleteSecret(named name: String) throws {}
}

private struct ErroringSecretStore: SecretStore, @unchecked Sendable {
    let error: Error

    func secret(named name: String) throws -> String? {
        throw error
    }

    func setSecret(_ value: String, named name: String) throws {}
    func deleteSecret(named name: String) throws {}
}

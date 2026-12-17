import CoreGraphics
import Foundation
import KnowTypeAI
@testable import KnowTypeInputMethod
import XCTest

final class AIAcceptedFeedbackTrackerTests: XCTestCase {
    func testDeleteInsideVerifiedAcceptedSpanRecordsFeedback() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 0
        )
        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 10, length: 0))
        let acceptedText = "这个方案需要继续推进"

        let acceptID = UUID()
        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: acceptID,
                acceptedText: acceptedText,
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 10 + (acceptedText as NSString).length, length: 0)
        tracker.verifyPostInsertCaret(client: client)

        XCTAssertTrue(tracker.observeDeleteBackward(client: client))
        try await Task.sleep(nanoseconds: 50_000_000)

        let records = store.allRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].acceptID, acceptID)
        XCTAssertEqual(records[0].deletedTexts, ["进"])
        XCTAssertEqual(records[0].deletedRanges.first?.location, 10 + (acceptedText as NSString).length - 1)
    }

    func testMarkedRangeProvidesAcceptedSpanStartWhenCompositionIsActive() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 0
        )
        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 12, length: 0))
        client.markedRange = NSRange(location: 10, length: 2)
        let acceptedText = "这个方案需要继续推进"

        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: acceptedText,
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 10 + (acceptedText as NSString).length, length: 0)
        tracker.verifyPostInsertCaret(client: client)

        XCTAssertTrue(tracker.observeDeleteBackward(client: client))
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(store.allRecords().count, 1)
        XCTAssertEqual(store.allRecords().first?.deletedTexts, ["进"])
    }

    func testTrackingOffsetRejectsDeletionInsideConfirmedPrefix() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 0
        )
        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 10, length: 0))
        let prefix = "我觉得这个方案"
        let suffix = "需要调整"
        let acceptedText = prefix + suffix
        let prefixLength = (prefix as NSString).length

        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: acceptedText,
                trackingText: suffix,
                trackingOffsetUTF16: prefixLength,
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 10 + (acceptedText as NSString).length, length: 0)
        tracker.verifyPostInsertCaret(client: client)

        client.selectedRangeValue = NSRange(location: 10 + prefixLength, length: 0)
        XCTAssertFalse(tracker.observeDeleteBackward(client: client))
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertTrue(store.allRecords().isEmpty)
    }

    func testTrackingOffsetRecordsDeletionInsideGeneratedSuffix() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 0
        )
        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 10, length: 0))
        let prefix = "我觉得这个方案"
        let suffix = "需要调整"
        let acceptedText = prefix + suffix
        let prefixLength = (prefix as NSString).length

        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: acceptedText,
                trackingText: suffix,
                trackingOffsetUTF16: prefixLength,
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 10 + (acceptedText as NSString).length, length: 0)
        tracker.verifyPostInsertCaret(client: client)

        XCTAssertTrue(tracker.observeDeleteBackward(client: client))
        try await Task.sleep(nanoseconds: 50_000_000)

        let record = try XCTUnwrap(store.allRecords().first)
        XCTAssertEqual(record.deletedTexts, ["整"])
        XCTAssertEqual(record.deletedRanges.first?.location, 10 + prefixLength + (suffix as NSString).length - 1)
    }

    func testMovedCursorCancelsTrackingWithoutFeedback() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 0
        )
        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 4, length: 0))
        let acceptedText = "这个方案"
        _ = tracker.armAcceptedSpan(
            acceptID: UUID(),
            acceptedText: acceptedText,
            schemaID: "pinyin_simp",
            appBundleID: "com.apple.TextEdit",
            provider: "test-provider",
            contextVersion: "ctx",
            client: client
        )
        client.selectedRangeValue = NSRange(location: 4 + (acceptedText as NSString).length, length: 0)
        tracker.verifyPostInsertCaret(client: client)

        client.selectedRangeValue = NSRange(location: 1, length: 0)
        XCTAssertFalse(tracker.observeDeleteBackward(client: client))
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertTrue(store.allRecords().isEmpty)
    }

    func testUnverifiedPreInsertRangeDoesNotArmTracker() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 0
        )
        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 4, length: 2))

        XCTAssertFalse(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: "这个方案",
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 8, length: 0)
        XCTAssertFalse(tracker.observeDeleteBackward(client: client))
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertTrue(store.allRecords().isEmpty)
    }

    func testFreshAdapterForSameUnderlyingClientKeepsTracking() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 0
        )
        let underlyingClient = NSObject()
        let acceptedText = "这个方案需要调整"
        let acceptClient = FeedbackTrackerClient(
            selectedRange: NSRange(location: 6, length: 0),
            identityObject: underlyingClient
        )
        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: acceptedText,
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: acceptClient
            )
        )

        let verifyClient = FeedbackTrackerClient(
            selectedRange: NSRange(location: 6 + (acceptedText as NSString).length, length: 0),
            identityObject: underlyingClient
        )
        tracker.verifyPostInsertCaret(client: verifyClient)
        let deleteClient = FeedbackTrackerClient(
            selectedRange: NSRange(location: 6 + (acceptedText as NSString).length, length: 0),
            identityObject: underlyingClient
        )

        XCTAssertTrue(tracker.observeDeleteBackward(client: deleteClient))
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(store.allRecords().count, 1)
    }

    func testReplacementCompositionPreservesPendingDeletionUntilCommit() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 10_000_000_000
        )
        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 10, length: 0))
        let acceptedText = "这个方案需要调整"
        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: acceptedText,
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: client
            )
        )
        let acceptedLength = (acceptedText as NSString).length
        client.selectedRangeValue = NSRange(location: 10 + acceptedLength, length: 0)
        tracker.verifyPostInsertCaret(client: client)
        XCTAssertTrue(tracker.observeDeleteBackward(client: client))

        client.selectedRangeValue = NSRange(location: 10 + acceptedLength - 1, length: 0)
        XCTAssertTrue(tracker.preserveForReplacementComposition(client: client))
        tracker.observeVerifiedReplacementCommit("优化", client: client)
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(store.allRecords().count, 1)
        XCTAssertEqual(store.allRecords().first?.replacementText, "优化")
    }

    func testReplacementCommitUsesMarkedRangeStartDuringActiveComposition() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 10_000_000_000
        )
        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 10, length: 0))
        let acceptedText = "这个方案需要调整"
        let acceptedLength = (acceptedText as NSString).length

        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: acceptedText,
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 10 + acceptedLength, length: 0)
        tracker.verifyPostInsertCaret(client: client)
        XCTAssertTrue(tracker.observeDeleteBackward(client: client))

        let activeEnd = 10 + acceptedLength - 1
        client.selectedRangeValue = NSRange(location: activeEnd, length: 0)
        XCTAssertTrue(tracker.preserveForReplacementComposition(client: client))

        // While composing replacement "youhua" (6 UTF-16 units), host reports caret at activeEnd + 6
        // and markedRange at {activeEnd, 6}.
        client.markedRange = NSRange(location: activeEnd, length: 6)
        client.selectedRangeValue = NSRange(location: activeEnd + 6, length: 0)
        tracker.observeVerifiedReplacementCommit("优化", client: client)
        try await Task.sleep(nanoseconds: 50_000_000)

        let record = try XCTUnwrap(store.allRecords().first)
        XCTAssertEqual(record.deletedTexts, ["整"])
        XCTAssertEqual(record.replacementText, "优化")
    }

    func testOutOfSpanReplacementCommitFlushesAndClearsPausedStrandedSpan() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 10_000_000_000
        )
        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 10, length: 0))
        let acceptedText = "这个方案需要调整"
        let acceptedLength = (acceptedText as NSString).length

        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: acceptedText,
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 10 + acceptedLength, length: 0)
        tracker.verifyPostInsertCaret(client: client)
        XCTAssertTrue(tracker.observeDeleteBackward(client: client))

        let activeEnd = 10 + acceptedLength - 1
        client.selectedRangeValue = NSRange(location: activeEnd, length: 0)
        // Pauses debounceTask (nil) while waiting for replacement commit.
        XCTAssertTrue(tracker.preserveForReplacementComposition(client: client))

        // Caret moved far outside span before commit.
        client.markedRange = nil
        client.selectedRangeValue = NSRange(location: 200, length: 0)
        tracker.observeVerifiedReplacementCommit("别处", client: client)
        try await Task.sleep(nanoseconds: 50_000_000)

        let records = store.allRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].deletedTexts, ["整"])
        XCTAssertNil(records[0].replacementText)

        // Span must be cleared rather than stranded.
        client.selectedRangeValue = NSRange(location: activeEnd, length: 0)
        XCTAssertFalse(tracker.observeDeleteBackward(client: client))
    }

    func testCancelInvalidatesInFlightDebounceGenerationAndRejectsInvalidRanges() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            debounceNanoseconds: 40_000_000
        )

        // Invalid / overflowing ranges must not arm or crash.
        let badClient = FeedbackTrackerClient(selectedRange: NSRange(location: Int.max - 1, length: 0))
        XCTAssertFalse(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: "你好世界",
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: badClient
            )
        )
        badClient.selectedRangeValue = NSRange(location: -1, length: 0)
        XCTAssertFalse(tracker.observeDeleteBackward(client: badClient))

        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 10, length: 0))
        let acceptedText = "这个方案"
        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: acceptedText,
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "test-provider",
                contextVersion: "ctx",
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 10 + (acceptedText as NSString).length, length: 0)
        tracker.verifyPostInsertCaret(client: client)
        XCTAssertTrue(tracker.observeDeleteBackward(client: client))

        // Cancel flushes atomically once and increments generation so the cancelled debounce task cannot double-flush.
        tracker.cancel(reason: "test-cancel")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(store.allRecords().count, 1)
    }

    func testFeedbackTrackerRespectsTTLKeepsInitialDenominatorAndFlushesSupersededSpan() async throws {
        let store = AIAcceptedFeedbackStore.inMemory()
        let clock = LockedTestClock(Date(timeIntervalSince1970: 1_000))
        let tracker = AIAcceptedFeedbackTracker(
            recorder: store,
            diagnosticSink: NoopAIRecommendationDiagnosticSink(),
            ttlSeconds: 10,
            debounceNanoseconds: 20_000_000,
            now: { clock.now }
        )
        let client = FeedbackTrackerClient(selectedRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: "一二三四",
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "p",
                contextVersion: "c",
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 4, length: 0)
        tracker.verifyPostInsertCaret(client: client)
        func waitForRecords(_ expected: Int) async -> [AIAcceptedFeedbackRecord] {
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                let current = store.allRecords()
                if current.count >= expected {
                    return current
                }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            return store.allRecords()
        }

        XCTAssertTrue(tracker.observeDeleteBackward(client: client))
        let firstRecords = await waitForRecords(1)
        XCTAssertEqual(firstRecords.count, 1)
        XCTAssertEqual(try XCTUnwrap(firstRecords.first).deletedRatio, 0.25, accuracy: 0.001)

        // Second delete uses initial tracked length (4), not shrunk length (3).
        client.selectedRangeValue = NSRange(location: 3, length: 0)
        XCTAssertTrue(tracker.observeDeleteBackward(client: client))
        clock.advance(by: 20)
        tracker.observeVerifiedReplacementCommit("替代", client: client)
        let recordsAfterExpiry = await waitForRecords(2)
        XCTAssertEqual(recordsAfterExpiry.count, 2)
        let secondRecord = try XCTUnwrap(recordsAfterExpiry.dropFirst().first)
        XCTAssertNil(secondRecord.replacementText)
        XCTAssertEqual(secondRecord.deletedRatio, 0.25, accuracy: 0.001)

        // Arming a new span flushes a pending prior span without dropping it.
        client.selectedRangeValue = NSRange(location: 0, length: 0)
        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: "甲乙丙丁",
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "p",
                contextVersion: "c",
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 4, length: 0)
        tracker.verifyPostInsertCaret(client: client)
        XCTAssertTrue(tracker.observeDeleteBackward(client: client))
        XCTAssertTrue(
            tracker.armAcceptedSpan(
                acceptID: UUID(),
                acceptedText: "新的一句",
                schemaID: "pinyin_simp",
                appBundleID: "com.apple.TextEdit",
                provider: "p",
                contextVersion: "c",
                client: client
            )
        )
        let finalRecords = await waitForRecords(3)
        XCTAssertEqual(finalRecords.count, 3)
    }
}

private final class LockedTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ initial: Date) {
        current = initial
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

private final class FeedbackTrackerClient: InputControllerClient, @unchecked Sendable {
    var selectedRangeValue: NSRange
    var bundleIdentifier: String? = "com.apple.TextEdit"
    var markedRange: NSRange?
    let identityObject: AnyObject

    init(selectedRange: NSRange, identityObject: AnyObject? = nil) {
        selectedRangeValue = selectedRange
        self.identityObject = identityObject ?? NSObject()
    }

    var selectedRange: NSRange {
        selectedRangeValue
    }

    var feedbackTrackingID: ObjectIdentifier {
        ObjectIdentifier(identityObject)
    }

    func firstRect(forCharacterRange _: NSRange) -> CGRect {
        .zero
    }

    func lineHeightRect(forCharacterIndex _: Int) -> CGRect {
        .zero
    }

    func setMarkedText(_: InputClientMarkedText, selectionRange _: NSRange, replacementRange _: NSRange) {}

    func insertText(_: String, replacementRange _: NSRange) {}
}

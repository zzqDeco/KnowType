import CryptoKit
import Foundation
import KnowTypeAI

final class AIAcceptedFeedbackTracker: @unchecked Sendable {
    private struct ActiveSpan {
        var acceptID: UUID
        var clientID: ObjectIdentifier
        var schemaID: String
        var appBundleID: String?
        var provider: String
        var contextVersion: String
        var acceptedTextHash: String
        var initialTrackedLengthUTF16: Int
        var currentText: String
        var startLocation: Int
        var endLocation: Int
        var createdAt: Date
        var isVerified: Bool
        var pendingRanges: [AIAcceptedFeedbackTextRange]
        var pendingTexts: [String]
        var pendingVisibleCharacterCount: Int
        var replacementText: String?
        var debounceTask: Task<Void, Never>?
    }

    private let recorder: (any AIAcceptedFeedbackRecording)?
    private let diagnosticSink: any AIRecommendationDiagnosticSink
    private let now: @Sendable () -> Date
    private let ttlSeconds: TimeInterval
    private let debounceNanoseconds: UInt64
    private let lock = NSLock()
    private var activeSpan: ActiveSpan?
    private var flushGeneration: UInt64 = 0

    init(
        recorder: (any AIAcceptedFeedbackRecording)?,
        diagnosticSink: any AIRecommendationDiagnosticSink,
        ttlSeconds: TimeInterval = 90,
        debounceNanoseconds: UInt64 = 500_000_000,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.recorder = recorder
        self.diagnosticSink = diagnosticSink
        self.ttlSeconds = ttlSeconds
        self.debounceNanoseconds = debounceNanoseconds
        self.now = now
    }

    deinit {
        lock.lock()
        activeSpan?.debounceTask?.cancel()
        activeSpan = nil
        lock.unlock()
    }

    func armAcceptedSpan(
        acceptID: UUID,
        acceptedText: String,
        trackingText: String? = nil,
        trackingOffsetUTF16: Int = 0,
        schemaID: String,
        appBundleID: String?,
        provider: String,
        contextVersion: String,
        client: InputControllerClient?
    ) -> Bool {
        guard recorder != nil,
              let client else {
            cancel(reason: "missing_recorder_or_client")
            return false
        }
        let selectedRange = client.selectedRange
        guard selectedRange.isValidCollapsedRange else {
            cancel(reason: "pre_insert_range_unverified")
            return false
        }
        let trackedText = trackingText ?? acceptedText
        let acceptedLength = (acceptedText as NSString).length
        let trackedLength = (trackedText as NSString).length
        guard trackedLength > 0,
              trackingOffsetUTF16 >= 0,
              let trackedEndInAccepted = NSRange.safeOffsetEndLocation(
                  from: trackingOffsetUTF16,
                  byUTF16Length: trackedLength
              ),
              trackedEndInAccepted <= acceptedLength else {
            cancel(reason: "empty_accepted_text")
            return false
        }
        guard let acceptedStartLocation = NSRange.safeInsertionStartLocation(
                  selectedRange: selectedRange,
                  markedRange: client.markedRange
              ),
              let startLocation = NSRange.safeOffsetEndLocation(
                  from: acceptedStartLocation,
                  byUTF16Length: trackingOffsetUTF16
              ),
              let endLocation = NSRange.safeOffsetEndLocation(
                  from: startLocation,
                  byUTF16Length: trackedLength
              ) else {
            cancel(reason: "pre_insert_range_unverified")
            return false
        }
        let active = ActiveSpan(
            acceptID: acceptID,
            clientID: client.feedbackTrackingID,
            schemaID: schemaID,
            appBundleID: appBundleID,
            provider: provider,
            contextVersion: contextVersion,
            acceptedTextHash: Self.hash(acceptedText),
            initialTrackedLengthUTF16: trackedLength,
            currentText: trackedText,
            startLocation: startLocation,
            endLocation: endLocation,
            createdAt: now(),
            isVerified: false,
            pendingRanges: [],
            pendingTexts: [],
            pendingVisibleCharacterCount: 0,
            replacementText: nil,
            debounceTask: nil
        )
        var priorRecordToDispatch: AIAcceptedFeedbackRecord?
        lock.lock()
        if let prior = activeSpan, !prior.pendingRanges.isEmpty {
            priorRecordToDispatch = flushPendingLocked(reason: "superseded_by_new_accept", clearsSpan: true)
        } else {
            activeSpan?.debounceTask?.cancel()
            flushGeneration &+= 1
        }
        activeSpan = active
        lock.unlock()
        dispatchFeedbackRecord(priorRecordToDispatch)
        return true
    }

    func verifyPostInsertCaret(client: InputControllerClient?) {
        guard let client else {
            cancel(reason: "post_insert_missing_client")
            return
        }
        lock.lock()
        guard let expectedAcceptID = activeSpan?.acceptID,
              let expectedClientID = activeSpan?.clientID else {
            lock.unlock()
            return
        }
        lock.unlock()
        guard client.feedbackTrackingID == expectedClientID else {
            cancel(reason: "post_insert_client_changed")
            return
        }
        let selectedRange = client.selectedRange
        lock.lock()
        guard var active = activeSpan,
              active.acceptID == expectedAcceptID else {
            lock.unlock()
            return
        }
        guard selectedRange.isValidCollapsedRange,
              selectedRange.location == active.endLocation else {
            lock.unlock()
            cancel(reason: "post_insert_caret_unverified")
            return
        }
        active.isVerified = true
        activeSpan = active
        lock.unlock()
    }

    func observeDeleteBackward(client: InputControllerClient?) -> Bool {
        guard let client else {
            cancel(reason: "delete_missing_client")
            return false
        }
        lock.lock()
        guard let expectedAcceptID = activeSpan?.acceptID else {
            lock.unlock()
            return false
        }
        lock.unlock()
        let selectedRange = client.selectedRange
        lock.lock()
        guard var active = activeSpan,
              active.acceptID == expectedAcceptID else {
            lock.unlock()
            return false
        }
        guard active.isVerified else {
            lock.unlock()
            cancel(reason: "delete_before_verified")
            return false
        }
        guard now().timeIntervalSince(active.createdAt) <= ttlSeconds else {
            lock.unlock()
            cancel(reason: "expired")
            return false
        }
        guard client.feedbackTrackingID == active.clientID else {
            lock.unlock()
            cancel(reason: "delete_client_changed")
            return false
        }
        guard let deleteRange = Self.deletedRange(
            for: selectedRange,
            activeStart: active.startLocation,
            activeEnd: active.endLocation,
            currentText: active.currentText
        ) else {
            lock.unlock()
            cancel(reason: "delete_range_unverified")
            return false
        }
        let relativeRange = NSRange(
            location: deleteRange.location - active.startLocation,
            length: deleteRange.length
        )
        let deletedText = (active.currentText as NSString).substring(with: relativeRange)
        active.currentText = (active.currentText as NSString)
            .replacingCharacters(in: relativeRange, with: "")
        active.endLocation -= deleteRange.length
        active.pendingRanges.append(
            AIAcceptedFeedbackTextRange(
                location: deleteRange.location,
                length: deleteRange.length
            )
        )
        active.pendingTexts.append(deletedText)
        active.pendingVisibleCharacterCount += deletedText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .count
        activeSpan = active
        lock.unlock()
        scheduleFlush()
        return true
    }

    func observeVerifiedReplacementCommit(_ text: String, client: InputControllerClient?) {
        let hasReplacementText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        lock.lock()
        guard let snapshot = activeSpan,
              snapshot.isVerified,
              !snapshot.pendingRanges.isEmpty else {
            lock.unlock()
            return
        }
        if now().timeIntervalSince(snapshot.createdAt) > ttlSeconds {
            let expiredRecord = flushPendingLocked(reason: "expired", clearsSpan: true)
            lock.unlock()
            dispatchFeedbackRecord(expiredRecord)
            return
        }
        let expectedAcceptID = snapshot.acceptID
        let expectedClientID = snapshot.clientID
        let hadPausedDebounce = snapshot.debounceTask == nil
        lock.unlock()

        guard let client,
              hasReplacementText,
              client.feedbackTrackingID == expectedClientID else {
            if hadPausedDebounce {
                flushPending(
                    reason: "replacement_commit_unverified",
                    expectedAcceptID: expectedAcceptID,
                    expectedGeneration: nil,
                    clearsSpan: true
                )
            }
            return
        }

        let selectedRange = client.selectedRange
        let markedRange = client.markedRange
        let insertionStartLocation: Int?
        if selectedRange.isValidCollapsedRange {
            insertionStartLocation = NSRange.safeInsertionStartLocation(
                selectedRange: selectedRange,
                markedRange: markedRange
            )
        } else if let markedRange,
                  markedRange.length > 0,
                  let markedEnd = markedRange.safeEndLocation,
                  let selectedEnd = selectedRange.safeEndLocation,
                  selectedRange.location >= markedRange.location,
                  selectedEnd <= markedEnd {
            insertionStartLocation = markedRange.location
        } else {
            insertionStartLocation = nil
        }

        var recordToDispatch: AIAcceptedFeedbackRecord?
        lock.lock()
        guard var active = activeSpan,
              active.acceptID == expectedAcceptID,
              active.isVerified,
              !active.pendingRanges.isEmpty else {
            lock.unlock()
            return
        }
        if now().timeIntervalSince(active.createdAt) > ttlSeconds {
            recordToDispatch = flushPendingLocked(reason: "expired", clearsSpan: true)
        } else if let insertionStartLocation,
                  insertionStartLocation >= active.startLocation,
                  insertionStartLocation <= active.endLocation {
            active.replacementText = text
            activeSpan = active
            recordToDispatch = flushPendingLocked(reason: "replacement_commit", clearsSpan: true)
        } else if active.debounceTask == nil {
            recordToDispatch = flushPendingLocked(reason: "replacement_commit_unverified", clearsSpan: true)
        }
        lock.unlock()
        dispatchFeedbackRecord(recordToDispatch)
    }

    func preserveForReplacementComposition(client: InputControllerClient?) -> Bool {
        guard let client else {
            cancel(reason: "replacement_composition_missing_client")
            return false
        }
        lock.lock()
        guard let expectedAcceptID = activeSpan?.acceptID else {
            lock.unlock()
            return false
        }
        lock.unlock()

        let selectedRange = client.selectedRange
        lock.lock()
        guard var active = activeSpan,
              active.acceptID == expectedAcceptID else {
            lock.unlock()
            return false
        }
        guard active.isVerified,
              !active.pendingRanges.isEmpty,
              now().timeIntervalSince(active.createdAt) <= ttlSeconds,
              client.feedbackTrackingID == active.clientID,
              selectedRange.isValidCollapsedRange,
              selectedRange.location >= active.startLocation,
              selectedRange.location <= active.endLocation else {
            lock.unlock()
            cancel(reason: "replacement_composition_unverified")
            return false
        }
        active.debounceTask?.cancel()
        active.debounceTask = nil
        flushGeneration &+= 1
        activeSpan = active
        lock.unlock()
        return true
    }

    func cancel(reason: String) {
        var recordToDispatch: AIAcceptedFeedbackRecord?
        var didCancelWithoutFlush = false
        lock.lock()
        if let active = activeSpan {
            if !active.pendingRanges.isEmpty {
                recordToDispatch = flushPendingLocked(reason: reason, clearsSpan: true)
            } else {
                active.debounceTask?.cancel()
                flushGeneration &+= 1
                activeSpan = nil
                didCancelWithoutFlush = true
            }
        }
        lock.unlock()
        if let recordToDispatch {
            dispatchFeedbackRecord(recordToDispatch)
        } else if didCancelWithoutFlush {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .acceptedFeedbackTrackingCancelled,
                    reason: reason
                )
            )
        }
    }

    private func scheduleFlush() {
        lock.lock()
        guard var active = activeSpan,
              !active.pendingRanges.isEmpty else {
            lock.unlock()
            return
        }
        active.debounceTask?.cancel()
        flushGeneration &+= 1
        let expectedAcceptID = active.acceptID
        let expectedGeneration = flushGeneration
        let delay = debounceNanoseconds
        let task = Task.detached(priority: .utility) { [weak self] in
            guard let self else {
                return
            }
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }
            guard !Task.isCancelled else {
                return
            }
            self.flushPending(
                reason: "delete_idle",
                expectedAcceptID: expectedAcceptID,
                expectedGeneration: expectedGeneration,
                clearsSpan: false
            )
        }
        active.debounceTask = task
        activeSpan = active
        lock.unlock()
    }

    private func flushPending(
        reason: String,
        expectedAcceptID: UUID? = nil,
        expectedGeneration: UInt64? = nil,
        clearsSpan: Bool = true
    ) {
        lock.lock()
        let record = flushPendingLocked(
            reason: reason,
            expectedAcceptID: expectedAcceptID,
            expectedGeneration: expectedGeneration,
            clearsSpan: clearsSpan
        )
        lock.unlock()
        dispatchFeedbackRecord(record)
    }

    private func flushPendingLocked(
        reason: String,
        expectedAcceptID: UUID? = nil,
        expectedGeneration: UInt64? = nil,
        clearsSpan: Bool
    ) -> AIAcceptedFeedbackRecord? {
        guard var active = activeSpan,
              !active.pendingRanges.isEmpty else {
            return nil
        }
        if let expectedAcceptID, active.acceptID != expectedAcceptID {
            return nil
        }
        if let expectedGeneration, flushGeneration != expectedGeneration {
            return nil
        }
        active.debounceTask?.cancel()
        active.debounceTask = nil
        flushGeneration &+= 1
        let deletedLength = active.pendingRanges.reduce(0) { $0 + $1.length }
        let acceptedLength = max(1, active.initialTrackedLengthUTF16)
        let deletedRatio = min(1, Double(deletedLength) / Double(acceptedLength))
        let strength = Self.strength(
            deletedRatio: deletedRatio,
            visibleCharacterCount: active.pendingVisibleCharacterCount
        )
        let record = AIAcceptedFeedbackRecord(
            acceptID: active.acceptID,
            schemaID: active.schemaID,
            appBundleID: active.appBundleID,
            provider: active.provider,
            contextVersion: active.contextVersion,
            acceptedTextHash: active.acceptedTextHash,
            deletedRanges: active.pendingRanges,
            deletedTexts: active.pendingTexts,
            deletedVisibleCharacterCount: active.pendingVisibleCharacterCount,
            deletedRatio: deletedRatio,
            strength: strength,
            replacementText: active.replacementText,
            reason: reason
        )
        active.pendingRanges = []
        active.pendingTexts = []
        active.pendingVisibleCharacterCount = 0
        active.replacementText = nil
        if clearsSpan || active.currentText.isEmpty || reason != "delete_idle" {
            activeSpan = nil
        } else {
            activeSpan = active
        }
        return record
    }

    private func dispatchFeedbackRecord(_ record: AIAcceptedFeedbackRecord?) {
        guard let record, let recorder else {
            return
        }
        Task.detached(priority: .utility) {
            await recorder.recordAcceptedFeedback(record)
        }
    }

    private static func deletedRange(
        for selectedRange: NSRange,
        activeStart: Int,
        activeEnd: Int,
        currentText: String
    ) -> NSRange? {
        guard let selectedEnd = selectedRange.safeEndLocation,
              selectedRange.location >= activeStart,
              selectedRange.location <= activeEnd else {
            return nil
        }
        if selectedRange.length > 0 {
            guard selectedEnd <= activeEnd else {
                return nil
            }
            return selectedRange
        }
        guard selectedRange.location > activeStart else {
            return nil
        }
        let relativeIndex = selectedRange.location - activeStart - 1
        guard relativeIndex >= 0,
              relativeIndex < (currentText as NSString).length else {
            return nil
        }
        let composedRange = (currentText as NSString)
            .rangeOfComposedCharacterSequence(at: relativeIndex)
        guard let deleteLocation = NSRange.safeOffsetEndLocation(
                  from: activeStart,
                  byUTF16Length: composedRange.location
              ) else {
            return nil
        }
        return NSRange(
            location: deleteLocation,
            length: composedRange.length
        )
    }

    private static func strength(
        deletedRatio: Double,
        visibleCharacterCount: Int
    ) -> AIAcceptedFeedbackStrength {
        if deletedRatio >= 0.8 || visibleCharacterCount >= 12 {
            return .strong
        }
        if deletedRatio >= 0.35 || visibleCharacterCount >= 4 {
            return .medium
        }
        return .weak
    }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

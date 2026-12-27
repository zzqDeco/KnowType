import Foundation
import KnowTypeAI
import KnowTypeCore
#if canImport(AppKit)
import AppKit
#endif

struct InputAIAcceptanceCommitContext {
    var text: String
    var rawInput: String
    var schemaID: String
    var appBundleID: String?
    var acceptedAIRecommendation: AIRecommendationCandidate?
    var acceptID: UUID?
    var selectedNativeCandidateSource: String?
    var prefixCandidateSource: String?
    var deleteCountBeforeCommit: Int
    var client: InputControllerClient?
}

struct InputAIAcceptanceFeedbackContext {
    var text: String
    var schemaID: String
    var appBundleID: String?
    var acceptedAIRecommendation: AIRecommendationCandidate?
    var client: InputControllerClient?
}

struct InputAIAcceptanceCommitEffects: Equatable {
    var shouldRecordLexicalCommit: Bool
}

/// Coordinates AI accepted-feedback span tracking, accepted-learning records, and typing-event side effects.
///
/// Concurrency contract:
/// - Main-thread / `MainActor` confined for mutable state (`runtimePreferences` and `feedbackTracker`).
/// - Asynchronous persistence and context-event tasks (`Task.detached`) capture only immutable
///   value snapshots (`AITypingEvent`, `AIAcceptedLearningRecord`) and `Sendable` recorder protocols,
///   never mutating `self` off the main thread.
/// - Marked `@unchecked Sendable` so `InputControllerCoordinator` can invoke post-insert caret
///   verification from `MainActor` callbacks without breaking synchronous IMK callers.
final class InputAIAcceptanceRuntime: @unchecked Sendable {
    private let contextEventRecorder: (any AIContextEventRecording)?
    private let acceptedLearningRecorder: (any AIAcceptedLearningRecording)?
    private let feedbackTracker: AIAcceptedFeedbackTracker
    private let diagnosticSink: any AIRecommendationDiagnosticSink
    private let canRequestAIRecommendations: Bool
    private var runtimePreferences: InputMethodRuntimePreferences

    init(
        contextEventRecorder: (any AIContextEventRecording)?,
        acceptedLearningRecorder: (any AIAcceptedLearningRecording)?,
        acceptedFeedbackRecorder: (any AIAcceptedFeedbackRecording)?,
        diagnosticSink: any AIRecommendationDiagnosticSink,
        canRequestAIRecommendations: Bool,
        runtimePreferences: InputMethodRuntimePreferences
    ) {
        self.contextEventRecorder = contextEventRecorder
        self.acceptedLearningRecorder = acceptedLearningRecorder
        self.feedbackTracker = AIAcceptedFeedbackTracker(
            recorder: acceptedFeedbackRecorder,
            diagnosticSink: diagnosticSink
        )
        self.diagnosticSink = diagnosticSink
        self.canRequestAIRecommendations = canRequestAIRecommendations
        self.runtimePreferences = runtimePreferences
    }

    func updateRuntimePreferences(_ preferences: InputMethodRuntimePreferences) {
        runtimePreferences = preferences
    }

    func prepareAcceptedFeedbackTracking(context: InputAIAcceptanceFeedbackContext) -> UUID? {
        guard let candidate = context.acceptedAIRecommendation,
              candidate.displayText == context.text else {
            return nil
        }
        guard !TextProtection.containsSecretLikeContent(context.text) else {
            diagnosticSink.record(
                AIRecommendationDiagnosticEvent(
                    stage: .acceptedFeedbackTrackingCancelled,
                    reason: "secret_like_text"
                )
            )
            return nil
        }
        let acceptID = UUID()
        let trackingTarget = Self.acceptedFeedbackTrackingTarget(
            text: context.text,
            acceptedAIRecommendation: candidate
        )
        _ = feedbackTracker.armAcceptedSpan(
            acceptID: acceptID,
            acceptedText: context.text,
            trackingText: trackingTarget.text,
            trackingOffsetUTF16: trackingTarget.offsetUTF16,
            schemaID: context.schemaID,
            appBundleID: context.appBundleID,
            provider: candidate.provider,
            contextVersion: candidate.contextVersion,
            client: context.client
        )
        return acceptID
    }

    func recordCommit(context: InputAIAcceptanceCommitContext) -> InputAIAcceptanceCommitEffects {
        let commitKind = commitKind(for: context)
        let candidateSource = candidateSource(for: context)
        let containsSecret = TextProtection.containsSecretLikeContent(context.text)
            || TextProtection.containsSecretLikeContent(context.rawInput)
        if commitKind == .ai {
            if containsSecret {
                diagnosticSink.record(
                    AIRecommendationDiagnosticEvent(
                        stage: .acceptedLearningSkippedSecret,
                        reason: "secret_like_text"
                    )
                )
            } else {
                recordAcceptedAICommit(
                    context: context,
                    candidateSource: candidateSource
                )
            }
        } else {
            feedbackTracker.observeVerifiedReplacementCommit(context.text, client: context.client)
        }
        guard !containsSecret else {
            return InputAIAcceptanceCommitEffects(shouldRecordLexicalCommit: false)
        }
        recordTypingEventIfNeeded(
            context: context,
            commitKind: commitKind,
            candidateSource: candidateSource
        )
        return InputAIAcceptanceCommitEffects(shouldRecordLexicalCommit: true)
    }

    func recordExternalDelete(appBundleID: String?) {
        guard let contextEventRecorder,
              canRequestAIRecommendations,
              runtimePreferences.cloudContinuationEnabled else {
            return
        }
        let event = AITypingEvent(
            appBundleID: appBundleID,
            appName: Self.resolvedAppName(for: appBundleID),
            rawInput: nil,
            committedText: nil,
            commitKind: .externalDelete,
            candidateSource: "external-delete",
            deleteCountBeforeCommit: 1
        )
        Task.detached(priority: .utility) { [contextEventRecorder] in
            await contextEventRecorder.record(event)
        }
    }

    func observeDeleteBackward(client: InputControllerClient?) -> Bool {
        feedbackTracker.observeDeleteBackward(client: client)
    }

    func cancelFeedback(reason: String) {
        feedbackTracker.cancel(reason: reason)
    }

    func verifyPostInsertCaret(client: InputControllerClient?) {
        feedbackTracker.verifyPostInsertCaret(client: client)
    }

    func preserveFeedbackForReplacementComposition(client: InputControllerClient?) -> Bool {
        feedbackTracker.preserveForReplacementComposition(client: client)
    }

    private func recordAcceptedAICommit(
        context: InputAIAcceptanceCommitContext,
        candidateSource: String
    ) {
        guard let acceptedLearningRecorder,
              let candidate = context.acceptedAIRecommendation,
              candidate.displayText == context.text else {
            return
        }
        let lockedPrefix = candidate.prefixText.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = AIAcceptedLearningRecord(
            acceptID: context.acceptID,
            schemaID: context.schemaID,
            appBundleID: context.appBundleID,
            rawInput: context.rawInput.isEmpty ? nil : context.rawInput,
            lockedPrefix: lockedPrefix.isEmpty ? nil : lockedPrefix,
            acceptedText: context.text,
            provider: candidate.provider,
            contextVersion: candidate.contextVersion,
            candidateSource: candidateSource
        )
        Task.detached(priority: .utility) { [acceptedLearningRecorder] in
            await acceptedLearningRecorder.recordAcceptedAI(record)
        }
    }

    private func recordTypingEventIfNeeded(
        context: InputAIAcceptanceCommitContext,
        commitKind: AITypingCommitKind,
        candidateSource: String
    ) {
        guard let contextEventRecorder,
              canRequestAIRecommendations,
              runtimePreferences.cloudContinuationEnabled,
              !context.text.isEmpty else {
            return
        }
        let event = AITypingEvent(
            appBundleID: context.appBundleID,
            appName: Self.resolvedAppName(for: context.appBundleID),
            rawInput: context.rawInput.isEmpty ? nil : context.rawInput,
            committedText: context.text,
            commitKind: commitKind,
            candidateSource: candidateSource,
            deleteCountBeforeCommit: context.deleteCountBeforeCommit
        )
        Task.detached(priority: .utility) { [contextEventRecorder] in
            await contextEventRecorder.record(event)
        }
    }

    private func commitKind(for context: InputAIAcceptanceCommitContext) -> AITypingCommitKind {
        if context.acceptedAIRecommendation != nil {
            return .ai
        }
        if context.text == context.rawInput {
            return .raw
        }
        if context.rawInput.isEmpty {
            return .symbol
        }
        return .traditional
    }

    private func candidateSource(for context: InputAIAcceptanceCommitContext) -> String {
        if let candidate = context.acceptedAIRecommendation {
            return "ai:\(candidate.provider)"
        }
        if context.text == context.rawInput {
            return "raw"
        }
        if let selectedNativeCandidateSource = context.selectedNativeCandidateSource {
            return selectedNativeCandidateSource
        }
        if let prefixCandidateSource = context.prefixCandidateSource {
            return prefixCandidateSource
        }
        return context.rawInput.isEmpty ? "symbol" : "traditional"
    }

    private static func acceptedFeedbackTrackingTarget(
        text: String,
        acceptedAIRecommendation candidate: AIRecommendationCandidate
    ) -> (text: String, offsetUTF16: Int) {
        guard candidate.continuationText != nil,
              let slice = generatedContinuationSlice(in: text, prefix: candidate.prefixText) else {
            return (text, 0)
        }
        return slice
    }

    static func resolvedAppName(for appBundleID: String?) -> String? {
        guard let appBundleID, !appBundleID.isEmpty else {
            return appBundleID
        }
        #if canImport(AppKit)
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: appBundleID)
        if let localizedName = (running.first(where: \.isActive) ?? running.first)?
            .localizedName?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !localizedName.isEmpty {
            return localizedName
        }
        #endif
        return appBundleID
    }

    static func generatedContinuationSlice(
        in text: String,
        prefix: String
    ) -> (text: String, offsetUTF16: Int)? {
        guard !prefix.isEmpty,
              text.hasPrefix(prefix),
              let splitIndex = text.index(text.startIndex, offsetBy: prefix.count, limitedBy: text.endIndex),
              splitIndex < text.endIndex,
              text[..<splitIndex] == prefix else {
            return nil
        }
        let generatedText = String(text[splitIndex...])
        guard !generatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let offsetUTF16 = text.utf16.distance(from: text.startIndex, to: splitIndex)
        return (generatedText, offsetUTF16)
    }
}

import CoreGraphics
import Foundation
import KnowTypeAI
import KnowTypeCore

struct InputCandidatePanelPublicationSnapshot: Sendable, Equatable {
    var rawInput: String
    var compositionID: Int
    var rawRevision: Int
    var suggestion: SuggestionResponse?
    var lastSuggestionRawInput: String?
    var nativeIsActive: Bool
    var nativeHasActiveInput: Bool
}

struct InputCandidatePanelPublicationRequest: Sendable, Equatable {
    var snapshot: InputCandidatePanelPublicationSnapshot
    var anchorResult: CandidateAnchorResult
    var placementPreference: CandidatePanelPlacementPreference
    var clientWindowLevel: Int = 0
    var preeditDisplayText: String?
    var aiRecommendation: AIRecommendationState
    var modeStatusText: String? = nil
    var symbolCandidates: [InputSymbolCandidate] = []
    var savedPageSize: Int
    var effectivePageSize: Int
    var layoutMode: CandidatePanelLayoutMode
    var preferredSelection: CandidatePanelSelection?
}

struct InputCandidatePanelReanchorSnapshot: Sendable, Equatable {
    var rawInput: String
    var compositionID: Int
    var hasActiveComposition: Bool
}

struct InputCandidatePanelPublicationResult: Sendable, Equatable {
    var state: CandidatePanelState
    var selection: CandidatePanelSelection?
    var isVisible: Bool
    var visibilityReason: CandidatePanelVisibilityReason
    var didHide: Bool
}

struct InputCandidatePanelOverlayRequest: Sendable, Equatable {
    var rawInput: String
    var compositionID: Int
    var rawRevision: Int
    var anchorResult: CandidateAnchorResult
    var placementPreference: CandidatePanelPlacementPreference
    var clientWindowLevel: Int = 0
    var preeditDisplayText: String?
    var modeStatusText: String?
    var symbolCandidates: [InputSymbolCandidate]
    var pageSize: Int
    var layoutMode: CandidatePanelLayoutMode
    var preferredSelection: CandidatePanelSelection?
}

final class InputCandidatePanelPublicationRuntime: @unchecked Sendable {
    private weak var host: InputControllerHost?
    private let presenter: CandidatePanelPresenter
    private let taskSupervisor: InputTaskSupervisor
    private let traceStartupEvent: @Sendable (_ event: String, _ details: String) -> Void
    private var panelState = CandidatePanelState()
    private var panelUpdateGeneration = 0
    private var panelUpdateTask: Task<Void, Never>?
    private var pendingLocalSelectionOverride: CandidatePanelSelection?
    private var pendingModeStatusCleared = false
    private var delayedReanchorGeneration = 0
    private var didTraceFirstCandidatePanelMaterialization = false

    init(
        host: InputControllerHost,
        taskSupervisor: InputTaskSupervisor,
        traceStartupEvent: @escaping @Sendable (_ event: String, _ details: String) -> Void = { _, _ in }
    ) {
        self.host = host
        self.presenter = CandidatePanelPresenter(host: host)
        self.taskSupervisor = taskSupervisor
        self.traceStartupEvent = traceStartupEvent
    }

    var state: CandidatePanelState {
        panelState
    }

    var currentPresentationGeneration: Int {
        panelUpdateGeneration
    }

    @discardableResult
    func publishImmediately(
        snapshot: InputCandidatePanelPublicationSnapshot,
        request: () -> InputCandidatePanelPublicationRequest,
        locale: KnowTypeLocale
    ) -> InputCandidatePanelPublicationResult {
        let generation = nextPanelGeneration()
        panelUpdateTask?.cancel()
        panelUpdateTask = nil
        clearPendingLocalOverrides()
        taskSupervisor.cancel(.panelRender)
        guard canPublish(snapshot: snapshot) else {
            return applyHiddenFrame(
                reason: suppressionReason(snapshot: snapshot),
                presentationGeneration: generation,
                compositionID: snapshot.compositionID,
                rawRevision: snapshot.rawRevision,
                rawLength: snapshot.rawInput.count,
                locale: locale,
                cancelPendingPublication: false
            )
        }
        return publish(request: request(), locale: locale, presentationGeneration: generation)
    }

    @discardableResult
    func publish(
        snapshot: InputCandidatePanelPublicationSnapshot,
        enablesAsyncRefresh: Bool,
        request: @escaping @Sendable () -> InputCandidatePanelPublicationRequest?,
        currentSnapshot: @escaping @Sendable () -> InputCandidatePanelPublicationSnapshot,
        locale: KnowTypeLocale,
        onPublication: @escaping @MainActor @Sendable (InputCandidatePanelPublicationResult) -> Void
    ) -> InputCandidatePanelPublicationResult? {
        guard canPublish(snapshot: snapshot) else {
            let result = hide(
                reason: suppressionReason(snapshot: snapshot),
                compositionID: snapshot.compositionID,
                rawRevision: snapshot.rawRevision,
                rawLength: snapshot.rawInput.count,
                locale: locale
            )
            return result
        }
        guard enablesAsyncRefresh else {
            guard let request = request() else {
                return nil
            }
            let generation = nextPanelGeneration()
            panelUpdateTask?.cancel()
            panelUpdateTask = nil
            clearPendingLocalOverrides()
            taskSupervisor.cancel(.panelRender)
            let result = publish(
                request: request,
                locale: locale,
                presentationGeneration: generation
            )
            return result
        }

        let generation = nextPanelGeneration()
        panelUpdateTask?.cancel()
        clearPendingLocalOverrides()
        taskSupervisor.cancel(.panelRender)
        let task = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self,
                  !Task.isCancelled,
                  self.panelUpdateGeneration == generation else {
                return
            }
            let localSelectionOverride = self.pendingLocalSelectionOverride
            let modeStatusCleared = self.pendingModeStatusCleared
            self.panelUpdateTask = nil
            self.clearPendingLocalOverrides()
            let current = currentSnapshot()
            guard current.rawInput == snapshot.rawInput,
                  current.rawRevision == snapshot.rawRevision,
                  current.compositionID == snapshot.compositionID else {
                return
            }
            guard var resolvedRequest = request() else {
                return
            }
            if let localSelectionOverride {
                resolvedRequest.preferredSelection = localSelectionOverride
            }
            if modeStatusCleared {
                resolvedRequest.modeStatusText = nil
            }
            guard self.canPublish(snapshot: resolvedRequest.snapshot) else {
                let result = self.applyHiddenFrame(
                    reason: self.suppressionReason(snapshot: resolvedRequest.snapshot),
                    presentationGeneration: generation,
                    compositionID: resolvedRequest.snapshot.compositionID,
                    rawRevision: resolvedRequest.snapshot.rawRevision,
                    rawLength: resolvedRequest.snapshot.rawInput.count,
                    locale: locale,
                    cancelPendingPublication: false
                )
                onPublication(result)
                return
            }
            let result = self.publish(
                request: resolvedRequest,
                locale: locale,
                presentationGeneration: generation
            )
            onPublication(result)
        }
        panelUpdateTask = task
        taskSupervisor.replace(.panelRender, with: task)
        return nil
    }

    @discardableResult
    func hide(
        reason: CandidatePanelVisibilityReason,
        compositionID: Int,
        rawRevision: Int,
        rawLength: Int,
        locale: KnowTypeLocale
    ) -> InputCandidatePanelPublicationResult {
        applyHiddenFrame(
            reason: reason,
            presentationGeneration: nextPanelGeneration(),
            compositionID: compositionID,
            rawRevision: rawRevision,
            rawLength: rawLength,
            locale: locale,
            cancelPendingPublication: true
        )
    }

    @discardableResult
    func publishOverlay(
        request: InputCandidatePanelOverlayRequest,
        locale: KnowTypeLocale
    ) -> InputCandidatePanelPublicationResult {
        let generation = nextPanelGeneration()
        panelUpdateTask?.cancel()
        panelUpdateTask = nil
        clearPendingLocalOverrides()
        taskSupervisor.cancel(.panelRender)
        let isDisplayable = request.anchorResult.source != .none
        panelState.update(
            rawInput: request.rawInput,
            suggestion: nil,
            anchorRect: request.anchorResult.rect,
            anchorSource: request.anchorResult.source,
            isDisplayable: isDisplayable,
            pageSize: request.pageSize,
            layoutMode: request.layoutMode,
            placementPreference: request.placementPreference,
            clientWindowLevel: request.clientWindowLevel,
            preeditDisplayText: request.preeditDisplayText,
            aiRecommendation: .idle,
            modeStatusText: request.modeStatusText,
            symbolCandidates: request.symbolCandidates,
            preferredSelection: request.preferredSelection
        )
        let reason: CandidatePanelVisibilityReason = panelState.windowState.isVisible
            ? .compositionActive
            : .layoutImpossible
        presenter.apply(
            CandidatePanelFrame(
                presentationGeneration: generation,
                compositionID: request.compositionID,
                rawRevision: request.rawRevision,
                rawLength: request.rawInput.count,
                panelModel: panelState,
                anchorSource: panelState.windowState.anchorSource,
                visibilityReason: reason
            ),
            locale: locale
        )
        return result(reason: reason, didHide: false)
    }

    @discardableResult
    private func applyHiddenFrame(
        reason: CandidatePanelVisibilityReason,
        presentationGeneration: Int,
        compositionID: Int,
        rawRevision: Int,
        rawLength: Int,
        locale: KnowTypeLocale,
        cancelPendingPublication: Bool
    ) -> InputCandidatePanelPublicationResult {
        delayedReanchorGeneration += 1
        if cancelPendingPublication {
            panelUpdateTask?.cancel()
            panelUpdateTask = nil
            clearPendingLocalOverrides()
            taskSupervisor.cancel(.panelRender)
        }
        panelState.hide()
        presenter.hide(
            reason: reason,
            presentationGeneration: presentationGeneration,
            compositionID: compositionID,
            rawRevision: rawRevision,
            rawLength: rawLength,
            locale: locale
        )
        return result(reason: reason, didHide: true)
    }

    @discardableResult
    func selectVisibleRow(_ selection: CandidatePanelSelection) -> InputCandidatePanelPublicationResult? {
        guard panelState.selectVisibleRow(selection) else {
            return nil
        }
        recordPendingLocalSelectionOverride()
        return result(reason: .compositionActive, didHide: false)
    }

    @discardableResult
    func clearModeStatusText() -> Bool {
        guard panelState.clearModeStatusText() else {
            return false
        }
        if !panelState.windowState.isVisible {
            invalidatePendingScheduledPublication()
        } else if panelUpdateTask != nil {
            pendingModeStatusCleared = true
        }
        return true
    }

    @discardableResult
    func selectVisiblePrefixCandidate(shortcutNumber number: Int) -> InputCandidatePanelPublicationResult? {
        guard panelState.selectVisiblePrefixCandidate(shortcutNumber: number) != nil else {
            return nil
        }
        recordPendingLocalSelectionOverride()
        return result(reason: .compositionActive, didHide: false)
    }

    @discardableResult
    func selectVisibleNumberShortcut(_ number: Int) -> InputCandidatePanelPublicationResult? {
        guard panelState.selectVisibleNumberShortcut(number) != nil else {
            return nil
        }
        recordPendingLocalSelectionOverride()
        return result(reason: .compositionActive, didHide: false)
    }

    @discardableResult
    func moveLocalSelection(_ navigation: InputCandidateNavigation) -> InputCandidatePanelPublicationResult? {
        guard panelState.moveSelection(navigation) else {
            return nil
        }
        recordPendingLocalSelectionOverride()
        return result(reason: .compositionActive, didHide: false)
    }

    func applyCurrentFrame(
        reason: CandidatePanelVisibilityReason,
        compositionID: Int,
        rawRevision: Int,
        rawLength: Int,
        locale: KnowTypeLocale
    ) {
        presenter.apply(
            CandidatePanelFrame(
                presentationGeneration: currentPanelGeneration(),
                compositionID: compositionID,
                rawRevision: rawRevision,
                rawLength: rawLength,
                panelModel: panelState,
                anchorSource: panelState.windowState.anchorSource,
                visibilityReason: reason
            ),
            locale: locale
        )
    }

    private func recordPendingLocalSelectionOverride() {
        guard panelUpdateTask != nil else {
            return
        }
        pendingLocalSelectionOverride = panelState.windowState.selection
    }

    private func clearPendingLocalOverrides() {
        pendingLocalSelectionOverride = nil
        pendingModeStatusCleared = false
    }

    private func invalidatePendingScheduledPublication() {
        clearPendingLocalOverrides()
        guard panelUpdateTask != nil else {
            return
        }
        panelUpdateTask?.cancel()
        panelUpdateTask = nil
        taskSupervisor.cancel(.panelRender)
        _ = nextPanelGeneration()
    }

    func scheduleDelayedReanchor(
        rawInput: String,
        compositionID: Int,
        currentSnapshot: @escaping @Sendable () -> InputCandidatePanelReanchorSnapshot,
        publish: @escaping @Sendable () -> Void
    ) {
        delayedReanchorGeneration += 1
        let generation = delayedReanchorGeneration
        host?.scheduleDelayedReanchor { [weak self] in
            guard let self,
                  self.delayedReanchorGeneration == generation else {
                return
            }
            let current = currentSnapshot()
            guard CandidateAnchorRefreshPolicy.shouldApplyDelayedAnchor(
                snapshotRawInput: rawInput,
                currentRawInput: current.rawInput,
                snapshotCompositionID: compositionID,
                currentCompositionID: current.compositionID,
                hasActiveComposition: current.hasActiveComposition
            ) else {
                return
            }
            publish()
        }
    }

    private func publish(
        request: InputCandidatePanelPublicationRequest,
        locale: KnowTypeLocale,
        presentationGeneration: Int
    ) -> InputCandidatePanelPublicationResult {
        let publicationTraceStartedAt = InputDebugDiagnostics.isEnabled(.panel)
            ? ContinuousClock.now
            : nil
        let isDisplayable = request.anchorResult.source != .none
        panelState.update(
            rawInput: request.snapshot.rawInput,
            suggestion: request.snapshot.suggestion,
            anchorRect: request.anchorResult.rect,
            anchorSource: request.anchorResult.source,
            isDisplayable: isDisplayable,
            pageSize: request.effectivePageSize,
            layoutMode: request.layoutMode,
            placementPreference: request.placementPreference,
            clientWindowLevel: request.clientWindowLevel,
            preeditDisplayText: request.preeditDisplayText,
            aiRecommendation: request.aiRecommendation,
            modeStatusText: request.modeStatusText,
            symbolCandidates: request.symbolCandidates,
            preferredSelection: request.preferredSelection
        )
        traceCandidatePanelUpdate(
            savedPageSize: request.savedPageSize,
            effectivePageSize: request.effectivePageSize,
            presentationGeneration: presentationGeneration,
            locale: locale
        )
        traceFirstCandidatePanelMaterializationIfNeeded(locale: locale)
        let reason: CandidatePanelVisibilityReason = panelState.windowState.isVisible
            ? .compositionActive
            : .layoutImpossible
        presenter.apply(
            CandidatePanelFrame(
                presentationGeneration: presentationGeneration,
                compositionID: request.snapshot.compositionID,
                rawRevision: request.snapshot.rawRevision,
                rawLength: request.snapshot.rawInput.count,
                panelModel: panelState,
                anchorSource: panelState.windowState.anchorSource,
                visibilityReason: reason
            ),
            locale: locale
        )
        if let publicationTraceStartedAt {
            traceCandidatePanelPublication(
                stage: "publication",
                presentationGeneration: presentationGeneration,
                reason: reason,
                snapshot: request.snapshot,
                anchorSource: panelState.windowState.anchorSource,
                isVisible: panelState.windowState.isVisible,
                elapsedMilliseconds: InputDebugDiagnostics.milliseconds(publicationTraceStartedAt.duration(to: .now))
            )
        }
        return result(reason: reason, didHide: false)
    }

    private func nextPanelGeneration() -> Int {
        panelUpdateGeneration += 1
        return panelUpdateGeneration
    }

    private func currentPanelGeneration() -> Int {
        if panelUpdateGeneration == 0 {
            return nextPanelGeneration()
        }
        return panelUpdateGeneration
    }

    private func canPublish(snapshot: InputCandidatePanelPublicationSnapshot) -> Bool {
        guard !snapshot.rawInput.isEmpty else {
            return false
        }
        if snapshot.suggestion != nil,
           let lastSuggestionRawInput = snapshot.lastSuggestionRawInput,
           lastSuggestionRawInput != snapshot.rawInput {
            return false
        }
        if snapshot.nativeIsActive {
            return snapshot.nativeHasActiveInput || !snapshot.rawInput.isEmpty
        }
        return true
    }

    private func suppressionReason(
        snapshot: InputCandidatePanelPublicationSnapshot
    ) -> CandidatePanelVisibilityReason {
        guard !snapshot.rawInput.isEmpty else {
            return .rawEmpty
        }
        if snapshot.suggestion != nil,
           let lastSuggestionRawInput = snapshot.lastSuggestionRawInput,
           lastSuggestionRawInput != snapshot.rawInput {
            return .staleUpdate
        }
        return .layoutImpossible
    }

    private func result(
        reason: CandidatePanelVisibilityReason,
        didHide: Bool
    ) -> InputCandidatePanelPublicationResult {
        InputCandidatePanelPublicationResult(
            state: panelState,
            selection: panelState.windowState.selection,
            isVisible: panelState.windowState.isVisible,
            visibilityReason: reason,
            didHide: didHide
        )
    }

    private func traceFirstCandidatePanelMaterializationIfNeeded(locale: KnowTypeLocale) {
        guard panelState.windowState.isVisible,
              !didTraceFirstCandidatePanelMaterialization else {
            return
        }
        didTraceFirstCandidatePanelMaterialization = true
        let rowCount = CandidatePanelRenderer(locale: locale)
            .render(
                panelState.windowState.viewModel,
                rowList: panelState.cachedRowList,
                selected: panelState.windowState.selection,
                paging: panelState.windowState.paging
            )
            .rows
            .count
        traceStartupEvent(
            "first_candidate_panel_materialization",
            "anchorSource=\(panelState.windowState.anchorSource.rawValue) renderRows=\(rowCount)"
        )
    }

    private func traceCandidatePanelUpdate(
        savedPageSize: Int,
        effectivePageSize: Int,
        presentationGeneration: Int,
        locale: KnowTypeLocale
    ) {
        guard InputDebugDiagnostics.isEnabled(.panel) else {
            return
        }
        let windowState = panelState.windowState
        let rowCount = CandidatePanelRenderer(locale: locale)
            .render(
                windowState.viewModel,
                rowList: panelState.cachedRowList,
                selected: windowState.selection,
                paging: windowState.paging
            )
            .rows
            .count
        InputDebugDiagnostics.emit(
            category: .panel,
            fields: [
                .init(.stage, "state_update"),
                .init(.panelGeneration, presentationGeneration),
                .init(.anchorSource, windowState.anchorSource.rawValue),
                .init(.handled, windowState.isVisible),
                .init(
                    .reason,
                    "layoutMode=\(windowState.layoutMode.rawValue);savedPageSize=\(savedPageSize);effectivePageSize=\(effectivePageSize);renderRows=\(rowCount)"
                )
            ]
        )
    }

    private func traceCandidatePanelPublication(
        stage: String,
        presentationGeneration: Int,
        reason: CandidatePanelVisibilityReason,
        snapshot: InputCandidatePanelPublicationSnapshot,
        anchorSource: CandidateAnchorSource,
        isVisible: Bool,
        elapsedMilliseconds: Double
    ) {
        guard InputDebugDiagnostics.isEnabled(.panel) else {
            return
        }
        InputDebugDiagnostics.emit(
            category: .panel,
            fields: [
                .init(.stage, stage),
                .init(.elapsedMs, String(format: "%.2f", elapsedMilliseconds)),
                .init(.panelGeneration, presentationGeneration),
                .init(.reason, reason.rawValue),
                .init(.compositionID, snapshot.compositionID),
                .init(.rawRevision, snapshot.rawRevision),
                .init(.rawLength, snapshot.rawInput.count),
                .init(.anchorSource, anchorSource.rawValue),
                .init(.handled, isVisible)
            ]
        )
    }
}

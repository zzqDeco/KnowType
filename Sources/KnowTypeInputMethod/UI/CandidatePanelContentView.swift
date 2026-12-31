#if canImport(AppKit)
import AppKit
import KnowTypeDesignSystem

/// Pooled AppKit content renderer for the candidate panel, orchestrating surface, items, separators, pointer interactions, and VoiceOver.
@MainActor
final class CandidatePanelContentView: NSView, CandidatePanelContentRendering {
    private struct SelectedAccessibilityKey: Equatable {
        var index: Int
        var selection: CandidatePanelSelection?
        var label: String
    }

    private struct RowHitTarget {
        var frame: CGRect
        var selection: CandidatePanelSelection?
        var isEnabled: Bool
        var accessibilityLabel: String
        var isSelected: Bool
    }

    private let theme: any CandidatePanelTheme
    private let surfaceView: CandidatePanelSurfaceView
    private var itemViewPool: [CandidateItemView] = []
    private var activeItemViews: [CandidateItemView] = []
    private var separatorViewPool: [CandidateHeaderSeparatorView] = []
    private var activeSeparatorViews: [CandidateHeaderSeparatorView] = []
    private var rowHitTargets: [RowHitTarget] = []
    private var accessibilityRows: [CandidatePanelAccessibilityRow] = []
    private var lastNotifiedSelectedAccessibilityKey: SelectedAccessibilityKey?
    private var hoverSelection: CandidatePanelSelection?
    private var mouseDownSelection: CandidatePanelSelection?
    private var trackingArea: NSTrackingArea?
    private var scrollPagingState = CandidatePanelScrollPagingState()
    private var accessibilityRenderGeneration: UInt64 = 0
    weak var interactionHandler: CandidatePanelContentInteractionHandling?

    var appKitView: NSView {
        self
    }

    convenience init(frame frameRect: NSRect = .zero, appearance: CandidatePanelAppearance = .native) {
        self.init(frame: frameRect, theme: appearance.theme)
    }

    init(frame frameRect: NSRect = .zero, theme: any CandidatePanelTheme) {
        self.theme = theme
        self.surfaceView = CandidatePanelSurfaceView(frame: frameRect, theme: theme)
        super.init(frame: frameRect)
        if let forcedName = theme.forcedAppearanceName {
            self.appearance = NSAppearance(named: forcedName)
        }
        setupSurface()
    }

    required init?(coder: NSCoder) {
        let defaultTheme = NativeCandidatePanelTheme()
        self.theme = defaultTheme
        self.surfaceView = CandidatePanelSurfaceView(frame: .zero, theme: defaultTheme)
        super.init(coder: coder)
        setupSurface()
    }

    override var isFlipped: Bool {
        true
    }

    override func layout() {
        super.layout()
        surfaceView.frame = bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyResolvedAppearanceColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyResolvedAppearanceColors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func update(model: CandidatePanelRenderModel, layoutPlan: CandidatePanelLayoutPlan) {
        accessibilityRenderGeneration &+= 1
        mouseDownSelection = nil
        rowHitTargets.removeAll(keepingCapacity: true)

        let validPairs: [(row: CandidatePanelRenderRow, layoutItem: CandidatePanelLayoutItem)] = layoutPlan.items.compactMap { item in
            guard model.rows.indices.contains(item.rowIndex) else {
                return nil
            }
            return (model.rows[item.rowIndex], item)
        }

        if let currentHover = hoverSelection,
           !validPairs.contains(where: { $0.row.isEnabled && $0.row.selection == currentHover }) {
            hoverSelection = nil
        }

        reconcileItemPool(targetCount: validPairs.count)
        let currentAppearance = effectiveAppearance

        for (index, pair) in validPairs.enumerated() {
            let itemView = activeItemViews[index]
            let state = resolvedInteractionState(for: pair.row)
            itemView.configure(
                row: pair.row,
                layoutItem: pair.layoutItem,
                interactionState: state,
                theme: theme,
                in: currentAppearance
            )
            rowHitTargets.append(
                RowHitTarget(
                    frame: pair.layoutItem.frame,
                    selection: pair.row.selection,
                    isEnabled: pair.row.isEnabled && pair.row.selection != nil,
                    accessibilityLabel: pair.row.accessibilityLabel,
                    isSelected: pair.row.isSelected
                )
            )
        }

        reconcileSeparators(frames: layoutPlan.separatorFrames, in: currentAppearance)
        surfaceView.applyResolvedColors(using: theme, in: currentAppearance)
        rebuildAccessibilityRows()

        needsLayout = true
        layoutSubtreeIfNeeded()
        updateTrackingAreas()
    }

    func prepareForHide() {
        accessibilityRenderGeneration &+= 1
        for itemView in activeItemViews {
            itemView.stopAnimationsAndReset()
            itemView.removeFromSuperview()
        }
        activeItemViews.removeAll(keepingCapacity: true)
        for separator in activeSeparatorViews {
            separator.removeFromSuperview()
        }
        activeSeparatorViews.removeAll(keepingCapacity: true)
        rowHitTargets.removeAll(keepingCapacity: true)
        accessibilityRows.removeAll(keepingCapacity: true)
        lastNotifiedSelectedAccessibilityKey = nil
        hoverSelection = nil
        mouseDownSelection = nil
        scrollPagingState = CandidatePanelScrollPagingState()
    }

    func didOrderFront() {
        postSelectedAccessibilityNotificationsIfNeeded()
    }

    /// Exposed internally for deterministic hover-state unit testing without synthesizing AppKit window events.
    func updateHoverSelectionForTesting(_ selection: CandidatePanelSelection?) {
        setHoverSelection(selection, notifyHandler: false)
    }

    private func setupSurface() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        surfaceView.appearance = appearance
        surfaceView.autoresizingMask = [.width, .height]
        surfaceView.frame = bounds
        addSubview(surfaceView)
        applyResolvedAppearanceColors()
    }

    private func reconcileItemPool(targetCount: Int) {
        while itemViewPool.count < targetCount {
            itemViewPool.append(CandidateItemView(theme: theme))
        }

        if activeItemViews.count > targetCount {
            for index in targetCount..<activeItemViews.count {
                let stale = activeItemViews[index]
                stale.stopAnimationsAndReset()
                stale.removeFromSuperview()
            }
            activeItemViews.removeSubrange(targetCount..<activeItemViews.count)
        }

        while activeItemViews.count < targetCount {
            let recycled = itemViewPool[activeItemViews.count]
            surfaceView.addSubview(recycled)
            activeItemViews.append(recycled)
        }
    }

    private func reconcileSeparators(frames: [CGRect], in appearance: NSAppearance) {
        while separatorViewPool.count < frames.count {
            separatorViewPool.append(CandidateHeaderSeparatorView())
        }

        if activeSeparatorViews.count > frames.count {
            for index in frames.count..<activeSeparatorViews.count {
                activeSeparatorViews[index].removeFromSuperview()
            }
            activeSeparatorViews.removeSubrange(frames.count..<activeSeparatorViews.count)
        }

        while activeSeparatorViews.count < frames.count {
            let recycled = separatorViewPool[activeSeparatorViews.count]
            surfaceView.addSubview(recycled)
            activeSeparatorViews.append(recycled)
        }

        let separatorColor = theme.headerSeparatorColor()
        for (index, frame) in frames.enumerated() {
            let separator = activeSeparatorViews[index]
            separator.frame = frame
            separator.applyColor(separatorColor, in: appearance)
        }
    }

    private func resolvedInteractionState(for row: CandidatePanelRenderRow) -> CandidatePanelItemInteractionState {
        guard row.isEnabled else {
            return .disabled
        }
        if let selection = row.selection, mouseDownSelection == selection {
            return .pressed
        }
        if row.isSelected {
            return .selected
        }
        if let selection = row.selection, hoverSelection == selection {
            return .hovered
        }
        return .normal
    }

    private func refreshItemInteractionStates() {
        let appearance = effectiveAppearance
        for itemView in activeItemViews {
            guard let row = itemView.currentRow else {
                continue
            }
            itemView.updateInteractionState(resolvedInteractionState(for: row), in: appearance)
        }
    }

    private func applyResolvedAppearanceColors() {
        let appearance = effectiveAppearance
        surfaceView.applyResolvedColors(using: theme, in: appearance)
        let separatorColor = theme.headerSeparatorColor()
        for separator in activeSeparatorViews {
            separator.applyColor(separatorColor, in: appearance)
        }
        for itemView in activeItemViews {
            itemView.applyResolvedColors(in: appearance)
        }
    }

    private func setHoverSelection(_ selection: CandidatePanelSelection?, notifyHandler: Bool) {
        guard hoverSelection != selection else {
            return
        }
        hoverSelection = selection
        refreshItemInteractionStates()
        if notifyHandler, let selection {
            interactionHandler?.candidatePanelContentDidHover(selection)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let selection = hitTarget(at: convert(event.locationInWindow, from: nil))?.selection
        setHoverSelection(selection, notifyHandler: true)
    }

    override func mouseExited(with event: NSEvent) {
        mouseDownSelection = nil
        setHoverSelection(nil, notifyHandler: false)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownSelection = hitTarget(at: convert(event.locationInWindow, from: nil))?.selection
        refreshItemInteractionStates()
    }

    override func mouseUp(with event: NSEvent) {
        let upSelection = hitTarget(at: convert(event.locationInWindow, from: nil))?.selection
        let downSelection = mouseDownSelection
        mouseDownSelection = nil
        refreshItemInteractionStates()
        guard let upSelection,
              upSelection == downSelection else {
            return
        }
        commitSelection(upSelection)
    }

    override func scrollWheel(with event: NSEvent) {
        let dominantDelta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
            ? event.scrollingDeltaY
            : event.scrollingDeltaX
        guard let navigation = scrollPagingState.navigation(
            forDelta: dominantDelta,
            hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas,
            phase: event.phase,
            momentumPhase: event.momentumPhase,
            timestamp: event.timestamp
        ) else {
            return
        }
        interactionHandler?.candidatePanelContentDidScroll(navigation)
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    override func accessibilityChildren() -> [Any]? {
        accessibilityRows
    }

    override func accessibilityVisibleChildren() -> [Any]? {
        accessibilityRows
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        accessibilityRows.filter(\.isSelected)
    }

    private func hitTarget(at point: NSPoint) -> RowHitTarget? {
        rowHitTargets.first { target in
            target.isEnabled && target.frame.contains(point)
        }
    }

    private func rebuildAccessibilityRows() {
        accessibilityRows = rowHitTargets.enumerated().map { index, target in
            CandidatePanelAccessibilityRow(
                owner: self,
                index: index,
                frame: target.frame,
                screenFrame: accessibilityScreenFrame(for: target.frame),
                label: target.accessibilityLabel,
                selection: target.selection,
                renderGeneration: accessibilityRenderGeneration,
                isEnabled: target.isEnabled,
                isSelected: target.isSelected
            )
        }
        postSelectedAccessibilityNotificationsIfNeeded()
    }

    private func postSelectedAccessibilityNotificationsIfNeeded() {
        guard let window,
              window.isVisible,
              !isHiddenOrHasHiddenAncestor else {
            return
        }
        guard let selected = accessibilityRows.first(where: \.isSelected) else {
            lastNotifiedSelectedAccessibilityKey = nil
            return
        }
        let key = SelectedAccessibilityKey(
            index: selected.index,
            selection: selected.selection,
            label: selected.label
        )
        guard key != lastNotifiedSelectedAccessibilityKey else {
            return
        }
        lastNotifiedSelectedAccessibilityKey = key
        NSAccessibility.post(element: selected, notification: .focusedUIElementChanged)
        NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
    }

    private func accessibilityScreenFrame(for frame: NSRect) -> NSRect {
        guard let window else {
            return frame
        }
        return window.convertToScreen(convert(frame, to: nil))
    }

    @discardableResult
    func commitSelection(_ selection: CandidatePanelSelection) -> Bool {
        guard let interactionHandler else {
            return false
        }
        interactionHandler.candidatePanelContentDidCommit(selection)
        return true
    }

    func commitAccessibilitySelection(
        _ selection: CandidatePanelSelection,
        renderGeneration: UInt64
    ) -> Bool {
        guard renderGeneration == accessibilityRenderGeneration else {
            return false
        }
        return commitSelection(selection)
    }
}
#endif

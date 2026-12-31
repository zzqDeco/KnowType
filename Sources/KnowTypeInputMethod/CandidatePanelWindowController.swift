import Foundation

#if canImport(AppKit)
import AppKit
import KnowTypeCore

@MainActor
protocol CandidatePanelWindowOperating: AnyObject {
    var level: NSWindow.Level { get set }
    func setFrame(_ frameRect: NSRect, display flag: Bool)
    func orderFrontRegardless()
    func orderOut(_ sender: Any?)
}

extension NSPanel: CandidatePanelWindowOperating {}

struct CandidatePanelWindowConfiguration {
    var contentRect = NSRect(x: 0, y: 0, width: 220, height: 32)
    var styleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
    var level: NSWindow.Level = .popUpMenu
    var collectionBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces,
        .fullScreenAuxiliary,
        .ignoresCycle
    ]
    var hasShadow = true
    var isFloatingPanel = true
    var worksWhenModal = true
    var hidesOnDeactivate = false
    var isOpaque = false
    var backgroundColor: NSColor = .clear
    var isReleasedWhenClosed = false

    static let native = CandidatePanelWindowConfiguration()

    @MainActor
    func apply(to panel: NSPanel) {
        panel.level = level
        panel.collectionBehavior = collectionBehavior
        panel.hasShadow = hasShadow
        panel.isFloatingPanel = isFloatingPanel
        panel.worksWhenModal = worksWhenModal
        panel.hidesOnDeactivate = hidesOnDeactivate
        panel.isOpaque = isOpaque
        panel.backgroundColor = backgroundColor
        panel.isReleasedWhenClosed = isReleasedWhenClosed
    }
}

@MainActor
protocol CandidatePanelContentRendering: AnyObject {
    var appKitView: NSView { get }
    var interactionHandler: CandidatePanelContentInteractionHandling? { get set }

    func update(model: CandidatePanelRenderModel, layoutPlan: CandidatePanelLayoutPlan)
    func prepareForHide()
    func didOrderFront()
}

extension CandidatePanelContentRendering {
    func prepareForHide() {}
    func didOrderFront() {}
}

@MainActor
protocol CandidatePanelContentInteractionHandling: AnyObject {
    func candidatePanelContentDidHover(_ selection: CandidatePanelSelection)
    func candidatePanelContentDidCommit(_ selection: CandidatePanelSelection)
    func candidatePanelContentDidScroll(_ navigation: InputCandidateNavigation)
}

protocol CandidatePanelInteractionHandling: AnyObject {
    func candidatePanelDidHover(_ selection: CandidatePanelSelection)
    func candidatePanelDidCommit(_ selection: CandidatePanelSelection)
    func candidatePanelDidScroll(_ navigation: InputCandidateNavigation)
}

@MainActor
final class CandidatePanelWindowController: CandidatePanelContentInteractionHandling {
    static let shared = CandidatePanelWindowController()

    private var panel: CandidatePanelWindowOperating?
    private let contentView: CandidatePanelContentRendering
    private let screenProvider: ScreenGeometryProviding
    private let layoutEngine: CandidatePanelLayoutEngine
    private let makePanel: @MainActor (NSView) -> CandidatePanelWindowOperating
    private let panelAppearance: CandidatePanelAppearance
    private weak var interactionHandler: CandidatePanelInteractionHandling?
    private var lastPresentationSignature: CandidatePanelPresentationSignature?
    private var isPanelOrderedVisible = false
    private var latestAppliedPresentationGeneration = 0

    convenience init(interactionHandler: CandidatePanelInteractionHandling? = nil) {
        self.init(
            screenProvider: AppKitScreenGeometryProvider(),
            contentView: CandidatePanelContentView(appearance: .native),
            layoutEngine: CandidatePanelLayoutEngine(textMeasurer: CachingCandidatePanelTextMeasurer(appearance: .native)),
            makePanel: Self.makeAppKitPanel,
            appearance: .native,
            interactionHandler: interactionHandler
        )
    }

    init(
        screenProvider: ScreenGeometryProviding,
        contentView: CandidatePanelContentRendering,
        layoutEngine: CandidatePanelLayoutEngine,
        makePanel: @escaping @MainActor (NSView) -> CandidatePanelWindowOperating,
        appearance: CandidatePanelAppearance = .native,
        interactionHandler: CandidatePanelInteractionHandling? = nil
    ) {
        self.screenProvider = screenProvider
        self.contentView = contentView
        self.layoutEngine = layoutEngine
        self.makePanel = makePanel
        self.panelAppearance = appearance
        self.interactionHandler = interactionHandler
        self.contentView.interactionHandler = self
    }

    func activate(interactionHandler handler: CandidatePanelInteractionHandling) {
        guard interactionHandler !== handler else {
            return
        }
        if isPanelOrderedVisible {
            hide()
        }
        interactionHandler = handler
        latestAppliedPresentationGeneration = 0
    }

    func apply(
        frame: CandidatePanelFrame,
        locale: KnowTypeLocale,
        for handler: CandidatePanelInteractionHandling
    ) {
        if frame.isVisible {
            if interactionHandler !== handler {
                interactionHandler = handler
                latestAppliedPresentationGeneration = 0
            }
            apply(frame: frame, locale: locale)
            return
        }
        if let currentHandler = interactionHandler, currentHandler !== handler {
            return
        }
        if interactionHandler == nil {
            interactionHandler = handler
            latestAppliedPresentationGeneration = 0
        }
        apply(frame: frame, locale: locale)
    }

    static func resolvedWindowLevel(forClientWindowLevel clientWindowLevel: Int) -> NSWindow.Level {
        let elevated = clientWindowLevel < Int.max ? clientWindowLevel + 1 : Int.max
        return NSWindow.Level(rawValue: max(NSWindow.Level.popUpMenu.rawValue, elevated))
    }

    func update(state: CandidatePanelState, locale: KnowTypeLocale) {
        let windowState = state.windowState
        guard windowState.isVisible else {
            hide()
            return
        }
        let targetLevel = Self.resolvedWindowLevel(forClientWindowLevel: windowState.clientWindowLevel)
        let presentationSignature = CandidatePanelPresentationSignature(
            windowState: windowState,
            locale: locale,
            screens: screenProvider.screens
        )
        if isPanelOrderedVisible,
           presentationSignature == lastPresentationSignature,
           let panel {
            if panel.level != targetLevel {
                panel.level = targetLevel
            }
            panel.orderFrontRegardless()
            return
        }

        let renderModel = CandidatePanelRenderer(locale: locale).render(
            windowState.viewModel,
            rowList: state.cachedRowList,
            selected: windowState.selection,
            paging: windowState.paging
        )

        let panel = candidatePanel()
        let effectiveLayoutEngine = CandidatePanelLayoutEngine(
            configuration: panelAppearance.layoutConfiguration(layoutMode: windowState.layoutMode),
            textMeasurer: layoutEngine.textMeasurer
        )
        let layoutStartedAt = ContinuousClock.now
        guard let layoutPlan = effectiveLayoutEngine.layout(
            model: renderModel,
            anchorRect: windowState.anchorRect,
            screenProvider: screenProvider,
            placementPreference: windowState.placementPreference
        ) else {
            traceLayout(
                windowState: windowState,
                renderModel: renderModel,
                layoutPlan: nil,
                elapsedMilliseconds: InputDebugDiagnostics.milliseconds(layoutStartedAt.duration(to: .now))
            )
            orderOutPanel(panel)
            return
        }
        traceLayout(
            windowState: windowState,
            renderModel: renderModel,
            layoutPlan: layoutPlan,
            elapsedMilliseconds: InputDebugDiagnostics.milliseconds(layoutStartedAt.duration(to: .now))
        )
        if panel.level != targetLevel {
            panel.level = targetLevel
        }
        panel.setFrame(NSRect(origin: layoutPlan.panelOrigin, size: layoutPlan.panelSize), display: false)
        contentView.update(model: renderModel, layoutPlan: layoutPlan)
        panel.orderFrontRegardless()
        contentView.didOrderFront()
        markPanelVisible(presentationSignature: presentationSignature)
    }

    func apply(frame: CandidatePanelFrame, locale: KnowTypeLocale) {
        guard frame.presentationGeneration >= latestAppliedPresentationGeneration else {
            traceDroppedFrame(frame)
            return
        }
        let startedAt = ContinuousClock.now
        latestAppliedPresentationGeneration = frame.presentationGeneration
        if frame.isVisible {
            update(state: frame.panelModel, locale: locale)
        } else {
            hide()
        }
        traceAppliedFrame(
            frame,
            elapsedMilliseconds: InputDebugDiagnostics.milliseconds(startedAt.duration(to: .now))
        )
    }

    func candidatePanelContentDidHover(_ selection: CandidatePanelSelection) {
        interactionHandler?.candidatePanelDidHover(selection)
    }

    func candidatePanelContentDidCommit(_ selection: CandidatePanelSelection) {
        interactionHandler?.candidatePanelDidCommit(selection)
    }

    func candidatePanelContentDidScroll(_ navigation: InputCandidateNavigation) {
        interactionHandler?.candidatePanelDidScroll(navigation)
    }

    func hide() {
        orderOutPanel(panel)
    }

    private func orderOutPanel(_ panel: CandidatePanelWindowOperating?) {
        contentView.prepareForHide()
        panel?.orderOut(nil)
        isPanelOrderedVisible = false
        lastPresentationSignature = nil
    }

    private func markPanelVisible(presentationSignature: CandidatePanelPresentationSignature) {
        isPanelOrderedVisible = true
        lastPresentationSignature = presentationSignature
    }

    private func candidatePanel() -> CandidatePanelWindowOperating {
        if let panel {
            return panel
        }

        let panel = makePanel(contentView.appKitView)
        self.panel = panel
        return panel
    }

    private func traceLayout(
        windowState: CandidatePanelWindowState,
        renderModel: CandidatePanelRenderModel,
        layoutPlan: CandidatePanelLayoutPlan?,
        elapsedMilliseconds: Double
    ) {
        guard InputDebugDiagnostics.isEnabled(.panel) else {
            return
        }
        let layoutReason: String
        if let layoutPlan {
            layoutReason = "layoutMode=\(windowState.layoutMode.rawValue);placement=\(layoutPlan.verticalPlacement.rawValue);renderRows=\(renderModel.rows.count)"
        } else {
            layoutReason = "layoutMode=\(windowState.layoutMode.rawValue);placement=none;renderRows=\(renderModel.rows.count)"
        }
        InputDebugDiagnostics.emit(
            category: .panel,
            fields: [
                .init(.stage, "window_layout"),
                .init(.elapsedMs, String(format: "%.2f", elapsedMilliseconds)),
                .init(.anchorSource, windowState.anchorSource.rawValue),
                .init(.handled, layoutPlan != nil),
                .init(.reason, layoutReason)
            ]
        )
    }

    private func traceDroppedFrame(_ frame: CandidatePanelFrame) {
        guard InputDebugDiagnostics.isEnabled(.panel) else {
            return
        }
        InputDebugDiagnostics.emit(
            category: .panel,
            fields: [
                .init(.stage, "window_drop"),
                .init(.panelGeneration, frame.presentationGeneration),
                .init(.reason, "stale_frame;latestGeneration=\(latestAppliedPresentationGeneration);visibilityReason=\(frame.visibilityReason.rawValue)"),
                .init(.compositionID, frame.compositionID),
                .init(.rawRevision, frame.rawRevision),
                .init(.rawLength, frame.rawLength),
                .init(.anchorSource, frame.anchorSource.rawValue),
                .init(.handled, false)
            ]
        )
    }

    private func traceAppliedFrame(
        _ frame: CandidatePanelFrame,
        elapsedMilliseconds: Double
    ) {
        guard InputDebugDiagnostics.isEnabled(.panel) else {
            return
        }
        InputDebugDiagnostics.emit(
            category: .panel,
            fields: [
                .init(.stage, "window_apply"),
                .init(.elapsedMs, String(format: "%.2f", elapsedMilliseconds)),
                .init(.panelGeneration, frame.presentationGeneration),
                .init(.reason, frame.visibilityReason.rawValue),
                .init(.compositionID, frame.compositionID),
                .init(.rawRevision, frame.rawRevision),
                .init(.rawLength, frame.rawLength),
                .init(.anchorSource, frame.anchorSource.rawValue),
                .init(.handled, frame.isVisible)
            ]
        )
    }

    private static func makeAppKitPanel(contentView: NSView) -> CandidatePanelWindowOperating {
        let configuration = CandidatePanelWindowConfiguration.native
        let panel = NSPanel(
            contentRect: configuration.contentRect,
            styleMask: configuration.styleMask,
            backing: .buffered,
            defer: true
        )
        configuration.apply(to: panel)
        panel.contentView = contentView
        return panel
    }
}

private struct CandidatePanelPresentationSignature: Equatable {
    var windowState: CandidatePanelWindowState
    var locale: KnowTypeLocale
    var screens: [CandidateAnchorScreen]
}
#endif

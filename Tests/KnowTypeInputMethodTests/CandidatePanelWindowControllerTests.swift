#if canImport(AppKit)
import AppKit
import KnowTypeCore
import XCTest
@testable import KnowTypeInputMethod

final class CandidatePanelWindowControllerTests: XCTestCase {
    func testNativeWindowConfigurationUsesPopupNonactivatingCandidatePanelLevel() {
        let configuration = CandidatePanelWindowConfiguration.native

        XCTAssertTrue(configuration.styleMask.contains(.borderless))
        XCTAssertTrue(configuration.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(configuration.level, .popUpMenu)
        XCTAssertTrue(configuration.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(configuration.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertTrue(configuration.collectionBehavior.contains(.ignoresCycle))
        XCTAssertTrue(configuration.isFloatingPanel)
        XCTAssertTrue(configuration.worksWhenModal)
        XCTAssertFalse(configuration.hidesOnDeactivate)
    }

    @MainActor
    func testPendingAIContentRowRendersFixedSpinnerAccessory() throws {
        let contentView = CandidatePanelContentView(appearance: .native)
        let renderModel = CandidatePanelRenderModel(
            title: "候选",
            previewText: nil,
            rows: [
                CandidatePanelRenderRow(
                    kind: .aiRecommendation,
                    selection: nil,
                    shortcutLabel: nil,
                    text: "",
                    isSelected: false,
                    isEnabled: false,
                    visualRole: .aiRecommendation,
                    accessory: .spinner,
                    accessibilityLabel: "AI 状态，AI 推荐中"
                )
            ]
        )
        let layoutPlan = CandidatePanelLayoutPlan(
            orientation: .vertical,
            verticalPlacement: .visualBelowCaret,
            panelSize: CGSize(width: 220, height: 34),
            panelOrigin: .zero,
            contentInsets: CandidatePanelLayoutInsets(top: 4, left: 5, bottom: 4, right: 5),
            itemSpacing: 2,
            items: [
                CandidatePanelLayoutItem(
                    rowIndex: 0,
                    frame: CGRect(x: 5, y: 4, width: 210, height: 26),
                    textWidthLimit: 180,
                    isTruncated: false
                )
            ]
        )

        contentView.update(model: renderModel, layoutPlan: layoutPlan)

        let indicators = contentView.allDescendants().compactMap { $0 as? NSProgressIndicator }
        let labels = contentView.allDescendants().compactMap { $0 as? NSTextField }
        let indicator = try XCTUnwrap(indicators.first)
        XCTAssertEqual(indicators.count, 1)
        XCTAssertTrue(labels.isEmpty)
        XCTAssertEqual(indicator.style, .spinning)
        XCTAssertEqual(indicator.controlSize, .small)
        XCTAssertTrue(indicator.isIndeterminate)
        XCTAssertTrue(indicator.isDisplayedWhenStopped)
        XCTAssertTrue(indicator.constraints.contains { $0.constant == 12 })
    }

    @MainActor
    func testReadyAIRowRendersSparkleBadgeAndPreeditSeparatorAndHoverHighlight() throws {
        let contentView = CandidatePanelContentView(appearance: .snapshotLight)
        let model = CandidatePanelRenderModel(
            title: "KnowType",
            previewText: nil,
            rows: [
                CandidatePanelRenderRow(
                    kind: .preedit,
                    selection: nil,
                    shortcutLabel: nil,
                    text: "zhi jian",
                    isSelected: false,
                    isEnabled: true,
                    visualRole: .rawInput
                ),
                CandidatePanelRenderRow(
                    kind: .prefixCandidate,
                    selection: .prefixCandidate(0),
                    shortcutLabel: "1",
                    text: "知键",
                    isSelected: true,
                    visualRole: .lockedPrefix
                ),
                CandidatePanelRenderRow(
                    kind: .aiRecommendation,
                    selection: .aiRecommendation,
                    shortcutLabel: "⇥",
                    text: "知键输入法",
                    isSelected: false,
                    visualRole: .aiRecommendation
                ),
                CandidatePanelRenderRow(
                    kind: .prefixCandidate,
                    selection: .prefixCandidate(1),
                    shortcutLabel: "2",
                    text: "指尖",
                    isSelected: false,
                    visualRole: .lockedPrefix
                )
            ]
        )
        let layoutPlan = try XCTUnwrap(
            CandidatePanelLayoutEngine(
                configuration: CandidatePanelAppearance.snapshotLight.layoutConfiguration(layoutMode: .adaptive),
                textMeasurer: WindowControllerCandidatePanelTextMeasurer(defaultTextWidth: 64)
            ).layout(
                model: model,
                anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
                screenProvider: fakeScreenProvider()
            )
        )

        contentView.setFrameSize(layoutPlan.panelSize)
        contentView.update(model: model, layoutPlan: layoutPlan)

        let badges = contentView.allDescendants().compactMap { $0 as? AICandidateBadgeView }
        let separators = contentView.allDescendants().compactMap { $0 as? CandidateHeaderSeparatorView }
        let items = contentView.allDescendants().compactMap { $0 as? CandidateItemView }

        XCTAssertEqual(badges.count, 1)
        XCTAssertEqual(separators.count, 1)
        XCTAssertEqual(items.count, 4)

        let secondPrefixItem = items[3]
        let normalBackground = secondPrefixItem.layer?.backgroundColor
        contentView.updateHoverSelectionForTesting(.prefixCandidate(1))
        let hoveredBackground = secondPrefixItem.layer?.backgroundColor
        contentView.updateHoverSelectionForTesting(nil)
        let clearedBackground = secondPrefixItem.layer?.backgroundColor

        XCTAssertNotEqual(normalBackground, hoveredBackground)
        XCTAssertEqual(normalBackground, clearedBackground)
    }

    @MainActor
    func testUpdateMovesExistingWindowWhenAnchorMoves() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let screenProvider = fakeScreenProvider()
        var factoryCallCount = 0
        var factoryContentViews: [NSView] = []
        let controller = CandidatePanelWindowController(
            screenProvider: screenProvider,
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { view in
                factoryCallCount += 1
                factoryContentViews.append(view)
                return window
            }
        )

        controller.update(
            state: visibleState(anchor: CGRect(x: 100, y: 400, width: 0, height: 18)),
            locale: .zhCN
        )
        controller.update(
            state: visibleState(anchor: CGRect(x: 160, y: 420, width: 0, height: 18)),
            locale: .zhCN
        )

        let origins = window.frameOrigins
        let contentSizes = window.contentSizes
        let frontCount = window.orderFrontCount
        let outCount = window.orderOutCount
        let modelCount = contentView.models.count
        let factoryUsedContentView = factoryContentViews.first === contentView.appKitView

        XCTAssertEqual(factoryCallCount, 1)
        XCTAssertTrue(factoryUsedContentView)
        XCTAssertEqual(
            origins,
            [
                NSPoint(x: 100, y: 360),
                NSPoint(x: 160, y: 380)
            ]
        )
        XCTAssertEqual(contentSizes, [NSSize(width: 220, height: 34), NSSize(width: 220, height: 34)])
        XCTAssertEqual(frontCount, 2)
        XCTAssertEqual(outCount, 0)
        XCTAssertEqual(modelCount, 2)
    }

    @MainActor
    func testUpdateHonorsVisualAbovePlacementPreference() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window }
        )

        controller.update(
            state: visibleState(
                anchor: CGRect(x: 100, y: 400, width: 0, height: 18),
                placementPreference: .preferVisualAbove
            ),
            locale: .zhCN
        )

        XCTAssertEqual(window.frameOrigins, [NSPoint(x: 100, y: 424)])
        XCTAssertEqual(contentView.layoutPlans.last?.verticalPlacement, .visualAboveCaret)
    }

    func testPlacementAvoidsVisibleFrameEdges() {
        let engine = layoutEngine()
        let screenProvider = FakeCandidatePanelScreenProvider(
            screens: [
                CandidateAnchorScreen(
                    identifier: "main",
                    frame: CGRect(x: 0, y: 0, width: 500, height: 500),
                    visibleFrame: CGRect(x: 50, y: 40, width: 400, height: 300)
                )
            ]
        )

        XCTAssertEqual(
            engine.layout(
                model: rawRenderModel(),
                anchorRect: CGRect(x: 20, y: 60, width: 0, height: 18),
                screenProvider: screenProvider
            )?.panelOrigin,
            NSPoint(x: 58, y: 84)
        )
        XCTAssertEqual(
            engine.layout(
                model: rawRenderModel(),
                anchorRect: CGRect(x: 490, y: 390, width: 0, height: 18),
                screenProvider: screenProvider
            )?.panelOrigin,
            NSPoint(x: 222, y: 298)
        )
    }

    func testPlacementUsesValidatedScreenForCaretJustOutsideSecondaryDisplayFrame() {
        let engine = layoutEngine()
        let screenProvider = FakeCandidatePanelScreenProvider(
            screens: [
                CandidateAnchorScreen(
                    identifier: "main",
                    frame: CGRect(x: 0, y: 0, width: 800, height: 600),
                    visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 600)
                ),
                CandidateAnchorScreen(
                    identifier: "secondary",
                    frame: CGRect(x: 1_000, y: 0, width: 800, height: 600),
                    visibleFrame: CGRect(x: 1_000, y: 0, width: 800, height: 600)
                )
            ]
        )

        XCTAssertEqual(
            engine.layout(
                model: rawRenderModel(),
                anchorRect: CGRect(x: 999, y: 300, width: 0, height: 18),
                screenProvider: screenProvider
            )?.panelOrigin,
            NSPoint(x: 1_008, y: 260)
        )
    }

    @MainActor
    func testUpdateOrdersOutForVisibleStateWithNoUsableAnchor() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        var factoryCallCount = 0
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in
                factoryCallCount += 1
                return window
            }
        )

        controller.update(state: visibleState(anchor: .zero), locale: .enUS)

        let frontCount = window.orderFrontCount
        let outCount = window.orderOutCount
        let origins = window.frameOrigins

        XCTAssertEqual(factoryCallCount, 1)
        XCTAssertEqual(frontCount, 0)
        XCTAssertEqual(outCount, 1)
        XCTAssertEqual(origins, [])
        XCTAssertEqual(contentView.models, [])
    }

    @MainActor
    func testHiddenStateOrdersOutExistingWindow() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        var factoryCallCount = 0
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in
                factoryCallCount += 1
                return window
            }
        )

        controller.update(
            state: visibleState(anchor: CGRect(x: 100, y: 400, width: 0, height: 18)),
            locale: .mixed
        )
        controller.update(state: CandidatePanelState(), locale: .mixed)

        let frontCount = window.orderFrontCount
        let outCount = window.orderOutCount

        XCTAssertEqual(factoryCallCount, 1)
        XCTAssertEqual(frontCount, 1)
        XCTAssertEqual(outCount, 1)
    }

    @MainActor
    func testMatchingVisibleStateUsesFastPathWhileWindowIsOrderedVisible() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window }
        )
        let state = visibleState(anchor: CGRect(x: 100, y: 400, width: 0, height: 18))

        controller.update(state: state, locale: .zhCN)
        controller.update(state: state, locale: .zhCN)

        XCTAssertEqual(window.orderFrontCount, 2)
        XCTAssertEqual(window.orderOutCount, 0)
        XCTAssertEqual(window.contentSizes.count, 1)
        XCTAssertEqual(contentView.models.count, 1)
    }

    @MainActor
    func testLayoutFailureClearsPresentationCacheBeforeMatchingStateReturns() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let screenProvider = MutableCandidatePanelScreenProvider(screens: fakeScreens())
        let controller = CandidatePanelWindowController(
            screenProvider: screenProvider,
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window }
        )
        let state = visibleState(anchor: CGRect(x: 100, y: 400, width: 0, height: 18))

        controller.update(state: state, locale: .zhCN)
        screenProvider.screens = []
        controller.update(state: state, locale: .zhCN)
        screenProvider.screens = fakeScreens()
        controller.update(state: state, locale: .zhCN)

        XCTAssertEqual(window.orderFrontCount, 2)
        XCTAssertEqual(window.orderOutCount, 1)
        XCTAssertEqual(window.contentSizes.count, 2)
        XCTAssertEqual(contentView.models.count, 2)
    }

    @MainActor
    func testHiddenStateClearsPresentationCacheBeforeMatchingStateReturns() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window }
        )
        let state = visibleState(anchor: CGRect(x: 100, y: 400, width: 0, height: 18))

        controller.update(state: state, locale: .zhCN)
        controller.update(state: CandidatePanelState(), locale: .zhCN)
        controller.update(state: state, locale: .zhCN)

        XCTAssertEqual(window.orderFrontCount, 2)
        XCTAssertEqual(window.orderOutCount, 1)
        XCTAssertEqual(window.contentSizes.count, 2)
        XCTAssertEqual(contentView.models.count, 2)
    }

    @MainActor
    func testStaleVisibleFrameAfterHiddenFrameDoesNotReopenPanel() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window }
        )
        let visibleFrame = panelFrame(
            generation: 1,
            state: visibleState(anchor: CGRect(x: 100, y: 400, width: 0, height: 18))
        )
        let hiddenFrame = panelFrame(generation: 2, state: CandidatePanelState(), reason: .compositionEnded)

        controller.apply(frame: visibleFrame, locale: .zhCN)
        controller.apply(frame: hiddenFrame, locale: .zhCN)
        controller.apply(frame: visibleFrame, locale: .zhCN)

        XCTAssertEqual(window.orderFrontCount, 1)
        XCTAssertEqual(window.orderOutCount, 1)
        XCTAssertEqual(window.contentSizes.count, 1)
        XCTAssertEqual(contentView.models.count, 1)
    }

    @MainActor
    func testNewVisibleFrameAfterHiddenFrameCanReopenPanel() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window }
        )
        let visibleState = visibleState(anchor: CGRect(x: 100, y: 400, width: 0, height: 18))

        controller.apply(frame: panelFrame(generation: 1, state: visibleState), locale: .zhCN)
        controller.apply(
            frame: panelFrame(generation: 2, state: CandidatePanelState(), reason: .compositionEnded),
            locale: .zhCN
        )
        controller.apply(frame: panelFrame(generation: 3, state: visibleState), locale: .zhCN)

        XCTAssertEqual(window.orderFrontCount, 2)
        XCTAssertEqual(window.orderOutCount, 1)
        XCTAssertEqual(window.contentSizes.count, 2)
        XCTAssertEqual(contentView.models.count, 2)
    }

    @MainActor
    func testSameGenerationVisibleFrameUsesFastPathWhilePanelIsVisible() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window }
        )
        let visibleFrame = panelFrame(
            generation: 1,
            state: visibleState(anchor: CGRect(x: 100, y: 400, width: 0, height: 18))
        )

        controller.apply(frame: visibleFrame, locale: .zhCN)
        controller.apply(frame: visibleFrame, locale: .zhCN)

        XCTAssertEqual(window.orderFrontCount, 2)
        XCTAssertEqual(window.orderOutCount, 0)
        XCTAssertEqual(window.contentSizes.count, 1)
        XCTAssertEqual(contentView.models.count, 1)
    }

    @MainActor
    func testLongCandidatesUseMeasuredVerticalLayoutBeforePlacement() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let screenProvider = FakeCandidatePanelScreenProvider(
            screens: [
                CandidateAnchorScreen(
                    identifier: "main",
                    frame: CGRect(x: 0, y: 0, width: 700, height: 400),
                    visibleFrame: CGRect(x: 0, y: 0, width: 700, height: 400)
                )
            ]
        )
        let controller = CandidatePanelWindowController(
            screenProvider: screenProvider,
            contentView: contentView,
            layoutEngine: layoutEngine(defaultTextWidth: 250),
            makePanel: { _ in window }
        )

        controller.update(
            state: visibleState(
                anchor: CGRect(x: 650, y: 200, width: 0, height: 18),
                prefixTexts: [
                    "候选一很长",
                    "候选二很长",
                    "候选三很长",
                    "候选四很长",
                    "候选五很长",
                    "候选六很长"
                ]
            ),
            locale: .zhCN
        )

        let contentSizes = window.contentSizes
        let origins = window.frameOrigins
        let layoutPlans = contentView.layoutPlans

        XCTAssertEqual(contentSizes, [NSSize(width: 285, height: 174)])
        XCTAssertEqual(origins, [NSPoint(x: 407, y: 20)])
        XCTAssertEqual(layoutPlans.map(\.orientation), [.vertical])
        XCTAssertEqual(layoutPlans.first?.items.map(\.isTruncated), Array(repeating: false, count: 6))
    }

    @MainActor
    func testPagedStateLayoutsOnlyCurrentVisibleRows() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(defaultTextWidth: 32),
            makePanel: { _ in window }
        )
        let candidates = (1...9).map { "候选\($0)" }

        controller.update(
            state: visibleState(
                anchor: CGRect(x: 100, y: 400, width: 0, height: 18),
                prefixTexts: candidates,
                paging: CandidatePanelPagingState(currentPage: 1, pageSize: 4)
            ),
            locale: .zhCN
        )

        XCTAssertEqual(contentView.models.first?.rows.map(\.text), Array(candidates[4..<8]))
        XCTAssertEqual(contentView.layoutPlans.first?.items.count, 4)
        XCTAssertEqual(contentView.layoutPlans.first?.orientation, .horizontal)
    }

    @MainActor
    func testAdaptivePagedStateUsesSixVisibleRowsAndKeepsShortCandidatesHorizontal() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(defaultTextWidth: 32),
            makePanel: { _ in window }
        )
        let candidates = (1...9).map { "候选\($0)" }

        controller.update(
            state: visibleState(
                anchor: CGRect(x: 100, y: 400, width: 0, height: 18),
                prefixTexts: candidates,
                paging: CandidatePanelPagingState(pageSize: 6),
                layoutMode: .adaptive
            ),
            locale: .zhCN
        )

        XCTAssertEqual(contentView.models.first?.rows.map(\.text), Array(candidates[0..<6]))
        XCTAssertEqual(contentView.layoutPlans.first?.items.count, 6)
        XCTAssertEqual(contentView.layoutPlans.first?.orientation, .horizontal)
    }

    @MainActor
    func testVerticalPreferredPagedStateKeepsNineRowsVertical() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(defaultTextWidth: 32),
            makePanel: { _ in window }
        )
        let candidates = (1...9).map { "候选\($0)" }

        controller.update(
            state: visibleState(
                anchor: CGRect(x: 100, y: 400, width: 0, height: 18),
                prefixTexts: candidates,
                paging: CandidatePanelPagingState(pageSize: 9),
                layoutMode: .verticalPreferred
            ),
            locale: .zhCN
        )

        XCTAssertEqual(contentView.models.first?.rows.map(\.text), candidates)
        XCTAssertEqual(contentView.layoutPlans.first?.items.count, 9)
        XCTAssertEqual(contentView.layoutPlans.first?.orientation, .vertical)
    }

    @MainActor
    func testWindowResizesBeforeContentViewLaysOutMeasuredRows() {
        let operationLog = CandidatePanelWindowOperationLog()
        let contentView = FakeCandidatePanelContentRenderer(operationLog: operationLog)
        let window = FakeCandidatePanelWindow(operationLog: operationLog)
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(defaultTextWidth: 120),
            makePanel: { _ in window }
        )

        controller.update(
            state: visibleState(
                anchor: CGRect(x: 100, y: 400, width: 0, height: 18),
                prefixTexts: ["候选1", "候选2", "候选3", "候选4"]
            ),
            locale: .zhCN
        )

        XCTAssertEqual(operationLog.events, ["setFrame", "contentUpdate", "orderFront"])
    }

    @MainActor
    func testContentInteractionsForwardToDelegate() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let interactionHandler = FakeCandidatePanelInteractionHandler()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window },
            interactionHandler: interactionHandler
        )

        contentView.interactionHandler?.candidatePanelContentDidHover(.prefixCandidate(1))
        contentView.interactionHandler?.candidatePanelContentDidCommit(.aiRecommendation)
        contentView.interactionHandler?.candidatePanelContentDidScroll(.pageDown)

        XCTAssertEqual(interactionHandler.hoveredSelections, [.prefixCandidate(1)])
        XCTAssertEqual(interactionHandler.committedSelections, [.aiRecommendation])
        XCTAssertEqual(interactionHandler.scrollNavigations, [.pageDown])
        XCTAssertNotNil(controller)
    }

    func testTrackpadGestureAccumulatesAndPagesOnlyOnceBeforeMomentum() {
        var state = CandidatePanelScrollPagingState()

        XCTAssertNil(
            state.navigation(
                forDelta: -1,
                hasPreciseScrollingDeltas: true,
                phase: .began,
                momentumPhase: [],
                timestamp: 1
            )
        )
        XCTAssertEqual(
            state.navigation(
                forDelta: -2,
                hasPreciseScrollingDeltas: true,
                phase: .changed,
                momentumPhase: [],
                timestamp: 1.01
            ),
            .pageDown
        )
        XCTAssertNil(
            state.navigation(
                forDelta: -20,
                hasPreciseScrollingDeltas: true,
                phase: .changed,
                momentumPhase: [],
                timestamp: 1.02
            )
        )
        XCTAssertNil(
            state.navigation(
                forDelta: -5,
                hasPreciseScrollingDeltas: true,
                phase: .ended,
                momentumPhase: [],
                timestamp: 1.03
            )
        )
        XCTAssertNil(
            state.navigation(
                forDelta: -30,
                hasPreciseScrollingDeltas: true,
                phase: [],
                momentumPhase: .began,
                timestamp: 1.04
            )
        )
        XCTAssertNil(
            state.navigation(
                forDelta: -30,
                hasPreciseScrollingDeltas: true,
                phase: [],
                momentumPhase: .changed,
                timestamp: 1.05
            )
        )
        XCTAssertNil(
            state.navigation(
                forDelta: -10,
                hasPreciseScrollingDeltas: true,
                phase: [],
                momentumPhase: .ended,
                timestamp: 1.06
            )
        )
        XCTAssertEqual(
            state.navigation(
                forDelta: 4,
                hasPreciseScrollingDeltas: true,
                phase: .began,
                momentumPhase: [],
                timestamp: 2
            ),
            .pageUp
        )
    }

    func testNonPreciseTraditionalWheelDeltaOnePagesAndRespectsCooldown() {
        var state = CandidatePanelScrollPagingState()

        XCTAssertEqual(
            state.navigation(
                forDelta: -1,
                hasPreciseScrollingDeltas: false,
                phase: [],
                momentumPhase: [],
                timestamp: 2
            ),
            .pageDown
        )
        XCTAssertNil(
            state.navigation(
                forDelta: -1,
                hasPreciseScrollingDeltas: false,
                phase: [],
                momentumPhase: [],
                timestamp: 2.05
            )
        )
        XCTAssertEqual(
            state.navigation(
                forDelta: 1,
                hasPreciseScrollingDeltas: false,
                phase: [],
                momentumPhase: [],
                timestamp: 2.121
            ),
            .pageUp
        )
    }

    func testPrecisePhaseNoneWheelKeepsDeltaThreshold() {
        var state = CandidatePanelScrollPagingState()

        XCTAssertNil(
            state.navigation(
                forDelta: -1,
                hasPreciseScrollingDeltas: true,
                phase: [],
                momentumPhase: [],
                timestamp: 3
            )
        )
        XCTAssertEqual(
            state.navigation(
                forDelta: -3,
                hasPreciseScrollingDeltas: true,
                phase: [],
                momentumPhase: [],
                timestamp: 3.01
            ),
            .pageDown
        )
    }

    @MainActor
    func testHideInvokesPrepareForHideAndCleansUpContentViewSpinners() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window }
        )

        controller.update(
            state: visibleState(anchor: CGRect(x: 100, y: 400, width: 0, height: 18)),
            locale: .zhCN
        )
        controller.hide()

        XCTAssertEqual(contentView.prepareForHideCount, 1)
        XCTAssertEqual(window.orderOutCount, 1)

        // Verify real CandidatePanelContentView stops spinners cleanly on prepareForHide and update.
        let realView = CandidatePanelContentView(appearance: .native)
        let spinnerModel = CandidatePanelRenderModel(
            title: "候选",
            previewText: nil,
            rows: [
                CandidatePanelRenderRow(
                    kind: .aiRecommendation,
                    selection: nil,
                    shortcutLabel: nil,
                    text: "",
                    isSelected: false,
                    isEnabled: false,
                    visualRole: .aiRecommendation,
                    accessory: .spinner,
                    accessibilityLabel: "AI 状态，AI 推荐中"
                )
            ]
        )
        let layoutPlan = CandidatePanelLayoutPlan(
            orientation: .vertical,
            verticalPlacement: .visualBelowCaret,
            panelSize: CGSize(width: 220, height: 34),
            panelOrigin: .zero,
            contentInsets: CandidatePanelLayoutInsets(top: 4, left: 5, bottom: 4, right: 5),
            itemSpacing: 2,
            items: [
                CandidatePanelLayoutItem(
                    rowIndex: 0,
                    frame: CGRect(x: 5, y: 4, width: 210, height: 26),
                    textWidthLimit: 180,
                    isTruncated: false
                )
            ]
        )
        realView.update(model: spinnerModel, layoutPlan: layoutPlan)
        realView.prepareForHide()
        realView.update(model: rawRenderModel(), layoutPlan: layoutPlan)
        XCTAssertTrue(realView.allDescendants().compactMap { $0 as? NSProgressIndicator }.isEmpty)
    }

    func testCachingTextMeasurerHashesKeysAndEnforcesBounds() {
        final class CountingMeasurer: CandidatePanelTextMeasuring {
            var textCalls = 0
            var shortcutCalls = 0

            func textWidth(for row: CandidatePanelRenderRow) -> CGFloat {
                textCalls += 1
                return CGFloat(row.text.count * 10)
            }

            func shortcutWidth(for label: String) -> CGFloat {
                shortcutCalls += 1
                return CGFloat(label.count * 8)
            }
        }

        let base = CountingMeasurer()
        let measurer = CachingCandidatePanelTextMeasurer(base: base)

        let firstRow = CandidatePanelRenderRow(
            kind: .prefixCandidate,
            shortcutLabel: "1",
            text: "secret-0",
            isSelected: false,
            visualRole: .lockedPrefix
        )
        XCTAssertEqual(measurer.textWidth(for: firstRow), 80)
        XCTAssertEqual(measurer.textWidth(for: firstRow), 80)
        XCTAssertEqual(base.textCalls, 1)

        for index in 1...(CachingCandidatePanelTextMeasurer.maxTextWidthEntries + 10) {
            let row = CandidatePanelRenderRow(
                kind: .prefixCandidate,
                shortcutLabel: "1",
                text: "secret-\(index)",
                isSelected: false,
                visualRole: .lockedPrefix
            )
            _ = measurer.textWidth(for: row)
        }
        XCTAssertEqual(measurer.cachedTextWidthCount, CachingCandidatePanelTextMeasurer.maxTextWidthEntries)
        // First entry was evicted once cache exceeded 256.
        let callsBeforeRequery = base.textCalls
        _ = measurer.textWidth(for: firstRow)
        XCTAssertEqual(base.textCalls, callsBeforeRequery + 1)

        XCTAssertEqual(measurer.shortcutWidth(for: "s0"), 16)
        XCTAssertEqual(measurer.shortcutWidth(for: "s0"), 16)
        XCTAssertEqual(base.shortcutCalls, 1)

        for index in 1...(CachingCandidatePanelTextMeasurer.maxShortcutWidthEntries + 10) {
            _ = measurer.shortcutWidth(for: "s\(index)")
        }
        XCTAssertEqual(measurer.cachedShortcutWidthCount, CachingCandidatePanelTextMeasurer.maxShortcutWidthEntries)
    }

    func testCachingCandidatePanelTextMeasurerDistinguishesRolesWithoutSHA256() throws {
        final class RoleAwareMeasurer: CandidatePanelTextMeasuring {
            var textCalls = 0
            var shortcutCalls = 0

            func textWidth(for row: CandidatePanelRenderRow) -> CGFloat {
                textCalls += 1
                let roleOffset: CGFloat = row.visualRole == .aiRecommendation ? 10 : 0
                return CGFloat(row.text.count * 10) + roleOffset
            }

            func shortcutWidth(for label: String) -> CGFloat {
                shortcutCalls += 1
                return CGFloat(label.count * 8)
            }
        }

        let base = RoleAwareMeasurer()
        let measurer = CachingCandidatePanelTextMeasurer(base: base)
        let prefixRow = CandidatePanelRenderRow(
            kind: .prefixCandidate,
            shortcutLabel: "1",
            text: "你好",
            isSelected: false,
            visualRole: .lockedPrefix
        )
        let aiRow = CandidatePanelRenderRow(
            kind: .aiRecommendation,
            shortcutLabel: "⇥",
            text: "你好",
            isSelected: false,
            visualRole: .aiRecommendation
        )

        XCTAssertEqual(measurer.textWidth(for: prefixRow), 20)
        XCTAssertEqual(measurer.textWidth(for: aiRow), 30)
        XCTAssertEqual(measurer.textWidth(for: prefixRow), 20)
        XCTAssertEqual(base.textCalls, 2)

        for digit in 1...9 {
            XCTAssertEqual(measurer.shortcutWidth(for: "\(digit)"), 8)
            XCTAssertEqual(measurer.shortcutWidth(for: "\(digit)"), 8)
        }
        XCTAssertEqual(base.shortcutCalls, 9)
    }

    func testScrollPagingStateDoesNotSuppressNavigationWhenTimestampMovesBackward() {
        var state = CandidatePanelScrollPagingState()
        XCTAssertEqual(
            state.navigation(forDelta: -1, hasPreciseScrollingDeltas: false, phase: [], momentumPhase: [], timestamp: 10.0),
            .pageDown
        )
        XCTAssertNil(
            state.navigation(forDelta: -1, hasPreciseScrollingDeltas: false, phase: [], momentumPhase: [], timestamp: 10.01)
        )
        XCTAssertEqual(
            state.navigation(forDelta: -1, hasPreciseScrollingDeltas: false, phase: [], momentumPhase: [], timestamp: 5.0),
            .pageDown
        )
    }

    @MainActor
    func testSharedPanelControllerRebindsOwnerResetsGenerationAndIgnoresStalePreviousHide() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let firstHandler = FakeCandidatePanelInteractionHandler()
        let secondHandler = FakeCandidatePanelInteractionHandler()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window }
        )
        let anchor = CGRect(x: 100, y: 400, width: 0, height: 18)

        controller.activate(interactionHandler: firstHandler)
        controller.apply(frame: panelFrame(generation: 50, state: visibleState(anchor: anchor)), locale: .zhCN, for: firstHandler)
        XCTAssertEqual(window.orderFrontCount, 1)

        // Switching to a second controller resets generation tracking so gen 1 is NOT dropped,
        // and routes panel interactions to the new active controller.
        controller.activate(interactionHandler: secondHandler)
        XCTAssertEqual(window.orderOutCount, 1)
        controller.apply(frame: panelFrame(generation: 1, state: visibleState(anchor: anchor)), locale: .zhCN, for: secondHandler)
        XCTAssertEqual(window.orderFrontCount, 2)

        // Late hide from first controller must NOT hide second controller's active panel.
        controller.apply(
            frame: panelFrame(generation: 51, state: CandidatePanelState(), reason: .deactivate),
            locale: .zhCN,
            for: firstHandler
        )
        XCTAssertEqual(window.orderOutCount, 1)

        contentView.interactionHandler?.candidatePanelContentDidCommit(.prefixCandidate(0))
        XCTAssertEqual(firstHandler.committedSelections, [])
        XCTAssertEqual(secondHandler.committedSelections, [.prefixCandidate(0)])
    }

    @MainActor
    func testDynamicClientWindowLevelElevatesPanelAboveFloatingOverlaysAndRestoresPopUpMenuLevel() {
        let contentView = FakeCandidatePanelContentRenderer()
        let window = FakeCandidatePanelWindow()
        let controller = CandidatePanelWindowController(
            screenProvider: fakeScreenProvider(),
            contentView: contentView,
            layoutEngine: layoutEngine(),
            makePanel: { _ in window }
        )
        let anchor = CGRect(x: 100, y: 400, width: 0, height: 18)

        controller.update(state: visibleState(anchor: anchor, clientWindowLevel: 0), locale: .zhCN)
        XCTAssertEqual(window.level, .popUpMenu)

        let overlayLevel = NSWindow.Level.popUpMenu.rawValue + 50
        controller.update(state: visibleState(anchor: anchor, clientWindowLevel: overlayLevel), locale: .zhCN)
        XCTAssertEqual(window.level, NSWindow.Level(rawValue: overlayLevel + 1))

        controller.update(state: visibleState(anchor: anchor, clientWindowLevel: 0), locale: .zhCN)
        XCTAssertEqual(window.level, .popUpMenu)
    }

    private func fakeScreenProvider() -> FakeCandidatePanelScreenProvider {
        FakeCandidatePanelScreenProvider(screens: fakeScreens())
    }

    private func fakeScreens() -> [CandidateAnchorScreen] {
        [
            CandidateAnchorScreen(
                identifier: "main",
                frame: CGRect(x: 0, y: 0, width: 800, height: 800),
                visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 760)
            )
        ]
    }

    private func visibleState(
        anchor: CGRect,
        prefixTexts: [String] = [],
        paging: CandidatePanelPagingState = CandidatePanelPagingState(),
        layoutMode: CandidatePanelLayoutMode = .adaptive,
        placementPreference: CandidatePanelPlacementPreference = .automatic,
        clientWindowLevel: Int = 0
    ) -> CandidatePanelState {
        CandidatePanelState(
            windowState: CandidatePanelWindowState(
                isVisible: true,
                anchorRect: anchor,
                viewModel: CandidatePanelViewModel(
                    rawInput: "candidate",
                    prefixCandidates: prefixTexts.map {
                        CorrectionCandidate(
                            text: $0,
                            source: "test",
                            confidence: 1,
                            correctionLevel: .light
                        )
                    }
                ),
                paging: paging,
                layoutMode: layoutMode,
                placementPreference: placementPreference,
                clientWindowLevel: clientWindowLevel
            )
        )
    }

    private func rawRenderModel() -> CandidatePanelRenderModel {
        CandidatePanelRenderModel(
            title: "KnowType",
            previewText: nil,
            rows: [
                CandidatePanelRenderRow(
                    kind: .rawInput,
                    shortcutLabel: nil,
                    text: "candidate",
                    isSelected: false,
                    visualRole: .rawInput
                )
            ]
        )
    }

    private func panelFrame(
        generation: Int,
        state: CandidatePanelState,
        reason: CandidatePanelVisibilityReason = .compositionActive
    ) -> CandidatePanelFrame {
        CandidatePanelFrame(
            presentationGeneration: generation,
            compositionID: 1,
            rawRevision: 1,
            rawLength: state.windowState.viewModel.rawInput.count,
            panelModel: state,
            anchorSource: state.windowState.anchorSource,
            visibilityReason: reason
        )
    }

    private func layoutEngine(defaultTextWidth: CGFloat = 60) -> CandidatePanelLayoutEngine {
        CandidatePanelLayoutEngine(
            textMeasurer: WindowControllerCandidatePanelTextMeasurer(defaultTextWidth: defaultTextWidth)
        )
    }
}

private struct FakeCandidatePanelScreenProvider: ScreenGeometryProviding {
    var screens: [CandidateAnchorScreen]
}

private final class MutableCandidatePanelScreenProvider: ScreenGeometryProviding {
    var screens: [CandidateAnchorScreen]

    init(screens: [CandidateAnchorScreen]) {
        self.screens = screens
    }
}

@MainActor
private final class FakeCandidatePanelContentRenderer: CandidatePanelContentRendering {
    let appKitView = NSView()
    weak var interactionHandler: CandidatePanelContentInteractionHandling?
    private(set) var models: [CandidatePanelRenderModel] = []
    private(set) var layoutPlans: [CandidatePanelLayoutPlan] = []
    private(set) var prepareForHideCount = 0
    private let operationLog: CandidatePanelWindowOperationLog?

    init(operationLog: CandidatePanelWindowOperationLog? = nil) {
        self.operationLog = operationLog
    }

    func update(model: CandidatePanelRenderModel, layoutPlan: CandidatePanelLayoutPlan) {
        operationLog?.events.append("contentUpdate")
        models.append(model)
        layoutPlans.append(layoutPlan)
    }

    func prepareForHide() {
        operationLog?.events.append("prepareForHide")
        prepareForHideCount += 1
    }
}

private struct WindowControllerCandidatePanelTextMeasurer: CandidatePanelTextMeasuring {
    var defaultTextWidth: CGFloat
    var defaultShortcutWidth: CGFloat = 10

    func textWidth(for row: CandidatePanelRenderRow) -> CGFloat {
        defaultTextWidth
    }

    func shortcutWidth(for label: String) -> CGFloat {
        defaultShortcutWidth
    }
}

@MainActor
private final class FakeCandidatePanelWindow: CandidatePanelWindowOperating {
    var level: NSWindow.Level = .popUpMenu
    private(set) var frames: [NSRect] = []
    private(set) var contentSizes: [NSSize] = []
    private(set) var frameOrigins: [NSPoint] = []
    private(set) var orderFrontCount = 0
    private(set) var orderOutCount = 0
    private let operationLog: CandidatePanelWindowOperationLog?

    init(operationLog: CandidatePanelWindowOperationLog? = nil) {
        self.operationLog = operationLog
    }

    func setFrame(_ frameRect: NSRect, display flag: Bool) {
        operationLog?.events.append("setFrame")
        frames.append(frameRect)
        contentSizes.append(frameRect.size)
        frameOrigins.append(frameRect.origin)
    }

    func orderFrontRegardless() {
        operationLog?.events.append("orderFront")
        orderFrontCount += 1
    }

    func orderOut(_ sender: Any?) {
        operationLog?.events.append("orderOut")
        orderOutCount += 1
    }
}

private final class CandidatePanelWindowOperationLog {
    var events: [String] = []
}

private extension NSView {
    func allDescendants() -> [NSView] {
        subviews + subviews.flatMap { $0.allDescendants() }
    }
}

private final class FakeCandidatePanelInteractionHandler: CandidatePanelInteractionHandling {
    private(set) var hoveredSelections: [CandidatePanelSelection] = []
    private(set) var committedSelections: [CandidatePanelSelection] = []
    private(set) var scrollNavigations: [InputCandidateNavigation] = []

    func candidatePanelDidHover(_ selection: CandidatePanelSelection) {
        hoveredSelections.append(selection)
    }

    func candidatePanelDidCommit(_ selection: CandidatePanelSelection) {
        committedSelections.append(selection)
    }

    func candidatePanelDidScroll(_ navigation: InputCandidateNavigation) {
        scrollNavigations.append(navigation)
    }
}
#endif

import CoreGraphics
import KnowTypeCore
import XCTest
@testable import KnowTypeInputMethod

final class CandidatePanelLayoutEngineTests: XCTestCase {
    func testSixShortCandidatesUseHorizontalLayout() {
        let engine = engine(defaultTextWidth: 32)

        let plan = engine.layout(
            model: renderModel(rowCount: 6),
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider()
        )

        XCTAssertEqual(plan?.orientation, .horizontal)
        XCTAssertEqual(plan?.items.count, 6)
        XCTAssertEqual(plan?.panelSize.width, 362)
        XCTAssertEqual(plan?.panelSize.height, 34)
        XCTAssertEqual(plan?.items.map(\.rowIndex), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(plan?.items.map(\.isTruncated), Array(repeating: false, count: 6))
    }

    func testFourMediumPhraseCandidatesStayHorizontalWhenTheyFit() {
        let engine = engine(defaultTextWidth: 120)

        let plan = engine.layout(
            model: renderModel(rowCount: 4),
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider(width: 1_000)
        )

        XCTAssertEqual(plan?.orientation, .horizontal)
        XCTAssertEqual(plan?.items.count, 4)
        XCTAssertEqual(plan?.panelSize.width, 596)
        XCTAssertEqual(plan?.items.map(\.isTruncated), Array(repeating: false, count: 4))
    }

    func testLongCandidatesSwitchToVerticalWhenFourCannotFit() {
        let engine = engine(defaultTextWidth: 250)

        let plan = engine.layout(
            model: renderModel(rowCount: 6),
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider()
        )

        XCTAssertEqual(plan?.orientation, .vertical)
        XCTAssertEqual(plan?.panelSize.width, 285)
        XCTAssertEqual(plan?.panelSize.height, 174)
        XCTAssertEqual(plan?.items.map(\.isTruncated), Array(repeating: false, count: 6))
    }

    func testMoreThanSixRowsUseVerticalLayoutWithoutDroppingCandidates() {
        let engine = engine(defaultTextWidth: 32)

        let plan = engine.layout(
            model: renderModel(rowCount: 9),
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider()
        )

        XCTAssertEqual(plan?.orientation, .vertical)
        XCTAssertEqual(plan?.items.count, 9)
        XCTAssertEqual(plan?.items.map(\.rowIndex), Array(0..<9))
    }

    func testVerticalLayoutCompressesRowsToVisibleFrameHeightWithoutDroppingCandidates() {
        let engine = engine(defaultTextWidth: 32)

        let plan = engine.layout(
            model: renderModel(rowCount: 9),
            anchorRect: CGRect(x: 100, y: 120, width: 0, height: 18),
            screenProvider: screenProvider(width: 800, height: 210)
        )

        XCTAssertEqual(plan?.orientation, .vertical)
        XCTAssertEqual(plan?.items.count, 9)
        XCTAssertEqual(plan?.items.map(\.rowIndex), Array(0..<9))
        XCTAssertEqual(plan?.items.first?.frame.height, 20)
        XCTAssertEqual(plan?.itemSpacing, 0.75)
        XCTAssertLessThanOrEqual(plan?.panelSize.height ?? .infinity, 194)
    }

    func testLayoutReturnsNilWhenVisibleFrameCannotFitOneRow() {
        let engine = engine(defaultTextWidth: 32)

        let plan = engine.layout(
            model: renderModel(rowCount: 6),
            anchorRect: CGRect(x: 100, y: 20, width: 0, height: 18),
            screenProvider: screenProvider(width: 800, height: 30)
        )

        XCTAssertNil(plan)
    }

    func testVerticalLayoutTruncatesOnlyAfterMaximumWidth() {
        let engine = engine(defaultTextWidth: 900)

        let plan = engine.layout(
            model: renderModel(rowCount: 6),
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider()
        )

        XCTAssertEqual(plan?.orientation, .vertical)
        XCTAssertEqual(plan?.panelSize.width, 560)
        XCTAssertEqual(plan?.items.map(\.isTruncated), Array(repeating: true, count: 6))
        XCTAssertEqual(plan?.items.first?.textWidthLimit, 525)
    }

    func testLayoutAvoidsVisibleFrameEdges() {
        let engine = engine(defaultTextWidth: 32)
        let provider = LayoutEngineScreenProvider(
            screens: [
                CandidateAnchorScreen(
                    identifier: "main",
                    frame: CGRect(x: 0, y: 0, width: 500, height: 500),
                    visibleFrame: CGRect(x: 50, y: 40, width: 400, height: 300)
                )
            ]
        )

        let bottomLeft = engine.layout(
            model: renderModel(rowCount: 4),
            anchorRect: CGRect(x: 20, y: 60, width: 0, height: 18),
            screenProvider: provider
        )
        let topRight = engine.layout(
            model: renderModel(rowCount: 4),
            anchorRect: CGRect(x: 490, y: 390, width: 0, height: 18),
            screenProvider: provider
        )

        XCTAssertEqual(bottomLeft?.panelOrigin, CGPoint(x: 58, y: 84))
        XCTAssertEqual(bottomLeft?.verticalPlacement, .visualAboveCaret)
        XCTAssertEqual(topRight?.panelOrigin, CGPoint(x: 198, y: 298))
        XCTAssertEqual(topRight?.verticalPlacement, .visualBelowCaret)
    }

    func testAutomaticPlacementPrefersVisualBelowWhenItFits() {
        let engine = engine(defaultTextWidth: 32)

        let plan = engine.layout(
            model: renderModel(rowCount: 4),
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider()
        )

        XCTAssertEqual(plan?.verticalPlacement, .visualBelowCaret)
        XCTAssertEqual(plan?.panelOrigin.y, 360)
    }

    func testPreferVisualAboveUsesTopSideWhenItFits() {
        let engine = engine(defaultTextWidth: 32)

        let plan = engine.layout(
            model: renderModel(rowCount: 4),
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider(),
            placementPreference: .preferVisualAbove
        )

        XCTAssertEqual(plan?.verticalPlacement, .visualAboveCaret)
        XCTAssertEqual(plan?.panelOrigin.y, 424)
    }

    func testPreferVisualAboveFallsBackToBelowWhenTopSideCannotFit() {
        let engine = engine(defaultTextWidth: 32)

        let plan = engine.layout(
            model: renderModel(rowCount: 4),
            anchorRect: CGRect(x: 100, y: 735, width: 0, height: 18),
            screenProvider: screenProvider(),
            placementPreference: .preferVisualAbove
        )

        XCTAssertNotNil(plan)
        XCTAssertEqual(plan?.verticalPlacement, .visualBelowCaret)
        XCTAssertEqual(plan?.panelOrigin.y, 695)
    }

    func testHorizontalLayoutUsesMeasuredShortcutWidthWithoutReservedSlot() {
        let engine = engine(defaultTextWidth: 32, defaultShortcutWidth: 8)

        let plan = engine.layout(
            model: renderModel(rowCount: 4),
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider()
        )

        XCTAssertEqual(plan?.orientation, .horizontal)
        XCTAssertEqual(plan?.items.first?.frame.width, 55)
        XCTAssertEqual(plan?.items.first?.shortcutLabelWidth, 8)
        XCTAssertEqual(plan?.items.first?.textWidthLimit, 32)
    }

    func testRowsWithoutShortcutDoNotReserveShortcutSlot() {
        let engine = engine(defaultTextWidth: 32, defaultShortcutWidth: 8)
        let shortcutLabels: [String?] = [nil, nil, nil, nil]

        let plan = engine.layout(
            model: renderModel(shortcutLabels: shortcutLabels),
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider()
        )

        XCTAssertEqual(plan?.orientation, .horizontal)
        XCTAssertEqual(plan?.items.first?.frame.width, 44)
        XCTAssertEqual(plan?.items.first?.shortcutLabelWidth, 0)
        XCTAssertEqual(plan?.items.first?.textWidthLimit, 32)
    }

    func testPreeditRowForcesVerticalLayoutAboveCandidates() {
        let engine = engine(defaultTextWidth: 32, defaultShortcutWidth: 8)
        var model = renderModel(rowCount: 6)
        model.rows.insert(
            CandidatePanelRenderRow(
                kind: .preedit,
                shortcutLabel: nil,
                text: "ni",
                isSelected: false,
                visualRole: .rawInput
            ),
            at: 0
        )

        let plan = engine.layout(
            model: model,
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider()
        )

        XCTAssertEqual(plan?.orientation, .vertical)
        XCTAssertEqual(plan?.items.first?.rowIndex, 0)
        XCTAssertEqual(plan?.items.dropFirst().map(\.rowIndex), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(plan?.separatorFrames.count, 1)
    }

    func testReadyAIRecommendationRowReservesBadgeSlotInLayoutWidth() {
        let engine = engine(defaultTextWidth: 40, defaultShortcutWidth: 8)
        let model = CandidatePanelRenderModel(
            title: "KnowType",
            previewText: nil,
            rows: [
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
                ),
                CandidatePanelRenderRow(
                    kind: .prefixCandidate,
                    selection: .prefixCandidate(2),
                    shortcutLabel: "3",
                    text: "之间",
                    isSelected: false,
                    visualRole: .lockedPrefix
                )
            ]
        )

        let plan = engine.layout(
            model: model,
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider()
        )

        XCTAssertEqual(plan?.orientation, .horizontal)
        let prefixWidth = plan?.items[0].frame.width ?? 0
        let aiWidth = plan?.items[1].frame.width ?? 0
        let expectedBadgeSlot = engine.configuration.aiBadgeWidth + engine.configuration.aiBadgeSpacing
        XCTAssertEqual(aiWidth - prefixWidth, expectedBadgeSlot)
        XCTAssertEqual(plan?.items[1].textWidthLimit, 40)
    }

    func testVerticalLayoutAlignsOnlyRowsWithShortcutToPageMaxShortcutWidth() {
        let engine = CandidatePanelLayoutEngine(
            configuration: CandidatePanelLayoutConfiguration(layoutMode: .verticalPreferred),
            textMeasurer: FixedCandidatePanelTextMeasurer(
                defaultTextWidth: 40,
                defaultShortcutWidth: 8,
                shortcutWidths: [
                    "1": 8,
                    "10": 16
                ]
            )
        )

        let plan = engine.layout(
            model: renderModel(shortcutLabels: ["1", nil, "10"]),
            anchorRect: CGRect(x: 100, y: 400, width: 0, height: 18),
            screenProvider: screenProvider()
        )

        XCTAssertEqual(plan?.orientation, .vertical)
        XCTAssertEqual(plan?.items.map(\.shortcutLabelWidth), [16, 0, 16])
        XCTAssertEqual(plan?.items.map(\.textWidthLimit), [179, 198, 179])
    }

    func testLayoutReturnsNilForInvalidAnchor() {
        let engine = engine(defaultTextWidth: 32)

        let plan = engine.layout(
            model: renderModel(rowCount: 4),
            anchorRect: .zero,
            screenProvider: screenProvider()
        )

        XCTAssertNil(plan)
    }

    private func engine(defaultTextWidth: CGFloat, defaultShortcutWidth: CGFloat = 10) -> CandidatePanelLayoutEngine {
        CandidatePanelLayoutEngine(
            textMeasurer: FixedCandidatePanelTextMeasurer(
                defaultTextWidth: defaultTextWidth,
                defaultShortcutWidth: defaultShortcutWidth
            )
        )
    }

    private func renderModel(rowCount: Int) -> CandidatePanelRenderModel {
        renderModel(shortcutLabels: (1...rowCount).map { "\($0)" })
    }

    private func renderModel(shortcutLabels: [String?]) -> CandidatePanelRenderModel {
        CandidatePanelRenderModel(
            title: "KnowType",
            previewText: nil,
            rows: shortcutLabels.enumerated().map { index, shortcutLabel in
                CandidatePanelRenderRow(
                    kind: .prefixCandidate,
                    shortcutLabel: shortcutLabel,
                    text: "candidate-\(index + 1)",
                    isSelected: index == 0,
                    visualRole: .lockedPrefix
                )
            }
        )
    }

    private func screenProvider(width: CGFloat = 800, height: CGFloat = 760) -> LayoutEngineScreenProvider {
        LayoutEngineScreenProvider(
            screens: [
                CandidateAnchorScreen(
                    identifier: "main",
                    frame: CGRect(x: 0, y: 0, width: width, height: height),
                    visibleFrame: CGRect(x: 0, y: 0, width: width, height: height)
                )
            ]
        )
    }
}

private struct FixedCandidatePanelTextMeasurer: CandidatePanelTextMeasuring {
    var defaultTextWidth: CGFloat
    var defaultShortcutWidth: CGFloat = 10
    var shortcutWidths: [String: CGFloat] = [:]

    func textWidth(for row: CandidatePanelRenderRow) -> CGFloat {
        defaultTextWidth
    }

    func shortcutWidth(for label: String) -> CGFloat {
        shortcutWidths[label] ?? defaultShortcutWidth
    }
}

private struct LayoutEngineScreenProvider: ScreenGeometryProviding {
    var screens: [CandidateAnchorScreen]
}

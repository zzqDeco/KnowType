#if canImport(AppKit)
import AppKit
import KnowTypeCore
import XCTest
@testable import KnowTypeInputMethod

@MainActor
final class CandidatePanelSnapshotTests: XCTestCase {
    func testLightHorizontalCandidatePanelMatchesBaseline() throws {
        try assertSnapshot(
            name: "candidate-panel-light-horizontal",
            model: lightHorizontalModel(),
            appearance: .snapshotLight,
            layoutMode: .adaptive
        )
    }

    func testDarkVerticalCandidatePanelMatchesBaseline() throws {
        try assertSnapshot(
            name: "candidate-panel-dark-vertical",
            model: darkVerticalModel(),
            appearance: .snapshotDark,
            layoutMode: .verticalPreferred
        )
    }

    func testAIStatusCandidatePanelMatchesBaseline() throws {
        try assertSnapshot(
            name: "candidate-panel-ai-status",
            model: aiStatusModel(),
            appearance: .snapshotLight,
            layoutMode: .adaptive
        )
    }

    func testPreeditHeaderSeparatorVerticalPanelMatchesBaseline() throws {
        try assertSnapshot(
            name: "candidate-panel-preedit-vertical",
            model: preeditVerticalModel(),
            appearance: .snapshotLight,
            layoutMode: .adaptive
        )
    }

    private func assertSnapshot(
        name: String,
        model: CandidatePanelRenderModel,
        appearance: CandidatePanelAppearance,
        layoutMode: CandidatePanelLayoutMode,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let layoutPlan = try XCTUnwrap(
            CandidatePanelLayoutEngine(
                configuration: appearance.layoutConfiguration(layoutMode: layoutMode),
                textMeasurer: SnapshotCandidatePanelTextMeasurer()
            ).layout(
                model: model,
                anchorRect: CGRect(x: 60, y: 260, width: 0, height: 18),
                screenProvider: SnapshotScreenProvider()
            ),
            "Snapshot layout should be available",
            file: file,
            line: line
        )
        let pngData = try renderPNG(model: model, layoutPlan: layoutPlan, appearance: appearance)
        XCTAssertFalse(pngData.isEmpty, "Snapshot PNG data should not be empty for \(name)", file: file, line: line)
        let actual = try XCTUnwrap(
            NSBitmapImageRep(data: pngData),
            "Snapshot PNG decoding failed for \(name)",
            file: file,
            line: line
        )
        XCTAssertEqual(
            actual.pixelsWide,
            Int(ceil(layoutPlan.panelSize.width)),
            "Snapshot width mismatch for \(name)",
            file: file,
            line: line
        )
        XCTAssertEqual(
            actual.pixelsHigh,
            Int(ceil(layoutPlan.panelSize.height)),
            "Snapshot height mismatch for \(name)",
            file: file,
            line: line
        )
        let baselineURL = snapshotDirectory.appendingPathComponent("\(name).png")

        if ProcessInfo.processInfo.environment["KNOWTYPE_RECORD_SNAPSHOTS"] == "1" {
            try FileManager.default.createDirectory(at: snapshotDirectory, withIntermediateDirectories: true)
            try pngData.write(to: baselineURL)
            return
        }

        guard FileManager.default.fileExists(atPath: baselineURL.path) else {
            XCTFail(
                "Missing snapshot baseline \(baselineURL.path). Re-run with KNOWTYPE_RECORD_SNAPSHOTS=1.",
                file: file,
                line: line
            )
            return
        }

        let expectedData = try Data(contentsOf: baselineURL)
        if expectedData == pngData {
            return
        }
        guard let expected = NSBitmapImageRep(data: expectedData) else {
            XCTFail("Snapshot PNG decoding failed for \(name)", file: file, line: line)
            return
        }
        let comparison = compare(expected: expected, actual: actual)
        if comparison.isAcceptable {
            return
        }

        try writeMismatchArtifacts(name: name, actualData: pngData, expected: expected, actual: actual)
        XCTFail(
            """
            Snapshot \(name) differs: \(comparison.mismatchedPixels) changed pixels, \
            \(comparison.largeDeltaPixels) large-delta pixels, max channel delta \
            \(comparison.maxChannelDelta), average delta \(String(format: "%.2f", comparison.averageChannelDelta)). \
            Artifacts: \(mismatchDirectory.path)
            """,
            file: file,
            line: line
        )
    }

    private func renderPNG(
        model: CandidatePanelRenderModel,
        layoutPlan: CandidatePanelLayoutPlan,
        appearance: CandidatePanelAppearance
    ) throws -> Data {
        let view = CandidatePanelContentView(
            frame: NSRect(origin: .zero, size: layoutPlan.panelSize),
            appearance: appearance
        )
        view.update(model: model, layoutPlan: layoutPlan)
        view.setFrameSize(layoutPlan.panelSize)
        view.layoutSubtreeIfNeeded()

        let pixelWidth = Int(ceil(layoutPlan.panelSize.width))
        let pixelHeight = Int(ceil(layoutPlan.panelSize.height))
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelWidth,
                pixelsHigh: pixelHeight,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        rep.size = layoutPlan.panelSize
        view.cacheDisplay(in: view.bounds, to: rep)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    /// Symmetric 3x3 (+/-1px) neighborhood color comparison absorbs macOS 26/27 CoreText 1px glyph baseline drift
    /// while strictly catching missing or added hairlines, badges, text changes, color shifts, and dimension regressions.
    private func compare(expected: NSBitmapImageRep, actual: NSBitmapImageRep) -> SnapshotComparison {
        let width = expected.pixelsWide
        let height = expected.pixelsHigh
        guard width == actual.pixelsWide, height == actual.pixelsHigh else {
            return SnapshotComparison(
                mismatchedPixels: Int.max,
                maxChannelDelta: Int.max,
                totalPixels: max(width * height, actual.pixelsWide * actual.pixelsHigh)
            )
        }

        let expectedPixels = extractPixels(from: expected)
        let actualPixels = extractPixels(from: actual)

        var mismatchedPixels = 0
        var largeDeltaPixels = 0
        var maxChannelDelta = 0
        var totalChannelDelta = 0

        for y in 0..<height {
            let minY = max(0, y - 1)
            let maxY = min(height - 1, y + 1)
            let rowOffset = y * width
            for x in 0..<width {
                let minX = max(0, x - 1)
                let maxX = min(width - 1, x + 1)
                let idx = rowOffset + x
                let exp = expectedPixels[idx]
                let act = actualPixels[idx]

                let exactDelta = channelDelta(exp, act)
                let pixelDelta: Int
                if exactDelta <= 12 {
                    pixelDelta = exactDelta
                } else {
                    var forwardMin = exactDelta
                    var reverseMin = exactDelta
                    for ny in minY...maxY {
                        let neighborRow = ny * width
                        for nx in minX...maxX {
                            let neighborIdx = neighborRow + nx
                            let fwd = channelDelta(exp, actualPixels[neighborIdx])
                            if fwd < forwardMin {
                                forwardMin = fwd
                            }
                            let rev = channelDelta(act, expectedPixels[neighborIdx])
                            if rev < reverseMin {
                                reverseMin = rev
                            }
                        }
                    }
                    pixelDelta = max(forwardMin, reverseMin)
                }

                maxChannelDelta = max(maxChannelDelta, pixelDelta)
                totalChannelDelta += pixelDelta
                if pixelDelta > 12 {
                    mismatchedPixels += 1
                }
                if pixelDelta > 64 {
                    largeDeltaPixels += 1
                }
            }
        }
        return SnapshotComparison(
            mismatchedPixels: mismatchedPixels,
            largeDeltaPixels: largeDeltaPixels,
            maxChannelDelta: maxChannelDelta,
            totalChannelDelta: totalChannelDelta,
            totalPixels: width * height
        )
    }

    private func extractPixels(from rep: NSBitmapImageRep) -> [RGBAPixel] {
        let width = rep.pixelsWide
        let height = rep.pixelsHigh
        var pixels: [RGBAPixel] = []
        pixels.reserveCapacity(width * height)
        for y in 0..<height {
            for x in 0..<width {
                pixels.append(rgba(rep.colorAt(x: x, y: y)))
            }
        }
        return pixels
    }

    private func channelDelta(_ lhs: RGBAPixel, _ rhs: RGBAPixel) -> Int {
        max(
            max(abs(lhs.red - rhs.red), abs(lhs.green - rhs.green)),
            max(abs(lhs.blue - rhs.blue), abs(lhs.alpha - rhs.alpha))
        )
    }

    private func writeMismatchArtifacts(
        name: String,
        actualData: Data,
        expected: NSBitmapImageRep,
        actual: NSBitmapImageRep
    ) throws {
        try FileManager.default.createDirectory(at: mismatchDirectory, withIntermediateDirectories: true)
        try actualData.write(to: mismatchDirectory.appendingPathComponent("\(name)-actual.png"))
        guard let diffData = diffPNG(expected: expected, actual: actual) else {
            return
        }
        try diffData.write(to: mismatchDirectory.appendingPathComponent("\(name)-diff.png"))
    }

    private func diffPNG(expected: NSBitmapImageRep, actual: NSBitmapImageRep) -> Data? {
        guard expected.pixelsWide == actual.pixelsWide,
              expected.pixelsHigh == actual.pixelsHigh,
              let diff = NSBitmapImageRep(
                  bitmapDataPlanes: nil,
                  pixelsWide: expected.pixelsWide,
                  pixelsHigh: expected.pixelsHigh,
                  bitsPerSample: 8,
                  samplesPerPixel: 4,
                  hasAlpha: true,
                  isPlanar: false,
                  colorSpaceName: .deviceRGB,
                  bytesPerRow: 0,
                  bitsPerPixel: 0
              ) else {
            return nil
        }

        let mismatchColor = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        for y in 0..<expected.pixelsHigh {
            for x in 0..<expected.pixelsWide {
                let expectedRGBA = rgba(expected.colorAt(x: x, y: y))
                let actualRGBA = rgba(actual.colorAt(x: x, y: y))
                let delta = channelDelta(expectedRGBA, actualRGBA)
                diff.setColor(delta > 12 ? mismatchColor : .clear, atX: x, y: y)
            }
        }
        return diff.representation(using: .png, properties: [:])
    }

    private func rgba(_ color: NSColor?) -> RGBAPixel {
        guard let color = color?.usingColorSpace(.deviceRGB) else {
            return RGBAPixel(red: 0, green: 0, blue: 0, alpha: 0)
        }
        return RGBAPixel(
            red: Int((color.redComponent * 255).rounded()),
            green: Int((color.greenComponent * 255).rounded()),
            blue: Int((color.blueComponent * 255).rounded()),
            alpha: Int((color.alphaComponent * 255).rounded())
        )
    }

    private var snapshotDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("__Snapshots__", isDirectory: true)
    }

    private var mismatchDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeCandidatePanelSnapshotDiffs", isDirectory: true)
    }

    private func lightHorizontalModel() -> CandidatePanelRenderModel {
        CandidatePanelRenderModel(
            title: "KnowType",
            previewText: nil,
            rows: [
                row(.prefixCandidate, selection: .prefixCandidate(0), shortcut: "1", text: "方案一", selected: true, role: .lockedPrefix),
                row(.aiRecommendation, selection: .aiRecommendation, shortcut: "2", text: "AI 建议", role: .aiRecommendation),
                row(.prefixCandidate, selection: .prefixCandidate(1), shortcut: "3", text: "方案二", role: .lockedPrefix),
                row(.aiRecommendation, selection: .aiRecommendation, shortcut: "⇥", text: "继续", role: .aiRecommendation)
            ]
        )
    }

    private func darkVerticalModel() -> CandidatePanelRenderModel {
        CandidatePanelRenderModel(
            title: "KnowType",
            previewText: nil,
            rows: [
                row(.prefixCandidate, selection: .prefixCandidate(0), shortcut: "1", text: "先做最小实现", selected: true, role: .lockedPrefix),
                row(.aiRecommendation, selection: .aiRecommendation, shortcut: "2", text: "AI 推荐句", role: .aiRecommendation),
                row(.prefixCandidate, selection: .prefixCandidate(1), shortcut: "3", text: "完整方案", role: .lockedPrefix),
                row(.prefixCandidate, selection: .prefixCandidate(2), shortcut: "4", text: "风险评估", role: .lockedPrefix),
                row(.aiRecommendation, selection: .aiRecommendation, shortcut: "⇥", text: "继续推进", role: .aiRecommendation)
            ]
        )
    }

    private func aiStatusModel() -> CandidatePanelRenderModel {
        CandidatePanelRenderModel(
            title: "KnowType",
            previewText: nil,
            rows: [
                row(.prefixCandidate, selection: .prefixCandidate(0), shortcut: "1", text: "这个交互", selected: true, role: .lockedPrefix),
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
                ),
                row(.prefixCandidate, selection: .prefixCandidate(1), shortcut: "2", text: "这个界面", role: .lockedPrefix)
            ]
        )
    }

    private func preeditVerticalModel() -> CandidatePanelRenderModel {
        CandidatePanelRenderModel(
            title: "KnowType",
            previewText: nil,
            rows: [
                row(.preedit, selection: nil, shortcut: nil, text: "zhi jian", selected: false, enabled: true, role: .rawInput),
                row(.prefixCandidate, selection: .prefixCandidate(0), shortcut: "1", text: "知键", selected: true, role: .lockedPrefix),
                row(.aiRecommendation, selection: .aiRecommendation, shortcut: "⇥", text: "知键输入法设计系统", role: .aiRecommendation),
                row(.prefixCandidate, selection: .prefixCandidate(1), shortcut: "2", text: "指尖", role: .lockedPrefix)
            ]
        )
    }

    private func row(
        _ kind: CandidatePanelRowKind,
        selection: CandidatePanelSelection?,
        shortcut: String?,
        text: String,
        selected: Bool = false,
        enabled: Bool = true,
        role: CandidatePanelVisualRole
    ) -> CandidatePanelRenderRow {
        CandidatePanelRenderRow(
            kind: kind,
            selection: selection,
            shortcutLabel: shortcut,
            text: text,
            isSelected: selected,
            isEnabled: enabled,
            visualRole: role
        )
    }
}

private struct RGBAPixel {
    var red: Int
    var green: Int
    var blue: Int
    var alpha: Int
}

private struct SnapshotComparison {
    var mismatchedPixels: Int
    var largeDeltaPixels: Int = 0
    var maxChannelDelta: Int
    var totalChannelDelta: Int = 0
    var totalPixels: Int

    var averageChannelDelta: Double {
        guard totalPixels > 0 else {
            return 0
        }
        return Double(totalChannelDelta) / Double(totalPixels)
    }

    var isAcceptable: Bool {
        mismatchedPixels <= max(8, totalPixels / 5)
            && largeDeltaPixels <= max(4, totalPixels / 50)
            && maxChannelDelta <= 180
            && averageChannelDelta <= 8
    }
}

private struct SnapshotCandidatePanelTextMeasurer: CandidatePanelTextMeasuring {
    func textWidth(for row: CandidatePanelRenderRow) -> CGFloat {
        switch row.visualRole {
        case .lockedPrefix:
            return min(CGFloat(row.text.count) * 16, 210)
        case .aiRecommendation:
            return min(CGFloat(row.text.count) * 15, 290)
        case .symbolCandidate:
            return min(CGFloat(row.text.count) * 16, 180)
        case .rawInput, .status:
            return min(CGFloat(row.text.count) * 10, 180)
        }
    }

    func shortcutWidth(for label: String) -> CGFloat {
        if label == "⇥" {
            return 11
        }
        return CGFloat(label.count) * 7
    }
}

private struct SnapshotScreenProvider: ScreenGeometryProviding {
    var screens: [CandidateAnchorScreen] = [
        CandidateAnchorScreen(
            identifier: "snapshot",
            frame: CGRect(x: 0, y: 0, width: 900, height: 600),
            visibleFrame: CGRect(x: 0, y: 0, width: 900, height: 600)
        )
    ]
}
#endif

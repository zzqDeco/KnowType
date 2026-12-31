import XCTest
@testable import KnowTypeDesignSystem

#if canImport(AppKit)
import AppKit
#endif

final class KnowTypeDesignSystemTests: XCTestCase {
    func testSpacingScaleIsStrictlyIncreasing() {
        let scale = [
            DesignSpacing.xxs,
            DesignSpacing.xs,
            DesignSpacing.sm,
            DesignSpacing.md,
            DesignSpacing.lg,
            DesignSpacing.xl,
            DesignSpacing.xxl
        ]
        for index in 1..<scale.count {
            XCTAssertGreaterThan(scale[index], scale[index - 1])
        }
    }

    func testCandidatePanelMetricsPreservesConcentricGeometryAndDefaults() {
        let metrics = CandidatePanelMetrics.standard

        XCTAssertEqual(metrics.horizontalMinimumWidth, 220)
        XCTAssertEqual(metrics.horizontalMaximumWidth, 720)
        XCTAssertEqual(metrics.verticalMinimumWidth, 220)
        XCTAssertEqual(metrics.verticalMaximumWidth, 560)
        XCTAssertEqual(metrics.horizontalRowHeight, 26)
        XCTAssertEqual(metrics.verticalRowHeight, 26)
        XCTAssertEqual(metrics.minimumVerticalRowHeight, 20)
        XCTAssertEqual(metrics.contentInsets.horizontal, 10)
        XCTAssertEqual(metrics.contentInsets.vertical, 8)
        XCTAssertEqual(metrics.itemInsets.horizontal, 12)
        XCTAssertEqual(metrics.accessoryWidth, 12)
        XCTAssertGreaterThan(metrics.aiBadgeWidth, 0)
        XCTAssertGreaterThan(metrics.aiBadgeHeight, 0)
        XCTAssertGreaterThan(metrics.headerSeparatorExtraSpacing, 0)
        XCTAssertGreaterThan(metrics.panelCornerRadius, metrics.rowCornerRadius)
    }

    func testSettingsLayoutTokensAreConsistent() {
        XCTAssertGreaterThanOrEqual(SettingsLayoutTokens.windowDefaultWidth, SettingsLayoutTokens.windowMinWidth)
        XCTAssertGreaterThanOrEqual(SettingsLayoutTokens.windowDefaultHeight, SettingsLayoutTokens.windowMinHeight)
        XCTAssertLessThan(SettingsLayoutTokens.sidebarMinWidth, SettingsLayoutTokens.sidebarIdealWidth)
        XCTAssertLessThan(SettingsLayoutTokens.sidebarIdealWidth, SettingsLayoutTokens.sidebarMaxWidth)
        XCTAssertGreaterThan(SettingsLayoutTokens.formMaxWidth, 600)
    }

    #if canImport(AppKit)
    func testNativeAndSnapshotThemesProvideDistinctVisualStates() {
        let native = NativeCandidatePanelTheme()
        let light = SnapshotCandidatePanelTheme.light
        let dark = SnapshotCandidatePanelTheme.dark

        XCTAssertTrue(native.usesVibrancyMaterial)
        XCTAssertNil(native.forcedAppearanceName)
        XCTAssertTrue(native.animatesActivityIndicators)
        XCTAssertNil(native.panelBackgroundColor())

        XCTAssertFalse(light.usesVibrancyMaterial)
        XCTAssertEqual(light.forcedAppearanceName, .aqua)
        XCTAssertFalse(light.animatesActivityIndicators)
        XCTAssertNotNil(light.panelBackgroundColor())

        XCTAssertFalse(dark.usesVibrancyMaterial)
        XCTAssertEqual(dark.forcedAppearanceName, .darkAqua)
        XCTAssertFalse(dark.animatesActivityIndicators)
        XCTAssertNotEqual(light.panelBackgroundColor(), dark.panelBackgroundColor())

        // Hover and AI states must be visually distinct from transparent normal prefix rows.
        XCTAssertEqual(light.rowBackgroundColor(for: .lockedPrefix, state: .normal).alphaComponent, 0)
        XCTAssertGreaterThan(light.rowBackgroundColor(for: .lockedPrefix, state: .hovered).alphaComponent, 0)
        XCTAssertGreaterThan(light.rowBackgroundColor(for: .aiRecommendation, state: .normal).alphaComponent, 0)
        XCTAssertNotNil(light.rowBorderColor(for: .aiRecommendation, state: .normal))
        XCTAssertNil(light.rowBorderColor(for: .lockedPrefix, state: .normal))
        XCTAssertNotEqual(
            light.aiBadgeBackgroundColor(state: .normal),
            light.aiBadgeBackgroundColor(state: .selected)
        )
        XCTAssertNotEqual(
            light.aiBadgeForegroundColor(state: .normal),
            light.aiBadgeForegroundColor(state: .selected)
        )
    }

    func testNativeThemeResolvesDistinctBorderColorsForLightAndDarkAppearance() throws {
        let theme = NativeCandidatePanelTheme()
        var lightCG: CGColor?
        var darkCG: CGColor?

        let aqua = try XCTUnwrap(NSAppearance(named: .aqua))
        aqua.performAsCurrentDrawingAppearance {
            lightCG = theme.panelBorderColor().cgColor
        }

        let darkAqua = try XCTUnwrap(NSAppearance(named: .darkAqua))
        darkAqua.performAsCurrentDrawingAppearance {
            darkCG = theme.panelBorderColor().cgColor
        }

        XCTAssertNotNil(lightCG)
        XCTAssertNotNil(darkCG)
        XCTAssertNotEqual(lightCG, darkCG)
    }
    #endif
}

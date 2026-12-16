import KnowTypeCore
import XCTest
@testable import KnowTypeInputMethod

final class InputRuntimeBoundariesTests: XCTestCase {
    func testCandidatePanelPresenterForwardsAppliedAndHiddenFrames() {
        let host = RecordingBoundaryHost()
        let presenter = CandidatePanelPresenter(host: host)
        var panelState = CandidatePanelState()
        panelState.update(
            rawInput: "ni",
            suggestion: nil,
            anchorRect: CGRect(x: 20, y: 40, width: 0, height: 18),
            anchorSource: .firstRectMarkedEnd,
            isDisplayable: true
        )
        let visibleFrame = CandidatePanelFrame(
            presentationGeneration: 3,
            compositionID: 7,
            rawRevision: 2,
            rawLength: 2,
            panelModel: panelState,
            anchorSource: .firstRectMarkedEnd,
            visibilityReason: .compositionActive
        )

        presenter.apply(visibleFrame, locale: .mixed)
        presenter.hide(
            reason: .escape,
            presentationGeneration: 4,
            compositionID: 7,
            rawRevision: 2,
            rawLength: 2,
            locale: .zhCN
        )

        XCTAssertEqual(host.frames.count, 2)
        XCTAssertTrue(host.frames[0].isVisible)
        XCTAssertEqual(host.frames[0].presentationGeneration, 3)
        XCTAssertEqual(host.locales[0], .mixed)
        XCTAssertFalse(host.frames[1].isVisible)
        XCTAssertEqual(host.frames[1].visibilityReason, .escape)
        XCTAssertEqual(host.frames[1].presentationGeneration, 4)
        XCTAssertEqual(host.locales[1], .zhCN)
    }
}

private final class RecordingBoundaryHost: InputControllerHost {
    var currentClient: InputControllerClient? { nil }
    private(set) var frames: [CandidatePanelFrame] = []
    private(set) var locales: [KnowTypeLocale] = []

    func updateComposition() {}
    func applyCandidatePanelFrame(_ frame: CandidatePanelFrame, locale: KnowTypeLocale) {
        frames.append(frame)
        locales.append(locale)
    }
    func scheduleDelayedReanchor(_: @escaping @Sendable () -> Void) {}
    func schedulePostInsertCaretVerification(_: @escaping @Sendable () -> Void) {}
}

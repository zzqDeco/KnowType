import XCTest
@testable import KnowTypeSettingsUI

final class DebugInstallGuidanceTests: XCTestCase {
    func testGuidanceProvidesUserFacingChineseTroubleshootingSteps() {
        let steps = DebugInstallGuidance.steps

        XCTAssertEqual(steps.map(\.id), ["enable", "switch", "logs"])
        XCTAssertTrue(steps.contains {
            $0.title == "启用输入源"
                && $0.detail.contains("允许")
                && $0.detail.contains("知键")
                && $0.detail.contains("KnowType")
        })
        XCTAssertTrue(steps.contains {
            $0.title == "切换与验证"
                && $0.detail.contains("知键")
        })
        XCTAssertTrue(steps.contains {
            $0.title == "查看日志与数据目录"
                && $0.detail.contains("KnowTypeInputMethodApp")
        })
    }

    func testGuidanceDoesNotExposeDeveloperScriptCommands() {
        for step in DebugInstallGuidance.steps {
            XCTAssertFalse(step.title.contains("./scripts/"))
            XCTAssertFalse(step.detail.contains("./scripts/"))
            XCTAssertFalse(step.detail.contains("rollback-inputmethod.sh"))
            XCTAssertFalse(step.detail.contains("diagnose-inputmethod.sh"))
            XCTAssertFalse(step.detail.contains("accepted-learning.sh"))
        }
    }
}

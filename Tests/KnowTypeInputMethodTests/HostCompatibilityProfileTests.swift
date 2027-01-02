import XCTest
@testable import KnowTypeInputMethod

final class HostCompatibilityProfileTests: XCTestCase {
    func testCodeEditorAndElectronHostsDefaultToInlineCarrier() {
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.openai.codex"), .inline)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.apple.dt.Xcode"), .inline)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.microsoft.VSCode"), .inline)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.visualstudio.code.oss"), .inline)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.electron.host"), .inline)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.jetbrains.intellij"), .inline)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.todesktop.app"), .inline)
    }

    func testTerminalStyleHostsMatchPlaceholderCarrierProfile() {
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.apple.Terminal"), .terminalPlaceholder)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.googlecode.iterm2"), .terminalPlaceholder)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "org.vim.MacVim"), .terminalPlaceholder)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "org.gnu.Emacs"), .terminalPlaceholder)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.googlecode.iterm2.helper"), .terminalPlaceholder)
    }

    func testInlineHostsRemainDefaultForBrowsersAndUnknownClients() {
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.apple.TextEdit"), .inline)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.apple.Safari"), .inline)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.google.Chrome"), .inline)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: nil), .inline)
        XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: "com.example.CustomHost"), .inline)
    }

    func testChromiumAndElectronHostsUseReducedGeometryProbesWhileKeepingInlineCarrier() {
        for bundleID in [
            "com.google.Chrome",
            "com.google.Chrome.canary",
            "com.google.antigravity",
            "com.microsoft.VSCode",
            "com.todesktop.230313mzl4w4u92",
            "ai.deepseek.dsh.desktop.next",
            "sh.viva.studio",
            "com.tencent.qq",
            "md.obsidian"
        ] {
            XCTAssertTrue(
                HostCompatibilityProfile.usesReducedGeometryProbes(bundleIdentifier: bundleID),
                "Expected reduced geometry probes for \(bundleID)"
            )
            XCTAssertEqual(HostCompatibilityProfile.profile(bundleIdentifier: bundleID), .inline)
        }

        for bundleID in [
            "com.apple.TextEdit",
            "com.apple.Safari",
            "com.apple.dt.Xcode",
            "com.example.CustomHost",
            "",
            nil
        ] {
            XCTAssertFalse(
                HostCompatibilityProfile.usesReducedGeometryProbes(bundleIdentifier: bundleID),
                "Expected standard geometry probes for \(bundleID ?? "<nil>")"
            )
        }
    }
}

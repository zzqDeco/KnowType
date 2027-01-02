import Foundation

struct HostCompatibilityProfile: Sendable, Equatable {
    enum Carrier: Sendable, Equatable {
        case inlineComposition
        case placeholderComposition
    }

    var carrier: Carrier

    static func profile(bundleIdentifier: String?) -> HostCompatibilityProfile {
        guard let bundleIdentifier else {
            return .inline
        }
        if terminalPlaceholderBundleIDs.contains(bundleIdentifier)
            || terminalPlaceholderBundleIDPrefixes.contains(where: { bundleIdentifier.hasPrefix($0) }) {
            return .terminalPlaceholder
        }
        return .inline
    }

    static let inline = HostCompatibilityProfile(
        carrier: .inlineComposition
    )

    static let terminalPlaceholder = HostCompatibilityProfile(
        carrier: .placeholderComposition
    )

    static func usesReducedGeometryProbes(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else {
            return false
        }
        return reducedGeometryProbeBundleIDs.contains(bundleIdentifier)
            || reducedGeometryProbeBundleIDPrefixes.contains(where: { bundleIdentifier.hasPrefix($0) })
    }

    private static let terminalPlaceholderBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "org.gnu.Aquamacs",
        "org.gnu.Emacs",
        "org.vim.MacVim"
    ]

    private static let terminalPlaceholderBundleIDPrefixes = [
        "com.googlecode.iterm2"
    ]

    private static let reducedGeometryProbeBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.antigravity",
        "com.google.GeminiMacOS",
        "com.microsoft.VSCode",
        "com.visualstudio.code.oss",
        "company.thebrowser.Browser",
        "md.obsidian",
        "notion.id",
        "com.tinyspeck.slackmacgap",
        "com.hnc.Discord",
        "com.linear",
        "com.figma.Desktop",
        "com.tencent.qq",
        "sh.viva.studio",
        "com.exafunction.windsurf"
    ]

    private static let reducedGeometryProbeBundleIDPrefixes = [
        "com.google.Chrome.",
        "org.chromium.",
        "com.microsoft.VSCode",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi",
        "com.todesktop.",
        "com.exafunction.windsurf.",
        "ai.deepseek.",
        "sh.viva.studio.",
        "com.github.electron",
        "com.electron.",
        "notion.id.",
        "com.hnc.Discord.",
        "com.tencent.qq."
    ]
}

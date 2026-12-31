#if canImport(AppKit)
import AppKit

/// VoiceOver accessibility element representing a single candidate panel row with stale-generation protection.
final class CandidatePanelAccessibilityRow: NSAccessibilityElement {
    weak var owner: CandidatePanelContentView?
    let index: Int
    let rowFrame: NSRect
    let screenFrame: NSRect
    let label: String
    let selection: CandidatePanelSelection?
    let renderGeneration: UInt64
    let isEnabled: Bool
    let isSelected: Bool

    init(
        owner: CandidatePanelContentView,
        index: Int,
        frame: NSRect,
        screenFrame: NSRect,
        label: String,
        selection: CandidatePanelSelection?,
        renderGeneration: UInt64,
        isEnabled: Bool,
        isSelected: Bool
    ) {
        self.owner = owner
        self.index = index
        self.rowFrame = frame
        self.screenFrame = screenFrame
        self.label = label
        self.selection = selection
        self.renderGeneration = renderGeneration
        self.isEnabled = isEnabled
        self.isSelected = isSelected
        super.init()
    }

    override func accessibilityParent() -> Any? {
        owner
    }

    override func accessibilityRole() -> NSAccessibility.Role {
        isEnabled ? .button : .staticText
    }

    override func accessibilityLabel() -> String? {
        label
    }

    override func isAccessibilityEnabled() -> Bool {
        isEnabled
    }

    override func isAccessibilitySelected() -> Bool {
        isSelected
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityFrame() -> NSRect {
        screenFrame
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled,
              let selection else {
            return false
        }
        let expectedRenderGeneration = renderGeneration
        return MainActor.assumeIsolated { [weak owner] in
            owner?.commitAccessibilitySelection(
                selection,
                renderGeneration: expectedRenderGeneration
            ) ?? false
        }
    }
}
#endif

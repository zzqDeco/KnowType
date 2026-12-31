#if canImport(AppKit)
import AppKit

/// Bounded FIFO-cached text width measurer avoiding repeated CoreText measurements on the typing hot path.
final class CachingCandidatePanelTextMeasurer: CandidatePanelTextMeasuring {
    static let maxTextWidthEntries = 256
    static let maxShortcutWidthEntries = 64

    private let base: any CandidatePanelTextMeasuring
    private var textWidthCache: [TextWidthKey: CGFloat] = [:]
    private var textWidthOrder: [TextWidthKey] = []
    private var shortcutWidthCache: [String: CGFloat] = [:]
    private var shortcutWidthOrder: [String] = []

    convenience init(appearance: CandidatePanelAppearance = .native) {
        self.init(base: AppKitCandidatePanelTextMeasurer(appearance: appearance))
    }

    init(base: any CandidatePanelTextMeasuring) {
        self.base = base
    }

    var cachedTextWidthCount: Int {
        textWidthCache.count
    }

    var cachedShortcutWidthCount: Int {
        shortcutWidthCache.count
    }

    func textWidth(for row: CandidatePanelRenderRow) -> CGFloat {
        let key = TextWidthKey(
            text: row.text,
            role: row.visualRole
        )
        if let width = textWidthCache[key] {
            return width
        }
        let width = base.textWidth(for: row)
        if textWidthCache.count >= Self.maxTextWidthEntries, !textWidthOrder.isEmpty {
            let evicted = textWidthOrder.removeFirst()
            textWidthCache.removeValue(forKey: evicted)
        }
        textWidthCache[key] = width
        textWidthOrder.append(key)
        return width
    }

    func shortcutWidth(for label: String) -> CGFloat {
        if let width = shortcutWidthCache[label] {
            return width
        }
        let width = base.shortcutWidth(for: label)
        if shortcutWidthCache.count >= Self.maxShortcutWidthEntries, !shortcutWidthOrder.isEmpty {
            let evicted = shortcutWidthOrder.removeFirst()
            shortcutWidthCache.removeValue(forKey: evicted)
        }
        shortcutWidthCache[label] = width
        shortcutWidthOrder.append(label)
        return width
    }
}

private struct TextWidthKey: Hashable {
    var text: String
    var role: CandidatePanelVisualRole
}

private struct AppKitCandidatePanelTextMeasurer: CandidatePanelTextMeasuring {
    var appearance: CandidatePanelAppearance = .native

    func textWidth(for row: CandidatePanelRenderRow) -> CGFloat {
        ceil(
            (row.text as NSString).size(
                withAttributes: [
                    .font: appearance.font(for: row.visualRole)
                ]
            ).width
        )
    }

    func shortcutWidth(for label: String) -> CGFloat {
        ceil(
            (label as NSString).size(
                withAttributes: [
                    .font: appearance.shortcutFont()
                ]
            ).width
        )
    }
}
#endif

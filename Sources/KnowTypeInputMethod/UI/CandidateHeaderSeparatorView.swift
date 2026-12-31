#if canImport(AppKit)
import AppKit

/// Subtle horizontal hairline separating fixed preedit/status headers from candidate rows.
@MainActor
final class CandidateHeaderSeparatorView: NSView {
    override init(frame frameRect: NSRect = .zero) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func applyColor(_ color: NSColor, in appearance: NSAppearance) {
        appearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = color.cgColor
        }
    }
}
#endif

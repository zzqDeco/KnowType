#if canImport(AppKit)
import AppKit
import KnowTypeDesignSystem

/// Rounded macOS HUD glass or deterministic snapshot surface container for the candidate panel.
@MainActor
final class CandidatePanelSurfaceView: NSView {
    private let effectView: NSVisualEffectView?

    init(frame frameRect: NSRect = .zero, theme: any CandidatePanelTheme) {
        if theme.usesVibrancyMaterial {
            let effectView = NSVisualEffectView()
            effectView.material = theme.material
            effectView.blendingMode = theme.blendingMode
            effectView.state = .active
            effectView.autoresizingMask = [.width, .height]
            self.effectView = effectView
        } else {
            self.effectView = nil
        }
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = theme.metrics.panelCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = theme.metrics.borderWidth

        if let effectView {
            effectView.frame = bounds
            addSubview(effectView)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool {
        true
    }

    override func layout() {
        super.layout()
        effectView?.frame = bounds
    }

    func applyResolvedColors(using theme: any CandidatePanelTheme, in appearance: NSAppearance) {
        appearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = theme.panelBorderColor().cgColor
            layer?.backgroundColor = theme.panelBackgroundColor()?.cgColor
        }
    }
}
#endif

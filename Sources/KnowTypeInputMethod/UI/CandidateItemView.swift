#if canImport(AppKit)
import AppKit
import KnowTypeDesignSystem

/// Reusable AppKit candidate row supporting hover/pressed/selected states, AI badge, and pending spinner.
@MainActor
final class CandidateItemView: NSView {
    private let shortcutLabel: NSTextField
    private let aiBadgeView = AICandidateBadgeView()
    private let spinner: NSProgressIndicator
    private let textLabel: NSTextField
    private var spinnerLeadingConstraint: NSLayoutConstraint?
    private var spinnerCenterYConstraint: NSLayoutConstraint?

    private(set) var currentRow: CandidatePanelRenderRow?
    private(set) var currentLayoutItem: CandidatePanelLayoutItem?
    private(set) var interactionState: CandidatePanelItemInteractionState = .normal
    private var currentTheme: any CandidatePanelTheme

    init(frame frameRect: NSRect = .zero, theme: any CandidatePanelTheme) {
        self.currentTheme = theme
        self.shortcutLabel = Self.makeBaseLabel()
        self.textLabel = Self.makeBaseLabel()
        self.spinner = Self.makeSpinner(accessoryWidth: theme.metrics.accessoryWidth)
        super.init(frame: frameRect)

        wantsLayer = true
        layer?.cornerRadius = theme.metrics.rowCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        shortcutLabel.alignment = .right
        textLabel.lineBreakMode = .byTruncatingTail
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool {
        true
    }

    func configure(
        row: CandidatePanelRenderRow,
        layoutItem: CandidatePanelLayoutItem,
        interactionState: CandidatePanelItemInteractionState,
        theme: any CandidatePanelTheme,
        in appearance: NSAppearance
    ) {
        self.currentRow = row
        self.currentLayoutItem = layoutItem
        self.currentTheme = theme
        self.interactionState = interactionState
        self.frame = layoutItem.frame

        layer?.cornerRadius = theme.metrics.rowCornerRadius

        let metrics = theme.metrics
        let cellHorizontalInset: CGFloat = 2
        var cursorX = metrics.itemInsets.left

        if let shortcutText = row.shortcutLabel {
            if shortcutLabel.superview !== self {
                addSubview(shortcutLabel)
            }
            shortcutLabel.stringValue = shortcutText
            shortcutLabel.font = theme.shortcutFont()
            let fitting = shortcutLabel.fittingSize
            let measuredHeight = ceil(fitting.height)
            let labelWidth = layoutItem.shortcutLabelWidth > 0
                ? layoutItem.shortcutLabelWidth
                : max(0, ceil(fitting.width) - cellHorizontalInset * 2)
            let height = min(measuredHeight, bounds.height)
            shortcutLabel.frame = NSRect(
                x: cursorX - cellHorizontalInset,
                y: floor((bounds.height - height) / 2),
                width: labelWidth + cellHorizontalInset * 2,
                height: height
            )
            cursorX += labelWidth + metrics.shortcutTextSpacing
        } else {
            shortcutLabel.removeFromSuperview()
        }

        if row.showsAIBadge {
            if aiBadgeView.superview !== self {
                addSubview(aiBadgeView)
            }
            aiBadgeView.frame = NSRect(
                x: cursorX,
                y: floor((bounds.height - metrics.aiBadgeHeight) / 2),
                width: metrics.aiBadgeWidth,
                height: metrics.aiBadgeHeight
            )
            cursorX += metrics.aiBadgeWidth + metrics.aiBadgeSpacing
        } else {
            aiBadgeView.removeFromSuperview()
        }

        if row.accessory == .spinner {
            attachSpinnerIfNeeded(leadingX: cursorX, animates: theme.animatesActivityIndicators)
            cursorX += metrics.accessoryWidth + metrics.accessoryTextSpacing
        } else {
            detachSpinner()
        }

        if !row.text.isEmpty {
            if textLabel.superview !== self {
                addSubview(textLabel)
            }
            textLabel.stringValue = row.text
            textLabel.font = theme.font(for: row.visualRole.themeRole)
            let fitting = textLabel.fittingSize
            let maxFrameWidth = max(0, layoutItem.textWidthLimit) + cellHorizontalInset * 2
            let width = min(ceil(fitting.width), maxFrameWidth)
            let height = min(ceil(fitting.height), bounds.height)
            textLabel.frame = NSRect(
                x: cursorX - cellHorizontalInset,
                y: floor((bounds.height - height) / 2),
                width: width,
                height: height
            )
        } else {
            textLabel.removeFromSuperview()
        }

        applyResolvedColors(in: appearance)
    }

    func updateInteractionState(
        _ newState: CandidatePanelItemInteractionState,
        in appearance: NSAppearance
    ) {
        guard interactionState != newState else {
            return
        }
        interactionState = newState
        applyResolvedColors(in: appearance)
    }

    func applyResolvedColors(in appearance: NSAppearance) {
        guard let row = currentRow else {
            return
        }
        let role = row.visualRole.themeRole
        let state = interactionState
        let theme = currentTheme

        appearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = theme.rowBackgroundColor(for: role, state: state).cgColor
            if let borderColor = theme.rowBorderColor(for: role, state: state) {
                layer?.borderWidth = theme.metrics.borderWidth
                layer?.borderColor = borderColor.cgColor
            } else {
                layer?.borderWidth = 0
                layer?.borderColor = nil
            }

            if shortcutLabel.superview === self {
                shortcutLabel.textColor = theme.shortcutColor(for: role, state: state)
            }
            if textLabel.superview === self {
                textLabel.textColor = theme.textColor(for: role, state: state)
            }
            if aiBadgeView.superview === self {
                aiBadgeView.configure(
                    backgroundColor: theme.aiBadgeBackgroundColor(state: state),
                    foregroundColor: theme.aiBadgeForegroundColor(state: state),
                    cornerRadius: theme.metrics.aiBadgeCornerRadius
                )
            }
        }
    }

    func stopAnimationsAndReset() {
        detachSpinner()
        shortcutLabel.removeFromSuperview()
        aiBadgeView.removeFromSuperview()
        textLabel.removeFromSuperview()
        currentRow = nil
        currentLayoutItem = nil
        interactionState = .normal
    }

    private func attachSpinnerIfNeeded(leadingX: CGFloat, animates: Bool) {
        if spinner.superview !== self {
            addSubview(spinner)
            let leading = spinner.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leadingX)
            let centerY = spinner.centerYAnchor.constraint(equalTo: centerYAnchor)
            NSLayoutConstraint.activate([leading, centerY])
            spinnerLeadingConstraint = leading
            spinnerCenterYConstraint = centerY
        } else {
            spinnerLeadingConstraint?.constant = leadingX
        }
        if animates {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
    }

    private func detachSpinner() {
        spinner.stopAnimation(nil)
        if let leading = spinnerLeadingConstraint {
            leading.isActive = false
            spinnerLeadingConstraint = nil
        }
        if let centerY = spinnerCenterYConstraint {
            centerY.isActive = false
            spinnerCenterYConstraint = nil
        }
        if spinner.superview != nil {
            spinner.removeFromSuperview()
        }
    }

    private static func makeBaseLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = true
        label.maximumNumberOfLines = 1
        label.drawsBackground = false
        label.isBezeled = false
        label.isEditable = false
        label.isSelectable = false
        return label
    }

    private static func makeSpinner(accessoryWidth: CGFloat) -> NSProgressIndicator {
        let spinner = NSProgressIndicator()
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.isDisplayedWhenStopped = true
        spinner.setContentCompressionResistancePriority(.required, for: .horizontal)
        spinner.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            spinner.widthAnchor.constraint(equalToConstant: accessoryWidth),
            spinner.heightAnchor.constraint(equalToConstant: accessoryWidth)
        ])
        return spinner
    }
}
#endif

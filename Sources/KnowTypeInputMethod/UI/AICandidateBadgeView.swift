#if canImport(AppKit)
import AppKit
import KnowTypeDesignSystem

/// Resolution-independent CoreGraphics vector sparkle micro-badge identifying AI recommendation rows.
@MainActor
final class AICandidateBadgeView: NSView {
    private var badgeBackgroundColor: NSColor = DesignAppKitColors.nativeAIBadgeBackground
    private var badgeForegroundColor: NSColor = DesignAppKitColors.nativeAIBadgeForeground
    private var cornerRadius: CGFloat = DesignRadius.aiBadge

    override var isFlipped: Bool {
        true
    }

    func configure(
        backgroundColor: NSColor,
        foregroundColor: NSColor,
        cornerRadius: CGFloat
    ) {
        self.badgeBackgroundColor = backgroundColor
        self.badgeForegroundColor = foregroundColor
        self.cornerRadius = cornerRadius
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 0, bounds.height > 0 else {
            return
        }

        let pillPath = NSBezierPath(
            roundedRect: bounds,
            xRadius: cornerRadius,
            yRadius: cornerRadius
        )
        badgeBackgroundColor.setFill()
        pillPath.fill()

        badgeForegroundColor.setFill()
        let primaryCenter = NSPoint(x: bounds.midX - 1.6, y: bounds.midY + 0.4)
        sparklePath(center: primaryCenter, outerRadius: 4.4, innerRadius: 1.35).fill()

        let secondaryCenter = NSPoint(x: bounds.midX + 4.0, y: bounds.midY - 3.1)
        sparklePath(center: secondaryCenter, outerRadius: 2.1, innerRadius: 0.65).fill()
    }

    private func sparklePath(center: NSPoint, outerRadius: CGFloat, innerRadius: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        let top = NSPoint(x: center.x, y: center.y - outerRadius)
        let right = NSPoint(x: center.x + outerRadius, y: center.y)
        let bottom = NSPoint(x: center.x, y: center.y + outerRadius)
        let left = NSPoint(x: center.x - outerRadius, y: center.y)

        path.move(to: top)
        path.curve(
            to: right,
            controlPoint1: NSPoint(x: center.x + innerRadius * 0.3, y: center.y - innerRadius),
            controlPoint2: NSPoint(x: center.x + innerRadius, y: center.y - innerRadius * 0.3)
        )
        path.curve(
            to: bottom,
            controlPoint1: NSPoint(x: center.x + innerRadius, y: center.y + innerRadius * 0.3),
            controlPoint2: NSPoint(x: center.x + innerRadius * 0.3, y: center.y + innerRadius)
        )
        path.curve(
            to: left,
            controlPoint1: NSPoint(x: center.x - innerRadius * 0.3, y: center.y + innerRadius),
            controlPoint2: NSPoint(x: center.x - innerRadius, y: center.y + innerRadius * 0.3)
        )
        path.curve(
            to: top,
            controlPoint1: NSPoint(x: center.x - innerRadius, y: center.y - innerRadius * 0.3),
            controlPoint2: NSPoint(x: center.x - innerRadius * 0.3, y: center.y - innerRadius)
        )
        path.close()
        return path
    }
}
#endif

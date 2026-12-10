import SwiftUI

/// Shared geometry and spring animation parameters for the Dynamic Island / boring.notch style shell.
enum NotchMotion {
    // Top concave ear radii (outer curves blending into screen top edge)
    static let collapsedTopCornerRadius: CGFloat = 6
    static let expandedTopCornerRadius: CGFloat = 12

    // Bottom convex corner radii
    static let collapsedBottomCornerRadius: CGFloat = 10
    static let expandedBottomCornerRadius: CGFloat = 20

    // Transparent GPU canvas buffers around the visible black main body:
    // horizontal buffer covers expandedTopCornerRadius (12) + drop shadow radius (10) + margin (4)
    static let horizontalCanvasPadding: CGFloat = 26
    // bottom buffer covers drop shadow (radius 10 + y 4) + spring overshoot (~5) + margin (7)
    static let bottomCanvasPadding: CGFloat = 26

    // Industry-standard boring.notch spring curves
    static let openSpring = Animation.spring(response: 0.40, dampingFraction: 0.80, blendDuration: 0)
    // Crisp, liquid-absorption close spring (snappy start, silky deceleration, zero visible bounce)
    static let closeSpring = Animation.spring(response: 0.30, dampingFraction: 0.88, blendDuration: 0)
    static let heightAdjustSpring = Animation.spring(response: 0.36, dampingFraction: 0.86, blendDuration: 0)

    // Staggered content opacity timings
    static let contentFadeOutDuration: TimeInterval = 0.13
    static let compactFadeOutDuration: TimeInterval = 0.11
    static let compactFadeInDuration: TimeInterval = 0.16
    static let compactFadeInDelay: TimeInterval = 0.08

    // Generous delay (>= 0.55s) before silently shrinking NSPanel canvas so close spring never gets truncated
    static let collapseWindowShrinkDelay: TimeInterval = 0.58

    // Threshold dividing wide multi-column mode (external primary display) and narrow/notch mode (built-in display)
    static let wideLayoutWidthThreshold: CGFloat = 560
}

/// Top-anchored Dynamic Island / boring.notch silhouette with outward concave top ears
/// and smooth convex bottom corners.
///
/// The vertical side walls sit strictly at `rect.minX + topCornerRadius` and `rect.maxX - topCornerRadius`.
/// Sizing this shape to `width = bodyWidth + topCornerRadius * 2` keeps the visible body's left and right
/// vertical edges 100% stationary (0px horizontal shift) even while `topCornerRadius` animates.
struct NotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    init(
        topCornerRadius: CGFloat = NotchMotion.collapsedTopCornerRadius,
        bottomCornerRadius: CGFloat = NotchMotion.collapsedBottomCornerRadius
    ) {
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let topR = min(max(topCornerRadius, 0), rect.height * 0.5, rect.width * 0.25)
        let innerWidth = max(0, rect.width - topR * 2)
        let botR = min(max(bottomCornerRadius, 0), rect.height * 0.5, innerWidth * 0.5)

        var path = Path()
        // Top-left outer ear tip flush with top edge
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // Top-left outward concave ear curving into left vertical wall
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR, y: rect.minY + topR),
            control: CGPoint(x: rect.minX + topR, y: rect.minY)
        )

        // Left vertical wall
        path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - botR))

        // Bottom-left convex corner
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR + botR, y: rect.maxY),
            control: CGPoint(x: rect.minX + topR, y: rect.maxY)
        )

        // Bottom horizontal edge
        path.addLine(to: CGPoint(x: rect.maxX - topR - botR, y: rect.maxY))

        // Bottom-right convex corner
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - topR, y: rect.maxY - botR),
            control: CGPoint(x: rect.maxX - topR, y: rect.maxY)
        )

        // Right vertical wall
        path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))

        // Top-right outward concave ear curving back to top edge
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - topR, y: rect.minY)
        )

        path.closeSubpath()
        return path
    }
}

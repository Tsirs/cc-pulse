import SwiftUI
import AppKit

final class DraggableVisualEffectView: NSVisualEffectView {
    override var mouseDownCanMoveWindow: Bool { true }
}

/// Native macOS frosted glass backing using NSVisualEffectView.
struct VisualEffectSurface: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var cornerRadius: CGFloat = 20

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = DraggableVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
        nsView.layer?.cornerRadius = cornerRadius
        nsView.layer?.cornerCurve = .continuous
    }
}

/// Top-lit specular glass border mimicking macOS Liquid Glass / Control Center panels.
struct SpecularGlassBorder: View {
    var cornerRadius: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: scheme == .dark
                        ? [Color.white.opacity(0.24), Color.white.opacity(0.08), Color.white.opacity(0.04)]
                        : [Color.white.opacity(0.85), Color.black.opacity(0.08), Color.black.opacity(0.12)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.85
            )
    }
}

/// Subtle inner frosted card background for dashboard sections.
struct InnerGlassCard<Content: View>: View {
    var cornerRadius: CGFloat = 13
    var padding: CGFloat = 11
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.56))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07),
                        lineWidth: 0.65
                    )
            )
    }
}

/// Precision circular progress ring gauge for overall composite quota.
struct CircularQuotaGauge: View {
    let displayPercent: Double      // 0...100
    let usedPercent: Double         // 0...100 (determines semantic color)
    let subtitle: String
    var size: CGFloat = 72
    var lineWidth: CGFloat = 7

    @Environment(\.colorScheme) private var scheme

    private var ringColor: Color {
        HealthLevel.from(usedPercent: usedPercent).color
    }

    private var progressFraction: Double {
        min(max(displayPercent / 100.0, 0), 1)
    }

    var body: some View {
        ZStack {
            // Track
            Circle()
                .stroke(
                    scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08),
                    lineWidth: lineWidth
                )

            // Active Arc
            Circle()
                .trim(from: 0, to: progressFraction)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            ringColor.opacity(0.75),
                            ringColor,
                            ringColor.opacity(0.95)
                        ]),
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(270)
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: ringColor.opacity(0.35), radius: 5, x: 0, y: 0)
                .animation(.spring(response: 0.55, dampingFraction: 0.85), value: progressFraction)

            // Center label
            VStack(spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 0.5) {
                    Text("\(Int(displayPercent.rounded()))")
                        .font(.system(size: size * 0.29, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Text("%")
                        .font(.system(size: size * 0.145, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 9.2, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Compact mini circular ring for the Collapsed Pill mode.
struct MiniRingGauge: View {
    let displayPercent: Double
    let usedPercent: Double
    var size: CGFloat = 24

    @Environment(\.colorScheme) private var scheme

    private var ringColor: Color {
        HealthLevel.from(usedPercent: usedPercent).color
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(
                    scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10),
                    lineWidth: 3.0
                )
            Circle()
                .trim(from: 0, to: min(max(displayPercent / 100.0, 0), 1))
                .stroke(ringColor, style: StrokeStyle(lineWidth: 3.0, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.45, dampingFraction: 0.85), value: displayPercent)
            Circle()
                .fill(ringColor.opacity(0.9))
                .frame(width: 5, height: 5)
        }
        .frame(width: size, height: size)
    }
}

/// Sleek capsule progress bar with smooth semantic or brand fill.
struct SlimQuotaBar: View {
    let fillPercent: Double         // 0...100 (how full the bar is)
    let usedPercent: Double         // 0...100 (for warning color escalation)
    let accentColor: Color
    var height: CGFloat = 5.5

    @Environment(\.colorScheme) private var scheme

    private var barColor: Color {
        if usedPercent >= 88 {
            return HealthLevel.critical.color
        } else if usedPercent >= 70 {
            return HealthLevel.caution.color
        }
        return accentColor
    }

    var body: some View {
        GeometryReader { geo in
            let fraction = min(max(fillPercent / 100.0, 0), 1)
            let fillW = max(fraction > 0 ? height : 0, geo.size.width * fraction)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [barColor.opacity(0.78), barColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: fillW)
                    .shadow(color: barColor.opacity(0.28), radius: 2.5, x: 0, y: 0)
                    .animation(.spring(response: 0.48, dampingFraction: 0.85), value: fraction)
            }
        }
        .frame(height: height)
    }
}

/// Brand squircle icon badge for each AI service.
struct ProviderIconBadge: View {
    let symbolName: String
    let accentColor: Color
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accentColor.opacity(0.24), accentColor.opacity(0.11)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .strokeBorder(accentColor.opacity(0.32), lineWidth: 0.65)
            Image(systemName: symbolName)
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(accentColor)
        }
        .frame(width: size, height: size)
    }
}

/// Subtle hoverable icon button for HUD header toolbar.
struct HUDIconButton: View {
    let symbol: String
    let helpText: String
    var isActive: Bool = false
    var isSpinning: Bool = false
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isActive ? Color.accentColor : (isHovered ? .primary : .secondary))
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
                .animation(
                    isSpinning
                        ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                        : .default,
                    value: isSpinning
                )
                .frame(width: 21, height: 21)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(
                            isActive
                                ? Color.accentColor.opacity(0.16)
                                : (isHovered
                                    ? (scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07))
                                    : Color.clear)
                        )
                )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

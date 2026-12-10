import SwiftUI

struct NotchSlotItem: Identifiable, Equatable {
    let id: String
    let shortLabel: String
    let wideLabel: String
    let wideSlotWidth: CGFloat
    let fullTitle: String
    let accentColor: Color
    let isOnline: Bool
    let offlineReason: String?
    let fiveHour: QuotaWindow?
    let sevenDay: QuotaWindow?

    func primaryShortReset(now: Date) -> String? {
        guard isOnline else { return nil }
        return fiveHour?.shortResetString(now: now) ?? sevenDay?.shortResetString(now: now)
    }
}

struct NotchLayoutMetrics: Equatable {
    // Physical notch (MacBook built-in display) wing metrics
    static let slotWidth: CGFloat = 68
    static let dividerBlockWidth: CGFloat = 7
    static let outerPadding: CGFloat = 8
    static let innerPadding: CGFloat = 5
    static let emptyWingWidth: CGFloat = 28
    static let maxWingWidth: CGFloat = 180

    // External non-notch primary display wide menu-bar metrics
    static let wideOuterPadding: CGFloat = 10
    static let wideModeBadgeWidth: CGFloat = 26
    static let wideModeBadgeGap: CGFloat = 8
    static let wideInnerDividerWidth: CGFloat = 9
    static let wideGroupDividerWidth: CGFloat = 15
    static let wideEmptyWidth: CGFloat = 108

    let leftSlots: [NotchSlotItem]
    let rightSlots: [NotchSlotItem]
    let leftWingWidth: CGFloat
    let centerWidth: CGFloat
    let rightWingWidth: CGFloat
    let totalWidth: CGFloat
    let barHeight: CGFloat
    let hasPhysicalNotch: Bool

    /// Exact visible black body width clamped safely to the host screen width.
    func resolvedBodyWidth(forScreenWidth screenWidth: CGFloat) -> CGFloat {
        let maxSafe = max(320, screenWidth - NotchMotion.horizontalCanvasPadding * 2 - 16)
        return min(totalWidth, maxSafe).rounded()
    }

    static func compute(
        snapshot: AggregatedSnapshot,
        disabledBuiltInIDs: Set<String>,
        geometry: NotchScreenGeometry
    ) -> NotchLayoutMetrics {
        let leftSlots = buildLeftSlots(snapshot: snapshot, disabledBuiltInIDs: disabledBuiltInIDs)
        let rightSlots = buildRightSlots(snapshot: snapshot, disabledBuiltInIDs: disabledBuiltInIDs)

        if geometry.hasPhysicalNotch {
            let leftWidth = wingWidth(forSlotCount: leftSlots.count)
            let rightWidth = wingWidth(forSlotCount: rightSlots.count)
            let centerWidth = geometry.notchWidth
            let total = leftWidth + centerWidth + rightWidth

            return NotchLayoutMetrics(
                leftSlots: leftSlots,
                rightSlots: rightSlots,
                leftWingWidth: leftWidth,
                centerWidth: centerWidth,
                rightWingWidth: rightWidth,
                totalWidth: total,
                barHeight: geometry.barHeight,
                hasPhysicalNotch: true
            )
        }

        // External non-notch primary display: centered wide text-enhanced menu bar pill
        if leftSlots.isEmpty && rightSlots.isEmpty {
            return NotchLayoutMetrics(
                leftSlots: [],
                rightSlots: [],
                leftWingWidth: 0,
                centerWidth: 0,
                rightWingWidth: 0,
                totalWidth: wideEmptyWidth,
                barHeight: geometry.barHeight,
                hasPhysicalNotch: false
            )
        }

        let leftGroupWidth = wideGroupWidth(for: leftSlots)
        let rightGroupWidth = wideGroupWidth(for: rightSlots)
        let groupDivider: CGFloat = (!leftSlots.isEmpty && !rightSlots.isEmpty) ? wideGroupDividerWidth : 0
        let total = wideOuterPadding
            + wideModeBadgeWidth + wideModeBadgeGap
            + leftGroupWidth
            + groupDivider
            + rightGroupWidth
            + wideOuterPadding

        return NotchLayoutMetrics(
            leftSlots: leftSlots,
            rightSlots: rightSlots,
            leftWingWidth: leftGroupWidth,
            centerWidth: groupDivider,
            rightWingWidth: rightGroupWidth,
            totalWidth: total,
            barHeight: geometry.barHeight,
            hasPhysicalNotch: false
        )
    }

    private static func wideGroupWidth(for slots: [NotchSlotItem]) -> CGFloat {
        guard !slots.isEmpty else { return 0 }
        let slotsSum = slots.reduce(CGFloat(0)) { $0 + $1.wideSlotWidth }
        let dividers = CGFloat(max(0, slots.count - 1)) * wideInnerDividerWidth
        return slotsSum + dividers
    }

    private static func wingWidth(forSlotCount count: Int) -> CGFloat {
        switch count {
        case 0:
            return emptyWingWidth
        case 1:
            return min(maxWingWidth, outerPadding + slotWidth + innerPadding + 1)
        default:
            let c = min(count, 2)
            let width = outerPadding + CGFloat(c) * slotWidth + CGFloat(c - 1) * dividerBlockWidth + innerPadding
            return min(maxWingWidth, width)
        }
    }

    private static func buildLeftSlots(
        snapshot: AggregatedSnapshot,
        disabledBuiltInIDs: Set<String>
    ) -> [NotchSlotItem] {
        guard !disabledBuiltInIDs.contains("claude") else {
            return []
        }
        guard let claude = snapshot.providers.first(where: { $0.id == "claude" }) else {
            // Initial loading placeholder before first snapshot arrives
            return [
                NotchSlotItem(
                    id: "claude-loading",
                    shortLabel: "CL",
                    wideLabel: "Claude",
                    wideSlotWidth: 128,
                    fullTitle: "Claude · 正在同步",
                    accentColor: Color(hex: "#D97757"),
                    isOnline: false,
                    offlineReason: "同步中",
                    fiveHour: nil,
                    sevenDay: nil
                )
            ]
        }

        if claude.status.isOnline && !claude.subAccounts.isEmpty {
            return claude.subAccounts.prefix(2).enumerated().map { idx, sub in
                let short = sub.compactNotchLabel
                let wide = idx == 0 ? "Claude \(short)" : short
                let width: CGFloat = idx == 0 ? 144 : 110
                return NotchSlotItem(
                    id: "notch-\(sub.id)",
                    shortLabel: short,
                    wideLabel: wide,
                    wideSlotWidth: width,
                    fullTitle: "Claude · \(sub.label)",
                    accentColor: claude.accentColor,
                    isOnline: true,
                    offlineReason: nil,
                    fiveHour: sub.fiveHourWindow,
                    sevenDay: sub.sevenDayWindow
                )
            }
        }

        let offlineMsg: String? = {
            if case .offline(let reason) = claude.status { return reason }
            return nil
        }()

        return [
            NotchSlotItem(
                id: "notch-claude-main",
                shortLabel: claude.shortName,
                wideLabel: "Claude",
                wideSlotWidth: 128,
                fullTitle: "Claude · \(claude.subtitle)",
                accentColor: claude.accentColor,
                isOnline: claude.status.isOnline,
                offlineReason: offlineMsg,
                fiveHour: claude.fiveHourWindow,
                sevenDay: claude.sevenDayWindow
            )
        ]
    }

    private static func buildRightSlots(
        snapshot: AggregatedSnapshot,
        disabledBuiltInIDs: Set<String>
    ) -> [NotchSlotItem] {
        var items: [NotchSlotItem] = []

        if !disabledBuiltInIDs.contains("codex") {
            if let codex = snapshot.providers.first(where: { $0.id == "codex" }) {
                let offlineMsg: String? = {
                    if case .offline(let reason) = codex.status { return reason }
                    return nil
                }()
                items.append(
                    NotchSlotItem(
                        id: "notch-codex",
                        shortLabel: "CX",
                        wideLabel: "Codex",
                        wideSlotWidth: 124,
                        fullTitle: "Codex · \(codex.subtitle)",
                        accentColor: codex.accentColor,
                        isOnline: codex.status.isOnline,
                        offlineReason: offlineMsg,
                        fiveHour: codex.fiveHourWindow,
                        sevenDay: codex.sevenDayWindow
                    )
                )
            } else if snapshot.providers.isEmpty {
                items.append(
                    NotchSlotItem(
                        id: "codex-loading",
                        shortLabel: "CX",
                        wideLabel: "Codex",
                        wideSlotWidth: 124,
                        fullTitle: "Codex · 正在同步",
                        accentColor: Color(hex: "#10A37F"),
                        isOnline: false,
                        offlineReason: "同步中",
                        fiveHour: nil,
                        sevenDay: nil
                    )
                )
            }
        }

        // Antigravity: Gemini 5h/7d only (explicitly excludes 3P subAccounts)
        if !disabledBuiltInIDs.contains("agy") {
            if let agy = snapshot.providers.first(where: { $0.id == "agy" }) {
                let offlineMsg: String? = {
                    if case .offline(let reason) = agy.status { return reason }
                    return nil
                }()
                items.append(
                    NotchSlotItem(
                        id: "notch-agy",
                        shortLabel: "AG",
                        wideLabel: "Antigravity",
                        wideSlotWidth: 148,
                        fullTitle: "Antigravity · Gemini",
                        accentColor: agy.accentColor,
                        isOnline: agy.status.isOnline,
                        offlineReason: offlineMsg,
                        fiveHour: agy.fiveHourWindow,
                        sevenDay: agy.sevenDayWindow
                    )
                )
            } else if snapshot.providers.isEmpty {
                items.append(
                    NotchSlotItem(
                        id: "agy-loading",
                        shortLabel: "AG",
                        wideLabel: "Antigravity",
                        wideSlotWidth: 148,
                        fullTitle: "Antigravity · 正在同步",
                        accentColor: Color(hex: "#4F8BFF"),
                        isOnline: false,
                        offlineReason: "同步中",
                        fiveHour: nil,
                        sevenDay: nil
                    )
                )
            }
        }

        return items
    }
}

struct NotchCompactView: View {
    @ObservedObject var store: QuotaStore
    var isInsideUnifiedShell: Bool = false
    var onExpandTap: (() -> Void)? = nil
    @State private var isHovered = false

    private var metrics: NotchLayoutMetrics {
        NotchLayoutMetrics.compute(
            snapshot: store.snapshot,
            disabledBuiltInIDs: store.disabledBuiltInIDs,
            geometry: store.notchGeometry
        )
    }

    private func barShape(bottomRadius: CGFloat) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: 0,
            style: .continuous
        )
    }

    var body: some View {
        let m = metrics
        let bodyWidth = m.resolvedBodyWidth(forScreenWidth: store.notchScreenWidth)
        let shape = barShape(bottomRadius: m.hasPhysicalNotch ? 10 : 11)

        let core = Group {
            if m.hasPhysicalNotch {
                physicalNotchBody(m)
            } else {
                externalMenuBarBody(m)
            }
        }
        .frame(width: bodyWidth, height: m.barHeight)
        .contentShape(Rectangle())
        .onTapGesture {
            if let onExpandTap {
                onExpandTap()
            } else {
                store.setCompact(false, animated: true)
            }
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button {
                if let onExpandTap {
                    onExpandTap()
                } else {
                    store.setCompact(false, animated: true)
                }
            } label: {
                Label("展开详细卡片", systemImage: "chevron.down.circle")
            }

            Button {
                store.compactDockMode = .floatingPill
            } label: {
                Label("切换为：自由胶囊", systemImage: "rectangle.compress.vertical")
            }

            Button {
                store.toggleDisplayMode()
            } label: {
                Label(
                    store.displayMode == .remaining ? "切换为：已用 %" : "切换为：剩余 %",
                    systemImage: "arrow.left.arrow.right"
                )
            }

            Divider()

            Button {
                store.refreshNow()
            } label: {
                Label("立即刷新额度", systemImage: "arrow.clockwise")
            }
        }

        if isInsideUnifiedShell {
            core
        } else {
            core
                .background(Color.black)
                .overlay(
                    shape
                        .strokeBorder(
                            Color.white.opacity(isHovered ? 0.18 : (m.hasPhysicalNotch ? 0.06 : 0.10)),
                            lineWidth: 0.5
                        )
                )
                .clipShape(shape)
        }
    }

    // MARK: - Case A: Built-in Physical Notch Dual-Wing Layout (32pt)

    private func physicalNotchBody(_ m: NotchLayoutMetrics) -> some View {
        HStack(spacing: 0) {
            // Left wing: Claude Code dual accounts (<= 180pt)
            wingContainer(slots: m.leftSlots, isLeftWing: true, width: m.leftWingWidth, height: m.barHeight)

            // Center bridge: exact physical notch width
            Color.black
                .frame(width: m.centerWidth, height: m.barHeight)

            // Right wing: Codex + Antigravity Gemini (<= 180pt, no 3P)
            wingContainer(slots: m.rightSlots, isLeftWing: false, width: m.rightWingWidth, height: m.barHeight)
        }
    }

    // MARK: - Case B: External Non-Notch Primary Display Wide Menu Bar Layout

    private func externalMenuBarBody(_ m: NotchLayoutMetrics) -> some View {
        Group {
            if m.leftSlots.isEmpty && m.rightSlots.isEmpty {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.snapshot.healthLevel.color)
                        .frame(width: 5.5, height: 5.5)
                    Text("CC Pulse")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.86))
                }
                .help("单击展开 CC Pulse 详细面板")
            } else {
                HStack(spacing: 0) {
                    // Subtle mode pill ("已用" / "余量")
                    Text(store.displayMode == .remaining ? "余量" : "已用")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(isHovered ? 0.72 : 0.54))
                        .frame(width: NotchLayoutMetrics.wideModeBadgeWidth, height: 15)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.white.opacity(0.10))
                        )
                        .padding(.trailing, NotchLayoutMetrics.wideModeBadgeGap)

                    // Left group: Claude dual accounts
                    if !m.leftSlots.isEmpty {
                        wideGroupContainer(slots: m.leftSlots)
                    }

                    // Group divider between Claude and Codex+Antigravity
                    if m.centerWidth > 0 {
                        ZStack {
                            Color.clear
                            Rectangle()
                                .fill(Color.white.opacity(0.22))
                                .frame(width: 1, height: 15)
                        }
                        .frame(width: m.centerWidth, height: m.barHeight)
                    }

                    // Right group: Codex + Antigravity (no 3P)
                    if !m.rightSlots.isEmpty {
                        wideGroupContainer(slots: m.rightSlots)
                    }
                }
                .padding(.horizontal, NotchLayoutMetrics.wideOuterPadding)
            }
        }
    }

    private func wideGroupContainer(slots: [NotchSlotItem]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(slots.enumerated()), id: \.element.id) { idx, slot in
                if idx > 0 {
                    Rectangle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 1, height: 13)
                        .padding(.horizontal, 4)
                }
                wideSlotView(slot)
                    .frame(width: slot.wideSlotWidth)
            }
        }
    }

    private func wideSlotView(_ slot: NotchSlotItem) -> some View {
        let mode = store.displayMode
        let p5 = slot.fiveHour?.displayPercent(for: mode)
        let p7 = slot.sevenDay?.displayPercent(for: mode)
        let u5 = slot.fiveHour?.clampedUsed ?? 0
        let u7 = slot.sevenDay?.clampedUsed ?? 0
        let maxUsed = max(u5, u7)
        let resetShort = slot.primaryShortReset(now: store.nowTick)

        let dotColor: Color = {
            if !slot.isOnline { return Color.white.opacity(0.28) }
            if maxUsed >= 88 { return HealthLevel.critical.color }
            if maxUsed >= 70 { return HealthLevel.caution.color }
            return slot.accentColor
        }()

        return VStack(spacing: 3.5) {
            HStack(alignment: .center, spacing: 3.5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)

                Text(slot.wideLabel)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(isHovered ? 0.94 : 0.84))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)

                Spacer(minLength: 3)

                if slot.isOnline && (p5 != nil || p7 != nil) {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        widePercentText(value: p5, used: u5, isPrimary: true)

                        Text("/")
                            .font(.system(size: 8.5, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.32))

                        widePercentText(value: p7, used: u7, isPrimary: false)

                        if let resetShort {
                            Text(resetShort)
                                .font(.system(size: 8.5, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Color.white.opacity(0.46))
                                .padding(.leading, 2.5)
                        }
                    }
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text(slot.offlineReason ?? "--")
                        .font(.system(size: 9.2, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.42))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            // Bottom dual 2.5pt micro progress bars (5h left, 7d right)
            HStack(spacing: 3.5) {
                NotchMicroBar(
                    fillPercent: slot.isOnline ? (p5 ?? 0) : 0,
                    usedPercent: u5,
                    accentColor: slot.accentColor
                )
                NotchMicroBar(
                    fillPercent: slot.isOnline ? (p7 ?? 0) : 0,
                    usedPercent: u7,
                    accentColor: slot.accentColor.opacity(0.85)
                )
            }
        }
        .help(tooltipText(for: slot))
    }

    @ViewBuilder
    private func widePercentText(value: Double?, used: Double, isPrimary: Bool) -> some View {
        if let value {
            let color = valueColor(used: used, isPrimary: isPrimary)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("\(Int(value.rounded()))")
                    .font(.system(size: isPrimary ? 10.5 : 9.8, weight: isPrimary ? .bold : .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color)
                Text("%")
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .foregroundStyle(color.opacity(0.76))
            }
        } else {
            Text("--")
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.38))
        }
    }

    // MARK: - Physical Notch Wing Helpers

    @ViewBuilder
    private func wingContainer(slots: [NotchSlotItem], isLeftWing: Bool, width: CGFloat, height: CGFloat) -> some View {
        Group {
            if slots.isEmpty {
                HStack(spacing: 0) {
                    Image(systemName: isLeftWing ? "circle.dotted" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(isHovered ? 0.78 : 0.45))
                }
                .frame(width: width, height: height)
                .help("单击展开 CC Pulse 详细面板")
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(slots.enumerated()), id: \.element.id) { idx, slot in
                        if idx > 0 {
                            Rectangle()
                                .fill(Color.white.opacity(0.14))
                                .frame(width: 1, height: 14)
                                .padding(.horizontal, 3)
                        }
                        slotView(slot)
                            .frame(width: NotchLayoutMetrics.slotWidth)
                    }
                }
                .padding(.leading, isLeftWing ? NotchLayoutMetrics.outerPadding : NotchLayoutMetrics.innerPadding)
                .padding(.trailing, isLeftWing ? NotchLayoutMetrics.innerPadding : NotchLayoutMetrics.outerPadding)
                .frame(width: width, height: height, alignment: isLeftWing ? .trailing : .leading)
            }
        }
    }

    private func slotView(_ slot: NotchSlotItem) -> some View {
        let mode = store.displayMode
        let p5 = slot.fiveHour?.displayPercent(for: mode)
        let p7 = slot.sevenDay?.displayPercent(for: mode)
        let u5 = slot.fiveHour?.clampedUsed ?? 0
        let u7 = slot.sevenDay?.clampedUsed ?? 0
        let maxUsed = max(u5, u7)

        let dotColor: Color = {
            if !slot.isOnline { return Color.white.opacity(0.28) }
            if maxUsed >= 88 { return HealthLevel.critical.color }
            if maxUsed >= 70 { return HealthLevel.caution.color }
            return slot.accentColor
        }()

        return VStack(spacing: 3.5) {
            HStack(spacing: 2) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 4.5, height: 4.5)

                Text(slot.shortLabel)
                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(isHovered ? 0.78 : 0.62))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 2)

                if slot.isOnline && (p5 != nil || p7 != nil) {
                    HStack(spacing: 0.5) {
                        Text(p5.map { "\(Int($0.rounded()))" } ?? "--")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(valueColor(used: u5, isPrimary: true))

                        Text("/")
                            .font(.system(size: 8, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.32))

                        Text(p7.map { "\(Int($0.rounded()))" } ?? "--")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(valueColor(used: u7, isPrimary: false))
                    }
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text("--")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.38))
                }
            }

            // Bottom dual 2.5pt micro progress bars (5h left, 7d right)
            HStack(spacing: 3) {
                NotchMicroBar(
                    fillPercent: slot.isOnline ? (p5 ?? 0) : 0,
                    usedPercent: u5,
                    accentColor: slot.accentColor
                )
                NotchMicroBar(
                    fillPercent: slot.isOnline ? (p7 ?? 0) : 0,
                    usedPercent: u7,
                    accentColor: slot.accentColor.opacity(0.85)
                )
            }
        }
        .help(tooltipText(for: slot))
    }

    private func valueColor(used: Double, isPrimary: Bool) -> Color {
        if used >= 88 { return HealthLevel.critical.color }
        if used >= 70 { return HealthLevel.caution.color }
        return Color.white.opacity(isPrimary ? 0.94 : 0.70)
    }

    private func tooltipText(for slot: NotchSlotItem) -> String {
        let modeLabel = store.displayMode.label
        var lines: [String] = [slot.fullTitle]
        if !slot.isOnline {
            lines.append("状态：\(slot.offlineReason ?? "离线")")
        } else {
            if let w5 = slot.fiveHour {
                let val = formatTooltipPercent(w5.displayPercent(for: store.displayMode))
                let reset = w5.formattedReset(now: store.nowTick).map { " · 重置 \($0)" } ?? ""
                lines.append("5h \(modeLabel)：\(val)%\(reset)")
            }
            if let w7 = slot.sevenDay {
                let val = formatTooltipPercent(w7.displayPercent(for: store.displayMode))
                let reset = w7.formattedReset(now: store.nowTick).map { " · 重置 \($0)" } ?? ""
                lines.append("7d \(modeLabel)：\(val)%\(reset)")
            }
        }
        lines.append("单击展开详情 · 右键切换模式")
        return lines.joined(separator: "\n")
    }

    private func formatTooltipPercent(_ value: Double) -> String {
        if value == 0 || value == 100 || abs(value - value.rounded()) < 0.05 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.1f", value)
    }
}

private struct NotchMicroBar: View {
    let fillPercent: Double
    let usedPercent: Double
    let accentColor: Color

    private var barColor: Color {
        if usedPercent >= 88 { return HealthLevel.critical.color }
        if usedPercent >= 70 { return HealthLevel.caution.color }
        return accentColor
    }

    var body: some View {
        GeometryReader { geo in
            let fraction = min(max(fillPercent / 100.0, 0), 1)
            let fillWidth = fraction > 0 ? max(2.5, geo.size.width * fraction) : 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.14))
                if fillWidth > 0 {
                    Capsule()
                        .fill(barColor)
                        .frame(width: fillWidth)
                }
            }
        }
        .frame(height: 2.5)
    }
}

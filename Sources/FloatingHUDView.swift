import SwiftUI

struct FloatingHUDView: View {
    @ObservedObject var store: QuotaStore
    let onHide: () -> Void
    var onImmediateExpand: (() -> Void)? = nil
    var onManualCollapse: (() -> Void)? = nil

    @State private var showSettings = false
    @State private var showExpandedContent = false
    @State private var keepExpandedMounted = false
    @State private var unmountWorkItem: DispatchWorkItem?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if store.isNotchDockedActive {
                notchUnifiedShellView
            } else {
                standardHUDContent
            }
        }
    }

    // MARK: - Unified Top Notch / External Menu Bar Dynamic Shell

    private var notchUnifiedShellView: some View {
        let metrics = NotchLayoutMetrics.compute(
            snapshot: store.snapshot,
            disabledBuiltInIDs: store.disabledBuiltInIDs,
            geometry: store.notchGeometry
        )
        let isExpanded = store.notchVisualExpanded
        let collapsedBodyWidth = metrics.resolvedBodyWidth(forScreenWidth: store.notchScreenWidth)
        let expandedBodyWidth: CGFloat = collapsedBodyWidth < 280 ? 360 : collapsedBodyWidth
        let bodyWidth = isExpanded ? expandedBodyWidth : collapsedBodyWidth

        let collapsedHeight = metrics.barHeight.rounded()
        let rawExpandedHeight: CGFloat = store.measuredNotchExpandedHeight > 100
            ? store.measuredNotchExpandedHeight
            : store.estimatedNotchExpandedHeight(forBodyWidth: expandedBodyWidth)
        let expandedHeight = min(max(rawExpandedHeight, 140), store.notchMaxExpandedHeight).rounded()
        let visibleHeight = isExpanded ? expandedHeight : collapsedHeight

        let topCornerRadius = isExpanded
            ? NotchMotion.expandedTopCornerRadius
            : NotchMotion.collapsedTopCornerRadius
        let bottomCornerRadius = isExpanded
            ? NotchMotion.expandedBottomCornerRadius
            : NotchMotion.collapsedBottomCornerRadius

        // Shape width includes both concave top ears so the vertical side walls stay 100% locked at bodyWidth
        let shapeWidth = bodyWidth + topCornerRadius * 2
        let notchShape = NotchShape(
            topCornerRadius: topCornerRadius,
            bottomCornerRadius: bottomCornerRadius
        )

        return ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                // Pure black Dynamic Island surface
                notchShape
                    .fill(Color.black)

                // Content strictly centered inside bodyWidth (0px horizontal shift during ear morphing)
                ZStack(alignment: .top) {
                    NotchCompactView(
                        store: store,
                        isInsideUnifiedShell: true,
                        onExpandTap: {
                            if let onImmediateExpand {
                                onImmediateExpand()
                            } else {
                                store.setCompact(false, animated: true)
                            }
                        }
                    )
                    .opacity(isExpanded ? 0 : 1)
                    .allowsHitTesting(!isExpanded)
                    .animation(
                        isExpanded
                            ? .easeOut(duration: NotchMotion.compactFadeOutDuration)
                            : .easeIn(duration: NotchMotion.compactFadeInDuration).delay(NotchMotion.compactFadeInDelay),
                        value: isExpanded
                    )

                    if keepExpandedMounted {
                        notchExpandedPanelView(metrics: metrics, bodyWidth: expandedBodyWidth)
                            .frame(width: expandedBodyWidth, height: expandedHeight, alignment: .top)
                            .opacity(showExpandedContent ? 1 : 0)
                            .offset(y: showExpandedContent ? 0 : -8)
                            .scaleEffect(showExpandedContent ? 1.0 : 0.985, anchor: .top)
                            .allowsHitTesting(isExpanded)
                    }
                }
                .frame(width: bodyWidth, height: visibleHeight, alignment: .top)

                // Subtle rim highlight along sides and bottom (transparent at top ears so it blends into screen edge)
                notchShape
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.clear,
                                Color.white.opacity(isExpanded ? 0.08 : 0.05),
                                Color.white.opacity(isExpanded ? 0.16 : 0.11)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.2
                    )
            }
            .frame(width: shapeWidth, height: visibleHeight, alignment: .top)
            .clipShape(notchShape)
            .shadow(
                color: Color.black.opacity(isExpanded ? 0.45 : 0.0),
                radius: isExpanded ? 10 : 0,
                x: 0,
                y: isExpanded ? 4 : 0
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.clear)
        .preferredColorScheme(.dark)
        .onAppear {
            keepExpandedMounted = store.notchVisualExpanded
            showExpandedContent = store.notchVisualExpanded
        }
        .onChange(of: store.notchVisualExpanded) { _, expanded in
            unmountWorkItem?.cancel()
            unmountWorkItem = nil

            if expanded {
                keepExpandedMounted = true
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86).delay(0.04)) {
                    showExpandedContent = true
                }
            } else {
                // Fade out expanded content quickly so no half-clipped text appears while shell closes
                withAnimation(.easeOut(duration: NotchMotion.contentFadeOutDuration)) {
                    showExpandedContent = false
                }
                let work = DispatchWorkItem {
                    if !store.notchVisualExpanded {
                        keepExpandedMounted = false
                        showSettings = false
                        if store.showSourceManager {
                            store.showSourceManager = false
                        }
                    }
                }
                unmountWorkItem = work
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + NotchMotion.collapseWindowShrinkDelay,
                    execute: work
                )
            }
        }
    }

    private func notchExpandedPanelView(metrics: NotchLayoutMetrics, bodyWidth: CGFloat) -> some View {
        let isWide = bodyWidth >= NotchMotion.wideLayoutWidthThreshold
        let hasPhysicalNotch = metrics.hasPhysicalNotch
        let topStripHeight: CGFloat = hasPhysicalNotch
            ? max(32, metrics.barHeight)
            : max(34, metrics.barHeight)
        let compactRightWingToolbar = hasPhysicalNotch && metrics.rightWingWidth < 142

        return VStack(spacing: 0) {
            notchExpandedTopStrip(
                metrics: metrics,
                height: topStripHeight,
                isWide: isWide,
                deferToolbarBelowNotch: compactRightWingToolbar
            )

            Rectangle()
                .fill(Color.white.opacity(0.09))
                .frame(height: 0.5)

            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    if store.showSourceManager {
                        SourceManagerView(store: store, fixedWidth: nil)
                    } else {
                        VStack(spacing: isWide ? 9 : 8.5) {
                            // On physical notch or narrow screens (< 560pt), show compact 1-line overview strip below the top bar
                            if !isWide || hasPhysicalNotch {
                                notchCompactOverviewBar(
                                    includeToolbar: compactRightWingToolbar,
                                    hasPhysicalNotch: hasPhysicalNotch
                                )
                            }

                            if showSettings {
                                notchSettingsDrawer(isWide: isWide)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }

                            notchProviderGridSection(bodyWidth: bodyWidth, isWide: isWide)
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, isWide && !hasPhysicalNotch ? 10 : 8.5)
                        .padding(.bottom, 12)
                    }
                }
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear {
                                store.reportNotchExpandedHeight(topStripHeight + 0.5 + geo.size.height)
                            }
                            .onChange(of: geo.size.height) { _, newHeight in
                                store.reportNotchExpandedHeight(topStripHeight + 0.5 + newHeight)
                            }
                    }
                )
            }
        }
        .frame(width: bodyWidth, alignment: .top)
    }

    private func notchExpandedTopStrip(
        metrics: NotchLayoutMetrics,
        height: CGFloat,
        isWide: Bool,
        deferToolbarBelowNotch: Bool
    ) -> some View {
        let hasPhysicalNotch = metrics.hasPhysicalNotch
        let snap = store.snapshot
        let overallDisplay = snap.overallDisplayPercent(for: store.displayMode)
        let health = snap.healthLevel

        return Group {
            if hasPhysicalNotch {
                // Physical MacBook notch: strictly align left wing / camera cutout / right wing
                HStack(spacing: 0) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(health.color)
                            .frame(width: 6.5, height: 6.5)
                            .shadow(color: health.color.opacity(0.65), radius: 3)

                        Text("CC Pulse")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        Text(store.relativeUpdatedString())
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.42))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.leading, 10)
                    .frame(width: metrics.leftWingWidth, height: height, alignment: .leading)

                    Color.clear
                        .frame(width: metrics.centerWidth, height: height)

                    HStack(spacing: 2.5) {
                        if deferToolbarBelowNotch {
                            notchCollapseButton(hasPhysicalNotch: true, compact: true)
                        } else {
                            notchToolbarButtons(hasPhysicalNotch: true, compact: true)
                        }
                    }
                    .padding(.trailing, 8)
                    .frame(width: metrics.rightWingWidth, height: height, alignment: .trailing)
                }
            } else {
                // External non-notch display: brand + inline summary metrics (when wide) + toolbar in one sleek row
                HStack(spacing: 7) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(health.color)
                            .frame(width: 7, height: 7)
                            .shadow(color: health.color.opacity(0.65), radius: 3)

                        Text("CC Pulse")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if isWide {
                        // Inline composite summary pill
                        HStack(spacing: 3) {
                            Text(store.displayMode.overallTitle)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(health.color.opacity(0.90))
                            Text("\(Int(overallDisplay.rounded()))%")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(health.color)
                        }
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(health.color.opacity(0.15))
                        )
                        .fixedSize(horizontal: true, vertical: false)

                        // 5h average
                        if let avg5hUsed = snap.shortWindowAverageUsed {
                            let val5h = store.displayMode == .remaining ? max(0, 100 - avg5hUsed) : avg5hUsed
                            HStack(spacing: 2.5) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 8.5))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                Text("5h均值 \(Int(val5h.rounded()))%")
                                    .font(.system(size: 9.8, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.white.opacity(0.76))
                            }
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        }

                        // Tightest quota bottleneck
                        if let tight = snap.tightestBottleneck {
                            let tightVal = tight.window.displayPercent(for: store.displayMode)
                            let isHot = tight.window.clampedUsed >= 70
                            HStack(spacing: 2.5) {
                                Text("·")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.28))
                                Image(systemName: "flame.fill")
                                    .font(.system(size: 8.5))
                                    .foregroundStyle(isHot ? HealthLevel.caution.color : Color.white.opacity(0.45))
                                Text("最紧 \(tight.provider.name) \(tight.window.label) \(Int(tightVal.rounded()))%")
                                    .font(.system(size: 9.8, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(isHot ? HealthLevel.caution.color : Color.white.opacity(0.68))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                    } else {
                        Text(store.relativeUpdatedString())
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.45))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 3.5) {
                        notchToolbarButtons(hasPhysicalNotch: false, compact: false)
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                if let onManualCollapse {
                    onManualCollapse()
                } else {
                    store.setCompact(true, animated: true)
                }
            } label: {
                Label(
                    hasPhysicalNotch ? "收起到刘海" : "收起到顶部状态栏",
                    systemImage: "chevron.up.circle"
                )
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
    }

    @ViewBuilder
    private func notchToolbarButtons(hasPhysicalNotch: Bool, compact: Bool) -> some View {
        Button {
            store.toggleDisplayMode()
        } label: {
            Text(store.displayMode == .remaining ? "看剩余" : "看已用")
                .font(.system(size: compact ? 9 : 9.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, compact ? 5.5 : 6.5)
                .padding(.vertical, compact ? 2.5 : 3)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.13))
                )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("点击在「剩余百分比」与「已用百分比」之间切换")

        HUDIconButton(
            symbol: "arrow.clockwise",
            helpText: "立即刷新所有 AI 额度",
            isSpinning: store.isRefreshing
        ) {
            store.refreshNow()
        }

        HUDIconButton(
            symbol: "square.grid.2x2",
            helpText: "管理数据源（增删显示项）",
            isActive: store.showSourceManager
        ) {
            showSettings = false
            store.reloadDiscoveredSources()
            withAnimation(NotchMotion.heightAdjustSpring) {
                store.showSourceManager.toggle()
            }
        }

        HUDIconButton(
            symbol: "slider.horizontal.3",
            helpText: "快捷设置",
            isActive: showSettings && !store.showSourceManager
        ) {
            if store.showSourceManager {
                store.showSourceManager = false
            }
            withAnimation(NotchMotion.heightAdjustSpring) {
                showSettings.toggle()
            }
        }

        notchCollapseButton(hasPhysicalNotch: hasPhysicalNotch, compact: compact)
    }

    private func notchCollapseButton(hasPhysicalNotch: Bool, compact: Bool) -> some View {
        HUDIconButton(
            symbol: "chevron.up",
            helpText: hasPhysicalNotch ? "收起到刘海" : "收起到顶部状态栏"
        ) {
            if let onManualCollapse {
                onManualCollapse()
            } else {
                store.setCompact(true, animated: true)
            }
        }
    }

    private func notchCompactOverviewBar(includeToolbar: Bool, hasPhysicalNotch: Bool) -> some View {
        let snap = store.snapshot
        let displayPct = snap.overallDisplayPercent(for: store.displayMode)
        let health = snap.healthLevel
        let onlineCount = snap.onlineProviders.count
        let totalCount = max(snap.providers.count, store.totalActiveSourceCount)

        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Circle()
                    .fill(health.color)
                    .frame(width: 5.5, height: 5.5)
                Text("\(store.displayMode.overallTitle) \(Int(displayPct.rounded()))%")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(health.color)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(health.color.opacity(0.14)))
            .fixedSize(horizontal: true, vertical: false)

            if let avg5hUsed = snap.shortWindowAverageUsed {
                let val5h = store.displayMode == .remaining ? max(0, 100 - avg5hUsed) : avg5hUsed
                HStack(spacing: 3) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.secondary)
                    Text("5h均值 \(Int(val5h.rounded()))%")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.80))
                }
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }

            if let tight = snap.tightestBottleneck {
                let tightVal = tight.window.displayPercent(for: store.displayMode)
                let isHot = tight.window.clampedUsed >= 70
                HStack(spacing: 3) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(isHot ? HealthLevel.caution.color : .secondary)
                    Text("最紧 \(tight.provider.shortName) \(tight.window.label) \(Int(tightVal.rounded()))%")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isHot ? HealthLevel.caution.color : Color.white.opacity(0.72))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if includeToolbar {
                HStack(spacing: 3) {
                    notchToolbarButtons(hasPhysicalNotch: hasPhysicalNotch, compact: true)
                }
            } else {
                Text("\(onlineCount)/\(totalCount) 在线")
                    .font(.system(size: 9.8, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.48))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
        )
    }

    @ViewBuilder
    private func notchProviderGridSection(bodyWidth: CGFloat, isWide: Bool) -> some View {
        let providers = store.snapshot.providers

        if store.totalActiveSourceCount == 0 {
            emptySourcesPlaceholder
        } else if providers.isEmpty {
            loadingPlaceholder
        } else {
            let maxColumns: Int = {
                if isWide {
                    // 3 columns for 3 or 5+ cards; 2 columns for 2 or 4 cards; 1 column for 1 card
                    if providers.count == 1 { return 1 }
                    if providers.count == 2 || providers.count == 4 { return 2 }
                    return 3
                } else {
                    // Narrow / built-in notch display (< 560pt): 2 columns when >= 390pt, else 1 column
                    if bodyWidth >= 390 && providers.count >= 2 { return 2 }
                    return 1
                }
            }()

            let rows = chunkedProviders(providers, columns: maxColumns)

            VStack(spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    if row.count == 1, let single = row.first {
                        // Single card in a row uses full width with crisp side-by-side 5h/7d layout
                        providerCard(single)
                    } else {
                        VStack(spacing: 7) {
                            HStack(alignment: .top, spacing: 8) {
                                ForEach(row) { provider in
                                    compactGridProviderCard(provider)
                                }
                            }

                            // If any provider in this multi-column row has expanded sub-accounts,
                            // show a sleek full-width node detail tray right below the row (keeping cards aligned)
                            ForEach(row.filter { !$0.subAccounts.isEmpty && store.expandedProviderIDs.contains($0.id) }) { expandedProvider in
                                expandedSubAccountTray(expandedProvider, isWide: isWide)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                    }
                }
            }
        }
    }

    private func chunkedProviders(_ items: [AIProviderQuota], columns: Int) -> [[AIProviderQuota]] {
        let step = max(1, columns)
        var result: [[AIProviderQuota]] = []
        var idx = 0
        while idx < items.count {
            let end = min(idx + step, items.count)
            result.append(Array(items[idx..<end]))
            idx = end
        }
        return result
    }

    private func compactGridProviderCard(_ provider: AIProviderQuota) -> some View {
        let hasSub = !provider.subAccounts.isEmpty
        let isExpanded = store.expandedProviderIDs.contains(provider.id)

        let cardContent = VStack(alignment: .leading, spacing: 8) {
            // Card Header
            HStack(spacing: 6) {
                ProviderIconBadge(
                    symbolName: provider.symbolName,
                    accentColor: provider.status.isOnline ? provider.accentColor : .gray,
                    size: 22
                )

                VStack(alignment: .leading, spacing: 0.5) {
                    HStack(spacing: 4) {
                        Text(provider.name)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        if let badge = provider.badgeText, provider.status.isOnline, !hasSub {
                            Text(badge)
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(provider.accentColor)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(provider.accentColor.opacity(0.15)))
                                .lineLimit(1)
                        }
                    }

                    Text(provider.subtitle)
                        .font(.system(size: 9.2, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.46))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 2)

                if case .offline(let reason) = provider.status {
                    Text(reason)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.56))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                        .lineLimit(1)
                } else if hasSub {
                    HStack(spacing: 2.5) {
                        Text("\(provider.subAccounts.count)节点")
                            .font(.system(size: 8.8, weight: .semibold))
                            .foregroundStyle(isExpanded ? provider.accentColor : Color.white.opacity(0.66))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(isExpanded ? provider.accentColor : Color.white.opacity(0.55))
                    }
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule()
                            .fill(isExpanded ? provider.accentColor.opacity(0.18) : Color.white.opacity(0.08))
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }
            }

            // Quota Windows (stacked vertically for generous full-card bar width & crisp countdowns)
            if provider.status.isOnline {
                if !provider.windows.isEmpty {
                    VStack(spacing: 7) {
                        ForEach(provider.windows) { w in
                            compactGridWindowRow(w, accent: provider.accentColor)
                        }
                    }
                }
            } else {
                Text("等待数据源恢复连接")
                    .font(.system(size: 9.8))
                    .foregroundStyle(Color.white.opacity(0.38))
                    .padding(.vertical, 6)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isExpanded ? provider.accentColor.opacity(0.08) : Color.white.opacity(0.065))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isExpanded ? provider.accentColor.opacity(0.36) : Color.white.opacity(0.10),
                    lineWidth: isExpanded ? 0.9 : 0.65
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

        return Group {
            if hasSub {
                Button {
                    store.toggleProviderExpansion(provider.id)
                } label: {
                    cardContent
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            } else {
                cardContent
            }
        }
        .help(hasSub ? "点击展开/收起 \(provider.name) 子节点明细" : "\(provider.name) · \(provider.subtitle)")
        .contextMenu {
            providerContextMenuItems(provider)
        }
    }

    private func compactGridWindowRow(_ w: QuotaWindow, accent: Color) -> some View {
        let pct = w.displayPercent(for: store.displayMode)
        let resetStr = w.formattedReset(now: store.nowTick)
        let pctColor: Color = w.clampedUsed >= 85
            ? HealthLevel.critical.color
            : (w.clampedUsed >= 70 ? HealthLevel.caution.color : .white)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(w.label)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .fixedSize(horizontal: true, vertical: false)

                if let resetStr {
                    Text("· \(resetStr)")
                        .font(.system(size: 9.2, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.42))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 2)

                Text("\(formatPercent(pct))%")
                    .font(.system(size: 11.8, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(pctColor)
                    .fixedSize(horizontal: true, vertical: false)
            }

            SlimQuotaBar(
                fillPercent: pct,
                usedPercent: w.clampedUsed,
                accentColor: accent,
                height: 5
            )
        }
    }

    private func expandedSubAccountTray(_ provider: AIProviderQuota, isWide: Bool) -> some View {
        let cols = (isWide && provider.subAccounts.count >= 2) ? 2 : 1
        let subRows = chunkedSubAccounts(provider.subAccounts, columns: cols)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle()
                    .fill(provider.accentColor)
                    .frame(width: 5.5, height: 5.5)
                Text("\(provider.name) 节点明细")
                    .font(.system(size: 10.2, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.84))
                Spacer()
                Button {
                    store.toggleProviderExpansion(provider.id)
                } label: {
                    HStack(spacing: 2.5) {
                        Text("收起")
                            .font(.system(size: 9.2, weight: .medium))
                        Image(systemName: "chevron.up")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.white.opacity(0.55))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }

            VStack(spacing: 6) {
                ForEach(Array(subRows.enumerated()), id: \.offset) { _, pair in
                    HStack(spacing: 8) {
                        ForEach(pair) { sub in
                            subAccountGridTile(sub, accent: provider.accentColor)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8.5)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(provider.accentColor.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(provider.accentColor.opacity(0.24), lineWidth: 0.7)
        )
    }

    private func chunkedSubAccounts(_ items: [SubAccountQuota], columns: Int) -> [[SubAccountQuota]] {
        let step = max(1, columns)
        var result: [[SubAccountQuota]] = []
        var idx = 0
        while idx < items.count {
            let end = min(idx + step, items.count)
            result.append(Array(items[idx..<end]))
            idx = end
        }
        return result
    }

    private func subAccountGridTile(_ sub: SubAccountQuota, accent: Color) -> some View {
        HStack(spacing: 8) {
            Text(sub.label)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.82))
                .lineLimit(1)
                .frame(minWidth: 46, alignment: .leading)

            ForEach(sub.windows) { w in
                let pct = w.displayPercent(for: store.displayMode)
                HStack(spacing: 4) {
                    Text(w.label)
                        .font(.system(size: 9.2, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.46))
                        .fixedSize(horizontal: true, vertical: false)
                    SlimQuotaBar(fillPercent: pct, usedPercent: w.clampedUsed, accentColor: accent, height: 4)
                    Text("\(Int(pct.rounded()))%")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(w.clampedUsed >= 85 ? HealthLevel.critical.color : .white)
                        .frame(width: 28, alignment: .trailing)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
    }

    @ViewBuilder
    private func notchSettingsDrawer(isWide: Bool) -> some View {
        if isWide {
            // Compact 2-column settings layout for wide displays (>= 560pt)
            InnerGlassCard(cornerRadius: 12, padding: 10) {
                VStack(spacing: 8) {
                    HStack(spacing: 14) {
                        HStack {
                            Text("折叠态样式")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            HStack(spacing: 4) {
                                ForEach(CompactDockMode.allCases, id: \.self) { mode in
                                    let selected = store.compactDockMode == mode
                                    Button {
                                        store.compactDockMode = mode
                                    } label: {
                                        Text(mode.label)
                                            .font(.system(size: 9.8, weight: selected ? .semibold : .medium))
                                            .foregroundStyle(selected ? .white : .secondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2.5)
                                            .background(
                                                Capsule().fill(selected ? Color.accentColor : Color.white.opacity(0.08))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .focusEffectDisabled()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)

                        HStack {
                            Text("自动刷新")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            HStack(spacing: 3.5) {
                                ForEach([30, 60, 180, 300], id: \.self) { sec in
                                    let label = sec < 60 ? "\(sec)秒" : "\(sec / 60)分"
                                    let selected = store.refreshIntervalSeconds == sec
                                    Button {
                                        store.refreshIntervalSeconds = sec
                                    } label: {
                                        Text(label)
                                            .font(.system(size: 9.8, weight: selected ? .semibold : .medium))
                                            .foregroundStyle(selected ? .white : .secondary)
                                            .padding(.horizontal, 6.5)
                                            .padding(.vertical, 2.5)
                                            .background(
                                                Capsule().fill(selected ? Color.accentColor : Color.white.opacity(0.08))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .focusEffectDisabled()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }

                    HStack(spacing: 14) {
                        HStack {
                            Text("开机自启动")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Toggle("", isOn: $store.launchAtLogin)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                        }
                        .frame(maxWidth: .infinity)

                        HStack(spacing: 6) {
                            Text("胶囊透明度")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Slider(value: $store.windowOpacity, in: 0.72...1.0, step: 0.02)
                                .controlSize(.mini)
                            Text("\(Int(store.windowOpacity * 100))%")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 30, alignment: .trailing)
                        }
                        .frame(maxWidth: .infinity)
                    }

                    HStack(spacing: 8) {
                        Button {
                            showSettings = false
                            store.reloadDiscoveredSources()
                            withAnimation(NotchMotion.heightAdjustSpring) {
                                store.showSourceManager = true
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 9.8))
                                Text("管理数据源")
                                    .font(.system(size: 10.2, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()

                        if store.isCCSwitchInstalled {
                            Button {
                                store.openCCSwitch()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.forward.app")
                                        .font(.system(size: 9.8))
                                    Text("打开 CC Switch")
                                        .font(.system(size: 10.2, weight: .medium))
                                }
                                .foregroundStyle(.white.opacity(0.9))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.09)))
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }

                        Spacer()

                        Button {
                            store.resetPositions()
                        } label: {
                            Text("重置位置")
                                .font(.system(size: 9.8, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(Capsule().fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }
            }
        } else {
            settingsDrawer
        }
    }

    @ViewBuilder
    private func providerContextMenuItems(_ provider: AIProviderQuota) -> some View {
        Button {
            store.hideOrRemoveProvider(id: provider.id)
        } label: {
            Label("隐藏「\(provider.name)」", systemImage: "eye.slash")
        }

        if store.isCustomSource(provider.id) {
            Button(role: .destructive) {
                store.deleteCustomSource(provider.id)
            } label: {
                Label("删除自定义数据源", systemImage: "trash")
            }
        }

        Divider()

        Button {
            showSettings = false
            store.reloadDiscoveredSources()
            store.showSourceManager = true
        } label: {
            Label("管理全部数据源…", systemImage: "square.grid.2x2")
        }
    }

    private var standardHUDContent: some View {
        Group {
            if store.isCompact {
                compactPillView
            } else if store.showSourceManager {
                SourceManagerView(store: store)
            } else {
                expandedDashboardView
            }
        }
        .background(
            VisualEffectSurface(
                material: .hudWindow,
                blendingMode: .behindWindow,
                cornerRadius: store.isCompact ? 22 : 20
            )
        )
        .overlay(
            SpecularGlassBorder(cornerRadius: store.isCompact ? 22 : 20)
        )
        .clipShape(RoundedRectangle(cornerRadius: store.isCompact ? 22 : 20, style: .continuous))
    }

    // MARK: - Compact Pill Mode

    private var compactPillView: some View {
        let overallDisplay = store.snapshot.overallDisplayPercent(for: store.displayMode)
        let overallUsed = store.snapshot.overallUsedPercent

        return HStack(spacing: 9) {
            // Overall ring + percentage
            Button {
                store.toggleDisplayMode()
            } label: {
                HStack(spacing: 6) {
                    MiniRingGauge(displayPercent: overallDisplay, usedPercent: overallUsed, size: 22)
                    VStack(alignment: .leading, spacing: -1) {
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text("\(Int(overallDisplay.rounded()))")
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text("%")
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        Text(store.displayMode == .remaining ? "综合余量" : "综合已用")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("点击切换显示「剩余 %」或「已用 %」")

            Rectangle()
                .fill(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                .frame(width: 1, height: 20)

            // Dynamic mini AI readouts
            let visibleProviders = Array(store.snapshot.providers.prefix(6))
            if !visibleProviders.isEmpty {
                HStack(spacing: 7) {
                    ForEach(visibleProviders) { provider in
                        compactProviderChip(provider)
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                Text("暂无启用源")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }

            // Expand button
            HUDIconButton(symbol: "chevron.down", helpText: "展开详细面板") {
                store.toggleCompact()
            }
        }
        .padding(.horizontal, 12)
        .frame(width: max(220, CGFloat(140 + min(store.snapshot.providers.count, 6) * 39)), height: 46)
        .contextMenu {
            Button {
                store.toggleCompact()
            } label: {
                Label("展开详细卡片", systemImage: "chevron.down.circle")
            }
            Button {
                store.compactDockMode = .notch
            } label: {
                Label(
                    store.notchGeometry.hasPhysicalNotch ? "切换为：吸附刘海" : "切换为：主屏顶栏",
                    systemImage: "menubar.rectangle"
                )
            }
            Button {
                store.isPositionLocked.toggle()
            } label: {
                Label(store.isPositionLocked ? "解锁拖动位置" : "锁定当前位置", systemImage: store.isPositionLocked ? "lock.open" : "lock")
            }
            Button {
                store.toggleDisplayMode()
            } label: {
                Label(store.displayMode == .remaining ? "切换为：已用 %" : "切换为：剩余 %", systemImage: "arrow.left.arrow.right")
            }
            Divider()
            Button {
                store.resetPositions()
            } label: {
                Label("重置胶囊与展开位置", systemImage: "arrow.counterclockwise")
            }
        }
    }

    private func compactProviderChip(_ provider: AIProviderQuota) -> some View {
        let pct = provider.primaryDisplayPercent(for: store.displayMode)
        let used = provider.effectiveUsedPercent ?? 0
        let dotColor: Color = {
            if !provider.status.isOnline { return .gray.opacity(0.5) }
            if used >= 88 { return HealthLevel.critical.color }
            if used >= 70 { return HealthLevel.caution.color }
            return provider.accentColor
        }()

        return VStack(spacing: 1.5) {
            HStack(spacing: 3) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)
                Text(provider.shortName)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            if let pct {
                Text("\(Int(pct.rounded()))%")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(used >= 86 ? HealthLevel.critical.color : .primary)
            } else {
                Text("--")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(minWidth: 32)
        .help("\(provider.name) (\(provider.subtitle))")
    }

    // MARK: - Expanded Dashboard Mode

    private var expandedDashboardView: some View {
        VStack(spacing: 10) {
            headerBar
            heroOverviewCard

            if showSettings {
                settingsDrawer
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Provider cards stack
            VStack(spacing: 7.5) {
                if store.totalActiveSourceCount == 0 {
                    emptySourcesPlaceholder
                } else if store.snapshot.providers.isEmpty {
                    loadingPlaceholder
                } else {
                    ForEach(store.snapshot.providers) { provider in
                        providerCard(provider)
                    }
                }
            }
        }
        .padding(13)
        .frame(width: 360)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 4) {
            // Brand + status dot
            HStack(spacing: 5) {
                Circle()
                    .fill(store.snapshot.healthLevel.color)
                    .frame(width: 7.5, height: 7.5)
                    .shadow(color: store.snapshot.healthLevel.color.opacity(0.6), radius: 3)

                Text("CC Pulse")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Text(store.relativeUpdatedString())
                    .font(.system(size: 9.8, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Spacer(minLength: 4)

            // Remaining / Used pill toggle
            Button {
                store.toggleDisplayMode()
            } label: {
                Text(store.displayMode == .remaining ? "看剩余" : "看已用")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule()
                            .fill(scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07))
                    )
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("点击在「剩余百分比」与「已用百分比」之间切换")

            HUDIconButton(
                symbol: store.alwaysOnTop ? "pin.fill" : "pin",
                helpText: store.alwaysOnTop ? "取消置顶" : "窗口置顶",
                isActive: store.alwaysOnTop
            ) {
                store.alwaysOnTop.toggle()
            }

            HUDIconButton(
                symbol: "arrow.clockwise",
                helpText: "立即刷新所有 AI 额度",
                isSpinning: store.isRefreshing
            ) {
                store.refreshNow()
            }

            HUDIconButton(
                symbol: "square.grid.2x2",
                helpText: "管理数据源（增删显示项）"
            ) {
                showSettings = false
                store.reloadDiscoveredSources()
                withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                    store.showSourceManager = true
                }
            }

            HUDIconButton(
                symbol: "slider.horizontal.3",
                helpText: "快捷设置",
                isActive: showSettings
            ) {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                    showSettings.toggle()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    store.onLayoutChanged?()
                }
            }

            HUDIconButton(
                symbol: "chevron.up",
                helpText: store.compactDockMode == .notch
                    ? (store.notchGeometry.hasPhysicalNotch ? "折叠到刘海（双翼极简态）" : "折叠到主屏顶部菜单栏")
                    : "折叠为极简悬浮胶囊"
            ) {
                showSettings = false
                store.toggleCompact()
            }

            HUDIconButton(
                symbol: "xmark",
                helpText: "隐藏到顶部状态栏"
            ) {
                onHide()
            }
        }
    }

    // MARK: - Hero Overview Card

    private var heroOverviewCard: some View {
        let snap = store.snapshot
        let displayPct = snap.overallDisplayPercent(for: store.displayMode)
        let usedPct = snap.overallUsedPercent
        let health = snap.healthLevel
        let onlineCount = snap.onlineProviders.count
        let totalCount = max(snap.providers.count, store.totalActiveSourceCount)

        return InnerGlassCard(cornerRadius: 14, padding: 12) {
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    CircularQuotaGauge(
                        displayPercent: displayPct,
                        usedPercent: usedPct,
                        subtitle: store.displayMode.overallTitle,
                        size: 72,
                        lineWidth: 7
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(health.color)
                                    .frame(width: 6, height: 6)
                                Text(health.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(health.color)
                            }
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule().fill(health.color.opacity(0.14))
                            )

                            Spacer()

                            Text("\(onlineCount)/\(totalCount) 在线")
                                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                        }

                        // Short-term 5h burst headroom
                        if let avg5hUsed = snap.shortWindowAverageUsed {
                            let val5h = store.displayMode == .remaining ? max(0, 100 - avg5hUsed) : avg5hUsed
                            HStack(spacing: 5) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                                Text(store.displayMode == .remaining ? "5h 均值可用" : "5h 均值已用")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%.1f%%", val5h))
                                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.primary)
                            }
                        }

                        // Tightest bottleneck
                        if let tight = snap.tightestBottleneck {
                            let tightVal = tight.window.displayPercent(for: store.displayMode)
                            HStack(spacing: 5) {
                                Image(systemName: "flame.fill")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(tight.window.clampedUsed >= 70 ? HealthLevel.caution.color : .secondary)
                                Text("最紧配额")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(tight.provider.name) \(tight.window.label) · \(Int(tightVal.rounded()))%")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(tight.window.clampedUsed >= 70 ? HealthLevel.caution.color : .primary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                // Comparative multi-provider horizontal segment strip
                if !snap.providers.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(snap.providers) { p in
                            let pct = p.primaryDisplayPercent(for: store.displayMode) ?? 0
                            let used = p.effectiveUsedPercent ?? 0
                            VStack(spacing: 3) {
                                SlimQuotaBar(
                                    fillPercent: p.status.isOnline ? pct : 0,
                                    usedPercent: used,
                                    accentColor: p.accentColor,
                                    height: 4
                                )
                                HStack(spacing: 2) {
                                    Text(p.shortName)
                                        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.secondary)
                                    if p.status.isOnline, let pVal = p.primaryDisplayPercent(for: store.displayMode) {
                                        Text("\(Int(pVal.rounded()))%")
                                            .font(.system(size: 8.5, weight: .medium, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Settings Drawer

    private var settingsDrawer: some View {
        InnerGlassCard(cornerRadius: 12, padding: 10) {
            VStack(spacing: 9) {
                HStack {
                    Text("开机自启动")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle("", isOn: $store.launchAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }

                HStack {
                    Text("折叠态样式")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(CompactDockMode.allCases, id: \.self) { mode in
                            let selected = store.compactDockMode == mode
                            Button {
                                store.compactDockMode = mode
                            } label: {
                                Text(mode.label)
                                    .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .white : .secondary)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.07))
                                    )
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        HStack(spacing: 4) {
                            Image(systemName: store.isPositionLocked ? "lock.fill" : "lock.open")
                                .font(.system(size: 10))
                                .foregroundStyle(store.isPositionLocked ? Color.accentColor : .secondary)
                            Text("锁定窗口位置")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("重置") {
                            store.resetPositions()
                        }
                        .font(.system(size: 9.8, weight: .medium))
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .help("重置极简胶囊与展开卡片的默认位置")

                        Toggle("", isOn: $store.isPositionLocked)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                    Text(store.isPositionLocked
                         ? "已固定：胶囊与展开态各自按设定坐标显示"
                         : "可分别拖动胶囊与展开态到目标位置，确认后开启锁定")
                        .font(.system(size: 9.4))
                        .foregroundStyle(.tertiary)
                }

                HStack {
                    Text("自动刷新")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach([30, 60, 180, 300], id: \.self) { sec in
                            let label = sec < 60 ? "\(sec)秒" : "\(sec / 60)分"
                            let selected = store.refreshIntervalSeconds == sec
                            Button {
                                store.refreshIntervalSeconds = sec
                            } label: {
                                Text(label)
                                    .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .white : .secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.07))
                                    )
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }

                HStack(spacing: 8) {
                    Text("窗口透明度")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Slider(value: $store.windowOpacity, in: 0.72...1.0, step: 0.02)
                        .controlSize(.mini)
                    Text("\(Int(store.windowOpacity * 100))%")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }

                HStack(spacing: 8) {
                    Button {
                        showSettings = false
                        store.reloadDiscoveredSources()
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                            store.showSourceManager = true
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 10))
                            Text("管理数据源")
                                .font(.system(size: 10.8, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.accentColor)
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()

                    if store.isCCSwitchInstalled {
                        Button {
                            store.openCCSwitch()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.forward.app")
                                    .font(.system(size: 10))
                                Text("打开 CC Switch")
                                    .font(.system(size: 10.8, weight: .medium))
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                            )
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }

                    Spacer()
                }
            }
        }
    }

    // MARK: - Individual AI Provider Card

    private func providerCard(_ provider: AIProviderQuota) -> some View {
        let hasSub = !provider.subAccounts.isEmpty
        let isExpanded = store.expandedProviderIDs.contains(provider.id)

        return InnerGlassCard(cornerRadius: 12.5, padding: 10) {
            VStack(spacing: 8) {
                // Header row
                HStack(spacing: 9) {
                    ProviderIconBadge(
                        symbolName: provider.symbolName,
                        accentColor: provider.status.isOnline ? provider.accentColor : .gray,
                        size: 26
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(provider.name)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)

                            if let badge = provider.badgeText, provider.status.isOnline {
                                Text(badge)
                                    .font(.system(size: 9.2, weight: .medium))
                                    .foregroundStyle(provider.accentColor)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule().fill(provider.accentColor.opacity(0.14))
                                    )
                            }
                        }

                        Text(provider.subtitle)
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if case .offline(let reason) = provider.status {
                        Text(reason)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule().fill(Color.primary.opacity(0.07))
                            )
                    } else if provider.windows.count == 1, let w = provider.windows.first {
                        let pct = w.displayPercent(for: store.displayMode)
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text(formatPercent(pct))
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(w.clampedUsed >= 85 ? HealthLevel.critical.color : .primary)
                            Text("%")
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                    } else if hasSub {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if hasSub {
                        store.toggleProviderExpansion(provider.id)
                    }
                }

                // Quota bars
                if provider.status.isOnline {
                    if provider.windows.count >= 2 {
                        HStack(spacing: 10) {
                            ForEach(provider.windows) { w in
                                dualWindowColumn(w, accent: provider.accentColor)
                            }
                        }
                    } else if let w = provider.windows.first {
                        singleWindowRow(w, accent: provider.accentColor)
                    }
                }

                // Expandable Sub-accounts (e.g., Claude multi-node accounts, Antigravity 3P)
                if hasSub && isExpanded {
                    VStack(spacing: 6) {
                        Divider().opacity(0.35)
                        ForEach(provider.subAccounts) { sub in
                            subAccountRow(sub, accent: provider.accentColor)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .contextMenu {
            Button {
                store.hideOrRemoveProvider(id: provider.id)
            } label: {
                Label("隐藏「\(provider.name)」", systemImage: "eye.slash")
            }

            if store.isCustomSource(provider.id) {
                Button(role: .destructive) {
                    store.deleteCustomSource(provider.id)
                } label: {
                    Label("删除自定义数据源", systemImage: "trash")
                }
            }

            Divider()

            Button {
                showSettings = false
                store.reloadDiscoveredSources()
                store.showSourceManager = true
            } label: {
                Label("管理全部数据源…", systemImage: "square.grid.2x2")
            }
        }
    }

    private func dualWindowColumn(_ w: QuotaWindow, accent: Color) -> some View {
        let pct = w.displayPercent(for: store.displayMode)
        let resetStr = w.formattedReset(now: store.nowTick)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(w.label)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)

                if let resetStr {
                    Text("· \(resetStr)")
                        .font(.system(size: 9.2, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                Text("\(formatPercent(pct))%")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(w.clampedUsed >= 85 ? HealthLevel.critical.color : (w.clampedUsed >= 70 ? HealthLevel.caution.color : .primary))
            }

            SlimQuotaBar(
                fillPercent: pct,
                usedPercent: w.clampedUsed,
                accentColor: accent,
                height: 5
            )
        }
        .frame(maxWidth: .infinity)
    }

    private func singleWindowRow(_ w: QuotaWindow, accent: Color) -> some View {
        let pct = w.displayPercent(for: store.displayMode)
        let resetStr = w.formattedReset(now: store.nowTick)

        return VStack(spacing: 4) {
            SlimQuotaBar(
                fillPercent: pct,
                usedPercent: w.clampedUsed,
                accentColor: accent,
                height: 5.5
            )
            if let resetStr {
                HStack {
                    Text(store.displayMode == .remaining ? "当前可用比例" : "当前已用比例")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text("最近到期：\(resetStr)")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func subAccountRow(_ sub: SubAccountQuota, accent: Color) -> some View {
        HStack(spacing: 8) {
            Text(sub.label)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
                .lineLimit(1)

            ForEach(sub.windows) { w in
                let pct = w.displayPercent(for: store.displayMode)
                HStack(spacing: 4) {
                    Text(w.label)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                    SlimQuotaBar(fillPercent: pct, usedPercent: w.clampedUsed, accentColor: accent, height: 4)
                    Text("\(Int(pct.rounded()))%")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .frame(width: 30, alignment: .trailing)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var loadingPlaceholder: some View {
        InnerGlassCard(cornerRadius: 12, padding: 18) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("正在聚合各 AI 额度...")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var emptySourcesPlaceholder: some View {
        InnerGlassCard(cornerRadius: 12, padding: 18) {
            VStack(spacing: 8) {
                Text("当前未启用任何 AI 数据源")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Button {
                    store.reloadDiscoveredSources()
                    store.showSourceManager = true
                } label: {
                    Text("管理 / 添加数据源")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func formatPercent(_ value: Double) -> String {
        if value == 0 || value == 100 || abs(value - value.rounded()) < 0.05 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.1f", value)
    }
}

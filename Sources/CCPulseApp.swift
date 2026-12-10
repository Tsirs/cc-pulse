import AppKit
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private var store: QuotaStore!
    private var moveObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent duplicate instances
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if running.count > 1 {
                NSApp.terminate(nil)
                return
            }
        }

        store = QuotaStore()
        if let target = FloatingPanel.resolveNotchTarget() {
            store.notchGeometry = target.geometry
            store.notchScreenWidth = target.screen.frame.width
            store.notchMaxExpandedHeight = max(280, target.screen.frame.height - 64)
        } else {
            store.notchGeometry = .fallback
        }

        let hudView = FloatingHUDView(
            store: store,
            onHide: { [weak self] in
                self?.hidePanel()
            },
            onImmediateExpand: { [weak self] in
                self?.triggerImmediateNotchExpand()
            },
            onManualCollapse: { [weak self] in
                self?.triggerImmediateNotchCollapse()
            }
        )
        panel = FloatingPanel(
            rootView: hudView,
            initialIsCompact: store.isCompact,
            initialDockMode: store.compactDockMode
        )
        panel.delegate = self
        panel.onAutoExpandRequested = { [weak self] in
            guard let self, self.store.isNotchCollapsed else { return }
            self.panel.markPointerEngagedForCurrentExpansion()
            self.store.setCompact(false, animated: true)
        }
        panel.onAutoCollapseRequested = { [weak self] in
            guard let self, self.store.isNotchExpanded else { return }
            self.store.setCompact(true, animated: true)
        }
        panel.externalPauseAutoCollapse = { [weak self] in
            guard let self else { return false }
            return self.store.showSourceManager
        }
        applyWindowBehavior()

        store.onStatusBarChanged = { [weak self] in
            self?.updateStatusItem()
        }
        store.onLayoutChanged = { [weak self] in
            DispatchQueue.main.async {
                self?.layoutPanel(animated: false)
            }
        }
        store.onCompactTransition = { [weak self] animated in
            self?.layoutPanel(animated: animated)
        }
        store.onExpandedContentHeightChanged = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.store.isNotchExpanded else { return }
                self.layoutPanel(animated: true)
            }
        }
        store.onWindowBehaviorChanged = { [weak self] in
            guard let self else { return }
            if self.store.isPositionLocked && !self.store.isNotchDockedActive {
                self.panel.saveCurrentModePosition(isCompact: self.store.isCompact)
            }
            self.applyWindowBehavior()
        }
        store.onResetPositions = { [weak self] in
            guard let self else { return }
            self.refreshNotchGeometry()
            let metrics = self.currentNotchMetrics()
            let bodyWidth = metrics.resolvedBodyWidth(forScreenWidth: self.store.notchScreenWidth)
            self.panel.resetSavedPositions(
                isCompact: self.store.isCompact,
                dockMode: self.store.compactDockMode,
                notchMetrics: metrics,
                expandedContentHeight: self.resolvedNotchExpandedHeight(forBodyWidth: bodyWidth)
            )
        }
        store.onRequestKeyboardFocus = { [weak self] in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.panel.makeKeyAndOrderFront(nil)
        }

        setupStatusItem()
        updateStatusItem()
        showPanel()

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.panel.handleUserDidMove(isCompact: self.store.isCompact)
            }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshNotchGeometry()
                self.applyWindowBehavior()
                self.layoutPanel()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        if let store, !store.isPositionLocked && !store.isNotchDockedActive {
            panel?.saveCurrentModePosition(isCompact: store.isCompact)
        }
    }

    private func refreshNotchGeometry() {
        if let target = FloatingPanel.resolveNotchTarget() {
            if store.notchGeometry != target.geometry {
                store.notchGeometry = target.geometry
            }
            let screenW = target.screen.frame.width
            if abs(store.notchScreenWidth - screenW) >= 1 {
                store.notchScreenWidth = screenW
            }
            let maxH = max(280, target.screen.frame.height - 64)
            if abs(store.notchMaxExpandedHeight - maxH) >= 1 {
                store.notchMaxExpandedHeight = maxH
            }
        } else if store.notchGeometry != .fallback {
            store.notchGeometry = .fallback
        }
    }

    private func currentNotchMetrics() -> NotchLayoutMetrics {
        NotchLayoutMetrics.compute(
            snapshot: store.snapshot,
            disabledBuiltInIDs: store.disabledBuiltInIDs,
            geometry: store.notchGeometry
        )
    }

    private func triggerImmediateNotchExpand() {
        panel.cancelPendingHoverTimers()
        panel.markPointerEngagedForCurrentExpansion()
        store.setCompact(false, animated: true)
    }

    private func triggerImmediateNotchCollapse() {
        panel.cancelPendingHoverTimers()
        store.setCompact(true, animated: true)
    }

    private func resolvedNotchExpandedHeight(forBodyWidth bodyWidth: CGFloat) -> CGFloat {
        if store.measuredNotchExpandedHeight > 100 {
            return min(store.measuredNotchExpandedHeight, store.notchMaxExpandedHeight)
        }
        return min(store.estimatedNotchExpandedHeight(forBodyWidth: bodyWidth), store.notchMaxExpandedHeight)
    }

    private func applyWindowBehavior() {
        panel.applyBehavior(
            alwaysOnTop: store.alwaysOnTop,
            opacity: store.windowOpacity,
            positionLocked: store.isPositionLocked,
            isNotchDocked: store.isNotchDockedActive,
            isCompact: store.isCompact
        )
    }

    private func layoutPanel(animated: Bool = false) {
        refreshNotchGeometry()
        applyWindowBehavior()
        let isNotch = store.isNotchDockedActive
        let metrics = isNotch ? currentNotchMetrics() : nil
        let bodyWidth = metrics?.resolvedBodyWidth(forScreenWidth: store.notchScreenWidth) ?? 492
        let targetVisualExpanded = store.isNotchExpanded

        panel.fitToContent(
            isCompact: store.isCompact,
            dockMode: store.compactDockMode,
            notchMetrics: metrics,
            expandedContentHeight: targetVisualExpanded ? resolvedNotchExpandedHeight(forBodyWidth: bodyWidth) : nil,
            animated: animated && isNotch,
            onCanvasReady: { [weak self] in
                guard let self else { return }
                guard self.store.isNotchExpanded == targetVisualExpanded else { return }
                self.store.setNotchVisualExpanded(targetVisualExpanded, animated: animated && self.store.isNotchDockedActive)
            }
        )
    }

    // MARK: - Status Bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.title = ""
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let snap = store.snapshot
        let pct = snap.overallDisplayPercent(for: store.displayMode)

        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        button.imagePosition = .imageOnly
        button.image = drawMenuBarRingImage(fraction: snap.onlineProviders.isEmpty ? 0.0 : pct / 100.0)
        let summaryText = snap.onlineProviders.isEmpty ? "--" : "\(Int(pct.rounded()))%"
        button.toolTip = "CC Pulse · \(store.displayMode.overallTitle) \(summaryText)（左键显示/隐藏悬浮窗，右键菜单）"
    }

    private func drawMenuBarRingImage(fraction: Double) -> NSImage {
        let size = NSSize(width: 15, height: 15)
        let img = NSImage(size: size, flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let radius: CGFloat = 5.4

            // Track ring
            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = 1.6
            NSColor.labelColor.withAlphaComponent(0.28).setStroke()
            track.stroke()

            // Active arc (clockwise from 12 o'clock)
            let clamped = min(max(fraction, 0.02), 1.0)
            let startAngle: CGFloat = 90
            let endAngle: CGFloat = 90 - CGFloat(clamped * 360.0)
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
            arc.lineWidth = 2.0
            arc.lineCapStyle = .round
            NSColor.labelColor.setStroke()
            arc.stroke()

            // Center dot
            let dotRect = NSRect(x: center.x - 1.3, y: center.y - 1.3, width: 2.6, height: 2.6)
            NSColor.labelColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()

            return true
        }
        img.isTemplate = true
        return img
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePanel()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.option) || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePanel()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()

        let toggleItem = NSMenuItem(
            title: panel.isVisible ? "隐藏悬浮窗" : "显示悬浮窗",
            action: #selector(menuTogglePanel),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let hasNotch = store.notchGeometry.hasPhysicalNotch
        let compactTitle: String = {
            if store.isCompact { return "展开详细卡片" }
            if store.compactDockMode == .notch {
                return hasNotch ? "折叠到刘海" : "折叠到主屏顶栏"
            }
            return "折叠为极简胶囊"
        }()
        let compactItem = NSMenuItem(
            title: compactTitle,
            action: #selector(menuToggleCompact),
            keyEquivalent: ""
        )
        compactItem.target = self
        menu.addItem(compactItem)

        let dockLabel = hasNotch ? "吸附刘海" : "主屏顶栏"
        let dockModeItem = NSMenuItem(
            title: store.compactDockMode == .notch ? "折叠态：\(dockLabel)（点击切为自由胶囊）" : "折叠态：自由胶囊（点击切为\(dockLabel)）",
            action: #selector(menuToggleCompactDockMode),
            keyEquivalent: ""
        )
        dockModeItem.target = self
        dockModeItem.state = store.compactDockMode == .notch ? .on : .off
        menu.addItem(dockModeItem)

        let modeItem = NSMenuItem(
            title: store.displayMode == .remaining ? "切换为：已用百分比" : "切换为：剩余百分比",
            action: #selector(menuToggleDisplayMode),
            keyEquivalent: ""
        )
        modeItem.target = self
        menu.addItem(modeItem)

        let pinItem = NSMenuItem(
            title: "悬浮窗置顶",
            action: #selector(menuToggleAlwaysOnTop),
            keyEquivalent: ""
        )
        pinItem.target = self
        pinItem.state = store.alwaysOnTop ? .on : .off
        menu.addItem(pinItem)

        let lockItem = NSMenuItem(
            title: "锁定悬浮窗位置",
            action: #selector(menuTogglePositionLock),
            keyEquivalent: ""
        )
        lockItem.target = self
        lockItem.state = store.isPositionLocked ? .on : .off
        menu.addItem(lockItem)

        let resetPosItem = NSMenuItem(
            title: "重置最小化/最大化位置",
            action: #selector(menuResetPositions),
            keyEquivalent: ""
        )
        resetPosItem.target = self
        menu.addItem(resetPosItem)

        let launchItem = NSMenuItem(
            title: "开机自启动",
            action: #selector(menuToggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchItem.target = self
        launchItem.state = store.launchAtLogin ? .on : .off
        menu.addItem(launchItem)

        menu.addItem(.separator())

        let manageItem = NSMenuItem(
            title: "管理数据源…",
            action: #selector(menuOpenSourceManager),
            keyEquivalent: ""
        )
        manageItem.target = self
        menu.addItem(manageItem)

        let refreshItem = NSMenuItem(
            title: "立即刷新额度",
            action: #selector(menuRefresh),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        menu.addItem(refreshItem)

        if store.isCCSwitchInstalled {
            let openCCItem = NSMenuItem(
                title: "打开 CC Switch",
                action: #selector(menuOpenCCSwitch),
                keyEquivalent: ""
            )
            openCCItem.target = self
            menu.addItem(openCCItem)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 CC Pulse",
            action: #selector(menuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: - Panel Visibility & Menu Actions

    private func showPanel() {
        layoutPanel()
        panel.orderFrontRegardless()
    }

    private func hidePanel() {
        panel.cancelPendingHoverTimers()
        if !store.isPositionLocked && !store.isNotchDockedActive {
            panel.saveCurrentModePosition(isCompact: store.isCompact)
        }
        panel.orderOut(nil)
    }

    private func togglePanel() {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    @objc private func menuTogglePanel() { togglePanel() }
    @objc private func menuToggleCompact() {
        store.toggleCompact()
        if !panel.isVisible { showPanel() }
    }
    @objc private func menuToggleCompactDockMode() {
        store.compactDockMode = (store.compactDockMode == .notch) ? .floatingPill : .notch
        if !panel.isVisible { showPanel() }
    }
    @objc private func menuToggleDisplayMode() { store.toggleDisplayMode() }
    @objc private func menuToggleAlwaysOnTop() { store.alwaysOnTop.toggle() }
    @objc private func menuTogglePositionLock() { store.isPositionLocked.toggle() }
    @objc private func menuResetPositions() {
        store.resetPositions()
        if !panel.isVisible { showPanel() }
    }
    @objc private func menuToggleLaunchAtLogin() { store.launchAtLogin.toggle() }
    @objc private func menuOpenSourceManager() {
        panel.cancelPendingHoverTimers()
        store.reloadDiscoveredSources()
        if store.isCompact { store.setCompact(false, animated: true) }
        store.showSourceManager = true
        if !panel.isVisible {
            showPanel()
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
    @objc private func menuRefresh() { store.refreshNow() }
    @objc private func menuOpenCCSwitch() { store.openCCSwitch() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}

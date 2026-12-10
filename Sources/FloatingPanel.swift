import AppKit
import QuartzCore
import SwiftUI

struct NotchHitRegion: Equatable {
    let horizontalInset: CGFloat
    let bodyWidth: CGFloat
    let bodyHeight: CGFloat
}

private final class NotchTrackingHostingView<Content: View>: NSHostingView<Content> {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    var notchHitRegion: NotchHitRegion? {
        didSet {
            if oldValue != notchHitRegion {
                updateTrackingAreas()
            }
        }
    }

    private var hoverTrackingArea: NSTrackingArea?

    /// Top-anchored visible black body rect in local AppKit coordinates (origin bottom-left).
    private var computedInteractiveRect: NSRect? {
        guard let region = notchHitRegion else { return nil }
        let clampedHeight = min(max(region.bodyHeight, 0), bounds.height)
        let originY = max(0, bounds.height - clampedHeight)
        return NSRect(
            x: region.horizontalInset,
            y: originY,
            width: min(region.bodyWidth, max(0, bounds.width - region.horizontalInset)),
            height: clampedHeight
        )
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let rect = computedInteractiveRect {
            let localPoint = convert(point, from: superview)
            if !rect.contains(localPoint) {
                return nil
            }
        }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area: NSTrackingArea
        if let rect = computedInteractiveRect {
            area = NSTrackingArea(
                rect: rect,
                options: [.activeAlways, .mouseEnteredAndExited],
                owner: self,
                userInfo: nil
            )
        } else {
            area = NSTrackingArea(
                rect: .zero,
                options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
        }
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExited?()
    }
}

final class FloatingPanel: NSPanel {
    private static let hoverExpandDelay: TimeInterval = 0.15
    private static let hoverCollapseDelay: TimeInterval = 0.30
    private static let watchdogInterval: TimeInterval = 0.10

    private enum Keys {
        static let compactX = "ccpulse.panel.compact.minX"
        static let compactTopY = "ccpulse.panel.compact.topY"
        static let expandedX = "ccpulse.panel.expanded.minX"
        static let expandedTopY = "ccpulse.panel.expanded.topY"
    }

    private struct TopLeftAnchor {
        var minX: CGFloat
        var topY: CGFloat
    }

    struct ResolvedNotchTarget {
        let screen: NSScreen
        let geometry: NotchScreenGeometry
        let notchMinX: CGFloat
    }

    // Callbacks for unified top-notch hover expand / auto-collapse
    var onAutoExpandRequested: (() -> Void)?
    var onAutoCollapseRequested: (() -> Void)?
    var externalPauseAutoCollapse: (() -> Bool)?

    private var compactAnchor: TopLeftAnchor?
    private var expandedAnchor: TopLeftAnchor?
    private var isProgrammaticFrameUpdate = false
    private(set) var isPositionLocked = false
    private(set) var isNotchDocked = false
    private var currentIsCompact = false
    private var pendingDragDownEvent: NSEvent?
    private var pendingDragStartLocation: NSPoint?

    // Hover / auto-collapse / delayed canvas shrink state
    private var expandDebounceWorkItem: DispatchWorkItem?
    private var collapseDebounceWorkItem: DispatchWorkItem?
    private var canvasShrinkWorkItem: DispatchWorkItem?
    private var canvasShrinkGeneration: UInt64 = 0
    private var pendingShrinkTargetFrame: NSRect?
    private var collapseWatchdogTimer: Timer?
    private var isMenuTracking = false
    private var menuBeginObserver: NSObjectProtocol?
    private var menuEndObserver: NSObjectProtocol?
    private var pointerHasEnteredSinceExpand = false

    /// Exact screen-space rect of the visible black notch body (excludes transparent side/bottom shadow buffers).
    private(set) var visibleNotchScreenRect: NSRect?
    private var updateHostingHitRegion: ((NotchHitRegion?) -> Void)?

    static func resolveNotchTarget() -> ResolvedNotchTarget? {
        // Always follow the current macOS primary display (the screen with the main menu bar).
        guard let primaryScreen = NSScreen.screens.first ?? NSScreen.main else {
            return nil
        }

        if primaryScreen.safeAreaInsets.top > 0,
           let left = primaryScreen.auxiliaryTopLeftArea,
           let right = primaryScreen.auxiliaryTopRightArea {
            let notchMinX = left.maxX
            let notchWidth = max(0, right.minX - left.maxX)
            let barHeight = max(24, primaryScreen.safeAreaInsets.top)
            let geo = NotchScreenGeometry(
                hasPhysicalNotch: true,
                notchWidth: notchWidth,
                barHeight: barHeight
            )
            return ResolvedNotchTarget(screen: primaryScreen, geometry: geo, notchMinX: notchMinX)
        }

        let rawMenuBarHeight = primaryScreen.frame.maxY - primaryScreen.visibleFrame.maxY
        let barHeight: CGFloat = rawMenuBarHeight >= 22 ? rawMenuBarHeight : 30
        let geo = NotchScreenGeometry(
            hasPhysicalNotch: false,
            notchWidth: 0,
            barHeight: barHeight
        )
        return ResolvedNotchTarget(
            screen: primaryScreen,
            geometry: geo,
            notchMinX: primaryScreen.frame.midX
        )
    }

    init<Content: View>(rootView: Content, initialIsCompact: Bool, initialDockMode: CompactDockMode = .notch) {
        self.currentIsCompact = initialIsCompact
        self.isNotchDocked = (initialDockMode == .notch)
        let initialRect = NSRect(x: 0, y: 0, width: initialIsCompact ? 334 : 360, height: initialIsCompact ? 46 : 480)
        super.init(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isMovableByWindowBackground = true
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = (initialDockMode != .notch)
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.hidesOnDeactivate = false
        self.animationBehavior = .none

        loadSavedAnchors()

        let hosting = NotchTrackingHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        hosting.onMouseEntered = { [weak self] in
            self?.handlePointerEntered()
        }
        hosting.onMouseExited = { [weak self] in
            self?.handlePointerExited()
        }
        self.updateHostingHitRegion = { [weak hosting] region in
            hosting?.notchHitRegion = region
        }
        self.contentView = hosting

        menuBeginObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.isMenuTracking = true
            self?.cancelCollapseDebounce()
        }

        menuEndObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.isMenuTracking = false
            self?.evaluateAutoCollapseIfNeeded()
        }

        fitToContent(
            isCompact: initialIsCompact,
            dockMode: initialDockMode,
            notchMetrics: nil,
            expandedContentHeight: nil,
            animated: false
        )
    }

    deinit {
        collapseWatchdogTimer?.invalidate()
        expandDebounceWorkItem?.cancel()
        collapseDebounceWorkItem?.cancel()
        canvasShrinkWorkItem?.cancel()
        if let menuBeginObserver {
            NotificationCenter.default.removeObserver(menuBeginObserver)
        }
        if let menuEndObserver {
            NotificationCenter.default.removeObserver(menuEndObserver)
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func orderOut(_ sender: Any?) {
        cancelPendingHoverTimers()
        cancelCanvasShrink()
        stopCollapseWatchdog()
        super.orderOut(sender)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        if isNotchDocked {
            return frameRect
        }
        return super.constrainFrameRect(frameRect, to: screen)
    }

    override func sendEvent(_ event: NSEvent) {
        // Ensure clicking into a text field inside the nonactivating panel grants full keyboard focus
        if event.type == .leftMouseDown, isTextInputHit(for: event) {
            NSApp.activate(ignoringOtherApps: true)
            makeKeyAndOrderFront(nil)
        }

        if !isPositionLocked && !isNotchDocked {
            switch event.type {
            case .leftMouseDown:
                if shouldAllowWindowDrag(for: event) {
                    pendingDragDownEvent = event
                    pendingDragStartLocation = event.locationInWindow
                } else {
                    pendingDragDownEvent = nil
                    pendingDragStartLocation = nil
                }
            case .leftMouseDragged:
                if let downEvent = pendingDragDownEvent, let start = pendingDragStartLocation {
                    let dx = event.locationInWindow.x - start.x
                    let dy = event.locationInWindow.y - start.y
                    if hypot(dx, dy) >= 4.0 {
                        pendingDragDownEvent = nil
                        pendingDragStartLocation = nil
                        if let cancelUp = NSEvent.mouseEvent(
                            with: .leftMouseUp,
                            location: NSPoint(x: -10000, y: -10000),
                            modifierFlags: event.modifierFlags,
                            timestamp: event.timestamp,
                            windowNumber: windowNumber,
                            context: nil,
                            eventNumber: event.eventNumber,
                            clickCount: 1,
                            pressure: 0
                        ) {
                            super.sendEvent(cancelUp)
                        }
                        performDrag(with: downEvent)
                        handleUserDidMove(isCompact: currentIsCompact)
                        return
                    }
                }
            case .leftMouseUp:
                pendingDragDownEvent = nil
                pendingDragStartLocation = nil
            default:
                break
            }
        }
        super.sendEvent(event)
    }

    private func isTextInputHit(for event: NSEvent) -> Bool {
        guard let contentView else { return false }
        var view = contentView.hitTest(event.locationInWindow)
        while let v = view {
            if v is NSTextField || v is NSTextView || v is NSSearchField {
                return true
            }
            view = v.superview
        }
        return false
    }

    private func shouldAllowWindowDrag(for event: NSEvent) -> Bool {
        guard let contentView else { return true }
        var view = contentView.hitTest(event.locationInWindow)
        while let v = view {
            if v is NSSlider
                || v is NSTextField
                || v is NSTextView
                || v is NSSwitch
                || v is NSSegmentedControl
                || v is NSScroller {
                return false
            }
            view = v.superview
        }
        return true
    }

    func applyBehavior(alwaysOnTop: Bool, opacity: Double, positionLocked: Bool, isNotchDocked: Bool, isCompact: Bool) {
        let wasCompact = self.currentIsCompact
        self.isNotchDocked = isNotchDocked
        self.isPositionLocked = positionLocked
        self.currentIsCompact = isCompact

        if isNotchDocked {
            self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
            self.alphaValue = 1.0
            // SwiftUI renders the GPU-accelerated shadow directly inside the transparent canvas
            self.hasShadow = false
            self.isMovableByWindowBackground = false
            if isCompact {
                pointerHasEnteredSinceExpand = false
                cancelCollapseDebounce()
            } else if wasCompact && isMouseInsideVisibleNotch(tolerance: 4) {
                pointerHasEnteredSinceExpand = true
            }
            updateCollapseWatchdog()
        } else {
            self.level = alwaysOnTop ? .floating : .normal
            self.alphaValue = CGFloat(min(max(opacity, 0.65), 1.0))
            self.hasShadow = true
            self.isMovableByWindowBackground = !positionLocked
            self.visibleNotchScreenRect = nil
            self.updateHostingHitRegion?(nil)
            pointerHasEnteredSinceExpand = false
            cancelPendingHoverTimers()
            cancelCanvasShrink()
            stopCollapseWatchdog()
        }
    }

    // MARK: - Hover Expand & Auto-Collapse

    func markPointerEngagedForCurrentExpansion() {
        pointerHasEnteredSinceExpand = true
    }

    func cancelPendingHoverTimers() {
        expandDebounceWorkItem?.cancel()
        expandDebounceWorkItem = nil
        cancelCollapseDebounce()
    }

    private func cancelCollapseDebounce() {
        collapseDebounceWorkItem?.cancel()
        collapseDebounceWorkItem = nil
    }

    private func cancelCanvasShrink() {
        canvasShrinkGeneration &+= 1
        canvasShrinkWorkItem?.cancel()
        canvasShrinkWorkItem = nil
        pendingShrinkTargetFrame = nil
    }

    private func handlePointerEntered() {
        guard isNotchDocked, isVisible else { return }
        cancelCollapseDebounce()

        if currentIsCompact {
            expandDebounceWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.isNotchDocked, self.currentIsCompact, self.isVisible else { return }
                guard self.isMouseInsideVisibleNotch(tolerance: 2) else { return }
                self.pointerHasEnteredSinceExpand = true
                self.onAutoExpandRequested?()
            }
            expandDebounceWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverExpandDelay, execute: item)
        } else {
            pointerHasEnteredSinceExpand = true
        }
    }

    private func handlePointerExited() {
        guard isNotchDocked else { return }
        if currentIsCompact {
            expandDebounceWorkItem?.cancel()
            expandDebounceWorkItem = nil
        } else {
            evaluateAutoCollapseIfNeeded()
        }
    }

    private func updateCollapseWatchdog() {
        if isNotchDocked && !currentIsCompact && isVisible {
            guard collapseWatchdogTimer == nil else { return }
            let timer = Timer(timeInterval: Self.watchdogInterval, repeats: true) { [weak self] _ in
                self?.evaluateAutoCollapseIfNeeded()
            }
            RunLoop.main.add(timer, forMode: .common)
            collapseWatchdogTimer = timer
        } else {
            stopCollapseWatchdog()
        }
    }

    private func stopCollapseWatchdog() {
        collapseWatchdogTimer?.invalidate()
        collapseWatchdogTimer = nil
    }

    private func evaluateAutoCollapseIfNeeded() {
        guard isNotchDocked, !currentIsCompact, isVisible else {
            cancelCollapseDebounce()
            return
        }

        // Strictly check against the visible black notch body (NOT the transparent shadow padding)
        if isMouseInsideVisibleNotch(tolerance: 3) {
            pointerHasEnteredSinceExpand = true
            cancelCollapseDebounce()
            return
        }

        guard pointerHasEnteredSinceExpand else {
            return
        }

        if shouldPauseAutoCollapse() {
            cancelCollapseDebounce()
            return
        }

        guard collapseDebounceWorkItem == nil else { return }

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.collapseDebounceWorkItem = nil
            guard self.isNotchDocked, !self.currentIsCompact, self.isVisible else { return }
            guard !self.isMouseInsideVisibleNotch(tolerance: 3), !self.shouldPauseAutoCollapse() else { return }
            self.onAutoCollapseRequested?()
        }
        collapseDebounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverCollapseDelay, execute: item)
    }

    private func isMouseInsideVisibleNotch(tolerance: CGFloat) -> Bool {
        let mouse = NSEvent.mouseLocation
        guard let visibleRect = visibleNotchScreenRect else {
            return frame.insetBy(dx: -tolerance, dy: -tolerance).contains(mouse)
        }
        return visibleRect.insetBy(dx: -tolerance, dy: -tolerance).contains(mouse)
    }

    private func shouldPauseAutoCollapse() -> Bool {
        if isMenuTracking {
            return true
        }
        if NSEvent.pressedMouseButtons != 0 {
            return true
        }
        if externalPauseAutoCollapse?() == true {
            return true
        }
        if isKeyWindow, let responder = firstResponder,
           responder is NSTextView || responder is NSTextField {
            return true
        }
        return false
    }

    // MARK: - Anchor Persistence

    /// Called by windowDidMove — only persists when the user physically dragged the unlocked window.
    func handleUserDidMove(isCompact: Bool) {
        guard !isProgrammaticFrameUpdate, !isPositionLocked, !isNotchDocked else { return }
        let anchor = TopLeftAnchor(minX: frame.minX.rounded(), topY: frame.maxY.rounded())
        if isCompact {
            compactAnchor = anchor
            UserDefaults.standard.set(Double(anchor.minX), forKey: Keys.compactX)
            UserDefaults.standard.set(Double(anchor.topY), forKey: Keys.compactTopY)
        } else {
            expandedAnchor = anchor
            UserDefaults.standard.set(Double(anchor.minX), forKey: Keys.expandedX)
            UserDefaults.standard.set(Double(anchor.topY), forKey: Keys.expandedTopY)
        }
    }

    /// Explicitly locks in the current frame for the active mode (e.g. right when user clicks "确认锁定位置").
    func saveCurrentModePosition(isCompact: Bool) {
        guard !isNotchDocked else { return }
        let anchor = TopLeftAnchor(minX: frame.minX.rounded(), topY: frame.maxY.rounded())
        if isCompact {
            compactAnchor = anchor
            UserDefaults.standard.set(Double(anchor.minX), forKey: Keys.compactX)
            UserDefaults.standard.set(Double(anchor.topY), forKey: Keys.compactTopY)
        } else {
            expandedAnchor = anchor
            UserDefaults.standard.set(Double(anchor.minX), forKey: Keys.expandedX)
            UserDefaults.standard.set(Double(anchor.topY), forKey: Keys.expandedTopY)
        }
    }

    func resetSavedPositions(
        isCompact: Bool,
        dockMode: CompactDockMode,
        notchMetrics: NotchLayoutMetrics?,
        expandedContentHeight: CGFloat?
    ) {
        compactAnchor = nil
        expandedAnchor = nil
        let ud = UserDefaults.standard
        ud.removeObject(forKey: Keys.compactX)
        ud.removeObject(forKey: Keys.compactTopY)
        ud.removeObject(forKey: Keys.expandedX)
        ud.removeObject(forKey: Keys.expandedTopY)
        fitToContent(
            isCompact: isCompact,
            dockMode: dockMode,
            notchMetrics: notchMetrics,
            expandedContentHeight: expandedContentHeight,
            animated: false
        )
    }

    /// Updates the NSPanel frame using a transparent GPU canvas in notch mode (instant canvas grow,
    /// SwiftUI spring animation inside, delayed silent canvas shrink on collapse), or fits snugly in free-pill mode.
    func fitToContent(
        isCompact: Bool,
        dockMode: CompactDockMode,
        notchMetrics: NotchLayoutMetrics?,
        expandedContentHeight: CGFloat?,
        animated: Bool = false,
        onCanvasReady: (() -> Void)? = nil
    ) {
        guard let contentView else {
            onCanvasReady?()
            return
        }
        currentIsCompact = isCompact
        let shouldDockTop = (dockMode == .notch)
        self.isNotchDocked = shouldDockTop

        if shouldDockTop {
            guard let target = Self.resolveNotchTarget() else {
                onCanvasReady?()
                return
            }
            let screenFrame = target.screen.frame
            let hPad = NotchMotion.horizontalCanvasPadding
            let bPad = NotchMotion.bottomCanvasPadding

            // Compute exact visible black body width (strictly identical in collapsed & expanded states!)
            let collapsedBodyWidth: CGFloat
            if let m = notchMetrics {
                collapsedBodyWidth = m.resolvedBodyWidth(forScreenWidth: screenFrame.width)
            } else {
                contentView.layoutSubtreeIfNeeded()
                collapsedBodyWidth = max(contentView.fittingSize.width.rounded(), 220)
            }

            // Only fallback to usable width if ALL sources are disabled (empty pill < 280pt)
            let visibleBodyWidth: CGFloat = (!isCompact && collapsedBodyWidth < 280)
                ? 360
                : collapsedBodyWidth

            let collapsedBodyHeight = (notchMetrics?.barHeight ?? target.geometry.barHeight).rounded()
            let maxExpandedHeight = max(280, screenFrame.height - 64)
            let desiredExpandedBodyHeight: CGFloat = {
                if let measured = expandedContentHeight, measured > 80 {
                    return min(max(measured, 140), maxExpandedHeight).rounded()
                }
                return min(240, maxExpandedHeight).rounded()
            }()

            // Align left edge identically for both collapsed and expanded states (0px horizontal shift)
            var bodyMinX: CGFloat
            if target.geometry.hasPhysicalNotch, let m = notchMetrics, visibleBodyWidth == collapsedBodyWidth {
                bodyMinX = target.notchMinX - m.leftWingWidth
            } else if target.geometry.hasPhysicalNotch {
                let notchCenterX = target.notchMinX + target.geometry.notchWidth / 2.0
                bodyMinX = notchCenterX - visibleBodyWidth / 2.0
            } else {
                bodyMinX = screenFrame.midX - visibleBodyWidth / 2.0
            }

            let minBodyX = screenFrame.minX + hPad
            let maxBodyX = max(minBodyX, screenFrame.maxX - hPad - visibleBodyWidth)
            bodyMinX = min(max(bodyMinX, minBodyX), maxBodyX).rounded()

            let panelMinX = (bodyMinX - hPad).rounded()
            let panelWidth = (visibleBodyWidth + hPad * 2).rounded()

            if isCompact {
                // Collapsed state: immediately shrink visible hit rect to top bar so mouse clicks pass through below
                let visibleRect = NSRect(
                    x: bodyMinX,
                    y: screenFrame.maxY - collapsedBodyHeight,
                    width: visibleBodyWidth,
                    height: collapsedBodyHeight
                )
                self.visibleNotchScreenRect = visibleRect
                self.updateHostingHitRegion?(
                    NotchHitRegion(
                        horizontalInset: hPad,
                        bodyWidth: visibleBodyWidth,
                        bodyHeight: collapsedBodyHeight
                    )
                )
                updateCollapseWatchdog()

                let collapsedCanvasFrame = NSRect(
                    x: panelMinX,
                    y: (screenFrame.maxY - collapsedBodyHeight).rounded(),
                    width: panelWidth,
                    height: collapsedBodyHeight
                )

                // Notify SwiftUI to start smooth collapse spring immediately
                onCanvasReady?()

                let horizontalAligned = abs(frame.width - panelWidth) < 1 && abs(frame.minX - panelMinX) < 1
                let hasActiveShrinkTimer = (canvasShrinkWorkItem != nil)

                // Never abruptly chop the transparent canvas while an animated collapse is starting or in-flight
                if isVisible && horizontalAligned && frame.height > collapsedBodyHeight + 2 && (animated || hasActiveShrinkTimer) {
                    if hasActiveShrinkTimer && !animated {
                        // A background refresh / secondary layout arrived mid-collapse: just update the deferred target frame
                        pendingShrinkTargetFrame = collapsedCanvasFrame
                        return
                    }

                    cancelCanvasShrink()
                    let generation = canvasShrinkGeneration
                    pendingShrinkTargetFrame = collapsedCanvasFrame
                    let work = DispatchWorkItem { [weak self] in
                        guard let self,
                              self.canvasShrinkGeneration == generation,
                              self.isNotchDocked,
                              self.currentIsCompact else { return }
                        let targetFrame = self.pendingShrinkTargetFrame ?? collapsedCanvasFrame
                        self.canvasShrinkWorkItem = nil
                        self.pendingShrinkTargetFrame = nil
                        if !self.frame.equalTo(targetFrame) {
                            self.isProgrammaticFrameUpdate = true
                            self.setFrame(targetFrame, display: false, animate: false)
                            self.isProgrammaticFrameUpdate = false
                        }
                    }
                    canvasShrinkWorkItem = work
                    DispatchQueue.main.asyncAfter(
                        deadline: .now() + NotchMotion.collapseWindowShrinkDelay,
                        execute: work
                    )
                } else {
                    cancelCanvasShrink()
                    if !frame.equalTo(collapsedCanvasFrame) {
                        isProgrammaticFrameUpdate = true
                        setFrame(collapsedCanvasFrame, display: false, animate: false)
                        isProgrammaticFrameUpdate = false
                    }
                }
                return
            }

            // Expanded state: GPU transparent canvas covers expanded body + bottom shadow buffer
            cancelCanvasShrink()

            let visibleRect = NSRect(
                x: bodyMinX,
                y: screenFrame.maxY - desiredExpandedBodyHeight,
                width: visibleBodyWidth,
                height: desiredExpandedBodyHeight
            )
            self.visibleNotchScreenRect = visibleRect
            self.updateHostingHitRegion?(
                NotchHitRegion(
                    horizontalInset: hPad,
                    bodyWidth: visibleBodyWidth,
                    bodyHeight: desiredExpandedBodyHeight
                )
            )
            updateCollapseWatchdog()

            let expandedCanvasHeight = (desiredExpandedBodyHeight + bPad).rounded()
            let expandedCanvasFrame = NSRect(
                x: panelMinX,
                y: (screenFrame.maxY - expandedCanvasHeight).rounded(),
                width: panelWidth,
                height: expandedCanvasHeight
            )

            let horizontalUnchanged = abs(frame.width - panelWidth) < 1 && abs(frame.minX - panelMinX) < 1

            // If canvas is already taller (e.g. closing settings drawer or collapsing sub-accounts),
            // let SwiftUI spring down inside the existing canvas, then silently trim excess height.
            if animated && isVisible && horizontalUnchanged && frame.height > expandedCanvasHeight + 2 {
                onCanvasReady?()
                let generation = canvasShrinkGeneration
                pendingShrinkTargetFrame = expandedCanvasFrame
                let work = DispatchWorkItem { [weak self] in
                    guard let self,
                          self.canvasShrinkGeneration == generation,
                          self.isNotchDocked,
                          !self.currentIsCompact else { return }
                    let targetFrame = self.pendingShrinkTargetFrame ?? expandedCanvasFrame
                    self.canvasShrinkWorkItem = nil
                    self.pendingShrinkTargetFrame = nil
                    if !self.frame.equalTo(targetFrame) {
                        self.isProgrammaticFrameUpdate = true
                        self.setFrame(targetFrame, display: false, animate: false)
                        self.isProgrammaticFrameUpdate = false
                    }
                }
                canvasShrinkWorkItem = work
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + NotchMotion.collapseWindowShrinkDelay,
                    execute: work
                )
                return
            }

            let didResizeCanvas = !frame.equalTo(expandedCanvasFrame)
            if didResizeCanvas {
                isProgrammaticFrameUpdate = true
                setFrame(expandedCanvasFrame, display: false, animate: false)
                contentView.layoutSubtreeIfNeeded()
                isProgrammaticFrameUpdate = false
            }

            if let onCanvasReady {
                if didResizeCanvas && animated && isVisible {
                    // Defer spring trigger by one runloop tick so SwiftUI starts cleanly from collapsedHeight
                    DispatchQueue.main.async {
                        onCanvasReady()
                    }
                } else {
                    onCanvasReady()
                }
            }
            return
        }

        // Traditional free-floating pill / independent card mode
        cancelCanvasShrink()
        visibleNotchScreenRect = nil
        updateHostingHitRegion?(nil)
        stopCollapseWatchdog()
        contentView.layoutSubtreeIfNeeded()
        let fitting = contentView.fittingSize
        let targetWidth = max(fitting.width.rounded(), isCompact ? 220 : 360)
        let targetHeight = max(fitting.height.rounded(), isCompact ? 46 : 120)

        let anchor = resolvedAnchor(forCompact: isCompact, targetWidth: targetWidth)

        var originX = anchor.minX
        var originY = anchor.topY - targetHeight

        let targetScreen = screenContaining(point: NSPoint(x: anchor.minX + targetWidth / 2, y: anchor.topY - 20))
            ?? NSScreen.screens.first
            ?? NSScreen.main

        if let vf = targetScreen?.visibleFrame {
            let minX = vf.minX + 6
            let maxX = vf.maxX - 6
            let minY = vf.minY + 6
            let maxY = vf.maxY - 6

            originX = min(max(originX, minX), max(minX, maxX - targetWidth))
            originY = min(max(originY, minY), max(minY, maxY - targetHeight))
        }

        let newFrame = NSRect(x: originX.rounded(), y: originY.rounded(), width: targetWidth, height: targetHeight)
        if !frame.equalTo(newFrame) {
            isProgrammaticFrameUpdate = true
            setFrame(newFrame, display: true, animate: false)
            invalidateShadow()
            isProgrammaticFrameUpdate = false
        }
        onCanvasReady?()
    }

    // MARK: - Anchor Storage

    private func loadSavedAnchors() {
        let ud = UserDefaults.standard
        if ud.object(forKey: Keys.compactX) != nil, ud.object(forKey: Keys.compactTopY) != nil {
            compactAnchor = TopLeftAnchor(
                minX: CGFloat(ud.double(forKey: Keys.compactX)),
                topY: CGFloat(ud.double(forKey: Keys.compactTopY))
            )
        }
        if ud.object(forKey: Keys.expandedX) != nil, ud.object(forKey: Keys.expandedTopY) != nil {
            expandedAnchor = TopLeftAnchor(
                minX: CGFloat(ud.double(forKey: Keys.expandedX)),
                topY: CGFloat(ud.double(forKey: Keys.expandedTopY))
            )
        }
    }

    private func resolvedAnchor(forCompact isCompact: Bool, targetWidth: CGFloat) -> TopLeftAnchor {
        if isCompact, let saved = compactAnchor {
            return saved
        }
        if !isCompact, let saved = expandedAnchor {
            return saved
        }

        let vf = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if isCompact {
            if let exp = expandedAnchor {
                let defaultCompact = TopLeftAnchor(minX: (exp.minX + 360 - targetWidth).rounded(), topY: exp.topY)
                compactAnchor = defaultCompact
                return defaultCompact
            }
            let def = TopLeftAnchor(minX: (vf.maxX - 18 - targetWidth).rounded(), topY: (vf.maxY - 14).rounded())
            compactAnchor = def
            return def
        } else {
            if let comp = compactAnchor {
                let refCompactWidth: CGFloat = (frame.height <= 36) ? 260 : frame.width
                let defaultExp = TopLeftAnchor(minX: (comp.minX + refCompactWidth - targetWidth).rounded(), topY: comp.topY)
                expandedAnchor = defaultExp
                return defaultExp
            }
            let def = TopLeftAnchor(minX: (vf.maxX - 18 - targetWidth).rounded(), topY: (vf.maxY - 14).rounded())
            expandedAnchor = def
            return def
        }
    }

    private func screenContaining(point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }
}

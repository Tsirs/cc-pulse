import Foundation
import SwiftUI
import Combine

@MainActor
final class QuotaStore: ObservableObject {
    @Published var snapshot: AggregatedSnapshot = .empty
    @Published var isRefreshing: Bool = false
    @Published var nowTick: Date = Date()
    @Published var expandedProviderIDs: Set<String> = []
    @Published var showSourceManager: Bool = false {
        didSet {
            guard showSourceManager != oldValue else { return }
            // Never trigger an un-animated layout chop while collapsing in notch mode
            guard !isNotchCollapsed else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                guard !self.isNotchCollapsed else { return }
                self.onLayoutChanged?()
            }
        }
    }

    @Published var launchAtLogin: Bool {
        didSet {
            if launchAtLogin != oldValue {
                let ok = LaunchAtLoginManager.setEnabled(launchAtLogin)
                if !ok {
                    launchAtLogin = LaunchAtLoginManager.isEnabled
                }
            }
        }
    }

    @Published var disabledBuiltInIDs: Set<String> = []
    @Published var discoveredSources: [DiscoveredCCSwitchSource] = []
    @Published var enabledDiscoveredIDs: Set<String> = []
    @Published var customSources: [CustomSourceConfig] = []

    @Published var displayMode: QuotaDisplayMode {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: Keys.displayMode)
            onStatusBarChanged?()
        }
    }

    @Published var isCompact: Bool {
        didSet {
            guard isCompact != oldValue else { return }
            UserDefaults.standard.set(isCompact, forKey: Keys.isCompact)
            if isCompact && !isNotchDockedActive && showSourceManager {
                showSourceManager = false
            }
            let animated = nextCompactChangeAnimated
            nextCompactChangeAnimated = true
            onWindowBehaviorChanged?()
            if let onCompactTransition {
                onCompactTransition(animated)
            } else {
                onLayoutChanged?()
            }
        }
    }

    @Published var compactDockMode: CompactDockMode {
        didSet {
            UserDefaults.standard.set(compactDockMode.rawValue, forKey: Keys.compactDockMode)
            onWindowBehaviorChanged?()
            onLayoutChanged?()
        }
    }

    @Published var notchGeometry: NotchScreenGeometry = .fallback
    @Published var notchVisualExpanded: Bool = false
    @Published var measuredNotchExpandedHeight: CGFloat = 0
    @Published var notchMaxExpandedHeight: CGFloat = 680
    @Published var notchScreenWidth: CGFloat = 1440

    /// True whenever the unified top notch / external menu bar shell is active (both collapsed & expanded).
    var isNotchDockedActive: Bool {
        compactDockMode == .notch
    }

    var isNotchCollapsed: Bool {
        compactDockMode == .notch && isCompact
    }

    var isNotchExpanded: Bool {
        compactDockMode == .notch && !isCompact
    }

    private var nextCompactChangeAnimated = true

    @Published var alwaysOnTop: Bool {
        didSet {
            UserDefaults.standard.set(alwaysOnTop, forKey: Keys.alwaysOnTop)
            onWindowBehaviorChanged?()
        }
    }

    @Published var isPositionLocked: Bool {
        didSet {
            UserDefaults.standard.set(isPositionLocked, forKey: Keys.isPositionLocked)
            onWindowBehaviorChanged?()
        }
    }

    @Published var windowOpacity: Double {
        didSet {
            UserDefaults.standard.set(windowOpacity, forKey: Keys.windowOpacity)
            onWindowBehaviorChanged?()
        }
    }

    @Published var refreshIntervalSeconds: Int {
        didSet {
            UserDefaults.standard.set(refreshIntervalSeconds, forKey: Keys.refreshInterval)
            restartAutoRefresh()
        }
    }

    var onStatusBarChanged: (() -> Void)?
    var onLayoutChanged: (() -> Void)?
    var onCompactTransition: ((Bool) -> Void)?
    var onExpandedContentHeightChanged: ((CGFloat) -> Void)?
    var onWindowBehaviorChanged: (() -> Void)?
    var onRequestKeyboardFocus: (() -> Void)?
    var onResetPositions: (() -> Void)?

    private let collectors = QuotaCollectors()
    private var refreshTask: Task<Void, Never>?
    private var clockTimer: Timer?

    private enum Keys {
        static let displayMode = "ccpulse.displayMode"
        static let isCompact = "ccpulse.isCompact"
        static let compactDockMode = "ccpulse.compactDockMode"
        static let alwaysOnTop = "ccpulse.alwaysOnTop"
        static let isPositionLocked = "ccpulse.isPositionLocked"
        static let windowOpacity = "ccpulse.windowOpacity"
        static let refreshInterval = "ccpulse.refreshInterval"
    }

    init() {
        let ud = UserDefaults.standard
        if let savedMode = ud.string(forKey: Keys.displayMode),
           let mode = QuotaDisplayMode(rawValue: savedMode) {
            self.displayMode = mode
        } else {
            self.displayMode = collectors.readDefaultDisplayMode()
        }

        let initialCompact = ud.object(forKey: Keys.isCompact) as? Bool ?? false
        let initialDock: CompactDockMode
        if let savedDock = ud.string(forKey: Keys.compactDockMode),
           let dock = CompactDockMode(rawValue: savedDock) {
            initialDock = dock
        } else {
            initialDock = .notch
        }
        self.isCompact = initialCompact
        self.compactDockMode = initialDock
        self.notchVisualExpanded = (initialDock == .notch && !initialCompact)
        self.alwaysOnTop = ud.object(forKey: Keys.alwaysOnTop) as? Bool ?? true
        self.isPositionLocked = ud.object(forKey: Keys.isPositionLocked) as? Bool ?? false
        let savedOpacity = ud.double(forKey: Keys.windowOpacity)
        self.windowOpacity = savedOpacity >= 0.65 ? savedOpacity : 0.98
        let savedInterval = ud.integer(forKey: Keys.refreshInterval)
        self.refreshIntervalSeconds = savedInterval >= 15 ? savedInterval : 60
        self.launchAtLogin = LaunchAtLoginManager.isEnabled

        // Load persisted source configuration
        let persisted = SourcesPersistence.load()
        self.disabledBuiltInIDs = Set(persisted.disabledBuiltInIDs)
        self.enabledDiscoveredIDs = Set(persisted.enabledDiscoveredIDs)
        self.customSources = persisted.customSources
        self.discoveredSources = collectors.discoverAdditionalCCSwitchProviders()

        startClockTicker()
        restartAutoRefresh()
    }

    // MARK: - Source Management

    var totalActiveSourceCount: Int {
        let builtIns = BuiltInSourceInfo.all.filter { !disabledBuiltInIDs.contains($0.id) }.count
        let disc = discoveredSources.filter { enabledDiscoveredIDs.contains($0.id) }.count
        let custom = customSources.filter(\.isEnabled).count
        return builtIns + disc + custom
    }

    func reloadDiscoveredSources() {
        discoveredSources = collectors.discoverAdditionalCCSwitchProviders()
    }

    func setBuiltInEnabled(_ id: String, enabled: Bool) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            if enabled {
                disabledBuiltInIDs.remove(id)
            } else {
                disabledBuiltInIDs.insert(id)
                removeProviderOptimistically(id: id)
            }
        }
        persistSources()
        if enabled { refreshNow(force: true) }
    }

    func setDiscoveredEnabled(_ id: String, enabled: Bool) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            if enabled {
                enabledDiscoveredIDs.insert(id)
            } else {
                enabledDiscoveredIDs.remove(id)
                removeProviderOptimistically(id: id)
            }
        }
        persistSources()
        if enabled { refreshNow(force: true) }
    }

    func addCustomSource(_ config: CustomSourceConfig) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            customSources.append(config)
        }
        persistSources()
        refreshNow(force: true)
    }

    func setCustomSourceEnabled(_ id: String, enabled: Bool) {
        guard let idx = customSources.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            customSources[idx].isEnabled = enabled
            if !enabled {
                removeProviderOptimistically(id: id)
            }
        }
        persistSources()
        if enabled { refreshNow(force: true) }
    }

    func deleteCustomSource(_ id: String) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            customSources.removeAll { $0.id == id }
            removeProviderOptimistically(id: id)
        }
        persistSources()
    }

    /// Quick hide/remove directly from a provider card context menu or button.
    func hideOrRemoveProvider(id: String) {
        if BuiltInSourceInfo.all.contains(where: { $0.id == id }) {
            setBuiltInEnabled(id, enabled: false)
        } else if id.hasPrefix("discovered:") {
            setDiscoveredEnabled(id, enabled: false)
        } else if customSources.contains(where: { $0.id == id }) {
            setCustomSourceEnabled(id, enabled: false)
        }
    }

    func isCustomSource(_ id: String) -> Bool {
        customSources.contains(where: { $0.id == id })
    }

    func testCustomSource(_ config: CustomSourceConfig) async -> (ok: Bool, summary: String) {
        await collectors.testCustomSource(config)
    }

    private func removeProviderOptimistically(id: String) {
        let filtered = snapshot.providers.filter { $0.id != id }
        snapshot = AggregatedSnapshot(providers: filtered, fetchedAt: snapshot.fetchedAt)
        onStatusBarChanged?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            self.onLayoutChanged?()
        }
    }

    private func persistSources() {
        let state = PersistedSourcesState(
            disabledBuiltInIDs: Array(disabledBuiltInIDs).sorted(),
            enabledDiscoveredIDs: Array(enabledDiscoveredIDs).sorted(),
            customSources: customSources
        )
        SourcesPersistence.save(state)
    }

    // MARK: - Fetching

    func refreshNow(force: Bool = false) {
        if isRefreshing && !force { return }
        isRefreshing = true
        let disabled = disabledBuiltInIDs
        let enabledDisc = discoveredSources.filter { enabledDiscoveredIDs.contains($0.id) }
        let customs = customSources

        Task {
            let result = await collectors.fetchAll(
                disabledBuiltInIDs: disabled,
                enabledDiscovered: enabledDisc,
                customSources: customs
            )
            self.snapshot = result
            self.nowTick = Date()
            self.isRefreshing = false
            self.onStatusBarChanged?()
            self.onLayoutChanged?()
        }
    }

    func toggleDisplayMode() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            displayMode = (displayMode == .remaining) ? .used : .remaining
        }
    }

    func toggleCompact() {
        setCompact(!isCompact, animated: true)
    }

    func setCompact(_ compact: Bool, animated: Bool = true) {
        guard isCompact != compact else { return }
        nextCompactChangeAnimated = animated
        isCompact = compact
    }

    func setNotchVisualExpanded(_ expanded: Bool, animated: Bool) {
        guard notchVisualExpanded != expanded else { return }
        if animated {
            let anim = expanded ? NotchMotion.openSpring : NotchMotion.closeSpring
            withAnimation(anim) {
                notchVisualExpanded = expanded
            }
        } else {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                notchVisualExpanded = expanded
            }
        }
    }

    func reportNotchExpandedHeight(_ height: CGFloat) {
        // Freeze measured height during collapse animation to prevent secondary layout jitter
        guard isNotchExpanded, notchVisualExpanded || measuredNotchExpandedHeight <= 100 else { return }
        let rounded = height.rounded(.up)
        guard rounded > 60, abs(rounded - measuredNotchExpandedHeight) >= 1 else { return }
        if isNotchExpanded && notchVisualExpanded {
            withAnimation(NotchMotion.heightAdjustSpring) {
                measuredNotchExpandedHeight = rounded
            }
        } else {
            measuredNotchExpandedHeight = rounded
        }
        if isNotchExpanded {
            onExpandedContentHeightChanged?(rounded)
        }
    }

    func estimatedNotchExpandedHeight(forBodyWidth bodyWidth: CGFloat) -> CGFloat {
        let barH = max(32, notchGeometry.barHeight)
        let count = max(1, max(snapshot.providers.count, totalActiveSourceCount))
        let isWide = bodyWidth >= NotchMotion.wideLayoutWidthThreshold
        if isWide {
            let cols = (count == 2 || count == 4) ? 2 : min(count, 3)
            let rows = Int(ceil(Double(count) / Double(max(1, cols))))
            return barH + 1 + 24 + CGFloat(rows) * 144 + CGFloat(max(0, rows - 1)) * 8
        } else {
            let cols = bodyWidth >= 390 ? min(count, 2) : 1
            let rows = Int(ceil(Double(count) / Double(max(1, cols))))
            let summaryH: CGFloat = 30
            return barH + 1 + summaryH + 22 + CGFloat(rows) * 124 + CGFloat(max(0, rows - 1)) * 8
        }
    }

    func resetPositions() {
        onResetPositions?()
    }

    func toggleProviderExpansion(_ id: String) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            if expandedProviderIDs.contains(id) {
                expandedProviderIDs.remove(id)
            } else {
                expandedProviderIDs.insert(id)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            self.onLayoutChanged?()
        }
    }

    func relativeUpdatedString() -> String {
        let sec = Int(nowTick.timeIntervalSince(snapshot.fetchedAt))
        if snapshot.providers.isEmpty && totalActiveSourceCount > 0 { return "同步中" }
        if sec < 15 { return "刚刚" }
        if sec < 60 { return "\(sec)s前" }
        let mins = sec / 60
        if mins < 60 { return "\(mins)m前" }
        return "\(mins / 60)h前"
    }

    var isCCSwitchInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Applications/CC Switch.app")
    }

    func openCCSwitch() {
        let appURL = URL(fileURLWithPath: "/Applications/CC Switch.app")
        guard FileManager.default.fileExists(atPath: appURL.path) else { return }
        NSWorkspace.shared.open(appURL)
    }

    private func startClockTicker() {
        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.nowTick = Date()
            }
        }
    }

    private func restartAutoRefresh() {
        refreshTask?.cancel()
        let interval = max(15, refreshIntervalSeconds)
        refreshTask = Task { [weak self] in
            guard let self else { return }
            self.refreshNow()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
                if Task.isCancelled { break }
                self.refreshNow()
            }
        }
    }
}

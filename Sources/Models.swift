import Foundation
import SwiftUI

enum QuotaDisplayMode: String, CaseIterable, Codable, Sendable {
    case remaining = "remaining"
    case used = "used"

    var label: String {
        switch self {
        case .remaining: return "剩余"
        case .used: return "已用"
        }
    }

    var overallTitle: String {
        switch self {
        case .remaining: return "综合可用"
        case .used: return "综合已用"
        }
    }
}

enum CompactDockMode: String, CaseIterable, Codable, Sendable {
    case notch = "notch"
    case floatingPill = "floatingPill"

    var label: String {
        switch self {
        case .notch: return "吸附刘海"
        case .floatingPill: return "自由胶囊"
        }
    }
}

struct NotchScreenGeometry: Equatable, Sendable {
    let hasPhysicalNotch: Bool
    let notchWidth: CGFloat
    let barHeight: CGFloat

    static let fallback = NotchScreenGeometry(
        hasPhysicalNotch: false,
        notchWidth: 0,
        barHeight: 30
    )
}

enum ProviderStatus: Equatable, Sendable {
    case online
    case stale
    case offline(String)

    var isOnline: Bool {
        switch self {
        case .online, .stale: return true
        case .offline: return false
        }
    }
}

enum HealthLevel: Sendable {
    case abundant
    case balanced
    case caution
    case critical

    static func from(usedPercent: Double) -> HealthLevel {
        switch usedPercent {
        case ..<35: return .abundant
        case 35..<68: return .balanced
        case 68..<86: return .caution
        default: return .critical
        }
    }

    var title: String {
        switch self {
        case .abundant: return "算力充裕"
        case .balanced: return "均衡运转"
        case .caution: return "留意配额"
        case .critical: return "接近上限"
        }
    }

    var color: Color {
        switch self {
        case .abundant: return Color(red: 0.16, green: 0.78, blue: 0.55)
        case .balanced: return Color(red: 0.25, green: 0.62, blue: 0.98)
        case .caution:  return Color(red: 0.96, green: 0.65, blue: 0.18)
        case .critical: return Color(red: 0.95, green: 0.34, blue: 0.36)
        }
    }
}

struct QuotaWindow: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let usedPercent: Double          // 0...100
    let detailText: String?          // e.g. "$9.41 / $20.00" or "剩余 5,745"
    let resetsAt: Date?
    let pausedUntil: Date?
    let isShortWindow: Bool

    var clampedUsed: Double {
        min(max(usedPercent, 0), 100)
    }

    var remainingPercent: Double {
        max(0, 100 - clampedUsed)
    }

    func displayPercent(for mode: QuotaDisplayMode) -> Double {
        mode == .remaining ? remainingPercent : clampedUsed
    }

    func formattedReset(now: Date = Date()) -> String? {
        if let paused = pausedUntil, paused > now {
            return "暂停至 \(Self.shortTimeString(paused))"
        }
        guard let reset = resetsAt, reset.timeIntervalSince1970 > 86400 else { return nil }
        let delta = reset.timeIntervalSince(now)
        if delta <= 0 {
            return "即将重置"
        }
        let totalMinutes = Int(delta / 60)
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return "\(days)天\(hours)时"
        } else if hours > 0 {
            return "\(hours)时\(mins)分"
        } else {
            return "\(max(1, mins))分"
        }
    }

    func shortResetString(now: Date = Date()) -> String? {
        if let paused = pausedUntil, paused > now {
            return "暂停"
        }
        guard let reset = resetsAt, reset.timeIntervalSince1970 > 86400 else { return nil }
        let delta = reset.timeIntervalSince(now)
        if delta <= 0 {
            return "0m"
        }
        let totalMinutes = Int(delta / 60)
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return "\(days)d"
        } else if hours > 0 {
            return "\(hours)h"
        } else {
            return "\(max(1, mins))m"
        }
    }

    private static func shortTimeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.timeZone = .current
        return f.string(from: date)
    }
}

struct SubAccountQuota: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let windows: [QuotaWindow]

    var fiveHourWindow: QuotaWindow? {
        windows.first(where: { $0.isShortWindow || $0.label.lowercased().contains("5h") })
            ?? windows.first
    }

    var sevenDayWindow: QuotaWindow? {
        if let explicit = windows.first(where: { !$0.isShortWindow || $0.label.lowercased().contains("7d") }) {
            return explicit
        }
        return windows.count > 1 ? windows[1] : nil
    }

    /// Ultra-compact label for the notch left wing (e.g. "node-01" -> "01", max 4 chars).
    var compactNotchLabel: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let stripped: String
        if lower.hasPrefix("node-") {
            stripped = String(trimmed.dropFirst(5))
        } else if lower.hasPrefix("acc-") {
            stripped = String(trimmed.dropFirst(4))
        } else if lower.hasPrefix("slot-") {
            stripped = String(trimmed.dropFirst(5))
        } else {
            stripped = trimmed
        }
        let candidate = stripped.isEmpty ? trimmed : stripped
        return String(candidate.prefix(4))
    }
}

struct AIProviderQuota: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let shortName: String
    let subtitle: String
    let accentHex: String
    let symbolName: String
    let status: ProviderStatus
    let windows: [QuotaWindow]
    let subAccounts: [SubAccountQuota]
    let badgeText: String?
    let updatedAt: Date?

    var fiveHourWindow: QuotaWindow? {
        windows.first(where: { $0.isShortWindow || $0.label.lowercased().contains("5h") })
            ?? windows.first
    }

    var sevenDayWindow: QuotaWindow? {
        if let explicit = windows.first(where: { !$0.isShortWindow || $0.label.lowercased().contains("7d") }) {
            return explicit
        }
        return windows.count > 1 ? windows[1] : nil
    }

    /// Effective pressure (highest window utilization, as that's the binding constraint).
    var effectiveUsedPercent: Double? {
        guard status.isOnline, !windows.isEmpty else { return nil }
        return windows.map(\.clampedUsed).max()
    }

    var shortWindowUsedPercent: Double? {
        guard status.isOnline else { return nil }
        return windows.first(where: { $0.isShortWindow })?.clampedUsed
    }

    func primaryDisplayPercent(for mode: QuotaDisplayMode) -> Double? {
        guard let used = effectiveUsedPercent else { return nil }
        return mode == .remaining ? max(0, 100 - used) : used
    }

    var accentColor: Color {
        Color(hex: accentHex)
    }
}

struct AggregatedSnapshot: Equatable, Sendable {
    let providers: [AIProviderQuota]
    let fetchedAt: Date

    var onlineProviders: [AIProviderQuota] {
        providers.filter { $0.status.isOnline && $0.effectiveUsedPercent != nil }
    }

    /// Average effective utilization across all online AI providers (0...100).
    var overallUsedPercent: Double {
        let vals = onlineProviders.compactMap(\.effectiveUsedPercent)
        guard !vals.isEmpty else { return 0 }
        return vals.reduce(0, +) / Double(vals.count)
    }

    var overallRemainingPercent: Double {
        max(0, 100 - overallUsedPercent)
    }

    func overallDisplayPercent(for mode: QuotaDisplayMode) -> Double {
        mode == .remaining ? overallRemainingPercent : overallUsedPercent
    }

    /// Average 5h short-window utilization across providers that have a 5h window.
    var shortWindowAverageUsed: Double? {
        let vals = onlineProviders.compactMap(\.shortWindowUsedPercent)
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / Double(vals.count)
    }

    /// The single tightest quota window across all providers.
    var tightestBottleneck: (provider: AIProviderQuota, window: QuotaWindow)? {
        var best: (AIProviderQuota, QuotaWindow)?
        for p in onlineProviders {
            for w in p.windows {
                if let cur = best {
                    if w.clampedUsed > cur.1.clampedUsed {
                        best = (p, w)
                    }
                } else {
                    best = (p, w)
                }
            }
        }
        return best
    }

    var healthLevel: HealthLevel {
        HealthLevel.from(usedPercent: overallUsedPercent)
    }

    static let empty = AggregatedSnapshot(providers: [], fetchedAt: Date())
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        } else {
            r = 0.4; g = 0.6; b = 0.9
        }
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Source Management & Custom Sources

struct BuiltInSourceInfo: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let shortName: String
    let description: String
    let accentHex: String
    let symbolName: String

    static let all: [BuiltInSourceInfo] = [
        BuiltInSourceInfo(id: "claude", name: "Claude", shortName: "CL", description: "环境变量 / CC Switch 用量接口", accentHex: "#D97757", symbolName: "sparkles"),
        BuiltInSourceInfo(id: "codex", name: "Codex", shortName: "CX", description: "OpenAI 官方接口 · ~/.codex 快照", accentHex: "#10A37F", symbolName: "cpu"),
        BuiltInSourceInfo(id: "agy", name: "Antigravity", shortName: "AG", description: "本地 ~/.cc-switch/agy_accounts.json", accentHex: "#4F8BFF", symbolName: "wand.and.stars")
    ]
}

struct DiscoveredCCSwitchSource: Identifiable, Equatable, Sendable {
    let id: String              // "discovered:<app_type>:<provider_id>"
    let appType: String
    let providerId: String
    let name: String
    let shortName: String
    let endpointPreview: String
    let accentHex: String
}

enum CustomSourceKind: String, CaseIterable, Codable, Sendable {
    case httpAPI = "http"
    case localJSONFile = "file"

    var label: String {
        switch self {
        case .httpAPI: return "HTTP 接口"
        case .localJSONFile: return "本地 JSON"
        }
    }
}

enum CustomParseMode: String, CaseIterable, Codable, Sendable {
    case autoDetect = "auto"
    case percentField = "percent"
    case ratioFields = "ratio"

    var label: String {
        switch self {
        case .autoDetect: return "智能识别"
        case .percentField: return "百分比路径"
        case .ratioFields: return "数值 / 总额"
        }
    }
}

struct CustomSourceConfig: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var name: String
    var shortName: String
    var accentHex: String
    var kind: CustomSourceKind
    var endpoint: String
    var bearerToken: String
    var parseMode: CustomParseMode
    var primaryFieldPath: String
    var totalFieldPath: String
    var valueIsRemaining: Bool
    var unitLabel: String
    var isEnabled: Bool

    static let paletteHexes: [String] = [
        "#F59E0B", "#EC4899", "#14B8A6", "#6366F1", "#EF4444", "#22C55E"
    ]
}

struct PersistedSourcesState: Codable, Sendable {
    var disabledBuiltInIDs: [String]
    var enabledDiscoveredIDs: [String]
    var customSources: [CustomSourceConfig]

    static let empty = PersistedSourcesState(disabledBuiltInIDs: [], enabledDiscoveredIDs: [], customSources: [])
}

enum SourcesPersistence {
    private static var fileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("CCPulse", isDirectory: true)
            .appendingPathComponent("sources.json")
    }

    static func load() -> PersistedSourcesState {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(PersistedSourcesState.self, from: data) else {
            return .empty
        }
        return decoded
    }

    static func save(_ state: PersistedSourcesState) {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(state) {
            try? data.write(to: fileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
    }
}


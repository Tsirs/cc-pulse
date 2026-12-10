import Foundation
import SQLite3

struct QuotaCollectors: Sendable {
    private let homeDir: String
    private let ccSwitchDir: String

    init() {
        self.homeDir = NSHomeDirectory()
        self.ccSwitchDir = (self.homeDir as NSString).appendingPathComponent(".cc-switch")
    }

    func readDefaultDisplayMode() -> QuotaDisplayMode {
        let path = (ccSwitchDir as NSString).appendingPathComponent("settings.json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let val = obj["quotaDisplay"] as? String,
              let mode = QuotaDisplayMode(rawValue: val) else {
            return .remaining
        }
        return mode
    }

    func fetchAll(
        disabledBuiltInIDs: Set<String> = [],
        enabledDiscovered: [DiscoveredCCSwitchSource] = [],
        customSources: [CustomSourceConfig] = []
    ) async -> AggregatedSnapshot {
        var tasks: [(Int, @Sendable () async -> AIProviderQuota)] = []
        var order = 0

        if !disabledBuiltInIDs.contains("claude") {
            let idx = order; order += 1
            tasks.append((idx, { await self.fetchClaude() }))
        }
        if !disabledBuiltInIDs.contains("codex") {
            let idx = order; order += 1
            tasks.append((idx, { await self.fetchCodex() }))
        }
        if !disabledBuiltInIDs.contains("agy") {
            let idx = order; order += 1
            tasks.append((idx, { await self.fetchAgy() }))
        }

        for disc in enabledDiscovered {
            let idx = order; order += 1
            tasks.append((idx, { await self.fetchDiscoveredProvider(disc) }))
        }

        for custom in customSources where custom.isEnabled {
            let idx = order; order += 1
            tasks.append((idx, { await self.fetchCustomSource(custom) }))
        }

        let results: [(Int, AIProviderQuota)] = await withTaskGroup(of: (Int, AIProviderQuota).self) { group in
            for (idx, work) in tasks {
                group.addTask { (idx, await work()) }
            }
            var collected: [(Int, AIProviderQuota)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        return AggregatedSnapshot(providers: results.map(\.1), fetchedAt: Date())
    }

    // MARK: - 1. Claude (Env CCPULSE_CLAUDE_USAGE_URL or active CC Switch usage_script)

    private func fetchClaude() async -> AIProviderQuota {
        let accent = "#D97757"
        let symbol = "sparkles"
        let resolved = resolveClaudeUsageEndpoint()
        let subtitleBase = resolved.providerName.isEmpty ? "Claude" : resolved.providerName

        guard let endpointStr = resolved.url,
              !endpointStr.isEmpty,
              let url = URL(string: endpointStr) else {
            return offlineProvider(
                id: "claude", name: "Claude", shortName: "CL",
                subtitle: "环境变量 / CC Switch", accent: accent, symbol: symbol,
                reason: "未配置用量接口"
            )
        }

        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("cc-pulse/1.0", forHTTPHeaderField: "User-Agent")
        if !resolved.apiKey.isEmpty {
            let headerVal = resolved.apiKey.lowercased().hasPrefix("bearer ")
                ? resolved.apiKey
                : "Bearer \(resolved.apiKey)"
            req.setValue(headerVal, forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return offlineProvider(id: "claude", name: "Claude", shortName: "CL", subtitle: subtitleBase, accent: accent, symbol: symbol, reason: "HTTP \(http.statusCode)")
            }
            let rawJSON = try JSONSerialization.jsonObject(with: data)
            guard let json = rawJSON as? [String: Any] else {
                return offlineProvider(id: "claude", name: "Claude", shortName: "CL", subtitle: subtitleBase, accent: accent, symbol: symbol, reason: "响应格式异常")
            }

            // Multi-account payload: { accounts: [{ label, five_hour, seven_day }] }
            if let accounts = json["accounts"] as? [[String: Any]], !accounts.isEmpty {
                var subAccounts: [SubAccountQuota] = []
                var fiveHourValues: [Double] = []
                var sevenDayValues: [Double] = []
                var earliestFiveReset: Date?
                var earliestSevenReset: Date?
                var anyPausedUntil: Date?

                for (idx, acc) in accounts.enumerated() {
                    let label = (acc["label"] as? String) ?? "账号 \(idx + 1)"
                    var accWindows: [QuotaWindow] = []

                    if let fh = acc["five_hour"] as? [String: Any], let util = asDouble(fh["utilization"]) {
                        let reset = parseFlexibleDate(fh["resets_at"])
                        let paused = parseFlexibleDate(fh["paused_until"])
                        fiveHourValues.append(util)
                        if let r = reset, earliestFiveReset == nil || r < earliestFiveReset! { earliestFiveReset = r }
                        if let p = paused, p > Date() { anyPausedUntil = p }
                        accWindows.append(QuotaWindow(
                            id: "claude-\(label)-5h", label: "5h",
                            usedPercent: util, detailText: nil,
                            resetsAt: reset, pausedUntil: paused, isShortWindow: true
                        ))
                    }
                    if let sd = acc["seven_day"] as? [String: Any], let util = asDouble(sd["utilization"]) {
                        let reset = parseFlexibleDate(sd["resets_at"])
                        let paused = parseFlexibleDate(sd["paused_until"])
                        sevenDayValues.append(util)
                        if let r = reset, earliestSevenReset == nil || r < earliestSevenReset! { earliestSevenReset = r }
                        if let p = paused, p > Date() { anyPausedUntil = p }
                        accWindows.append(QuotaWindow(
                            id: "claude-\(label)-7d", label: "7d",
                            usedPercent: util, detailText: nil,
                            resetsAt: reset, pausedUntil: paused, isShortWindow: false
                        ))
                    }
                    subAccounts.append(SubAccountQuota(id: "claude-sub-\(label)", label: label, windows: accWindows))
                }

                var aggWindows: [QuotaWindow] = []
                if !fiveHourValues.isEmpty {
                    let avg5 = fiveHourValues.reduce(0, +) / Double(fiveHourValues.count)
                    aggWindows.append(QuotaWindow(
                        id: "claude-agg-5h", label: "5h",
                        usedPercent: avg5, detailText: nil,
                        resetsAt: earliestFiveReset, pausedUntil: anyPausedUntil, isShortWindow: true
                    ))
                }
                if !sevenDayValues.isEmpty {
                    let avg7 = sevenDayValues.reduce(0, +) / Double(sevenDayValues.count)
                    aggWindows.append(QuotaWindow(
                        id: "claude-agg-7d", label: "7d",
                        usedPercent: avg7, detailText: nil,
                        resetsAt: earliestSevenReset, pausedUntil: anyPausedUntil, isShortWindow: false
                    ))
                }

                return AIProviderQuota(
                    id: "claude", name: "Claude", shortName: "CL",
                    subtitle: "\(subtitleBase) · \(accounts.count) 账号",
                    accentHex: accent, symbolName: symbol,
                    status: .online, windows: aggWindows, subAccounts: subAccounts,
                    badgeText: "\(accounts.count) 节点", updatedAt: Date()
                )
            }

            // Single-account dual-window payload
            var singleWindows: [QuotaWindow] = []
            if let fh = json["five_hour"] as? [String: Any], let util = asDouble(fh["utilization"]) {
                singleWindows.append(QuotaWindow(
                    id: "claude-5h", label: "5h", usedPercent: util, detailText: nil,
                    resetsAt: parseFlexibleDate(fh["resets_at"]),
                    pausedUntil: parseFlexibleDate(fh["paused_until"]),
                    isShortWindow: true
                ))
            }
            if let sd = json["seven_day"] as? [String: Any], let util = asDouble(sd["utilization"]) {
                singleWindows.append(QuotaWindow(
                    id: "claude-7d", label: "7d", usedPercent: util, detailText: nil,
                    resetsAt: parseFlexibleDate(sd["resets_at"]),
                    pausedUntil: parseFlexibleDate(sd["paused_until"]),
                    isShortWindow: false
                ))
            }
            if !singleWindows.isEmpty {
                return AIProviderQuota(
                    id: "claude", name: "Claude", shortName: "CL",
                    subtitle: subtitleBase, accentHex: accent, symbolName: symbol,
                    status: .online, windows: singleWindows, subAccounts: [],
                    badgeText: nil, updatedAt: Date()
                )
            }

            // Generic JSON fallback (e.g. OneAPI / NewAPI / balance / percentage)
            if let parsed = autoParseQuotaJSON(json: rawJSON, idPrefix: "claude", unitHint: "USD") {
                return AIProviderQuota(
                    id: "claude", name: "Claude", shortName: "CL",
                    subtitle: parsed.subtitle ?? subtitleBase,
                    accentHex: accent, symbolName: symbol,
                    status: .online, windows: parsed.windows, subAccounts: [],
                    badgeText: parsed.badge, updatedAt: Date()
                )
            }

            return offlineProvider(id: "claude", name: "Claude", shortName: "CL", subtitle: subtitleBase, accent: accent, symbol: symbol, reason: "无可用配额字段")
        } catch {
            return offlineProvider(id: "claude", name: "Claude", shortName: "CL", subtitle: subtitleBase, accent: accent, symbol: symbol, reason: "接口未响应")
        }
    }

    private func resolveClaudeUsageEndpoint() -> (url: String?, providerName: String, apiKey: String) {
        let env = ProcessInfo.processInfo.environment
        let activeCCSwitch = readActiveClaudeProviderFromCCSwitch()

        if let envURL = env["CCPULSE_CLAUDE_USAGE_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envURL.isEmpty {
            let envKey = env["CCPULSE_CLAUDE_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let envName = env["CCPULSE_CLAUDE_NAME"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedName = !envName.isEmpty ? envName : (activeCCSwitch.name.isEmpty ? "Custom Endpoint" : activeCCSwitch.name)
            let resolvedKey = !envKey.isEmpty ? envKey : activeCCSwitch.apiKey
            return (envURL, resolvedName, resolvedKey)
        }

        if let ccURL = activeCCSwitch.usageURL, !ccURL.isEmpty {
            return (ccURL, activeCCSwitch.name, activeCCSwitch.apiKey)
        }

        return (nil, activeCCSwitch.name, activeCCSwitch.apiKey)
    }

    private func readActiveClaudeProviderFromCCSwitch() -> (name: String, apiKey: String, usageURL: String?) {
        let dbPath = (ccSwitchDir as NSString).appendingPathComponent("cc-switch.db")
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return ("", "", nil)
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT name, settings_config, meta FROM providers WHERE app_type = 'claude' AND is_current = 1 LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return ("", "", nil)
        }
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW else {
            return ("", "", nil)
        }

        let name = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
        let cfgStr = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
        let metaStr = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""

        var fallbackKey = ""
        if let data = cfgStr.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let env = obj["env"] as? [String: Any] {
            fallbackKey = (env["ANTHROPIC_AUTH_TOKEN"] as? String)
                ?? (env["ANTHROPIC_API_KEY"] as? String)
                ?? ""
        }

        if let metaData = metaStr.data(using: .utf8),
           let meta = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any],
           let us = meta["usage_script"] as? [String: Any],
           let code = us["code"] as? String,
           let resolved = resolveUsageScriptEndpoint(code: code, usageScript: us, settingsConfig: cfgStr) {
            return (name, resolved.apiKey.isEmpty ? fallbackKey : resolved.apiKey, resolved.url)
        }

        return (name, fallbackKey, nil)
    }

    // MARK: - 2. Codex Official (chatgpt.com wham/usage + ~/.codex/sessions fallback)

    private func fetchCodex() async -> AIProviderQuota {
        let accent = "#10A37F"
        let symbol = "cpu"
        let authPath = (homeDir as NSString).appendingPathComponent(".codex/auth.json")

        if let data = try? Data(contentsOf: URL(fileURLWithPath: authPath)),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let tokens = obj["tokens"] as? [String: Any],
           let accessToken = tokens["access_token"] as? String,
           !accessToken.isEmpty {

            if let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") {
                var req = URLRequest(url: url, timeoutInterval: 10)
                req.httpMethod = "GET"
                req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                req.setValue("codex_cli_rs/0.1.0", forHTTPHeaderField: "User-Agent")
                if let accountId = tokens["account_id"] as? String, !accountId.isEmpty {
                    req.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-Id")
                }

                if let (respData, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                   let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
                   let rl = json["rate_limit"] as? [String: Any] {

                    let planRaw = (json["plan_type"] as? String) ?? "official"
                    let planLabel = planRaw.capitalized
                    var windows: [QuotaWindow] = []

                    if let pw = rl["primary_window"] as? [String: Any], let pct = asDouble(pw["used_percent"]) {
                        windows.append(QuotaWindow(
                            id: "codex-5h", label: "5h",
                            usedPercent: pct, detailText: nil,
                            resetsAt: parseFlexibleDate(pw["reset_at"]),
                            pausedUntil: nil, isShortWindow: true
                        ))
                    }
                    if let sw = rl["secondary_window"] as? [String: Any], let pct = asDouble(sw["used_percent"]) {
                        windows.append(QuotaWindow(
                            id: "codex-7d", label: "7d",
                            usedPercent: pct, detailText: nil,
                            resetsAt: parseFlexibleDate(sw["reset_at"]),
                            pausedUntil: nil, isShortWindow: false
                        ))
                    }

                    if !windows.isEmpty {
                        return AIProviderQuota(
                            id: "codex", name: "Codex", shortName: "CX",
                            subtitle: "OpenAI Official",
                            accentHex: accent, symbolName: symbol,
                            status: .online, windows: windows, subAccounts: [],
                            badgeText: planLabel, updatedAt: Date()
                        )
                    }
                }
            }
        }

        // Fallback: latest local session file rate_limits
        if let fallback = readCodexSessionFallback(accent: accent, symbol: symbol) {
            return fallback
        }

        return offlineProvider(id: "codex", name: "Codex", shortName: "CX", subtitle: "OpenAI Official", accent: accent, symbol: symbol, reason: "暂无法获取配额")
    }

    private func readCodexSessionFallback(accent: String, symbol: String) -> AIProviderQuota? {
        let sessionsRoot = (homeDir as NSString).appendingPathComponent(".codex/sessions")
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(atPath: sessionsRoot) else { return nil }

        var candidates: [(path: String, mtime: Date)] = []
        while let rel = enumerator.nextObject() as? String {
            if rel.hasSuffix(".jsonl") {
                let full = (sessionsRoot as NSString).appendingPathComponent(rel)
                if let attrs = try? fm.attributesOfItem(atPath: full),
                   let mtime = attrs[.modificationDate] as? Date {
                    candidates.append((full, mtime))
                }
            }
        }
        candidates.sort { $0.mtime > $1.mtime }

        for item in candidates.prefix(5) {
            guard let text = try? String(contentsOfFile: item.path, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n").reversed() {
                guard line.contains("rate_limits"),
                      let lineData = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }
                let payload = obj["payload"] as? [String: Any]
                let rl = (payload?["rate_limits"] as? [String: Any]) ?? (obj["rate_limits"] as? [String: Any])
                guard let rl else { continue }

                var windows: [QuotaWindow] = []
                if let p = rl["primary"] as? [String: Any], let pct = asDouble(p["used_percent"]) {
                    windows.append(QuotaWindow(
                        id: "codex-5h", label: "5h", usedPercent: pct, detailText: nil,
                        resetsAt: parseFlexibleDate(p["resets_at"]), pausedUntil: nil, isShortWindow: true
                    ))
                }
                if let s = rl["secondary"] as? [String: Any], let pct = asDouble(s["used_percent"]) {
                    windows.append(QuotaWindow(
                        id: "codex-7d", label: "7d", usedPercent: pct, detailText: nil,
                        resetsAt: parseFlexibleDate(s["resets_at"]), pausedUntil: nil, isShortWindow: false
                    ))
                }
                if !windows.isEmpty {
                    return AIProviderQuota(
                        id: "codex", name: "Codex", shortName: "CX",
                        subtitle: "OpenAI Official (本地快照)",
                        accentHex: accent, symbolName: symbol,
                        status: .stale, windows: windows, subAccounts: [],
                        badgeText: "快照", updatedAt: item.mtime
                    )
                }
            }
        }
        return nil
    }

    // MARK: - 3. Antigravity / AGY (~/.cc-switch/agy_accounts.json)

    private func fetchAgy() async -> AIProviderQuota {
        let accent = "#4F8BFF"
        let symbol = "wand.and.stars"
        let path = (ccSwitchDir as NSString).appendingPathComponent("agy_accounts.json")

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accounts = root["accounts"] as? [String: Any] else {
            return offlineProvider(id: "agy", name: "Antigravity", shortName: "AG", subtitle: "Google Official", accent: accent, symbol: symbol, reason: "未找到账户数据")
        }

        // Pick account with latest last_quota.queriedAt
        var bestAccount: [String: Any]?
        var bestQueried: Double = -1
        for val in accounts.values {
            guard let acc = val as? [String: Any],
                  let lq = acc["last_quota"] as? [String: Any],
                  (lq["success"] as? Bool) == true else { continue }
            let qAt = asDouble(lq["queriedAt"]) ?? 0
            if qAt >= bestQueried {
                bestQueried = qAt
                bestAccount = acc
            }
        }

        guard let acc = bestAccount,
              let lq = acc["last_quota"] as? [String: Any],
              let tiers = lq["tiers"] as? [[String: Any]] else {
            return offlineProvider(id: "agy", name: "Antigravity", shortName: "AG", subtitle: "Google Official", accent: accent, symbol: symbol, reason: "暂无额度记录")
        }

        let accName = (acc["name"] as? String) ?? "Google Official"
        var primaryWindows: [QuotaWindow] = []
        var thirdPartyWindows: [QuotaWindow] = []

        for tier in tiers {
            guard let tName = tier["name"] as? String, let util = asDouble(tier["utilization"]) else { continue }
            let reset = parseFlexibleDate(tier["resetsAt"])
            switch tName {
            case "agy_gemini_five_hour":
                primaryWindows.append(QuotaWindow(
                    id: "agy-g5h", label: "5h", usedPercent: util, detailText: nil,
                    resetsAt: reset, pausedUntil: nil, isShortWindow: true
                ))
            case "agy_gemini_weekly":
                primaryWindows.append(QuotaWindow(
                    id: "agy-g7d", label: "7d", usedPercent: util, detailText: nil,
                    resetsAt: reset, pausedUntil: nil, isShortWindow: false
                ))
            case "agy_third_party_five_hour":
                thirdPartyWindows.append(QuotaWindow(
                    id: "agy-3p5h", label: "3P 5h", usedPercent: util, detailText: nil,
                    resetsAt: reset, pausedUntil: nil, isShortWindow: true
                ))
            case "agy_third_party_weekly":
                thirdPartyWindows.append(QuotaWindow(
                    id: "agy-3p7d", label: "3P 7d", usedPercent: util, detailText: nil,
                    resetsAt: reset, pausedUntil: nil, isShortWindow: false
                ))
            default:
                break
            }
        }

        var subAccounts: [SubAccountQuota] = []
        if !thirdPartyWindows.isEmpty {
            subAccounts.append(SubAccountQuota(id: "agy-3p", label: "第三方模型 (3P)", windows: thirdPartyWindows))
        }

        let queriedDate = parseFlexibleDate(lq["queriedAt"])
        return AIProviderQuota(
            id: "agy", name: "Antigravity", shortName: "AG",
            subtitle: "Gemini · \(accName)",
            accentHex: accent, symbolName: symbol,
            status: .online, windows: primaryWindows, subAccounts: subAccounts,
            badgeText: "Gemini", updatedAt: queriedDate
        )
    }

    // MARK: - 4. Discover Additional Providers from CC Switch DB

    func discoverAdditionalCCSwitchProviders() -> [DiscoveredCCSwitchSource] {
        let dbPath = (ccSwitchDir as NSString).appendingPathComponent("cc-switch.db")
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return []
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT id, app_type, name, settings_config, meta, is_current FROM providers ORDER BY app_type, sort_index"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var results: [DiscoveredCCSwitchSource] = []
        var seenURLKeys: Set<String> = []
        let palette = ["#F59E0B", "#EC4899", "#14B8A6", "#6366F1", "#22C55E"]
        var colorIdx = 0

        while sqlite3_step(stmt) == SQLITE_ROW {
            let pid = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            let appType = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let name = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            let cfgStr = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
            let metaStr = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
            let isCurrent = sqlite3_column_int(stmt, 5) == 1

            // Skip the active Claude provider already handled by the built-in Claude collector
            if appType == "claude" && isCurrent {
                continue
            }

            guard let metaData = metaStr.data(using: .utf8),
                  let meta = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any],
                  let us = meta["usage_script"] as? [String: Any],
                  let code = us["code"] as? String,
                  !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }

            guard let resolved = resolveUsageScriptEndpoint(code: code, usageScript: us, settingsConfig: cfgStr) else {
                continue
            }

            let dedupKey = "\(name)|\(resolved.url)"
            guard !seenURLKeys.contains(dedupKey) else { continue }
            seenURLKeys.insert(dedupKey)

            let short = makeShortName(name)
            let accent = palette[colorIdx % palette.count]
            colorIdx += 1

            results.append(DiscoveredCCSwitchSource(
                id: "discovered:\(appType):\(pid)",
                appType: appType,
                providerId: pid,
                name: name,
                shortName: short,
                endpointPreview: resolved.url,
                accentHex: accent
            ))
        }

        return results
    }

    private func fetchDiscoveredProvider(_ src: DiscoveredCCSwitchSource) async -> AIProviderQuota {
        let symbol = "server.rack"
        guard let resolved = lookupDiscoveredCredentials(appType: src.appType, providerId: src.providerId),
              let url = URL(string: resolved.url) else {
            return offlineProvider(
                id: src.id, name: src.name, shortName: src.shortName,
                subtitle: "CC Switch (\(src.appType))", accent: src.accentHex,
                symbol: symbol, reason: "未解析出查询地址"
            )
        }

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("cc-switch/1.0", forHTTPHeaderField: "User-Agent")
        if !resolved.apiKey.isEmpty {
            req.setValue("Bearer \(resolved.apiKey)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return offlineProvider(
                    id: src.id, name: src.name, shortName: src.shortName,
                    subtitle: "CC Switch (\(src.appType))", accent: src.accentHex,
                    symbol: symbol, reason: "HTTP \(http.statusCode)"
                )
            }
            let json = try JSONSerialization.jsonObject(with: data)
            if let parsed = autoParseQuotaJSON(json: json, idPrefix: src.id, unitHint: "USD") {
                return AIProviderQuota(
                    id: src.id, name: src.name, shortName: src.shortName,
                    subtitle: parsed.subtitle ?? "CC Switch · \(src.appType)",
                    accentHex: src.accentHex, symbolName: symbol,
                    status: .online, windows: parsed.windows, subAccounts: [],
                    badgeText: parsed.badge ?? src.appType, updatedAt: Date()
                )
            }
            return offlineProvider(
                id: src.id, name: src.name, shortName: src.shortName,
                subtitle: "CC Switch (\(src.appType))", accent: src.accentHex,
                symbol: symbol, reason: "未识别额度字段"
            )
        } catch {
            return offlineProvider(
                id: src.id, name: src.name, shortName: src.shortName,
                subtitle: "CC Switch (\(src.appType))", accent: src.accentHex,
                symbol: symbol, reason: "请求超时或失败"
            )
        }
    }

    private func lookupDiscoveredCredentials(appType: String, providerId: String) -> (url: String, apiKey: String)? {
        let dbPath = (ccSwitchDir as NSString).appendingPathComponent("cc-switch.db")
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { return nil }
        defer { sqlite3_close(db) }

        let sql = "SELECT settings_config, meta FROM providers WHERE app_type = ? AND id = ? LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, (appType as NSString).utf8String, -1, nil)
        sqlite3_bind_text(stmt, 2, (providerId as NSString).utf8String, -1, nil)

        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let cfgStr = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
        let metaStr = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
        guard let metaData = metaStr.data(using: .utf8),
              let meta = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any],
              let us = meta["usage_script"] as? [String: Any],
              let code = us["code"] as? String else { return nil }

        return resolveUsageScriptEndpoint(code: code, usageScript: us, settingsConfig: cfgStr)
    }

    private func resolveUsageScriptEndpoint(
        code: String, usageScript: [String: Any], settingsConfig: String
    ) -> (url: String, apiKey: String)? {
        // Extract url: "..." from usage_script JS
        guard let regex = try? NSRegularExpression(pattern: #"url\s*:\s*["']([^"']+)["']"#),
              let match = regex.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)),
              let range = Range(match.range(at: 1), in: code) else {
            return nil
        }
        var urlStr = String(code[range])

        var baseUrl = (usageScript["baseUrl"] as? String) ?? ""
        var apiKey = (usageScript["apiKey"] as? String) ?? ""

        if let data = settingsConfig.data(using: .utf8),
           let cfg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let env = cfg["env"] as? [String: Any] {
                if baseUrl.isEmpty {
                    baseUrl = (env["ANTHROPIC_BASE_URL"] as? String)
                        ?? (env["OPENAI_BASE_URL"] as? String) ?? ""
                }
                if apiKey.isEmpty {
                    apiKey = (env["ANTHROPIC_AUTH_TOKEN"] as? String)
                        ?? (env["ANTHROPIC_API_KEY"] as? String)
                        ?? (env["OPENAI_API_KEY"] as? String) ?? ""
                }
            }
            if let auth = cfg["auth"] as? [String: Any], apiKey.isEmpty {
                apiKey = (auth["OPENAI_API_KEY"] as? String) ?? ""
            }
            if let toml = cfg["config"] as? String, baseUrl.isEmpty {
                if let r = try? NSRegularExpression(pattern: #"base_url\s*=\s*"([^"]+)""#),
                   let m = r.firstMatch(in: toml, range: NSRange(toml.startIndex..., in: toml)),
                   let rr = Range(m.range(at: 1), in: toml) {
                    baseUrl = String(toml[rr])
                }
            }
        }

        let cleanBase = baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        urlStr = urlStr.replacingOccurrences(of: "{{baseUrl}}", with: cleanBase)
        urlStr = urlStr.replacingOccurrences(of: "{{apiKey}}", with: apiKey)
        if urlStr.contains("{{") || !urlStr.hasPrefix("http") {
            return nil
        }
        return (urlStr, apiKey)
    }

    // MARK: - 5. Custom User-Added Data Sources (HTTP API or Local JSON File)

    func fetchCustomSource(_ config: CustomSourceConfig) async -> AIProviderQuota {
        let symbol = config.kind == .httpAPI ? "network" : "doc.text"
        let short = config.shortName.isEmpty ? makeShortName(config.name) : config.shortName
        let subtitleFallback = config.kind == .httpAPI ? "自定义接口" : "本地 JSON"

        do {
            let data = try await loadRawData(for: config)
            let json = try JSONSerialization.jsonObject(with: data)

            switch config.parseMode {
            case .autoDetect:
                if let parsed = autoParseQuotaJSON(json: json, idPrefix: config.id, unitHint: config.unitLabel) {
                    return AIProviderQuota(
                        id: config.id, name: config.name, shortName: short,
                        subtitle: parsed.subtitle ?? subtitleFallback,
                        accentHex: config.accentHex, symbolName: symbol,
                        status: .online, windows: parsed.windows, subAccounts: [],
                        badgeText: parsed.badge ?? "自定义", updatedAt: Date()
                    )
                }
                return offlineProvider(
                    id: config.id, name: config.name, shortName: short,
                    subtitle: subtitleFallback, accent: config.accentHex,
                    symbol: symbol, reason: "未能自动识别字段"
                )

            case .percentField:
                let path = config.primaryFieldPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty, let rawVal = extractDouble(at: path, in: json) else {
                    return offlineProvider(
                        id: config.id, name: config.name, shortName: short,
                        subtitle: subtitleFallback, accent: config.accentHex,
                        symbol: symbol, reason: "未找到字段 \(path)"
                    )
                }
                let pct = rawVal <= 1.0 && rawVal > 0 ? rawVal * 100.0 : rawVal
                let usedPct = config.valueIsRemaining ? max(0, 100 - pct) : pct
                let w = QuotaWindow(
                    id: "\(config.id)-pct", label: config.unitLabel.isEmpty ? "配额" : config.unitLabel,
                    usedPercent: usedPct, detailText: nil,
                    resetsAt: nil, pausedUntil: nil, isShortWindow: false
                )
                return AIProviderQuota(
                    id: config.id, name: config.name, shortName: short,
                    subtitle: subtitleFallback, accentHex: config.accentHex, symbolName: symbol,
                    status: .online, windows: [w], subAccounts: [],
                    badgeText: "自定义", updatedAt: Date()
                )

            case .ratioFields:
                let p1 = config.primaryFieldPath.trimmingCharacters(in: .whitespacesAndNewlines)
                let p2 = config.totalFieldPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !p1.isEmpty, !p2.isEmpty,
                      let v1 = extractDouble(at: p1, in: json),
                      let total = extractDouble(at: p2, in: json),
                      total > 0 else {
                    return offlineProvider(
                        id: config.id, name: config.name, shortName: short,
                        subtitle: subtitleFallback, accent: config.accentHex,
                        symbol: symbol, reason: "未找到数值/总额字段"
                    )
                }
                let usedVal = config.valueIsRemaining ? max(0, total - v1) : v1
                let remVal = config.valueIsRemaining ? v1 : max(0, total - v1)
                let usedPct = min(100, max(0, (usedVal / total) * 100.0))
                let unit = config.unitLabel.isEmpty ? "" : " \(config.unitLabel)"
                let fmtRem = formatCompactDecimal(remVal)
                let fmtTot = formatCompactDecimal(total)
                let detail = "余 \(fmtRem) / \(fmtTot)\(unit)"
                let w = QuotaWindow(
                    id: "\(config.id)-ratio", label: config.unitLabel.isEmpty ? "额度" : config.unitLabel,
                    usedPercent: usedPct, detailText: detail,
                    resetsAt: nil, pausedUntil: nil, isShortWindow: false
                )
                return AIProviderQuota(
                    id: config.id, name: config.name, shortName: short,
                    subtitle: detail, accentHex: config.accentHex, symbolName: symbol,
                    status: .online, windows: [w], subAccounts: [],
                    badgeText: "余 \(fmtRem)", updatedAt: Date()
                )
            }
        } catch {
            return offlineProvider(
                id: config.id, name: config.name, shortName: short,
                subtitle: subtitleFallback, accent: config.accentHex,
                symbol: symbol, reason: error.localizedDescription.prefix(24).description
            )
        }
    }

    func testCustomSource(_ config: CustomSourceConfig) async -> (ok: Bool, summary: String) {
        let result = await fetchCustomSource(config)
        if result.status.isOnline, let pct = result.effectiveUsedPercent {
            let rem = max(0, 100 - pct)
            return (true, String(format: "连接成功 · 已用 %.1f%% / 剩余 %.1f%%", pct, rem))
        }
        if case .offline(let reason) = result.status {
            return (false, "失败：\(reason)")
        }
        return (false, "无法解析返回数据")
    }

    private func loadRawData(for config: CustomSourceConfig) async throws -> Data {
        let endpoint = config.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        switch config.kind {
        case .localJSONFile:
            let expanded = (endpoint as NSString).expandingTildeInPath
            return try Data(contentsOf: URL(fileURLWithPath: expanded))
        case .httpAPI:
            guard let url = URL(string: endpoint) else {
                throw URLError(.badURL)
            }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.httpMethod = "GET"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("cc-pulse/1.0", forHTTPHeaderField: "User-Agent")
            let tok = config.bearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tok.isEmpty {
                let headerVal = tok.lowercased().hasPrefix("bearer ") ? tok : "Bearer \(tok)"
                req.setValue(headerVal, forHTTPHeaderField: "Authorization")
            }
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NSError(domain: "CCPulse", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
            }
            return data
        }
    }

    private func autoParseQuotaJSON(
        json: Any, idPrefix: String, unitHint: String
    ) -> (windows: [QuotaWindow], subtitle: String?, badge: String?)? {
        guard let root = json as? [String: Any] else { return nil }

        // 1. OneAPI / NewAPI shape: { data: { quota, used_quota } }
        if let d = root["data"] as? [String: Any],
           let q = asDouble(d["quota"]),
           let uq = asDouble(d["used_quota"]) {
            let remUsd = q / 500_000.0
            let usedUsd = uq / 500_000.0
            let totUsd = max(0.01, remUsd + usedUsd)
            let pct = min(100, max(0, (usedUsd / totUsd) * 100.0))
            let w = QuotaWindow(
                id: "\(idPrefix)-oneapi", label: "余额", usedPercent: pct,
                detailText: String(format: "余 $%.2f / $%.2f", remUsd, totUsd),
                resetsAt: nil, pausedUntil: nil, isShortWindow: false
            )
            return ([w], String(format: "总额 $%.2f · 已用 $%.2f", totUsd, usedUsd), String(format: "余 $%.2f", remUsd))
        }

        // 2. Dual-window 5h / 7d shape (five_hour.utilization / seven_day.utilization)
        var dual: [QuotaWindow] = []
        if let fh = root["five_hour"] as? [String: Any], let u = asDouble(fh["utilization"]) {
            dual.append(QuotaWindow(
                id: "\(idPrefix)-5h", label: "5h", usedPercent: u, detailText: nil,
                resetsAt: parseFlexibleDate(fh["resets_at"]), pausedUntil: nil, isShortWindow: true
            ))
        }
        if let sd = root["seven_day"] as? [String: Any], let u = asDouble(sd["utilization"]) {
            dual.append(QuotaWindow(
                id: "\(idPrefix)-7d", label: "7d", usedPercent: u, detailText: nil,
                resetsAt: parseFlexibleDate(sd["resets_at"]), pausedUntil: nil, isShortWindow: false
            ))
        }
        if !dual.isEmpty {
            return (dual, nil, nil)
        }

        // 3. Direct used_percent / utilization
        for key in ["used_percent", "usedPercent", "utilization", "usage_percent"] {
            if let v = extractDouble(at: key, in: root) ?? extractDouble(at: "data.\(key)", in: root) {
                let pct = v <= 1.0 && v > 0 ? v * 100.0 : v
                let w = QuotaWindow(
                    id: "\(idPrefix)-pct", label: "配额", usedPercent: pct,
                    detailText: nil, resetsAt: nil, pausedUntil: nil, isShortWindow: false
                )
                return ([w], nil, nil)
            }
        }

        // 4. Generic remaining / balance / total / used
        let container = (root["quota"] as? [String: Any])
            ?? (root["data"] as? [String: Any])
            ?? root
        let rem = asDouble(container["remaining"]) ?? asDouble(container["balance"])
        let used = asDouble(container["used"])
        let total = asDouble(container["total"]) ?? ((rem != nil && used != nil) ? (rem! + used!) : nil)
        if let total, total > 0, (rem != nil || used != nil) {
            let finalUsed = used ?? max(0, total - (rem ?? 0))
            let finalRem = rem ?? max(0, total - finalUsed)
            let pct = min(100, max(0, (finalUsed / total) * 100.0))
            let unit = (container["unit"] as? String) ?? (unitHint.isEmpty ? "" : unitHint)
            let unitSuffix = unit.isEmpty ? "" : " \(unit)"
            let w = QuotaWindow(
                id: "\(idPrefix)-bal", label: "余额", usedPercent: pct,
                detailText: "余 \(formatCompactDecimal(finalRem)) / \(formatCompactDecimal(total))\(unitSuffix)",
                resetsAt: nil, pausedUntil: nil, isShortWindow: false
            )
            return ([w], "余 \(formatCompactDecimal(finalRem)) / \(formatCompactDecimal(total))\(unitSuffix)", "余 \(formatCompactDecimal(finalRem))")
        }

        return nil
    }

    private func extractDouble(at path: String, in obj: Any) -> Double? {
        let parts = path.split(separator: ".").map(String.init)
        var current: Any? = obj
        for part in parts {
            if let dict = current as? [String: Any] {
                current = dict[part]
            } else if let arr = current as? [Any], let idx = Int(part), arr.indices.contains(idx) {
                current = arr[idx]
            } else {
                return nil
            }
        }
        return asDouble(current)
    }

    private func makeShortName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let ascii = trimmed.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if ascii.count >= 2 {
            return String(ascii.prefix(2)).uppercased()
        }
        return String(trimmed.prefix(2))
    }

    private func formatCompactDecimal(_ v: Double) -> String {
        if abs(v - v.rounded()) < 0.01 {
            return formatNumber(Int(v.rounded()))
        }
        return String(format: "%.2f", v)
    }

    // MARK: - Helpers

    private func offlineProvider(
        id: String, name: String, shortName: String, subtitle: String,
        accent: String, symbol: String, reason: String
    ) -> AIProviderQuota {
        AIProviderQuota(
            id: id, name: name, shortName: shortName, subtitle: subtitle,
            accentHex: accent, symbolName: symbol,
            status: .offline(reason), windows: [], subAccounts: [],
            badgeText: nil, updatedAt: nil
        )
    }

    private func asDouble(_ val: Any?) -> Double? {
        if let d = val as? Double { return d.isFinite ? d : nil }
        if let i = val as? Int { return Double(i) }
        if let n = val as? NSNumber { return n.doubleValue.isFinite ? n.doubleValue : nil }
        if let s = val as? String, let d = Double(s) { return d.isFinite ? d : nil }
        return nil
    }

    private func parseFlexibleDate(_ val: Any?) -> Date? {
        if let num = asDouble(val) {
            if num <= 0 { return nil }
            let seconds = num > 10_000_000_000 ? (num / 1000.0) : num
            return Date(timeIntervalSince1970: seconds)
        }
        if let str = val as? String, !str.isEmpty {
            let isoFrac = ISO8601DateFormatter()
            isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = isoFrac.date(from: str) { return d }

            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            if let d = iso.date(from: str) { return d }

            // Handle "YYYY-MM-DD HH:mm:ss"
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm:ss"
            df.timeZone = .current
            if let d = df.date(from: str) { return d }
        }
        return nil
    }

    private func formatNumber(_ value: Int) -> String {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        return nf.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

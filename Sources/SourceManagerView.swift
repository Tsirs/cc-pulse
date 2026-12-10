import SwiftUI
import AppKit

struct SourceManagerView: View {
    @ObservedObject var store: QuotaStore
    var fixedWidth: CGFloat? = 360
    @State private var showAddForm = false

    // Add form fields
    @State private var name = ""
    @State private var shortName = ""
    @State private var accentHex = CustomSourceConfig.paletteHexes[0]
    @State private var kind: CustomSourceKind = .httpAPI
    @State private var endpoint = ""
    @State private var bearerToken = ""
    @State private var parseMode: CustomParseMode = .autoDetect
    @State private var primaryFieldPath = ""
    @State private var totalFieldPath = ""
    @State private var valueIsRemaining = false
    @State private var unitLabel = ""

    @State private var isTesting = false
    @State private var testFeedback: (ok: Bool, text: String)?

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 10) {
            // Header
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        store.showSourceManager = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07))
                    )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Text("数据源管理")
                    .font(.system(size: 13, weight: .bold, design: .rounded))

                Spacer()

                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        showAddForm.toggle()
                        testFeedback = nil
                    }
                    if showAddForm {
                        store.onRequestKeyboardFocus?()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        store.onLayoutChanged?()
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: showAddForm ? "xmark" : "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text(showAddForm ? "取消" : "自定义源")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(showAddForm ? Color.secondary : Color.white)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(showAddForm ? Color.primary.opacity(0.08) : Color.accentColor)
                    )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }

            if showAddForm {
                addCustomSourceCard
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Built-in sources
            InnerGlassCard(cornerRadius: 13, padding: 10) {
                VStack(alignment: .leading, spacing: 7) {
                    sectionTitle("内置监测源（关闭即移出悬浮窗与聚合）")

                    ForEach(BuiltInSourceInfo.all) { item in
                        let isOn = !store.disabledBuiltInIDs.contains(item.id)
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(hex: item.accentHex).opacity(isOn ? 1 : 0.35))
                                .frame(width: 8, height: 8)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(isOn ? .primary : .secondary)
                                Text(item.description)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            Toggle("", isOn: Binding(
                                get: { isOn },
                                set: { store.setBuiltInEnabled(item.id, enabled: $0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                        }
                    }
                }
            }

            // Discovered additional CC Switch providers
            if !store.discoveredSources.isEmpty {
                InnerGlassCard(cornerRadius: 13, padding: 10) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            sectionTitle("本机 CC Switch 发现的其它供应商")
                            Spacer()
                            Button {
                                store.reloadDiscoveredSources()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .help("重新扫描 cc-switch.db")
                        }

                        ForEach(store.discoveredSources) { item in
                            let isOn = store.enabledDiscoveredIDs.contains(item.id)
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color(hex: item.accentHex).opacity(isOn ? 1 : 0.35))
                                    .frame(width: 8, height: 8)

                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text(item.name)
                                            .font(.system(size: 11.5, weight: .semibold))
                                        Text(item.appType)
                                            .font(.system(size: 8.8, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 4.5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                                    }
                                    Text(item.endpointPreview)
                                        .font(.system(size: 9.2, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer()

                                Toggle("", isOn: Binding(
                                    get: { isOn },
                                    set: { store.setDiscoveredEnabled(item.id, enabled: $0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }

            // User-added custom sources
            if !store.customSources.isEmpty {
                InnerGlassCard(cornerRadius: 13, padding: 10) {
                    VStack(alignment: .leading, spacing: 7) {
                        sectionTitle("自定义数据源")

                        ForEach(store.customSources) { item in
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color(hex: item.accentHex).opacity(item.isEnabled ? 1 : 0.35))
                                    .frame(width: 8, height: 8)

                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text(item.name)
                                            .font(.system(size: 11.5, weight: .semibold))
                                        Text(item.kind.label)
                                            .font(.system(size: 8.8, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 4.5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                                    }
                                    Text(item.endpoint)
                                        .font(.system(size: 9.2, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer()

                                Toggle("", isOn: Binding(
                                    get: { item.isEnabled },
                                    set: { store.setCustomSourceEnabled(item.id, enabled: $0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)

                                Button {
                                    store.deleteCustomSource(item.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(HealthLevel.critical.color.opacity(0.85))
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                                .help("删除此自定义源")
                            }
                        }
                    }
                }
            }

            Text("提示：也可在主界面右键任意 AI 卡片快速隐藏或移除。")
                .font(.system(size: 9.8))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
        }
        .padding(13)
        .frame(width: fixedWidth)
        .frame(maxWidth: fixedWidth == nil ? .infinity : nil)
    }

    // MARK: - Add Custom Source Form

    private var addCustomSourceCard: some View {
        InnerGlassCard(cornerRadius: 13, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("添加本机或接口数据源")

                // Name + ShortName
                HStack(spacing: 6) {
                    TextField("名称（如 DeepSeek）", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                    TextField("简称", text: $shortName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 62)
                }

                // Accent color picker
                HStack(spacing: 7) {
                    Text("色标")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    ForEach(CustomSourceConfig.paletteHexes, id: \.self) { hex in
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 14, height: 14)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary, lineWidth: accentHex == hex ? 1.8 : 0)
                                    .padding(-2)
                            )
                            .onTapGesture { accentHex = hex }
                    }
                    Spacer()
                }

                // Kind picker (HTTP vs Local JSON File)
                Picker("", selection: $kind) {
                    ForEach(CustomSourceKind.allCases, id: \.self) { k in
                        Text(k.label).tag(k)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)

                // Endpoint / File Path
                HStack(spacing: 5) {
                    TextField(
                        kind == .httpAPI ? "https://... 或 http://127.0.0.1:xxxx/usage" : "~/.xxx/quota.json",
                        text: $endpoint
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)

                    if kind == .localJSONFile {
                        Button("选择") {
                            pickLocalJSONFile()
                        }
                        .controlSize(.small)
                    }
                }

                // Optional Bearer Token for HTTP
                if kind == .httpAPI {
                    SecureField("Bearer Token / API Key（可选）", text: $bearerToken)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                }

                // Parse mode
                Picker("", selection: $parseMode) {
                    ForEach(CustomParseMode.allCases, id: \.self) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)

                if parseMode == .percentField {
                    TextField("百分比 JSON 路径（如 data.used_percent）", text: $primaryFieldPath)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                    Toggle("该字段表示「剩余比例」而非已用", isOn: $valueIsRemaining)
                        .font(.system(size: 10.5))
                        .controlSize(.mini)
                } else if parseMode == .ratioFields {
                    HStack(spacing: 6) {
                        TextField("当前值路径（如 remaining）", text: $primaryFieldPath)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                        TextField("总额路径（如 total）", text: $totalFieldPath)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                    }
                    HStack(spacing: 8) {
                        Toggle("当前值为剩余值", isOn: $valueIsRemaining)
                            .font(.system(size: 10.5))
                            .controlSize(.mini)
                        Spacer()
                        TextField("单位（如 USD）", text: $unitLabel)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .frame(width: 86)
                    }
                }

                if let fb = testFeedback {
                    HStack(spacing: 5) {
                        Image(systemName: fb.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                        Text(fb.text)
                            .font(.system(size: 10.2, weight: .medium))
                            .lineLimit(2)
                    }
                    .foregroundStyle(fb.ok ? HealthLevel.abundant.color : HealthLevel.caution.color)
                }

                HStack(spacing: 8) {
                    Button {
                        runTest()
                    } label: {
                        HStack(spacing: 4) {
                            if isTesting {
                                ProgressView().controlSize(.mini)
                            }
                            Text(isTesting ? "测试中…" : "测试解析")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTesting)

                    Spacer()

                    Button {
                        saveCustomSource()
                    } label: {
                        Text("保存并添加")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(canSave ? Color.accentColor : Color.gray.opacity(0.4))
                            )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(!canSave)
                }
            }
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func buildDraftConfig() -> CustomSourceConfig {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedShort = shortName.trimmingCharacters(in: .whitespacesAndNewlines)
        return CustomSourceConfig(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: trimmedName.isEmpty ? "自定义源" : trimmedName,
            shortName: trimmedShort,
            accentHex: accentHex,
            kind: kind,
            endpoint: endpoint.trimmingCharacters(in: .whitespacesAndNewlines),
            bearerToken: bearerToken.trimmingCharacters(in: .whitespacesAndNewlines),
            parseMode: parseMode,
            primaryFieldPath: primaryFieldPath.trimmingCharacters(in: .whitespacesAndNewlines),
            totalFieldPath: totalFieldPath.trimmingCharacters(in: .whitespacesAndNewlines),
            valueIsRemaining: valueIsRemaining,
            unitLabel: unitLabel.trimmingCharacters(in: .whitespacesAndNewlines),
            isEnabled: true
        )
    }

    private func runTest() {
        let draft = buildDraftConfig()
        isTesting = true
        testFeedback = nil
        Task {
            let res = await store.testCustomSource(draft)
            isTesting = false
            testFeedback = (res.ok, res.summary)
            store.onLayoutChanged?()
        }
    }

    private func saveCustomSource() {
        let cfg = buildDraftConfig()
        store.addCustomSource(cfg)
        // Reset form
        name = ""
        shortName = ""
        endpoint = ""
        bearerToken = ""
        primaryFieldPath = ""
        totalFieldPath = ""
        unitLabel = ""
        testFeedback = nil
        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
            showAddForm = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            store.onLayoutChanged?()
        }
    }

    private func pickLocalJSONFile() {
        let panel = NSOpenPanel()
        panel.title = "选择本地 JSON 用量文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            endpoint = url.path
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.2, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

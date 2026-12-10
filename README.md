# CC Pulse — macOS 灵动刘海 AI 用量监控（Claude Code / Codex / Antigravity）

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Arch-Apple%20Silicon-0A84FF)
![SwiftUI](https://img.shields.io/badge/Built%20with-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-2EA44F)

原生 macOS 多源 AI 额度监测悬浮栏（SwiftUI + AppKit），将常用 AI 编程与对话工具的 5h / 7d 窗口用量或余额聚合成一体化的顶部灵动刘海 / 顶栏视图。

## 界面预览

### 1. 有刘海屏（MacBook 内置屏）

折叠态与硬件刘海严格等高（32pt，0 像素侵入应用区），纯黑双翼向两侧延展展示 5h/7d 精简数值与极细进度条：

![有刘海屏双翼折叠态](assets/preview-notch-collapsed.png)

### 2. 无刘海屏（外接宽屏主显示器）

当外接无刘海显示屏作为主显示器时，自动移至外接屏顶部居中显示清晰文字版顶栏，菜单栏右上角仅保留纯环形小图标：

![无刘海外接主屏顶栏折叠态](assets/preview-external-collapsed.png)

鼠标悬停或单击时，保持左右宽度严格不变，以弹簧物理动画原地向下三列并排展开详情面板，鼠标移走自动平滑收回：

![外接宽屏等宽三列并排展开态](assets/preview-external-expanded.png)

点击支持多节点的卡片（如多账号 Claude），可在下方顺滑展开各节点明细托盘：

![多节点明细展开态](assets/preview-external-subnodes.png)

## 核心特性

- **原生 SwiftUI + AppKit 实现**：零第三方依赖，仅依赖系统框架与 `sqlite3`，内存与 CPU 占用轻。
- **灵动刘海 / 外接主屏自适应顶栏**：
  - 在内置刘海屏（MacBook）上自动贴合摄像头刘海左右双翼显示紧凑进度条；
  - 在无刘海的外接主屏上自动切换为顶部居中宽条视图，多屏切换实时重算几何布局；
  - 也可随时切换为可自由拖动、支持透明度调节与位置锁定的「自由胶囊」悬浮窗模式。
- **GPU 弹簧物理动画**：基于透明画布与自定义 `NotchShape` 凹耳曲线，实现展开/收起的连续弹簧形变，鼠标移出后自动平滑收回。
- **状态栏纯图标常驻**：菜单栏仅显示极简环形进度图标，不占用多余宽度；左键显隐面板，右键呼出快捷菜单。
- **多源聚合与自定义数据源**：内置支持 Claude、Codex、Antigravity，并支持自动发现本机 CC Switch 中配置了用量脚本的供应商，以及通过 UI 自由添加自定义 HTTP JSON 接口或本地 JSON 文件数据源。

---

## 适用情况与前置要求

### 运行环境

- **系统版本**：macOS 14.0（Sonoma）及以上
- **芯片架构**：Apple Silicon（`arm64`）
- **源码编译依赖**：仅需系统自带的 Xcode Command Line Tools（`xcode-select --install`），无需安装完整 Xcode

### 各监测源前置说明

CC Pulse 本身是**纯本地只读监测工具**，不托管账号、不代理模型流量、不向任何作者服务器上传数据。不同内置源的生效条件如下：

| 监测源 | 读取来源与前置条件 | 无对应环境时表现 |
| --- | --- | --- |
| **Claude** | 优先读取环境变量 `CCPULSE_CLAUDE_USAGE_URL`（可选配 `CCPULSE_CLAUDE_API_KEY` / `CCPULSE_CLAUDE_NAME`）；未设置时自动读取本机 `~/.cc-switch/cc-switch.db` 中当前激活 Claude 供应商的 `usage_script` 地址与密钥。支持多账号节点（`accounts` 数组）、双窗口（`five_hour` / `seven_day`）及常见余额/百分比 JSON。 | 显示离线提示，可在数据源管理中关闭或改用自定义源 |
| **Codex** | 读取本机 `~/.codex/auth.json` 中的访问令牌查询 OpenAI `wham/usage` 接口；接口不可用时自动降级读取 `~/.codex/sessions/*.jsonl` 最新本地快照。 | 未登录 Codex CLI 时显示离线，可关闭 |
| **Antigravity** | 只读解析本机 `~/.cc-switch/agy_accounts.json` 中最近一次查询记录，展示 Gemini 5h/7d 及可展开的第三方模型（3P）窗口。 | 未安装或无记录时显示离线，可关闭 |
| **CC Switch 其它供应商** | 自动扫描 `~/.cc-switch/cc-switch.db` 中配置了 `usage_script` 的供应商，在数据源管理中按需开关。 | 未安装 CC Switch 时自动隐藏该分组 |
| **自定义数据源** | **无需安装任何上述工具即可独立使用**。支持任意返回 JSON 的 HTTP GET 接口（含 OneAPI / NewAPI、双窗口、百分比、余额/总额）或本地 JSON 文件。 | 手动添加并测试解析即可生效 |

> **说明**：如果你没有安装 CC Switch 或只使用部分模型，完全可以在右上角 `⊞`（数据源管理）中关闭不需要的内置源，只保留你实际使用的模型或自定义 HTTP / 本地 JSON 源。

---

## 安装方式

### 方式一：下载预编译 Release 包（推荐）

1. 前往本仓库的 **Releases** 页面下载 `CC-Pulse-v1.0.0-macos-arm64.zip`（建议顺手核对同名 `.sha256` 校验和）。
2. 解压后将 `CC Pulse.app` 拖入 `/Applications` 目录。
3. 由于开源发布包采用本地 Ad-hoc 签名（未购买 Apple Developer 商业公证证书），首次打开若遇到 macOS 提示「已损坏」或「无法验证开发者」，请先在终端移除隔离属性后启动：

```bash
xattr -cr "/Applications/CC Pulse.app"
open "/Applications/CC Pulse.app"
```

### 方式二：从源码一键编译

确保已安装 Xcode Command Line Tools（如未安装请先执行 `xcode-select --install`）：

```bash
# 默认编译并安装到 /Applications/CC Pulse.app
./build.sh

# 或输出到指定目录（不覆盖 /Applications 中的应用）
./build.sh --output ./dist
```

---

## 使用方式

### 1. 灵动顶栏 / 刘海交互

- **悬停或点击展开**：将鼠标悬停在顶部灵动条上（约 150ms 防抖）或直接单击，面板将以弹簧动画向下展开，显示综合可用率、5h 均值、最紧配额与各模型详情卡片。
- **移出自动收回**：鼠标离开可见面板区域后短暂延迟自动平滑收起；打开右键菜单、输入表单或处于数据源管理页面时会自动暂停收回。
- **多节点展开**：对于包含多账号/多节点的卡片（如多节点 Claude 或含 3P 窗口的 Antigravity），单击卡片即可展开或收起节点明细。

### 2. 切换显示模式与窗口形态

- **剩余 / 已用切换**：点击顶部「看剩余 / 看已用」胶囊按钮，或右键顶栏/状态栏图标，在「剩余百分比」与「已用百分比」之间实时切换。
- **自由胶囊模式**：点击顶栏设置图标（`≡` 滑块）或右键菜单，可在「吸附刘海 / 主屏顶栏」与「自由胶囊」之间切换。自由胶囊模式支持任意拖动、独立记忆折叠/展开位置、调节窗口透明度及锁定位置。
- **开机自启动**：在快捷设置面板或状态栏右键菜单中开启「开机自启动」，应用会在 `~/Library/LaunchAgents/` 下写入并维护当前用户的 LaunchAgent 配置（关闭时自动清理）。

### 3. 数据源管理（`⊞`）与自定义 HTTP 源

点击面板工具栏中的 `⊞` 图标（或状态栏右键 →「管理数据源…」）即可进入管理视图：

- **内置源开关**：按需开启或关闭 Claude、Codex、Antigravity；也可在任意卡片上右键快速隐藏。
- **添加自定义 HTTP / 本地 JSON 源**：
  1. 点击右上角「+ 自定义源」，填写名称、简称与色标；
  2. 选择「HTTP 接口」或「本地 JSON」，填入接口 URL（如 `https://example.com/api/usage` 或本地代理地址）或选择本地 `.json` 文件；
  3. 如接口需要鉴权，可在密文框中填写 Token / API Key（自动作为 `Authorization` 请求头发送，仅保存在本机权限为 `0600` 的配置文件中）；
  4. 选择解析模式：
     - **智能识别**：自动兼容 OneAPI/NewAPI（`data.quota` / `data.used_quota`）、双窗口（`five_hour.utilization` / `seven_day.utilization`）、百分比字段（`used_percent` / `utilization` 等）及通用余额（`remaining` / `balance` / `used` / `total`）；
     - **百分比路径**：手动指定点分 JSON 路径（如 `data.used_percent`），支持标记该值代表剩余比例；
     - **数值 / 总额**：手动指定当前值路径与总额路径（如 `remaining` 与 `total`），可自定义单位（如 `USD`、`积分`）。
  5. 点击「测试解析」验证无误后点击「保存并添加」。

### 4. 通过环境变量配置内置 Claude 用量源（可选）

如果希望内置 Claude 卡片直接对接自定义兼容接口，可在启动环境或 LaunchAgent 中设置：

- `CCPULSE_CLAUDE_USAGE_URL`：返回配额 JSON 的 GET 接口地址
- `CCPULSE_CLAUDE_API_KEY`（可选）：请求鉴权密钥
- `CCPULSE_CLAUDE_NAME`（可选）：卡片副标题展示名称

---

## 隐私与安全声明

- **纯本地运行、无遥测**：CC Pulse 不包含任何统计埋点、崩溃上报或第三方 SDK，所有数据采集与计算均在本机完成。
- **最小化只读访问**：对 `~/.codex`、`~/.cc-switch` 均采用只读方式访问，不会修改你的任何配置、数据库或会话文件。
- **网络请求透明**：仅在启用对应监测源时，向你本机配置或显式填写的接口地址（及 Codex 官方 `chatgpt.com/backend-api/wham/usage`）发起只读 GET 查询。
- **凭据本地保护**：自定义数据源配置（含可选 API Key）仅存储在 `~/Library/Application Support/CCPulse/sources.json`，并以 POSIX `0600`（仅当前用户可读写）权限保存。

## 赞助支持

如果 CC Pulse 对你的日常工作有帮助，欢迎使用支付宝请作者喝杯咖啡 ☕

<p align="left">
  <img src="assets/alipay-qr.png" alt="支付宝赞助二维码" width="220" />
</p>

## License

[MIT License](LICENSE)

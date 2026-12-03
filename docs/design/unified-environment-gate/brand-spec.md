# Mori · Brand & Asset Spec

> 采集日期：2026-12-02
> 资产来源：本仓真实资产（`assets/icon.png`、`Sources/MoriApp/MoriView.swift`、`Entry.swift`、`packaging/Info.plist`）+ 本次重设计生成的 2 版候选新图标
> 资产完整度：完整（已有原版真实图标、完整 SwiftUI 源码与 `261202-00g` 终版 SPEC，并按用户要求同步重设计产品图标）

## 一、产品事实与现状上下文

- **产品名称**：Mori（当前版本 `0.6.5`，Bundle ID `dev.local.mori`，最低系统 `macOS 13.0`）
- **产品定位**：不绑定代理客户端的 macOS Claude 代理守护与统一环境门禁桌面应用（启动前门禁、2s/10s 持续守卫、进程急停、异常锁定、手动恢复与 6 大域 22 项环境指纹审计）。
- **窗口与交互载体**：
  - 主窗口默认尺寸 `1080×800`（最小 `980×720`），采用 SwiftUI 原生桌面架构。
  - 驻留 `MenuBarExtra` 菜单栏图标（关窗后持续守护，提供状态摘要、快速打开控制面板与解除锁定）。
  - 变更后侧栏收敛为 **5 个 Tab**：`保护概览`、`环境门禁检测`、`出口与规则`、`保护测试`、`事件记录`（彻底移除旧「Coffee检测」与「VPN检测」）。
- **代码仓合规约束（实查 `MoriView.swift` 与 `scripts/verify-release.py`）**：
  - 不在应用内嵌第三方商业商标 Logo（Claude Desktop / Claude Code 使用克制的系统级线性图标表达，外部参照站点 `https://ip.net.coffee/claude/` 以规范外链按钮入口提供）。
  - 所有视觉设计须兼容 SwiftUI 原生落地可行性（清晰层级、克制材质、避免不可落地的重度 WebGL 特效）。

## 二、核心资产：图标演进（按用户要求重设计并替换）

### 原版图标（历史参照，待替换）
- 路径：`assets/icon.png`（1024×1024 PNG）
- 特征：暖奶油底 `#FFF8EA` + 薄荷绿卡通笑脸挂锁 `#C2E3D1` + 深松墨描边 `#3D564F` + 珊瑚腮红 `#EEACA1` + 金色十字星 `#DEC082`。
- 诊断：可爱亲和，但与「2×2 全局统一安全门禁、硬阻断、多网卡 DNS 泄露审计、开发者常驻护卫」的专业精密气质存在落差。本次将保留 Mori「森 / 松石绿 / 守护锁门」的精神血统，去掉卡通笑脸，重设计两款专业级 macOS Squircle 图标供用户选定替换。

### 新图标候选 A（配套方向 A · 静守纸面）
- 路径：`design/unified-environment-gate/assets/mori-icon-a.png`（生成后入库，HTML 内 base64 内嵌）
- 概念：**森之拱门锁盾（Porcelain & Pine）** — 冷瓷薄荷底 + 深松青精密拱门锁闩浮雕 + 中心翡翠绿微光通电指示点。
- 适配场景：浅色/自适应 macOS 桌面 Dock、侧栏 36×36 品牌锚点、保护概览主状态头、菜单栏单色线框模板。

### 新图标候选 B（配套方向 B · 暗夜哨站）
- 路径：`design/unified-environment-gate/assets/mori-icon-b.png`（生成后入库，HTML 内 base64 内嵌）
- 概念：**曜石松门（Obsidian Gate）** — 哑光玄武炭底座 + 对称精密铣削双闸板 + 中央克制翡翠绿闭合光隙与菱形锁核。
- 适配场景：深色开发者桌面 Dock、暗炭控制台侧栏、高对比安全锁态提示。

## 三、色彩推导（两方向各自长出，绝不混用）

### 采纳方向 · 静守纸面（Porcelain & Pine · 跟随 macOS 系统深浅色）
- **浅色模式（冷瓷白 + 松青）**：
  - Canvas / Window：`#F3F6F5` / `#FFFFFF`
  - Sidebar / Sheet：`#F1F5F3` / `#F4F7F6`
  - Ink Primary：`#12201C`（对比度 > 15:1），Ink Secondary：`#43554F`（对比度 > 6.4:1）
  - Hairline Border：`#DCE4E1`
  - Brand Pine Accent：`#0D7662`
  - Semantic Pass：`#117556` / `#E7F6F0` · Warn：`#9F5B00` / `#FEF4E4` · Fail：`#BF262D` / `#FDECED` · Unknown：`#5F43A8` / `#F2EEFC` · Skip：`#5D6D67` / `#EDF1EF`
- **深色模式（同源深松炭 + 克制翡翠，严格沿用双栏浮卡骨架，避开 `#0D1117` 蓝黑与霓虹发光）**：
  - Window / Sidebar / Sheet：`#141917` / `#19201E` / `#1B2320`
  - Surface / Floating Elevated Card：`#1D2623` / `#232E2A`（叠加顶边微亮与深层投影区分浮起层次）
  - Hairline Border：`#2A3732` / Soft `#212C28`
  - Ink Primary：`#EAF1EE`（对比度 > 13:1），Ink Secondary：`#A3B5AE`（对比度 > 6.5:1）
  - Brand Pine Accent：文字/图标 `#2EC7A3`、主按钮填充 `#12856D`（白字对比度 > 4.6:1）
  - Semantic Pass：`#38CA98` · Warn：`#F2AE42` · Fail：`#F46C71` · Unknown：`#B299F8` · Skip：`#94A6A0`

## 四、字体与排印约束
- 方向 A：`"Plus Jakarta Sans", "PingFang SC", "Noto Sans SC", -apple-system, sans-serif` + 等宽 `"JetBrains Mono", "SF Mono", ui-monospace, monospace`
- 方向 B：`"IBM Plex Sans", "PingFang SC", "Noto Sans SC", -apple-system, sans-serif` + 等宽 `"JetBrains Mono", "SF Mono", ui-monospace, monospace`
- 全局硬规则：正文 ≥ 14px，辅助标签 ≥ 12px，对比度 ≥ 4.5:1，所有 IP / 延迟 / 评分 / 指纹哈希强制 `font-variant-numeric: tabular-nums`，禁合成斜体，中文使用直角引号「」。

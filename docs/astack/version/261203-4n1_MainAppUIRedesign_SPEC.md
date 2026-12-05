# 主应用 UI 全面改版（静守纸面 · 1:1 复原 `dir-1.html`）

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261203-4n1 |
> | 文档状态 | 已完成 |
> | 发布版本 | 未定 |
> | 创建日期 | 2026-12-03 |
> | 最后更新 | 2026-12-05 |
> | 作者 | zerovoxxx |
> | 关联文档 | 前置核心规则 SPEC：[261202-00g_UnifiedEnvironmentGate_SPEC.md](261202-00g_UnifiedEnvironmentGate_SPEC.md)；已采纳 1:1 设计稿：[dir-1.html](../../design/unified-environment-gate/design-demos/dir-1.html)；品牌与色彩规范：[brand-spec.md](../../design/unified-environment-gate/brand-spec.md)；方向确认：[direction-approved.md](../../design/unified-environment-gate/direction-approved.md)；配套状态栏 SPEC：[261203-xcm_MacOSMenuBarPopover_SPEC.md](261203-xcm_MacOSMenuBarPopover_SPEC.md) |
> | 一句话目标 | 在保留 `261202-00g` 全部 2×2 统一门禁安全不变量的前提下，将 Mori macOS 主窗口 UI 与产品图标 1:1 复原为已定稿的「静守纸面（`dir-1.html`）」原生双栏浮卡设计，支持跟随 macOS 浅色/深色外观。 |

---

2026-12-05 起，应用包和主窗口采用[「梅紫守望」应用图标](../../design/app-icon-redesign/polish-log.md#定稿)。下文记录主窗口改版时的图标设计和验收。

## 目标与非目标

### 目标（可验证结果）

1. **1:1 复原 `dir-1.html` 视觉体系与自适应深浅色**：建立统一设计系统（`MoriTheme`），浅色采用实验室冷瓷白 + 松青主色（`#0D7662`），深色采用同源深松炭 + 克制翡翠（`#2EC7A3` / 填充 `#12856D`），基于 `@Environment(\.colorScheme)` 严格跟随 macOS 系统外观，彻底替换现有蓝色 `accent` 与堆砌卡片墙。
2. **替换产品图标为「森之拱门锁盾」**：使用已定稿的 [mori-icon-a.png](../../design/unified-environment-gate/assets/mori-icon-a.png) 替换 `assets/icon.png` 及打包链中的 `.icns` / `MoriMascot.png`，消除旧卡通笑脸挂锁与专业安全门禁的气质落差。
3. **1:1 重构主窗口外壳与全部 5 个 Tab 页面**：
   - 隐藏式标题栏双栏骨架（左 `214pt` 侧栏含交通灯留白、40pt 新图标头、5 Tab 导航与「环境门禁检测」实时角标、底部守卫心跳卡与指纹前 8 位；右主工作台含单行页头、滚动正文与 `34pt` 底部态势/指纹/扫描状态栏）；
   - **保护概览**：主态势卡内直接前置「启动 Claude Desktop / 启动 Claude Code」与「暂停/启用保护」「重新检查并解锁」，中段引入 **22 项统一门禁全景矩阵**（左 8 格带白点不可关闭硬门禁 | 右 14 格可配项，含 5 态完整图例，点击任意格直达检测页并展开该项），下段不对称双栏账本卡（出口与信誉 vs 受保护进程与安装路径）；
   - **环境门禁检测**：三路出口对照 + `48pt` Trust Score 环形分值与 5 项单行风控标记 + 22 格全景矩阵 + 4 档筛选胶囊（**固定按 6 大域与 22 项规范原序，不设排序切换开关**）+ Things 3 风格「平铺发丝线单行 + 点击原地浮起展开卡」（多物理网卡 5 列表格且「连接状态」不折行、`.systemHTTPS` 行内「强制实测 UDP」、可配项行内 3 段 `阻断/告警/跳过`、展开态摘要完整换行不截断）+ 脱敏诊断预览/复制/导出弹窗 + 底部出口历史账本；
   - **出口与规则**：仅保留 **「均衡守护（默认）」与「严格门禁」2 种策略模式卡片**（逐项微调时在分组头显示「已逐项微调」胶囊），所有既有配置项（目标地区 10 国受限实时校验、3 项细粒度开关、4 源 IP 信誉含自定义 HTTPS 密钥更新/清除/阈值/缓存天数与 4 源 ASN 回退开关、指定出口 IP、保护对象与自定义安装路径）全部直接展开在对应分组内；
   - **保护测试**：3×2 格 6 项沙盒演练按钮 + 深松等宽模拟终端输出区 + 真实急停测试；
   - **事件记录**：5 类筛选胶囊（全部 / 门禁审计 / 启动许可 / 策略配置 / 进程监测）+ 带彩色分类胶囊与脱敏掩码的事件流水表。
4. **为配套状态栏 SPEC 预留跨窗口路由契约**：在 `MoriModel` 暴露统一的主窗口导航与目标检查项聚焦状态（`activePage` / `focusedCheckID`），使 [261203-xcm_MacOSMenuBarPopover_SPEC.md](261203-xcm_MacOSMenuBarPopover_SPEC.md) 可零侵入唤起主窗口并精准滚动展开指定检查项。

### 非目标（明确不做）

- **不修改核心门禁判定与探测安全契约**：不改动 `AuditEvaluator` 的 2×2 判定口径、10 国受限硬阻断、L1/L2 边界分离、密钥 `0o600` stdin 隔离或 `SessionGate` 双向校验逻辑。
- **不在本 SPEC 内实现 macOS 状态栏图标与 MenuBarExtra 弹出窗**：该部分由独立 SPEC [261203-xcm_MacOSMenuBarPopover_SPEC.md](261203-xcm_MacOSMenuBarPopover_SPEC.md) 承载，本 SPEC 仅保持 `Entry.swift` 现有菜单栏编译可运行并提供跨窗路由接口。
- **不将原型演示控件带入生产应用**：不实现 `dir-1.html` 底部演示条（场景切换器、外观手动覆盖条、「新旧图标对比」弹窗）及「试输 CN」演示按钮；外观严格跟随 macOS 系统设置。
- **不引入新的第三方 SwiftUI / UI 依赖库或自定义外链字体包**：使用 macOS 系统原生无衬线与等宽字体（`.system` + `.monospaced` + `.monospacedDigit()`），零额外依赖与网络字体下载。
- **不破坏存量 `state.json`、`events.json` 与 `exit-history.json` 兼容格式**：旧版数据无需人工迁移即可无缝加载。

### 关键假设与已确认策略

1. **已采纳设计基线（用户明确确认）**：以 [dir-1.html](../../design/unified-environment-gate/design-demos/dir-1.html)（含第 2 轮定稿 5 项修订）为 1:1 视觉与交互唯一真源，包括：跟随系统深浅色外观、固定 6 大域原序（无排序开关）、「出口与规则」仅 2 种模式（均衡守护 / 严格门禁）且现有表单项直接展开在对应分组内。
2. **既有 `AuditPreset` 兼容策略**：`AuditPolicyConfig` 序列化的是逐项 `actions` 与布尔开关而非 `AuditPreset` 枚举值；界面层仅展示「均衡守护（`.standard`）」与「严格门禁（`.strict`）」两张模式卡片，若加载的存量配置匹配旧版 `.minimal` 或逐项微调态，均统一识别为「已逐项微调」中性胶囊显示，点击任一模式卡片即可重置，无需改动 `state.json` schema。
3. **主态势色温校准（对齐 `dir-1.html` Round 2）**：L1 急停锁定或 L2 门禁阻断时主卡与心跳点呈绯红（`fail`）；观察模式或存在 `≥ 3` 项非阻断告警时呈暖琥珀（`warn`）；`8/8` 硬门禁通过且 `0` 阻断、仅有 `1–2` 项轻微非阻断提醒（如未连接备用网卡 DHCP）时主卡保持冷静松青（`pass`），仅用独立琥珀胶囊提示「N 项非阻断提醒」，避免健康放行态产生误焦虑。
4. **字体与等宽数字**：macOS 原生 PingFang SC / SF Pro + SF Mono（`.monospacedDigit()`）等价承接原型中的 `Plus Jakarta Sans` / `Noto Sans SC` / `JetBrains Mono`，满足离线运行、零第三方字体打包与 `verify-release.py` 体积/合规约束。

---

## 外部参照与设计取舍

### 外部参照分析

- **Things 3 for macOS（Cultured Code）**：借鉴「平铺发丝线清单 + 点击原地物理浮起独立卡片」的层级交互机制与左侧柔和磨砂导航栏数字角标，彻底消灭旧版堆砌十余张同质圆角卡片的视觉噪音；不照搬其苹果蓝主色与明黄星标，改由 Mori 原生薄荷松绿升级为低饱和冷瓷松青。
- **macOS 原生隐私/安全控制台（Little Snitch / macOS System Settings）**：借鉴无标题栏交通灯融入侧栏顶部（`hiddenTitleBar`）与清晰表单分组；在 22 项安全审计场景下，补充顶部「22 格全景脉冲矩阵」实现一屏总览与点击直达。

### 本次设计取舍与决策记录

| 决策 | 方案与推荐 | 结论 | 确认方式 |
|---|---|---|---|
| 整体 UI 视觉方向 | A：采纳 `dir-1`「静守纸面」双栏浮卡流 / B：采纳 `dir-2`「暗夜哨站」三栏控制台；推荐 A（SwiftUI 原生同构度高、日常轻守护零噪音） | A（并已删除 `dir-2`） | 用户确认 |
| macOS 深浅色策略 | A：固定浅色纸面 / B：跟随 macOS 系统外观推导同源深松炭暗色 token；推荐 B | B | 用户确认 |
| 「环境门禁检测」列表顺序 | A：默认异常项置顶并支持切换 / B：固定按 6 大域与 22 项规范原序（配合 22 格矩阵点击定位与「需关注」筛选）；推荐 B | B | 用户确认 |
| 「出口与规则」策略预设数量与表单收纳 | A：保留 3 档预设并折叠高级项 / B：精简为「均衡守护 / 严格门禁」2 种模式，既有 ASN 回退、自定义源密钥/缓存天数及安装路径直接展开在对应分组；推荐 B | B | 用户确认 |
| 新产品图标打包管线 | A（推荐）：用 `docs/design/unified-environment-gate/assets/mori-icon-a.png` 替换 `assets/icon.png`，改造 `scripts/make-icon.swift` 直接从该高清 PNG 高质量缩放生成 `Mori.iconset`（1:1 像素还原设计稿浮雕质感，零偏差）；B：用 `NSBezierPath` 矢量重绘近似造型 | A（复用现有 `build-app.sh` 管线） | 用户确认 |

---

## 变更范围

### 1. 新增文件

| 文件路径 | 所属模块 | 职责 |
|---|---|---|
| `Sources/MoriApp/MoriTheme.swift` | `MoriApp` | 1:1 映射 `dir-1.html` 浅色/深色全套语义色 token（`MoriPalette`）、圆角/阴影/排版样式、通用胶囊（`MoriPill`）、按钮样式（`MoriButtonStyle`）、分组容器（`MoriPrefGroup`）与状态色温计算 helper |
| `Sources/MoriApp/MoriArchSymbol.swift` | `MoriApp` | 新版「森之拱门锁盾」图标加载器（优先加载 Bundle `MoriMascot.png` / 开发态 `assets/icon.png`）与矢量单色拱门 `Shape`（供锁态、小尺寸与 SPEC 2 菜单栏复用） |
| `Sources/MoriApp/MoriGatePulseMatrix.swift` | `MoriApp` | 复用于「保护概览」与「环境门禁检测」的 22 项统一门禁全景矩阵组件（左 8 格带中心白点硬门禁 \| 分隔线 \| 右 14 格可配项、5 态完整图例、通过/告警/失败/未知/跳过计数与点击直达回调） |
| `Sources/MoriApp/MoriDiagnosticsPreviewSheet.swift` | `MoriApp` | 脱敏诊断报告预览弹窗（1:1 对应 `dir-1.html` 诊断弹窗，支持查看已擦除 IP/密钥的 JSON、`复制 JSON` 与 `导出文件…`） |

### 2. 修改文件

| 文件路径 | 所属模块 | 职责与改动点 |
|---|---|---|
| `assets/icon.png` | 资源资产 | 替换为定稿新版产品图标（复制自 `docs/design/unified-environment-gate/assets/mori-icon-a.png`） |
| `scripts/make-icon.swift` | 构建脚本 | 由旧版卡通挂锁绘制改为读取 `assets/icon.png` 高质量 Lanczos/双线性缩放输出全部 10 份 macOS `.iconset` 切片（`16..512` `@1x/@2x`），确保 `MoriSafe.icns`、`MoriMascot.png` 与 `dist/mori-icon-preview.png` 1:1 呈现新图标 |
| `Sources/MoriCore/AuditModels.swift` | `MoriCore` | 为 `CheckDomain` 补充与 `dir-1.html` 一致的中文副说明 `subtitle`；为 `AuditPreset` 补充 `.balanced` 展示文案（`standard.label = "均衡守护"`、`strict.label = "严格门禁"`）及 `AuditReport` 便捷只读属性（`passCount`/`warnCount`/`failCount`/`unknownCount`/`skipCount`、5 项风控标记与 ASN/网段/住宅属性只读摘要），**不改动任何 `Codable` 键名** |
| `Sources/MoriApp/MoriModel.swift` | `MoriApp` | ① 为 `MoriEvent` 新增向后兼容的可选/默认 `category: MoriEventCategory`（`audit`/`gate`/`policy`/`process`）与 `level: MoriEventLevel`（`pass`/`info`/`warn`/`fail`），所有 `record(...)` 调用标注对应类别；② 新增跨窗口导航状态 `@Published var activePage: MoriPage = .overview`、`@Published var focusedCheckID: CheckID?` 与 `navigateToGate(checkID:)` / `navigateToOverview()`；③ 暴露只读安装路径展示属性 `desktopPathDisplay` / `cliPathDisplay`、`canLaunchManaged` 与完整 `configFingerprint` 短码/全码计算属性；④ 新增 `clearExitHistory()`（对应出口历史「清除历史」按钮）与 `exportDiagnosticsJSON(appVersion:)` |
| `Sources/MoriApp/Entry.swift` | `MoriApp` | 主窗口应用 `.windowStyle(.hiddenTitleBar)`，窗口默认 `1080×800`（最小 `980×720`），确保交通灯自然融入侧栏顶部（不改本 SPEC 范围外的 `MenuBarExtra` 内容） |
| `Sources/MoriApp/SidebarNavigationLabel.swift` | `MoriApp` | 1:1 复原 `dir-1.html` 左侧栏导航项样式（选中态纯白/深松浮起白底 + 柔和投影 + 松青高亮文字与图标，支持右侧实时状态角标 `22/22` / 提醒数 / `阻断`） |
| `Sources/MoriApp/MoriView.swift` | `MoriApp` | 全面按 `dir-1.html` 重写主外壳（左 214pt 侧栏 + 品牌头 + 5 Tab + 守卫心跳卡；右单行页头 + 滚动正文 + 34pt 底栏）与 4 个页面：`保护概览`、`出口与规则`、`保护测试`、`事件记录` |
| `Sources/MoriApp/EnvironmentGateView.swift` | `MoriApp` | 全面按 `dir-1.html` 重写「环境门禁检测」页：三路出口 + 48pt Trust 环形分值与 5 项单行风控标记 + 22 格全景矩阵 + 4 档筛选胶囊（固定 6 域原序，无排序切换）+ Things 3 原地浮起展开卡 + 5 列物理多网卡 DNS 表（`连接状态` 单行不折行）+ `.systemHTTPS` 行内「强制实测 UDP」条 + 出口历史账本卡 |
| `scripts/prepare-release.py` | 发布脚本 | 核对 `TYPE_PREFIXES` / `TYPE_NAMES` 覆盖新增视图类型（`Mori*` 已命中 `TYPE_PREFIXES`，确认无漏混淆敏感类型或字面量） |
| `Tests/MoriAppTests/EnvironmentGatePresentationTests.swift` | `MoriAppTests` | 扩展与升级真实 `NSWindow` + `NSHostingView` + `ImageRenderer` + Vision OCR 呈现层测试，覆盖浅色与深色模式、22 格矩阵与 5 态图例、2 档策略预设、固定 6 域原序、多网卡不折行、展开态完整摘要与事件分类筛选 |

### 3. 删除文件

- `Sources/MoriApp/EqualHeightRow.swift`（改版后已无引用，作为废弃布局辅助文件清理；同步清理 `GateCard`、旧版卡通挂锁矢量绘制逻辑、`MoriModel.networkGuidance`、`MoriModel.apiKeyReadError(for:)` 与未使用的 `import CryptoKit` / `import AppKit`）。

### 4. 存量兼容与回滚方案

- **存量数据兼容**：`MoriSettings` / `AuditPolicyConfig` / `ProtectionState` 持久化结构零破坏变更；`events.json` 中旧记录缺失 `category` / `level` 时经 `decodeIfPresent` 默认归入 `.audit` / `.info`；旧 `state.json` 若曾配置 `.minimal` 策略，打开「出口与规则」自动显示「已逐项微调」胶囊且保留用户原逐项动作不变。
- **回滚方案**：本 SPEC 改动集中在 `Sources/MoriApp/`、`assets/icon.png`、`scripts/make-icon.swift` 与 `MoriCore` 只读展示扩展，可通过单次 `git revert` 整体回退至 `261202-00g` 初版界面而不影响任何用户本地状态文件。

---

## 实现说明

### 1. 1:1 色彩与排版系统（`MoriTheme.swift`）

严格对照 [dir-1.html](../../design/unified-environment-gate/design-demos/dir-1.html) `:root` 与 `html.is-dark` 映射每一项语义 Token（通过 `@Environment(\.colorScheme)` 动态解析）：

| 语义角色 | 浅色模式（Light） | 深色模式（Dark） | 用途 |
|---|---|---|---|
| `windowBg` | `#FFFFFF` | `#141917` | 右侧主工作台底色 |
| `sidebarBg` | `#F1F5F3` | `#19201E` | 左 214pt 侧栏底色 |
| `headerBg` | `#F8FAF9` | `#171E1C` | 顶页头与 34pt 底状态栏底色 |
| `sheetBg` | `#F4F7F6` | `#1B2320` | 嵌板底色、证据框、分段底座 |
| `cardBg` / `elevatedBg` | `#FFFFFF` / `#FFFFFF` | `#1D2623` / `#232E2A` | 普通卡片 / Things 3 原地浮起展开卡 |
| `border` / `borderSoft` | `#DCE4E1` / `#E9EFED` | `#2A3732` / `#212C28` | 1pt 发丝线与柔和分隔线 |
| `ink` / `ink2` / `ink3` | `#12201C` / `#43554F` / `#63756F` | `#EAF1EE` / `#A3B5AE` / `#7D928A` | 主文（>13:1）/ 次文（>6.4:1）/ 辅助（>4.6:1） |
| `brand` / `brandSolid` | `#0D7662` / `#0D7662` | `#2EC7A3` / `#12856D` | 文字图标高亮 / 主操作实心填充（白字对比度 >4.6:1） |
| `pass` / `passBg` / `passBorder` | `#117556` / `#E7F6F0` / `#BFE5D6` | `#38CA98` / `rgba(56,202,152,0.15)` / `0.30` | 通过、安全放行 |
| `warn` / `warnBg` / `warnBorder` | `#9F5B00` / `#FEF4E4` / `#F3D5A5` | `#F2AE42` / `rgba(242,174,66,0.16)` / `0.32` | 告警、非阻断提醒 |
| `fail` / `failSolid` / `failBg` | `#BF262D` / `#BF262D` / `#FDECED` | `#F46C71` / `#C9333A` / `rgba(244,108,113,0.16)` | 失败、阻断、L1 急停锁定 |
| `unknown` / `unknownBg` | `#5F43A8` / `#F2EEFC` | `#B299F8` / `rgba(178,153,248,0.16)` | 未知、探测待定 |
| `skip` / `skipBg` | `#5D6D67` / `#EDF1EF` | `#94A6A0` / `rgba(148,166,160,0.15)` | 已跳过（绝不呈绿色） |
| 矩阵 5 态格色 | `#1A936F` / `#E59A24` / `#D6363C` / `#7B5DC7` / `#C5D0CC` | `#22A57C` / `#E39A29` / `#DE474D` / `#9578E8` / `#465550` | 22 格全景脉冲矩阵块色与图例色块 |

### 2. 核心交互组件与数据绑定要点

1. **主窗口双栏骨架（`MoriView`）**：
   - 左栏固定 `214pt` 宽，顶部预留 macOS 交通灯区（`28pt` 顶部安全距，与 `.windowStyle(.hiddenTitleBar)` 配合自然融为一体），不显示多余窗口标题文字；
   - 品牌头 `40×40` 新图标 + `Mori`（`19pt bold`）+ 版本胶囊 + `统一环境门禁`；
   - 侧栏「环境门禁检测」Tab 右侧实时角标：若 `report.blockingFailures` 非空显示红底「阻断」；否则若存在非 `pass`/`skip` 项显示琥珀数字；全绿显示松绿「22/22」；
   - 页头严格单行齐排（`HStack` + `.lineLimit(1)` + `.fixedSize(horizontal: true, vertical: false)`），防止 980pt 窄窗下按钮折行；
   - 右下底栏 `34pt` 高，展示脉冲点 + 态势文案 + `指纹 <configFingerprint前12位>` + 最近检测时间与缓存有效/待刷新态。
2. **22 项统一门禁全景矩阵（`MoriGatePulseMatrix`）**：
   - 布局：`HStack` 内左 8 格（`CheckID.hardChecks`，中心叠加 `4×4pt` 85% 白色圆点标识不可关闭硬门禁）+ `2pt × 20pt` 竖线分隔 + 右 14 格（`CheckID.configurableChecks`）；
   - 右上展示 `通过 X · 告警 Y · 失败 Z`（`unknown > 0` 追加 `未知`，`skip > 0` 追加 `跳过`），概览页右侧附「展开全部 22 项」按钮；
   - 底部图例固定完整列齐 5 态：`通过 / 告警 / 失败 / 未知 / 跳过`；
   - 点击任意一格调用 `model.navigateToGate(checkID: item.id)`，切入「环境门禁检测」Tab、自动切换筛选为 `全部 22 项`、高亮该格并以 `ScrollViewReader` 平滑滚动到对应浮起卡片。
3. **「环境门禁检测」6 域固定原序与原地浮起展开卡（`EnvironmentGateView`）**：
   - 始终按 `CheckDomain.activeDomains` 6 域原序及各域内 `CheckID.checks(in:)` 原序遍历，**不提供任何重排/置顶开关**；
   - 顶部概览合并卡：左半三路出口（国内参照 / Cloudflare / Claude AI）受 `model.hideIP` 掩码控制；右半 `48×48` SwiftUI `Circle().trim(from: 0, to: score/100)` 环形仪表（`score == 0` 或 `nil` 时不绘制前景弧线避免孤点）+ 主 Provider + 住宅/机房胶囊 + `ASN · Org · CIDR` + 单行 5 枚风控芯片（`VPN` / `Proxy` / `Tor` / `爬虫` / `滥用`，命中呈绯红底加粗）；
   - 列表行点击切换展开项 `expandedCheckID`（单展开焦点机制，与 `dir-1.html` Things 3 浮卡 1:1 一致；展开态卡片施加 `elevatedBg` + `14pt` 圆角 + 双层柔和阴影 + 负水平内边距微扩），展开态下摘要放开多行完整换行（`.lineLimit(nil)`），折叠态保持单行省略（`.lineLimit(1)`）；
   - `leak.nic_dns` 展开态采用 5 列等宽比例网格（`物理网卡（优先级）` / `连接状态` 固定单行 `.fixedSize(horizontal: true, vertical: false)` / `静态 DNS` / `scutil scoped 实时 DNS` / `单卡判定`），已停用网卡使用 `nicDisabledBg` 降噪；
   - 「导出脱敏诊断」点击打开 `MoriDiagnosticsPreviewSheet`，先展示 `DiagnosticsExporter` 生成的脱敏 JSON（已正则擦除公网 IPv4/IPv6、CIDR、API Key 与环境变量值），支持一键「复制 JSON」或调用 `NSSavePanel` 保存为 `.json` 文件。
4. **「出口与规则」2 模式与全展开表单（`MoriView.settingsContent`）**：
   - 策略模式卡片仅 2 列：`均衡守护`（附「默认」松绿胶囊，应用 `.standard`）与 `严格门禁`（附「严控启动」琥珀胶囊，应用 `.strict`）；若 `draft.auditPolicy.matchedPreset` 不为 `.standard` 或 `.strict`（含 `.custom` / 存量 `.minimal`），在卡片标题栏旁显示「已逐项微调」中性胶囊；
   - 所有既有能力均直接展开在对应 `.pref-group` 卡片内：10 国受限实时校验红框提示并禁用保存、3 项细粒度开关、4 选 1 IP 信誉源（含自定义 HTTPS URL、不回显 API Key 的安全输入 + 更新/清除密钥、0–100 风险阈值、1–30 缓存天数、`IP2PROXY.BIN` 路径）+ 底部直接展开「4 源 ASN + PeeringDB 回退」开关、指定出口 IP（含「使用当前出口」）、保护对象复选框与直接展开的「Claude Desktop 路径」「Claude Code 路径」输入框。
5. **跨窗口路由状态（`MoriModel`）**：
   - 新增 `@Published var activePage: MoriPage = .overview`、`@Published var focusedCheckID: CheckID?` 及方法 `navigateToGate(checkID: CheckID? = nil)`、`navigateToOverview()`；
   - `MoriView` 绑定 `$model.activePage` 并监听 `model.focusedCheckID`，保证主窗口与后续 SPEC 2 状态栏弹出窗共用单一导航真相源。

### 3. 独立 Review 需求

- **是否需要独立 Review**：**需要**（在 `ak-dev` 完成后、`ak-ship` 前执行 `ak-code-review`）。
- **理由**：同时命中跨模块改动（`MoriCore`、`MoriApp`、`scripts/make-icon.swift`、`scripts/prepare-release.py`、`MoriAppTests`）、持久事件数据向后兼容（`MoriEvent` 分类扩展与旧 `events.json` 解码）及大范围 UI 重写（涉及启动门禁按钮状态、10 国受限保存阻断、脱敏诊断导出与发布混淆安全边界）。

---

## 验收标准

### A. 设计系统、图标资产与数据契约（`MoriCore` & 构建链）

1. **AC-01（新版「森之拱门锁盾」图标打包与资源落地）**：运行 `bash scripts/build-app.sh` 后，`dist/Mori.app/Contents/Resources/MoriSafe.icns`、`MoriMascot.png` 与 `dist/mori-icon-preview.png` 均由更新后的 `assets/icon.png`（`mori-icon-a.png`）生成且非旧卡通挂锁；`python3 scripts/verify-release.py dist/Mori.app` 通过且无未混淆敏感标记泄漏。
2. **AC-02（事件分类与存量数据向后兼容）**：读取仅含 `(id, time, text)` 的旧版 `events.json` 可无报错解码为有效 `[MoriEvent]`；读取不含新字段或含旧 `.minimal` 动作组合的 `state.json` 可成功加载且不触发错误修复；`AuditPolicyConfig` 在 UI 仅暴露 2 档模式时仍拒绝任何把 8 项 `Hard` 规则设为 `warn`/`skip` 的输入。
3. **AC-03（跨窗口导航路由契约）**：调用 `model.navigateToGate(checkID: .leakNICDNS)` 后，`model.activePage == .environmentGate` 且 `model.focusedCheckID == .leakNICDNS`；调用 `model.navigateToOverview()` 后 `model.activePage == .overview`。

### B. 用户可见界面与交互验收（`MoriApp` 呈现层 · 1:1 对照 `dir-1.html`）

4. **AC-04（双栏外壳、5 Tab 侧栏与跟随系统深浅色渲染）**：在 `NSWindow`（`1080×800` 及 `980×720`）中分别以 `.light` 与 `.dark` 外观渲染 `MoriView`：
   - 左侧栏显示新版图标、`Mori`、版本号、「统一环境门禁」、5 个 Tab（「保护概览」「环境门禁检测」「出口与规则」「保护测试」「事件记录」）、「环境门禁检测」实时状态角标及底部守卫心跳卡（含 `#指纹前8位`）；无旧 `ACCOUNT` 眉标、「Coffee检测」或「VPN检测」；
   - 浅色底为冷瓷白/松青系、深色底为深松炭/翡翠系，两者均无硬编码白块刺眼溢出或文字不可读，页头按钮单行不折行。
5. **AC-05（「保护概览」1:1 布局、色温与门禁联动）**：用户打开「保护概览」，主态势卡内直接可见状态标题、状态胶囊、「启动 Claude Desktop」「启动 Claude Code」与「暂停保护 / 启用保护」（L1 锁定时可见「重新检查并解锁」且启动按钮禁用；L2 阻断时启动按钮禁用并明示阻断项归因）；中段可见 **22 项统一门禁全景矩阵**（左 8 硬门禁 + 右 14 可配项 + 5 态图例「通过 / 告警 / 失败 / 未知 / 跳过」），点击矩阵某格直接跳转至「环境门禁检测」并展开该项；下段双栏账本卡完整呈现出口 IP（支持行内「隐藏 IP」掩码）、活动路径、信任评分、ASN、安装路径与动态活跃网卡数量。
6. **AC-06（「环境门禁检测」6 域固定原序、原地浮卡与脱敏预览）**：用户在侧栏点击「环境门禁检测」，主区域可见：
   - 顶部单行 4 按钮（`隐藏 IP`、`打开原站`、`导出脱敏诊断`、`立即全检`）、三路出口对照卡、`48pt` Trust Score 环形分值（0 分无孤点）与单行 5 项风控标记（VPN / Proxy / Tor / 爬虫 / 滥用）；
   - 筛选条仅含 4 档筛选胶囊与固定顺序说明，**不存在排序切换按钮**，6 大域严格按「网络路径与接管安全 → 出口合规、一致性与生态可用性 → IP 信誉与网络画像 → 协议与旁路防泄露 → 系统与浏览器环境指纹审计 → 进程、门禁与 CLI 运行卫生」原序渲染；
   - 点击任意行原地浮起为展开卡片且长摘要完整显示不截断；展开「物理网卡 DNS 安全（多网卡）」可见全部 5 列且「连接状态」单行不折行；`.systemHTTPS` 下展开「WebRTC / UDP 防泄露」可见行内「强制实测 UDP」按钮；点击「导出脱敏诊断」弹出脱敏 JSON 预览窗（不含公网 IP 与 API Key）并支持复制与保存。
7. **AC-07（「出口与规则」2 档策略模式与全展开配置）**：用户进入「出口与规则」，策略模式区**仅显示「均衡守护」与「严格门禁」2 张卡片**（不存在「仅硬门禁 / 轻量快速」卡片），逐项微调后标题栏展示「已逐项微调」胶囊；输入受限国家码（如 `CN` / `HK`）立即报红并禁用「保存并重新检查」；「IP 信誉数据源」中切换到「自定义 HTTPS 信誉源」可直接操作接口 URL、密钥更新/清除、风险阈值与缓存天数，且分组底部直接展开「4 源 ASN + PeeringDB 回退」开关；底部直接展开「指定出口 IP」及「保护对象与安装位置（可选）」两项自定义路径输入框。
8. **AC-08（「保护测试」与「事件记录」分类筛选）**：用户进入「保护测试」可见 6 项沙盒演练网格（点击后在深松等宽终端区输出 L1/L2 对照结果）与「测试真实急停…」按钮；进入「事件记录」可见 5 类筛选胶囊（全部记录 / 门禁审计 / 启动许可 / 策略配置 / 进程监测），点击分类后仅展示对应类别事件且受 `隐藏 IP` 掩码保护。

---

## 验证计划

| 阶段 | 命令 | 覆盖验收项与预期信号 |
|---|---|---|
| 编译与类型检查 | `swift build --disable-sandbox` | `MoriCore` / `MoriApp` / `MoriDiagnostics` 全模块零错误零警告编译通过 |
| 聚焦核心与兼容单测 | `swift test --disable-sandbox --filter "UnifiedGateRuleTests\|StateMigrationTests\|ProtectionGateTests"` | AC-02、AC-03 通过：验证 2 档模式切换、Hard 不可降级、旧版 `state.json`/`events.json` 兼容解码及跨窗路由状态 |
| 聚焦 UI 呈现层测试 | `swift test --disable-sandbox --filter EnvironmentGatePresentationTests` | AC-04 ~ AC-08 通过：真实 `NSWindow` + `NSHostingView` + `ImageRenderer` + Vision OCR 断言浅色与深色模式渲染、5 Tab 侧栏、22 格矩阵与 5 态图例、固定 6 域原序（无排序开关）、2 档策略预设、全展开设置项、多网卡表头单行不折行、脱敏预览及事件分类筛选 |
| 全量测试套件 | `swift test --disable-sandbox` | `MoriCoreTests` + `MoriAppTests` 100% 通过，零回归 |
| 专项脚本回归 | `bash scripts/verify-protection.sh`、`bash scripts/verify-resources.sh 1000` | 发布混淆转换（含全部新增 `Mori*` 视图类型）与 Release 全量测试通过；压力测试无资源/内存泄漏 |
| 打包与产物核验 | `bash scripts/build-app.sh` | AC-01 通过：生成带新版「森之拱门锁盾」图标的 `dist/Mori.app` 且内嵌 `python3 scripts/verify-release.py dist/Mori.app` 通过 |
| 视觉 1:1 对照核验 | 启动 `dist/Mori.app` 分别在 macOS 浅色与深色系统外观下逐屏对照 `docs/design/unified-environment-gate/design-demos/dir-1.html`（及 `polish/dir-1/round-2/` 截图） | 主窗 5 Tab、22 格矩阵、原地浮起展开卡、多网卡表格与新图标在 Dock/窗口内与设计稿 1:1 吻合 |

---

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-03 | `swift build --disable-sandbox` | PASS | 全模块零错误零警告编译通过 |
| 2026-12-03 | `swift test --disable-sandbox` | PASS | `MoriCoreTests` 121 项 + `MoriAppTests` 24 项 = 145/145 全部通过（含浅/深色 `NSWindow` 实屏 OCR、22 格矩阵、固定 6 域原序、2 档策略、L2 阻断与非阻断计数、重复跳转与事件真实分类筛选） |
| 2026-12-03 | `bash scripts/verify-protection.sh` | PASS | 混淆转换覆盖 117 个类型名、545 处敏感字面量、459 处片段，Release 全量 145 项测试通过 |
| 2026-12-03 | `bash scripts/verify-resources.sh 1000` | PASS | 全阶段句柄/端口/内存占用平稳收敛（`PASS: all resource stages plateaued after warm-up`） |
| 2026-12-03 | `bash scripts/build-app.sh` | PASS | 产出带新版「森之拱门锁盾」图标的 `dist/Mori.app`；`verify-release.py` 通过；已核查发布二进制零敏感枚举中文明文泄漏 |
| 2026-12-03 | 独立 Code Review（`ak-code-review`） | PASS（Approved） | 首轮独立审查发现 4 High / 7 Medium / 4 Low 并全部修复补测；复核覆盖 11/11 改动文件 + 2 个测试文件与发布产物，零残余缺陷批准通过 |

---

## 变更日志

- **2026-12-03**：完成 SPEC 1 全部代码实施、废弃代码清理、1:1 实屏视觉核验、全量构建/测试/保护/压力/打包验证及独立 Code Review 闭环，状态更新为「已完成」。
- **2026-12-03**：创建初稿（需求 ID `261203-4n1`），定义 Mori 主应用 UI 全面改版与新产品图标替换方案，1:1 复原已定稿的 `dir-1.html`「静守纸面」交互设计稿，并为配套 macOS 状态栏 SPEC（`261203-xcm`）预留跨窗口路由契约。

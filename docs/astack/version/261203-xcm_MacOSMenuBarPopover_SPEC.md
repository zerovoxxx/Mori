# macOS 状态栏图标与状态栏弹出菜单（MenuBarExtra · 1:1 复原设计稿）

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261203-xcm |
> | 文档状态 | 已完成 |
> | 发布版本 | 未定 |
> | 创建日期 | 2026-12-03 |
> | 最后更新 | 2026-12-05 |
> | 作者 | zerovoxxx |
> | 关联文档 | 前置核心规则 SPEC：[261202-00g_UnifiedEnvironmentGate_SPEC.md](261202-00g_UnifiedEnvironmentGate_SPEC.md)；前置主窗口改版 SPEC：[261203-4n1_MainAppUIRedesign_SPEC.md](261203-4n1_MainAppUIRedesign_SPEC.md)；主窗口交互设计稿：[dir-1.html](../../design/unified-environment-gate/design-demos/dir-1.html)；状态栏与弹出菜单专题稿：[menubar-design.html](../../design/unified-environment-gate/design-demos/menubar-design.html)；打磨记录：[polish-log.md](../../design/unified-environment-gate/polish-log.md) |
> | 一句话目标 | 在 macOS 顶部状态栏提供 5 态原生拱门图标与 364pt 卡片式 `MenuBarExtra`（`.window` 样式）弹出菜单，1:1 复原 `dir-1.html` 与 `menubar-design.html` 设计稿，让用户在关窗驻留态下点一下状态栏即可快速查看 22 项环境门禁检测并受管启动 Claude。 |

---

2026-12-05 起，状态栏与弹出窗使用[「梅紫守望」图标](../../design/app-icon-redesign/polish-log.md#定稿)。状态栏用眼睛中心点显示保护、提醒、启动拦截和观察状态，锁定时显示带叉守望眼和「已锁定」。下文记录状态栏初版图标的设计和验收。

## 目标与非目标

### 目标（可验证结果）

1. **5 态原生 macOS 状态栏图标（`MoriStatusBarLabel`）**：
   - 基于新版「森之拱门锁盾」`16×16pt` 单色模板轮廓（自动适配浅色与深色 macOS 菜单栏）+ 右下角 `5.5pt` 抠边语义微点，一眼区分 5 种运行态势：
     - **保护运行中**：单色拱门 + 松绿实心点（伴随文案 `<国家码> · 保护中`）；
     - **非阻断提醒**（存在 `≥ 3` 项非阻断告警）：单色拱门 + 琥珀实心点（伴随文案 `<国家码> · <N> 提醒`）；
     - **L2 门禁阻断**：单色拱门 + 绯红实心点（伴随文案 `门禁阻断`）；
     - **L1 急停锁定**：绯红实心带叉警示拱门 + **始终强制伴随「已锁定」红标**（即便设为紧凑纯图标模式也绝不隐藏，防漏看高危锁定）；
     - **观察模式（保护暂停）**：54% 透明度单色拱门 + 右下角空心灰环（伴随文案 `观察中`）；
   - 支持两种状态栏标签密度切换：**紧凑纯图标（默认，适合刘海屏 MacBook）** 与 **图标 + 地区与态势（大屏可选）**，偏好独立保存在应用 `UserDefaults`，不污染 `MoriSettings` 与 `configFingerprint`。
2. **364pt 五层卡片式状态栏弹出菜单（`MoriMenuBarPopoverView` · `.menuBarExtraStyle(.window)`）**：
   - **Layer 1 · 态势控制头**：`34×34` 拱门图标（L1 锁定时切绯红锁盾）+ 状态标题与硬门禁/提醒计数 + 右侧 `28×28`「隐藏 IP」与「立即全检」小按钮（扫描中旋转动画并支持点击取消）；
   - **Layer 2 · 快速启动双按键**：并排 `36pt` 高「Claude Desktop」（主色）与「Claude Code」（描边）按钮，严格复用 `MoriModel.launchDesktop()` / `launchCLI()` 的完整 L1+L2 门禁复核；仅在 L1 急停锁定、L2 门禁阻断或观察模式时紧贴下方展示 1 行精准归因条与「重新检查并解锁 / 去主窗 / 立即启用」入口；
   - **Layer 3 · 出口与信誉速览条**：单张冷瓷嵌板并排呈现当前 Claude AI 出口 IP（`monospacedDigit`、联动全局 `hideIP` 掩码为 `••••••••`）、路径标签（`TUN <iface>` / `HTTPS :<port>`）、归属地与目标地区，以及 `34×34` Trust Score 环形分值（0 分不绘孤立圆点）；
   - **Layer 4 · 环境门禁快速检视（独立滚动区 `maxHeight: 278pt`，整窗高度封顶 `≤ 590pt`）**：
     - 标题栏显示 `环境门禁 22 项` + `硬 x/8` 胶囊 + 2 段切换 **`需关注 (N)` / `6 域总览`**；
     - 同源 **22 格迷你脉冲矩阵**（左 8 格带白点不可关闭硬门禁 \| 分隔线 \| 右 14 格可配项）；
     - **点击任意格或列表行原地展开迷你检视抽屉（Quick Peek）**：展示规则名、`L1/L2`、状态胶囊、完整摘要；`leak.nic_dns` 展示紧凑全部物理网卡逐卡状态；`.systemHTTPS` 下 `leak.webrtc_udp` 行内露出可点的「强制实测 UDP」按钮；非硬门禁可配项提供行内迷你 **`阻断 / 告警 / 跳过`** 实时切换（切为阻断后上方快速启动按键立即重算锁定）；右下角「在主窗查看」一键打开主窗并滚动定位到该检查项；
     - `需关注` 视图按 6 大域固定原序仅列非 `pass`/`skip` 项（若唯一异常项已在 Quick Peek 展开则不重复渲染；0 异常展示松绿安心条）；`6 域总览` 视图按 6 大域固定原序折叠展开全部 22 项；
   - **Layer 5 · 底部操作与守卫脚栏**：快速唤起主窗（「保护概览」「环境门禁检测」）、轻量「暂停保护 / 启用保护」、底部 `2s/10s · #<fingerprint前8位>` 与带二次确认的「退出并停止保护」。
3. **关窗驻留与跨窗口无缝闭环**：
   - 关闭主窗口后状态栏持续实时刷新；首次点击打开状态栏弹出菜单时，若尚未完成本轮 L2 全检，按需触发 `model.enterEnvironmentGateTab()`（沿用冷启动分层方案 A，不破坏冷启动零外探原则）；
   - 点击弹出菜单内「保护概览」「环境门禁检测」「去主窗」「在主窗查看」时，经 `261203-4n1` 预留的跨窗口导航路由激活主窗口并直达对应 Tab 与展开卡片，同时自动收起弹出菜单。

### 非目标（明确不做）

- **不改变既有退出与急停安全语义**：不绕过启动前的 L1+L2 完整门禁复核、不放宽 10 国受限区或 `SessionGate` 配置指纹校验、不取消退出前二次确认对话框。
- **不把主窗口的完整配置表单（「出口与规则」/「保护测试」/「事件记录」）塞进状态栏弹出窗**：弹出窗聚焦「快速看门禁 + 快速启 Claude + 紧急解锁/暂停」，复杂规则配置统一跳转主窗口处理。
- **不引入新的系统常驻进程或第三方状态栏框架**：仅使用 macOS 13+ 原生 SwiftUI `MenuBarExtra` + `.menuBarExtraStyle(.window)` 与现有单实例 `MoriModel`。
- **不在状态栏中暴露明文公网 IP、密钥或第三方商业品牌 Logo**。

### 关键假设与已确认策略

1. **前置依赖**：依赖 [261203-4n1_MainAppUIRedesign_SPEC.md](261203-4n1_MainAppUIRedesign_SPEC.md) 提供的 `MoriTheme`（浅/深色 token）、`MoriArchSymbol`（拱门矢量图标）、`MoriPill` 与 `MoriModel` 跨窗导航接口（`activePage` / `focusedCheckID` / `navigateToGate(checkID:)` / `navigateToOverview()`）。建议按 `261203-4n1` → `261203-xcm` 顺序实施。
2. **状态栏密度偏好存储边界**：状态栏显示模式（`.compact` 紧凑纯图标默认 / `.withStatusText` 图标+地区与态势）属于纯界面显示偏好，写入应用 `UserDefaults`（键名 `mori.ui.statusBarDisplayMode`），**绝不写入 `MoriSettings`**，避免切换状态栏外观导致 `configFingerprint` 变化、缓存作废或 `SessionPermit` 失效。
3. **单数据源与同步一致性**：`MenuBarExtra` 与主窗口 `Window("Mori", id: "main")` 严格绑定同一个 `@StateObject private var model: MoriModel`，确保「隐藏 IP」、行内 `阻断/告警/跳过` 切换、强制 UDP 实测、立即全检、暂停/启用保护与手动解锁在弹出窗与主窗口之间零延迟同步。
4. **macOS 系统版本支持**：`Package.swift` 声明 `.macOS(.v13)`；SwiftUI `MenuBarExtra` 与 `.menuBarExtraStyle(.window)` 均原生支持 macOS 13.0+，且自动获得系统毛玻璃底板、顶角指针与跟随浅/深色系统外观能力。

---

## 外部参照与设计取舍

### 外部参照分析

- **macOS Control Center / Tailscale / Little Snitch 菜单栏弹出窗**：借鉴单色模板状态栏图标 + 微小状态徽点（不抢夺系统菜单栏视觉权重）、`~360pt` 宽度固定卡片弹出窗、顶部单行状态头 + 高频主动作区 + 紧凑摘要条 + 底部系统操作脚的五层布局节奏。
- **本仓既有 `dir-1.html` 设计语言**：不引入第二套皮肤，复用同一套 22 格统一门禁脉冲矩阵、6 大域固定原序与 Things 3 风格原地迷你检视抽屉，把主窗口核心价值压缩到 364pt 空间中。

### 本次设计取舍与决策记录

| 决策 | 方案与推荐 | 结论 | 确认方式 |
|---|---|---|---|
| 状态栏菜单承载形态 | A：沿用原生文本菜单（`.menu`），仅展示文字与跳转 / B：升级为 `.menuBarExtraStyle(.window)` 364pt 五层交互弹出窗，支持窗内速查 22 项门禁与快速启动；推荐 B | B（1:1 复原 `dir-1.html` & `menubar-design.html`） | 用户确认 |
| 状态栏默认密度 | A（推荐）：默认紧凑纯图标（16pt 拱门 + 5.5pt 语义点，L1 锁定强制显「已锁定」红标），同时提供 `UserDefaults` 选项切为「图标 + 地区与态势」 / B：始终展示长文字状态；推荐 A（刘海屏 MacBook 友好，不挤压状态栏） | A（推荐） | 用户确认 |
| 状态栏偏好存储位置 | A：写入 `MoriSettings` / B（推荐）：写入应用 `UserDefaults`（与 `configFingerprint` 解耦，切换状态栏密度不触发门禁缓存失效与许可重建）；推荐 B | B | 用户授权（技术实现边界） |
| 弹出窗内「暂停保护 / 启用保护」确认方式 | A（推荐）：触发与主窗口一致的 `NSAlert` 二次确认（防误触暂停自动急停保护或意外中断运行中任务） / B：弹出窗内点击即刻切换无确认；推荐 A | A（推荐） | 用户确认 |

---

## 变更范围

### 1. 新增文件

| 文件路径 | 所属模块 | 职责 |
|---|---|---|
| `Sources/MoriApp/MoriStatusBarLabel.swift` | `MoriApp` | 5 态 macOS 状态栏图标渲染器（使用 `NSImage` 矢量绘制 `16×16pt` 单色模板拱门 + 5.5pt 语义微点 / L1 锁态绯红带叉拱门，适配 macOS 浅/深菜单栏与 Retina `@2x`；按 `MoriStatusBarDisplayMode` 渲染紧凑纯图标或伴随简短态势文案，L1 锁定始终显示「已锁定」） |
| `Sources/MoriApp/MoriMenuBarPopoverView.swift` | `MoriApp` | 1:1 复原 `dir-1.html` / `menubar-design.html` 的 `364pt` 五层状态栏弹出窗（态势控制头、快速启动双键与阻断/锁定归因条、出口与 34pt Trust 环、22 格迷你门禁矩阵 + `需关注 / 6 域总览` + 原地迷你检视抽屉 + 底部操作脚与状态栏密度切换入口） |
| `Tests/MoriAppTests/MenuBarPopoverPresentationTests.swift` | `MoriAppTests` | 使用 `ImageRenderer` + Vision OCR 断言 `MoriStatusBarLabel` 5 态表现、`MoriMenuBarPopoverView` 在 `TUN 正常放行` / `HTTPS 代理告警` / `L2 门禁阻断` / `L1 急停锁定` / `观察模式` 下浅色与深色渲染、快速启动禁用与归因、原地多网卡速查、强制实测 UDP、行内策略切换联动与跨窗口跳转 |

### 2. 修改文件

| 文件路径 | 所属模块 | 职责与改动点 |
|---|---|---|
| `Sources/MoriApp/Entry.swift` | `MoriApp` | 将 `MenuBarExtra` 从系统纯文本菜单升级为 `.menuBarExtraStyle(.window)`：标签替换为 `MoriStatusBarLabel(model:displayMode:)`，内容替换为 `MoriMenuBarPopoverHost` / `MoriMenuBarPopoverView`；移除旧版简化 `MenuContents`；接入跨窗唤起主窗（`openWindow(id: "main")` + `NSApplication.shared.activate(ignoringOtherApps: true)`）、`confirmToggleProtection()`（方案 A 二次确认）与 `confirmQuit()` 复用，并记录菜单栏弹出窗可见态以驱动关窗通知回退 |
| `Sources/MoriApp/MoriModel.swift` | `MoriApp` | 新增 `MoriStatusBarDisplayMode`、`MoriStatusBarPosture`、5 态只读计算属性 `statusBarPosture`、`verifiedExitCountryCode` / `statusBarCountryCode` 及菜单栏展开按需触发方法 `openMenuBarPopover()`（复用冷启动分层策略）；清理无引用的旧摘要属性 `statusTitle`、`statusDetail`、`lastChecked` |
| `Sources/MoriApp/MoriGatePulseMatrix.swift` | `MoriApp` | 增加 `compactMini: Bool` 紧凑形态（`15pt` 格高、`2.5pt` 格距、`3pt` 中心硬门禁白点、`1.5×14pt` 分隔线），与主窗口 22 格全景脉冲矩阵同源复用 |
| `Sources/MoriApp/MoriView.swift` | `MoriApp` | 在「出口与规则」底部增加一项轻量界面偏好开关「在 macOS 状态栏显示地区与态势文字」（读写同一 `@AppStorage("mori.ui.statusBarDisplayMode")`），方便用户随屏幕空间切换紧凑/伴随文字密度 |
| `Sources/MoriApp/WindowLifecycle.swift` | `MoriApp` | 新增 `MoriAppDelegate.bindNoticeFallback(to:)` 与 `isMenuBarPopoverVisible`，当主窗口与菜单栏弹出窗均未显示时将脱敏后的 `model.notice` 通过原生提示框呈现，防止关窗触发失败无反馈 |
| `scripts/prepare-release.py` | 发布脚本 | 移除已删除的过期条目 `MenuContents`，确认新增 `MoriStatusBarLabel`、`MoriMenuBarPopoverView` 等 11 个 `Mori*` 类型全部命中 `TYPE_PREFIXES` 自动混淆 |
| `Sources/MoriCore/`、`scripts/check-resources.swift` | 清理废弃代码 | 清理 `AuditModels.swift`、`HostEnvironmentInspector.swift`、`Inspection.swift`、`MoriIdentity.swift`、`Policy.swift` 中无引用的旧辅助属性/方法及 `check-resources.swift` 的冗余 `import AppKit` |

### 3. 删除文件

- 无删除文件（仅在 `Entry.swift` 内以 `MoriMenuBarPopoverView` 替换旧内联 `MenuContents`）。

### 4. 存量兼容与回滚方案

- **存量兼容**：不修改任何磁盘持久化文件格式；首次升级后 `mori.ui.statusBarDisplayMode` 默认 `.compact`（紧凑纯图标，L1 锁定仍强制显红标）。
- **回滚方案**：若需回退，只需还原 `Entry.swift` 中的 `MenuBarExtra` 并移除新增的两个视图文件与测试文件即可恢复旧版原生文本菜单，不影响主窗口与 `MoriCore`。

---

## 实现说明

### 1. macOS 状态栏 5 态图标渲染细节（`MoriStatusBarLabel.swift`）

由于 macOS `MenuBarExtra` 的 `label:` 在菜单栏渲染中对彩色叠加与 Retina 锐度有严格要求，推荐用 `NSImage(size: NSSize(width: 18, height: 18), flipped: false)` 结合 `CoreGraphics` / `NSBezierPath` 精确绘制（或 SwiftUI `HStack` + 预渲染矢量 `Image(nsImage:)`）：

| 运行状态 | 触发判定（`MoriStatusBarPosture`） | 图标与微点绘制 | 紧凑模式文案 | 伴随文字模式文案 |
|---|---|---|---|---|
| 保护运行中 | `enabled && lockedReason == nil && !hasBlocking && warnCount < 3` | 单色拱门模板轮廓 + 右下角 `5.5pt` 松绿点（浅 `#1A936F` / 暗 `#32D09D`，带抠边环） | 无 | `<国家码> · 保护中` |
| 非阻断提醒 | `enabled && lockedReason == nil && !hasBlocking && warnCount >= 3` | 单色拱门模板轮廓 + 右下角 `5.5pt` 琥珀点（浅 `#DF8D14` / 暗 `#F5B342`） | 无 | `<国家码> · <N> 提醒` |
| L2 门禁阻断 | `enabled && lockedReason == nil && l2Decision == .wait` | 单色拱门模板轮廓 + 右下角 `5.5pt` 绯红点（浅 `#D42E35` / 暗 `#F7646A`） | 无 | `门禁阻断` |
| L1 急停锁定 | `lockedReason != nil` | 绯红实心带白色交叉警示拱门（非 template，始终高对比） | **`已锁定`（强制显示）** | **`已锁定`** |
| 观察模式 | `!enabled && lockedReason == nil` | 54% 透明度单色拱门 + 右下角空心灰环 | 无 | `观察中` |

> **关键约束**：菜单栏按钮打开时沿用 macOS 系统原生中性半透明高亮，**绝不把异常或阻断态文字染成松青绿**（已在 `menubar-design.html` Round 2 实屏打磨验证）。

### 2. 364pt 五层状态栏弹出窗实现要点（`MoriMenuBarPopoverView.swift`）

1. **尺寸与滚动预算（对齐 Round 2 实屏打磨标准）**：
   - 固定宽度 `frame(width: 364)`，高度自适应且整窗上限 `590pt`；
   - 第 4 层（门禁快速检视区）内部使用 `ScrollView` 且限制 `maxHeight: 278pt`，确保在 8–14 项异常同时展开原地速览抽屉时，底部的第 5 层「保护概览 / 环境门禁检测 / 暂停保护 / 退出并停止保护」永远完整可见不被视口底边裁切。
2. **快速启动与安全门禁联动（Layer 2）**：
   - 「Claude Desktop」按钮禁用条件：`!model.canLaunchManaged || !model.state.settings.protectDesktop || model.checking || model.stopping`；点击调用 `model.launchDesktop()` 并在成功触发后通过 `@Environment(\.dismiss)` 关闭弹出窗；
   - 「Claude Code」按钮禁用条件：`!model.canLaunchManaged || !model.state.settings.protectCLI || model.checking || model.stopping`；点击调用 `model.launchCLI()` 并收起弹出窗；
   - 阻断/锁定/观察态归因条仅在对应异常态出现（健康态零占位）：
     - `lockedReason != nil` → 绯红条 + `重新检查并解锁`（调用 `model.recover()`）；
     - `l2Decision == .wait` → 绯红条点名 `report.blockingFailures.first?.id.title` 并明示「不急停运行中进程」+ `去主窗`（调用 `navigateToGate(checkID:)` 并激活主窗）；
     - `!state.enabled` → 琥珀条「启用保护后方可执行受管启动」+ `立即启用`。
3. **22 格迷你门禁矩阵与原地迷你检视（Layer 4）**：
   - 复用 `MoriGatePulseMatrix` 的紧凑模式（`compactMini: true`，格高 `15pt`、格距 `2.5pt`，左 8 格带 `3pt` 中心白点硬门禁 \| `1.5pt` 分隔 \| 右 14 格可配项）；
   - 点击任意格或列表项切换本地 `@State private var peekCheckID: CheckID?` 原地展开 `MoriMenuBarPeekCard`：
     - 展示名称、`L1/L2`、状态胶囊、完整换行摘要；
     - `leak.nic_dns` 展示紧凑全部物理网卡逐卡状态（名称 + `enX` + DNS/模式 + 单卡状态胶囊）；
     - `leak.webrtc_udp` 且 `model.transport == .systemHTTPS` 时行内展示「强制实测 UDP」按钮（调用 `model.runForcedSTUNProbe()`）；
     - 非硬门禁项展示迷你 `阻断 / 告警 / 跳过` 3 段控制器（调用 `model.updateCheckAction(action, for: id)`，变更后实时重算 `auditReport` 与上方快速启动按钮状态）；硬门禁显示锁标「硬门禁不可关」；
     - 右下角「在主窗查看」调用 `model.navigateToGate(checkID: item.id)`、`openWindow(id: "main")`、`NSApp.activate(ignoringOtherApps: true)` 并关闭弹出窗；
   - **避免重复截断**：在 `需关注` 视图中，若总异常项仅有 1 项且该项已在上方 `peekCheckID` 原地展开，不再在下方重复渲染同一单行；若 `0` 项异常则展示松绿安心条「22 项环境门禁全部健康，未发现异常项」。
   - **`6 域总览` 视图**：严格按 `CheckDomain.activeDomains` 6 域原序列出各域通过率（如 `2/2`、`3/4`），点击某域展开其下检查项，点击任一项即可在上方原地展开迷你检视。
4. **退出与保护切换安全闭环（Layer 5）**：
   - 「退出并停止保护」直接调用 `Entry.swift` 的 `confirmQuit()`（保护启用时先弹 `NSAlert` 二次确认，确认后 `cancelAudit()` → `pauseProtection()` → `terminate(nil)`）；
   - 「暂停保护 / 启用保护」默认经安全确认后调用 `model.pauseProtection()` / `model.enableProtection()`（具体是否弹窗见上方决策表）。

### 3. 独立 Review 需求

- **是否需要独立 Review**：**需要**（在 `ak-dev` 完成后、`ak-ship` 前执行 `ak-code-review`）。
- **理由**：改动应用入口 `Entry.swift` 与门禁启动/急停/退出快捷入口，且涉及 `MenuBarExtra` 窗口生命周期、冷启动零外探边界、隐私掩码与 `prepare-release.py` 发布混淆校验，属于跨层与安全敏感交互。

---

## 验收标准

### A. 状态栏态势计算与偏好隔离（`MoriApp` 模型层）

1. **AC-01（5 态状态栏判定与偏好指纹隔离）**：给定 5 组模型快照（健康放行、≥3 项非阻断提醒、L2 可配项阻断、L1 急停锁定、观察模式），`model.statusBarPosture` 依次精确产出 `.protected`、`.warning(count)`、`.l2Blocked`、`.l1Locked`、`.observing`；切换状态栏显示模式（`.compact` ↔ `.withStatusText`）前后，`model.auditReport.configFingerprint` 与 `MoriSettings` 序列化字节保持完全一致，不触发任何审计缓存失效。
2. **AC-02（按需冷启动分层不破环）**：应用冷启动且未点击状态栏菜单时，外部重探针调用次数保持为 `0`；调用 `model.openMenuBarPopover()` 模拟用户点击状态栏弹出菜单后，自动补齐完整 22 项 L2 审计结果且复用绑定缓存。

### B. 用户可见状态栏与弹出菜单验收（呈现层 · 1:1 对照 `dir-1.html` & `menubar-design.html`）

3. **AC-03（5 态状态栏图标浅/深色渲染与锁定强提示）**：在浅色与深色外观下分别渲染 `MoriStatusBarLabel` 全部 5 态：
   - 紧凑模式下保护运行中 / 提醒 / L2 阻断 / 观察模式不展示长文案、图标清晰带对应语义微点；**L1 急停锁定态即使在紧凑模式下也必须渲染绯红图标与「已锁定」文案**；
   - 伴随文字模式下正确展示 `<国家码> · 保护中`、`<国家码> · <N> 提醒`、`门禁阻断`、`已锁定`、`观察中`。
4. **AC-04（364pt 弹出窗五层结构、浅/深色适配与零裁切）**：在 `364pt` 宽度下分别以浅色与深色渲染 `MoriMenuBarPopoverView`（覆盖 `TUN 正常放行`、`HTTPS 代理告警`、`L2 门禁阻断`、`L1 急停锁定`、`观察模式`）：
   - 整窗高度不超过 `590pt`，顶部态势头、中间快速启动双键、出口与 34pt Trust 环（0 分无孤点）、22 格迷你矩阵、底部「保护概览」「环境门禁检测」「暂停/启用保护」「退出并停止保护」全部完整可见无底栏裁切；
   - 点击顶部「隐藏 IP」眼标后，弹出窗内出口 IP 与原地检视证据中的公网 IP 均掩码为 `••••••••` 且同步反映到 `model.hideIP`。
5. **AC-05（窗内快速启动与 L1/L2 门禁实时联动）**：
   - 健康放行态下「Claude Desktop」与「Claude Code」按钮可点击并触发受管启动；
   - L2 门禁阻断态下两启动按钮禁用、下方展示阻断归因条点名阻断规则且注明「不急停运行中进程」；
   - L1 急停锁定态下两启动按钮禁用、下方展示「重新检查并解锁」按钮；
   - 在弹出窗原地迷你检视中将一项失败的可配规则（如 `leak.nic_dns`）由「告警」切为「阻断」后，上方快速启动按钮立即变为禁用并出现阻断归因条（同步验证主窗口规则已更新）。
6. **AC-06（窗内快速查看 22 项门禁检测与跨窗精准定位）**：
   - 在弹出窗点击 22 格迷你矩阵或「需关注」列表中的 `leak.nic_dns`，原地展开全部物理网卡逐卡状态；当仅 1 项异常且已展开时下方不重复渲染同一行；
   - 在 `.systemHTTPS` 模式下点选 `leak.webrtc_udp`，原地检视内出现可点击的「强制实测 UDP」按钮；
   - 切换至「6 域总览」按固定 6 大域原序展示全部 6 域及通过率，点击某域可展开查看该域内检查项；
   - 点击原地检视右下角「在主窗查看」或阻断归因条「去主窗」，触发 `model.activePage == .environmentGate` 与 `model.focusedCheckID == 目标项` 并唤起主窗口。

---

## 验证计划

| 阶段 | 命令 | 覆盖验收项与预期信号 |
|---|---|---|
| 编译与类型检查 | `swift build --disable-sandbox` | `MoriCore` / `MoriApp` / `MoriDiagnostics` 零错误零警告编译通过 |
| 聚焦状态栏呈现与交互单测 | `swift test --disable-sandbox --filter MenuBarPopoverPresentationTests` | AC-01 ~ AC-06 通过：验证 5 态判定与 `UserDefaults` 指纹隔离、按需冷启动、5 态状态栏标签浅/深色渲染（含 L1 紧凑强显「已锁定」）、364pt 五层弹出窗 5 场景渲染无底栏裁切、行内策略切阻断联动启动按钮、多网卡速查、强制 UDP 实测、6 域固定原序与跨窗定位 |
| 主窗口与门禁回归测试 | `swift test --disable-sandbox --filter "EnvironmentGatePresentationTests\|ProtectionGateTests\|MoriModelLifecycleTests"` | 确认主窗口与弹出窗共享 `MoriModel` 无生命周期或状态同步回归 |
| 全量测试套件 | `swift test --disable-sandbox` | `MoriCoreTests` + `MoriAppTests` 100% 通过 |
| 发布混淆与资源压测 | `bash scripts/verify-protection.sh`、`bash scripts/verify-resources.sh 1000` | 新增 `MoriStatusBarLabel` / `MoriMenuBarPopoverView` 正确纳入混淆转换，Release 全量测试通过；频繁开关菜单栏与探针压测无内存/FD 泄漏 |
| 打包与真机菜单栏手工验收 | `bash scripts/build-app.sh` 后启动 `dist/Mori.app`，关闭主窗口并对照 `docs/design/unified-environment-gate/design-demos/menubar-design.html`（及 `polish/menubar/round-2/` 截图） | 在 macOS 浅色与深色菜单栏下实测点击状态栏弹出 364pt 窗、查看 22 项门禁、原地切换策略、从弹出窗快速启动 Claude Desktop / Code 及「在主窗查看」跨窗唤起全部 1:1 吻合 |

---

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-03 | `swift build --disable-sandbox` | PASS | 全模块零错误零警告编译通过（1.77s） |
| 2026-12-03 | `swift test --disable-sandbox --filter MenuBarPopoverPresentationTests` | PASS | 6/6 项全部通过（覆盖 AC-01 ~ AC-06 及 Review 回归：5 态判定与 `UserDefaults` 指纹隔离、冷启动按需审计、浅/深色及壁纸外观 5 态图标缓存与 L1 紧凑强显「已锁定」、364pt 五层 5 场景零底栏裁切与脱敏、行内策略切阻断联动启动键、多网卡速查与唯一异常去重、强制 UDP、6 域固定原序与全 skip 域色点、跨窗定位与关窗通知内联展示） |
| 2026-12-03 | `swift test --disable-sandbox` | PASS | `MoriCoreTests` 121 项 + `MoriAppTests` 30 项 = 151/151 全部通过（含 `EnvironmentGatePresentationTests`、`ProtectionGateTests`、`MoriModelLifecycleTests` 零回归） |
| 2026-12-03 | `bash scripts/verify-protection.sh` | PASS | 混淆转换覆盖 127 个类型名、647 处敏感字面量、484 处片段；Release 全量 151/151 项测试通过 |
| 2026-12-03 | `bash scripts/verify-resources.sh 1000` | PASS | 全阶段句柄/端口/内存占用平稳收敛（`PASS: all resource stages plateaued after warm-up`，稳态 ports=57、fds=5、footprint=8.89 MiB） |
| 2026-12-03 | `bash scripts/build-app.sh` | PASS | 产出 `dist/Mori.app` 且内嵌 `python3 scripts/verify-release.py dist/Mori.app` 通过（注：自动化已覆盖 2x `NSHostingView`/`ImageRenderer` 浅深色与壁纸渲染 + Vision OCR 核验；真机桌面点击菜单栏实屏交互留待用户启动 `dist/Mori.app` 复核） |
| 2026-12-03 | 独立 Code Review（`ak-code-review`） | PASS（Approved） | 首轮独立审查覆盖 13/13 改动文件，发现 1 High / 4 Medium / 3 Low 并全部修复补测；第二轮复核覆盖 14/14 改动文件，零 Critical/High/Medium 批准通过（仅 1 条可选 Low 建议亦已合入 `WindowLifecycle.swift` / `Entry.swift` 并复跑全量验证） |

---

## 变更日志

- **2026-12-03**：完成 SPEC 2 全部代码实施、全仓废弃/僵尸代码清理、自动化 2x 浅/深色渲染与功能回归验证、发布混淆与资源压测、打包验证及两轮独立 Code Review 闭环，状态更新为「已完成」。
- **2026-12-03**：创建初稿（需求 ID `261203-xcm`），定义 Mori macOS 5 态状态栏图标与 364pt `MenuBarExtra`（`.window` 样式）五层弹出菜单完整设计与验收方案，1:1 复原 `dir-1.html` 与 `menubar-design.html` 设计稿。

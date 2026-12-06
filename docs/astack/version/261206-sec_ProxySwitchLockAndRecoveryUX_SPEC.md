# 代理切换锁定防误锁、就地解锁与状态栏弹出窗显示修复

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261206-sec |
> | 文档状态 | 已完成 |
> | 发布版本 | 1.0.1 |
> | 创建日期 | 2026-12-06 |
> | 最后更新 | 2026-12-06 |
> | 作者 | zerovoxxx |
> | 关联文档 | [261204-db6_UnifiedBlockingFrequencyPolicy_SPEC.md](261204-db6_UnifiedBlockingFrequencyPolicy_SPEC.md)；[261204-k1t_UXCopyAndTerminologyCleanup_SPEC.md](261204-k1t_UXCopyAndTerminologyCleanup_SPEC.md)；[261203-xcm_MacOSMenuBarPopover_SPEC.md](261203-xcm_MacOSMenuBarPopover_SPEC.md) |
> | 一句话目标 | 保留已锁定状态的手动解锁安全底线，消除无运行中 Claude 时切换系统代理的误锁、补齐「环境检测」页与观察模式锁定态就地解锁入口，并修复状态栏弹出窗顶部空白、刷新图标飞离按钮及城邦地名重复显示缺陷。 |

---

## 目标与非目标

### 目标

1. **消除无运行中进程时的系统代理切换误锁**：当保护已开启且发生代理路径切换（系统 HTTPS 代理 ↔ 系统隧道，或 HTTPS 代理地址/端口变更）时，若切换后即时进程核验确认**存在 0 个受保护 Claude 进程**，不再触发 `trip` 锁定，自动刷新路径基准并立即触发新一轮出口检测；若存在运行中进程或进程核验失败/不完整，继续 fail-closed 立即急停并锁定。
2. **补齐「环境检测」页就地解锁闭环**：用户在锁定态点击弹窗「查看详情」或进入「环境检测」页查看 `保护状态`（`gate.state_permit`）时，在页面顶部锁定横幅与 `保护状态` 展开卡片内均提供直接可点的操作入口（保护已开启时为「检查并解锁」，观察模式/已暂停时为「启用保护」），不再要求用户自行切回「保护概览」或菜单栏。
3. **消除「已锁定 + 未启用保护」死按钮状态**：在「保护概览」「环境检测」与「菜单栏弹窗」三处，若处于已锁定且保护未启用（如重启 Mori 回到观察模式或手动暂停后），不再展示置灰不可点的「检查并解锁」按钮，统一明确提示「先启用保护再解锁」并提供可点击的「启用保护」入口。
4. **消除文案引发的“会自动恢复”误解**：在 `gate.state_permit` 与 `net.path_stability` 的阻断条件与展开说明中，明确说明“锁定后不会自动解除，需手动检查并解锁”以及“运行 Claude 时切换代理路径才锁定”。
5. **修复状态栏弹出窗显示缺陷（实机复现）**：
   - **顶部大块透明空白带**：修复 macOS `MenuBarExtra(.window)` 在内容高度收缩或重新打开时底层 `NSWindow` 未同步缩回高度、导致卡片贴底并在顶部留出约 90pt 透明毛玻璃空白带的问题；
   - **刷新按钮变空白且旋转图标飞到窗口顶部边缘**：修复右上角刷新按钮（`arrow.clockwise`）在 `auditRunning` 切换与弹出窗尺寸变化并发时脱离 `28×28` 按钮容器、飞移裁切至窗口最顶部边缘并使按钮框变空白的问题；
   - **城邦出口地名重复**：修复 `AuditReport.exitGeoSummary` 对新加坡/香港等国家名与城市名相同地区拼接出 `Singapore · Singapore` 的重复显示问题。

### 非目标

- **不改变「已锁定状态必须手动解锁」的安全不变量**：一旦因任何阻断项确诊异常进入 `state.lockedReason != nil`，切换代理节点、点击「重新检测」、保存设置、暂停保护或重启 Mori 仍不自动清空锁定，避免闪断后静默放行。
- **不放宽 `net.transport`（直连/无代理/代理拒绝连接）的急停规则**：即使当前无运行中进程，检测到直连或无效代理配置仍维持现有判定逻辑（如保护已开启，仍触发 `.unsafe` → `trip`）。
- **不改动 `egress.ip_churn`（出口 IP 变化）与其余 20 项检测规则的判定口径及默认策略**。
- **不将 `MenuBarExtra(.window)` 整体重写为 `NSStatusItem + NSPopover`**：在保留现有 `MenuBarExtra(.window)` 架构与 5 层 364pt 视觉规范的前提下，通过轻量 `NSWindow` 高度同步与 `TimelineView` 旋转隔离修复显示缺陷。
- **不改动 `state.json`、`events.json`、`exit-history.json` 的磁盘持久化 schema**，不引入第三方依赖或数据迁移。

### 关键假设

- 用户期望在**未运行 Claude** 时切换代理模式/端口后，环境检测能够自动跟进新出口并恢复绿色可启动状态；而在**确实因风险触发锁定**后，仍应保持手动复检解锁，同时在「环境检测」页能一眼看到“需手动解锁”并就地完成操作。
- 状态栏弹出窗显示缺陷为明确回归缺陷（已在 macOS 实机截图确认），修复方案无方向分歧；核心安全边界取舍 D1 与 D2 均已由用户确认采用方案 A，可直接进入 `ak-dev` 一次性实施全部变更。

---

## 外部参照与设计取舍

### 外部参照与取舍依据

| 维度 | 外部参照（行业通用实践） | 可借鉴点 | 不采用点 | 本次取舍 |
|---|---|---|---|---|
| 安全急停与锁存恢复 | 工业/安全网关 Kill-Switch 普遍采用 **fail-closed latch**：已触发断路保护必须人工复位，禁止瞬时恢复后静默复通 | 保留 `state.lockedReason` 持久锁存与 `recover()` 显式复检复位，确保用户知情并重新验证全量阻断项 | 不采用普通网络工具的“重连即静默清错”，防止切错国内节点急停后因短暂切回而被掩盖 | 坚持已锁定态只经「检查并解锁」解除，但在源头区分“真存在旧代理残留进程的风险”与“0 进程空闲切换” |
| 报错页就地修复 | macOS 系统设置与主流桌面安全工具在告警详情页遵循**操作就近原则**（Action-at-Point-of-Error）：报错处直接给修复动作，前置条件未满足时直接给前置动作按钮 | 在「环境检测」页顶部与 `保护状态` 展开卡内嵌入操作条；锁定且未启用保护时直接呈现可点的「启用保护」 | 不在 980pt 单行页头硬塞第 5 个按钮，避免窄窗挤压 | 复用现有 `EnvironmentGateView` 的内嵌操作条（同 `.leakWebRTCUDP` 模式）与绯红横幅样式 |
| `MenuBarExtra(.window)` 动态收缩与旋转图标 | macOS 13–27 SwiftUI `MenuBarExtra(.window)` 在 `ViewThatFits` / 动态列表收缩时常残留旧 `NSWindow` 高度；`.animation(.repeatForever, value:)` 与布局变化同事务并发会把位移卷入无限动画 | ① 通过 `GeometryReader` 测量实际内容高度并经 `NSViewRepresentable` 将宿主 `NSWindow` 按顶边 `frame.maxY` 锚定同步缩扩；② 用 `TimelineView(.animation(paused:))` 纯角度驱动旋转并锁定正方形内框 + `.clipped()` | 不整套推翻重写为 `NSStatusItem + NSPopover`，避免重写菜单栏外观、深浅色切换与弹窗焦点管理 | 最小侵入式修复，兼容 macOS 13+ 与现有 `MenuBarExtra` 全部呈现测试 |

### 决策记录

| 决策 | 方案与推荐 | 结论 | 确认方式 |
|---|---|---|---|
| D1：已锁定状态（`state.lockedReason`）是否保持手动解锁不变量 | **方案 A（长期最优，推荐）**：保持 fail-closed 锁存，已锁定后只能通过「检查并解锁」恢复；靠 D2 消除 0 进程误锁 + 就地解锁入口解决体验痛点（复用现有 `ProtectionState` 与全部锁定测试，零 schema 改动）。<br>**方案 B（放宽自动解锁）**：网络与出口恢复正常后自动清空 `state.lockedReason`（风险：打破 Mori 核心安全不变量，短时切错节点急停后可能静默解除，与既有测试和演练口径冲突）。 | A | 用户确认 |
| D2：0 进程时系统代理路径切换（`net.path_stability`）是否免于锁定 | **方案 A（长期最优，推荐）**：代理路径切换时若已知无进程，先置为核验态拦截新启动，执行一次切换后即时进程扫描；确认 `.healthy(count: 0)` 且无关联进程时免锁并自动推进路径基准、立即重新检测出口；发现进程或扫描失败/超时仍 fail-closed 立即急停锁定。<br>**方案 B（最小可行）**：维持无论有无进程只要切系统代理一律锁定，仅补齐 UI 解锁入口与文案（风险：未启动 Claude 时切换代理模式/端口仍被误锁并提示“运行中的 Claude 可能仍在使用旧代理”，与 0 进程事实矛盾）。 | A | 用户确认 |

---

## 变更范围

| 文件 | 模块 | 变更类型 | 职责与实现位置 |
|---|---|---|---|
| `Sources/MoriCore/AuditModels.swift` | `MoriCore` | 修改 | ① `AuditObservationSnapshot` 新增纯内存字段 `verifyingTransportSwitch: Bool = false`；② 更新 `CheckID.netPathStability.blockingCondition`、`CheckID.gateStatePermit.blockingCondition` 与 `CheckID.gateStatePermit.explanation` 文案；③ 修复 `AuditReport.exitGeoSummary`，当 `city` 与 `country` 忽略大小写相同时去重，不再输出 `Singapore · Singapore`。 |
| `Sources/MoriCore/AuditEvaluator.swift` | `MoriCore` | 修改 | ① `evalNetPathStability` 在 `snapshot.verifyingTransportSwitch == true` 时返回 `.unknown("系统代理已切换，正在确认是否有运行中的 Claude。")`；② `aggregateRuntime` 将 `.netPathStability` 加入 pending `.wait` 集合，确保核验窗口期阻断启动但不误触发 `.trip`。 |
| `Sources/MoriApp/MoriModel.swift` | `MoriApp` | 修改 | 新增 `verifyingTransportSwitch` 与 `transportVerifyTask`；在 `publish(_:sampled:)` 中实现代理路径切换分流（已知有进程立即 `trip`；无进程时即时执行切换后 `sampleProcesses(after:)` 核验，确认 0 进程则推进 `lastConfirmedTransport`、记录事件并立即触发 `refreshExit()`，否则 fail-closed `trip`）；在 `didWake()`、`pauseProtection()`、`trip(_:)`、`recover()`、`deinit` 中正确清理核验状态。 |
| `Sources/MoriApp/EnvironmentGateView.swift` | `MoriApp` | 修改 | ① 新增可选回调 `onRequestEnableProtection: (() -> Void)? = nil`；② 锁定态在 `summaryBar` 上方渲染顶部锁定横幅；③ 展开 `gate.state_permit` 卡片且处于锁定态时，渲染内嵌操作条（已启用保护显示「检查并解锁」调 `model.recover()`；未启用保护显示「启用保护」调 `onRequestEnableProtection`）。 |
| `Sources/MoriApp/MoriView.swift` | `MoriApp` | 修改 | ① 向 `EnvironmentGateView` 传入打开 `MoriDialogContent.enableProtection()` 确认窗的回调；② 「保护概览」页在 `locked && !model.state.enabled` 时隐藏不可点的「检查并解锁」，将 `launchBlockedHint` 展示为 `先启用保护再解锁`，保留主按钮「启用保护」。 |
| `Sources/MoriApp/MoriMenuBarPopoverView.swift` | `MoriApp` | 修改 | ① 新增 `syncHostWindowHeight: Bool = false` 与 `MoriMenuBarWindowHeightSync`（`NSViewRepresentable`），配合内容高度测量将宿主 `NSWindow` 按顶边 `maxY` 锚定同步至实际内容高度（上限 590pt），根除顶部透明空白带；② 移除 `@State private var isSpinning` 及 `.animation(.repeatForever, value: isSpinning)`，改用 `MoriSpinningRefreshIcon`（`TimelineView(.animation(paused:))` + 内置等比正方形框 + `.rotationEffect(..., anchor: .center)` + 外层 `28×28` `.clipped()`），根除刷新图标消失与飞离问题；③ `launchAttributionBanner` 在 `locked && !model.state.enabled` 时展示 `保护已锁定，先启用保护再解锁` + 可点 `启用保护` 按钮。 |
| `Sources/MoriApp/Entry.swift` | `MoriApp` | 修改 | `MoriMenuBarPopoverHost` 向 `MoriMenuBarPopoverView` 传入 `syncHostWindowHeight: true`，仅在真实菜单栏窗口启用宿主 `NSWindow` 尺寸同步。 |
| `Tests/MoriCoreTests/UnifiedGateRuleTests.swift` | `MoriCoreTests` | 修改 | 覆盖：① `verifyingTransportSwitch == true` 时 `net.path_stability` 判 `.unknown`、`l1Decision` / `l2Decision` 均返回 `.wait`（不触发 `.trip`）；② `AuditReport.exitGeoSummary` 对 `Singapore`/`Singapore` 去重为 `Singapore`，对 `Japan`/`Tokyo` 保持 `Japan · Tokyo`。 |
| `Tests/MoriAppTests/ProtectionGateTests.swift` | `MoriAppTests` | 修改 | 覆盖代理路径切换四类场景：① 0 进程切换自动核验放行并刷新出口；② 有运行中进程切换立即急停并锁定；③ 切换后进程扫描失败/`.partial`/发现新进程 fail-closed 锁定；④ 核验窗口期内拦截启动许可。 |
| `Tests/MoriAppTests/EnvironmentGatePresentationTests.swift` | `MoriAppTests` | 修改 | 覆盖：① 锁定+已启用时「环境检测」页顶部横幅与展开 `保护状态` 卡片渲染「检查并解锁」且通过 `assertCleanMoriCopy`；② 锁定+观察模式时「保护概览」与「环境检测」渲染「启用保护」与「先启用保护再解锁」，不出现置灰死按钮；③ 现有布局对齐测试保持绿灯。 |
| `Tests/MoriAppTests/MenuBarPopoverPresentationTests.swift` | `MoriAppTests` | 修改 | 覆盖：① 锁定+观察模式时菜单栏弹窗渲染 `保护已锁定，先启用保护再解锁` 与可点 `启用保护` 按钮（`height <= 590pt`）；② **窗口收缩同步回归测试**：在真实 `NSWindow`（初始高于内容如 `364×580`）中承载 `syncHostWindowHeight: true` 的弹窗，验证从高态切回矮态后 `window.contentLayoutRect.height` 同步收缩且 `window.frame.maxY` 不漂移、顶栏贴紧窗口顶边无空白带；③ **刷新按钮图标像素回归测试**：覆盖 `auditRunning` 由 `false → true → false` 切换叠加内容收缩，断言右上角 `28×28` 刷新按钮区域内稳定存在图标前景像素且顶边无飞出残影；④ 城邦地区展示 `Singapore · 目标 SG` 而非 `Singapore · Singapore`。 |

---

## 实现说明

### 1. 无运行中进程时代理路径切换的即时核验状态机（D2 · 方案 A）

为了既消除 0 进程误锁，又彻底关闭“上次 2 秒周期扫描至今期间外部启动了 Claude”的 TOCTOU 窗口，按以下状态机实现：

1. **前置路径变化处理（不变）**：`MoriModel.publish(_:sampled:)` 一旦发现 `transport != connection.transport`，立即递增 `pathRevision += 1`、更新 `transport = connection.transport`、清空 `exitChecked = nil`、`exit = .unknown("网络连接已变化，等待新的出口检测。")`、`nextExit = nil` 并调用 `invalidateAuditCache()`。此时 `canLaunchManaged` 已立即变为 `false`，所有新启动与 CLI 许可自动暂缓。
2. **路径切换分流**（当 `connection.transport` 为非空 `path` 且 `lastConfirmedTransport` 非空，并且 `path.requiresProcessRestart(after: lastConfirmedTransport) || verifyingTransportSwitch`）：
   - **保护未开启（`!state.enabled`）**：取消 `transportVerifyTask`，`verifyingTransportSwitch = false`，直接推进 `lastConfirmedTransport = path`。
   - **已锁定（`state.lockedReason != nil`）**：取消 `transportVerifyTask`，`verifyingTransportSwitch = false`，推进 `lastConfirmedTransport = path`，维持 `scheduleStop()`。
   - **保护已开启且未锁定（`state.enabled && state.lockedReason == nil`）**：
     - **已知存在受保护进程**（`!cachedTargets.isEmpty || !associated.isEmpty || (processStatus.count ?? 0) > 0`）：零延迟 fail-closed，取消 `transportVerifyTask`，`verifyingTransportSwitch = false`，推进 `lastConfirmedTransport = path`，立即调用 `trip("系统代理已切换，运行中的 Claude 可能仍在使用旧代理，请检查并解锁。")`。
     - **当前无已知进程**（`cachedTargets.isEmpty && associated.isEmpty && (processStatus.count ?? 0) == 0`）：
       1. 保持 `lastConfirmedTransport` 不变，置 `verifyingTransportSwitch = true`，取消旧 `transportVerifyTask` 并启动新核验任务（捕获 `targetPath = path`、`expectedPathRevision = pathRevision`、`expectedVersion = revision`、`verifyStart = sampled`）。
       2. 核验窗口期内，`makeAuditBaseSnapshot()` 将 `snapshot.verifyingTransportSwitch = verifyingTransportSwitch` 传入 `AuditEvaluator`：`evalNetPathStability` 返回 `.unknown("系统代理已切换，正在确认是否有运行中的 Claude。")`，`aggregateRuntime` / `aggregateLaunch` 返回 `.wait(...)`，**不触发 `.trip`，同时严格禁止任何启动与解锁**。
       3. 任务内执行切换后即时进程扫描 `let fresh = await sampleProcesses(after: verifyStart)`；若任务已取消或 `revision` / `pathRevision` / `transport` / `state.enabled` / `state.lockedReason` 已变化则直接退出。
       4. 判定切换后结果：
          - `fresh && processStatus == .healthy(count: 0) && cachedTargets.isEmpty && associated.isEmpty`：确认无旧进程残留 → `verifyingTransportSwitch = false`，推进 `lastConfirmedTransport = targetPath`，记录事件 `"系统代理已切换，当前未运行 Claude，正在重新检测出口。"`（`.audit` / `.info`），调用 `syncLiveAuditReport()` 并立即异步调用 `refreshExit()` 核验新出口。若新出口触发 `egress.country` / `egress.restricted` / `egress.ip_pin` 或用户设为阻断的规则（如 `egress.ip_churn`），仍由对应规则正常急停锁定。
          - 其余任一情况（扫描超时 `fresh == false`、返回 `.partial` / `.unknown`、或发现任意受保护进程）：fail-closed → `verifyingTransportSwitch = false`，推进 `lastConfirmedTransport = targetPath`，立即调用 `trip("系统代理已切换，运行中的 Claude 可能仍在使用旧代理，请检查并解锁。")`。
3. **生命周期清理**：
   - `trip(_:)`、`pauseProtection()`、`didWake()` 与 `deinit` 均取消 `transportVerifyTask` 并复位 `verifyingTransportSwitch = false`（`trip` 与 `pauseProtection` 同步 `lastConfirmedTransport = transport`；`didWake` 保留 `lastConfirmedTransport` 以便唤醒后感知休眠期间的代理变动）。
   - `recover()` 解锁成功后同步 `verifyingTransportSwitch = false` 与 `lastConfirmedTransport = transport`。
   - `connection.health` 为 `.unsafe(reason)` 时仍按既有逻辑立即 `trip(reason)`（取消任何进行中的切换核验）。

### 2. 就地解锁入口与「锁定 + 未启用保护」交互闭环

1. **「环境检测」页（`EnvironmentGateView`）**：
   - **顶部锁定横幅**（`summaryBar` 上方，仅 `model.state.lockedReason != nil` 时渲染，非锁定态零占位，不改变原有布局对齐）：
     - 样式：与 `MoriView` 的 `savingError` 横幅及 `MoriMenuBarPopoverView` 告警条统一（`palette.failBg` 背景 + `palette.failBorder` 1pt 描边 + 圆角 10pt，左文右按钮）。
     - 保护已开启：`保护已锁定，确认环境正常后点击解锁` + `MoriButtonStyle(variant: .primary, compact: true)` 按钮 **「检查并解锁」**（点击调 `model.recover()`；disabled 条件：`model.checking || model.stopping || model.validating`）。
     - 保护未开启：`保护已锁定，先启用保护再解锁` + `MoriButtonStyle(variant: .primary, compact: true)` 按钮 **「启用保护」**（点击调 `onRequestEnableProtection?()`，走标准 `MoriDialogContent.enableProtection()` 二次确认弹窗，不静默启用）。
   - **`保护状态`（`gate.state_permit`）展开卡片内嵌操作条**（复用 `EnvironmentGateView.swift:443-465` `.leakWebRTCUDP` 内嵌条布局，使用 `palette.failBg` / `palette.failBorder`）：
     - 仅在 `item.id == .gateStatePermit && model.state.lockedReason != nil` 时显示。
     - 保护已开启：`锁定后不会自动解除，修复异常后手动解锁` + `MoriButtonStyle(variant: .primary, compact: true)` **「检查并解锁」**（disabled 条件：`model.checking || model.stopping || model.validating`）。
     - 保护未开启：`当前为观察模式，先启用保护再解锁` + `MoriButtonStyle(variant: .primary, compact: true)` **「启用保护」**（调 `onRequestEnableProtection?()`）。
2. **「保护概览」页（`MoriView`）**：
   - `locked && model.state.enabled`：保持现有「检查并解锁」（主按钮）+「暂停保护」（次按钮）与提示 `解锁前不能启动`。
   - `locked && !model.state.enabled`：左侧启动提示改为 `先启用保护再解锁`，右侧隐藏不可点的「检查并解锁」，直接突出显示主按钮「启用保护」；用户确认启用后，立即切换为可点的「检查并解锁」。
3. **「菜单栏弹窗」（`MoriMenuBarPopoverView`）**：
   - `locked && model.state.enabled`：保持现有文案与「检查并解锁」按钮不变。
   - `locked && !model.state.enabled`：`launchAttributionBanner` 改为显示 `保护已锁定，先启用保护再解锁` + 可点击动作 `启用保护`（点击调 `dismiss(); onRequestToggleProtection()`）。

### 3. 状态栏弹出窗显示缺陷修复（根因与实现）

1. **修复顶部约 90pt 透明空白带（`MenuBarExtra(.window)` 高度收缩同步）**：
   - **根因**：`MoriMenuBarPopoverView` 使用 `MoriMaxHeightProposalLayout(maxHeight: 590)` + `.fixedSize(horizontal: false, vertical: true)`。当弹窗内容从较高状态（展开 Quick Peek、切换「分组总览」、锁定横幅或检测中较多待检项，~510–590pt）回缩至较矮状态（如仅 2 项提醒 ~420pt）时，macOS `MenuBarExtra(.window)` 的宿主 `NSWindow` 未可靠缩回窗口高度；而在 AppKit 原点朝下坐标系中，较矮的 `.fixedSize` SwiftUI 内容贴紧窗口底部渲染，顶部暴露出约 90pt 透明 `NSVisualEffectView` 空白区。
   - **实现**：
     - 保留 `MoriMaxHeightProposalLayout(maxHeight: 590)` 与 `.fixedSize(horizontal: false, vertical: true)`，确保面对 `CompactMenuBarProposal(height: 358)` 等矮提案时仍能正常撑开显示全部内容；
     - 在 `MoriMenuBarPopoverView` 内通过 `GeometryReader` + `PreferenceKey` 持续测量内容渲染高度 `measuredHeight`（上界钳制在 `1...590`，向下/向上取整 `ceil` 避免亚像素抖动）；
     - 新增轻量 `NSViewRepresentable`（`MoriMenuBarWindowHeightSync`），仅当 `syncHostWindowHeight == true`（由 `Entry.swift` 的 `MoriMenuBarPopoverHost` 开启，或在窗口回归测试中显式开启）时挂载到背景层：
       - 自定义 `NSView` 子类在 `viewDidMoveToWindow()`、`updateNSView` 以及监听宿主窗口 `NSWindow.didBecomeKeyNotification` / `NSWindow.didResizeNotification` / `NSWindow.didChangeOcclusionStateNotification` 与 `NSWindow.isVisible` KVO 时，检查 `window.isVisible` 与目标高度（按 `screen.visibleFrame.height - chromeHeight` 钳制）的差值；
       - 差值 `> 1.0pt` 时（合并异步调度到主队列下一轮，并用 `syncing` 重入守卫包裹 `contentMinSize` / `contentMaxSize` / `setFrame`，避免与 `NSHostingView` 小数高度拉锯或 AppKit 布局重入死循环），同步调整 `window.contentMinSize` / `window.contentMaxSize` 以解除陈旧下限夹紧，并以**保持窗口顶边 `oldFrame.maxY` 不动**的方式调用 `window.setFrame(NSRect(x: oldFrame.origin.x, y: oldFrame.maxY - newFrameSize.height, width: newFrameSize.width, height: newFrameSize.height), display: true, animate: false)`；
       - 窗口关闭/卸载（`viewDidMoveToWindow` 中 `window == nil`、`dismantleNSView` 及 `deinit`）时立即注销 KVO 与通知观察者，杜绝内存泄漏。
2. **修复刷新按钮变空白且图标飞移至窗口顶边（`arrow.clockwise` 旋转隔离）**：
   - **根因**：[MoriMenuBarPopoverView.swift:268-276](file:///Volumes/Plextor-SSD-128GB/workspace/github/Mori/Sources/MoriApp/MoriMenuBarPopoverView.swift#L268-L276) 将 `.rotationEffect(.degrees(isSpinning ? 360 : 0))` 写在 `.frame(width: 28, height: 28)` 之前，并叠加隐式 `.animation(isSpinning ? .linear(duration: 0.85).repeatForever(autoreverses: false) : .default, value: isSpinning)` 且无 `.clipped()`。当 `onAppear` 启动检测或检测结束瞬间弹窗高度变化与 `isSpinning` 翻转处于同一事务时，SwiftUI 将图标位置/几何位移一并卷入 `.repeatForever` / CoreAnimation 呈现层，使 `arrow.clockwise` 脱离按钮框并残留在窗口顶部边缘（截图中的孤立圆弧 `◡`），按钮框内变成空白。
   - **实现**：
     - 删除 `MoriMenuBarPopoverView` 中的 `@State private var isSpinning`、`.onAppear` / `.onChange` 对 `isSpinning` 的同步，以及该按钮上的 `.animation(.repeatForever, ...)` 隐式动画；
     - 新增 `MoriSpinningRefreshIcon: View`（仅接收 `let isSpinning: Bool`），使用 macOS 13 原生 `TimelineView(.animation(paused: !isSpinning))`：
       - 静止态（`!isSpinning`）：`TimelineView` 暂停（零后台唤醒），旋转角度恒为 `0°`；
       - 旋转态（`isSpinning`）：在 `onChange(of: isSpinning)` / `onAppear` 记录 `spinStart = Date()`，由 `context.date.timeIntervalSince(spinStart)` 线性计算 `0..<360°` 角度（每圈 `0.85s`），不触发任何隐式位置/布局动画；
       - 修饰符严格按顺序套用：`Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .medium)).frame(width: 16, height: 16).rotationEffect(.degrees(angle), anchor: .center)`，外层按钮容器固定 `.frame(width: 28, height: 28)`、`.contentShape(RoundedRectangle(cornerRadius: 7))` 与 `.clipped()`，确保图标绝对居中且永不溢出按钮边界。
3. **修复城邦地区地名重复（`Singapore · Singapore`）**：
   - 在 `AuditReport.exitGeoSummary`（`Sources/MoriCore/AuditModels.swift:741-748`）中，当 `country` 与 `city` 均非空且 `country.caseInsensitiveCompare(city) == .orderedSame` 时，只保留单个名称（如 `Singapore`），使状态栏显示 `Singapore · 目标 SG`；若两者不同（如 `Japan` 与 `Tokyo`），保持 `Japan · Tokyo`。

### 4. 界面文案对照表（遵循 `ak-ux-copy` 与 `assertCleanMoriCopy`）

| 位置 | 类型 | 原文 | 改后 | 改了什么 |
|---|---|---|---|---|
| `AuditModels.swift:266` | 阻断条件 | 代理地址、端口改变或在代理与隧道间切换时停止 Claude 并锁定 | 运行 Claude 时代理地址、端口改变或在代理与隧道间切换，将停止 Claude 并锁定 | 与 D2 真实触发条件一致 |
| `AuditModels.swift:268` | 阻断条件 | 状态文件写入失败或保护规则发生变化时停止 Claude 并锁定，状态待修复或已锁定时拦截启动 | 状态保存失败或规则变化时停止 Claude 并锁定；锁定后不会自动解除，需手动检查并解锁 | 去「状态文件写入」工程词，补明不会自动解除与下一步 |
| `AuditModels.swift:333` | 展开说明 | 确认保护状态可正常保存，且当前规则有效。 | 确认保护状态正常且未锁定，触发锁定后需手动检查并解锁。 | 补明锁定需手动解锁（25 字，无黑话） |
| `AuditEvaluator.swift` (`evalNetPathStability`) | 状态摘要 | （新增核验态） | 系统代理已切换，正在确认是否有运行中的 Claude。 | 明确说明短暂等待原因 |
| `MoriModel.swift` (`publish` 核验放行) | 事件日志 | （新增 0 进程放行日志） | 系统代理已切换，当前未运行 Claude，正在重新检测出口。 | 避开禁词「重检」「等待出口检测」 |
| `EnvironmentGateView.swift` (顶部锁定横幅) | 告警条 + 按钮 | （新增） | 已启用：`保护已锁定，确认环境正常后点击解锁` · [检查并解锁]<br>未启用：`保护已锁定，先启用保护再解锁` · [启用保护] | 就地给下一步，动词开头按钮 4–5 字 |
| `EnvironmentGateView.swift` (`gate.state_permit` 内嵌条) | 告警条 + 按钮 | （新增） | 已启用：`锁定后不会自动解除，修复异常后手动解锁` · [检查并解锁]<br>未启用：`当前为观察模式，先启用保护再解锁` · [启用保护] | 展开卡片内就地解锁，消除断层 |
| `MoriView.swift:528` | 启动受阻提示 | 解锁前不能启动（含未启用态） | 已启用：`解锁前不能启动`<br>未启用：`先启用保护再解锁` | 明确未启用态的下一步 |
| `MoriMenuBarPopoverView.swift:381-386` | 告警条 + 按钮 | 锁定且未启用时按钮置灰「检查并解锁」 | 未启用：`保护已锁定，先启用保护再解锁` · [启用保护] | 消除死按钮，改为可执行前置动作 |

**没动的字（保留原样）**：
- `state.lockedReason` 已有错误文案 `"系统代理已切换，运行中的 Claude 可能仍在使用旧代理，请检查并解锁。"` 与弹窗文案 `"已停止 Claude。请先切换代理，再点击「检查并解锁」。"`：已被既有测试与 `MoriTextMasker` 兼容映射引用，在 D2 下语义完全准确，不做破坏性修改。
- `CheckID.gateStatePermit.cadenceLabel`（`"状态变化时立即检查"`）：描述触发时机准确，配合改写后的 `blockingCondition` 与内嵌条即可消除误解。
- 按钮动词全应用统一沿用 `检查并解锁`、`启用保护`、`重新检测`。

### 5. 存量兼容与回滚方案

- **磁盘兼容**：零 `state.json` / `events.json` / `exit-history.json` 字段变动；历史已锁定用户升级后仍保留锁定态，且在「环境检测」页与菜单栏获得更清晰的一键解锁/先启用保护引导。
- **回滚方案**：直接 `git revert` 本次变更提交并重新构建即可，无任何持久状态残留或破坏性迁移。

### 6. 独立 Review 需求

- **需要独立 Review**（`ak-dev` 完成后、`ak-ship` 前复用 `ak-code-review` 执行）。
- **理由**：命中两条强制条件——① 跨模块改动（`MoriCore` 与 `MoriApp`）；② 涉及高风险安全急停、路径切换防竞态、锁存保护逻辑及 AppKit `NSWindow` 生命周期观察者管理。

---

## 验收标准

### A. 核心逻辑与门禁状态机（`MoriCore` & `MoriModel`）

- **AC-01（核验中状态严格拦启动不误杀 & 地名去重）**：
  - 在 `AuditObservationSnapshot` 设置 `verifyingTransportSwitch = true` 调用 `AuditEvaluator.evaluate` 时，`net.path_stability` 返回 `.unknown`（摘要为 `系统代理已切换，正在确认是否有运行中的 Claude。`），`l1Decision` 与 `l2Decision` 均为 `.wait(...)` 而非 `.trip(...)` 或 `.allow`；
  - `AuditReport.exitGeoSummary` 在 `country = "Singapore"`、`city = "Singapore"` 时返回 `"Singapore"`；在 `country = "Japan"`、`city = "Tokyo"` 时返回 `"Japan · Tokyo"`。
- **AC-02（0 进程切换系统代理免误锁并自动复检出口）**：保护已开启（`state.enabled == true`、`lockedReason == nil`）、当前受保护进程为 0 时，将传输路径从 `systemHTTPS(127.0.0.1:7890)` 切换为 `systemHTTPS(127.0.0.1:7891)` 或 `.tunnel(["utun4"])` 且切换后进程扫描确认 `.healthy(count: 0)`：
  - `state.lockedReason` 保持 `nil`（不持久化锁定），不调用 `ProcessStopper`；
  - `net.path_stability` 与 `gate.state_permit` 最终均为 `.pass`；
  - 自动触发出口重新检测，新出口符合规则后 `canLaunchManaged == true`；若新出口位于受限区或偏离目标地区，则由 `egress.restricted` / `egress.country` 正常触发锁定。
- **AC-03（有运行中进程或进程核验失败时严格 fail-closed 锁定）**：保护已开启且发生 `requiresProcessRestart` 路径切换时：
  - 若切换前已存在运行中 Claude 进程，立即触发 `trip("系统代理已切换，运行中的 Claude 可能仍在使用旧代理，请检查并解锁。")`、调用 `ProcessStopper` 停止目标并持久化 `lockedReason`；
  - 若切换前为 0 进程，但切换后即时进程扫描返回 `.healthy(count: 1)`、`.partial`、`.unknown` 或超时，均 fail-closed 触发同等急停锁定；
  - 在切换后即时进程扫描尚未返回期间，调用 `authorizeCLI(pid:)` 被拒绝（返回 `nil`）且 `canLaunchManaged == false`。
- **AC-04（已锁定态绝不自动解除）**：因任意阻断项进入 `state.lockedReason != nil` 后，后续切换代理路径、切回合规出口或执行 `startFullAudit(forceRefresh: true)` 时，`state.lockedReason` 保持非空且 `gate.state_permit` 保持 `.fail`；仅当 `state.enabled == true` 且调用 `recover()` 全部阻断项通过后，`state.lockedReason` 清空为 `nil` 且 `gate.state_permit` 恢复 `.pass`。

### B. 主窗口与菜单栏就地解锁、文案及弹出窗显示修复（`MoriApp` 呈现层）

- **AC-05（「环境检测」页就地解锁入口与文案）**：保护已开启且处于锁定态时，打开主窗口「环境检测」Tab：
  - 页面顶部显示锁定横幅，含 `保护已锁定，确认环境正常后点击解锁` 与可点击的 `检查并解锁` 按钮；
  - 展开「应用与保护状态」下的 `保护状态` 卡片，可见更新后的阻断说明（含 `锁定后不会自动解除，需手动检查并解锁`）及内嵌操作条（含 `检查并解锁` 按钮）；
  - 全页可见文本通过 `assertCleanMoriCopy`（零黑话与退役词）；解锁通过后横幅与内嵌操作条消失，`保护状态` 恢复绿色通过。
- **AC-06（「已锁定 + 未启用保护」三端统一引导，无死按钮）**：处于 `state.lockedReason != nil && !state.enabled`（如锁定时重启 Mori 回到观察模式）时：
  - 打开主窗口「保护概览」Tab：显示 `先启用保护再解锁` 与主按钮 `启用保护`，不展示置灰不可点的 `检查并解锁`；
  - 打开主窗口「环境检测」Tab：顶部锁定横幅与展开 `保护状态` 卡片内嵌条均提示先启用保护再解锁并展示可点击的 `启用保护` 按钮，点击后弹出「启用保护？」确认窗；
  - 打开状态栏弹出窗（364pt，高度 ≤ 590pt）：告警条显示 `保护已锁定，先启用保护再解锁` 与可点击的 `启用保护` 动作。
- **AC-07（非锁定态主窗口布局无回归）**：在未锁定态下，「环境检测」页不渲染锁定横幅与 `保护状态` 内嵌操作条，980×720 与 1080×800（浅色/深色）下既有 `summaryBar` 与 `overviewPage` 对齐断言全部通过。
- **AC-08（状态栏弹出窗高度同步收缩，零顶部透明空白带）**：在真实 `NSWindow`（模拟 `MenuBarExtra` 窗口，初始高度大于内容如 `364×580`）中挂载 `syncHostWindowHeight: true` 的 `MoriMenuBarPopoverView`：
  - 当内容从高态（如锁定横幅或展开多项/分组总览）收缩至矮态（如 2 项提醒）时，宿主 `window.contentLayoutRect.height` 同步收缩至与实际内容高度一致（误差 `≤ 2pt` 且 `≤ 590pt`），且窗口顶边 `window.frame.maxY` 保持固定（误差 `≤ 1pt`）；
  - 渲染截图顶部首行即为 `layer1Header` 背景（无顶部透明/空白带）；同时既有 `CompactMenuBarProposal(height: 358)` 测试仍正常撑开显示全部关注项。
- **AC-09（状态栏弹出窗刷新按钮图标稳定居中，不消失、不飞出）**：在浅色与深色模式下渲染 `MoriMenuBarPopoverView`，覆盖静止态与 `auditRunning` 经 `false → true → false` 切换并伴随高度变化：
  - 截图采样右上角 `28×28` 刷新按钮内部区域可检测到明显的非背景图标像素（对比度/色差显著，按钮不再空白）；
  - `layer1Header` 上沿及以上窗口顶边区域不存在飞出的孤立深色圆弧残影；
  - 新加坡等城邦出口在弹出窗第 3 层渲染为 `Singapore · 目标 SG`，不再出现 `Singapore · Singapore`。

---

## 验证计划

| 质量门 | 具体命令 | 预期信号 | 对应验收 |
|---|---|---|---|
| 静态编译检查 | `swift build --disable-sandbox` | 退出码 0，无编译错误 | 全部 |
| 规则与地名去重单测（`MoriCore`） | `swift test --disable-sandbox --filter UnifiedGateRuleTests` | 全部 PASS，含 `verifyingTransportSwitch` 与 `exitGeoSummary` 新增断言 | AC-01 |
| 门禁生命周期与防误锁单测 | `swift test --disable-sandbox --filter "ProtectionGateTests\|MoriModelLifecycleTests"` | 全部 PASS，覆盖 0 进程放行、有进程急停、扫描异常 fail-closed、核验窗拦启动及锁存不自动解 | AC-02, AC-03, AC-04 |
| 主窗口呈现层测试（渲染 + OCR） | `swift test --disable-sandbox --filter EnvironmentGatePresentationTests` | 全部 PASS，含「环境检测」锁定横幅、展开卡片内嵌解锁条、`assertCleanMoriCopy`、锁定未启用态及 980/1080 对齐测试 | AC-05, AC-06, AC-07 |
| 状态栏弹窗呈现层与像素回归测试 | `swift test --disable-sandbox --filter MenuBarPopoverPresentationTests` | 全部 PASS，含锁定+观察模式横幅、真实 `NSWindow` 收缩与 `maxY` 锚定测试、刷新按钮像素在框断言、顶边零残影断言、`Singapore` 去重及 `CompactMenuBarProposal` 回归 | AC-06, AC-08, AC-09 |
| 完整测试套件 | `swift test --disable-sandbox` | 全量 PASS | 全部 |
| 保护脚本验证 | `bash scripts/verify-protection.sh` | 退出码 0，保护验证通过 | AC-03, AC-04 |
| 独立代码审查（交付前） | 复用 `ak-code-review` 审查本次 diff | 无未决高/中风险缺陷 | 独立 Review |

---

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-06 | `bash .agents/skills/ak-spec/scripts/spec-lint.sh docs/astack/version/261206-sec_ProxySwitchLockAndRecoveryUX_SPEC.md` | PASS | `Spec Lint PASS: 1 file(s), warnings: 0` |
| 2026-12-06 | `swift build --disable-sandbox` | PASS | 退出码 0，Debug 全目标编译通过（2.97s） |
| 2026-12-06 | `swift test --disable-sandbox --filter MenuBarPopoverPresentationTests` | PASS | 11/11 通过（含默认 `sizingOptions` 收敛零震荡、隐藏窗口跳过与 KVO 重显同步、顶边 `maxY` 锚定及刷新按钮像素居中测试） |
| 2026-12-06 | `swift test --disable-sandbox` | PASS | `MoriCoreTests` 138/138 + `MoriAppTests` 83/83，共 221 项全通过，0 失败（覆盖 AC-01 至 AC-09） |
| 2026-12-06 | `bash scripts/verify-protection.sh` | PASS | Release 混淆变换校验通过，Release 编译（31.32s）及全量 Release 测试 138 + 83 项全通过，0 失败 |
| 2026-12-06 | 独立子 Agent `ak-code-review`（Delegation Mode，`ocr delegate preview/rule` + 全量 12 文件审查） | PASS | 覆盖率 100%（OCR `reviewable_files` 7/7 + 测试与文档 5/5）；初审发现 1 Medium + 1 Low（`WindowObserver` 重入守卫、`1.0pt` 死区、隐藏窗口/屏幕高度钳制与默认 `sizingOptions` 收敛测试），修复后由同一独立子 Agent 复核通过，未决缺陷 0 条 |
| 2026-12-06 | `bash scripts/build-installer.sh x86_64` & `bash scripts/build-installer.sh arm64` | PASS | `1.0.1` (build 2) 双架构 `.dmg` / `.pkg` / `.SHA256SUMS` 构建完成，均通过 `codesign --verify --deep --strict`、`verify-release.py` 与 `shasum -a 256 -c` 校验 |

---

## 变更日志

- **2026-12-06（实施与独立评审完成）**：通过 `ak-delegate` 委托 Codex CLI（会话 `01a2496f-9ebd-7921-bc69-052dbac1e634`）完成全部 11 个源码与测试文件实现；由独立子 Agent 执行 `ak-code-review`（12/12 文件 100% 覆盖）并按其反馈补齐 `WindowObserver` `syncing` 重入守卫、`> 1.0pt` 死区、`window.isVisible` KVO 重显同步、屏幕可见高度钳制及默认 `sizingOptions` 零震荡回归测试；独立子 Agent 复核通过（0 未决项），全量 Debug/Release 测试（221 项）与保护脚本验证全绿，文档状态更新为 `已完成`。
- **2026-12-06（决策确认）**：记录用户确认结论——D1 采用方案 A（保持已锁定态手动解锁不变量）、D2 采用方案 A（0 进程代理切换经切换后即时扫描确认免锁），状态保持 `待实施`，已具备进入 `ak-dev` 条件。
- **2026-12-06（更新）**：根据实机状态栏截图补充 3 项状态栏弹出窗显示缺陷分析与修复设计（① `MenuBarExtra(.window)` 内容收缩后顶部约 90pt 透明空白带；② 刷新按钮 `arrow.clockwise` 隐式 `.repeatForever` 动画导致图标消失并飞离裁切至窗口顶边；③ `AuditReport.exitGeoSummary` 城邦地区 `Singapore · Singapore` 重复），同步更新目标、变更范围、实现说明、AC-01/AC-08/AC-09 与验证计划。
- **2026-12-06**：新建 SPEC `261206-sec`，完成问题根因收敛、D1/D2 安全与交互取舍设计、无运行进程代理切换即时核验状态机、三端就地解锁与文案优化方案及验收验证计划。

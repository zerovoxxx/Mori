# 全界面文案通俗化改版、阻断/告警策略重构与核心交互修复

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261203-7hu |
> | 文档状态 | 已完成 |
> | 发布版本 | 未定 |
> | 创建日期 | 2026-12-03 |
> | 最后更新 | 2026-12-04 |
> | 作者 | zerovoxxx |
> | 关联文档 | 前置核心规则 SPEC：[261202-00g_UnifiedEnvironmentGate_SPEC.md](261202-00g_UnifiedEnvironmentGate_SPEC.md)；主窗口 UI 改版 SPEC：[261203-4n1_MainAppUIRedesign_SPEC.md](261203-4n1_MainAppUIRedesign_SPEC.md)；状态栏弹出窗 SPEC：[261203-xcm_MacOSMenuBarPopover_SPEC.md](261203-xcm_MacOSMenuBarPopover_SPEC.md)；交互设计稿：[dir-1.html](../../design/unified-environment-gate/design-demos/dir-1.html) |
> | 一句话目标 | 在强化核心急停防线的前提下，将全界面术语统一升级为「Claude 网络保护 / 环境检测」与「阻断策略（含 8 项急停）/ 告警策略」二分模型、彻底移除「跳过」模式并让「多站点出口一致性」参与运行中急停，同时修复保护概览双栏卡片高度未对齐与环境检测矩阵点击无法滚动定位两项缺陷。 |

---

## 目标与非目标

### 目标（可验证结果）

1. **全界面文案通俗化与彻底降噪**：
   - 品牌副标题与核心页面名统一为 **「Claude 网络保护」** 与 **「环境检测」**（取代「统一环境门禁 / 环境门禁检测」）；
   - 彻底清理全应用所有界面（5 个主窗口 Tab、侧栏、底栏、诊断预览窗、确认弹窗、状态栏图标与弹出窗、CLI 人类可读报告）中暴露的内部架构代号、代码标识符、底层命令与冗长说明：移除 `L1` / `L2`、`硬门禁`、`configFingerprint` / `指纹 #xxxx`、`旧门禁缓存已作废`、`缓存有效`、`绑定缓存`、`fail-closed`、`受管启动`、`leak.nic_dns`、`requireExactMultiTargetIP`、`IPIntelligenceProvider`、`DiagnosticsExporter`、`.systemHTTPS`、`scutil scoped`、`Decision.*`、`ECONNREFUSED`、`APNIC`、`kern.hv_vmm_present`、展开证据框未翻译英文 `metadata` 键名、概览页底部 `2s/10s` 免责条、矩阵底部长图注、筛选栏教程语、全部 6 个分组副说明及设置页分组实现注释；
   - 窗口底部 `34pt` 状态栏仅保留「左侧状态点 + 当前状态」与「右侧上次检测时间 / 检测状态」，侧栏底部与菜单栏底栏同步移除配置指纹哈希与 `2s/10s` 字样。
2. **「阻断策略 / 告警策略」二分模型 + 全部 8 项核心项参与急停 + 2 档 `阻断 / 告警`**：
   - 将全部 22 项检查收敛为清晰的两大策略类：**阻断策略**（启动 Claude 前必须全部通过）与 **告警策略**（异常仅提醒，不拦截启动、不参与急停）；
   - **8 项不可关闭的核心阻断项全部参与运行中自动急停**：将 `egress.consistency`（多站点出口一致性）由仅启动拦截升级为参与运行中急停（后台 10s 出口巡检并发核验 `1.1.1.1` 与 `claude.ai` 出口，确诊地区不符/命中受限区/开启严格同 IP 且 IP 不符时立即触发急停并锁定；网络超时/单路不可达不误杀，但启动与解锁前仍严格拦截）。8 项不可关闭项界面统一移除 `L1 / L2` 与「硬门禁」，右侧统一显示带锁 **`急停`** 标签；
   - **14 项可配置项改为严格 2 档 `阻断 / 告警`**：彻底移除「跳过（skip）」模式，行内分段按钮仅保留 **`阻断` | `告警`**（设为「阻断」归入阻断策略，仅拦截新启动与解锁，不中断运行中进程；设为「告警」归入告警策略，仅提醒）。全部 22 项始终执行真实探测，22 格检测总览矩阵图例收敛为 4 态（`通过 / 告警 / 失败 / 未知`），并对存量 `state.json` 中已保存的 `"skip"` 提供无损自动迁移（映射为 `.warn` 告警）；
   - 「环境检测」页筛选栏升级为 `全部（22）` / `需关注（N）` / `阻断策略（N）` / `告警策略（N）`，计数随行内切换动态联动。
3. **修复保护概览底部双栏卡片（及检测页顶部汇总条）高度未对齐**：
   - 保护概览底部「当前出口与网络」与「受保护应用」双栏卡片在任意文案换行与窗口尺寸（`980pt` / `1080pt`）下，左右两列背景与中间竖向分隔线严格等高贴齐外框底边，消除右下角空白断层；同步修复「环境检测」页顶部三路出口与信任分双栏合并条的同类高度不齐隐患。
4. **修复环境检测矩阵点击无法快速定位，并调整默认展开行为**：
   - 消除 `ScrollView` 内顶部 22 格矩阵单元格与下方 22 条检测行共享同一 `CheckID` 导致的滚动锚点冲突；
   - 在「环境检测」页、「保护概览」页或状态栏弹出窗点击任意检测色块时，自动重置筛选为 `全部（22）`、高亮对应色块、原地展开目标检测卡片，并平滑居中滚动定位至该条内容（与 `dir-1.html` 交互一致）；
   - 直接点击左侧栏进入「环境检测」Tab 时，全部 22 项**默认全部折叠**（不再硬编码预展开第 15 项物理网卡 DNS）。

### 非目标（明确不做）

- **不弱化既有底层安全不变量**：保持 10 国受限地区硬阻断与离线中国大陆 IPv4 表、保持 `SessionGate` 配置指纹校验（`configFingerprint` 继续在内核许可、缓存键与诊断 JSON 中生效，仅从界面隐藏）、保持密钥 `0o600` stdin 隔离与网络超时不误杀运行中进程原则。
- **不破坏持久数据与诊断 JSON Schema 兼容性**：`state.json`、`events.json`、`exit-history.json` 及 `mori-diagnostics --audit --json` 的核心字段名保持向后兼容，旧版本数据无需人工干预即可无缝加载。
- **不改动页面整体视觉色板与双栏布局骨架**：沿用 `261203-4n1` 与 `261203-xcm` 确立的「静守纸面」浅/深色 `MoriTheme` 设计系统、5 Tab 侧栏及 364pt 状态栏弹出窗五层结构。
- **不引入新第三方依赖或外部测试框架**。

### 关键假设与工作类型判定

- **工作类型判定**：依据 `ak-spec` 判定为**新功能（含两项缺陷修复）**。需求同时涵盖策略模型重构（移除「跳过」、收敛为阻断/告警 2 档、将多站点出口一致性升格参与运行中急停）、全应用文案改版与两项 UI/交互缺陷修复，涉及跨模块数据与行为契约变更。
- **假设 A1（已停用物理网卡子行保留静默灰显）**：彻底移除「跳过」仅针对顶层 22 项检查规则；本机网卡 DNS 展开表格内对操作系统中已停用的硬件网卡（`PhysicalNICState.disabled`）继续显示为灰显「已停用」且不触发告警，防止未启用网卡产生误报。
- **假设 A2（内部标识符与 JSON 键名稳定性）**：`CheckID.rawValue`（如 `"leak.nic_dns"`、`"egress.consistency"`）、`AuditPolicyConfig` JSON 外层键名及 `DiagnosticsExporter` JSON Schema 键名保持向后兼容不变，仅升级运行时评估行为、用户可见文案与界面控件。
- **全部决策已清零**：6 项核心设计与产品决策均已由用户逐条明确确认（见下节决策记录表），无未决项，可直接进入 `ak-dev`。

---

## 外部参照与设计取舍

### 外部参照分析

- **macOS 原生隐私与网络控制台（Little Snitch / Tailscale / macOS 系统设置）**：
  - **可借鉴点**：对用户只暴露「会触发什么动作（急停 / 阻断 / 告警）」，不暴露内部架构分层（L1/L2）、缓存作废机制、SHA-256 指纹或系统命令行工具名；列表默认全部折叠保持清净，点击色块或异常入口后再展开并滚动聚焦。
  - **不采用点**：不将逐项策略切换收纳进二级弹窗或设置深层页面，保留 Mori 行内一键切换 `阻断 / 告警` 的高效闭环。
- **本仓既有交互设计稿 [dir-1.html](../../design/unified-environment-gate/design-demos/dir-1.html)**：
  - **可借鉴点**：点击 22 格矩阵色块时为列表行使用独立前缀锚点（`chk-<id>`）隔离矩阵单元格，在筛选重置与卡片展开后延迟一帧平滑居中滚动（`scrollIntoView({ behavior: 'smooth', block: 'center' })`）；双栏账本卡与汇总条采用等高拉伸。
  - **不采用点**：不再保留 `dir-1.html` 中高噪开发态文案（`L1×7 + L2×1`、配置指纹、分组副说明、`2s/10s` 免责条等）与「跳过」第三档按钮，按本次确认结果全面精简。

### 本次设计取舍与决策记录

| 决策 | 方案与推荐 | 结论 | 确认方式 |
|---|---|---|---|
| 核心品牌与页面术语 | A 保留「统一环境门禁 / 环境门禁检测」 / B 统一改为「Claude 网络保护 / 环境检测」；推荐 B | B | 用户确认 |
| 策略二分模型与「急停」标签 | A 保留 `L1 / L2` +「硬门禁」双轨标签 / B 收敛为「阻断策略 / 告警策略」，彻底移除界面上的 `L1 / L2` 与「硬门禁」，参与运行中急停的不可关闭阻断项直接显示带锁「急停」；推荐 B | B | 用户确认 |
| 多站点出口一致性（`egress.consistency`）是否参与急停 | A 维持仅启动拦截（7 急停 + 1 固定阻断） / B 升级为参与运行中急停（全部 8 项不可关闭核心阻断项均参与急停，后台 10s 出口巡检并发核验 `1.1.1.1` 与 `claude.ai`，确诊分流不一致/命中受限区即触发急停，超时仅等待不误杀） | B（全部 8 项核心项均参与急停） | 用户确认 |
| 可选项分段按钮档位（彻底移除「跳过」） | A（推荐，最小可行）— 2 档 `阻断 / 告警`，彻底移除「跳过」，旧版 `state.json` 读到 `"skip"` 时静默迁移为 `.warn`（告警），22 项全部真实探测 / B — 3 档 `阻断 / 告警 / 观察` | A（2 档 `阻断 / 告警`） | 用户确认 |
| 概览页 `2s/10s` 提示与底部状态栏 | A 保留原免责条与配置指纹 / B 删除概览页底部 `2s/10s` 免责条，底部状态栏删除指纹与缓存作废文案，仅保留「状态点 + 当前状态（左）」与「上次检测时间（右）」；推荐 B | B | 用户确认 |
| 进入「环境检测」默认展开项 | A 维持默认展开物理网卡 DNS / B 默认全部折叠，仅在点击矩阵色块或外部跳转时展开并滚动定位；推荐 B | B | 用户确认 |

---

## 变更范围

> **范围挑战说明（超过 8 个文件变更）**：本次变更是全应用级文案通俗化、策略契约重构（移除「跳过」+ `egress.consistency` 升格参与运行中急停）叠加双栏布局等高与矩阵滚动定位修复，涉及 `MoriCore`、`MoriApp`、`MoriDiagnostics` 与全部相关测试文件。为保持最小改动集：不新建多余文件、不拆分新服务、不更改持久化 JSON 外层 Schema，全部在既有文件内就地收敛修改。

### 1. 修改文件

| 模块 | 文件路径 | 具体变更与用户可见位置 |
|---|---|---|
| `MoriCore` | [AuditModels.swift](../../../Sources/MoriCore/AuditModels.swift) | ① `CheckID.egressConsistency.tier` 升级为 `.l1`，使全部 8 项 `hardChecks` 与 `tier == .l1` 严格 1:1 等价，新增 `CheckID.triggersEmergencyStop`（等于 `isHard`）与 `AuditCheckResult.isBlockingStrategy` / `AuditReport.blockingStrategyCount` / `warningStrategyCount`；② `ConfigurableAction` 收敛为 2 档 `.block`（「阻断」）与 `.warn`（「告警」），自定义 `init(from:)` 将存量 JSON `"skip"` 无损映射为 `.warn`（`AuditPolicyConfig` 解码仍拒绝任何对 8 项不可关闭项的降级篡改）；③ 更新 6 大 `CheckDomain.title`、22 项 `CheckID.title` 与 `CheckID.explanation` 为通俗专业中文；④ 更新 `IPIntelligenceProviderKind.label`、`AuditReport.networkTypeLabel` 及校验错误信息去除工程黑话 |
| `MoriCore` | [AuditEvaluator.swift](../../../Sources/MoriCore/AuditEvaluator.swift) | ① `aggregateL1(...)` 新增 `egressConsistency` 入参：当 `egressConsistency.status == .fail`（任一路命中受限区、任一路国家不符、或开启严格同 IP 且两路 IP 不一致）时直接返回 `.trip(egressConsistency.summary)` 触发急停；当其为 `.unknown`（网络超时或未完成双路探测）时绝不 `.trip`，由 `aggregateL2` 按 `isHard` 以 `.wait` 阻止新启动与解锁；② 移除顶层 22 项的 `.skip` 分支，全部 22 项始终按实测观测评估（保留 `leak.nic_dns` 内已停用物理网卡子行静默展示）；③ 全面清理 22 项评估输出的 `summary` / `detail` 工程黑话（`fail-closed`、`L2 预算`、`scutil --dns`、`supplemental resolver`、`exit-history.json`、`APNIC`、`kern.hv_vmm_present` 等） |
| `MoriCore` | [GateAuditRunner.swift](../../../Sources/MoriCore/GateAuditRunner.swift) | 移除所有基于 `policy.isSkipped(...)` 跳过探针调用的分支（未来不存在跳过，全检阶段全部 22 项始终真实探测并按 `(configFingerprint, transport, exitIP)` 复用有界缓存） |
| `MoriCore` | [Policy.swift](../../../Sources/MoriCore/Policy.swift)、[NetworkInspection.swift](../../../Sources/MoriCore/NetworkInspection.swift)、[RestrictedRegions.swift](../../../Sources/MoriCore/RestrictedRegions.swift)、[AuditSecretStore.swift](../../../Sources/MoriCore/AuditSecretStore.swift)、[ExitHistoryStore.swift](../../../Sources/MoriCore/ExitHistoryStore.swift)、[HostEnvironmentInspector.swift](../../../Sources/MoriCore/HostEnvironmentInspector.swift)、[IPIntelligence.swift](../../../Sources/MoriCore/IPIntelligence.swift)、[EgressConsistency.swift](../../../Sources/MoriCore/EgressConsistency.swift)、[STUNProbe.swift](../../../Sources/MoriCore/STUNProbe.swift) | ① `MoriPolicy.evaluate(...)` 支持传入可选 `consistency: EgressConsistencyObservation? = nil` 透传给 `AuditEvaluator`，保证 `MoriModel.decision` 与 `AuditReport.l1Decision` 对 `egress.consistency` 的急停口径完全一致；② 精简各模块用户可见状态摘要与报错文案（消除命令行名、枚举名与内部实现细节） |
| `MoriApp` | [MoriModel.swift](../../../Sources/MoriApp/MoriModel.swift) | ① 运行时 10s 出口巡检（`sampleExit`）升级为支持并发双目标一致探测（生产态默认走 `EgressConsistencyInspector.inspectConsistency(includeDomesticReference: false)`，不请求国内第三方网页，同时产出主出口观测与 `lastAuditSnapshot.consistency`；保留 `ProtectionProbes` 注入能力兼容单测）；② `decision` 携带新鲜 `consistency` 评估，`sampleExit()` / `startFullAudit()` / `freshCheck()` 中一旦 `l1Decision` 为 `.trip(reason)` 立即触发 `trip(reason)` 急停并锁定；③ 更新 `MoriPage` 标题与副标题（「环境检测」等）、`MoriEventCategory.label`、`auditStage`、`desktopPathDisplay` / `cliPathDisplay`、`simulate(_:)` 与事件日志文案，彻底移除 `L1/L2`、`Decision.*`、`fail-closed`、`受管启动`、`旧门禁缓存已作废`；④ 暴露简洁的底栏时间文案属性与可靠聚焦导航方法 |
| `MoriApp` | [MoriView.swift](../../../Sources/MoriApp/MoriView.swift) | ① 侧栏品牌副标题改为「Claude 网络保护」，底部卡片删除 `#指纹` 与 `本机 2 秒 / 出口 10 秒`，驻留提示精简为「关闭窗口后仍在菜单栏运行」；② 34pt 底栏删除 `指纹 xxx` 与缓存作废文案，仅保留左侧态势与右侧「上次检测时间」；③ **保护概览**：全量更新 Hero 卡（去 `L1/L2`、`硬门禁`、`L1 守卫` 胶囊）与底部双栏卡片通俗文案，**为底部双栏卡片左右两列补齐 `maxHeight: .infinity` 修复等高对齐**，删除底部 `2s/10s` 免责条；④ **ScrollViewReader 定位修复**：将 `EnvironmentGateView` 回调目标改为专属行锚点 `MoriGateRowAnchor`，消除同 `ScrollView` 内与矩阵单元格的 ID 冲突；⑤ **出口与规则 / 保护测试 / 事件记录**：全量应用通俗文案，删除全部实现注释副标题与代码标识符，并在「要求多站点出口 IP 完全一致」开关说明中明确提示不一致将触发急停锁定；⑥ 同步精简确认弹窗文案 |
| `MoriApp` | [MoriGatePulseMatrix.swift](../../../Sources/MoriApp/MoriGatePulseMatrix.swift) | 标题改为「环境检测总览」、胶囊改为「急停项 X/8 通过 / N 项阻断」、按钮改为「查看全部」、底部说明精简为「白点为急停必检项（不可关闭） · 点击色块定位详情」；图例移除「跳过」仅保留 4 态（`通过 / 告警 / 失败 / 未知`）；tooltip 去除 `L1/L2` 与「硬门禁」，清晰标明 `急停` / `阻断` / `告警`；单元格 `ForEach` 使用独立 ID 空间（与列表行滚动锚点彻底隔离） |
| `MoriApp` | [EnvironmentGateView.swift](../../../Sources/MoriApp/EnvironmentGateView.swift) | ① `initialExpandedCheckID` 默认改为 `nil`（从侧栏进入默认全部折叠）；② 修复顶部三路出口与信任分双栏汇总卡等高对齐；③ 筛选栏升级为 `全部（22）` / `需关注（N）` / `阻断策略（N）` / `告警策略（N）`，删除右侧教程语；④ 删除全部 6 个分组副说明；⑤ 移除行内 `L1` / `L2` 徽标，8 项不可关闭项右侧统一显示带锁 **`🔒 急停`**，14 项可选项右侧显示 2 档 **`阻断 \| 告警`** 分段按钮；⑥ 列表行挂载专属滚动锚点 `.id(MoriGateRowAnchor(checkID: item.id))`，在 `focusCheck(_:)` 中重置筛选为 `.all`、展开目标行并在布局提交后平滑居中滚动；⑦ 展开卡移除 `规则 ID / 采样周期 / Hard/Configurable / 绑定缓存` 元信息条，证据区将 `metadata` 映射为中文可读字段并过滤内部布尔标志；⑧ 优化多网卡 DNS 列头（`scutil scoped 实时 DNS` → `当前生效 DNS`）、HTTPS 代理 UDP 条（按钮 `手动测试 UDP`）与出口历史标题 |
| `MoriApp` | [MoriMenuBarPopoverView.swift](../../../Sources/MoriApp/MoriMenuBarPopoverView.swift)、[MoriStatusBarLabel.swift](../../../Sources/MoriApp/MoriStatusBarLabel.swift)、[MoriDiagnosticsPreviewSheet.swift](../../../Sources/MoriApp/MoriDiagnosticsPreviewSheet.swift)、[Entry.swift](../../../Sources/MoriApp/Entry.swift)、[CLIEntry.swift](../../../Sources/MoriApp/CLIEntry.swift) | 同步全套新术语（去除 `L1/L2`、`硬门禁`、`2s/10s · #fingerprint`、`DiagnosticsExporter`、`防盲发`、`受管启动` 与「跳过」按钮）；状态栏弹出窗 Quick Peek 对 8 项核心项统一显示 `🔒 急停`、对 14 项可选项显示 2 档 `阻断 \| 告警`；`CLIEntry` 移除 `.skip` 分支，始终审计终端环境变量并按 `block` / `warn` 处理 |
| `MoriDiagnostics` | [main.swift](../../../Sources/MoriDiagnostics/main.swift) | 更新 CLI `--help` 与文本报告中的旧术语（「环境门禁检测」→「环境检测」、「硬门禁」→「急停必检项」、「L1/L2」→「急停/阻断/告警」），保持 `--json` Schema 与退出码（`0/1/2`）不变 |
| `Tests` | [UnifiedGateRuleTests.swift](../../../Tests/MoriCoreTests/UnifiedGateRuleTests.swift)、[StateMigrationTests.swift](../../../Tests/MoriCoreTests/StateMigrationTests.swift)、[ProtectionGateTests.swift](../../../Tests/MoriAppTests/ProtectionGateTests.swift)、[MoriModelLifecycleTests.swift](../../../Tests/MoriAppTests/MoriModelLifecycleTests.swift)、[EnvironmentGatePresentationTests.swift](../../../Tests/MoriAppTests/EnvironmentGatePresentationTests.swift)、[MenuBarPopoverPresentationTests.swift](../../../Tests/MoriAppTests/MenuBarPopoverPresentationTests.swift) | ① 更新规则单测：验证全部 8 项 `hardChecks`（含 `egress.consistency`）均触发运行中急停，验证超时 `.unknown` 不误杀但阻止启动/解锁，验证存量 `"skip"` 自动迁移为 `.warn` 且 22 项全部真实探测；② 更新主窗口与状态栏弹出窗 OCR 呈现层断言至新文案、`🔒 急停` 与 2 档 `阻断 \| 告警`；③ 新增**概览双栏卡片与检测页汇总条等高对齐断言**；④ 新增**侧栏进入默认全折叠**与**点击矩阵下方色块真实触发 `NSScrollView` 滚动位移并令目标行进入可视区**的交互回归测试 |

实装补充涉及 [MoriTheme.swift](../../../Sources/MoriApp/MoriTheme.swift)（主窗口和菜单栏共用急停标签与两档控件，旧事件仅在显示时换用新文案）、[BrowserRenderProbe.swift](../../../Sources/MoriApp/BrowserRenderProbe.swift) 和 [Inspection.swift](../../../Sources/MoriCore/Inspection.swift)（浏览器测试与进程检查的结果文案）。生命周期测试复用既有用例。诊断预览以中文展示同一份脱敏报告，复制和导出沿用原 JSON 格式。旧版最简模式迁移后，对应均衡模式的 14 项告警规则。

### 2. 新增 / 删除文件

- **新增文件**：无。
- **删除文件**：无。

### 3. 存量兼容与回滚方案

- **存量 `state.json` 兼容**：
  - 既有用户若曾在 `state.json` 中将任意可选项保存为 `"skip"`（或应用过旧版 `.minimal` 预设），`ConfigurableAction` 自定义解码将其静默映射为 `.warn`（告警），不报错、不触发 `needsRepair` 误锁；下次保存设置时自动写回规范的 `"block"` / `"warn"` 值。
  - 若存量或外部篡改配置试图修改 8 项不可关闭项（含 `egress.consistency`），解码阶段仍严格 `fail-closed` 拒绝。
- **存量 `events.json` / `exit-history.json` / 诊断 JSON**：结构零变更，完全兼容。
- **回滚方案**：所有变更不破坏磁盘状态结构，可通过单次 `git revert` 安全回滚至 `261203-xcm` 基线。

---

## 实现说明

### 1. 策略二分模型与 8 项全员急停设计

将原本分裂的 `L1/L2` + `硬门禁/阻断/告警/跳过` 双重维度彻底收敛为对称、无例外的二分策略模型：

| 检查项集合 | 数量 | 策略大类 | 启动/解锁前 | 运行中异常 | 界面左侧徽标 | 界面右侧控件 / 标签 |
|---|---|---|---|---|---|---|
| 核心急停项（`net.transport`、`net.path_stability`、`egress.country`、`egress.restricted`、`egress.ip_pin`、`egress.consistency`、`gate.process_integrity`、`gate.state_permit`） | **8 项** | **阻断策略**（不可关闭） | **必须全部通过**（`fail` 或 `unknown` 均拦截） | 确诊 `fail` **立即急停受保护 Claude 并锁定**；网络超时 `unknown` 只等待不误杀 | 无 `L1 / L2` 徽标（仅阻断态显示 `正在阻断`） | 带锁只读胶囊 **`🔒 急停`** |
| 可配置项（其余 14 项） | **14 项** | 用户切换：**阻断策略** / **告警策略** | 设为 `阻断` 时必须通过；设为 `告警` 时放行 | **绝不中断运行中的 Claude** | 无 `L1 / L2` 徽标（仅阻断态显示 `正在阻断`） | 行内 2 档分段按钮 **`阻断 \| 告警`** |

**`egress.consistency`（多站点出口一致性）参与运行中急停的完整闭环**：

1. **核心评估层（`AuditModels` & `AuditEvaluator`）**：
   - `CheckID.egressConsistency.tier` 由 `.l2` 升级为 `.l1`，全部 8 项 `isHard` 与 `tier == .l1` 完全重合。
   - `AuditEvaluator.aggregateL1(...)` 在检查 `egressRestricted` / `egressIPPin` / `egressCountry` 之后检查 `egressConsistency`：
     - `egressConsistency.status == .fail` → 返回 `.trip(egressConsistency.summary)`（确诊 Cloudflare 或 Claude 任一路命中受限区、地区与目标不符，或开启「要求多站点出口 IP 完全一致」时两路 IP 不同，立即触发急停锁定）；
     - `egressConsistency.status == .unknown`（单路或双路网络超时、或仅单源快照尚未完成双路探测）→ **绝不触发 `.trip`**，严格遵守「网络超时不误杀」防线，但在 `aggregateL2` 中因 `isHard == true` 仍返回 `.wait(...)` 拦截新启动与解锁。
2. **后台 10s 实时采样层（`MoriModel.sampleExit`）**：
   - 生产态每 10 秒出口巡检并行探测 `1.1.1.1/cdn-cgi/trace` 与 `claude.ai/cdn-cgi/trace`（`includeDomesticReference: false`，避免周期性访问国内第三方对照页增加外联负担）：
     - 同步写入 `lastAuditSnapshot.consistency`（保留既有 `domesticIP` 若曾由全检采集）；
     - 主出口 `exit` 优先取 `claude.ai` 观测，缺失时回退 `1.1.1.1`，双路均失败时按既有逻辑回退 `www.cloudflare.com` 或产出 `.unknown` 超时（不急停）；
     - 每次 `sampleExit()`、`startFullAudit()` 与 `freshCheck()` 产出结果后，统一检查 `if case .trip(let reason) = ...` 并立即调用 `trip(reason)` 执行进程急停与持久化锁定。
   - 测试注入兼容：`ProtectionProbes` 增加可选 `runtimeConsistency: ((NetworkTransport) async -> EgressConsistencyObservation)? = nil`；当单测自定义 `probes.exit` 且未设置 `runtimeConsistency` 时不发起真实外网请求，当测试显式注入 `runtimeConsistency` 或运行真实 `ProtectionProbes()` 时执行并发多站点探测，确保既有单测与新增运行时急停回归测试均完全隔离、确定性强。

**`ConfigurableAction` 2 档化与存量 `"skip"` 兼容**：

```swift
public enum ConfigurableAction: String, Codable, CaseIterable, Sendable, Hashable {
    case block
    case warn

    public var label: String {
        switch self {
        case .block: return "阻断"
        case .warn: return "告警"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "block": self = .block
        case "warn", "skip": self = .warn // 无损迁移旧版 "skip" 为告警，不再跳过探测
        default:
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown configurable action: \(raw)")
        }
    }
}
```

- `AuditPolicyConfig` 解码阶段继续检查原始键名：若 JSON 中对 8 项不可关闭项出现 `"warn"` 或 `"skip"`，仍抛出 `DecodingError` 拒绝降级篡改。
- `AuditPreset.minimal` 不再跳过探测；`MoriGateFilter` 升级为 `all`（全部 22）、`attention`（需关注）、`blocking`（阻断策略）、`warning`（告警策略）。

### 2. 全界面文案与信息架构规范

1. **全局框架（侧边栏 + 页头 + 34pt 底栏）**：
   - 侧栏品牌副标题：`Claude 网络保护`；5 Tab：`保护概览`、`环境检测`、`出口与规则`、`保护测试`、`事件记录`。
   - 各页头副标题：
     - 保护概览：`查看当前保护状态并安全启动 Claude`
     - 环境检测：`检查代理、出口 IP、防泄露与本机环境（共 22 项）`
     - 出口与规则：`设置目标地区、检测策略与保护对象`
     - 保护测试：`模拟异常触发流程，或测试真实急停锁定`
     - 事件记录：`查看保护状态变化、拦截与恢复记录`
   - 侧栏底部状态卡：仅显示状态点 + 状态标题（`保护运行中` / `观察模式` / `保护已锁定`）+ 1 行简洁状态说明（`后台持续监测中` / `仅监测，不自动急停` / `已触发保护锁定`），删除 `#fingerprint` 与 `本机 2 秒 / 出口 10 秒`；驻留提示精简为 `关闭窗口后仍在菜单栏运行`。
   - 34pt 底部状态栏：左侧 `状态点 + 当前状态`，右侧 `上次检测 HH:mm:ss`（检测中：`正在检测环境…`；尚未全检：`基础检查 HH:mm:ss`；设置/路径更新后：`上次检测 HH:mm:ss · 建议重新检测`），彻底删除 `| 指纹 xxxxxxxxxxxx` 与 `旧门禁缓存已作废`。
2. **保护概览（Overview）**：
   - Hero 卡：标题 `观察模式` / `保护运行中` / `启动已拦截` / `保护已锁定` / `等待网络确认` / `等待进程确认`；胶囊 `未开启急停` 或 `自动急停已开启` + 条件性 `N 项提醒`（删除 `L1 守卫：xxx`）；描述采用直白中文（如观察模式：`当前仅监测网络与出口。启用保护后，急停项异常将立即停止 Claude 并锁定。`；保护中：`所有阻断策略已通过，可安全启动 Claude Desktop 与 Claude Code。`；启动已拦截：`阻断策略未通过（不影响运行中的 Claude）：<原因>`）。
   - 22 格检测总览卡片（`MoriGatePulseMatrix`）：标题 `环境检测总览`，胶囊 `N 项阻断` 或 `急停项 X/8 通过`，按钮 `查看全部`，底部说明 `白点为急停必检项（不可关闭） · 点击色块定位详情`，4 态图例 `通过 / 告警 / 失败 / 未知`。
   - 底部双栏卡片：左卡 `当前出口与网络`（`出口地区 X · 目标 Y`、`代理通道`、`IP 信任分`、`网络运营商`）；右卡 `受保护应用`（`正常 / 检测中 / 已锁定`、`当前检测到 N 个运行中的 Claude 进程`、`Claude Desktop`、`Claude Code`、`网卡 DNS` `3 块网卡（1 块活跃）`）。
   - **删除**概览页底部 `ⓘ 进程级守卫存在 2s/10s 检测窗口…` 提示条。
3. **环境检测（Environment Gate）**：
   - 页头 4 按钮：`隐藏 IP`、`打开 Net.Coffee`、`导出诊断报告`、`立即检测`（扫描中切 `取消检测`）。
   - 顶部汇总卡：`国内出口` / `Cloudflare 出口` / `Claude 出口` + `IP 信任分 · Net.Coffee` + `待检测`（或 `住宅宽带` / `数据中心机房`）+ 5 枚风控标签（`VPN` / `Proxy` / `Tor` / `爬虫` / `滥用`）。
   - 筛选栏：`全部（22）` / `需关注（N）` / `阻断策略（N）` / `告警策略（N）`，**删除**右侧操作教程提示。
   - 6 大分组标题精简为：`代理与网络连接`、`出口地区与连通性`、`IP 质量与风控`、`防泄露检测`、`系统与环境指纹`、`应用与终端环境`，**删除全部 6 条分组右侧副说明**。
   - 22 项检查名称与展开说明全部重写为 1 句易懂专业中文（完整 22 项对照见设计稿与交付方案）；展开卡删除 `规则 ID / 采样周期 / Hard/Configurable / 绑定缓存` 元信息条，改为 1 行策略说明（急停项：`核心急停项 · 启动前必过，运行中异常将立即停止 Claude 并锁定`；可选项省略，由右侧 2 档控件自解释），证据框通过中文字段映射表格式化可读字段并过滤内部布尔标志；多网卡 DNS 表头改为 `网卡 / 连接状态 / 静态 DNS / 当前生效 DNS / 结果`；HTTPS 代理 UDP 条移除 `.systemHTTPS 防盲发保护` 并改按钮为 `手动测试 UDP`；出口历史改为 `最近出口记录` + `近 48 小时共 N 个不同 IP`。
4. **出口与规则 / 保护测试 / 事件记录 / 弹窗 / 状态栏弹出窗**：
   - 「出口与规则」：删除全部 6 个分组右侧实现注释，开关移除括号内英文标识符，预设改为 `均衡模式（推荐）` 与 `严格模式（严控启动）`，「要求多站点出口 IP 完全一致」说明明确提示不一致将触发急停锁定，保存条改为 `保存后将按新规则重新检测，不会解除已有锁定。`
   - 「保护测试」：演练按钮与模拟终端全面改用纯中文业务描述（去除 `L1/L2`、`Decision.*`、`fail-closed`、`ECONNREFUSED`），并补充「多站点出口不一致」或更新既有演练准确反映 8 项急停与可选项阻断的边界。
   - 「事件记录」：筛选胶囊精简为 `全部` / `环境检测` / `启动与解锁` / `规则变更` / `应用进程`，右侧仅显示 `共 N 条`。
   - 诊断预览弹窗标题改为 `诊断报告预览`，副标题改为 `已自动隐藏公网 IP、密钥与敏感信息，可安全用于排查问题`。
   - 状态栏弹出窗同步去除 `L1/L2`、`硬门禁`、`2s/10s · #fingerprint`、`受管启动`、`防盲发` 与「跳过」按钮，Quick Peek 对 8 项核心项显示 `🔒 急停`、对 14 项可选项显示 `阻断 | 告警` 2 档切换，底栏文案精简为状态描述（如 `后台持续监测中`）+ `退出并停止保护`。
   - 状态栏弹出窗按最高 590pt 测量所需高度。观察模式下，「需关注」直接列出告警、失败和未知项目，「分组总览」可展开检查分组。长列表在列表区内滚动，底栏保持可见。

### 3. 保护概览双栏卡片（及检测页汇总条）等高对齐修复

- **根因**：`MoriView.swift` 底部双栏 `HStack(alignment: .top, spacing: 0)` 虽有 `.fixedSize(horizontal: false, vertical: true)`，但左右两个子 `VStack` 均缺少 `maxHeight: .infinity`，导致较矮的右卡背景提前结束并在底边露出空白；`EnvironmentGateView.swift` 的 `summaryBar` 存在同样问题。
- **修复**：
  - `MoriView.swift` 双栏账本卡：左列 `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)`，右列以 `.frame(width: 340)` 固定宽度，再使用 `.frame(maxHeight: .infinity, alignment: .topLeading)` 拉伸高度，外层 `HStack` 保持 `.fixedSize(horizontal: false, vertical: true)`。
  - `EnvironmentGateView.swift` 顶部 `summaryBar`：左右两栏均添加 `maxHeight: .infinity`，外层 `HStack` 添加 `.fixedSize(horizontal: false, vertical: true)`。

### 4. 检测矩阵点击快速定位修复与默认全折叠

- **根因**：
  1. `MoriGatePulseMatrix` 与下方 22 条检测行位于同一个 `ScrollViewReader + ScrollView` 内，前者 `ForEach(hardItems)` / `ForEach(configurableItems)` 自动注册元素 ID（类型为 `CheckID`），与后者 `.id(item.id)`（同为 `CheckID`）冲突，`scrollProxy.scrollTo(id, anchor: .center)` 命中顶部矩阵色块本身导致页面纹丝不动；
  2. `EnvironmentGateView` 默认 `initialExpandedCheckID = .leakNICDNS`，从侧栏进入即预选并展开第 15 项。
- **修复**：
  1. 引入独立锚点类型 `MoriGateRowAnchor: Hashable { let checkID: CheckID }` 专用于列表行 `.id(MoriGateRowAnchor(checkID: item.id))`，矩阵 `ForEach` 改为使用 `id: \.id.rawValue`（或 `MoriMatrixCellAnchor`），彻底杜绝同 `ScrollView` 内 ID 冲突；
  2. `EnvironmentGateView` 默认 `initialExpandedCheckID: CheckID? = nil`；直接点击侧栏「环境检测」进入时 22 项全部折叠且矩阵无选中框；
  3. 点击矩阵任意色块（无论在「环境检测」页、「保护概览」页或状态栏弹出窗）均执行：重置 `filter = .all` → 设置 `expandedCheckID = id` → 在 SwiftUI 布局提交后通过 `withAnimation(.easeOut(duration: 0.22)) { scrollProxy.scrollTo(MoriGateRowAnchor(checkID: id), anchor: .center) }` 平滑居中滚动至目标展开卡片；行内直接点击仍保留展开/收起切换。

### 5. 独立 Review 需求

- **是否需要独立 Review**：**需要**（在 `ak-dev` 完成后、`ak-ship` 前执行 `ak-code-review`）。
- **理由**：本次改动跨 `MoriCore`、`MoriApp`、`MoriDiagnostics` 三个模块，且涉及两项高安全敏感契约变更——将 `egress.consistency` 升格参与运行中自动急停（须严格验证网络超时不误杀与多路分流串线真急停边界）以及存量 `state.json` 中 `"skip"` 的无损兼容迁移。

---

## 验收标准

### A. 策略契约、8 项急停与存量兼容（`MoriCore` & `MoriModel`）

1. **AC-01（8 项全员急停与阻断/告警二分模型）**：在 `MoriCore` 中验证 `CheckID.hardChecks.count == 8` 且全部 8 项（含 `egress.consistency`）满足 `tier == .l1 && isHard == true && triggersEmergencyStop == true`；其余 14 项 `ConfigurableAction.allCases` 仅包含 `[.block, .warn]`（共 2 档）；对任意 8 项急停项调用降级操作均返回失败，JSON 篡改尝试均被解码拒绝。
2. **AC-02（`egress.consistency` 运行中急停与超时不误杀边界）**：
   - 在保护启用态下，当 `1.1.1.1` 返回目标国 `JP` 而 `claude.ai` 返回受限区 `CN` 或非目标国 `US`（或开启 `requireExactMultiTargetIP` 且两路 IP 不同）时，`AuditEvaluator` 产出 `egressConsistency.status == .fail` 且 `l1Decision == .trip(...)`，`MoriModel` 立即触发急停与持久化锁定；
   - 当其中一路超时（`egressConsistency.status == .unknown`）时，`l1Decision` **绝不返回 `.trip`**（不误杀运行中 Claude），但 `l2Decision` 返回 `.wait(...)` 拦截新启动与解锁。
3. **AC-03（移除「跳过」与存量 `state.json` 无损兼容）**：构造包含旧版 `"skip"` 动作项及旧版 `.minimal` 组合的 `state.json`，经 `StateStore.load()` 无报错解码且不触发 `needsRepair` 锁定，所有 `"skip"` 项自动迁移为 `.warn`；运行 `GateAuditRunner.runFullL2` 时 22 项全部真实调用探针，产出结果中顶层 22 项零 `.skip` 状态（`leak.nic_dns` 内已停用硬件网卡子行仍保持静默灰显不告警）。

### B. 主窗口文案、等高布局与滚动定位验收（`MoriApp` 呈现层）

4. **AC-04（全局品牌术语、侧栏与 34pt 底栏精简）**：在真实 `NSWindow`（`1080×800` 与 `980×720`，浅/深色）渲染 `MoriView`：
   - 左侧栏显示「Claude 网络保护」与 5 Tab（「保护概览」「环境检测」「出口与规则」「保护测试」「事件记录」）；
   - 侧栏底部与 34pt 底栏均**不包含**配置指纹哈希、`本机 2 秒 / 出口 10 秒`、`旧门禁缓存已作废`、`缓存有效`、`统一环境门禁`、`环境门禁检测`；34pt 底栏左侧显示当前状态、右侧显示「上次检测」时间或检测状态。
5. **AC-05（保护概览文案降噪与双栏卡片严格等高对齐）**：在 `NSWindow` 浅/深色渲染「保护概览」页（覆盖左卡高出右卡的典型状态）：
   - 页面不包含 `2s/10s 检测窗口`、`L1×7 + L2×1`、`L1 守卫`、`硬门禁`、`受管启动`、`全景矩阵`、`已枚举`、`归属 ASN`、`等待全量门禁检测`；
   - 22 格矩阵显示「环境检测总览」「急停项 X/8 通过」「白点为急停必检项（不可关闭） · 点击色块定位详情」与 4 态图例（`通过 / 告警 / 失败 / 未知`，不含 `跳过`）；
   - 通过实际渲染像素/几何边界断言底部「当前出口与网络」与「受保护应用」两列底部完全对齐（右卡底边至外框间无空白断层），同步断言「环境检测」页顶部双栏汇总条左右等高。
6. **AC-06（「环境检测」默认全折叠、`🔒 急停` 与 2 档 `阻断 / 告警` 及文案通俗化）**：
   - 通过侧栏进入「环境检测」（`focusedCheckID == nil`）时，22 项全部折叠、无预选展开项；
   - 筛选栏显示 `全部（22）` / `需关注` / `阻断策略` / `告警策略`，切为「阻断策略」与「告警策略」时列表与计数随行内切换动态更新；
   - 页面不包含 `L1` / `L2` 徽标、`硬门禁`、`跳过` 按钮、`按 6 大域固定顺序排列`、全部 6 条分组副说明、`规则 ID`、`采样周期`、`scutil scoped`、`.systemHTTPS` 及未翻译的英文 `metadata` 键名；
   - 全部 8 项核心项（含「多站点出口一致性」）右侧统一显示 `急停`，14 项可选项右侧显示 2 档 `阻断` / `告警`；页头 4 按钮显示 `隐藏 IP`、`打开 Net.Coffee`、`导出诊断报告`、`立即检测`；「导出诊断报告」弹窗标题为「诊断报告预览」且不含 `DiagnosticsExporter`。
7. **AC-07（点击矩阵色块精准展开并平滑滚动定位）**：在真实可滚动 `NSWindow`（`720pt` / `800pt` 高度，使后半段检测项位于可视区外）渲染「环境检测」页：
   - 初始 `NSScrollView` 位于顶部，无论当前处于 `全部` 还是 `需关注` 筛选，点击位于页面下方的色块（如第 15 项「本机网卡 DNS 检查」或第 22 项「Claude Code 安装与环境变量」）；
   - 验证：① 筛选自动切回 `全部（22）`；② 目标检测项原地展开显示详情；③ 宿主 `NSScrollView` 垂直滚动位置确实向下移动且目标行进入窗口可视区（同时验证从「保护概览」点击底部色块跳转至「环境检测」亦触发切页 + 展开 + 滚动到位）。
8. **AC-08（其余页面、状态栏弹出窗与 CLI 输出同步）**：
   - 「出口与规则」不包含 `leak.nic_dns`、`requireExactMultiTargetIP`、`IPIntelligenceProvider`、`configFingerprint`、`0o600`、`APNIC`、`PX1–PX12` 128 跳及 6 处分组右侧实现注释；
   - 「保护测试」不含 `L1`、`L2`、`Decision.`、`fail-closed`、`ECONNREFUSED`；
   - 「事件记录」显示 `全部` / `环境检测` / `启动与解锁` / `规则变更` / `应用进程` 与 `共 N 条`；
   - `364pt` 状态栏弹出窗同步去除 `L1/L2`、`硬门禁`、`2s/10s · #fingerprint`、`受管启动`、`防盲发` 与「跳过」，8 项核心项显示 `急停`，14 项可选项显示 2 档 `阻断 / 告警`；`swift run mori-diagnostics --audit --json` Schema 与退出码不变。

---

## 验证计划

| 阶段 | 命令 | 覆盖验收项与预期信号 |
|---|---|---|
| 编译与类型检查 | `swift build --disable-sandbox` | `MoriCore` / `MoriApp` / `MoriDiagnostics` 全模块零错误零警告编译通过 |
| 聚焦核心规则与运行时急停单测 | `swift test --disable-sandbox --filter "UnifiedGateRuleTests\|StateMigrationTests\|ProtectionGateTests\|MoriModelLifecycleTests"` | AC-01、AC-02、AC-03 通过：验证 8 项全员急停（含 `egress.consistency` 实测分流急停与超时不误杀）、2 档 `阻断/告警`、存量 `"skip"` 无损迁移与 22 项全探针执行 |
| 聚焦主窗与状态栏呈现及交互单测 | `swift test --disable-sandbox --filter "EnvironmentGatePresentationTests\|MenuBarPopoverPresentationTests"` | AC-04 ~ AC-08 通过：真实 `NSWindow` + `NSHostingView` + Vision OCR 验证全界面新文案与黑话零残留、双栏卡片等高对齐、默认全折叠、点击下方色块真实触发 `NSScrollView` 滚动到位、状态栏弹出窗同步渲染 |
| 全量测试套件 | `swift test --disable-sandbox` | `MoriCoreTests` + `MoriAppTests` 100% 通过，零回归 |
| 专项混淆与资源压测 | `bash scripts/verify-protection.sh`、`bash scripts/verify-resources.sh 1000` | 发布混淆转换与 Release 全量测试通过；高频巡检与并发双目标探测无句柄/内存泄漏 |
| 打包与只读审计验证 | `bash scripts/build-app.sh`、`swift run mori-diagnostics --audit --json` | 生成 `dist/Mori.app` 且内嵌 `verify-release.py` 通过；CLI 诊断 JSON 正常输出且零敏感泄露 |
| 真机实屏核验（手工补验） | 启动 `dist/Mori.app` 检查浅/深色外观下 5 个 Tab 与状态栏弹出窗 | 肉眼确认保护概览底部两张卡片严丝合缝对齐、环境检测默认全折叠且点击任一问题色块平滑居中滚动展开 |

---

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-03 | `swift test --disable-sandbox --filter "testConfirmedMultiTargetMismatchTripsButMissingTargetOnlyBlocksLaunch\|testLegacySkipAndMinimalActionsMigrateWithoutRewritingOtherSettings\|testFullAuditConfirmsSplitExitAndStopsRunningClaude"` | FAIL（修复前复现） | 三项用例分别复现双路不一致未触发急停、旧动作仍为跳过、全检后未停止和写入锁定。 |
| 2026-12-04 | `swift test --disable-sandbox`（原版隔离副本、定位与像素用例） | FAIL（修复前复现） | 原版色块点击后宿主滚动位置未移动；概览左右列底边相差 36.5pt。另在原版渲染中确认网卡明细默认展开。 |
| 2026-12-04 | `swift build --disable-sandbox` | PASS | 通过工作区允许的临时 Swift 构建及模块缓存目录编译。工具链提示用户级缓存不可写。 |
| 2026-12-04 | `swift test --disable-sandbox --filter "UnifiedGateRuleTests\|StateMigrationTests\|ProtectionGateTests\|MoriModelLifecycleTests"` | PASS | 49 项通过。验证 AC-01 至 AC-03、双路确诊异常急停与持久化锁定、超时阻止启动和解锁、晚到全检保留较新巡检结果以及国内参照保留。 |
| 2026-12-04 | `swift test --disable-sandbox --filter "EnvironmentGatePresentationTests\|MenuBarPopoverPresentationTests"` | FAIL | 工作区沙箱中的 AppKit 渲染受限。已在获授权的 Release 测试中验证浅深色两种尺寸的双栏对齐、默认全折叠、菜单栏色块跳转和实际滚动。 |
| 2026-12-04 | `swift test --disable-sandbox` | FAIL | 工作区沙箱限制本机回环连接及 AppKit 渲染。 |
| 2026-12-04 | `bash scripts/verify-protection.sh` | FAIL | 发布转换通过，Release 核心测试 123/123 通过，应用测试 38/40 通过。两条失败出现在 OCR 定位筛选按钮的步骤。测试已改用工具栏中稳定可识别文字的相对位置点击，调整后未复跑窗口测试。 |
| 2026-12-04 | `swift build --disable-sandbox --build-tests` | PASS | 最终测试源码编译通过，未启动应用或执行测试。 |
| 2026-12-04 | `bash scripts/verify-resources.sh 1000` | FAIL | 工作区沙箱拒绝绑定 `127.0.0.1`，压测未进入采样阶段。扩权未获批准。 |
| 2026-12-04 | `bash scripts/verify-discovery.sh` | PASS | 34 项安装和进程识别回归通过。 |
| 2026-12-04 | `bash scripts/build-app.sh` | PASS | 构建、签名和 `verify-release.py` 通过，生成 `dist/Mori.app`。打包工具链有调试符号路径告警。 |
| 2026-12-04 | `swift run mori-diagnostics --audit --json` | FAIL | SwiftPM 在工作区沙箱中无法启动内层沙箱，诊断程序未运行。现有测试覆盖脱敏及 JSON 兼容契约。 |
| 2026-12-04 | `codesign --verify --deep --strict /Applications/Mori.app`、`cmp /Applications/Mori.app/Contents/MacOS/Mori dist/Mori.app/Contents/MacOS/Mori` | PASS | 旧应用移入废纸篓，新应用已安装。安装后签名与构建产物一致，新旧版本号均为 0.6.5，新二进制摘要前缀为 `603148b4e6a2`。 |
| 2026-12-04 | `swift test --disable-sandbox --filter testCompactMenuBarProposalShowsAttentionItemsInObservationMode` | FAIL（修复前复现） | 358pt 宿主高度提议下，观察模式显示「需关注 (3)」和色块，三条检查结果全部缺失。 |
| 2026-12-04 | `swift build --disable-sandbox` | PASS | 状态栏弹出窗高度修复编译通过。 |
| 2026-12-04 | `swift test --disable-sandbox --filter "EnvironmentGatePresentationTests\|MenuBarPopoverPresentationTests"` | PASS | 17 项通过。358pt 紧凑提议下可见三条待关注项目、展开的分组及底栏。此前待复跑的两条筛选点击与主窗口实际滚动用例均通过。 |
| 2026-12-04 | `bash scripts/build-app.sh` | PASS | 菜单栏修复包重新构建、签名并通过发布校验，位于 `dist/Mori.app`。 |
| 2026-12-04 | `swift test --disable-sandbox` | PASS | 132 项核心、52 项应用测试（共 184 项）全量通过；策略预设与 8 项急停模型已由 `261204-db6` 承接收敛，全量 Release 验证、资源压测、只读审计与独立 Review 均在同工作区通过。 |

首次交付按用户指示完成本机应用替换，实屏核验由用户执行。菜单栏高度修复包已打包，当时运行中的 Mori 仍为首次交付版本。待收口项为 Release 全量验证、资源压测、只读审计命令和独立 Review。

---

## 变更日志

- **2026-12-03（修订定稿）**：根据用户确认更新两项关键决策——① 将「多站点出口一致性（`egress.consistency`）」升级为参与运行中急停，全部 8 项不可关闭核心阻断项统一显示 `🔒 急停` 并接入后台 10s 并发多站点探测（确诊分流不一致/命中受限区即急停，超时不误杀）；② 确认可选项采用方案 A（2 档 `阻断 / 告警`），彻底移除「跳过」并对存量 `"skip"` 做无损迁移。全部待确认项清零，可进入 `ak-dev`。
- **2026-12-03**：创建初稿（需求 ID `261203-7hu`），沉淀全界面文案通俗化方案、「阻断策略（含急停）/ 告警策略」模型重构、保护概览双栏卡片等高修复与环境检测矩阵点击定位修复方案。

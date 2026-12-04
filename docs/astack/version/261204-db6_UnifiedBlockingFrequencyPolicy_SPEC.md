# 统一阻断机制与四档频率策略重构

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261204-db6 |
> | 文档状态 | 已完成 |
> | 发布版本 | 未定 |
> | 创建日期 | 2026-12-04 |
> | 最后更新 | 2026-12-05 |
> | 作者 | zerovoxxx |
> | 关联文档 | 前置文案与二分策略 SPEC：[261203-7hu_CopyStrategyAndUXPolish_SPEC.md](261203-7hu_CopyStrategyAndUXPolish_SPEC.md)；核心门禁规则 SPEC：[261202-00g_UnifiedEnvironmentGate_SPEC.md](261202-00g_UnifiedEnvironmentGate_SPEC.md)；主窗口 UI 改版 SPEC：[261203-4n1_MainAppUIRedesign_SPEC.md](261203-4n1_MainAppUIRedesign_SPEC.md)；状态栏弹出窗 SPEC：[261203-xcm_MacOSMenuBarPopover_SPEC.md](261203-xcm_MacOSMenuBarPopover_SPEC.md) |
> | 一句话目标 | 将 22 项环境检测彻底收敛为无模式的「阻断 / 告警」单一策略体系与 F1–F4 四档触发频率，移除均衡/严格预设及 3 个独立开关，让所有阻断项统一参与启动拦截与运行期急停，并对重型探针实现告警态按需执行与切换阻断二次确认。 |

---

## 目标与非目标

### 目标（可验证结果）

1. **策略体系 MECE 收敛（仅保留「阻断 / 告警」两类，统一阻断机制）**：
   - 全产品不再区分「急停项」与「仅拦启动的阻断项」两套策略语义；策略只有 **阻断** 与 **告警** 两类：
     - **阻断**：同时参与 **入口门禁**（启动 Claude / 解锁前必须通过，`fail` 或 `unknown` 均拦截）与 **运行期急停**（保护开启时按所属频率档后台巡检，确诊 `fail` 立即终止受保护 Claude 并持久化锁定；超时或第三方不可达 `unknown` 绝不在运行期误杀已运行进程）；
     - **告警**：仅在用户主动查看「环境检测」或点击「立即检测」时展示提醒，不拦截启动、不触发急停、不跑后台定时巡检。
   - **固定阻断与可切换边界按频率档清晰切分（7 固定 + 15 可切换 = 22 项）**：
     - **F1（实时本机，2s / 事件即时，4 项）+ F2（高频出口，10s，3 项）= 7 项固定阻断（不可改为告警）**；
     - **F3（中频本机，60s + 路径/唤醒/execve，5 项）= 默认阻断（可切换为告警）**；
     - **F4（低频重检 / 换 IP 事件，10 项）= 默认告警（可切换为阻断）**。
   - 开箱默认策略为 **12 项阻断 / 10 项告警**。
2. **移除模式切换与 3 个独立策略开关，彻底消除隐性配置**：
   - 从「出口与规则」设置页移除 **均衡模式 / 严格模式** 预设卡片以及 **`严格检查网卡 DNS`**、**`要求多站点出口 IP 完全一致`**、**`代理已禁止 UDP`** 三个独立开关；
   - 原 3 个开关的业务语义按本质无损收口：
     - **`严格检查网卡 DNS`** → 并入 `leak.nic_dns` 固定采用严格判定口径（活跃网卡命中中国大陆 DNS、路由器私网 DNS、公网 IPv6 DNS 或未确认自动 DNS 均判 `fail`）；
     - **`要求多站点出口 IP 完全一致`** → 净化职责边界后，由 `egress.country` 与 `egress.restricted`（固定阻断）覆盖全部探测站点（Cloudflare + Claude）的地区与受限区防线，`egress.consistency` 纯粹化为「多站点出口 IP 一致性」（F4 默认告警 / 可切换，两路同国不同 IP 即判 `fail`）；
     - **`代理已禁止 UDP`** → 直接取消该开关，`leak.webrtc_udp` 仅在 STUN 确诊测出受限地区 IP 或与 Claude 出口不同的公网 IP 时判 `fail`，4 台 STUN 全无响应或 HTTPS 代理跳过盲发统一判 `warn` 提醒，确保不误杀主动禁止 UDP 的安全用户。
3. **明确客观失败与告警条件，防止运行期误杀和解锁死锁**：
   - 为 `egress.ip_churn`、`fp.host_device`、`fp.browser_render` 明确客观的 `fail` 条件。`fp.locale_lang`、`gate.cli_env` 检出违规时同样判 `fail`，由策略决定是否阻断。`ip.network_type` 识别为数据中心机房时仅判 `warn`。
   - `egress.ecosystem` 在运行期采用 **连续 2 次失败防抖** 后再触发急停（入口启动前 1 次失败即拦截），防止站点瞬断误杀；
   - `egress.ip_churn` 在因出口 IP 变动触发锁定后，用户执行「重新检查并解锁」通过时自动将当前出口 IP 确认为新基线（刷新 `state.lastIP`），避免解锁死锁；累计 48h ≥3 个不同 IP 但当前未再变化时仅判 `warn`，不形成 48 小时永久锁死。
4. **F4 重型探针按需执行（Lazy Execution）与切换阻断二次确认**：
   - 所有处于「告警」状态的 F4 规则在后台与启动门禁中**零执行、零等待**；仅在用户打开「环境检测」页、状态栏弹出窗或手动点「立即检测」时执行全量 22 项体检；
   - `fp.timezone` 与 `fp.locale_lang` 在后台 F3 巡检与启动门禁时只使用零延迟本机系统 API（`TimeZone.current`、`defaults read`），**不强制拉起 `WKWebView`**；仅当 `fp.browser_render` 被设为阻断或执行手动全检时才运行 `WKWebView`；
   - 将 8 项 F4 重型项（`egress.ecosystem`、`ip.trust_score`、`ip.risk_flags`、`ip.network_type`、`leak.dns`、`leak.webrtc_udp`、`fp.host_device`、`fp.browser_render`）或 2 项 F4 动态出口项（`egress.consistency`、`egress.ip_churn`）从 `告警 → 阻断` 切换时，弹出明确提示弹窗说明性能耗时/外联阻塞或动态节点触发急停的影响，经用户确认后生效。
5. **全界面、状态栏与 CLI 诊断术语极简统一**：
   - 全应用移除 `🔒 急停` 标签与「急停项 X/8 通过」的割裂计数；固定阻断项右侧显示 **`🔒 阻断`**，可切换项显示 **`阻断 | 告警`**；
   - 矩阵、概览、状态栏弹出窗与 `mori-diagnostics` 统一展示 **`阻断项 X/Y 通过`**（白点表示 7 项固定阻断）；
   - 「环境检测」页筛选栏在策略偏离默认配置时提供一键 **「恢复默认」** 按钮；展开卡片明示该项的**复检频率**与**阻断触发条件**；「保护测试」模拟演练同步更新为统一阻断机制口径。

### 非目标（明确不做）

- **不弱化既有核心安全不变量**：10 国受限地区名单、离线 APNIC 中国大陆 IPv4 表、已知国内 IPv6 DNS 判定、`SessionGate` 配置指纹校验、密钥 `0o600` stdin 隔离与「网络超时不误杀运行中进程」原则保持不变。
- **不引入新第三方依赖或外部测试框架**。
- **不改变 6 大领域与 22 项规则的总数及 `CheckID.rawValue` 标识符**：保持配置与诊断报告的标识稳定性。
- **不将 `gate.process_integrity` 改为盲杀进程**：进程识别作为急停底座仍仅产出 `pass` / `unknown`，读取不全时拦截新启动与解锁，不触发误杀。

### 关键假设与工作类型判定

- **工作类型判定**：依据 `ak-spec` 判定为**新功能（产品策略模型与运行时机制重构）**。本次变更实质改变了策略契约、持久配置字段迁移、后台多频率巡检调度以及设置页/检测页/状态栏交互，跨 `MoriCore`、`MoriApp`、`MoriDiagnostics` 三模块。
- **假设 A1（无存量迁移包袱，允许干净移除废弃字段）**：用户明确确认旧版将完全卸载并重新安装，本次不再保留 `AuditPreset`、`strictNICDNS`、`requireExactMultiTargetIP`、`udpBlockedByPolicy`、旧 `"skip"` 兼容分支或 `policySchemaVersion` 迁移层；`AuditPolicyConfig` 与 `DiagnosticsExporter.RedactedConfigSummary` 直接收敛为无模式、无冗余开关的极简结构。
- **假设 A2（已停用物理网卡子行保留静默灰显）**：`leak.nic_dns` 展开表格内的 `PhysicalNICState.disabled` 子行继续显示灰显「已停用」且不触发阻断。
- **全部决策已清零**：所有核心产品与数据契约决策均已由用户逐条确认，无未决项，可直接进入 `ak-dev`。

---

## 外部参照与设计取舍

### 外部参照分析

- **macOS 系统防火墙 / Little Snitch / Tailscale 健康规则模型**：
  - **可借鉴点**：对用户只暴露「动作结果（阻断 / 告警）」而不暴露底层多层状态机（L1/L2 + 预设矩阵 + 散落子开关）；重型外联诊断按需触发而非在后台静默消耗流量与 CPU；高风险/高耗时规则启用时给出原地确认。
  - **不采用点**：不提供复杂的全局 Profile/Preset 切换器，避免“预设覆盖单条开关、单条开关又把预设打成自定义”的双向心智负担。
- **本仓前置 SPEC [261203-7hu](261203-7hu_CopyStrategyAndUXPolish_SPEC.md)**：
  - **可借鉴点**：沿用 2 档 `阻断 | 告警` 行内控件、4 态矩阵图例、双栏等高布局与独立行锚点滚动定位，及无内部黑话的通俗中文文案风格。
  - **不采用点**：废弃 7hu 中“8 项急停 + 14 项仅拦启动不急停”的双轨心智以及均衡/严格双预设。

### 关键设计取舍与决策记录

| 决策 | 方案与推荐 | 结论 | 确认方式 |
|---|---|---|---|
| 策略模型与模式收敛 | A. 保留均衡/严格双模式 + 3 独立开关 / B. 彻底移除模式与 3 独立开关，收敛为「阻断 / 告警」两类 + F1–F4 频率档统一阻断机制；推荐 B | B | 用户确认 |
| F1–F4 频率与默认归属 | F1（4 项 2s）+ F2（3 项 10s）固定阻断不可切；F3（5 项 60s，含 `fp.locale_lang`）默认阻断可切；F4（10 项，含 `egress.consistency` 与 `egress.ip_churn`）默认告警可切 | 7 固定阻断 + 5 默认阻断 + 10 默认告警 | 用户确认 |
| `leak.nic_dns` 严格口径 | A. 仅确诊中国大陆 DNS 判 `fail`，私网/IPv6 判 `warn` / B. 统一严格口径，活跃网卡国内/路由器私网/公网 IPv6/未确认自动 DNS 均判 `fail`；推荐按安全严谨度由用户拍板 | B | 用户确认 |
| `egress.ip_pin` 归属 | A（推荐）：`egress.ip_pin` 保留为 F2 固定阻断（未开固定 IP 恒 `pass`，开启则不可降级），仅 `egress.ip_churn` 与 `egress.consistency` 归入 F4 默认告警可切 / B：连同 `egress.ip_pin` 一并改为可切换 | A | 用户确认 |
| 存量 `state.json` 与废弃字段处理 | A. 保留旧字段兼容并做 v1→v2 迁移 / B. 不兼容存量（旧版完全卸载重装），直接移除 `AuditPreset`、`strictNICDNS`、`requireExactMultiTargetIP`、`udpBlockedByPolicy` 及旧 `"skip"` 迁移代码，不引入 `policySchemaVersion` 迁移层 | B（不考虑存量，彻底精简） | 用户确认 |

---

## 变更范围

### 1. 修改文件

| 文件路径 | 所属模块 | 职责与改动要点 |
|---|---|---|
| `Sources/MoriCore/AuditModels.swift` | `MoriCore` | 新增 `CheckFrequencyTier`（`.f1`/`.f2`/`.f3`/`.f4`）与 `BlockingToggleNotice`（区分重型性能提示与动态节点触发提示）；更新 `CheckID` 的 `isHard`（7 项）、`frequencyTier`、`defaultAction`、`cadenceLabel`、`blockingToggleNotice` 与 `egress.consistency` 标题/说明；`EnforcementPolicy.hard.label` 改为 `"阻断"`；`ConfigurableAction` 仅接受 `"block"` / `"warn"`（移除旧 `"skip"` 兼容分支）；**彻底移除** `AuditPreset` 枚举及 `AuditPolicyConfig` 中的 `strictNICDNS`、`requireExactMultiTargetIP`、`udpBlockedByPolicy`、`apply(preset:)`、`matchedPreset`；`AuditPolicyConfig` 新增 `isDefaultPolicy`、`resetActionsToDefault()`、`activeBlockingConfigurableChecks`，保持 7 项固定阻断项 fail-closed 拒绝解码篡改；`AuditReport` 新增 `blockingPassCount` / `blockingTotalCount` / `fixedBlockingChecks`。 |
| `Sources/MoriCore/AuditEvaluator.swift` | `MoriCore` | 升级 `egress.country`、`egress.restricted`、`egress.ip_pin` 核验双路全部探测站点；净化 `egress.consistency` 专查多站点出口 IP 一致性（不同 IP 判 `.fail`）；补齐 `egress.ip_churn`（IP 变动判 `.fail`，解锁时确认新基线，48h ≥3 且未变仅 `.warn`）、`ip.network_type`（机房判 `.warn`）、`fp.host_device`（VM/虚拟 GPU/中文字体判 `.fail`）、`fp.browser_render`（软渲染/绘图异常/平台矛盾判 `.fail`）；解耦 `fp.locale_lang`、`gate.cli_env` 恒产客观 `.fail`；`leak.nic_dns` 恒用严格口径（选 B）；`leak.webrtc_udp` 取消 `udpBlockedByPolicy` 分支并将无响应统一判 `.warn`；重构 `aggregateRuntime` / `aggregateLaunch`（兼容映射 `l1Decision`/`l2Decision`），让所有设为「阻断」且确诊 `.fail` 的检查（含 F3/F4，且 `egress.ecosystem` 运行期支持 2 次失败防抖）均触发 `.trip`，`unknown` 仅触发 `.wait`。 |
| `Sources/MoriCore/GateAuditRunner.swift` | `MoriCore` | 扩展 `runFullL2WithSnapshot` / 新增按需执行接口 `runTargetedChecks(_ targetChecks: Set<CheckID>, ...)`：支持仅执行指定阻断集合（F3 仅本机零延迟 API 不拉 `WKWebView`；F4 仅对设为阻断的项检查 TTL 缓存并执行未命中探针），保持手动全检 22 项完整覆盖与 18s 预算。 |
| `Sources/MoriCore/DiagnosticsExporter.swift` | `MoriCore` | `RedactedCheck` 新增 `frequencyTier`；`RedactedConfigSummary` 彻底移除 `preset`、`strictNICDNS`、`requireExactMultiTargetIP`、`udpBlockedByPolicy`，仅保留当前生效的配置摘要与脱敏 `actions`（零公网 IP / 密钥泄露）。 |
| `Sources/MoriApp/MoriModel.swift` | `MoriApp` | 新增 `f3Loop`（每 60 秒 + 路径变化 + 唤醒触发，仅跑当前设为阻断的 F3 项）与 F4 按需调度（仅在保护开启且存在设为阻断的 F4 重型项时，按换 IP / 换路径 / TTL 到期 / 新切阻断事件异步触发）；新增 `consecutiveEcosystemFailures` 防抖计数；`freshCheck()` 仅阻塞等待当前设为阻断的检查项（告警态 F4 零阻塞）；`recover()` 解锁通过时刷新 `state.lastIP` 防 `egress.ip_churn` 死锁；新增 `resetAuditPolicyToDefault()`；更新 `simulate(_:)` 模拟演练脚本与事件文案。 |
| `Sources/MoriApp/MoriView.swift` | `MoriApp` | 「出口与规则」页彻底删除「检测策略」分组（移除均衡/严格卡片与 3 个独立开关）；「保护概览」Hero 文案与按钮提示统一为「阻断机制」口径；「保护测试」更新第 6 项演练卡片说明与启用保护确认弹窗文案。 |
| `Sources/MoriApp/EnvironmentGateView.swift` | `MoriApp` | 筛选栏右侧按需展示「恢复默认」按钮；F4 项行内展示轻量频率/重检微标（`外联` / `重检`）；切 F4 项为「阻断」时触发确认 `.alert` 说明耗时或动态节点风险；展开详情展示频率标签与统一的阻断/急停说明；移除 `egress.consistency` 中指向旧开关的过时提示语。 |
| `Sources/MoriApp/MoriTheme.swift` | `MoriApp` | `MoriCheckPolicyControl` 固定项标签由 `🔒 急停` 改为 `🔒 阻断`（tooltip 同步为「核心阻断项，策略不可修改」）。 |
| `Sources/MoriApp/MoriGatePulseMatrix.swift` | `MoriApp` | 左侧白点格收敛为 7 项固定阻断，右侧 15 项可切换；顶部胶囊统一展示 **`阻断项 X/Y 通过`** / **`N 项阻断`**；底部图注改为「白点为核心阻断项（不可改为告警） · 点击色块定位详情」。 |
| `Sources/MoriApp/MoriMenuBarPopoverView.swift` | `MoriApp` | Layer 1 副标题与 Layer 4 胶囊统一更新为 **`阻断 X/Y`**；弹出窗内快速切换 F4 项为「阻断」时同步走二次确认保护（避免误触拖慢）。 |
| `Sources/MoriDiagnostics/main.swift` | `MoriDiagnostics` | 人类可读审计输出头部由 `急停项 X/8 通过` 改为 `阻断项 X/Y 通过`，逐项展示频率档与阻断/告警策略。 |
| `Tests/MoriCoreTests/UnifiedGateRuleTests.swift`、`StateMigrationTests.swift`、`MoriAppTests/ProtectionGateTests.swift`、`MoriModelLifecycleTests.swift`、`EnvironmentGatePresentationTests.swift`、`MenuBarPopoverPresentationTests.swift` | `Tests` | 按新契约更新既有断言，并补充全套回归与呈现层验收测试。 |

实际接线还涉及 `MoriCore/Policy.swift`、`EgressConsistency.swift`、`SessionGate.swift` 和 `MoriApp/Entry.swift`、`CLIEntry.swift`。它们负责出口观测时效、站点可达性以及终端启动前的双向确认。测试另覆盖 `MoriCoreTests.swift`、`IPIntelligenceAndLeakTests.swift` 与 `ProtectionIntegrityTests.swift`。

### 2. 新增 / 删除文件

- **新增文件**：无（全部在既有模块内演进，避免多余抽象）。
- **删除文件**：无。

### 3. 存量边界与回滚方案

- **无存量迁移边界**：用户已明确旧版将完全卸载后重新安装，因此本次不保留旧 `state.json` 迁移逻辑，彻底清理废弃的 `AuditPreset`、3 个独立开关字段与 `"skip"` 兼容分支；对 7 项 F1/F2 固定阻断项在 JSON 中被篡改为 `"warn"` 时继续 fail-closed 抛出 `DecodingError`。
- **回滚方案**：若需回退，直接 `git revert` 本次提交并重装对应版本即可；重装时清空本地状态目录与旧版完全隔离。

---

## 实现说明

### 1. 22 项规则完整矩阵（频率档 × 策略边界 × 客观 `fail` 条件）

| 频率档 | 策略边界 | 规则（`CheckID`） | 客观 `fail` 条件（策略=阻断时拦启动 + 运行期急停） | 仅 `warn` 条件（不阻断不急停） | 切阻断确认提示 |
|---|---|---|---|---|---|
| **F1 · 2s 本机实时** | 固定阻断（不可切） | `net.transport` 代理与隧道连接 | 端口拒绝、直连路由或非法代理配置 | — | — |
| **F1 · 2s 本机实时** | 固定阻断（不可切） | `net.path_stability` 网络连接稳定性 | 代理换端口/地址或「代理 ↔ 隧道」互切 | 隧道接口间变更 | — |
| **F1 · 2s 本机实时** | 固定阻断（不可切） | `gate.process_integrity` Claude 进程识别 | 不产 `fail`；`unknown` 仅拦启动与解锁（急停底座，不盲杀） | — | — |
| **F1 · 实时事件** | 固定阻断（不可切） | `gate.state_permit` 保护状态与启动许可 | 写盘失败、指纹漂移（急停）；无写权/待修复/已锁定（维持拦截） | — | — |
| **F2 · 10s 出口采样** | 固定阻断（不可切） | `egress.country` 出口地区匹配 | Cloudflare / Claude 任一路国家 ≠ 目标国 | — | — |
| **F2 · 10s 出口采样** | 固定阻断（不可切） | `egress.restricted` 受限地区检查 | Cloudflare / Claude 任一路命中 10 国或离线 CN IP 表 | — | — |
| **F2 · 10s 出口采样** | 固定阻断（不可切） | `egress.ip_pin` 指定出口 IP 匹配 | 开启固定 IP 时，任一路出口 ≠ 指定 IP（未开恒 `pass`） | — | — |
| **F3 · 60s + 路径/唤醒** | 默认阻断（可切） | `leak.ipv6` IPv6 防泄露 | 活跃物理网卡未关 IPv6、非隧道公网 IPv6 或非隧道 IPv6 路由 | — | 无需弹窗 |
| **F3 · 60s + 路径/唤醒** | 默认阻断（可切） | `leak.nic_dns` 本机网卡 DNS 检查 | **统一严格口径（选 B）**：活跃网卡含中国大陆 DNS、路由器私网 DNS、公网 IPv6 DNS、未确认自动 DNS，或额外补充国内 DNS | 回环/Fake-IP 代理未就绪、备用网卡风险、非 CN 额外 DNS | 无需弹窗 |
| **F3 · 60s + 唤醒** | 默认阻断（可切） | `fp.timezone` 系统与浏览器时区 | 系统或（若已采集）浏览器为中国大陆时区，或两者不一致 | 与出口参考时区偏移 >60 分钟 | 无需弹窗 |
| **F3 · 60s + 唤醒** | 默认阻断（可切） | `fp.locale_lang` 系统与应用语言 | 系统/Claude 首选简体中文，或系统/Claude/浏览器语言偏离目标国 | — | 无需弹窗 |
| **F3 · 60s + execve 实时** | 默认阻断（可切） | `gate.cli_env` Claude Code 安装与环境变量 | ≥2 份真实 CLI 安装，或存在 7 个认证/代理覆盖变量 | — | 无需弹窗 |
| **F4 · 伴随出口采样** | 默认告警（可切） | `egress.consistency` 多站点出口 IP 一致性 | Cloudflare 与 Claude 两路出口 IP 不一致 | — | 提示动态/负载均衡多 IP 易触发急停 |
| **F4 · 换 IP 事件** | 默认告警（可切） | `egress.ip_churn` 出口 IP 变化 | 当前出口 IP 较已确认基准 `lastIP` 发生变化（解锁通过自动刷新基准） | 近 48h 累计 ≥3 个不同 IP 但当前未再变化 | 提示动态节点切线将立即急停，解锁需重新确认 |
| **F4 · TTL 3m** | 默认告警（可切） | `egress.ecosystem` Claude 服务连通性 | 3 个核心站点任一不可达（运行期**连续 2 次失败**才急停） | 延迟 ≥500ms、官方非 `none` 或状态页失败 | **⚠️ 拖慢提示**：外联 3 站点+状态页（最长 6s） |
| **F4 · TTL 10m / 换IP** | 默认告警（可切） | `ip.trust_score` IP 信任分 | Net.Coffee `<25`、自定义/本地库 `≥阈值`、受限区强制 0/100 | Net.Coffee 25–79 分 | **⚠️ 拖慢提示**：换 IP/10m 阻塞等信誉 API（最长 10s） |
| **F4 · TTL 10m / 换IP** | 默认告警（可切） | `ip.risk_flags` IP 风险标记 | 命中 VPN / Proxy / Tor / 爬虫 / 滥用 / 黑名单任一 | — | **⚠️ 拖慢提示**：同上（共享信誉查询与缓存） |
| **F4 · TTL 10m / 换IP** | 默认告警（可切） | `ip.network_type` IP 网络类型 | — | 识别为数据中心机房 IP | **⚠️ 拖慢提示**：启动时可能等待 ASN/PeeringDB 补查。 |
| **F4 · TTL 10m / 换IP** | 默认告警（可切） | `leak.dns` DNS 出口防泄露 | 权威侧捕获的递归 DNS 任一位于受限地区 | 无解析器结果或部分归属待确认 | **⚠️ 拖慢提示**：内置 1.5–3s 等待 + GeoIP 查询 |
| **F4 · TTL 10m / 换IP** | 默认告警（可切） | `leak.webrtc_udp` UDP 防泄露 | STUN 测出受限区或 ≠ Claude 出口的公网 IP | STUN 全无响应（禁 UDP 亦属安全）、HTTPS 代理自动跳过 | **⚠️ 拖慢提示**：禁 UDP 代理会跑满 4 秒超时 |
| **F4 · TTL 30m** | 默认告警（可切） | `fp.host_device` 本机设备环境 | 检出虚拟机、虚拟显卡或中文办公字体 | — | **⚠️ 拖慢提示**：`system_profiler` 耗时占 CPU；装过中文字体会阻断 |
| **F4 · TTL 30m** | 默认告警（可切） | `fp.browser_render` 浏览器渲染环境 | 检出软渲染、WebGL/Canvas 异常、缺 UA/platform 或平台声明矛盾 | — | **⚠️ 拖慢提示**：拉起 `WKWebView` 进程（1–8s + 常驻内存） |

### 2. 后台调度、按需门禁与防误杀关键流

1. **统一判定契约（`AuditEvaluator`）**：
   - `AuditObservationSnapshot` 新增 `consecutiveEcosystemFailures: Int = 0` 与 `confirmCurrentIPAsBaselineForRecovery: Bool = false`（仅 `recover()` 流程置 `true`）。
   - `aggregateRuntime` 遍历全部 `checks`：
     - 先处理 F1/F2 固定阻断项（优先级最高，保持错误原因最直接）；
     - 再遍历设为 `.configurable(.block)` 的 F3/F4 项：
       - `status == .fail`：若是 `.egressEcosystem` 且处于运行期（非启动门禁），要求 `snapshot.consecutiveEcosystemFailures >= 2` 才返回 `.trip`，单次失败仅返回 `.warn`；其余全部立即返回 `.trip("\(check.id.title)：\(check.summary)")`；
       - `status == .unknown`：不返回 `.trip`，继续由 `aggregateLaunch` 返回 `.wait` 拦截新启动与解锁。
2. **启动门禁（`freshCheck()`）零多余等待**：
   - 先采样 F1/F2（代理、进程、双路出口）；
   - 计算 `activeBlocking = settings.auditPolicy.activeBlockingConfigurableChecks`（即 F3/F4 中当前设为 `.block` 的子集）；
   - 调用 `auditRunner.runTargetedChecks(activeBlocking, ...)`：
     - 仅运行 `activeBlocking` 所需的探针（未命中 TTL 才执行），**告警态的 F4 重型项完全跳过，不拉起 `WKWebView`、不发 DNS/STUN/IP 信誉请求**；
     - 在开箱默认配置（7 固定 + 5 F3 本机轻检）下，启动前全量校验在 **~300ms 内完成**，零外部信誉卡顿。
3. **后台 F3 / F4 周期任务（`MoriModel`）**：
   - `f3Loop`：每 60 秒唤醒一次（同时监听路径变更与系统唤醒），当存在任意 F3 阻断项时调用 `runTargetedChecks(activeF3Blocking)` 并合并回 `lastAuditSnapshot`（不覆盖已有的 F4 观测）；若保护开启且 `auditReport.l1Decision` 为 `.trip` 立即调用 `trip(reason)`。
   - `f4Scheduler`：仅在 `state.enabled && state.lockedReason == nil` 且存在设为阻断的 F4 重型项时激活；当出口 IP 变化、路径变化、用户刚将某 F4 项切换为阻断、或任一阻断 F4 项 TTL 过期时异步调度 `runTargetedChecks(dueF4Blocking)`；若 `egress.ecosystem` 首次失败则递增 `consecutiveEcosystemFailures` 并在 5 秒后安排复核，连续第 2 次仍失败才触发 `trip`。
   - **全检与后台共存**：用户进入「环境检测」或点击「立即检测」依然跑完整 22 项，将最新全量观测写回 `lastAuditSnapshot` 与 TTL 缓存供后续复用。

### 3. 独立 Review 需求

- **需要独立 Review**（在 `ak-dev` 完成后、`ak-ship` 前按 `ak-code-review` 执行）。
- **理由**：同时命中三条强制评审条件——① 跨模块改动（`MoriCore`、`MoriApp`、`MoriDiagnostics`）；② 修改持久配置结构与对外诊断契约（`AuditPolicyConfig` 精简、`DiagnosticsExporter`）；③ 涉及高风险安全急停与进程终止防误杀逻辑（所有阻断项接入运行期急停）。

---

## 验收标准

### A. 核心规则、调度与配置契约（`MoriCore` & `MoriModel`）

- **AC-01（7 固定 + 5 默认阻断 + 10 默认告警）**：新建默认 `AuditPolicyConfig()` 时，`CheckID.hardChecks` 严格为 7 项（F1 4 项 + F2 3 项，不含 `egress.consistency` 与 `egress.ip_churn`）；开箱默认 `blockingStrategyCount == 12`、`warningStrategyCount == 10`；尝试将 7 项固定阻断项设为 `.warn` 或在 JSON 中降级均被拒绝（`setAction` 返回 `false`，解码抛错）。
- **AC-02（双路地区/受限区收归固定阻断，`egress.consistency` 纯粹化）**：
  - 当 Cloudflare 出口 `SG`、Claude 出口 `CN`（目标 `SG`）时，即使 `egress.consistency` 为告警，`egress.country` 与 `egress.restricted` 仍返回 `.fail` 并触发 `.trip` 急停；
  - 当 Cloudflare 与 Claude 同为 `SG` 但 IP 不同时，`egress.country` 与 `egress.restricted` 均 `.pass`，`egress.consistency` 返回 `.fail`——策略为告警时不拦截不急停，切为阻断后立即拦截启动并在运行期触发急停。
- **AC-03（统一阻断机制参与运行期急停，超时绝不误杀）**：
  - 保护开启时，任意设为「阻断」的 F3/F4 项确诊 `.fail`（如 `leak.nic_dns` 命中 `192.168.1.1`、`fp.timezone` 切到 `Asia/Shanghai`、`fp.host_device` 设为阻断且检出虚拟机、`fp.browser_render` 设为阻断且检出软渲染）均触发 `.trip`、调用 `ProcessStopper` 终止受保护 Claude 并持久化锁定；
  - `ip.network_type` 识别为数据中心机房 IP 时，在告警和阻断策略下均返回 `.warn`，允许启动与解锁，运行中继续放行。
  - 设为阻断的规则返回 `.unknown`（网络超时/第三方接口报错）时，运行期不触发 `.trip`、不杀运行中进程，但启动与解锁判定返回 `.wait` 严格拦截；
  - `egress.ecosystem` 设为阻断时，运行期单次不可达不急停，连续 2 次不可达触发急停锁定；启动前单次不可达即拦截。
- **AC-04（`leak.nic_dns` 选 B、`leak.webrtc_udp` 无开关防误杀、`egress.ip_churn` 解锁防死锁）**：
  - `leak.nic_dns` 对活跃网卡路由器私网 DNS（如 `192.168.1.1`）、公网 IPv6 DNS 与未确认自动 DNS 恒判 `.fail`；
  - `leak.webrtc_udp` 在 4 台 STUN 全无响应时返回 `.warn`（即使设为阻断也不拦截、不急停），仅在测出受限或 ≠ Claude 的公网 IP 时判 `.fail` 触发阻断；
  - `egress.ip_churn` 设为阻断且出口 IP 变动时触发 `.trip` 锁定；用户调用 `recover()` 且其余阻断项通过时成功解锁并刷新 `state.lastIP` 为新 IP，不再反复死锁；近 48h ≥3 个不同 IP 但当前未变动时仅 `.warn`。
- **AC-05（F4 按需执行与不拉起 `WKWebView`）**：
  - 默认策略（全部 F4 为告警）下执行启动门禁 `freshCheck()` 与后台 60s F3 巡检时，`GateAuditRunner` **不调用** `ecosystem`、`intelligence`、`dnsLeak`、`stun`、`hostDevice`、`browserRender` 任一探针；
  - 将某一 F4 项（如 `ip.trust_score`）切为阻断后，`freshCheck()` 与换 IP 调度仅按需触发对应探针，其余仍为告警的 F4 探针（含 `browserRender`）仍不被调用。
- **AC-06（极简配置序列化、防篡改与恢复默认）**：
  - 序列化 `AuditPolicyConfig` 与 `DiagnosticsExporter.RedactedConfigSummary` 的 JSON 中不再包含 `preset`、`strictNICDNS`、`requireExactMultiTargetIP`、`udpBlockedByPolicy`；
  - 尝试反序列化包含无效策略值（如 `"skip"`）或试图覆盖 7 项固定阻断项的 JSON 时 fail-closed 抛错；
  - 修改若干 F3/F4 项策略后调用 `resetAuditPolicyToDefault()`，全部 15 项可切换规则恢复为 F3 `.block` + F4 `.warn`，`isDefaultPolicy == true`。

### B. 用户可见界面、交互与诊断输出（`MoriApp` & `MoriDiagnostics`）

- **AC-07（「出口与规则」设置页瘦身）**：在主窗口打开「出口与规则」Tab，页面内**不存在**「均衡模式」「严格模式」「严格检查网卡 DNS」「要求多站点出口 IP 完全一致」「代理已禁止 UDP」文案与控件；目标地区、IP 信誉数据源、指定出口 IP、保护对象、菜单栏显示 5 组正常展示与保存。
- **AC-08（「环境检测」页统一标签、频率说明、恢复默认与切换二次确认）**：
  - 打开「环境检测」Tab：顶部总览显示 `阻断项 X/Y 通过`（不再出现 `急停项`）；左侧 7 格固定项显示白点，右侧 15 格无白点；列表行中 7 项固定阻断右侧显示 `🔒 阻断`，15 项可切换显示 `阻断 | 告警`；
  - 8 项 F4 重型规则行内带有轻量耗时/外联微标；点击将任意 F4 项（重型或动态出口项）从 `告警` 切为 `阻断` 时弹出确认提示窗，点「取消」策略保持 `告警`，点「设为阻断」后策略更新为 `阻断` 且筛选栏 `阻断策略（N）` 计数加 1；
  - 任意修改策略偏离默认后，筛选栏右侧出现「恢复默认」按钮，点击后一键恢复为 `阻断策略（12）` / `告警策略（10）` 且按钮自动隐藏；
  - 展开任意检测卡片可见明确的复检频率描述（2 秒 / 10 秒 / 60 秒 / 换 IP 与 TTL 复检）。
- **AC-09（保护概览、保护测试、状态栏弹出窗与 CLI 诊断一致）**：
  - 保护概览、状态栏弹出窗（364pt）与 `mori-diagnostics --audit` 人类可读输出全部同步为 `阻断 X/Y` 口径，零 `急停项 8/8` 残留；
  - 在「保护测试」页运行「本机规则阻断」演练，输出明确显示确诊异常时触发急停锁定、手动复检后解锁；
  - `mori-diagnostics --audit --json` 正常输出脱敏 JSON，每条 check 含 `frequencyTier` 且零公网 IP/密钥泄露。

---

## 验证计划

| 阶段 | 命令 | 覆盖验收项与预期信号 |
|---|---|---|
| 编译与类型检查 | `swift build --disable-sandbox` | `MoriCore` / `MoriApp` / `MoriDiagnostics` 零错误编译通过 |
| 聚焦核心规则与配置契约单测 | `swift test --disable-sandbox --filter "UnifiedGateRuleTests\|StateMigrationTests\|IPIntelligenceAndLeakTests"` | 覆盖 AC-01、AC-02、AC-03（评估层）、AC-04、AC-06：全部用例通过，含 7 固定/5 F3/10 F4 边界、双路归位、选 B DNS、UDP 无响应不误杀、极简配置防篡改与恢复默认 |
| 聚焦运行期急停与按需调度单测 | `swift test --disable-sandbox --filter "ProtectionGateTests\|MoriModelLifecycleTests"` | 覆盖 AC-03（运行期 F3/F4 急停、超时不误杀、ecosystem 2 次防抖）、AC-04（`ip_churn` 解锁刷新基线）、AC-05（告警态 F4 零探针调用） |
| 聚焦主窗与状态栏呈现及交互单测 | `swift test --disable-sandbox --filter "EnvironmentGatePresentationTests\|MenuBarPopoverPresentationTests"` | 覆盖 AC-07、AC-08、AC-09：验证设置页移除预设与 3 开关、环境检测 `🔒 阻断` / `阻断项 X/Y` / F4 微标与二次确认 / 恢复默认按钮、弹出窗同步渲染 |
| 全量单元测试与专项回归 | `swift test --disable-sandbox`、`bash scripts/verify-discovery.sh`、`bash scripts/verify-protection.sh` | 全量测试 100% 通过，发布混淆构建与核心回归零失败 |
| 打包与只读诊断验证 | `bash scripts/build-app.sh`、`swift run mori-diagnostics --audit --json` | 产物 `dist/Mori.app` 通过 `verify-release.py`；CLI 审计输出符合 AC-09 且零敏感信息泄露 |
| 独立代码审查 | 按 `ak-code-review` 对本次工作区变更执行评审 | 无未处理的阻断级/高危缺陷，评审结论写回下方验证记录 |

---

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-04 | `swift test --disable-sandbox --filter UnifiedGateRuleTests.testAC01`（实现前） | FAIL | 旧实现的固定项、可配项及默认阻断、告警计数共 4 处不符合新契约。 |
| 2026-12-04 | `swift build --disable-sandbox` | PASS | MoriCore、MoriApp、MoriDiagnostics 编译通过。 |
| 2026-12-04 | `swift test --disable-sandbox --filter "UnifiedGateRuleTests\|StateMigrationTests\|IPIntelligenceAndLeakTests"` | PASS | 53 项。覆盖四档归属、双路固定防线、离线 CN、客观失败、超时、严格 DNS、禁 UDP 与策略解码。 |
| 2026-12-04 | `swift test --disable-sandbox --filter "ProtectionGateTests\|MoriModelLifecycleTests"` | PASS | 35 项。验证选择性探针调用、锁定落盘、进程替身收到急停、服务两次实测、解锁基准、指纹撤销及默认策略持久化。 |
| 2026-12-04 | `swift test --disable-sandbox --filter "EnvironmentGatePresentationTests\|MenuBarPopoverPresentationTests"` | PASS | 17 项。实际窗口覆盖设置五组、矩阵、复检频率、外联与重检微标、二次确认的取消与接受、恢复默认、演练及 364pt 弹出窗。 |
| 2026-12-04 | `swift test --disable-sandbox --filter "testLocalTimezonePatrol\|testBlockingReputationBypasses\|testPartialClaudeTimeout\|testWakeRetries"` | PASS | 曾复现 Claude 单路超时误认换 IP、同一 IP 唤醒后漏查信誉、旧磁盘信誉和旧浏览器时区被当成本次证据。已分别验证同源采样、出口恢复即复检、阻断信誉源按 10 分钟 TTL 刷新、F3 独立从本机取样。 |
| 2026-12-04 | `swift test --disable-sandbox --filter "ProtectionGateTests\|UnifiedGateRuleTests"` | PASS | F2 超时仍处理已确诊的本机失败。手动检测记录本次换 IP 的客观失败并遵守告警策略。首次服务失败后，提前申请启动立即被拦，运行期仍等待 5 秒后的新采样。全检中出口改变时，信誉请求使用本次确认的 Claude IP。 |
| 2026-12-04 | `swift test --disable-sandbox --filter "testNewerLiveExitCannot\|testConfirmedNonDatacenter\|testInFlightLaunchAuditCannot\|testFullAuditConfirmsSplit\|testNewlyReturnedSixSecondExit"` 及 STUN、浏览器专项 | PASS | 慢 6 秒的有效出口以收到时间判定。全检外联等待本次出口，运行期与手动结果冲突时保留较新出口独立证据。真实采集浏览器时同步核验本机时区与语言；已确定非机房的企业等地址可通过。 |
| 2026-12-04 | `swift test --disable-sandbox --filter testUnexpectedFingerprintDriftOnCurrentPermit` | PASS | 原测试复现有效许可遇到外部凭据变化仅被拒绝。修复后即使版本和路径未变也会急停并落盘；正常保存策略仍撤销旧许可。 |
| 2026-12-04 | `swift test --disable-sandbox --filter ProtectionIntegrityTests.testLocalChannelRequiresFinalOwnerConfirmation` | PASS | 首轮全量发现 CLI 退出可能先于主实例确认。拒绝回执通过同一已认证连接后才结束，专测覆盖确认、拒绝与指纹校验。 |
| 2026-12-04 | `swift test --disable-sandbox --filter testTerminalFaultLatchesLockWhileUnknownExitOnlyWaits` | PASS | 全量回归曾在急停已发出、锁尚待写盘时收到 CLI 拒绝。现等待本次已排队的状态保存后才回复，原持久化断言通过。 |
| 2026-12-04 | 默认策略健康路径 `freshCheck()` 实测 | PASS | 隔离状态目录，以本机实际出口地区作为目标，保留默认 12 项阻断。三次均采齐 5 项 F3 并放行，用时 272、235、250 ms。 |
| 2026-12-04 | `swift test --disable-sandbox` | PASS | 132 项核心、52 项应用测试，共 184 项，零失败。 |
| 2026-12-04 | `bash scripts/verify-discovery.sh` | PASS | 34 项发现回归。 |
| 2026-12-04 | `bash scripts/verify-protection.sh` | PASS | 发布转换自检及 release 下 132 项核心、52 项应用测试通过。 |
| 2026-12-04 | `bash scripts/verify-resources.sh 1000` | PASS | 请求、重试、取消、轮询与模型生命周期压力检查均达到稳定水平。 |
| 2026-12-04 | `bash scripts/build-app.sh` | PASS | arm64 应用打包，签名、标识、静态标记与包内容校验通过。 |
| 2026-12-04 | `swift run mori-diagnostics --audit --json`、`swift run mori-diagnostics --audit` | PASS | 脱敏 JSON 含 22 个唯一 ID、4/3/5/10 个档位与 15 项有效可配策略，扫描未检出公网 IP 或密钥字面量。文本输出展示阻断项通过数和逐项频率。 |
| 2026-12-04 | `ocr delegate preview --format json`、`ocr delegate rule --format json …`，独立 ak-code-review | PASS | 按开展本次实现前的工作区快照审查 16 个源码文件、9 个测试文件和本 SPEC，共 26/26，无跳过项。独立 12 个场景与仓库 9 个专项均通过；原锁定落盘断言另连续通过 10 次。最终无遗留发现。 |
| 2026-12-04 | `git diff --check`、`python3 .claude/skills/ak-spec/scripts/spec_workflow.py list --root .` | PASS | 变更无空白错误，索引识别本 SPEC 为已完成。 |
| 2026-12-04 | `swift test --disable-sandbox` | PASS | 修复 `MenuBarPopoverPresentationTests.testAC03` 中 `blockedModel` 未先将默认阻断的 `leak.nic_dns` 切为告警导致的竞态超时后，132 项核心 + 52 项应用共 184 项测试全量通过。 |
| 2026-12-05 | `swift test --disable-sandbox --filter UnifiedGateRuleTests`、`swift run mori-diagnostics --audit --json` | PASS | 24 项核心规则测试通过。回归覆盖两种策略下机房均告警放行，以及阻断策略下分类未知时暂缓启动。本机 CLI 实测 `ip.network_type` 为 F4、`warn`，识别为数据中心机房。 |
| 2026-12-05 | `swift build --disable-sandbox`、`swift test --disable-sandbox`、`bash scripts/verify-protection.sh`、`bash scripts/build-app.sh` | PASS | 首轮调试测试有一项弹出窗快照因进程采样过期失败。单独重跑全量后，调试和发布各 185 项通过。应用包及签名校验通过。独立复核覆盖本次 4 个变更文件，6 项专项通过。 |
| 2026-12-05 | `swift build --disable-sandbox`、`swift test --disable-sandbox` | PASS | 与 `origin/main` 对齐后的合并交付检查。包含机房告警规则及「出口与规则」交互的全量 189 项测试通过。 |

---

## 变更日志

- **2026-12-05**　按用户要求将数据中心机房 IP 调整为 `ip.network_type` 的告警条件，更新 AC-03 与界面提示。
- **2026-12-04（实施完成）**　AC-01 至 AC-09 均已验证。四档策略已接入主窗、状态栏、启动、解锁与终端；逐项验证和独立复审见上表。
- **2026-12-04（修订定稿）**：根据用户确认敲定全部决策——① 确认 `egress.ip_pin` 保留为 F2 固定阻断（共 7 固定阻断 + 5 F3 默认阻断 + 10 F4 默认告警）；② 确认旧版完全卸载重装、无需存量迁移，彻底移除 `AuditPreset`、`strictNICDNS`、`requireExactMultiTargetIP`、`udpBlockedByPolicy` 与旧 `"skip"` 兼容分支及 `policySchemaVersion` 迁移层，同步更新变更范围、AC-06 与验证计划。全部待确认项清零，可进入 `ak-dev`。
- **2026-12-04**：新建 SPEC（需求 ID `261204-db6`），确立无模式「阻断 / 告警」统一阻断机制、F1–F4 四档触发频率（7 固定阻断 + 5 F3 默认阻断 + 10 F4 默认告警）、3 个独立开关融合与移除方案、F4 按需执行与二次确认设计及完整验收/验证计划。

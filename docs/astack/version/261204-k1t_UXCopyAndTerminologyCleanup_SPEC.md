# 全应用界面文案去 AI 味、去黑话与去隐晦术语改造

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261204-k1t |
> | 文档状态 | 已完成 |
> | 发布版本 | 未定 |
> | 创建日期 | 2026-12-05 |
> | 最后更新 | 2026-12-05 |
> | 作者 | zerovoxxx |
> | 关联文档 | [文案与策略改版](261203-7hu_CopyStrategyAndUXPolish_SPEC.md)、[统一阻断与四档频率策略](261204-db6_UnifiedBlockingFrequencyPolicy_SPEC.md)、[出口与规则编辑交互](261204-k8o_EgressSettingsEditing_SPEC.md)、[术语表](../../../GLOSSARY.md) |
> | 一句话目标 | 全面清理 Mori 主窗口、状态栏弹出窗、提示弹窗、核心检测消息、命令行输出与安装包说明中的 AI 味、开发黑话和隐晦技术术语（含 `F1–F4` 代号），建立全应用统一用词表且保持底层逻辑与数据契约零破坏。 |

---

## 目标与非目标

### 目标（可验证结果）

1. **彻底清除用户可见层中的隐晦技术术语与内部代号**：
   - 主窗口「环境检测」展开卡片与 `mori-diagnostics --audit` 人类可读输出中**彻底移除 `F1`、`F2`、`F3`、`F4` 频率代号**；展开卡片按当前策略准确区分「自动检查频率」与「仅手动检测」，不再对告警项展示会误导用户的后台周期；
   - 彻底清理全仓残余的工程黑话、协议缩写与实现词：`已掩码`、`重检`、`外联`、`ASN`、`权威 DNS`、`权威侧`、`解析器归属`、`采样`、`负载均衡节点`、`新基准`、`许可指纹漂移`、`指纹不一致`、`离线 IP 表`、`映射表`、`字段`、`接口`、`画像`、`旁路`、`2000::/3`、`Fake-IP`、`STUN`、`HTTP 状态码`（如 `HTTP 401` / `HTTP 500`）、`PX1–PX12`、`主实例`、`写入权`、`身份变化`、`待核实`、`脚本`、`渲染指纹`、`白名单`、`黑名单`、`主窗`、`尚不能`、`极度纯净`、`全部健康`；
   - 同步清理随安装包分发的 [Install.txt](../../../packaging/Install.txt) 中过时的 `L1 实时守卫`、`环境门禁检测`、`硬门禁（Hard）`、`14 项可配置门禁`、`跳过`、`CLI 卫生`、`立即全检`、`脱敏诊断`。
2. **按 `ak-ux-copy` 规范重构全部界面文案与提示（去 AI 味、说人话、讲结果不讲原理）**：
   - 删除 5 个主页面标题下方的说明书式冗余副标题（D1 已确认采用方案 A）；
   - 统一全站按钮为 2–6 字强动词短语，去掉「立即 / 确认」等虚词开头，并消除同功能不同词（`已掩码` vs `已隐藏 IP`、`立即启用` vs `启用保护`、`立即检测` vs `重新检测`、`清除历史` vs `最近出口记录`）；
   - 全部 5 处确认弹窗对齐公式（标题 `动词 + 名词 + ？`、正文一句说清后果、主按钮复用标题动词）；
   - 精简空状态（去掉「暂无」与末尾句号）、Toast 反馈与状态词；所有报错按「现象 + 确定原因 + 下一步」重写，消除 `error.localizedDescription` 英文底层异常裸露与「禁止」式命令口吻；
   - 统一中文排版细节：阿拉伯数字 + 中英数字间空格（消除 `三个`、`两次`、`两位`）、数字范围统一 `–`（消除 `至` 与 `–` 混用）、延迟单位统一 `ms`（消除 `ms` 与 `毫秒` 混用）、全站统一全角括号 `（）`（消除 `需关注 (3)` 与 `需关注（3）` 混用）、单句提示与标签不加句号。
3. **建立可复用的全应用统一用词表，并消除两处字符串强耦合隐患**：
   - 将 `MoriMenuBarPopoverView.noticeBanner` 的红/灰样式判断从中文子串匹配改为 `MoriModel.noticeIsError: Bool` 结构化状态，避免改文案导致错误条失色；
   - 将 `MoriView` 演练卡片与 `MoriModel.simulate(_:)` 的中文字符串 `switch` 键重构为强类型 `MoriSimulationScenario` 枚举，确保界面文案与演练逻辑解耦；
   - 同步更新 [GLOSSARY.md](../../../GLOSSARY.md) 作为后续开发与代码评审的唯一用词参考。

### 非目标（明确不做）

- **不改变底层安全规则与调度行为**：7 固定阻断 + 5 默认阻断 + 10 默认告警的策略边界、2s / 10s / 60s / TTL 后台巡检逻辑、10 国受限地区名单、离线中国大陆 IP 表、超时不误杀原则均保持不变。
- **不破坏持久化文件与诊断 JSON 契约**：`state.json`、`events.json`、`exit-history.json`、`audit-secret.json` 与 `mori-diagnostics --audit --json` 的键名、枚举原始值（含 `CheckFrequencyTier` 的 `"F1"–"F4"`、`CheckID.rawValue`、`CheckTier`、`CheckStatus`）和退出码（`0/1/2`）严格不变。
- **不改动页面整体布局骨架与配色体系**：沿用现有双栏主窗口、`MoriTheme` 浅/深色调色板和 364pt 状态栏弹出窗五层结构（仅在诊断预览弹窗移除与右下角「完成」重复的右上角「关闭」按钮，以及移除页头副标题后保持单行标题垂直居中）。
- **默认不改仓库说明文档**：`README.md` 与 `README.en.md` 面向开发者与 GitHub 访客，默认不在本次改动范围（见决策 D3，可按需一并同步）。
- **不引入新第三方依赖或外部测试框架**。

### 关键假设与工作类型判定

- **工作类型判定**：依据 `ak-spec` 判定为**新功能（全应用界面文案与术语规范化改造）**。本次变更跨 `MoriCore`、`MoriApp`、`MoriDiagnostics`、`packaging` 与全部呈现层测试，改变所有用户可见文案、报错指引与少量视图状态建模，且包含需用户拍板的文案口径决策。
- **假设 A1（称呼与语气）**：全应用统一使用「你」（不使用「您」），不使用感叹号、语气词或客服套话，仅在系统出错影响使用时简要致歉或直接给下一步操作。
- **假设 A2（行业通用专名保留）**：面向 Claude 代理保护场景的用户，对 `Claude Desktop`、`Claude Code`、`IP`、`IPv4`、`IPv6`、`DNS`、`UDP`、`HTTPS`、`VPN`、`Tor`、`Proxy`（中文显示为 `代理`）、`Wi-Fi`、`Net.Coffee`、`Cloudflare` 有基本认知，保留行业通行叫法而不生造怪词（如用「3D / 画布渲染」或「图形渲染」替代生硬的「立体图形 / 平面图形」）。
- **假设 A3（历史事件展示兼容）**：已写入用户磁盘 `events.json` 或 `state.json` 的旧版文案通过 `MoriTextMasker.legacyProtectionPhrases` 在展示层增量映射为新术语，不迁移、不覆写既有历史日志文件。
- **假设 A4（发布混淆兼容）**：`scripts/prepare-release.py` 仅混淆包含敏感词正则的单行字符串字面量；本次所有新增/修改文案保持单行字面量格式，避免绕过发布混淆校验。

---

## 外部参照与设计取舍

### 外部参照分析

- **macOS 原生设计语言（Apple HIG Alerts / Settings）与大厂中文设计系统（Semi / Ant / Arco Design）**：
  - **可借鉴点**：界面靠结构和控件自解释，删除标题下方的「本页面用于…」说明段；确认弹窗用「动词 + 名词 + ？」配具体动词主按钮而非「确认执行…」；错误提示给用户做得到的下一步，不裸露系统底层英文异常与 HTTP 状态码；用「允许名单 / 风险名单」替代「白名单 / 黑名单」。
  - **不采用点**：不把报错细节全部收进二级折叠抽屉，保留 Mori 展开检测卡片内直达证据列表的高效排查体验。
- **本仓既有规格与术语表（[GLOSSARY.md](../../../GLOSSARY.md)、`261203-7hu`、`261204-db6`、`261204-k8o`）**：
  - **可借鉴点**：延续 `261204-db6` 确立的「阻断 / 告警」单一策略心智（不再区分「急停项」与「仅拦启动阻断项」），延续 `261204-k8o` 的地区选择器与固定页头草稿保存交互。
  - **不采用点**：清理 `261204-db6` 落盘时顺带带入界面的 `F1–F4`、`重检 / 外联`、`ASN`、`权威 DNS 采样`、`负载均衡节点`、`新基准` 等工程开发态词条。

### 关键设计取舍与决策记录

> 以下 3 项存在真实产品口径取舍，已由用户在派发实施时授权沿用推荐方案 A 执行。

| 编号 | 决策项 | 方案与推荐 | 结论 | 确认方式 |
|---|---|---|---|---|
| **D1** | 主窗口 5 个页头副标题（`MoriPage.subtitle`）去留 | **方案 A（推荐）**：直接删除 5 条说明书式副标题（「查看当前保护状态并安全启动 Claude」等），页头仅保留单行页面标题；<br>**方案 B**：保留极短事实副标题（10 字内，仅提示不可从结构直接看出的信息）。 | 方案 A | 用户授权 |
| **D2** | 核心产品词「急停」「观察模式」在界面中的使用边界 | **方案 A（推荐）**：保留「急停」「阻断 / 告警」「观察模式」作为核心名词与标题（与 `GLOSSARY.md` 一致），但在说明正文、弹窗和错误提示中一律改写为直白动作结果（如「停止 Claude 并锁定」「仅监测，不自动停止 Claude」），消除「自动急停已开启」「触发急停锁定」等叠词；<br>**方案 B**：界面全面弃用「急停」「观察模式」，改称「自动停止」「仅监测」（需同步大幅重写 `GLOSSARY.md` 及测试页概念）。 | 方案 A | 用户授权 |
| **D3** | 既有已确认按钮 `保存并重新检测` 与外围文档范围 | ① 设置页顶部按钮（刚在 `261204-k8o` 确认）：**方案 A（推荐）**保留 `保存并重新检测` 尊重既有决定 / **方案 B** 精简为 4–5 字 `保存设置` 或 `保存并检测` 对齐按钮字数规范；<br>② 外围文档：**方案 A（推荐）**同步改造随 DMG 分发的 `packaging/Install.txt` 与 `GLOSSARY.md`，暂不动 `README.md` / `README.en.md` / **方案 B** 将 `README.md` 与 `README.en.md` 一并纳入本次改造。 | ① 方案 A；② 方案 A | 用户授权 |

---

## 变更范围

> **范围挑战说明（超过 8 个文件变更）**：全应用文案分散在 `MoriCore`（检测项元数据、评估结论、探针与校验错误）、`MoriApp`（5 个主页面、状态栏、弹出窗、诊断窗与状态模型）、`MoriDiagnostics`（命令行文本报告）及 `packaging/Install.txt`（DMG 安装说明）。为保持最小改动集：不新建多余抽象层，全部在既有文件内就地替换文案，仅在 `MoriModel.swift` 补齐 `MoriSimulationScenario` 枚举与 `noticeIsError` 两个轻量结构化属性以解除字符串耦合。

### 1. 修改文件清单

| 模块 | 文件路径 | 变更职责与用户可见位置 |
|---|---|---|
| `MoriCore` | [AuditModels.swift](../../../Sources/MoriCore/AuditModels.swift) | 重写 6 大分组标题、22 项检测标题、`cadenceLabel`、`blockingCondition`、`explanation`、`blockingToggleNotice`（去除 `ASN`、`权威 DNS`、`采样`、`负载均衡节点`、`新基准`、`许可指纹漂移`、`离线 IP 表`、`中文数字` 等）；更新 `IPIntelligenceProviderKind.label`、`AuditReport.riskFlags`（`Proxy` → `代理`）、`AuditReport.networkTypeLabel` 及 `AuditPolicyConfig.validationError`；保持 `CheckFrequencyTier` / `CheckID` 原始值不变 |
| `MoriCore` | [AuditEvaluator.swift](../../../Sources/MoriCore/AuditEvaluator.swift) | 重写 22 项评估输出的 `summary` / `detail`：清除 `离线 IP 表`、`字段`、`画像`、`2000::/3`、`Fake-IP`、`白名单`、`黑名单`、`STUN`、`响应源`、`映射表`、`极度纯净`、`HTTP 401/200` 等实现词与黑话；统一 `Claude Desktop`、`网卡`、`数据中心`、`ms` 与 `待检测` 用词；保留 `metadata` 中程序比较键（`"是"` / `"否"`）不变 |
| `MoriCore` | [Policy.swift](../../../Sources/MoriCore/Policy.swift)、[NetworkInspection.swift](../../../Sources/MoriCore/NetworkInspection.swift)、[EgressConsistency.swift](../../../Sources/MoriCore/EgressConsistency.swift)、[IPIntelligence.swift](../../../Sources/MoriCore/IPIntelligence.swift)、[DNSLeakProbe.swift](../../../Sources/MoriCore/DNSLeakProbe.swift)、[STUNProbe.swift](../../../Sources/MoriCore/STUNProbe.swift)、[HostEnvironmentInspector.swift](../../../Sources/MoriCore/HostEnvironmentInspector.swift)、[Inspection.swift](../../../Sources/MoriCore/Inspection.swift)、[AuditSecretStore.swift](../../../Sources/MoriCore/AuditSecretStore.swift)、[ExitHistoryStore.swift](../../../Sources/MoriCore/ExitHistoryStore.swift)、[PrivateFile.swift](../../../Sources/MoriCore/PrivateFile.swift)、[RestrictedRegions.swift](../../../Sources/MoriCore/RestrictedRegions.swift) | 清理所有面向用户的状态摘要、探针失败与校验报错：移除 `Fake-IP`、`接口`、`HTTP 状态码`、`旁路`、`物理网卡`、`PX\(dbType)`、`数据库`、`error.localizedDescription` 裸露及 `IPIntelligence.swift` 中多处多余空格错拼；补齐「现象 + 下一步」指引 |
| `MoriApp` | [MoriView.swift](../../../Sources/MoriApp/MoriView.swift) | 同步页头（依 D1 去副标题、按钮统一为 `重新检测`）、Hero 卡、双栏账本卡（`已掩码` → `已隐藏 IP`、`暂时无法确认` → `未获取`）、全部确认弹窗（标题动词+问句+主按钮对齐）、设置页表单标签/占位符/帮助语（`目标地区`、`IP 信誉服务`、`锁定为指定出口 IP`、`填入当前 IP` 等）、保护测试页（接入 `MoriSimulationScenario`）与事件记录空状态 |
| `MoriApp` | [EnvironmentGateView.swift](../../../Sources/MoriApp/EnvironmentGateView.swift) | 展开卡片彻底移除 `item.id.frequencyTier.rawValue`（`F1–F4`），按当前策略分别展示「自动检查」与「仅手动检测」频率和触发条件；行内微标 `外联` / `重检` 改为 `需联网` / `较耗时`；顶部三路出口统一 `待检测`（消除 `待检测`/`等待检测` 混用）；证据字段去 `黑名单记录数` → `风险名单命中数`；底部历史卡统一为 `最近出口记录` / `清空记录` / `还没有出口记录` |
| `MoriApp` | [MoriModel.swift](../../../Sources/MoriApp/MoriModel.swift) | 新增 `MoriSimulationScenario` 强类型枚举与 `@Published private(set) var noticeIsError: Bool`；更新 `MoriPage`、全部 `notice` / `events` / `savingError` / 模拟演练文案，移除 `写入权`、`主实例`、`指纹不一致`、`尚不能`、`身份变化`、`待核实`、`实例已释放` 与英文 `error.localizedDescription` 裸露 |
| `MoriApp` | [MoriGatePulseMatrix.swift](../../../Sources/MoriApp/MoriGatePulseMatrix.swift)、[MoriTheme.swift](../../../Sources/MoriApp/MoriTheme.swift)、[MoriRegionPicker.swift](../../../Sources/MoriApp/MoriRegionPicker.swift) | 统一 `固定阻断项` 图注与 tooltip；同步确认切阻断弹窗文案；在 `MoriTextMasker.legacyProtectionPhrases` 增量追加上一版术语映射以兼容历史磁盘记录 |
| `MoriApp` | [MoriMenuBarPopoverView.swift](../../../Sources/MoriApp/MoriMenuBarPopoverView.swift)、[MoriStatusBarLabel.swift](../../../Sources/MoriApp/MoriStatusBarLabel.swift)、[MoriDiagnosticsPreviewSheet.swift](../../../Sources/MoriApp/MoriDiagnosticsPreviewSheet.swift)、[Entry.swift](../../../Sources/MoriApp/Entry.swift)、[CLIEntry.swift](../../../Sources/MoriApp/CLIEntry.swift)、[BrowserRenderProbe.swift](../../../Sources/MoriApp/BrowserRenderProbe.swift) | 弹出窗改用 `model.noticeIsError` 渲染错误条，清理 `全部健康`、`路径待确认`、`命中受限区`、`禁止启动`、`立即启用`、`在主窗查看`、`退出并停止保护`、`需关注 (N)` 半角括号；诊断预览窗移除重复「关闭」按钮、精简副标题与 Toast 并去除英文系统异常裸露；同步 `Entry.swift` 确认弹窗、`CLIEntry.swift` 终端拦截提示及 `BrowserRenderProbe.swift` 检测失败提示 |
| `MoriDiagnostics` | [main.swift](../../../Sources/MoriDiagnostics/main.swift) | `--audit` 人类可读输出移除 `[F1/F2/F3/F4 · ...]` 频率代号，改为纯中文策略标注；同步 `--help` 及一般状态输出用词，保持 `--json` Schema 与退出码不变 |
| `packaging` & `docs` | [packaging/Install.txt](../../../packaging/Install.txt)、[GLOSSARY.md](../../../GLOSSARY.md) | 全面重写 DMG 内附的中英文安装说明（清除过时 `L1/L2`、`硬门禁`、`跳过`、`CLI 卫生`、`立即全检` 等）；将本次确立的统一用词表沉淀至 `GLOSSARY.md` |
| `Tests` | [EnvironmentGatePresentationTests.swift](../../../Tests/MoriAppTests/EnvironmentGatePresentationTests.swift)、[MenuBarPopoverPresentationTests.swift](../../../Tests/MoriAppTests/MenuBarPopoverPresentationTests.swift)、[ProtectionGateTests.swift](../../../Tests/MoriAppTests/ProtectionGateTests.swift)、[MoriCoreTests.swift](../../../Tests/MoriCoreTests/MoriCoreTests.swift)、[UnifiedGateRuleTests.swift](../../../Tests/MoriCoreTests/UnifiedGateRuleTests.swift) | 更新所有受文案变更影响的 OCR / 文本断言；新增负向断言确保 `F1`、`F2`、`F3`、`F4`、`已掩码`、`重检`、`外联`、`ASN`、`STUN`、`权威侧`、`Fake-IP`、`离线 IP 表`、`白名单`、`黑名单`、`尚不能`、`全部健康`、`在主窗查看` 等零出现；新增 `noticeIsError` 与 `MoriSimulationScenario` 单测 |

### 2. 新增 / 删除文件

- **新增文件**：无。
- **删除文件**：无。

### 3. 存量兼容与回滚方案

- **磁盘数据零迁移**：不改动 `state.json`、`events.json`、`exit-history.json`、`audit-secret.json` 的任何 JSON 键名或值格式；历史 `events.json` 与已锁定的 `lockedReason` 通过 `MoriTextMasker.legacyProtectionPhrases` 在展示层平滑转换。
- **回滚方案**：本次仅变更展示文案、两处轻量视图状态模型与测试，单次 `git revert` 即可完整回退，无数据副作用。

---

## 实现说明

### 1. 统一用词表

#### 1.1 术语对照（淘汰词 → 标准词）

| 不用 | 用 | 说明 |
|---|---|---|
| `F1` / `F2` / `F3` / `F4` | 具体中文频率（如 `每 2 秒`、`每 10 秒`、`每 60 秒`、`每 10 分钟`、`仅手动检测`） | 内部频率分级代号，仅保留在 JSON 诊断字段，绝不上界面与 CLI 文本 |
| `已掩码` | `已隐藏 IP`（或动作 `显示 IP` / `隐藏 IP`） | 消除黑话与保护概览/环境检测按钮同物异名 |
| `外联` / `重检`（行内微标） | `需联网` / `较耗时` | 讲清对用户的影响，避免把「重型检查」误读为「重新检查」 |
| `物理网卡` / `活跃物理网卡` | `网卡` / `活跃网卡` | 桌面端用户无需区分“物理”与“虚拟”后缀，与表格列头一致 |
| `IP 信誉数据源` / `信誉源` / `主信誉服务` | `IP 信誉服务`（或简称 `信誉服务`） | 全站统一为「IP 信誉服务」 |
| `数据中心机房` / `机房` | `数据中心` | 与 `住宅宽带` 对仗工整，全站统一 |
| `Claude 客户端` | `Claude Desktop` | 全站统一使用官方产品名 |
| `代理通道` / `网络路径` / `代理路径` | `代理或隧道` / `网络连接` | 说用户日常词汇，避免工程抽象词 |
| `两路出口` / `任一路` | `Cloudflare 与 Claude 出口` / `出口` | 明说实际站点，不让用户猜“两路”指哪两路 |
| `权威 DNS` / `权威侧` / `解析器归属` | `实际解析域名的 DNS 服务器` / `DNS 服务器所在地区` | 去除协议层黑话 |
| `STUN` / `响应源` | `UDP 测试` / `测试服务器` | 与检测标题 `UDP 防泄露`、按钮 `手动测试 UDP` 统一 |
| `ASN` / `网络画像` | `网络运营商` / `网络类型` | 消除路由缩写与 AI 互联网黑话 |
| `Fake-IP` | `代理虚拟地址`（网卡 DNS 处用 `本机代理 DNS`） | 不绑定特定代理软件黑话 |
| `离线 IP 表` / `离线中国大陆 IP 表` | 删去实现机制，直接说 `受限地区`（或 `中国大陆 IP`） | 讲结果不讲内部数据表实现 |
| `许可指纹漂移` / `指纹不一致` | `保护规则已变更` | 不暴露内部 SHA-256 指纹机制 |
| `字段` / `接口` / `映射表` / `脚本` / `实例` / `写入权` / `旁路` | 换为人话结果（如 `信息`、`服务`、`暂不支持`、`检测异常`、`已打开的窗口`、`无法保存`、`IPv6 检查`） | 彻底清理开发实现词 |
| `黑名单` / `白名单` | `风险名单` / `允许名单`（或 `允许的 DNS 列表`） | 遵循包容性语言规范 |
| `核心阻断项` | `固定阻断项` | 消除「核心阻断项」与「固定阻断项」混用 |
| `出口历史` / `本地出口历史记录` / `清除历史` | `出口记录` / `最近出口记录` / `清空记录` | 标题、按钮、空状态统一为「出口记录」 |
| `全部健康` | `一切正常`（或 `全部通过`） | 消除服务器 health check 翻译腔 |
| `主窗` / `在主窗查看` | `主窗口` / `查看详情` | 避免工程简称 |
| `尚不能解除锁定` / `禁止启动` | `暂无法解锁` / `不能启动` | 去掉文言腔和命令式口吻 |
| `极度纯净` | `极佳` 或 `纯净`（与 `良好` / `一般` / `高风险` 搭配） | 去掉夸张修饰词 |
| `Proxy`（风险标签）/ `代理/Proxy` / `爬虫/Crawler` | `代理` / `爬虫` | 有通行中文词的不中英并列 |
| `IP 质量与风控` / `系统与环境指纹` / `应用与终端环境` | `IP 质量与风险` / `时区、语言与设备` / `应用与保护状态` | 去掉「风控」「指纹」等反爬/金融后台黑话 |
| `立体图形` / `平面图形` | `3D 渲染` / `画布渲染`（或统称 `图形渲染`） | 避免生硬直译造词 |
| `本机规则阻断`（演练名） | `网卡 DNS 异常` | 直接说出实际模拟的场景 |

#### 1.2 动作词表（全站同一动作只用一个词）

| 动作 | 统一用词 | 禁止混用 |
|---|---|---|
| 刷新全部/当前环境检查 | `重新检测`（进行中 `检测中…`，取消 `取消检测`） | `立即检测`、`立即全检`、`立即检查` |
| 开启/暂停保护 | `启用保护` / `暂停保护` | `立即启用`、`开启保护` |
| 锁定后重新验证并解锁 | `检查并解锁` | `重新检查并解锁`、`手动恢复`（作为按钮名） |
| 切换隐藏公网 IP | `隐藏 IP` / `已隐藏 IP`（纯图标 tooltip 用 `隐藏 IP` / `显示 IP`） | `已掩码` |
| 清空出口记录 | `清空记录` | `清除历史` |
| 填入当前出口 IP | `填入当前 IP` | `使用当前出口 (1.2.3.4)` |
| 从弹出窗跳到主窗口详情 | `查看详情` | `在主窗查看` |
| 退出应用 | `退出 Mori`（弹窗主按钮 `退出`） | `退出并停止保护`（作为菜单栏底栏长按钮） |

#### 1.3 状态词表（统一一组形态，不并排混用）

| 语义 | 徽标 / 图例（2–4 字） | 句子 / 摘要态 | 淘汰词 |
|---|---|---|---|
| 尚未检测 | `待检测` / `未知` | `待检测`（全站统一，不与 `等待检测` 混用） | `等待检测`、`尚未查询`、`尚未检查` |
| 正在检测 | `检测中` | `正在检测…` | — |
| 检测通过 | `通过` | `正常` / `一致` / `符合目标地区` | `全部健康` |
| 非阻断提醒 | `告警` | `提醒`（胶囊用 `N 项提醒`） | — |
| 检测失败 | `失败` | 具体失败现象 + 下一步 | — |
| 无法确认 | `未知` | `暂时无法确认`（大字位用 `未获取`） | — |
| 硬件停用（网卡子行） | `已停用` | `此网卡已停用` | — |

#### 1.4 保留不改的行业词与品牌专名

`Mori`、`Claude`、`Claude Desktop`、`Claude Code`、`Cloudflare`、`Net.Coffee`、`IP`、`IPv4`、`IPv6`、`DNS`、`UDP`、`HTTPS`、`HTTP`、`SOCKS`、`VPN`、`Tor`、`Wi-Fi`、`macOS`、`ms`、`SG` / `US` / `JP` 等两位国家/地区代码。

---

### 2. 全量改写对照表（按页面与模块分组）

#### 组 1：主窗口框架、导航、底栏与确认弹窗

| 位置 | 类型 | 原文 | 改后 | 改了什么 |
|---|---|---|---|---|
| `MoriModel.swift:34-39` | 页面副标题 | `查看当前保护状态并安全启动 Claude` 等 5 条 `MoriPage.subtitle` | （按 D1 推荐删除，页头只展示 `MoriPage.title`） | 删说明书式废话（重复标题与页面内容） |
| `MoriView.swift:220-224` & `Entry.swift:85-88` | 确认弹窗 | 标题：`启用保护与自动急停？`<br>正文：`确认阻断项异常时，Mori 会关闭受保护的 Claude 并锁定。网络超时会暂缓启动和解锁，已打开的 Claude 可以继续运行。`<br>按钮：`启用保护` · `取消` | 标题：`启用保护？`<br>正文：`阻断项异常时，Mori 会停止 Claude 并锁定；网络超时不会关闭已运行的窗口。`<br>按钮：`启用保护` · `取消` | 标题与按钮动词对齐；正文压至 1 句说清后果 |
| `MoriView.swift:226-230` & `Entry.swift:78-81` | 确认弹窗 | 标题：`暂停保护？`<br>正文：`Mori 将继续监测网络，已打开的 Claude 可以继续运行。已有锁定会保留。`<br>按钮：`暂停保护` · `取消` | 标题：`暂停保护？`<br>正文：`暂停后仅监测网络，出现异常不再自动停止 Claude。已有锁定仍会保留。`<br>按钮：`暂停保护` · `取消` | 正面说明暂停的真实后果 |
| `MoriView.swift:232-236` | 确认弹窗 | 标题：`真实测试会关闭 Claude`<br>正文：`请先保存工作。测试会关闭受保护的 Claude 并锁定，检查通过后可手动解锁。`<br>按钮：`确认急停并锁定` · `取消` | 标题：`执行真实急停测试？`<br>正文：`测试会立即关闭运行中的 Claude 并锁定，请先保存工作。`<br>按钮：`执行测试` · `取消` | 标题改为动词+名词+？；主按钮去「确认」虚词并与标题动词一致 |
| `Entry.swift:98-101` | 确认弹窗 | 标题：`退出并停止保护？`<br>正文：`已打开的 Claude 可以继续运行。下次打开 Mori 后，已有锁定仍需手动解除。`<br>按钮：`退出并停止保护` · `取消` | 标题：`退出 Mori？`<br>正文：`退出后将停止监控与保护，已打开的 Claude 不受影响。已有锁定下次打开仍需手动解锁。`<br>按钮：`退出` · `取消` | 精简标题与按钮（2 字动词），正面说明退出后果 |
| `MoriView.swift:379,429` | 按钮 | `立即检测` | `重新检测` | 去「立即」虚词，全站统一动作词 |
| `MoriModel.swift:484-485` | 状态说明 | `已触发保护锁定` / `后台持续监测中` / `仅监测，不自动急停` | `保护已锁定` / `正在后台监测` / `仅监测，不停止 Claude` | 去叠词，直白说清状态 |
| `MoriModel.swift:466-473` | 底栏状态 | `正在检测环境…` / `上次检测 HH:mm:ss · 建议重新检测` / `基础检查 HH:mm:ss` | `正在检测…` / `上次检测 HH:mm:ss · 建议重新检测` / `快速检查 HH:mm:ss` | 更简洁自然 |

#### 组 2：保护概览页与 22 格检测总览矩阵

| 位置 | 类型 | 原文 | 改后 | 改了什么 |
|---|---|---|---|---|
| `MoriView.swift:493` | 提示正文 | `当前仅监测网络与出口。启用保护后，阻断项异常将立即停止 Claude 并锁定。` | `当前仅监测网络，不会停止 Claude。启用保护后，阻断项异常将自动停止 Claude 并锁定。` | 先说当前状态，再说启用后结果 |
| `MoriView.swift:496` | 报错提示 | `阻断策略未通过（运行中的 Claude 可继续使用）：\(l2Reason)` | `阻断项未通过，暂不能新启动 Claude：\(l2Reason)` | 去长括号嵌套，直接讲结果 |
| `MoriView.swift:501` | 状态说明 | `所有阻断策略已通过，可安全启动 Claude Desktop 与 Claude Code。` | `阻断项已全部通过，可以启动 Claude。` | 去过度承诺词「安全」与重复列举 |
| `MoriView.swift:503` | 状态说明 | `正在监测网络。启动 Claude 前会检查全部阻断策略。` | `网络监测中，启动 Claude 前会自动复核阻断项。` | 精简为一句 |
| `MoriView.swift:510-514` | 状态提示 | `解锁前禁止启动` / `请先启用保护` / `等待阻断项通过` / `正在检测环境…` / `等待网络与进程确认` | `解锁前不能启动` / `启用保护后可启动` / `等待阻断项通过` / `正在检测…` / `等待检测完成` | 去命令式「禁止」；精简状态词 |
| `MoriView.swift:523` | 数值空态 | `暂时无法确认` | `未获取` | 大字位过长，改为 3 字清晰状态 |
| `MoriView.swift:525` | 副标签 | `等待出口检测` | `待检测` | 统一状态词 |
| `MoriView.swift:565` | 胶囊标签 | `自动急停已开启` / `未开启急停` | `保护已开启` / `保护未开启` | 统一产品词，去叠词「自动急停」 |
| `MoriView.swift:627` | 按钮 | `重新检查并解锁` | `检查并解锁` | 缩至 5 字，符合按钮字数规范 |
| `MoriView.swift:678` | 按钮 | `已掩码` / `隐藏 IP` | `已隐藏 IP` / `隐藏 IP` | 去黑话「掩码」，与环境检测页头统一 |
| `MoriView.swift:697` | 表单键 | `代理通道` | `网络连接` | 去工程抽象词「通道」 |
| `MoriView.swift:736` | 状态文 | `当前检测到 N 个运行中的 Claude 进程` / `正在检查 Claude 进程…` | `N 个 Claude 进程运行中` / `正在检测进程…` | 去掉「当前检测到」翻译腔，关键词前置 |
| `MoriGatePulseMatrix.swift:63` | 图注 | `白点为核心阻断项（不可改为告警） · 点击色块定位详情` | `白点为固定阻断项（不可改为告警） · 点击色块查看详情` | 统一「固定阻断项」，「定位详情」改为「查看详情」 |
| `MoriTheme.swift:527` | tooltip | `核心阻断项，策略不可修改` | `固定阻断项，不能改为告警` | 统一用词，直接说结果 |

#### 组 3：环境检测页、分组标题与 22 项检查文案

| 位置 | 类型 | 原文 | 改后 | 改了什么 |
|---|---|---|---|---|
| `EnvironmentGateView.swift:116,153` | 副标签 | `等待检测`（与同行 `待检测` 并排混用） | `待检测` | 统一状态词，消除同卡混用 |
| `EnvironmentGateView.swift:146` | 副标签 | `参考出口` | `本地参考` | 避免与左侧「国内出口」重复「出口」 |
| `EnvironmentGateView.swift:361` | 行内微标 | `重检` / `外联` | `较耗时` / `需联网` | 去内部黑话与歧义（「重检」易误读为重新检查） |
| `EnvironmentGateView.swift:421` | 展开元信息 | `复检频率 · \(item.id.frequencyTier.rawValue) · \(item.id.cadenceLabel)` | 阻断项：`自动检查：\(item.id.cadenceLabel)`<br>告警项：`检查方式：仅手动检测` | **彻底移除 `F1–F4` 代号**，且准确区分告警项不跑后台巡检 |
| `EnvironmentGateView.swift:424` | 展开元信息 | `阻断条件 · \(item.id.blockingCondition)` / `告警 · 手动检测时提示。设为阻断后：\(item.id.blockingCondition)` | 阻断项：`触发阻断：\(item.id.blockingCondition)`<br>告警项：`当前仅提醒；设为阻断后（\(item.id.cadenceLabel)）：\(item.id.blockingCondition)` | 去掉句号中点混用，同时告知设为阻断后的检查频率与条件 |
| `EnvironmentGateView.swift:517` | 证据字段名 | `黑名单记录数` | `风险名单命中数` | 淘汰「黑名单」 |
| `EnvironmentGateView.swift:649,657` | 按钮 / 空状态 | `清除历史` / `暂无本地出口历史记录。` | `清空记录` / `还没有出口记录` | 统一「出口记录」，去「暂无」与单句句号 |
| `AuditModels.swift:27-33` | 分组标题 | `IP 质量与风控`、`系统与环境指纹`、`应用与终端环境`、`代理客户端专属检测（预留）` | `IP 质量与风险`、`时区、语言与设备`、`应用与保护状态`、`代理客户端检测` | 去「风控」「指纹」等后台黑话 |
| `AuditModels.swift:202-211` | 检查频率 | `状态与许可变更时即时检查` / `每 10 秒核对两路出口` / `每 60 秒，以及路径变化或系统唤醒时` / `每 60 秒，以及终端启动时` / `换 IP 或路径变化时，以及每 N 分钟复检` / `每次出口采样检查 IP 变化` / `随每 10 秒的双路出口采样复检` | `状态变化时立即检查` / `每 10 秒检查` / `每 60 秒，切换网络或唤醒时复检` / `每 60 秒，启动 Claude Code 前复检` / `每 N 分钟，切换网络或换 IP 时复检` / `每 10 秒随出口检查核对` / `每 10 秒随出口检查核对` | 去「采样」「两路」「路径」「许可变更」工程词 |
| `AuditModels.swift:215-224` | 切阻断弹窗正文 | 9 条 `blockingToggleNotice`（含 `负载均衡节点`、`新基准`、`三个`、`两次`、`补查 ASN`、`权威 DNS 采样并查询解析器归属`、`1.5 至 3 秒`、`占用 CPU`、`启动网页渲染进程`、`1 至 8 秒`） | · `egress.consistency`：`动态或共享线路可能同时有多个出口 IP。测到不一致时会停止 Claude 并锁定。`<br>· `egress.ip_churn`：`出口 IP 变化时会立即停止 Claude 并锁定。手动解锁后将以当前 IP 为准。`<br>· `egress.ecosystem`：`需要连接 3 个服务站点和状态页，最长约 6 秒。运行中连续 2 次不可达时会停止 Claude 并锁定。`<br>· `ip.trust_score` / `ip.risk_flags`：`启动和换 IP 时需要等待信誉服务响应，最长约 10 秒。`<br>· `ip.network_type`：`启动时需要查询网络类型，可能耗时几秒。识别为数据中心时仅提醒，不阻断。`<br>· `leak.dns`：`需要测试实际处理域名请求的 DNS 服务器所在地区，约需 1.5–3 秒。`<br>· `leak.webrtc_udp`：`需要测试 UDP 出口；如果代理禁用了 UDP，可能等待约 4 秒。`<br>· `fp.host_device`：`读取本机硬件和字体耗时稍长；检测到虚拟机或常见中文字体时会停止 Claude 并锁定。`<br>· `fp.browser_render`：`需要启动内置浏览器环境进行测试，约需 1–8 秒。` | 去 `ASN`、`权威 DNS`、`采样`、`解析器归属`、`负载均衡节点`、`新基准`、`CPU`、`网页渲染进程`；统一阿拉伯数字与 `–` 范围号 |
| `AuditModels.swift:236-261` | 22 项标题 | `指定出口 IP 匹配`、`多站点出口 IP 一致性`、`本机网卡 DNS 检查`、`浏览器渲染环境`、`保护状态与启动许可`、`Claude Code 安装与环境变量`（其余 16 项保持清晰原名或微调） | `指定出口 IP`、`多站点 IP 一致性`、`网卡 DNS`、`浏览器环境`、`保护状态`、`Claude Code 环境` | 精简过长标题，去除「渲染」「启动许可」「环境变量」等工程词 |
| `AuditModels.swift:263-288` | 阻断条件 | 22 条 `blockingCondition`（含 `许可指纹漂移`、`任一路`、`离线中国大陆 IP 表`、`连续两次`、`黑名单`、`数据中心机房`、`权威侧发现受限地区的 DNS 解析器`、`客户端首选`、`软件渲染`、`平台矛盾`、`认证、代理覆盖变量`） | 全部改写为直白「异常现象 + 停止 Claude 并锁定 / 暂缓启动」（如 `gate.state_permit`：`状态文件写入失败或保护规则发生变化时停止 Claude 并锁定；状态待修复或已锁定时拦截启动`；`egress.restricted`：`出口位于受限地区（含中国大陆）时停止 Claude 并锁定`；`leak.dns`：`域名请求经由受限地区的 DNS 服务器处理时停止 Claude 并锁定`；`fp.browser_render`：`浏览器图形渲染异常或系统信息不一致时停止 Claude 并锁定`；`gate.cli_env`：`检测到多份 Claude Code 安装，或终端环境变量覆盖了默认登录与代理时停止 Claude 并锁定`） | 彻底去除 `许可指纹漂移`、`离线 IP 表`、`权威侧`、`解析器`、`黑名单`、`软件渲染`、`平台矛盾`、`中文数字` |
| `AuditModels.swift:290-337` | 展开说明 | 22 条 `explanation` | 全部压缩为 1 句 15–28 字大白话（讲用户关心什么风险，不讲系统怎么做；如 `net.transport`：`确认访问 Claude 时走了代理或隧道，避免直连。`；`fp.host_device`：`检查本机是否存在虚拟机特征或常见中文字体。`；`gate.state_permit`：`确认保护状态可正常保存，且当前规则有效。`） | 去说明书腔，缩短阅读耗时 |
| `AuditModels.swift:670-676` | 风险标签 | `Proxy` | `代理` | 消除中英混杂 |

#### 组 4：出口与规则设置页、地区选择器与表单校验

| 位置 | 类型 | 原文 | 改后 | 改了什么 |
|---|---|---|---|---|
| `MoriView.swift:846` | 表单标签 | `目标国家 / 地区代码` | `目标地区` | 已有可视化地区选择器，标签改为简短名词 |
| `MoriView.swift:855` | 帮助文本 | `受限地区包括 CN、HK…保护开启时，检测到受限出口就会急停并锁定。` | `以下受限地区不支持选择：CN、HK…检测到受限出口会立即停止 Claude 并锁定。` | 讲清与上方选择器的直接关系 |
| `MoriView.swift:861` | 分组标题 | `IP 信誉数据源` | `IP 信誉服务` | 全站术语统一 |
| `AuditModels.swift:441-448` | 选项按钮 | `自定义 IP 信誉服务` / `本地 IP 信誉库` / `关闭信誉源` | `自定义服务` / `本地信誉库` / `关闭` | 在「IP 信誉服务」组内不重复前缀词 |
| `MoriView.swift:917-918` | 占位符 | `留空使用已保存的密钥` / `填写该服务的密钥（可选）` | `已保存，留空不修改` / `可选` | 遵循占位符不写填写指令原则 |
| `MoriView.swift:963` | 表单项 | `风险阈值 50 分（达到阈值记为失败）` | `风险阈值：50 分（达到即判失败）` | 精简括号说明 |
| `MoriView.swift:986` | 占位符 | `输入完整文件路径` | `例如 ~/Downloads/IP2PROXY.BIN` | 给真实格式示例 |
| `MoriView.swift:993` | 提示横幅 | `关闭后依赖信誉服务的评分和风险检查将显示为「未知」。` | `关闭后，IP 评分与风险检查将显示为「未知」` | 精简，单句去句号 |
| `MoriView.swift:1005-1006` | 开关项 | `允许补查网络类型`<br>`主信誉服务无法区分住宅宽带与数据中心时，使用其他服务查询。` | `自动补查网络类型`<br>`主服务无法判断时，通过其他公开服务补充查询` | 精简自然，单句去句号 |
| `MoriView.swift:1016-1017` | 开关项 | `启用严格出口 IP 匹配`<br>`启用后，发现实际出口与指定 IP 不同时会急停并锁定。` | `锁定为指定出口 IP`<br>`出口与下方地址不同时，立即停止 Claude 并锁定` | 开关名直接说明开启后发生什么 |
| `MoriView.swift:1044` | 按钮 | `使用当前出口 (1.2.3.4)` / `使用当前出口` | `填入当前 IP` | 5 字动词+名词，避免按钮塞入长 IP 和半角括号 |
| `MoriView.swift:1095` | 帮助文本 | `保存后将按新规则重新检测。已有锁定需要手动解除。` | `保存后自动重新检测；已有锁定仍需手动解锁` | 精简为一句 |
| `MoriView.swift:1103` | 帮助文本 | `保护锁定时始终显示红色的「已锁定」。` | `保护锁定时始终在菜单栏显示红色「已锁定」` | 更直白，单句去句号 |
| `Policy.swift:63-84` | 校验报错 | `地址或安装路径过长。` / `目标地区需要填写两位大写国家代码，例如 JP。` / `目标地区不能设为受限地区（\(restrictedName) · \(country)），请选择非受限国家代码。` / `请输入有效的公网 IPv4 或 IPv6 地址，不包含端口。` / `指定出口应为公网地址，不能使用本机、局域网或 Fake-IP 地址。` / `安装路径请填写绝对路径或以 ~/ 开头的路径。` | 路径字段：`路径过长，请检查输入`；IP 字段：`IP 地址过长，请重新输入`；地区：`国家代码须为 2 位大写字母，例如 JP` / `\(restrictedName)（\(country)）为受限地区，请选择其他地区`；IP：`请输入有效的公网 IP（不要带端口）` / `请填写公网 IP，不能使用本机、局域网或代理虚拟地址`；安装路径：`请填写以 / 或 ~/ 开头的完整路径` | 按字段精准报错；去 `Fake-IP`、去中文数字「两位」、去「绝对路径」术语 |
| `AuditModels.swift:494-529` | 校验报错 | `自定义信誉风险阈值必须在 0 至 100 之间。` / `自定义信誉缓存天数必须在 1 至 30 天之间。` / `允许的物理网卡 DNS 列表中包含无效 IP 地址：\(dns)。` | `风险阈值需在 0–100 之间` / `评分保留天数需在 1–30 天之间` / `允许的 DNS 列表包含无效 IP：\(dns)` | 范围统一 `–`；去「缓存」「物理网卡」术语 |
| `AuditSecretStore.swift:28-64` | 校验/报错 | `无法读取信誉服务密钥（\(error.localizedDescription)）` / `已保存的信誉服务密钥无法识别。` / `已保存的信誉服务密钥无效（\(validationError)）` | `无法读取服务密钥，请检查文件权限后重试` / `已保存的密钥文件损坏，请重新输入并保存` / `已保存的服务密钥无效，请重新输入并保存` | 去英文底层异常裸露；每条补齐下一步 |

#### 组 5：保护测试页与事件记录页

| 位置 | 类型 | 原文 | 改后 | 改了什么 |
|---|---|---|---|---|
| `MoriView.swift:53-60` | 演练卡片 | `IP 不匹配` / `本机规则阻断`（副标题 `网卡 DNS 异常时急停锁定，修复后手动复检解锁`） | `出口 IP 不匹配` / `网卡 DNS 异常`（副标题 `网卡 DNS 异常时停止 Claude 并锁定，修复后手动解锁`） | 场景名直说具体故障，去抽象词「本机规则阻断」 |
| `MoriView.swift:1204` | 空状态 | `选择一个场景查看模拟结果。` | `选择上方场景查看模拟结果` | 单句去句号 |
| `MoriView.swift:1227` | 说明文本 | `测试会关闭受保护的 Claude 并锁定。请先保存工作，测试后需检查并手动解锁。` | `会立即关闭运行中的 Claude 并锁定，请先保存工作，测试后需手动解锁。` | 精简自然 |
| `MoriView.swift:1233` | 按钮 | `测试真实急停…` | `执行急停测试…` | 动词更明确 |
| `MoriView.swift:1240` | 帮助文本 | `请先在「保护概览」启用保护。` | `需先在「保护概览」启用保护` | 单句去句号，去多余「请」 |
| `MoriView.swift:1292` | 空状态 | `当前分类下暂无事件记录。` | 全部：`还没有事件记录`；分筛：`当前分类下还没有记录` | 去「暂无」与单句句号 |
| `MoriModel.swift:1586-1616` | 演练输出 | `急停判定：...` / `启动判定：...` / `手动恢复 + 复检通过：已解锁` | `场景：...`<br>`运行中：...`<br>`新启动：...`<br>`网络恢复后：仍保持锁定`<br>`手动解锁复检：已解锁`<br>`模拟完成，不影响真实保护状态和运行中的 Claude` | 去机器字段拼装味 |
| `MoriModel.swift:1203` | 事件日志 | `急停结果：已终止 N，已退出 M，身份变化 X，待核实 Y，失败 Z。` | 按非零项动态拼接，如 `已停止 N 个 Claude 进程` / `已停止 N 个 Claude 进程，另有 Z 个未能停止，请手动退出` / `未发现运行中的 Claude 进程` | 消除 `ProcessStopper` 内部枚举直译（`身份变化` / `待核实`） |
| `MoriModel.swift:329,1220,1230` | 事件日志 | `应用已打开。监控处于观察模式，启用保护后才会执行急停。` / `用户启用保护。` / `用户暂停保护，已有锁定保持。` | `Mori 已启动（观察模式，暂不自动停止 Claude）` / `已启用保护` / `已暂停保护，已有锁定保持不变` | 去掉「用户…」第三人称日志腔 |

#### 组 6：状态栏图标、364pt 弹出窗与诊断报告预览窗

| 位置 | 类型 | 原文 | 改后 | 改了什么 |
|---|---|---|---|---|
| `MoriMenuBarPopoverView.swift:147` | 副标题 | `仅监测，不自动急停` | `仅监测，不停止 Claude` | 去「自动急停」叠词 |
| `MoriMenuBarPopoverView.swift:156` | 副标题 | ` · 全部健康` | ` · 一切正常` | 去「健康」服务器监控翻译腔 |
| `MoriMenuBarPopoverView.swift:167` | 胶囊标签 | `路径待确认` | `待检测` | 去抽象词「路径」，统一状态词 |
| `MoriMenuBarPopoverView.swift:394-395` | 告警横幅 | `命中受限区，解锁前禁止启动。` / `保护已锁定，解锁前禁止启动。` | `出口位于受限地区，解锁前不能启动` / `保护已锁定，解锁前不能启动` | 去黑话「命中受限区」与命令词「禁止」；单句去句号 |
| `MoriMenuBarPopoverView.swift:398` | 横幅操作 | `重新检查并解锁` | `检查并解锁` | 全站动作词统一 |
| `MoriMenuBarPopoverView.swift:407-408` | 告警横幅 | `请先启用保护，再启动 Claude。` + 按钮 `立即启用` | `启用保护后才能启动 Claude` + 按钮 `启用保护` | 去「立即」虚词，与底栏按钮统一；单句去句号 |
| `MoriMenuBarPopoverView.swift:485,488` | 出口条 | `等待出口` / `等待出口检测` | `待检测` / `出口待检测` | 统一状态词 |
| `MoriMenuBarPopoverView.swift:551` | 分段标签 | `需关注 (\(attentionItems.count))` | `需关注（\(attentionItems.count)）` | 与主窗口统一全角括号 |
| `MoriMenuBarPopoverView.swift:798` | 操作链接 | `在主窗查看` | `查看详情` | 去工程简称「主窗」 |
| `MoriMenuBarPopoverView.swift:1036` | 底栏按钮 | `退出并停止保护` | `退出 Mori`（暂停态或保护态均清晰，保护态点击后弹出 `退出 Mori？` 确认弹窗说明会停止保护） | 精简为 4–5 字标准菜单项 |
| `MoriDiagnosticsPreviewSheet.swift:44` | 副标题 | `已自动隐藏公网 IP、密钥与敏感信息，可安全用于排查问题` | `已隐藏公网 IP 和密钥，可直接分享给排查人员` | 精简，去翻译腔与同义并列 |
| `MoriDiagnosticsPreviewSheet.swift:49` | 冗余按钮 | 顶部右上角 `关闭`（底部已有 `完成`） | 移除右上角冗余 `关闭` 按钮，保留底部 `复制报告` · `导出文件…` · `完成` | 消除同窗双关闭按钮冗余 |
| `MoriDiagnosticsPreviewSheet.swift:62,142,155,158` | 反馈 / 报错 | `无法生成诊断报告（\(loadError)）` / `已复制诊断报告` / `无法复制诊断报告` / `已导出至 X` / `导出失败：\(error.localizedDescription)` | `生成诊断报告失败，请重新检测后再试` / `已复制` / `复制失败，请重试` / `已保存到 X` / `保存失败，请检查文件夹权限后重试` | Toast 精简；去英文异常裸露并补下一步 |

#### 组 7：核心评估摘要、网络/探针/进程报错与提示

| 位置 | 类型 | 原文 | 改后 | 改了什么 |
|---|---|---|---|---|
| `AuditEvaluator.swift:165,169,173,407` | 评估摘要 | `两路出口均符合目标地区 X` / `两路出口均通过受限地区与离线 IP 表检查` / `两路出口 IP 均与指定地址匹配` / `等待确认两路出口。` | `Cloudflare 与 Claude 出口均位于 X` / `出口不在受限地区内` / `出口 IP 与指定地址一致` / `出口待检测` | 去「两路」「离线 IP 表」实现词；单句摘要去句号 |
| `AuditEvaluator.swift:469,498,514` | 评估细节 | `HTTP \(status) · N ms` / `延迟较高（host 600ms）` / `最长用时 N 毫秒` | `可连接 · N ms` / `延迟较高（host 600 ms）` / `全部 N 个站点可连接（最高延迟 M ms）` | 不裸露易误解的 `HTTP 401`；统一 `ms` 与数字空格 |
| `AuditEvaluator.swift:580-600` | 评估摘要 | `极度纯净` / `来源：Net.Coffee（≥80 通过，25–79 提醒，<25 失败）。` / `自定义信誉源未返回风险评分字段` | `极佳` / `来自 Net.Coffee（80 分及以上通过，25–79 分提醒，低于 25 分失败）` / `自定义信誉服务未返回风险分` | 去夸张词「极度纯净」与实现词「字段」 |
| `AuditEvaluator.swift:669-705` | 评估摘要 | `代理/Proxy`、`爬虫/Crawler`、`黑名单命中 N 次`、`部分关键风险标记字段缺失`、`未检出 VPN / 代理 / Tor / 滥用 / 黑名单标记` | `代理`、`爬虫`、`风险名单命中 N 次`、`信誉服务返回的风险信息不完整，暂时无法确认`、`未检出 VPN、代理、Tor、滥用或风险名单标记` | 去中英并列、去「字段」、去「黑名单」 |
| `AuditEvaluator.swift:718-752` | 评估摘要 | `尚未查询网络画像` / `数据中心机房` / `未取得住宅/机房分类` | `待检测` / `数据中心` / `暂时无法判断网络类型` | 去黑话「画像」，统一「数据中心」「网络类型」 |
| `AuditEvaluator.swift:785,812-970` | 评估摘要 | `非隧道网卡存在公网 IPv6（2000::/3）：...` / `尚未检查物理网卡 DNS` / `本机代理/Fake-IP DNS` / `不在自定义允许 DNS 白名单中` / `全部 N 块活跃物理网卡 DNS 安全（共检查 M 块物理网卡）` | `网卡 ... 分配了公网 IPv6 地址，可能绕过代理` / `待检测` / `本机代理 DNS` / `不在允许的 DNS 列表中` / `N 块活跃网卡的 DNS 均安全（共检查 M 块网卡）` | 去 `2000::/3`、`Fake-IP`、`白名单`、`物理网卡` |
| `AuditEvaluator.swift:1119,1128,1143` | 评估细节 | `未收到 STUN 响应，无法确认 UDP 出口。` / `响应源：...` | `UDP 测试未收到回应，暂时无法确认出口地址` / `测试服务器：...` | 去协议缩写 `STUN` 与工程词「响应源」 |
| `AuditEvaluator.swift:1273-1289` | 评估摘要 | `Claude 客户端` / `客户端/系统首选语言` / `暂无目标地区 X 的语言映射表，无法校验语言一致性` | `Claude Desktop` / `Claude Desktop 首选语言` / `暂不支持核对 X 的常用语言` | 统一产品名；去实现词「映射表」 |
| `AuditEvaluator.swift:1337,1354` | 评估摘要 | ` · 注：\($0)` / `设备环境正常，未发现相关字体或虚拟图形设备特征` | `\($0)` / `未检测到虚拟机或常见中文字体` | 去多余标点与绕弯表达 |
| `AuditEvaluator.swift:1397-1406` | 评估摘要 | `检测到软件或虚拟绘图设备` / `浏览器立体图形测试异常` / `浏览器平面图形测试异常` | `检测到软件或虚拟图形渲染` / `浏览器 3D 渲染异常` / `浏览器画布渲染异常` | 用自然通行词替代生硬造词 |
| `NetworkInspection.swift:93-226` | 网络报错 | `按网卡代理配置`、`例外规则`、`探测路由未全部经过隧道`、`代理端口拒绝连接`、`保留运行并继续检测` | `不同网卡的代理设置不一致，请统一系统代理设置`、`代理忽略列表可能让 Claude 绕过代理，请移除相关域名`、`未检测到代理或全局隧道，当前可能为直连，请开启代理软件`、`无法连接系统 HTTPS 代理，代理软件可能已关闭`、`暂时连不上代理，正在重试（不影响已运行的 Claude）` | 统一用 macOS 用户熟悉的「代理忽略列表」，补齐下一步 |
| `EgressConsistency.swift:52-170` | 探测提示 | `继续检测，不急停` / `状态接口返回 HTTP ...` / `状态接口暂不可达` | `正在重试（不影响已运行的 Claude）` / `暂时无法获取官方服务状态` | 去「接口」与裸露 HTTP 状态码 |
| `IPIntelligence.swift:79-717` | 探测报错 | `Net.Coffee 接口返回 HTTP ...` / `自定义信誉接口返回 HTTP ...` / `本地 IP 信誉库 查询已取消`（多余空格）/ `信誉库的 IPv4 索引损坏` / `IP 未命中本地数据库` / `\(name) (PX\(dbType))` | `Net.Coffee 暂时无法访问` / `自定义信誉服务响应异常，请检查服务地址和密钥` / `本地信誉库查询已取消` / `本地信誉库文件损坏，请重新选择文件` / `本地信誉库中未找到当前 IP` / `name`（不拼 `(PX\(dbType))`） | 去「接口」「HTTP 码」「索引」「数据库」「PX1–PX12」及多处错拼空格 |
| `DNSLeakProbe.swift:76-157` | 探测报错 | `DNS 结果接口未返回有效数据` / `接口返回 HTTP ...` / `接口返回格式无法识别` | `DNS 检测服务未返回有效结果` / `DNS 检测服务暂时无法访问` / `DNS 检测服务返回了无法识别的内容` | 去「接口」与 HTTP 状态码 |
| `HostEnvironmentInspector.swift:76-336` | 取消提示 | `物理网卡 DNS 检查已取消。` / `IPv6 旁路检查已取消。` | `网卡 DNS 检查已取消` / `IPv6 检查已取消` | 去「物理网卡」「旁路」 |
| `BrowserRenderProbe.swift:25-121` | 探针提示 | `浏览器渲染检测脚本执行异常` / `浏览器渲染检测结果格式无效` / `读取浏览器与渲染指纹` | `浏览器环境检测异常` / `未获取到有效的浏览器检测结果` / `正在检查浏览器环境` | 去「脚本」「格式无效」「渲染指纹」 |
| `MoriModel.swift:291-1529` | 弹窗 / 提示 | `浏览器探测实例已释放` / `无法取得保护状态写入权，请使用主实例。` / `无法检查终端启动许可（\(error.localizedDescription)）` / `无法保存保护状态：\(error.localizedDescription)` / `启动许可与当前保护规则的指纹不一致，请重新检查并解锁。` / `尚不能解除锁定：...` / `Claude Desktop 启动已拦截（...）` / `无法启动终端：\(error.localizedDescription)` / `设置已保存。` / `检查通过，已解除锁定。` | `浏览器检测已中断，请重试` / `无法保存保护状态，请使用已打开的 Mori 窗口。` / `终端保护通道启动失败，重启 Mori 后再试。` / `保护状态保存失败，请检查磁盘空间和目录权限后重试。` / `保护规则已变更，请重新检查并解锁。` / `暂无法解锁：...` / `无法启动 Claude Desktop：...` / `无法打开终端，请检查系统「终端」应用是否可用。` / `设置已保存` / `检查通过，已解锁` | 去「实例」「写入权」「主实例」「指纹」「尚不能」与英文 `localizedDescription` 裸露；报错全补下一步；成功提示去句号 |

#### 组 8：CLI 入口、诊断命令行与安装包说明

| 位置 | 类型 | 原文 | 改后 | 改了什么 |
|---|---|---|---|---|
| `CLIEntry.swift:23,26,40` | 终端提示 | `终端设置覆盖了 Claude 的默认登录或连接方式，启动已拦截。` / `请在 Mori 主窗口检查保护状态和 Claude Code 安装位置后重试。` | `检测到终端环境变量覆盖了 Claude 的默认登录或代理设置，启动已拦截。清除对应变量后再试。` / `无法启动 Claude Code。请打开 Mori 查看拦截原因，处理后再试。` | 说清具体原因与下一步 |
| `MoriDiagnostics/main.swift:163` | CLI 文本报告 | `  [\(item.status.label)] [\(item.id.frequencyTier.rawValue) · \(item.enforcement.label)] \(item.id.title)：\(mask(item.summary))` | `  [\(item.status.label)] [\(item.enforcement.label)] \(item.id.title)：\(mask(item.summary))`（或附加中文说明，**绝不打印 `F1–F4`**） | **彻底移除 CLI 文本输出中的 `F1–F4` 代号** |
| `MoriDiagnostics/main.swift:36,122,154-226` | CLI 帮助/输出 | `--audit 退出码：0 表示允许启动，1 表示阻断项失败，2 表示仍需确认阻断项。` / `请在 Mori 的「环境检测」页检查浏览器渲染环境。` / `保护设置读取失败：\(error.localizedDescription)` | 保持退出码说明清晰；`请在 Mori 的「环境检测」页检查浏览器环境。`；同步新检查项名与分组名 | 与主应用术语保持完全一致 |
| `packaging/Install.txt:15-38` | 安装说明（中/英） | `自动执行 L1 实时守卫与本机零耗时门禁项检查…「环境门禁检测」…6 大域 22 项统一门禁…CLI 卫生…「立即全检」与导出脱敏诊断。硬门禁（Hard）不可跳过；其余 14 项可配置门禁支持行内切换阻断 / 告警 / 跳过。` | 中英文同步改写为最新统一阻断策略与通俗用词（7 项固定阻断 + 15 项可切换 `阻断 / 告警`、无 `L1/L2`、`硬门禁`、`跳过`、`CLI 卫生`、`立即全检`），并把签名说明改写为普通用户可读表述 | 彻底消除安装包说明与当前产品的严重术语割裂 |

---

### 3. 工程去耦合与兼容保护

1. **结构化通知级别（解除 `MoriMenuBarPopoverView.noticeBanner` 字符串匹配耦合）**：
   - 在 `MoriModel` 新增 `@Published private(set) var noticeIsError = false` 及辅助方法 `showNotice(_ message: String, isError: Bool = false)` / `clearNotice()`，所有 `notice = ...` 赋值收口到该方法（`设置已保存`、`检查通过，已解锁` 传 `isError: false`，其余拦截/解锁失败/保存失败/急停触发传 `isError: true`）；
   - `MoriMenuBarPopoverView.noticeBanner` 直接读取 `model.noticeIsError` 决定红/灰配色，不再依赖 `.contains("尚不能")` 等脆弱中文子串匹配。
2. **强类型模拟演练场景（解除 `MoriModel.simulate(_:)` 中文键耦合）**：
   - 定义 `enum MoriSimulationScenario: String, CaseIterable, Identifiable, Sendable`（`networkTimeout`、`multiTargetMismatch`、`restrictedRegion`、`ipMismatch`、`proxyDisconnected`、`nicDNSAnomaly`），由枚举提供 `title` 与 `subtitle`；
   - `MoriView` 遍历 `MoriSimulationScenario.allCases` 并调用 `model.simulate(scenario)`（保留兼容重载或同步更新调用点与测试）。
3. **历史磁盘记录增量兼容（`MoriTextMasker.legacyProtectionPhrases`）**：
   - 保留既有全部旧短语映射，并增量补充 `("启动许可与当前保护规则的指纹不一致", "保护规则已变更")`、`("尚不能解除锁定", "暂无法解锁")`、`("本机规则阻断", "网卡 DNS 异常")`、`("极度纯净", "极佳")` 等展示层映射，确保老用户历史日志与锁定记录打开即见干净文案。
4. **发布混淆保护不变**：
   - 修改涉及敏感词（`Claude`、`保护`、`急停`、`锁定`、`出口`、`代理`、`受限`）的文案时，保持单行 Swift 字符串字面量（不使用多行 `"""`），保证 `scripts/prepare-release.py` 正常覆盖。

---

### 4. 没动的字（禁止修改的程序字符串与契约边界）

实施阶段严禁改动以下字符串，避免破坏持久化、诊断 JSON、程序比较逻辑或发布检查：

| 位置 | 没动的字 | 原因 |
|---|---|---|
| `AuditModels.swift:4-7,39-41,130-164` | `CheckTier` (`"L1"`, `"L2"`)、`CheckFrequencyTier` (`"F1"`, `"F2"`, `"F3"`, `"F4"`)、`CheckID.rawValue`（`"net.transport"` 等 22 项）、`CheckDomain.rawValue`、`ConfigurableAction`（`"block"`, `"warn"`）、`CheckStatus`（`"pass"` 等）、`IPIntelligenceProviderKind.rawValue`、`STUNExecutionMode.rawValue` | `state.json` 持久化与 `DiagnosticsExporter` JSON Schema 契约键/值 |
| `AuditEvaluator.swift:658-663` & `AuditModels.swift:681-686` | `metadata["vpn"/"proxy"/"tor"/"crawler"/"abuser"]` 写入的 `"是"` / `"否"` | `AuditReport.riskFlags` 通过 `switch raw { case "是": ... case "否": ... }` 比较，只改展示 `label`（`"Proxy"` → `"代理"`），不改比较值 |
| `DiagnosticsExporter.swift:132,225-325` & `MoriDiagnosticsPreviewSheet.swift:78-80` | `[REDACTED_IP]`、`[REDACTED_IPv6]`、`[REDACTED_SECRET]`、`[REDACTED_CREDENTIAL]`、`[REDACTED_CN_DNS]`、`[REDACTED_PUBLIC_DNS]` | 脱敏占位协议与预览替换键，有单测强绑定 |
| `BrowserRenderProbe.swift:149-248` & `AuditEvaluator.swift:1399-1404` | `"passed"`、`"failed"`、`"blocked"`、`"readback_blocked"`、`"unavailable"`、`"observed"`、`"permission_required"` | WebKit JS 与 Swift 侧状态协议比较值 |
| `MoriIdentity.swift:4-10` | `bundleIdentifier`、`legacyBundleIdentifier`、`cliArgument`、`legacyCLIArgument`、`probeUserAgent = "AccountGuardian"` | 应用标识、CLI 协议与线上探针兼容约定 |
| `MoriTheme.swift:355-366` | `legacyProtectionPhrases` 左侧旧短语键 | 用于匹配用户磁盘历史 `events.json` / `lockedReason`，只增不删 |
| `MoriDiagnostics/main.swift:6-10` | `--help`、`--audit`、`--json`、`--show-ip`、`--network`、`--list-processes`、`--list-installations` | CLI 对外参数契约 |

---

### 5. 独立 Review 需求

- **是否需要独立 Review**：**需要**（在 `ak-dev` 实施完成后、`ak-ship` 前执行 `ak-code-review`）。
- **理由**：本次改动跨 `MoriCore`、`MoriApp`、`MoriDiagnostics` 与 `packaging` 四个位置（超过 15 个文件），且包含 `MoriModel` 通知级别与演练场景结构化重构、大量展示层测试断言迁移以及发布混淆构建验证，符合「跨模块 / 跨层改动」独立评审触发条件。

---

## 验收标准

> 所有用户可见验收项均须在对应呈现层（真实 `NSWindow` + `NSHostingView` + Vision OCR、CLI 标准输出或文件文本）以正向与负向断言验证，不能仅以模型单测替代。

1. **AC-01（`F1–F4` 与隐晦术语零残留）**：
   - 在真实 `NSWindow` 渲染主窗口全部 5 个 Tab（含「环境检测」展开任意 F1/F2/F3/F4 检查项与网卡 DNS 明细、切阻断确认弹窗）、364pt 状态栏弹出窗及诊断报告预览窗，并执行 `swift run mori-diagnostics --audit`；
   - 验证上述全部用户可见文本中**零出现** `F1`、`F2`、`F3`、`F4`、`已掩码`、`重检`、`外联`、`补查 ASN`、`权威 DNS`、`权威侧`、`解析器`、`负载均衡节点`、`新基准`、`许可指纹漂移`、`指纹不一致`、`离线 IP 表`、`映射表`、`网络画像`、`2000::/3`、`Fake-IP`、`STUN`、`HTTP 401`、`PX1`–`PX12`、`主实例`、`写入权`、`身份变化`、`待核实`、`渲染指纹`、`白名单`、`黑名单`、`在主窗查看`、`尚不能解除锁定`、`极度纯净`、`全部健康`。
2. **AC-02（主窗口框架、保护概览与确认弹窗合规）**：
   - 在 `1080×800` 与 `980×720`（浅/深色）窗口打开「保护概览」：页头按 D1 决策渲染（方案 A 下无说明书副标题），右上角按钮为 `重新检测`；Hero 卡胶囊显示 `保护已开启` / `保护未开启`，底部左卡隐藏按钮在切换后显示 `已隐藏 IP`（不再出现 `已掩码`），出口未获取时显示 `未获取`，右卡显示 `N 个 Claude 进程运行中`；
   - 触发启用保护、暂停保护、真实急停测试和退出确认弹窗，验证标题为问句、主按钮复用标题动词（`启用保护` / `暂停保护` / `执行测试` / `退出`），不再出现 `确认急停并锁定` 与 `真实测试会关闭 Claude`。
3. **AC-03（环境检测页展开卡片、微标与出口记录合规）**：
   - 打开「环境检测」页：行内耗时/联网项显示 `需联网` / `较耗时`（零 `外联` / `重检`）；顶部三路出口未检测时统一显示 `待检测`（零 `等待检测` 混用）；风险标签显示 `代理`（零 `Proxy`）；6 大分组标题与 22 项标题符合用词表；
   - 展开一个阻断项（如 `网卡 DNS`）可见 `自动检查：每 60 秒，切换网络或唤醒时复检` 与 `触发阻断：…`（零 `F3`）；展开一个告警项（如 `多站点 IP 一致性` 或 `IP 信任分`）可见 `检查方式：仅手动检测` 与设为阻断后的频率及条件（零 `F4`）；
   - 点击将 F4 告警项切换为阻断时，确认弹窗文案无 `ASN`、`权威 DNS`、`采样`、`负载均衡节点`、`新基准`、`三个`/`两次`/`1 至 8 秒`；
   - 底部「最近出口记录」按钮为 `清空记录`，空态为 `还没有出口记录`（无句号、无「暂无」）。
4. **AC-04（设置页、表单校验、保护测试与事件记录合规）**：
   - 打开「出口与规则」页：分组标题为 `IP 信誉服务`（选项 `Net.Coffee` / `自定义服务` / `本地信誉库` / `关闭`），地区标签为 `目标地区`，固定 IP 开关为 `锁定为指定出口 IP`，快捷填入按钮为 `填入当前 IP`，保存按钮按 D3 决策渲染；触发非法地区/IP/密钥输入时，校验报错符合用词表且不含 `Fake-IP`、`物理网卡`、`缓存天数` 或英文异常；
   - 打开「保护测试」页：6 个场景卡显示 `出口 IP 不匹配`、`网卡 DNS 异常` 等直白名称，点击后模拟输出无机器字段腔且功能状态正确；打开「事件记录」页：空分类显示 `当前分类下还没有记录`（无句号），历史旧日志经 `legacyProtectionPhrases` 正确展示为新文案。
5. **AC-05（状态栏弹出窗、通知红/灰状态与诊断预览窗合规）**：
   - 在 `364pt` 状态栏弹出窗（浅/深色、5 种状态）渲染：健康态副标题含 `一切正常`（零 `全部健康`），未启用横幅按钮为 `启用保护`（零 `立即启用`），锁定横幅为 `检查并解锁` 与 `不能启动`（零 `禁止启动` / `命中受限区`），Tab 显示 `需关注（N）`（全角括号），Quick Peek 跳转链接为 `查看详情`（零 `在主窗查看`），底栏退出按钮为 `退出 Mori`；
   - 触发错误类通知（如 `暂无法解锁：…`）与成功类通知（如 `设置已保存`），验证 `model.noticeIsError` 分别为 `true`（红色错误条）与 `false`（中性条）；
   - 打开「诊断报告预览」弹窗：顶部无重复「关闭」按钮，点击复制后反馈 `已复制`（无句号），导出失败提示为中文原因 + 下一步（无英文系统异常）。
6. **AC-06（命令行工具与安装包说明一致性）**：
   - 运行 `swift run mori-diagnostics --audit`：文本输出包含全部 22 项新标题与 `[阻断]`/`[告警]`，零 `F1`、`F2`、`F3`、`F4`；
   - 运行 `swift run mori-diagnostics --audit --json`：JSON Schema 键名、22 个 `CheckID.rawValue`、`frequencyTier`（`"F1"–"F4"`）、脱敏规则与退出码（`0/1/2`）严格不变；
   - 检查 [packaging/Install.txt](../../../packaging/Install.txt)：中英文均与当前「7 固定阻断 + 15 可切换 `阻断 / 告警`」模型及新用词表完全一致，零 `L1`、`L2`、`硬门禁`、`跳过`、`CLI 卫生`、`立即全检`。
7. **AC-07（全量回归、发布混淆与脱敏验证通过）**：
   - 全部核心与应用单测（含新增呈现层与负向词检查测试）通过；`scripts/verify-protection.sh` 与 `scripts/build-app.sh`（含 `verify-release.py`）通过，敏感文案在 Release 二进制中继续受混淆保护。

---

## 验证计划

| 阶段 | 命令 | 覆盖验收项与预期信号 |
|---|---|---|
| 编译与类型检查 | `swift build --disable-sandbox` | `MoriCore` / `MoriApp` / `MoriDiagnostics` 零错误零警告编译通过 |
| 聚焦核心规则与文案单测 | `swift test --disable-sandbox --filter "UnifiedGateRuleTests\|MoriCoreTests\|IPIntelligenceAndLeakTests\|StateMigrationTests"` | 覆盖 AC-01（核心评估/探针消息）、AC-06（JSON 契约）、AC-07（枚举与脱敏契约不变） |
| 聚焦模型通知与演练单测 | `swift test --disable-sandbox --filter "ProtectionGateTests\|MoriModelLifecycleTests"` | 覆盖 AC-04（`MoriSimulationScenario`）、AC-05（`noticeIsError` 红/灰语义）与生命周期回归 |
| 聚焦主窗口与状态栏呈现层单测 | `swift test --disable-sandbox --filter "EnvironmentGatePresentationTests\|MenuBarPopoverPresentationTests"` | 覆盖 AC-01 ~ AC-05：真实 `NSWindow` + Vision OCR 正向验证全部新文案，负向断言零 `F1–F4` 与零黑话残留 |
| 完整测试套件 | `swift test --disable-sandbox` | 全量 `MoriCoreTests` + `MoriAppTests` 100% 通过，零回归 |
| 发布混淆与打包验收 | `bash scripts/verify-protection.sh`、`bash scripts/build-app.sh` | 覆盖 AC-07：发布混淆转换、Release 全量测试、arm64 签名与 `verify-release.py` 全部通过 |
| CLI 只读审计与文本/Schema 核对 | `swift run mori-diagnostics --audit`、`swift run mori-diagnostics --audit --json` | 覆盖 AC-01、AC-06：文本输出零 `F1–F4` 与黑话；JSON 含 22 项且 `frequencyTier` / Schema / 退出码零破坏 |
| 安装说明与静态规范核对 | `git diff --check`、`grep -nE 'L1\|L2\|硬门禁\|跳过\|CLI 卫生\|立即全检' packaging/Install.txt` | 覆盖 AC-06：零空白错误，`packaging/Install.txt` 零过时黑话命中 |
| 独立代码审查 | 按 `ak-code-review` 审查全部变更文件与本 SPEC | 无未处理的阻断级/高危缺陷，评审结果写回下方验证记录 |

---

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-05 | `swift build --disable-sandbox` | FAIL | 首次编译发现 WindowLifecycle 缺少共享 MoriTextMasker 所在的 MoriCore 导入。 |
| 2026-12-05 | `swift build --disable-sandbox` | PASS | 补齐导入，三个产品编译成功。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "UnifiedGateRuleTests\|MoriCoreTests\|IPIntelligenceAndLeakTests\|StateMigrationTests"` | PASS | 首轮 133 项通过，涵盖检测、迁移、诊断脱敏和密钥读取兼容性。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "ProtectionGateTests\|MoriModelLifecycleTests"` | FAIL | 37 项中有 2 处仍断言旧的解锁提示。更新为对应的「暂无法解锁」文案。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "EnvironmentGatePresentationTests\|MenuBarPopoverPresentationTests"` | FAIL | 首次窗口回归报告 34 处失败。定位到窗口未激活时的滚动动画、旧分组名，以及弹窗抓取和小字识别。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "FourCadences\|OverviewActionsAndConfirmation\|InvalidRegionAndPinnedIP\|DualPaneShell\|MatrixClickReveals\|StrategyFilters\|SingleAnomalyDedup"` | FAIL | 7 项回归，矩阵实点定位与菜单分组恢复正常。原生弹窗与小字读取尚有 7 处失败。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "FourCadences\|OverviewActionsAndConfirmation\|InvalidRegionAndPinnedIP\|DualPaneShell\|StrategyFilters"` | FAIL | 5 项回归，9 处失败。Vision 将「阻」读为「阳」，原生弹窗正文换行影响识别。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "FourCadences\|OverviewActionsAndConfirmation\|InvalidRegionAndPinnedIP\|StrategyFilters"` | FAIL | 4 项回归，15 处失败。验证了系统弹窗原生标题、正文与按钮值，但该轮图像抓取为空。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "FourCadences\|OverviewActionsAndConfirmation\|InvalidRegionAndPinnedIP\|StrategyFilters"` | PASS | 4 项通过。对真实窗口按不同分辨率识字，原生弹窗使用实际文本控件的渲染与按钮值交叉核对。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "EnvironmentGatePresentationTests\|MenuBarPopoverPresentationTests"` | FAIL | 增加全部 22 项标题与真实网卡表后，27 项中 2 处小字识别失败，分别涉及演练输出与告警项说明。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "FourCadences\|testAC08_ProtectionTestsSixDrills"` | FAIL | 演练输出通过。完整检测后的页面在该窗口位置仍将「阻」识别为「阳」。将待检测策略与检测完成后的网卡明细按实际使用阶段分别验收。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "EnvironmentGatePresentationTests\|MenuBarPopoverPresentationTests"` | PASS | 27 项全部通过。以 NSWindow、NSHostingView 和 Vision 验证 5 页、四档展开与策略切换、网卡表、四个动作确认窗、设置校验、历史事件、364 pt 菜单栏与诊断预览。覆盖浅深色和两种主窗口尺寸，逐次识别检查禁用词。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "UnifiedGateRuleTests\|MoriCoreTests\|IPIntelligenceAndLeakTests\|StateMigrationTests"` | PASS | 最终核心聚焦 134 项通过。含历史摘要转换、机器比较值、密钥指纹和导出脱敏。 |
| 2026-12-05 | `swift test --disable-sandbox --filter "ProtectionGateTests\|MoriModelLifecycleTests"` | PASS | 37 项通过。覆盖 6 个强类型演练、通知错误级别、真实解锁成功/失败、存储失败与重试。 |
| 2026-12-05 | `swift build --disable-sandbox` | PASS | 最终 Debug 构建退出 0，编译输出无错误或警告。 |
| 2026-12-05 | `swift test --disable-sandbox` | PASS | 核心 134 项、应用 64 项，共 198 项通过，0 失败。 |
| 2026-12-05 | `bash scripts/verify-protection.sh` | PASS | 混淆转换校验通过。转换后重新编译并运行 134 项核心测试与 64 项应用测试，全部通过。SwiftPM 在扫描测试目标时提示 Mori 与 AccountGuardian 两个可执行产品别名的依赖关系。 |
| 2026-12-05 | `bash scripts/build-app.sh` | PASS | 生成并签名 arm64 的 dist/Mori.app。校验身份、静态敏感标记、运行时签名与包内容均通过。打包过程中工具链提示 15 条 SDK 预编译模块路径警告。 |
| 2026-12-05 | `swift run mori-diagnostics --audit` | PASS | 真实标准输出有 6 组、22 个预期标题、12 项阻断、10 项告警。阻断项 12/12 通过，总状态告警，进程退出 0。 |
| 2026-12-05 | `swift run mori-diagnostics --audit --json` | PASS | 真实标准输出为格式版本 1 的脱敏 JSON。22 个原始 ID、完整检查对象键及原始频率分布 F1/F2/F3/F4 = 4/3/5/10 正确。退出 0。 |
| 2026-12-05 | `git diff --check` | PASS | 退出 0，无空白错误。 |
| 2026-12-05 | `python3 .agents/skills/ak-spec/scripts/spec_workflow.py list --root . --all` | PASS | 退出 0，索引列出本需求 261204-k1t，状态为「开发中」。 |
| 2026-12-05 | `grep -nE "L1\|L2\|硬门禁\|跳过\|CLI 卫生\|立即全检" packaging/Install.txt` | PASS | 无输出，grep 按预期退出 1。中英文说明均写明 7 项固定、15 项可切换。 |
| 2026-12-05 | `python3 .build/ux-copy-verification/verify-contract.py` | PASS | 逐项匹配上述真实 stdout 的标题与策略，禁用词零命中。核对 JSON 各层键、原始枚举、配置数、隐私字段和退出码。与实施前源码核对导出逻辑、10 个原有日志映射键、WebKit 状态协议、身份与退出码分支。 |
| 2026-12-05 | `python3 scripts/verify-release.py dist/Mori.app` | PASS | 对最终移动至 dist 的应用再验一次，身份、敏感标记、签名及包内容均通过。 |
| 2026-12-05 | `lipo -archs dist/Mori.app/Contents/MacOS/Mori` | PASS | 输出 arm64。 |
| 2026-12-05 | `env CFFIXED_USER_HOME="$PWD/.build/ux-copy-verification/exit-fixture" swift -e 'import Foundation; precondition(FileManager.default.homeDirectoryForCurrentUser.path == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]); print("Isolated fixture directory confirmed")'` | PASS | Foundation 确认测试数据目录位于本次工作区，然后执行隔离场景。 |
| 2026-12-05 | `python3 .build/ux-copy-verification/verify-exit-codes.py` | PASS | 同一真实 CLI 在工作区内的两套隔离设置分别执行 --audit --json。终端环境覆盖导致阻断并退出 1，浏览器环境在 CLI 中无法确认且设为阻断时退出 2。两个报告均含 22 项，测试设置字节保持一致。 |
| 2026-12-05 | `python3 -c 'from pathlib import Path; p = next(Path("docs/astack/version").glob("261204-k1t_*_SPEC.md")); assert all(s == s.rstrip() for s in p.read_text().splitlines())'` | PASS | 单独核对工作区内本次 SPEC 的行尾空白，补充 git 对未跟踪文件的检查范围。 |
| 2026-12-05 | 宿主机独立验收（`swift build` / `swift test` / `verify-protection.sh` / `build-app.sh` / `mori-diagnostics --audit` & `--json` / `spec-lint.sh`） | PASS | 复跑 Codex 交付物全部质量门：Debug 与 Release 均 198/198 通过，CLI 文本零禁用词且 JSON 契约与脱敏不变，打包签名通过。 |
| 2026-12-05 | 独立子 Agent `ak-code-review`（首轮：`ocr delegate preview --format json --exclude "docs/design/app-icon-redesign/**"` + `ocr delegate rule` + 逐文件 diff） | NEEDS_FIX | 覆盖 36/36 文件（100%，`skipped_files: 0`）。0 Critical / 0 High / 1 Medium（`AuditEvaluator.evalGateStatePermit` 中 `!s.hasWriter` 优先于 `s.savingError` 导致吞掉磁盘/权限错误）/ 3 Low（文案统一、`protectionMessage` 统一、CLI 空格与 `NSApp?`）。 |
| 2026-12-05 | 独立子 Agent `ak-code-review`（复核轮） | PASS | 逐行复核全部 6 个二次变更文件（累计 36/36 文件 100% 覆盖，`skipped_files: 0`）；M-01 与 L-01–L-03 全部闭环，0 缺陷放行。 |
| 2026-12-05 | 修复后最终回归（`swift build --disable-sandbox` / `swift test --disable-sandbox` / `bash scripts/verify-protection.sh` / `bash scripts/build-app.sh` / `swift run mori-diagnostics --audit` / `git diff --check`） | PASS | Debug 199/199（核心 135 + 应用 64，含新增 `testGateStatePermitPrefersSavingErrorWhenWriterUnavailable`）、Release 混淆 199/199、`dist/Mori.app` 签名与包内容校验、CLI 文本输出与空白检查全部通过。 |

本次 CLI 原始标准输出位于工作区 `.build/ux-copy-verification/audit.txt` 与 `audit.json`，同目录保留了逐项核对脚本、隔离退出码样本及各轮构建和测试日志。

### 本次实施文件

| 范围 | 文件 |
|---|---|
| MoriApp | [BrowserRenderProbe.swift](../../../Sources/MoriApp/BrowserRenderProbe.swift)、[CLIEntry.swift](../../../Sources/MoriApp/CLIEntry.swift)、[Entry.swift](../../../Sources/MoriApp/Entry.swift)、[EnvironmentGateView.swift](../../../Sources/MoriApp/EnvironmentGateView.swift)、[MoriDiagnosticsPreviewSheet.swift](../../../Sources/MoriApp/MoriDiagnosticsPreviewSheet.swift)、[MoriGatePulseMatrix.swift](../../../Sources/MoriApp/MoriGatePulseMatrix.swift)、[MoriMenuBarPopoverView.swift](../../../Sources/MoriApp/MoriMenuBarPopoverView.swift)、[MoriModel.swift](../../../Sources/MoriApp/MoriModel.swift)、[MoriStatusBarLabel.swift](../../../Sources/MoriApp/MoriStatusBarLabel.swift)、[MoriTheme.swift](../../../Sources/MoriApp/MoriTheme.swift)、[MoriView.swift](../../../Sources/MoriApp/MoriView.swift)、[WindowLifecycle.swift](../../../Sources/MoriApp/WindowLifecycle.swift) |
| MoriCore | [AuditEvaluator.swift](../../../Sources/MoriCore/AuditEvaluator.swift)、[AuditModels.swift](../../../Sources/MoriCore/AuditModels.swift)、[AuditSecretStore.swift](../../../Sources/MoriCore/AuditSecretStore.swift)、[DNSLeakProbe.swift](../../../Sources/MoriCore/DNSLeakProbe.swift)、[DiagnosticsExporter.swift](../../../Sources/MoriCore/DiagnosticsExporter.swift)、[EgressConsistency.swift](../../../Sources/MoriCore/EgressConsistency.swift)、[ExitHistoryStore.swift](../../../Sources/MoriCore/ExitHistoryStore.swift)、[HostEnvironmentInspector.swift](../../../Sources/MoriCore/HostEnvironmentInspector.swift)、[IPIntelligence.swift](../../../Sources/MoriCore/IPIntelligence.swift)、[Inspection.swift](../../../Sources/MoriCore/Inspection.swift)、[NetworkInspection.swift](../../../Sources/MoriCore/NetworkInspection.swift)、[Policy.swift](../../../Sources/MoriCore/Policy.swift)、[PrivateFile.swift](../../../Sources/MoriCore/PrivateFile.swift)、[RestrictedRegions.swift](../../../Sources/MoriCore/RestrictedRegions.swift) |
| MoriDiagnostics | [main.swift](../../../Sources/MoriDiagnostics/main.swift) |
| 应用测试 | [EnvironmentGatePresentationTests.swift](../../../Tests/MoriAppTests/EnvironmentGatePresentationTests.swift)、[MenuBarPopoverPresentationTests.swift](../../../Tests/MoriAppTests/MenuBarPopoverPresentationTests.swift)、[ProtectionGateTests.swift](../../../Tests/MoriAppTests/ProtectionGateTests.swift) |
| 核心测试 | [IPIntelligenceAndLeakTests.swift](../../../Tests/MoriCoreTests/IPIntelligenceAndLeakTests.swift)、[MoriCoreTests.swift](../../../Tests/MoriCoreTests/MoriCoreTests.swift)、[UnifiedGateRuleTests.swift](../../../Tests/MoriCoreTests/UnifiedGateRuleTests.swift) |
| 文档与安装说明 | [GLOSSARY.md](../../../GLOSSARY.md)、[Install.txt](../../../packaging/Install.txt)、`261204-k1t_UXCopyAndTerminologyCleanup_SPEC.md` |

---

## 变更日志

- **2026-12-05**：完成 Mori 全仓 29 个源码文件、`packaging/Install.txt` 与测试断言的全局文案扫描，按 `ak-ux-copy` 与 `ak-spec` 起草本改造方案（需求 ID `261204-k1t`），建立统一用词表、按页面/模块分组的全量改写对照表、程序不可动字符串清单与 3 项待确认决策。

- **2026-12-05** 按授权实施 D1、D2、D3 方案 A。统一 8 组用户可见文案，补充通知、演练、历史日志、真实窗口和诊断契约验证。独立代码评审由后续会话执行，文档状态为「开发中」。
- **2026-12-05** 完成宿主机全量独立复跑与独立子 Agent `ak-code-review`（36/36 文件 100% 覆盖）：修复首轮发现的 1 项 Medium 缺陷（`evalGateStatePermit` 优先展示 `savingError`）与 3 项 Low 优化并补充回归单测，复核轮 `PASS`（0 缺陷），最终 Debug/Release 199/199 与 `dist/Mori.app` 打包校验全部通过，文档状态收口为「已完成」。

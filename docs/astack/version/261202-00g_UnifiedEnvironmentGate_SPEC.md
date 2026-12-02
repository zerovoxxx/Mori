# 全局统一门禁检测规则与环境指纹审计

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261202-00g |
> | 文档状态 | 已完成 |
> | 发布版本 | 未定 |
> | 创建日期 | 2026-12-02 |
> | 最后更新 | 2026-12-02 |
> | 作者 | AI |
> | 关联文档 | [requirements.md](../../requirements.md)、[261118_ProtectionAudit.md](../../261118_ProtectionAudit.md) |
> | 一句话目标 | 在 Mori 中落地统一的 2×2 全局门禁与环境指纹审计引擎（6 大域 22 项全量一期接入，含多物理网卡 DNS 泄露检测），新增「环境门禁检测」Tab，并彻底移除旧「Coffee检测」及「VPN检测」（NoLock / AKClash）页面与全部相关代码。 |

---

## 目标与非目标

### 目标（可验证结果）

1. **统一门禁架构（2 层执行 × 2 档处置）**：在 `MoriCore` 中建立统一门禁规则与审计引擎，将执行层级收敛为 **L1 实时守卫（2s 本机 / 10s 出口）** 与 **L2 启动与恢复门禁（合并原深度指纹审计，全量 22 项）**，处置级别收敛为 **Hard（硬门禁，8 项）** 与 **Configurable（可配置门禁，14 项，支持 `block` / `warn` / `skip`）**，移除只读层。
2. **统一数据契约与 5 态语义**：以单一 `AuditReport` / `AuditCheckResult` / `CheckStatus`（`pass` / `warn` / `fail` / `unknown` / `skip`）替换分散的 `CoffeeLevel`、`NoLockLevel` 与零散策略输出；引入 `configFingerprint`（SHA-256）绑定报告与许可；所有 `Hard` 项及配置为 `block` 的 `Configurable` 项遵循严格 `fail-closed` 语义，`skip` 项真正跳过探测且零发包。
3. **10 国受限地区硬阻断**：沿用 Net.Coffee 的 10 国受限表（`CN` / `HK` / `MO` / `RU` / `KP` / `IR` / `SY` / `CU` / `BY` / `VE`）并内嵌离线 APNIC 中国大陆 IPv4 CIDR 查找表，在配置校验（`MoriSettings.validationError`）、L1 实时守卫与 L2 启动门禁中全链路强阻断。
4. **一期全量接入 22 项检测与全套能力**：一次落地 6 大域 22 项规则，含多源出口回退、Cloudflare vs Claude 多目标出口一致性、Net.Coffee + 自定义 HTTPS 信誉源 + 本地离线 `IP2PROXY.BIN` 三类 `IPIntelligenceProvider`、纯 Swift RFC 5389 四源 UDP STUN 探针、活跃物理网卡与路由 IPv6 防护、**物理多网卡逐卡 DNS 泄露审计（`networksetup` 静态 + `scutil --dns` scoped 实时）**、权威 DNS 出口泄露探测、系统/客户端/WebKit 时区与语言交叉校验、字体/VM/GPU 体检、无 WebRTC 的轻量 `WKWebView` 渲染指纹（UA/Client Hints/WebGL/Canvas）、CLI 多安装冲突与认证环境变量卫生、本地出口历史（24h 去重展示 + 48h 抖动统计）以及脱敏诊断导出。
5. **全新「环境门禁检测」Tab 并彻底清理旧检测模块**：侧栏精简为 **5 个 Tab**（`保护概览`、`环境门禁检测`、`出口与规则`、`保护测试`、`事件记录`）；新增「环境门禁检测」页展示全部 22 项 checklist、行内策略切换、多物理网卡逐卡明细、出口/信誉概览、历史记录与「打开原站（`https://ip.net.coffee/claude/`）」入口；**彻底删除旧「Coffee检测」及「VPN检测」（NoLock / AKClash）全部页面、核心逻辑、CLI 入口（`--coffee` / `--nolock`）、脚本（`scripts/check-nolock.sh`）与测试**，仅在 `CheckDomain` 中预留 `.proxyClient` 扩展位供未来从零重构代理客户端检测时接入。

### 非目标（明确不做）

1. **本期不新建代理客户端专属检测（NoLock / AKClash / Clash 等）**：旧「VPN检测」（NoLock / AKClash）彻底删除干净；未来需要代理客户端专属检测时，基于新引擎 `CheckDomain.proxyClient` 从零新建。
2. **不绑定特定代理客户端或安装 root 服务**：不按客户端进程名放行，不调用 Clash/Mihomo 外部控制器写 `Script.js` 或改 SQLite，不硬编码 `198.18.*` Fake-IP 假设，不安装 LaunchDaemon，不自动修改用户系统代理、时区、DNS 或 IPv6 配置。
3. **不做 VM / 容器级强隔离与多账号槽位切换**：不承诺内核/网络层零直连，不引入账号快照归档/切换逻辑；继续诚实声明进程级急停存在检测窗口。
4. **不引入任何第三方 Swift 依赖或外部测试框架**：全部能力（含 UDP STUN、IP2PROXY 二进制读取、ZIP/JSON 脱敏导出、离线 CN CIDR 匹配）均基于 Swift 标准库与 macOS 系统框架实现。

### 关键假设与已确认策略

- **工作类型判定**：依据 `ak-spec` 判定为**新功能**（在已有 Mori 项目上新增统一门禁检测引擎与页面并替换旧 Coffee 模块，涉及跨模块契约、持久数据与核心 UI 变更）。
- **假设 A1（向后兼容旧 `state.json`）**：未含 `auditPolicy` 字段的旧版 `state.json` 自动回填默认值（14 项 `Configurable` 默认 `warn`，主信誉源默认 `netCoffee`）；若旧版 `state.json` 中已保存 10 国受限区之一为 `country`，加载阶段触发既有 `needsRepair` 锁定修复流程，保留原文件备份，引导用户改选合法目标地区后保存。
- **假设 A2（旧 `coffee-history.json` 兼容）**：`StateStore` 缺失证据清单继续保留 `"coffee-history.json"` 并追加 `"exit-history.json"`，防止旧版本数据目录仅缺 `state.json` 时误清锁定；新出口历史写入 `exit-history.json`，首次读取若 `exit-history.json` 不存在且 `coffee-history.json` 合法存在，则只读迁移条目而不破坏原文件。
- **全部未决项已清零**：冷启动探测策略、`.systemHTTPS` 模式 STUN 策略、多物理网卡 DNS 规则以及「VPN检测」（NoLock / AKClash）整体移除范围均已由用户确认（见下节决策记录表）。

---

## 外部参照与设计取舍

### 外部参照分析

本次方案对照本仓既有实现（Mori 内置门禁、Mori Coffee 检测）以及两个同领域参考仓库（`Claude-Cage`、`claude-switcher`）：

| 参照来源 | 可借鉴点（已吸收） | 不采用点（及理由） |
|---|---|---|
| **Mori 现有 Coffee 模块** | 三路出口对照、10 国受限地区表、Trust Score 分档、VPN/Proxy/Tor/Crawler/Abuser 标记、随机子域权威 DNS 泄露探测、Claude 延迟分档与服务状态、24h 出口历史去重、打开原站入口 | 与 `MoriPolicy` 彻底割裂；在 `WKWebView` 内阻塞 5s 跑 ICE 导致冷启慢与 Mach 端口峰值；单点强绑定 `ip.net.coffee` 无替代源 |
| **Claude-Cage** | `configFingerprint`（SHA-256）绑定报告防配置漂移；多源交错出口探测防单点失败；**离线 APNIC CN IPv4 CIDR（6,204 段）零外网强阻断**；多目标出口一致性；不把无响应当作安全；UA vs Client Hints 与 WebGL 着色器/软渲染器校验；本地只读 `IP2PROXY.BIN`（限 128 跳防 DoS） | VM/容器专属边界项（`egress_policy` 宿主计数器、`filesystem_boundary`、`management_boundary`、`fail_closed` 故障注入、`netns`、cgroup v2），macOS 宿主机无虚拟化隔离网关 |
| **claude-switcher（macOS / Windows）** | Hard 不可关闭 vs Optional 白名单 `skip`（真跳过零发包 + 灰显不伪装绿）；活跃物理网卡 IPv6 扫描（排除蓝牙/桥接）；**纯原生 RFC 5389 四源 UDP STUN（含国内源）**；48h 不同出口 IP ≥ 3 次抖动告警；Claude Desktop `AppleLanguages`；中文字体 + `kern.hv_vmm_present` 虚拟化体检；CLI 7 个认证环境变量检测与多安装冲突审计；Windows 自定义 HTTPS 信誉源（Header 鉴权、`url\|ip` 缓存、缺字段=`warn`、脱敏诊断导出） | 绑定代理客户端进程名与 Clash/FlClash API 写规则；硬编码 `198.18.*` Fake-IP（不兼容 Mori 的静态 HTTPS 代理与 `redir-host`/普通 VPN）；root LaunchDaemon 与自动改系统配置；多账号槽位归档切换 |

| **Mori 现有 NoLock 物理网卡采集** | `networksetup -listnetworkserviceorder` 识别多块物理网卡（排除虚拟桥接/蓝牙，支持同端口多服务）与逐卡 `-getdnsservers` 扫描 | 不照搬写死的 `1.1.1.1 / 1.0.0.1` 专属约定；升级为联合 `networksetup -getinfo`（区分活跃/未连接/已停用）+ `scutil --dns` scoped（看清 DHCP 实际下发）+ `OfflineCNIPv4` 通用风险分级 |

### 本次设计取舍与决策记录

| 决策 | 方案与推荐 | 结论 | 确认方式 |
|---|---|---|---|
| 执行与处置分层 | A 三层执行（L1/L2/L3）× 三档处置（Hard/Configurable/Advisory）；B 简化为两层执行（L1 实时守卫 / L2 启动与恢复门禁）× 两档处置（Hard / Configurable），L2 内部用实时+绑定缓存解决性能；推荐 B | B（2×2 模型） | 用户确认 |
| 统一核心数据模型 | A 保留 `CoffeeLevel` / `NoLockLevel` 与 `Decision` 多轨；B 统一 5 态 `CheckStatus`（`pass/warn/fail/unknown/skip`，设备指纹细节放 `metadata`）+ `AuditReport` + `configFingerprint`；推荐 B | B | 用户确认 |
| Coffee 页面与代码去留 | A 与新页并存；B 新增「环境门禁检测」Tab 列出全部 checklist，保留「打开原站」入口，彻底移除原「Coffee检测」页及 `Coffee*` 代码；推荐 B | B | 用户确认 |
| 交付范围分期 | A 分两期（一期先做基础项与 Net.Coffee，二期补自定义信誉源/STUN/离线库）；B 一期全量接入全部 22 项及全套 Provider；推荐按用户要求执行 B | B（一期全量） | 用户确认 |
| 受限地区硬阻断名单 | A 仅强禁 `CN`；B 沿用 Net.Coffee 10 国受限表（`CN/HK/MO/RU/KP/IR/SY/CU/BY/VE`）+ 离线 CN CIDR；用户选 B | B（10 国受限表） | 用户确认 |
| VPN检测（NoLock / AKClash）去留 | A 仅删 NoLock 保留 AKClash；B 连同整个「VPN检测」Tab（NoLock + AKClash）及全部 `NoLock*` / `AKClashView` / `VPNPage*` / `check-nolock.sh` / `--nolock` 一起彻底删除，侧栏精简为 5 个 Tab，后续重构代理客户端检测时基于新引擎 `CheckDomain.proxyClient` 从零新建；用户选 B | B（彻底移除 VPN/NoLock/AKClash） | 用户确认 |
| 物理多网卡 DNS 泄露检测 | A 仅在 `leak.dns` 中做全局 `scutil --dns` 粗检；B 新增独立项 `leak.nic_dns`（物理网卡 DNS 安全 · 多网卡）与 `leak.dns`（远端权威出口）并列，三源联合采集（`networksetup` + `scutil --dns` scoped + `OfflineCNIPv4`），活跃卡私网路由器 DNS 与未连接备用卡 DHCP 默认 `warn`（提供可选严格开关升 `fail`）；推荐 B | B（独立 `leak.nic_dns`，共 22 项） | 用户确认 |
| 应用冷启动自动探测策略 | A（最小开销，推荐）：冷启动自动跑 L1 实时守卫 + 本机零耗时 L2 项 + 基础出口；第三方信誉/权威 DNS/STUN/WebKit 在首次进入「环境门禁检测」Tab、点击「立即全检」或首次受管启动时自动运行并缓存；B：冷启动立刻全量跑完 22 项 | A | 用户确认 |
| `.systemHTTPS` 模式下 UDP STUN 行为 | A（防默认泄露，推荐）：系统 HTTPS 代理不接管 UDP，默认不发直连 UDP 包、直接标 `warn` 并提供行内「强制实测 UDP」按钮；B：`.systemHTTPS` 下也自动发 UDP STUN（会在物理网卡直接外发 STUN 暴露真实 IP） | A | 用户确认 |

---

## 变更范围

> **范围挑战说明（超过 8 个文件变更）**：本需求经用户确认为一期全量交付 22 项检测（含多物理网卡 DNS 泄露检测）并彻底清除旧 `Coffee*` 及「VPN检测」（NoLock / AKClash）全部代码与脚本，无法在不改 `MoriCore`、`MoriApp`、`MoriDiagnostics`、`scripts/prepare-release.py`、`scripts/check-resources.swift` 的前提下达成统一门禁目标。为控制复杂度并避免过度抽象：不引入插件动态加载机制，全部探针均采用 `MoriCore` 内部轻量纯结构体 + 依赖注入闭包（延续现有 `ProtectionProbes` 风格），UI 复用现有卡片与 `EqualHeightRow` / `SidebarNavigationLabel` 组件，并借本次清理将 `MoriView` / `Entry` 收敛为单一 `MoriModel` 驱动。

### 1. 删除文件（彻底移除旧 Coffee 与 VPN/NoLock/AKClash 模块）

| 文件路径 | 删除理由 |
|---|---|
| `Sources/MoriCore/CoffeeInspection.swift` | 能力拆分并收编至 `IPIntelligence.swift`、`DNSLeakProbe.swift`、`EgressConsistency.swift` |
| `Sources/MoriCore/CoffeeRules.swift` | 规则收编至 `AuditEvaluator.swift` 与 `RestrictedRegions.swift` |
| `Sources/MoriApp/CoffeeModel.swift` | 状态、失效与出口历史逻辑收编至 `MoriModel.swift` 与 `ExitHistoryStore.swift` |
| `Sources/MoriApp/CoffeeBrowserProbe.swift` | 重构为无 WebRTC 的轻量 `BrowserRenderProbe.swift` |
| `Sources/MoriApp/CoffeeView.swift` | 替换为 `EnvironmentGateView.swift` |
| `Tests/MoriCoreTests/CoffeeInspectionTests.swift` | 能力回归迁移至新统一门禁测试套件 |
| `Sources/MoriCore/NoLockInspection.swift` | 按用户确认彻底移除 NoLock 检测逻辑（通用多物理网卡 DNS 能力由 `HostEnvironmentInspector.swift` 独立实现） |
| `Sources/MoriCore/NoLockNetworkInspection.swift` | 按用户确认彻底移除旧 ChatGPT 专项探针与 `NoLock*` 逻辑 |
| `Sources/MoriCore/VPNPageCollection.swift` | 按用户确认彻底移除旧「VPN检测」（NoLock / AKClash）采集器 |
| `Sources/MoriCore/VPNPageInspection.swift` | 按用户确认彻底移除旧「VPN检测」（NoLock / AKClash）判定逻辑 |
| `Sources/MoriApp/NoLockView.swift` | 按用户确认彻底移除 NoLock 子页视图 |
| `Sources/MoriApp/AKClashView.swift` | 按用户确认连同「VPN检测」Tab 彻底移除 AKClash 子页视图 |
| `Sources/MoriApp/VPNPageModel.swift` | 按用户确认彻底移除「VPN检测」页模型与后台生命周期 |
| `Sources/MoriApp/VPNPageView.swift` | 按用户确认彻底移除「VPN检测」Tab 外壳与可见性观察器 |
| `scripts/check-nolock.sh` | 按用户确认彻底移除旧 NoLock CLI 包装脚本（实施后需同步从 `AGENTS.md` 命令速查移除候选条目，见交接说明） |
| `Tests/MoriCoreTests/NoLockInspectionTests.swift` | 旧 NoLock 逻辑已彻底移除 |
| `Tests/MoriCoreTests/NoLockNetworkInspectionTests.swift` | 旧 NoLock 网络探测已彻底移除 |
| `Tests/MoriCoreTests/NoLockPageFixtureTests.swift` | 旧 NoLock 页面夹具测试已彻底移除 |
| `Tests/MoriCoreTests/NoLockPageInspectionTests.swift` | 旧 NoLock 页面检测测试已彻底移除 |
| `Tests/MoriCoreTests/VPNPageInspectionTests.swift` | 旧「VPN检测」核心测试已彻底移除 |
| `Tests/MoriAppTests/VPNPageModelTests.swift` | 旧「VPN检测」模型测试已彻底移除 |
| `Tests/MoriAppTests/VPNPagePresentationTests.swift` | 旧「VPN检测」呈现测试已彻底移除，侧栏与新 Tab 呈现断言由 `EnvironmentGatePresentationTests.swift` 承接 |

### 2. 新增文件

| 模块 | 文件路径 | 职责与用户可见位置 |
|---|---|---|
| `MoriCore` | `Sources/MoriCore/AuditModels.swift` | 定义 `CheckID`（22 项）、`CheckDomain`（含预留 `.proxyClient`）、`CheckTier`、`EnforcementPolicy`、`ConfigurableAction`、`CheckStatus`（5 态）、`AuditCheckResult`、`PhysicalNICDNSDetail`、`AuditReport`、`AuditPolicyConfig`（含 `configFingerprint` SHA-256、严格物理网卡 DNS 选项）、`AuditPreset` |
| `MoriCore` | `Sources/MoriCore/RestrictedRegions.swift` | 10 国受限表（`CN/HK/MO/RU/KP/IR/SY/CU/BY/VE`）、离线 APNIC 中国大陆 IPv4 合并连续段二分查找表（`OfflineCNIPv4`）、已知国内 IPv6 DNS 前缀表及统一校验入口 |
| `MoriCore` | `Sources/MoriCore/AuditEvaluator.swift` | 纯函数 L1/L2 规则评估器：输入观测快照与 `MoriSettings`，产出 22 项 `[AuditCheckResult]` 与聚合 `Decision` |
| `MoriCore` | `Sources/MoriCore/AuditSecretStore.swift` | `0o600` 独立密钥存储（`audit-secret.json`），保存自定义 HTTPS 信誉源 API Key；向 `configFingerprint` 仅提供哈希摘要，严禁回显或写入日志/诊断包 |
| `MoriCore` | `Sources/MoriCore/ExitHistoryStore.swift` | 统一本地出口历史存储（`exit-history.json`，保留上限 20 条，UI 展示最近 6 条 24h 去重 + 48h 不同 IP 频次统计；兼容只读迁移旧 `coffee-history.json`） |
| `MoriCore` | `Sources/MoriCore/EgressConsistency.swift` | 多源受控出口回退探针（`www.cloudflare.com` / `1.1.1.1` / `claude.ai` trace）、多目标一致性校验、国内参照出口 IP 采集（仅展示元数据）、Claude 生态可达性与官方服务状态探测 |
| `MoriCore` | `Sources/MoriCore/IPIntelligence.swift` | `IPIntelligenceProvider` 协议与三种实现：`NetCoffeeProvider`、`CustomHTTPSReputationProvider`（`curl --config -` stdin 传 Header、双轮键名归一化、`provider\|ip` 缓存）、`IP2ProxyBinaryReader`（PX1–PX12 只读、限 128 跳）；以及 4 源 ASN + PeeringDB 回退 |
| `MoriCore` | `Sources/MoriCore/STUNProbe.swift` | 纯 Swift BSD UDP Socket RFC 5389 STUN 四源并发探针（国内 `miwifi`/`bilibili` + 国际 `google`/`cloudflare`，单源 2s、总上限 4s，解析 `XOR-MAPPED-ADDRESS` 与 `MAPPED-ADDRESS`） |
| `MoriCore` | `Sources/MoriCore/DNSLeakProbe.swift` | 远端权威 DNS 泄露探测（随机子域 `*.d.ip.net.coffee/pixel.gif` + `/api/dns/result/<token>`，复用 `ProbeHTTP`，并发上限 3、解析器上限 16） |
| `MoriCore` | `Sources/MoriCore/HostEnvironmentInspector.swift` | 纯本地宿主机检查：**多物理网卡 DNS 联合采集**（`networksetup -listnetworkserviceorder` + `-getinfo` + `-getdnsservers` + `scutil --dns` 全局与 `scoped queries` 按 `if_index (enX)` 归属）、活跃物理网卡 IPv6 扫描与全局地址/默认路由、系统时区/Offset、`AppleLocale`、`AppleLanguages` + Claude Desktop 语言、中文字体/VM/GPU 体检、CLI 多份安装冲突与 7 个认证覆盖环境变量键名扫描 |
| `MoriCore` | `Sources/MoriCore/DiagnosticsExporter.swift` | 脱敏诊断导出（输出严格脱敏的 JSON 报告，剔除公网/代理 IP、API Key、凭据、系统偏好原文、原始环境变量值） |
| `MoriCore` | `Sources/MoriCore/GateAuditRunner.swift` | L2 统一调度与绑定 `(configFingerprint, transport, exitIP)` 有界缓存管理器，支持冷启动分层触发、取消传播、部分刷新与强制全量击穿 |
| `MoriApp` | `Sources/MoriApp/BrowserRenderProbe.swift` | 非持久化单实例 `WKWebView` 探针（**剥离 WebRTC**，`<1s` 采集 UA/Client Hints、WebGL 4×4 真实着色器渲染与软渲染器识别、Canvas 2D 校验与 FNV-1a 哈希、时区/语言/音频输出设备/屏幕参数） |
| `MoriApp` | `Sources/MoriApp/EnvironmentGateView.swift` | **用户可见新 Tab「环境门禁检测」**：顶部操作栏（立即全检/取消、隐藏 IP、打开原站、导出脱敏诊断、总状态徽章）+ 出口与信誉摘要条 + 6 大域 22 项可折叠 Checklist（含行内 `阻断/告警/跳过` 切换、物理多网卡逐卡 DNS 展开明细、`.systemHTTPS` 下行内「强制实测 UDP」按钮）+ 出口历史卡片 |
| `Tests` | `Tests/MoriCoreTests/UnifiedGateRuleTests.swift` | 覆盖 22 项规则判定矩阵、10 国受限区、离线 CN CIDR、`ConfigurableAction`（`block/warn/skip`）、配置指纹失效、冷启动分层与缓存策略 |
| `Tests` | `Tests/MoriCoreTests/IPIntelligenceAndLeakTests.swift` | 覆盖 Net.Coffee / 自定义 HTTPS 键名归一化与脱敏 / `IP2PROXY.BIN` 畸形索引保护 / RFC 5389 STUN 编解码 / **多物理网卡 DNS（活跃/未连接/已停用/同端口多服务/DHCP scoped/严格模式）** / 权威 DNS 泄露 / IPv6 网卡解析 / 宿主机指纹与 CLI 环境变量扫描 |
| `Tests` | `Tests/MoriAppTests/EnvironmentGatePresentationTests.swift` | 覆盖 `NSWindow` + OCR 呈现层断言：「环境门禁检测」Tab 导航、22 项渲染、物理多网卡逐卡明细展开、行内切换 `skip/block`、打开原站链接存在、`hideIP` 脱敏、L2 `block` 项阻断启动与解锁验证 |

### 3. 修改文件

| 模块 | 文件路径 | 具体变更 |
|---|---|---|
| `MoriCore` | [Policy.swift](../../../Sources/MoriCore/Policy.swift) | `MoriSettings` 增加 `auditPolicy: AuditPolicyConfig`（向后兼容解码）；`validationError` 拒绝 10 国受限地区；`MoriPolicy` 接入统一评估器产出 L1 实时与 L2 全量门禁决策；`StateStore` 缺失证据清单追加 `"exit-history.json"`（保留 `"coffee-history.json"`） |
| `MoriCore` | [NetworkInspection.swift](../../../Sources/MoriCore/NetworkInspection.swift) | `SystemProxyParser.protectedHosts` 从 4 个域名扩展至 8 个 Claude 核心生态域名 |
| `MoriCore` | [ProbeHTTP.swift](../../../Sources/MoriCore/ProbeHTTP.swift) | 增加可选自定义请求头参数（经 `curl --config -` stdin 传入并转义，用于自定义 HTTPS 信誉源 `X-API-Key`，绝不暴露于进程参数） |
| `MoriCore` | [Inspection.swift](../../../Sources/MoriCore/Inspection.swift) | `ExitInspector` 支持经同一 `transport` 的多源 trace 回退（`www.cloudflare.com` → `1.1.1.1` → `claude.ai`）并返回观测来源 |
| `MoriCore` | [SessionGate.swift](../../../Sources/MoriCore/SessionGate.swift) | `SessionPermit` 绑定 `configFingerprint` 与最终 L2 门禁评估版本，确保 CLI `confirm` 阶段配置变更立即撤销许可 |
| `MoriApp` | [MoriModel.swift](../../../Sources/MoriApp/MoriModel.swift) | 收编原 `CoffeeModel` 职责，持有统一 `auditReport`、`GateAuditRunner`、`BrowserRenderProbe`、`ExitHistoryStore` 与 `AuditSecretStore`；`freshCheck()` 驱动 L2 门禁评估并接入 Desktop/CLI 启动与解锁；扩展 `simulate(_:)` 覆盖受限地区与 L2 可配项阻断演练 |
| `MoriApp` | [Entry.swift](../../../Sources/MoriApp/Entry.swift) | 移除 `CoffeeModel` 与 `VPNPageModel` 实例及退出取消挂钩，仅由单一 `MoriModel` 管理应用生命周期 |
| `MoriApp` | [MoriView.swift](../../../Sources/MoriApp/MoriView.swift) | 侧栏移除 `.coffee` 与 `.vpn`，新增 `.environmentGate`（「环境门禁检测」），形成 5 个 Tab；「保护概览」新增门禁清单健康汇总条与直达入口；「出口与规则」新增门禁策略预设、IP 信誉数据源配置及严格物理网卡 DNS 配置区块（含受限地区输入校验提示） |
| `MoriApp` | [CLIEntry.swift](../../../Sources/MoriApp/CLIEntry.swift) | 在 `execve` 前将脱敏后的当前终端环境键名列表传递给 `SessionGate`（或本地同步校验 `gate.cli_env`），按 `gate.cli_env` 策略告警或阻断 |
| `MoriDiagnostics` | [main.swift](../../../Sources/MoriDiagnostics/main.swift) | 移除 `--coffee`、`--nolock`、`--local-only` 全部旧逻辑，新增 `--audit [--json] [--show-ip]` 运行统一 L1+L2 审计（CLI 退出码：`0`=门禁可放行、`1`=存在阻断 `fail`、`2`=存在阻断 `unknown`）；保留 `--network` / `--list-processes` / `--list-installations` |
| `Scripts` | [prepare-release.py](../../../scripts/prepare-release.py) | `TYPE_PREFIXES` 移除 `"Coffee"` 与 `"NoLock"`，新增 `"Audit"`, `"Gate"`, `"HostEnvironment"`, `"STUN"`, `"IPIntelligence"`, `"OfflineCN"`, `"Restricted"`, `"BrowserRender"`, `"EnvironmentGate"`, `"ExitHistory"`, `"DNSLeak"`, `"EgressConsistency"`, `"DiagnosticsExporter"`；`SENSITIVE` 正则移除已废弃的 `nolock|coffee|noapp` 并按需覆盖新敏感词 |
| `Scripts` | [check-resources.swift](../../../scripts/check-resources.swift) | 移除对 `NoLockNetworkInspector` 的依赖，将 `nolock-retries` 与请求超时压测阶段替换为统一门禁探针（`EgressConsistency` / `STUNProbe` / `GateAuditRunner`）的重试与超时压力测试，保持 8 阶段资源零泄漏覆盖 |
| `Tests` | [ProtectionGateTests.swift](../../../Tests/MoriAppTests/ProtectionGateTests.swift)、[ProtectionIntegrityTests.swift](../../../Tests/MoriCoreTests/ProtectionIntegrityTests.swift)、[StateMigrationTests.swift](../../../Tests/MoriCoreTests/StateMigrationTests.swift)、[NetworkInspectionTests.swift](../../../Tests/MoriCoreTests/NetworkInspectionTests.swift) | 移除 `ProtectionGateTests` 中依赖 `VPNPageTestDriver` 的旧测试并替换为统一门禁出口变更缓存失效测试，出口历史测试迁至 `ExitHistoryStore`；移除 `ProtectionIntegrityTests` 中依赖 `VPNPageCollector` 的旧 `lsof`/`nettop` 测试；`NetworkInspectionTests` 清理局部命名 `akClashSettings` 为通用 `mixedProxySettings`（保留全部私网绕过断言）；`StateMigrationTests` 补充旧 `state.json` / `coffee-history.json` 兼容升级与受限国 `needsRepair` 测试 |

### 4. 存量兼容与回滚方案

- **数据兼容**：旧版 `state.json` 缺少 `auditPolicy` 时默认补齐；旧版 `coffee-history.json` 只读迁移至 `exit-history.json` 不删原件；若旧配置含受限国，进入 `needsRepair` 并通过 `StateWriter.save(..., preservingOriginal: true)` 硬链接保留原 `state.before-repair-*` 文件。
- **回滚**：所有代码变更均在 Git 版本控制下；因 `MoriSettings` 向后兼容且不破坏旧历史与锁文件格式，回滚至旧版二进制只需还原旧 `state.json` 备份（或旧版忽略新增未知 JSON 键直接解码核心字段）。

---

## 实现说明

### 1. 22 项全量统一 Checklist 规格（6 大域）

#### 域 1：网络路径与接管安全（2 项）

| ID | 名称 | 层级 | 处置 | 采样策略 | 检测实现与判定条件 |
|---|---|---|---|---|---|
| `net.transport` | 代理 / 隧道路径与绕过规则安全 | L1 | Hard | 每次现采（2s） | `SCDynamicStoreCopyProxies` 拒 PAC / 仅 SOCKS / 仅 HTTP / 按网卡冲突；`ExceptionsList` 沿用严格私网段校验；`CFNetworkCopyProxiesForURL` 核验 8 个核心域（`claude.ai`、`claude.com`、`api.anthropic.com`、`anthropic.com`、`claudeusercontent.com`、`platform.claude.com`、`challenges.cloudflare.com`、`www.cloudflare.com`）；HTTPS 代理验 TCP 可达，无系统代理验 `1.1.1.1`/`8.8.8.8` 路由全经在线隧道网卡。`ECONNREFUSED` 或非隧道完整路由 → `fail`；PAC/超时/路由变化 → `unknown` |
| `net.path_stability` | 保护期间路径稳定性 | L1 | Hard | 每次现采（2s） | 比对当前 `NetworkTransport` 与 `lastConfirmedTransport`：系统代理端点改变或代理↔隧道模式互切 → `fail`（触发急停锁定）；仅隧道网卡编号变化 → 作废出口缓存并重检，不判 `fail` |

#### 域 2：出口合规、一致性与生态可用性（6 项）

| ID | 名称 | 层级 | 处置 | 采样策略 | 检测实现与判定条件 |
|---|---|---|---|---|---|
| `egress.country` | 主出口可达与目标地区匹配 | L1 | Hard | 每次现采（10s / L2） | 经已确认 `transport` 请求 `www.cloudflare.com/cdn-cgi/trace`，失败依次回退 `1.1.1.1/cdn-cgi/trace`、`claude.ai/cdn-cgi/trace`；严格校验公网 IP 与 25s 单调新鲜度。`country != settings.country` → `fail`；超时/格式无效 → `unknown` |
| `egress.restricted` | 10 国受限地区硬阻断 | L1 | Hard | 每次现采（零额外网络） | 离线二分查询内置 APNIC CN IPv4 合并段（`OfflineCNIPv4`）+ 出口国家码比对 10 国受限表（`CN/HK/MO/RU/KP/IR/SY/CU/BY/VE`）。命中任一 → `fail`（立即急停锁定）；出口未知 → `unknown` |
| `egress.ip_pin` | 指定出口 IP 严格匹配 | L1 | Hard | 每次现采（10s / L2） | 未启用 `pinEnabled` → `pass`（标注未启用固定 IP）；启用后与规范化出口 IP 严格比对，不一致 → `fail`（立即急停锁定）；出口未知 → `unknown` |
| `egress.consistency` | 多目标出口一致性 | L2 | Hard | 每次 L2 现采 | 经同一 `transport` 并发请求 `claude.ai/cdn-cgi/trace` 与 `1.1.1.1/cdn-cgi/trace`；并异步采集国内参照 IP（`2026.ip138.com` / `my.ip.cn`，仅写入 `metadata["domesticIP"]` 展示，不影响状态）。`claude.ai` 出口命中 10 国受限区或 `country != settings.country` → `fail`；两路均合规但 IP 不一致 → 默认 `warn`（若开启 `requireExactMultiTargetIP` 则升 `fail`）；核心 trace 超时 → `unknown` |
| `egress.ip_churn` | 出口 IP 变化与 48h 抖动监测 | L2 | Configurable（默认 `warn`） | 本地现采 | 读取并更新 `exit-history.json`（单文件上限 32 KiB、最多 20 条记录；UI 展示最近 6 条且 24h 去重）。统计最近 48h 内不同公网 IP 数量：首次记录或未变化且 48h `< 3` → `pass`；较上次 IP 变化或 48h `≥ 3` 个不同 IP → `warn`；出口未知 → `unknown` |
| `egress.ecosystem` | Claude 生态可达性与服务状态 | L2 | Configurable（默认 `warn`） | 绑定缓存（TTL 3m） | 经 `transport` 并发探测 `claude.ai/cdn-cgi/trace`、`api.anthropic.com/v1/models`、`www.anthropic.com/cdn-cgi/trace`（记录 HTTP 码与毫秒延迟，任何合法 TLS+HTTP 响应均视为网络可达，不代表账号授权）+ 官方服务状态 `/claude/status.json`。任一核心端点连接/TLS 失败 → `fail`；延迟 `≥ 500ms` 或官方状态非 `none` → `warn`；全部 `< 500ms` 且正常 → `pass` |

#### 域 3：IP 信誉与网络画像（3 项 · 共享同一次 Provider 查询与缓存）

| ID | 名称 | 层级 | 处置 | 采样策略 | 检测实现与判定条件 |
|---|---|---|---|---|---|
| `ip.trust_score` | IP 纯净度 / 信任评分 | L2 | Configurable（默认 `warn`） | 绑定缓存（TTL 10m / `cacheDays`） | 读取当前启用 `IPIntelligenceProvider` 的归一化分值：10 国受限区强制显示 0 分并判 `fail`；Net.Coffee 规则（`≥80 pass`、`25..<80 warn`、`<25 fail`）；自定义 HTTPS 源规则（配置 `threshold > 0` 且 `riskScore >= threshold` → `fail`，否则 `pass`）；Provider 关闭、未提供分值或探测失败 → `unknown` |
| `ip.risk_flags` | IP 代理 / 滥用 / 黑名单标记 | L2 | Configurable（默认 `warn`） | 共享缓存 | 归一化 `isVPN`、`isProxy`、`isTor`、`isCrawler`、`isAbuser`、`blacklistCount`（自定义源采用先精确键后后缀键两轮匹配）：任一布尔标记为 `true` 或 `blacklistCount >= 1` → `fail`；关键标记全部显式为 `false`/0 → `pass`；任一关键字段缺失或源不可用 → `unknown`（绝不当干净） |
| `ip.network_type` | IP 住宅 / 机房属性与 ASN 画像 | L2 | Configurable（默认 `warn`） | 共享缓存 | 优先取主 Provider 的 `isResidential` / `isDatacenter` / `asn` / `organization` / `cidr`；缺失时可选经 `transport` 回退 4 源 ASN（`ipinfo.io` → `ipapi.co` → `api.ip.sb` → `ipwho.is`，单源 6s）+ PeeringDB（`info_type == "Cable/DSL/ISP"`）。确认住宅/ISP → `pass`；机房/数据中心 → `warn`（永不判 `fail`）；未取得 → `unknown` |

#### 域 4：协议与旁路防泄露（4 项 · 感知 `NetworkTransport` 与多物理网卡）

| ID | 名称 | 层级 | 处置 | 采样策略 | 检测实现与判定条件 |
|---|---|---|---|---|---|
| `leak.ipv6` | IPv6 旁路防护 | L2 | Configurable（默认 `warn`） | 本地现采 | ① `networksetup -listallnetworkservices` + `-getinfo` 扫描所有活跃物理网络服务（有 IP/Router 即活跃；离线时回退 Wi-Fi/以太网并排除桥接/蓝牙/FireWire/iPhone；未识别到服务时 fail-closed 判 `unknown`）；② 检查 `ifconfig` 全局单播 IPv6 地址（`2000::/3`）及 `route -n get -inet6 2606:4700:4700::1111` 是否走非隧道网卡。所有活跃物理服务均 `IPv6: off` 且无非隧道全局 IPv6 路由 → `pass`；存在开启或直连路由 → `fail` |
| `leak.nic_dns` | 物理网卡 DNS 安全（多网卡） | L2 | Configurable（默认 `warn`） | 本地现采（`<50ms`，零外网） | 三源联合采集全部物理网卡（支持多网卡与同端口多服务）：① `networksetup -listnetworkserviceorder` 识别物理网卡（`Ethernet`/`Wi-Fi`/`LAN`/`USB`/`Thunderbolt`，匹配 `^en[0-9]+$`，排除 `Bridge`/`Bluetooth`/`FireWire`/`iPhone`/`iPad`/`utun`，保留优先级与停用 `*` 标志）；② `networksetup -getinfo` + `-getdnsservers` 判定每块卡为**活跃 / 未连接 / 已停用**及**静态 DNS / DHCP 自动获取**；③ `scutil --dns` 解析全局及 `scoped queries`，按 `if_index (enX)` 关联每块卡的实时 DHCP 下发 DNS 与非预期 supplemental resolver。<br>• **单解析器分级**：命中 `OfflineCNIPv4`（全量国内运营商 + 公共 DNS）或国内已知 IPv6 DNS（如 `2400:3200::*` / `2402:4e00::*` / `240c::*`）→ `fail`；局域网/路由器私网 DNS（RFC1918 / `fe80::/10` / `fc00::/7`）或活跃卡公网 IPv6 DNS → 默认 `warn`（开启可选「严格物理网卡 DNS」开关后升 `fail`，并可选校验自定义允许 DNS 列表）；境外非受限公网 DNS 或健康 `net.transport` 下的 `127.0.0.1`/`::1`/`198.18.0.0/15` → `pass`。<br>• **多网卡聚合**：任一**活跃**物理网卡命中 `fail` → 整项 `fail`；无活跃卡 `fail` 但存在活跃卡私网路由器 DHCP DNS / 公网 IPv6 DNS，或**未连接但未停用**的备用物理网卡为 DHCP / 静态国内 DNS → `warn`；**已停用（`*`）**网卡仅展示不告警；全部活跃卡安全且无备用卡隐患 → `pass`；读取失败或未识别出物理网卡 → `unknown`（fail-closed）。逐卡明细写入结构化字段供 UI 展开展示 |
| `leak.dns` | 真实 DNS 出口防泄露 | L2 | Configurable（默认 `warn`） | 绑定缓存（TTL 10m） | 权威出口层经 `transport` 触发 2 次随机子域请求（`*.d.ip.net.coffee/pixel.gif`），等待 1.5s 后查询 `/api/dns/result/<token>`（最多 2 轮，解析器上限 16，GeoIP 并发上限 3）。出口非受限区但实际递归 DNS 归属 10 国受限区 → `fail`；解析器地理不全或返回空列表（明确说明“未返回解析器 ≠ 证明零泄露”，不标绿）→ `warn`；全部递归 DNS 归属非受限区 → `pass`；探测失败 → `unknown` |
| `leak.webrtc_udp` | WebRTC / UDP 防泄露 | L2 | Configurable（默认 `warn`） | 绑定缓存（TTL 10m） | 原生 Swift BSD UDP Socket 并发发送 RFC 5389 Binding Request（Magic Cookie `0x2112A442` + 12B 随机 TxnID）至 4 源（`stun.miwifi.com:3478`、`stun.chat.bilibili.com:3478`、`stun.l.google.com:19302`、`stun.cloudflare.com:3478`，单源 2s、总上限 4s），解析 `XOR-MAPPED-ADDRESS` 与 `MAPPED-ADDRESS` 提取全部公网 IPv4/IPv6。<br>• `.tunnel` 模式自动探测：任一返回公网 IP `!= claudeIP` → `fail`；全部返回 IP `== claudeIP` → `pass`；全部无响应 → `warn`（不把无响应当零暴露；若用户显式启用“节点已禁用 UDP 策略”则标注并判 `pass`）。<br>• `.systemHTTPS` 模式（已确认方案 A）：默认不盲发直连包、直接判 `warn` 提示 HTTPS 代理不接管 UDP，行内提供「强制实测 UDP」手动触发实测 |

#### 域 5：系统与浏览器环境指纹审计（4 项）

| ID | 名称 | 层级 | 处置 | 采样策略 | 检测实现与判定条件 |
|---|---|---|---|---|---|
| `fp.timezone` | 系统与运行环境时区一致性 | L2 | Configurable（默认 `warn`） | 系统现采 + WebKit 交叉缓存 | 读取 `TimeZone.current.identifier`、`readlink /etc/localtime`、`secondsFromGMT`，并与 `BrowserRenderProbe` 返回的 `Intl.DateTimeFormat().resolvedOptions().timeZone` 交叉校验；对照出口实际时区（优先取 Provider 返回时区，否则按目标国代表时区表估算，容差 `±60min`）。命中 `Asia/Shanghai`/`Asia/Urumqi` 或系统与浏览器时区不一致 → `fail`；偏移 `> 60min` → `warn`；一致 → `pass` |
| `fp.locale_lang` | 系统地区、语言与 Claude 客户端语言 | L2 | Configurable（默认 `warn`） | 系统现采 + WebKit 交叉缓存 | 读取 `defaults read -g AppleLocale`、系统首选 `AppleLanguages`、`defaults read com.anthropic.claudefordesktop AppleLanguages`（桌面端专属覆盖，未设置则回退系统语言），以及 WebKit `navigator.languages`，对照 43+ 国语言映射表。Claude 客户端或系统主语言命中 `zh-Hans`/`zh-CN` 或与目标国不符 → `warn`（配为 `block` 时阻断）；全部符合目标国语言 → `pass` |
| `fp.host_device` | 宿主机环境特征（字体 / VM / GPU） | L2 | Configurable（默认 `warn`） | 绑定缓存（TTL 30m） | ① 扫描 `/Library/Fonts` 与 `~/Library/Fonts` 文件名（匹配 `simsun\|simhei\|simkai\|simfang\|msyh\|msjh\|dengxian\|wqy\|fzshu\|fzkai\|fzhei\|fangsong`）；② 读取 `sysctl kern.hv_vmm_present` 与 `system_profiler SPDisplaysDataType`（GPU 型号、分辨率存入 `metadata`，识别 `Virtual\|VMware\|Parallels\|VirtualBox\|SwiftShader\|llvmpipe`）。检出虚拟化特征或中文字体包 → `warn`；物理机且无命中 → `pass` |
| `fp.browser_render` | 浏览器 / WebView 渲染与 UA 指纹 | L2 | Configurable（默认 `warn`） | 绑定缓存（TTL 30m，并发=1） | 单实例非持久化 `WKWebView`（**无 WebRTC**，超时 8s，实测 `<1s`）：① 采集 UA、Platform、Cookie、DNT、Touch、Screen/DPR、Audio 输出设备列表与 `userAgentData`（若可用）一致性；② 4×4 WebGL 着色器绘制 `#115dc9` 并 `readPixels`（±2 容差）校验，读取 `UNMASKED_VENDOR_WEBGL` / `UNMASKED_RENDERER_WEBGL` 识别软渲染器（`swiftshader\|llvmpipe\|softpipe\|virtio\|paravirtual`）并算 WebGL 哈希；③ 96×32 Canvas 2D 绘制并校验像素与 FNV-1a 哈希，详情全部入 `metadata`。软渲染器 / 绘制异常 / UA 矛盾 → `warn`；正常 → `pass`；WebKit 初始化失败 → `unknown` |

#### 域 6：进程、门禁与 CLI 运行卫生（3 项）

| ID | 名称 | 层级 | 处置 | 采样策略 | 检测实现与判定条件 |
|---|---|---|---|---|---|
| `gate.process_integrity` | 受保护进程与安装入口完整性 | L1 | Hard | 每次现采（2s） | 沿用 `ProcessInspector` + `InstallationDiscovery`：完整进程枚举、内核微秒启动时间、未核实候选闭环、安装目录完整。存在未核实候选或枚举/目录不完整 → `unknown`（L2 阻断，L1 不误急停）；完整核实 → `pass` |
| `gate.state_permit` | 守护状态、写入权与配置指纹闭环 | L1 | Hard | 每次现采（2s + `SessionGate`） | 沿用独占 `StateWriter` 锁、`SessionGate` 双向 UID 与可执行路径核验、单调时钟有效期，**新增 `SessionPermit.configFingerprint == currentFingerprint` 强核对**。无写入权 / `needsRepair` / 已锁定 / 指纹漂移 → `fail` |
| `gate.cli_env` | CLI 安装冲突与环境变量卫生 | L2 | Configurable（默认 `warn`） | 每次现采（零网络） | ① 复用 `InstallationDiscovery` 检测是否存在 ≥ 2 处不同真实路径的 Claude Code CLI 安装（多版本冲突）；② 扫描终端环境变量键名是否存在 7 个认证/端点覆盖键（`ANTHROPIC_API_KEY`、`ANTHROPIC_AUTH_TOKEN`、`CLAUDE_CODE_OAUTH_TOKEN`、`ANTHROPIC_BASE_URL`、`CLAUDE_CODE_USE_BEDROCK`、`CLAUDE_CODE_USE_VERTEX`、`CLAUDE_CODE_USE_FOUNDRY`），**只输出变量名，严禁读取或记录变量值**。命中多安装冲突或覆盖变量 → `warn`（设为 `block` 时阻断 CLI 受管启动）；干净 → `pass` |

### 2. 聚合判定规则（`AuditEvaluator` 纯函数）

1. **L1 实时守卫判定（驱动急停与锁定）**：
   - 仅消费 7 项 L1 Hard 检查结果。
   - 任一 `.fail` → `Decision.trip(firstFailSummary)`（启用保护时立即急停受保护进程 + 持久化锁定）。
   - 无 `.fail` 且任一 `.unknown` → `Decision.wait(firstUnknownSummary)`（运行中保留进程不急停，阻止新启动）。
   - 全部 `.pass` / `.warn` → 若存在出口 IP 变动提醒返回 `.warn(...)`，否则 `.allow`。
2. **L2 门禁判定（驱动启动 Desktop / CLI / `SessionGate` / 手动解锁）**：
   - 消费全部 22 项结果（先验 L1 7 项，再验 L2 15 项）：
     - 8 项 `Hard` 中任一为 `.fail` 或 `.unknown` → 阻断放行（L1 `.fail` 为 `.trip`，其余为 `.wait`）。
     - 14 项 `Configurable` 中，`action == .block` 且状态为 `.fail` 或 `.unknown` → 阻断放行（返回 `.wait`，**绝不转为 `.trip` 急停**）。
     - `action == .warn` 的项无论返回何状态均不阻断放行；若存在非 `.pass` 结果，总决策降级为 `.warn` 以在 UI 显式提醒。
     - `action == .skip` 的项跳过执行、状态固定 `.skip`，不阻断放行。
3. **冷启动分层触发与超时预算（保障 `SessionGate` 30s 窗口）**：
   - **应用冷启动（已确认方案 A）**：自动执行 L1 实时守卫 + 全部本机零耗时 L2 项（含 `leak.nic_dns`、`leak.ipv6`、系统 `fp.timezone`、`fp.locale_lang`、`egress.ip_churn`、`gate.cli_env`）+ 基础出口；重量级外探与 WebKit 项（IP 信誉/ASN、权威 DNS、UDP STUN、生态可达性、字体/VM、`fp.browser_render`）在首次进入「环境门禁检测」Tab、点击「立即全检」或首次受管启动/解锁时自动触发并进入绑定缓存。
   - L2 `freshCheck` 内部并发运行本机零耗时项、多目标 trace、缓存未命中的网络重探针与 WebKit 探针，单探针严格超时（trace 5–8s、STUN 4s、DNS 6s、信誉 Provider 10s、WebKit 8s），整轮 L2 总等待上限 `18s`；超过上限仍未返回的项立即取消子任务并按 `.unknown` 落入 `AuditEvaluator` 判定（确保 `SessionGate` 30s 套接字永不死等）。

### 3. 安全、隐私与脱敏约束

- **密钥隔离**：自定义 HTTPS 信誉源 API Key 仅存放在 `0o600` 的 `audit-secret.json`（与 `state.json` 同目录 `0o700`）；仅经 `curl --config -` 的 stdin `header = "X-API-Key: ..."` 发送；永不出现在命令行参数、URL query、日志、`AuditReport`、`mori-diagnostics` 或诊断导出中；UI 仅显示「已配置」占位符，修改 URL 未重填 Key 时不复用旧 Key（防密钥泄露到新域名）。
- **脱敏诊断导出**：`DiagnosticsExporter` 仅导出应用版本、macOS 版本、规则配置摘要（剔除 API Key 与自定义本地路径原文）、22 项检查状态与脱敏摘要（正则擦除公网 IPv4/IPv6 与 CIDR）及事件计数；不导出原始 `state.json`、系统偏好文件或任何凭据。
- **离线 CN CIDR 构建约束**：`RestrictedRegions.swift` 中的合并段来源于公开 APNIC 分配表（参考 `Claude-Cage/internal/exitpolicy/data/mainland-ipv4.txt` 合并相邻段后的只读 `[ClosedRange<UInt32>]` 常量），零运行时外部下载。

### 4. 独立 Review 需求

- **是否需要独立 Review**：**需要**（在 `ak-dev` 完成后、`ak-ship` 前执行 `ak-code-review`）。
- **理由**：同时命中四项触发条件——① 跨模块/跨层改动（`MoriCore`、`MoriApp`、`MoriDiagnostics`、`scripts/prepare-release.py`、`scripts/check-resources.swift`）；② 变更持久数据模型与向后兼容契约（`MoriSettings`、`exit-history.json`、`audit-secret.json`）；③ 涉及门禁、急停、密钥与安全边界高风险逻辑；④ 大范围清理旧 `Coffee*` 与「VPN检测」（NoLock / AKClash）模块并重写核心页面。

---

## 验收标准

> 遵循用户可见能力验收口径：核心数据/逻辑产出与 UI/CLI 呈现层结果分别列项，均可独立验证并映射到「变更范围」与「验证计划」。

### A. 核心引擎、数据契约与规则验收（`MoriCore`）

1. **AC-01（2×2 架构与 5 态语义）**：给定 22 项检查输入，`AuditEvaluator` 仅产出 `pass/warn/fail/unknown/skip` 五种状态；任何将 `Hard` 项（8 项）配置为 `skip` 或 `warn` 的序列化输入在解码/校验阶段被拒绝或强制纠正为 `Hard`。
2. **AC-02（10 国受限地区硬阻断）**：
   - 将 `MoriSettings.country` 设为 10 国任一（如 `CN`、`HK`、`RU`），`validationError` 返回非空中文错误并拒绝保存。
   - 运行态收到 10 国任一国家码，或收到落在离线 CN IPv4 CIDR 内的公网 IP（即便 trace 国家码异常/非 CN），`egress.restricted` 均判 `fail` 且 L1 返回 `Decision.trip`。
3. **AC-03（L1 急停边界与 L2 阻断边界分离）**：将任意 `Configurable` 项（如 `ip.trust_score`、`leak.nic_dns` 或 `leak.ipv6`）设为 `block` 并模拟其返回 `fail` 或 `unknown` 时，L2 门禁返回 `Decision.wait`（阻止启动与解锁），但 L1 实时评估仍返回允许/非急停，**不会触发运行中进程急停**。
4. **AC-04（`skip` 真跳过与 `unknown` 诚实性）**：将 `ip.trust_score`、`leak.nic_dns`、`leak.dns`、`leak.webrtc_udp` 设为 `skip` 后执行 L2 检查，对应探针调用次数必须严格为 `0` 且状态为 `.skip`；将信誉源返回缺字段 JSON 或 STUN 返回零候选（未启用拒绝策略）时，状态必须为 `.unknown` 或 `.warn`，**绝不为 `.pass`**。
5. **AC-05（配置指纹、冷启动分层与绑定缓存失效）**：应用冷启动仅执行 L1 + 本机零耗时 L2 + 基础出口，不自动调用第三方信誉/权威 DNS/STUN/WebKit；首次进入「环境门禁检测」或执行受管启动后，相同 `(configFingerprint, transport, exitIP)` 在 TTL 内重复执行 L2 检查时重探针命中缓存（调用次数保持 1）；修改任一策略、切换代理路径、改变出口 IP 或收到 `didWake` 后，缓存立即失效并在下一次检查重新采集。
6. **AC-06（多目标出口一致性）**：当 `1.1.1.1` trace 返回目标国 `JP` 但 `claude.ai` trace 返回 `CN` 或 `US` 时，`egress.consistency` 判 `fail` 并阻断 L2 启动；当两路均返回 `JP` 但 IP 不同时，默认判 `warn` 放行，开启 `requireExactMultiTargetIP` 后判 `fail` 阻断。
7. **AC-07（全套 IP 信誉 Provider 与密钥安全）**：
   - `NetCoffeeProvider` 正确解析风险分与 5 项标记；
   - `CustomHTTPSReputationProvider` 拒绝非 `https://` URL，两轮键名归一化正确识别 `fraud_score` / `residential_proxy` / `abuse_confidence_score`，API Key 仅经 stdin 配置传给 `curl`，绝不出现在 `AuditReport` 或 `DiagnosticsExporter` 输出中；
   - `IP2ProxyBinaryReader` 正确解析合法测试夹具并在畸形循环索引夹具上于 128 跳内安全返回错误不挂死。
8. **AC-08（协议防泄露、多物理网卡 DNS 与宿主机指纹解析）**：
   - **多物理网卡 DNS（`leak.nic_dns`）**：在包含 `Wi-Fi (en0)` + `USB LAN (en7)` + `Thunderbolt Ethernet (en5)`（含活跃 / 未连接 / 已停用与同端口多服务）的夹具中，任一活跃物理网卡静态或 `scutil --dns` scoped DHCP DNS 命中 `OfflineCNIPv4`（如 `202.96.128.86` 或 `223.5.5.5`）或国内 IPv6 DNS 时判 `fail`；活跃卡使用路由器私网 DNS（如 `192.168.1.1`）或未连接启用备用卡为 DHCP 时默认判 `warn`（开启严格物理网卡 DNS 开关后活跃私网 DNS 升 `fail`）；已停用网卡不触发告警；读取失败或无物理网卡时判 `unknown`；
   - `STUNProbe` 正确编解码 RFC 5389 `XOR-MAPPED-ADDRESS` 与 `MAPPED-ADDRESS`，且在总超时内退出不泄漏 socket FD；`.systemHTTPS` 模式下默认不发直连 UDP 包并判 `warn`，手动强制探测时才发包；
   - `HostEnvironmentInspector` 正确筛选活跃物理网卡 IPv6 状态、检出中文字体与虚拟机标志、检出 7 个 CLI 认证环境变量键名且输出中不含变量值。
9. **AC-09（存量数据向后兼容）**：读取不含 `auditPolicy` 的旧版 `state.json` 成功加载且保留原锁定状态；读取 `country: "HK"` 的旧版 `state.json` 触发 `needsRepair` 且通过硬链接保留原始文件；仅有 `coffee-history.json` 而缺少 `state.json` 时 `StateStore.load()` 仍抛出 `StateStoreError.missing`。

### B. 用户可见界面与交互验收（`MoriApp` & `MoriDiagnostics`）

10. **AC-10（侧栏 5 Tab 与旧 Coffee / VPN / NoLock / AKClash 彻底清理）**：打开主窗口后，侧栏仅显示「保护概览」「环境门禁检测」「出口与规则」「保护测试」「事件记录」共 **5 个 Tab**，**不再出现「Coffee检测」或「VPN检测」**；全仓生产源码、脚本、测试与构建产物中不再包含 `Coffee*`、`NoLock*`、`AKClashView`、`VPNPage*`、`scripts/check-nolock.sh`、`--coffee`、`--nolock` 残留。
11. **AC-11（「环境门禁检测」Tab 完整渲染与交互）**：用户在侧栏点击「环境门禁检测」，主区域可见：
    - 顶部「立即全检」「隐藏 IP」「打开原站」「导出脱敏诊断」控件与总状态徽章；
    - 6 大域分组下的全部 22 项 checklist（含 L1/L2 与硬门禁/可配状态标签），展开「物理网卡 DNS 安全（多网卡）」可见全部已检出物理网卡的逐卡状态、静态/实时 DNS 与单卡判定；`.systemHTTPS` 模式下「WebRTC / UDP 防泄露」行内可见「强制实测 UDP」按钮；
    - 对任意 `Configurable` 项在行内切换为「跳过」后，该行立即显示灰色「已跳过」且重检不触发对应探针；切换为「阻断」且该项失败时，返回「保护概览」点击启动或解锁被明确阻止并提示对应原因；
    - 勾选「隐藏 IP」后，出口卡片、详情与历史记录中的公网 IP 均被掩码为 `••••••••`。
12. **AC-12（「保护概览」门禁汇总与「出口与规则」配置）**：在「保护概览」可见门禁健康汇总（硬门禁通过数与可配项状态），点击可直达「环境门禁检测」；在「出口与规则」输入 `CN` 或 `HK` 时立即展示受限地区错误且「保存并重新检查」按钮禁用；可切换门禁预设、开启严格物理网卡 DNS 选项及配置 IP 信誉数据源（Net.Coffee / 自定义 HTTPS / 本地 `IP2PROXY.BIN` / 关闭）。
13. **AC-13（CLI 诊断、压测脚本与发布构建）**：运行 `mori-diagnostics --audit --json` 输出合法 JSON（含全部 22 项状态及物理多网卡明细、默认隐藏公网 IP，无 API Key 泄露）；`mori-diagnostics --help` 不再包含 `--coffee` / `--nolock`；`bash scripts/verify-resources.sh 1000`、`bash scripts/verify-protection.sh` 与 `bash scripts/build-app.sh` 均通过（无未混淆敏感标记泄漏）。

---

## 验证计划

以下均为本仓库真实可执行命令，须在 `ak-dev` 阶段按顺序跑通并记录结果：

| 阶段 | 命令 | 覆盖验收项与预期信号 |
|---|---|---|
| 编译与类型检查 | `swift build --disable-sandbox` | 全模块（`MoriCore` / `MoriApp` / `MoriDiagnostics`）零错误、零未清理 `Coffee*` / `NoLock*` / `VPNPage*` / `AKClash*` 引用 |
| 聚焦核心单测 | `swift test --disable-sandbox --filter UnifiedGateRuleTests` | AC-01 ~ AC-06 全部通过；含先失败负向断言验证 `Hard` 不可跳过、10 国受限必阻断、`skip` 调用计数为 0 |
| 聚焦探针与协议单测 | `swift test --disable-sandbox --filter IPIntelligenceAndLeakTests` | AC-07 ~ AC-08 全部通过；验证 Net.Coffee / 自定义 HTTPS / `IP2PROXY.BIN` / **多物理网卡 DNS** / STUN / 权威 DNS / IPv6 / 宿主机指纹与脱敏导出 |
| 聚焦迁移与门禁单测 | `swift test --disable-sandbox --filter "StateMigrationTests\|ProtectionGateTests\|ProtectionIntegrityTests"` | AC-09 与门禁持久化/解锁/历史去重/核心保护回归全绿 |
| 聚焦 UI 呈现层测试 | `swift test --disable-sandbox --filter EnvironmentGatePresentationTests` | AC-10 ~ AC-12 通过真实 `NSWindow` + `NSHostingView` + Vision OCR 断言实际渲染 5 个侧栏 Tab（无「Coffee检测」「VPN检测」）、22 项展示、物理多网卡逐卡明细、行内策略切换、「打开原站」存在、隐藏 IP 与阻断交互 |
| 全量测试套件 | `swift test --disable-sandbox` | `MoriCoreTests` + `MoriAppTests` 100% 通过 |
| 专项脚本回归 | `bash scripts/verify-discovery.sh`、`bash scripts/verify-protection.sh`、`bash scripts/verify-resources.sh 1000` | 进程/安装发现 34/34 通过；发布混淆转换与 Release 全量测试通过；8 阶段压力测试（含新门禁探针重试与超时）资源无泄漏 |
| 打包与发布产物校验 | `bash scripts/build-app.sh` | 构建 `dist/Mori.app` 且内嵌 `python3 scripts/verify-release.py dist/Mori.app` 通过（无明文敏感标记、Hardened Runtime 有效） |
| 过期引用与格式核对 | `git diff --check` + `grep -rn -iE "CoffeeView\|CoffeeModel\|NoLock\|AKClash\|VPNPage\|--coffee\|--nolock" Sources/ Tests/ scripts/` | 零空白/格式问题，且 `Sources/`、`Tests/`、`scripts/` 中无旧 Coffee / NoLock / AKClash / VPNPage 残留 |

---

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-02 | `swift build --disable-sandbox` | PASS | 全模块（`MoriCore` / `MoriApp` / `MoriDiagnostics`）零警告零错误编译通过 |
| 2026-12-02 | `swift test --disable-sandbox` | PASS | 全量测试 127/127 通过（`MoriCoreTests` 110/110 含 `UnifiedGateRuleTests` 9/9、`IPIntelligenceAndLeakTests` 13/13、`StateMigrationTests` 9/9、`ProtectionIntegrityTests` 9/9；`MoriAppTests` 17/17 含 `ProtectionGateTests` 12/12、`EnvironmentGatePresentationTests` 2/2、`MoriModelLifecycleTests` 3/3） |
| 2026-12-02 | `.build/debug/mori-diagnostics --help` / `--audit --json` / `--audit --json --show-ip` | PASS | AC-13 帮助文案无 `--coffee`/`--nolock`；`--audit --json` 与 `--show-ip` 输出统一 12 字段脱敏 JSON schema（22 项 + 物理网卡明细，绝不泄露密钥/Bearer token） |
| 2026-12-02 | `bash scripts/verify-discovery.sh` | PASS | 34/34 安装与进程发现回归通过 |
| 2026-12-02 | `bash scripts/verify-protection.sh` | PASS | 混淆转换（95 类型名 / 433 字面量 / 382 片段）与 Release 全量测试 127/127 通过 |
| 2026-12-02 | `bash scripts/verify-resources.sh 1000` | PASS | 8 阶段压力测试（含 `gate-probes` 新门禁探针与超时压测、100 轮 `MoriModel` 生命周期）Mach 端口（51）/ FD（5）/ 内存（9.36 MiB）平稳无泄漏 |
| 2026-12-02 | `bash scripts/build-app.sh` | PASS | 成功构建 `dist/Mori.app` 且内嵌 `verify-release.py`（身份、敏感标记脱敏、Hardened Runtime 签名、包结构）通过 |
| 2026-12-02 | `git diff --check` + `grep -rn -iE "CoffeeView\|CoffeeModel\|NoLock\|AKClash\|VPNPage\|--coffee\|--nolock" Sources/ Tests/ scripts/` | PASS | 零空白/格式问题，生产源码、测试与脚本中无旧模块残留 |
| 2026-12-02 | 独立 Code Review（`ak-code-review` 27/27 文件 100% 覆盖，Round 1 修复 + Round 2 复核） | PASS | Round 1 发现的 1 Critical / 3 High / 6 Medium / 2 Low 全部修复并补齐 11 项回归测试，Round 2 独立复核结论 `READY TO SHIP` |

---

## 变更日志

- **2026-12-02（Rev 4 · 已完成）**：完成统一门禁引擎 22 项规则、新「环境门禁检测」Tab、旧 Coffee/VPN（NoLock/AKClash）模块彻底删除及独立 Code Review 两轮闭环修复（127/127 单测与全部发布/资源压测通过），文档状态更新为「已完成」。

- **2026-12-02（Rev 3）**：按用户补充需求并经确认，连同整个「VPN检测」Tab（NoLock + AKClash）及全部 `NoLock*` / `AKClashView` / `VPNPage*` 源码、测试、`scripts/check-nolock.sh`、`--nolock` CLI 入口一并纳入彻底删除范围；侧栏精简为 5 个 Tab；同步更新 `scripts/check-resources.swift`、`scripts/prepare-release.py`、验收标准与验证计划。
- **2026-12-02（Rev 2）**：新增独立检查项 `leak.nic_dns`（物理网卡 DNS 安全 · 多网卡，联合 `networksetup` 静态 + `scutil --dns` scoped 实时 + `OfflineCNIPv4`，支持多网卡与可选严格模式），总 Checklist 升级为 6 大域 22 项（8 Hard + 14 Configurable）；确认冷启动分层探测（方案 A）与 `.systemHTTPS` 模式 STUN 防盲发策略（方案 A），全部未决项清零。
- **2026-12-02（Rev 1）**：初稿创建（需求 ID `261202-00g`），整合 Mori 内置门禁、Mori Coffee、Claude-Cage、claude-switcher 四套规则为 2×2 全局统一门禁与 6 大域 21 项 checklist，明确移除「Coffee检测」、新增「环境门禁检测」Tab 与 10 国受限硬阻断，保留 NoLock/AKClash 现状。

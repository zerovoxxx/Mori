# 进程识别与安装发现的外部/网络卷隔离与防漏检优化

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261205-6cj |
> | 文档状态 | 待实施 |
> | 发布版本 | 未定 |
> | 创建日期 | 2026-12-05 |
> | 最后更新 | 2026-12-05 |
> | 作者 | zerovoxxx |
> | 关联文档 | [全局统一门禁检测规则与环境指纹审计](261202-00g_UnifiedEnvironmentGate_SPEC.md)、[统一阻断机制与四档频率策略重构](261204-db6_UnifiedBlockingFrequencyPolicy_SPEC.md) |
> | 一句话目标 | 使 Mori 的进程识别与安装发现不再主动读取外部/网络卷文件以消除 macOS 可移动宗卷 TCC 弹窗阻塞，同时通过零 I/O 识别、强特征兜底、防 `execve` 漏检缓存和独立 `DispatchQueue` 保持 Claude 检测不打折。 |

## 目标与非目标

### 当前行为

1. Mori 每 2 秒通过 `MoriModel.processLoop` 调用 `InstallationDiscovery.discover` 与 `ProcessInspector.inspect`，对当前用户全部 `node`/`bun` 进程向上最多 8 层调用 `PrivateFile.read(.../package.json)`，并对运行中的 `.app` 进程及 `NSWorkspace.urlsForApplications` 枚举结果调用 `Bundle(url:)` 读取 `Info.plist`。
2. 当本机存在运行在外接硬盘/外接 SSD/U 盘、挂载 DMG 或网络卷上的无关 `node`/`bun` 进程或 `.app` 时，即使 `open()` 传入了 `O_NONBLOCK`，macOS `sandboxd` / `tccd` 仍会在内核 `__open` 系统调用处同步挂起线程，等待用户响应「可移动宗卷」权限弹窗（`kTCCServiceSystemPolicyRemovableVolumes`）。
3. 本地 `scripts/build-app.sh` 使用 ad-hoc 签名（`--sign -`），每次重新打包都会改变二进制 `cdhash`，导致 TCC 失效并重新弹窗；若弹窗被遮挡未及时处理，进程检测任务超过 8 秒后触发 `Sample` 截止时间，`processWork` 持续被挂起线程占住，UI 长期停留在「Claude 进程识别 · 正在阻断 · 进程检查结果已过期，等待重新检测。」。
4. `ProtectionProbes.processes` 直接在 `Task.detached` 中执行阻塞式文件系统与子进程 I/O，挂起时会长期占用一条 Swift cooperative 线程池线程；且每 2 秒对未变化的常驻进程重复执行磁盘读取。

### 期望行为

1. **零主动申请可移动宗卷/网络卷权限**：被动进程扫描与自动安装发现不再对外接硬盘、外接 SSD、U 盘、挂载 DMG、TimeMachine 备份卷及 NFS/SMB/FUSE 等外部或网络卷执行 `open()`、`opendir()`、`Bundle(url:)` 或 `resolvingSymlinksInPath()`。
2. **检测效果不打折、不漏检**：
   - 系统卷（`/`、`/System/Volumes/Data`）上的所有 Claude Desktop、原生 Claude Code CLI 与 Node/Bun Claude Code CLI 100% 沿用现有完整校验；代码工作目录（`cwd`）在外接盘但 CLI 装在系统盘的场景 100% 正常识别。
   - 运行在外部/网络卷上的 Claude Desktop 通过零 I/O 的 `LaunchServices`（`NSRunningApplication`）继续 100% 识别（含全部 Electron Helper 子进程）。
   - 外部/网络卷上的 Node/Bun 与原生 CLI 进程采用**方案 A**（零 TCC + 精确结构化包路径识别 + 同名 `claude` 强疑似项标为 `unresolved` 兜底，绝不因 `claude_work` 这类工作目录名误报）。
   - 用户在设置里显式填写的 `desktopApplicationPath` 或 `cliExecutablePath` 指向外部卷时，仍按显式白名单正常校验与启动。
3. **进程判定缓存与独立队列**：在保持每 2 秒内核态读取进程列表与命令行参数的前提下，对磁盘探测结果增加防 `execve` 漏检的缓存；将 `ProtectionProbes.processes` 从 `Task.detached` 迁移到独立 `DispatchQueue`。

### 不能变的行为

1. 系统卷上的所有现有发现、校验、误杀防护与阻断契约保持不变，包括 `DiscoveryRegressionChecks` 与 `MoriCoreTests` 的全部既有断言（如不能硬编码 `cli.js`、`-e`/`--eval` 不可授权目标、非 `@anthropic-ai/claude-code` 同名 `claude` 命令不可误杀、跨用户进程隔离）。
2. `ProcessStopper` 急停验证顺序、`SessionGate` 终端放行通道及 `MoriPolicy` / `AuditEvaluator` 的门禁判定逻辑不变。
3. 进程检查超时或过期时的既有 UI 文案（如「进程检查结果已过期，等待重新检测。」）保持不变。

### 非目标与假设

- **明确不做**：
  - 不拦截系统卷内的用户隐私目录（`~/Desktop`、`~/Documents`、`~/Downloads`、iCloud/CloudStorage）——用户已明确本次跳过范围仅限外部/网络卷（`/Volumes/*`、NFS/SMB 等）。
  - 不修改 `MoriModel.processStatus` 的超时/过期文案。
  - 不修改 `scripts/build-app.sh` 的签名机制，也不通过添加系统权限弹窗引导或申请 Full Disk Access 来绕过问题。
  - 不修改持久数据格式（`state.json`、`events.json`、`exit-history.json`）；本次缺陷未产生需要迁移或清理的脏持久数据。
- **关键假设**：
  - 正常开发环境下，不会同时出现“将 `@anthropic-ai/claude-code` 安装在外部卷 + 重命名其包目录名（不含 `@anthropic-ai/claude-code`）+ 重命名脚本文件名（不含 `claude`）+ 不在 `PATH` 且未在设置中配置 `cliExecutablePath`”的极端组合；若存在此类定制安装，通过设置项 `cliExecutablePath` 显式声明。

## 变更范围

| 位置 | 职责 | 变更类型 |
|---|---|---|
| [VolumeBoundary.swift](../../../Sources/MoriCore/VolumeBoundary.swift) | 基于 `getfsstat(..., MNT_NOWAIT)` 的纯内存挂载表快照、外部/网络卷最长前缀判定与可注入测试桩 | 新增 |
| [InstallationDiscovery.swift](../../../Sources/MoriCore/InstallationDiscovery.swift) | 集成 `VolumeBoundary` 两段防护；拆分 `runningDesktopBundles` 支持零 I/O 识别运行中外部卷 Claude Desktop；增加外部卷显式配置豁免与精确结构化 Claude CLI 路径识别工具 | 修改 |
| [Inspection.swift](../../../Sources/MoriCore/Inspection.swift) | 在 `ProcessInspector.evaluate` / `inspect` 中接入方案 A 外部卷规则（含 `ppid` / `NSRunningApplication` 零 I/O 判定与强疑似 `unresolved` 兜底）以及按 `(pid, kernelStart, executable, scriptArgument)` 为键的磁盘探测缓存；同步 `ProcessStopper` 的脚本路径规范化口径 | 修改 |
| [MoriModel.swift](../../../Sources/MoriApp/MoriModel.swift) | 将 `ProtectionProbes.processes` 迁至专用 `DispatchQueue`；持有并在 `processGeneration` 变化（设置变更、系统唤醒）时清空进程磁盘判定缓存 | 修改 |
| [DiscoveryRegressionChecks.swift](../../../Tests/MoriCoreTests/DiscoveryRegressionChecks.swift) | 补充无依赖回归断言（确认既有系统卷路径与显式配置行为不退化） | 修改 |
| [MoriCoreTests.swift](../../../Tests/MoriCoreTests/MoriCoreTests.swift) | 新增单元测试覆盖外部/网络卷挂载表判定、三处 TCC 入口零触盘隔离、方案 A 各类防漏检/防误伤场景及防 `execve` 漏检缓存失效 | 修改 |
| [ProtectionGateTests.swift](../../../Tests/MoriAppTests/ProtectionGateTests.swift) | 补充应用层测试验证进程探测在独立 `DispatchQueue` 执行且 `didWake()` / `saveSettings()` 触发缓存失效 | 修改 |

### 同类入口排查结果

已全仓审计 `Sources/` 下所有文件访问点，确认全部可能触及外部/网络卷的被动入口集中在 3 处（其余 `HostEnvironmentInspector` 仅读取 `/Library/Fonts`、`~/Library/Fonts`、`/etc/localtime` 及系统 CLI 输出，`StateStore` / `AuditSecretStore` / `ExitHistoryStore` 仅访问应用自有数据目录）：

1. **入口 1（本次直接触发）**：`ProcessInspector.isCLIEntrypoint` → `InstallationDiscovery.packageEntrypoint(containing:)` 对全部 `node`/`bun` 进程向上 8 层 `open("package.json")`。
2. **入口 2（潜伏同类问题）**：`ClaudeInstallations.includingRunningDesktopApplications(from:)` 对全部运行中 `.app` 进程调用 `desktopApplication(containingExecutable:)` → `Bundle(url:)` 读 `Info.plist`。
3. **入口 3（潜伏同类问题）**：`InstallationDiscovery.discover` 对 `NSWorkspace.shared.urlsForApplications(withBundleIdentifier:)` 返回的全部副本（可能含外接备份盘、TimeMachine 卷或挂载 DMG）直接调用 `validatedDesktopApplication` → `Bundle(url:)`。

上述 3 处入口与 `commandCandidates` 扫描均纳入本次统一隔离范围。

## 外部参照与设计取舍

### 外部事实与机制参照

- **macOS TCC 与内核挂载表**：
  - macOS 的 `sandboxd` / `tccd` 会拦截进程对外部存储卷（`kTCCServiceSystemPolicyRemovableVolumes`）与网络卷（`kTCCServiceSystemPolicyNetworkVolumes`）的 `open()` / `opendir()` 系统调用；即使使用 `O_NONBLOCK`，内核仍会同步等待 `UserNotificationCenter` 弹窗返回。
  - 外接 USB/Thunderbolt APFS SSD 在 macOS 上的挂载标志通常为 `apfs, local, nodev, nosuid, journaled, noowners`，**并不携带 `MNT_REMOVABLE`**，但 TCC 仍将其归类为可移动宗卷。因此不能仅靠 `MNT_REMOVABLE` 过滤。
  - BSD 系统调用 `getfsstat(..., MNT_NOWAIT)` 直接读取内核内存中的挂载表快照，不触发任何卷 I/O、不弹 TCC、不会被失联 NFS/SMB 挂起，可准确区分系统卷（`/`、`/System/Volumes/Data`）与其他外部/网络/FUSE 挂载点，同时不会误伤作为 `/` 符号链接的 `/Volumes/Macintosh HD`。
- **macOS `LaunchServices` 与 `execve` 语义**：
  - `NSRunningApplication.runningApplications(withBundleIdentifier:)` 与 `NSRunningApplication(processIdentifier:)` 通过系统服务 IPC 查询运行中应用的 `bundleIdentifier` 与 `bundleURL`，不会在调用方进程内打开目标 `.app/Contents/Info.plist`，不触发可移动宗卷 TCC。
  - macOS 上 `execve()` 替换进程镜像时不会改变 `pid` 与 `proc_bsdinfo.pbi_start_tvsec/usec`；若仅以 `(pid, kernelStart)` 缓存判定结果，在 shell `exec` 为 Claude 进程时会发生漏检。

### 候选方案对比（方案 A vs 方案 B）

针对“脚本或可执行文件本身位于外部/网络卷，且命中强 Claude 特征（`/node_modules/@anthropic-ai/claude-code/`、pnpm `/@anthropic-ai+claude-code@`、或文件名为 `claude` / `claude.{js,mjs,cjs}`）”的少数场景，评估了两个可行方案：

| 维度 | 方案 A：彻底零 TCC + 零 I/O 结构化识别与 `unresolved` 兜底（本次采纳） | 方案 B：极低频按需读盘校验（备选方案） |
|---|---|---|
| 核心做法 | 外部/网络卷在被动扫描中**绝对不调用 `open()` / `Bundle(url:)`**。Claude Desktop 靠 `NSRunningApplication` 识别；Node/Bun 命中精确官方包入口路径直接纳入保护，包内非常规入口或独立 `claude` 文件名标为 `unresolved` 阻断提示；其余无关外接盘脚本直接跳过。仅当用户在设置中显式配置路径时才放行读盘。 | 99.9% 无关外接盘进程（如普通业务 `node` 服务、第三方 `.app`）直接跳过；**仅对**命中 `/node_modules/@anthropic-ai/claude-code/` 或脚本/可执行文件名为 `claude` 的极少数外接盘进程，放行调用 `package.json` / Mach-O 读盘做完整校验。 |
| 优点 | 彻底杜绝被动扫描触发任何可移动宗卷/网络卷 TCC 弹窗；永远不会在后台巡检中被 TCC 挂死；仍能通过精确路径与 `unresolved` 守住防漏检底线。 | 若用户真的把 Claude Code CLI 安装在外接盘且未配置 `cliExecutablePath`，可完成 `package.json` 的 `name` + `bin` 完整核验，区分同名第三方 `claude` 工具与真实 Claude CLI，减少外接盘同名工具的 `unresolved` 误阻断。 |
| 缺点与风险 | 若用户把非官方改名且未走标准包结构的 Claude 装在外接盘且未填配置，无法通过读 `package.json` 发现；若外接盘上存在与 Claude 无关但文件名恰为 `claude` 的脚本/二进制，会触发 `unresolved` 提示（需用户知晓而非静默放过）。 | 一旦用户真的在外接盘运行 Claude（或运行同名 `claude` 工具），仍会触发一次系统可移动宗卷 TCC 弹窗；在 ad-hoc 本地开发签名模式下，每次重编译后仍可能因弹窗被遮挡而再次卡死 8 秒。 |
| 适用/切换时机 | 优先保证“零意外权限弹窗、零后台卡死”的默认产品体验。 | 未来若 Mori 采用稳定 Developer ID 签名且确实出现大量用户将非标准结构的 Claude CLI 安装在外接盘并产生 `unresolved` 误报时，可将外部卷强特征分支从方案 A 切换为方案 B（仅需调整策略开关，不改 `VolumeBoundary` 与缓存骨架）。 |

### 决策记录

| 决策 | 方案与推荐 | 结论 | 确认方式 |
|---|---|---|---|
| 被动扫描跳过的目录范围 | 仅外部/网络卷（`/Volumes/*`、NFS/SMB 等） vs 外部/网络卷 + `~/Desktop`/`~/Documents`/`~/Downloads`/iCloud；推荐后者，按用户范围定前者 | 仅拦外部/网络卷 | 用户确认 |
| 外部卷强 Claude 特征处理策略 | 方案 A（彻底零 TCC + 精确路径识别/`unresolved` 兜底） / 方案 B（仅强特征按需读盘）；推荐方案 A | 方案 A（同时在 SPEC 中保留方案 B 记录） | 用户确认 |
| 配套性能优化与线程隔离 | 仅做路径门禁 vs 同步加入防 `execve` 漏检缓存与独立 `DispatchQueue`；推荐同步加入 | 加入进程判定缓存与独立 `DispatchQueue` | 用户确认 |
| 进程超时/过期 UI 文案 | 区分首次卡死与历史过期文案 vs 保持现有文案不变 | 保持现有文案不变 | 用户确认 |

## 实现说明

### 严重度、判定证据与根因摘要

- **严重度**：高（P1）。触发后 `gateProcessIntegrity` 长期阻断 Claude 启动与解锁，且重启 Mori 在旧弹窗未关闭前仍持续复现。
- **现场证据（已脱敏）**：
  - 重编译 ad-hoc 签名的 `Mori.app` 后，系统日志 `tccd` 明确记录 `Failed to match existing code requirement for subject dev.local.mori and service kTCCServiceSystemPolicyRemovableVolumes`（`cdhash` 不匹配）并进入 `AUTHREQ_PROMPTING`。
  - 活体进程采样（`sample`）显示 Swift cooperative 线程池工作线程 100%（774/774 采样）卡在 `ProcessInspector.inspect` → `InstallationDiscovery.packageEntrypoint` → `PrivateFile.read` → `Darwin.open` → `__open`。
  - 当系统权限弹窗被处理并返回响应后，仅 41 ms 进程检查即解除阻塞并恢复正常。
- **根因**：被动扫描对全机任意 `node`/`bun` 进程与 `.app` 无差别读取磁盘文件，触碰外接卷触发内核级同步 TCC 阻塞；且无卷边界预检、无进程级磁盘探测缓存、运行在 Swift 协作线程池上。

### 1. 零 I/O 挂载表与外部/网络卷判定（`VolumeBoundary`）

新增 `Sources/MoriCore/VolumeBoundary.swift`，提供纯内存、可测试的卷边界判定：

- **挂载表采集**：调用 `getfsstat(nil, 0, MNT_NOWAIT)` 获取数量后分配 `[statfs]` 缓冲再次调用 `getfsstat(..., MNT_NOWAIT)`。采集每条记录的 `mountPoint`（`f_mntonname`）、`flags`（`f_flags`）和 `fsType`（`f_fstypename`）。
- **系统允许挂载点判定**：将以下挂载点视为系统内部安全卷（允许被动读取）：
  - `/`
  - `/System/Volumes/Data`（及 `/System/Volumes/...` 下的系统卷）
  - `/private/var/run/com.apple.security.cryptexd/...`（只读系统 Cryptex）
  - `/dev`
- **外部/网络卷判定**：对目标路径先做**纯词法标准化**（`URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path`，不触发磁盘 I/O），再与当前挂载表中的所有挂载点做边界安全的**最长前缀匹配**（完全相等或以 `mountPoint + "/"` 开头）：
  - 若命中的挂载点满足任一条件，则判定为**外部/网络卷（受保护，禁止被动磁盘探测）**：
    - `(flags & MNT_LOCAL) == 0`（NFS、SMB、AFP、WebDAV 等所有网络卷，如 `/Users/.../OrbStack`）
    - `(flags & MNT_REMOVABLE) != 0`（可移动介质）
    - 挂载点不属于上述系统允许挂载点集合（覆盖全部 `/Volumes/*` 外接 SSD/HDD/U 盘、挂载 DMG、TimeMachine 备份卷以及 `/Users/...` 下的 FUSE/FSKit 挂载）
  - **兜底保护**：若 `getfsstat` 异常失败，退化为保守拦截 `/Volumes/` 前缀（不含精确符号链接检查，避免额外触盘）。
- **两段防护与显式豁免**：
  - **显式豁免集（`explicitAllowedPaths`）**：仅包含用户设置中非空的 `settings.desktopApplicationPath` 与 `settings.cliExecutablePath`（词法标准化后）。对于目标路径属于显式豁免路径或其下级文件（如配置了外接盘 `.app` 时读取其 `Contents/Info.plist`、配置了外接盘 CLI 脚本时向上检查其紧邻包 `package.json`）才允许访问；被动扫描其他路径一律拦截。
  - **第一段（词法预检）**：在调用 `resolvingSymlinksInPath()` 之前先检查 `isExternalOrNetwork(lexicalPath)`；若命中且不在显式豁免集内，**跳过 `resolvingSymlinksInPath()`**，直接使用词法标准化路径。
  - **第二段（解析后复检）**：系统卷路径完成 `resolvingSymlinksInPath()` 后，若解析结果指向外部/网络卷（例如系统盘上的软链指向外接盘）且不在显式豁免集内，在调用 `open()` / `opendir()` / `Bundle(url:)` / `FileManager.isExecutableFile` 之前拦截。
- **单测可注入性**：`VolumeBoundary` 支持通过挂载表结构体列表初始化，使单元测试无需真实外接硬盘即可确定性模拟 `/Volumes/ExternalSSD`、NFS 挂载点及软链跳出场景。

### 2. Claude Desktop 的零 TCC 识别与发现优化（入口 2 & 3）

修改 `Sources/MoriCore/InstallationDiscovery.swift`：

- 在 `ClaudeInstallations` 中新增 `runningDesktopBundles: [URL]`（或在匹配逻辑中合并 launchable `desktopApplications` 与运行态已确认 bundle，保持对外 `desktopApplications` 仍仅包含可启动的已校验安装，避免「启动 Claude Desktop」按钮选到 DMG/备份盘副本）：
  - `containsDesktopExecutable(_ path: String)` 同时匹配 `desktopApplications` 与 `runningDesktopBundles`；对位于外部/网络卷的路径采用词法标准化匹配，避免调用 `resolvingSymlinksInPath()` 触盘。
- **入口 3（`discover()` 中的 `NSWorkspace.urlsForApplications`）**：
  - `NSWorkspace.shared.urlsForApplications(withBundleIdentifier: desktopBundleIdentifier)` 返回的候选中，若某 URL 位于外部/网络卷且未命中 `settings.desktopApplicationPath` 显式豁免，跳过 `validatedDesktopApplication`（不调用 `Bundle(url:)`）。
  - `NSRunningApplication.runningApplications(withBundleIdentifier: desktopBundleIdentifier)` 返回的正在运行实例：
    - 若其 `bundleURL` 在系统卷（或显式豁免），照常 `validatedDesktopApplication`；
    - 若其 `bundleURL` 在外部/网络卷，**直接信任 LaunchServices 返回的 `bundleIdentifier` 与 `bundleURL`**，将其写入 `runningDesktopBundles` 而不调用 `Bundle(url:)`，从而覆盖主进程及 `bundleURL/Contents/...` 下全部 Electron Helper 子进程。
- **入口 2（`includingRunningDesktopApplications(from:)`）**：
  - 当运行中 `.app` 进程的 `executable` 位于外部/网络卷且未命中显式豁免时，**禁止调用 `desktopApplication(containingExecutable:)`（即禁止 `Bundle(url:)`）**。
  - 改为纯内存零 I/O 判定：
    1. 查询 `NSRunningApplication(processIdentifier: process.pid)?.bundleIdentifier == desktopBundleIdentifier`（或向上查 `ppid` 对应父进程的 `NSRunningApplication`）；命中则将其 `bundleURL` 加入 `runningDesktopBundles`。
    2. 若未命中且该外部卷路径的某个 `.app` 祖先目录名恰好为 `Claude.app`（大小写不敏感），由 `ProcessInspector.evaluate` 将该进程标为 `unresolved`（防孤儿 Helper 漏检，且不读磁盘）。

### 3. Claude Code CLI（Node/Bun 与原生）的方案 A 隔离与防漏检（入口 1）

修改 `Sources/MoriCore/InstallationDiscovery.swift` 与 `Sources/MoriCore/Inspection.swift`：

- **`discover()` 中的 `commandCandidates`**：
  - 若环境变量（如 `PATH`、`NVM_DIR`、`NPM_CONFIG_PREFIX`、`VOLTA_HOME`、`ASDF_DATA_DIR`）包含外部/网络卷路径且未命中 `settings.cliExecutablePath` 显式豁免，跳过 `opendir`、`isExecutableFile` 与 `PrivateFile.read`，且不因此将 `result.incomplete` 置为 `true`（避免无故阻断）。
- **`scriptArgument` 与 `ProcessStopper` 路径一致性**：
  - `InstallationDiscovery.scriptArgument(_:workingDirectory:volumeBoundary:)` 在词法拼出脚本绝对路径后，先经 `VolumeBoundary` 预检：系统卷路径照常 `canonical`；外部/网络卷路径返回词法标准化路径（不调 `resolvingSymlinksInPath()`）。
  - `ProcessStopper.status` 复用同一 `scriptArgument` 口径，确保急停核验时 `live == script` 一致且不触碰外部卷。
  - **关键场景验证**：当进程 `cwd` 在外部卷（如 `/Volumes/ExternalSSD/workspace`）而 `argv` 中的脚本是系统盘绝对路径（如 `/Users/.../.nvm/.../cli.js`）时，结果落在系统卷，完全走原有 `packageEntrypoint` 完整校验，零折扣。
- **方案 A 外部/网络卷 `node`/`bun` 进程分类规则**（仅在脚本路径位于外部/网络卷且未命中 `installations.scriptEntrypoints`、显式 `cliExecutablePath` 及 `associated` 时生效；**绝对不调用 `packageEntrypoint` 读 `package.json`**）：
  1. **高置信度官方包主入口 → 直接纳入 `targets`（受保护可急停）**：
     - 标准化路径包含精确包段 `/node_modules/@anthropic-ai/claude-code/` 或 pnpm 存储段 `/@anthropic-ai+claude-code@`（紧跟版本与包内路径），且包内相对路径为已知 CLI 入口（`cli.js`、`cli.mjs`、`cli.cjs`、`bin/claude`、`bin/claude.js`、`bin/claude.mjs`），且非 `-e`/`--eval`，且 `executableVerified == true`。
  2. **外部卷强疑似候选 → 标记为 `unresolved`（阻断启动与解锁，不误杀、不漏检、不弹 TCC）**：
     - 路径位于 `/node_modules/@anthropic-ai/claude-code/`（或 `/@anthropic-ai+claude-code@`）内但脚本文件名不在上述已知主入口列表中（防上游入口改名漏检，同时避免误杀辅助脚本）；
     - 或脚本**自身文件名**（`lastPathComponent.lowercased()`，**严禁匹配祖先工作目录名**，从而彻底避开 `/Volumes/.../claude_work/.../app-server-broker.mjs` 误报）为 `claude`、`claude.js`、`claude.mjs` 或 `claude.cjs`；
     - 仅在 `lifecycle(pid) != .gone` 时计入 `unresolved`。
  3. **其余外部卷无关 `node`/`bun` 进程 → 直接跳过**：零磁盘 I/O、零 TCC、零阻断。
- **方案 A 外部/网络卷原生 CLI 规则**：
  - 当 `settings.protectCLI == true`、`executableVerified == true`、进程 `executable` 位于外部/网络卷且未命中 `installations.nativeExecutables` 及显式 `cliExecutablePath` 时：
    - 若路径包含 `/.local/share/claude/versions/` 或可执行文件名本身为 `claude`（小写匹配），且 `lifecycle(pid) != .gone`，标记为 `unresolved`（不调用 `hasMachOMagic` / `open()`，不弹 TCC、不静默漏检、不误杀同名非 Claude 程序）。

### 4. 防 `execve` 漏检的磁盘探测缓存

在 `Sources/MoriCore/Inspection.swift` 中新增线程安全缓存 `ProcessProbeCache`（由 `MoriModel` 持有并在 `ProtectionProbes.processes` 调用中传入，也可按需在单测中独立验证）：

- **缓存键（防 `execve` 漏检）**：
  - 针对 `node`/`bun` 脚本磁盘判定：`NodeProbeKey(pid: Int32, kernelStart: UInt64, executable: String, script: String)`（要求 `kernelStart != nil` 才允许写入缓存）。
  - 针对系统卷 `.app` 进程 bundle 磁盘判定：`BundleProbeKey(pid: Int32, kernelStart: UInt64, executable: String)`（仅缓存系统卷结果，外部卷本就不读盘）。
  - 每 2 秒仍实时执行内核态 `ps`、`proc_pidpath`、`KERN_PROCARGS2` 与 `PROC_PIDVNODEPATHINFO`，因此：
    - 进程执行 `execve` 切换镜像或脚本时，`executable` 或 `script` 立即变化 → 必然缓存未命中并重新判定，**绝不因 `pbi_start_tvsec` 不变而漏检**。
- **失效与容量控制**：
  - **进程退出即清理**：每轮 `inspect` 结束后移除已不在当前进程快照中的 `(pid, kernelStart)` 条目。
  - **TTL 兜底**：单条缓存有效期 60 秒（使用单调时钟），超时自动重检磁盘。
  - **配置/唤醒全量清空**：`MoriModel.didWake()` 与 `MoriModel.saveSettings()` 使 `processGeneration` 递增时同步清空缓存。
  - **容量上限**：上限 1024 条，防止异常多进程场景内存膨胀。

### 5. 进程探测迁移至独立 `DispatchQueue`

修改 `Sources/MoriApp/MoriModel.swift`：

- 为 `ProtectionProbes.processes` 默认实现引入专用队列 `DispatchQueue(label: "mori.process-inspection", qos: .utility)`，通过 `withCheckedContinuation` 在该队列的 `autoreleasepool` 中执行 `InstallationDiscovery.discover` 与 `ProcessInspector.inspect`（与 `Command.runCancellable` 保持同一并发原则），不再在 `Task.detached` 上占用 Swift cooperative 线程池。
- 保持 `Sample(start:limit:)` 机制与现有 UI 文案不变。

### 防复发规则（落入测试）

- 在 `MoriCoreTests` 中通过拦截/断言测试证明：对挂在模拟外部卷与 NFS 挂载点上的无关 `node`/`bun` 与 `.app` 进程，**磁盘读取回调调用次数必须为 0**；一旦后续有人绕过 `VolumeBoundary` 新增被动读盘逻辑，回归测试会立即失败。

## 验收标准

1. **挂载表外部/网络卷精准识别**：给定包含 `/`、`/System/Volumes/Data`、`/Volumes/ExternalSSD`（`apfs, local`，无 `MNT_REMOVABLE`）、`/Volumes/TimeMachine`、`/Users/test/OrbStack`（无 `MNT_LOCAL` 的 NFS）的挂载表快照时，`VolumeBoundary` 将 `/Applications/Claude.app`、`/Users/test/.nvm/...`、`/var/folders/...` 判为系统卷；将 `/Volumes/ExternalSSD/...`、`/Volumes/TimeMachine/...`、`/Users/test/OrbStack/...` 判为外部/网络卷；且将指向 `/` 的 `/Volumes/Macintosh HD`（不在非系统挂载点列表中）判为系统卷。
2. **三处 TCC 入口对外部/网络卷实现零磁盘访问**：
   - 运行在模拟外部卷上的无关 `node` 进程（含路径父目录带 `claude_work` 字样、脚本为 `app-server-broker.mjs`）在 `ProcessInspector.evaluate` / `inspect` 中不触发任何 `package.json` 读取与 `resolvingSymlinksInPath()`，返回 `targets = []`、`failureReason = nil`（健康）。
   - 系统盘上的符号链接若指向模拟外部卷，经解析后复检拦截，不读取外部卷内的 `package.json` 或 `Info.plist`。
   - 运行在模拟外部卷上的第三方 `.app` 进程与 `NSWorkspace` 返回的外部卷未运行 `Claude.app` 副本，在未显式配置时均不触发 `Bundle(url:)` / `Info.plist` 读取。
3. **方案 A 防漏检保障（零折扣）**：
   - **代码在外接盘 + CLI 在系统盘**：进程 `cwd` 在外部卷而脚本在系统盘的 `@anthropic-ai/claude-code` 进程，完整识别进入 `targets` 且无阻断错误。
   - **外部卷 Claude Desktop**：通过运行态 `NSRunningApplication` 信号提供的外部卷 `Claude.app`（`com.anthropic.claudefordesktop`），无需读取外部卷 `Info.plist` 即可将其主进程与全部 `Contents/...` Helper 子进程纳入 `targets`；无法归属到运行中主进程但祖先含 `Claude.app` 的外部卷孤儿 Helper 进程标为 `unresolved`（阻断启动）。
   - **外部卷官方 Node CLI**：路径含 `/node_modules/@anthropic-ai/claude-code/cli.js`（或 pnpm `/@anthropic-ai+claude-code@` 对应主入口）的外部卷 `node`/`bun` 进程不读盘直接进入 `targets`；同一包目录内的非标准脚本名或外部卷上独立文件名为 `claude` / `claude.js` / `claude.mjs` / `claude.cjs` 的运行中脚本标为 `unresolved`（不漏检也不误杀）；`-e`/`--eval` 仍不匹配。
   - **外部卷原生 CLI**：外部卷上路径含 `/.local/share/claude/versions/` 或可执行文件名为 `claude` 且未显式配置的运行中进程标为 `unresolved`；已退出（`.gone`）的不阻断。
   - **显式配置豁免**：用户在设置中显式填写外部卷上的 `desktopApplicationPath` 或 `cliExecutablePath` 时，正常放行校验与识别。
4. **防 `execve` 漏检缓存**：
   - 同一 `(pid, kernelStart, executable, script)` 在 60 秒内连续 2 次检测，第 2 次磁盘探测调用次数为 0；
   - 保持 `pid` 和 `kernelStart` 完全不变但将 `executable` 或 `script` 切换为真实 Claude 入口（模拟 `execve`）时，缓存立即未命中并在当次扫描检出目标；
   - 进程退出后缓存条目被清理；`didWake()` 或 `saveSettings()` 后缓存清空并重新探测。
5. **独立 `DispatchQueue` 与 UI 文案保持不变**：
   - `ProtectionProbes.processes` 默认探测在名称为 `mori.process-inspection` 的独立 Dispatch 队列（非主线程、非 Swift cooperative 线程池）上执行；
   - `MoriModel.processStatus` 在过期时仍返回原有文案「进程检查结果已过期，等待重新检测。」。
6. **真机端到端验证（可移动宗卷零弹窗）**：
   - 构建并运行 `Mori.app`，在存在外接盘 `node` 进程（如 `/Volumes/.../app-server-broker.mjs`）的本机环境下通过 `log show` 核对 `tccd` 日志，确认 Mori 进程轮询期间不再产生针对外部卷的 `kTCCServiceSystemPolicyRemovableVolumes` 授权请求（无弹窗、无阻塞），且「环境检测」页「Claude 进程识别」项在启动后立即变为通过状态。

## 验证计划

### 聚焦与全量自动化测试

1. `swift test --disable-sandbox --filter MoriCoreTests`
   - 预期：新增的卷边界、零触盘外部卷隔离、方案 A 防漏检/防误伤与 `execve` 缓存测试（TDD 阶段先复现失败）全部通过，既有核心测试无回归。
2. `swift test --disable-sandbox --filter MoriAppTests`
   - 预期：新增的独立 `DispatchQueue` 与唤醒/改设置清空缓存测试通过，既有门禁与 UI 呈现测试无回归。
3. `swift build --disable-sandbox` 与 `swift test --disable-sandbox`
   - 预期：全仓编译与 `MoriCoreTests` / `MoriAppTests` 全部通过，退出码为 0。
4. `bash scripts/verify-discovery.sh` 与 `bash scripts/verify-protection.sh`
   - 预期：独立发现回归脚本与发布态保护测试全部 PASS。
5. `bash scripts/build-app.sh` 与 `swift run mori-diagnostics --audit --json`、`swift run mori-diagnostics --list-processes`
   - 预期：打包产物通过 `scripts/verify-release.py`；诊断 CLI 正常输出 JSON 且不触发外部卷 TCC 阻塞。
6. 文档与工作流校验：`git diff --check`、`bash .agents/skills/ak-spec/scripts/spec-lint.sh docs/astack/version/261205-6cj_ExternalVolumeProcessDiscoveryGuard_SPEC.md`、`python3 .agents/skills/ak-spec/scripts/spec_workflow.py list --root . --all`
   - 预期：均无报错与新增告警。

### 独立 Review 结论

- **是否需要独立 Review**：**需要**。
- **理由**：本次涉及跨模块改动（`MoriCore` + `MoriApp`）、进程识别与急停防护的核心安全边界（防漏检与防误杀），且根因涉及 macOS 内核 TCC 阻塞与 `execve` 缓存安全语义。在 `ak-dev` 实施验证完成后，须在最终交付前按 `ak-code-review` 执行独立审查并将结论写入下方「验证记录」。

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-05 | 待执行 | 待执行 | SPEC 已定稿，待进入 `ak-dev` 实施并补录验证证据 |

## 变更日志

- 2026-12-05 起草 SPEC，记录 macOS 可移动宗卷 TCC 阻塞根因、方案 A（采纳）与方案 B（备选）对比取舍、三处入口隔离设计、防 `execve` 漏检缓存与独立 `DispatchQueue` 方案。

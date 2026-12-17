<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
  &nbsp;&nbsp;|&nbsp;&nbsp;
  <a href="#快速开始">快速开始</a> ·
  <a href="#统一环境检测22-项">22 项检测</a> ·
  <a href="#保护闭环与处置规则">保护机制</a> ·
  <a href="#命令行只读诊断与测试">命令行诊断</a> ·
  <a href="#鸣谢与参考项目">鸣谢</a>
</p>

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="Mori v1.0.0 — 不绑定代理客户端的 macOS Claude 代理守卫，展示梅紫守望图标、5 态菜单栏守望指示与 22 项统一环境门禁矩阵">
</p>

**Mori** 是一个面向 macOS 的原生 Swift / SwiftUI 桌面守护应用，用于在启动和运行 **Claude Desktop** 与 **Claude Code** 时校验代理路径、公网出口与防泄露状态。它不绑定任何代理客户端，也不需要 root 权限或修改系统网络配置：启动前核验全部阻断项，运行期持续巡检，确诊异常时立即停止受保护进程并持久锁定，修复后经手动重新检查解锁。

## 为什么选择 Mori

- **不绑定代理客户端**：直接依据 macOS 系统静态 HTTPS 代理与实际隧道路由（`utun` / `tun` / `ppp` / `ipsec` / `wg`）判定，无需读取代理客户端进程、配置文件、订阅链接或外部控制端口。
- **统一阻断机制与四档频率**：6 大检测域共 22 项检查，收敛为「阻断 / 告警」两类策略（7 项固定阻断 + 15 项可切换；开箱默认 12 阻断 / 10 告警）。告警项后台零执行、零外联开销，阻断项统一覆盖启动门禁与运行期急停。
- **按内核真实路径识别进程**。使用 `proc_pidpath` 与 `KERN_PROCARGS2` 核验当前用户的 Claude 进程，避免误停无关的 Node / Bun 进程。首次无法确认出口时立即复测，连续两次失败就停止 Claude 并锁定。
- **原生轻量、零第三方依赖**：纯 Swift 5.9 + SwiftUI 实现，关窗后通过 5 态「梅紫守望」菜单栏图标持续守护；不安装系统守护服务，不读取 Claude 密码、Cookie 或 Keychain。

## 快速开始

需要 **macOS 13+**、**Swift 5.9+** 命令行工具、**Python 3**，以及提供系统隧道或 macOS 静态 HTTPS 代理的网络工具（无第三方包依赖）。

### 1. 构建并打开应用

```sh
bash scripts/build-app.sh
open "dist/Mori.app"
```

- 默认构建 Apple Silicon（`arm64`）版本；Intel 使用 `bash scripts/build-app.sh x86_64`，通用双架构使用 `bash scripts/build-app.sh universal`。
- 开发调试可直接运行 `swift run Mori`；如需生成 DMG、PKG 与 SHA-256 校验文件，运行 `bash scripts/build-installer.sh arm64`（产物输出至 `dist/`，本机 ad-hoc 签名、未公证）。

### 2. 首次启用保护

1. **观察模式起步**：首次打开默认处于**观察模式**，只监测环境，不会终止任何 Claude 进程。
2. **确认目标地区**：在侧栏「检测规则」中设置目标国家代码及可选的「锁定为指定出口 IP」（点击「填入当前 IP」后需手动保存，自动检测永不篡改你的目标设置）。
3. **开启保护并受管启动**：回到「保护概览」点击「启用保护」，再从应用内启动 Claude Desktop 或 Claude Code。

### 3. 在终端中以受管方式启动 Claude Code

在系统代理模式下，推荐通过 Mori 启动 Claude Code，启动器会注入一致的代理环境变量并清理旧代理变量；在项目目录下也可直接运行受管命令：

```sh
"/你的路径/Mori.app/Contents/MacOS/Mori" --session-cli
```

关闭主窗口后 Mori 仍驻留菜单栏持续守卫；**退出 Mori 会停止监控与急停**，重新打开默认回到观察模式，但已有锁定会持久保留。

### 4. 通过独立端口观察 gRPC 节点（可选）

如果代理客户端已经在本机提供了绑定到 gRPC 节点的独立 HTTP 或混合端口，可打开「检测规则 → 独立出口检测 → 通过 gRPC 节点观察出口」，填写该端口并保存。开关默认关闭。Mori 只连接 `127.0.0.1`，无需节点地址、UUID 或订阅权限。不要填写服务器端口或系统代理当前使用的端口。

以 Mihomo 为例，可为[独立监听器](https://wiki.metacubex.one/en/config/inbound/listeners/)指定 `type: http`、`listen: 127.0.0.1`、空闲的 `port` 和指向固定节点的 `proxy`。该节点的 [gRPC 传输](https://wiki.metacubex.one/en/config/proxies/transport/#grpc-opts)需由客户端和服务端事先配置。Mori 不会修改客户端设置或切换全局节点。

- **观察模式**下，定时出口检查每 10 秒通过独立端口分别访问 `1.1.1.1` 和 `claude.ai`。概览显示独立检测的时间、地区或异常。此时实际路径的静默故障可能无法及时发现。独立结果不写入历史、IP 基线或门禁。
- **启用保护、启动、解锁和环境检测**始终检查实际代理或隧道。保护期间仍每 10 秒检测双站，首次失败立即复测，连续两次失败即急停。此开关不会减少保护期间的连接次数。
- **对照出口**会额外在两条路径上分别检测双站。四个结果均有效且 IP 和地区相同才显示一致。此结果只说明本次出口相同，无法证明两条路径共用节点、使用了 gRPC 或已实现连接复用。

## 统一环境检测（22 项）

<p align="center">
  <img src="./assets/readme/gate-architecture.svg" width="100%" alt="Mori 统一阻断机制与 F1–F4 四档检测频率架构图：7 项固定阻断、5 项默认阻断、10 项默认告警，对应阻断失败、超时待确认与告警三种处置结果">
</p>

- **双路出口与受限地区防线**：通过所选代理/隧道路径探测 `Cloudflare` 与 `Claude` 出口；硬禁 10 国受限地区（`CN / HK / MO / RU / KP / IR / SY / CU / BY / VE`）并内嵌离线 APNIC 中国大陆 IPv4 网段表，无需外网即可拦截。
- **多物理网卡逐卡 DNS 审计**：联合 `networksetup` 静态配置、`scutil --dns` 实时作用域下发与离线 CN 网段表，逐一排查全部物理网卡（自动排除桥接与蓝牙）；活跃网卡命中国内 DNS、路由器私网 DNS、公网 IPv6 DNS 或未确认自动 DNS 即判失败。
- **可切换 IP 信誉源与密钥隔离**：默认使用 Net.Coffee（`ip.net.coffee`），也可在「检测规则」切换为自定义 HTTPS 信誉源、本地离线只读 `IP2PROXY.BIN`（PX1–PX12，零外部请求）或关闭。
- 仅使用 HTTPS 代理时，Mori **按需检测 UDP**。点击「手动测试 UDP」才会发送 UDP 请求。全检保留本次运行的手动结果。连接或出口变化、系统唤醒后，旧结果仅供参考。确认 TUN 时，UDP 随全检自动检测，设为阻断后也参与巡检。告警级 F4 规则不参与后台巡检。切换 F4 重型项或动态节点项为「阻断」时会弹出影响确认。

<details>
<summary>展开查看全部 22 项检测规则（6 大检测域 × F1–F4 频率档）</summary>

| 频率档 | 默认策略 | 检测域 | 规则 ID | 规则名称 | 确诊失败条件（策略为「阻断」时拦启动并运行期急停） |
| --- | --- | --- | --- | --- | --- |
| **F1 · 每 2 秒** | 固定阻断 | 代理与网络连接 | `net.transport` | 代理与隧道连接 | 代理拒绝连接、直连路由或代理设置无效 |
| **F1 · 每 2 秒** | 固定阻断 | 代理与网络连接 | `net.path_stability` | 网络连接稳定性 | 代理地址/端口改变，或在代理与隧道间切换 |
| **F1 · 每 2 秒** | 固定阻断 | 应用与保护状态 | `gate.process_integrity` | Claude 进程识别 | 不触发盲杀；无法确认进程身份时暂缓启动与解锁 |
| **F1 · 实时事件** | 固定阻断 | 应用与保护状态 | `gate.state_permit` | 保护状态 | 状态写盘失败或保护规则指纹漂移（已锁定/待修复拦截启动） |
| **F2 · 每 10 秒** | 固定阻断 | 出口地区与连通性 | `egress.country` | 出口地区匹配 | Cloudflare 或 Claude 任一路出口偏离目标地区 |
| **F2 · 每 10 秒** | 固定阻断 | 出口地区与连通性 | `egress.restricted` | 受限地区检查 | 任一路出口命中 10 国受限名单或离线 CN IPv4 网段 |
| **F2 · 每 10 秒** | 固定阻断 | 出口地区与连通性 | `egress.ip_pin` | 指定出口 IP | 开启固定 IP 后，任一路出口与指定地址不符 |
| **F3 · 每 60 秒** | 默认阻断（可切） | 防泄露检测 | `leak.ipv6` | IPv6 防泄露 | 活跃物理网卡开启 IPv6，或存在绕过隧道的公网 IPv6 路由 |
| **F3 · 每 60 秒** | 默认阻断（可切） | 防泄露检测 | `leak.nic_dns` | 网卡 DNS | 活跃物理网卡使用国内、私网、公网 IPv6 或未确认自动 DNS |
| **F3 · 每 60 秒** | 默认阻断（可切） | 时区、语言与设备 | `fp.timezone` | 系统与浏览器时区 | 系统或浏览器使用中国大陆时区，或两者时区不一致 |
| **F3 · 每 60 秒** | 默认阻断（可切） | 时区、语言与设备 | `fp.locale_lang` | 系统与应用语言 | 系统或 Claude 首选简体中文，或语言偏离目标地区 |
| **F3 · 60 秒 / 启动前** | 默认阻断（可切） | 应用与保护状态 | `gate.cli_env` | Claude Code 环境 | 存在多份 Claude Code 安装，或含 7 个认证/代理覆盖环境变量 |
| **F4 · 随出口检查** | 默认告警（可切） | 出口地区与连通性 | `egress.consistency` | 多站点 IP 一致性 | Cloudflare 与 Claude 两路出口 IP 不同 |
| **F4 · 换 IP 事件** | 默认告警（可切） | 出口地区与连通性 | `egress.ip_churn` | 出口 IP 变化 | 当前出口 IP 偏离已确认基准（手动解锁通过后刷新基准） |
| **F4 · TTL 3 分钟** | 默认告警（可切） | 出口地区与连通性 | `egress.ecosystem` | Claude 服务连通性 | 核心站点不可达（启动前 1 次拦截；运行期连续 2 次失败才急停） |
| **F4 · TTL 10 分钟** | 默认告警（可切） | IP 质量与风险 | `ip.trust_score` | IP 信任分 | Net.Coffee `< 25`、自定义/离线库达风险阈值，或命中受限区 |
| **F4 · TTL 10 分钟** | 默认告警（可切） | IP 质量与风险 | `ip.risk_flags` | IP 风险标记 | 命中 VPN / 代理 / Tor / 爬虫 / 滥用 / 风险名单任一标记 |
| **F4 · TTL 10 分钟** | 默认告警（可切） | IP 质量与风险 | `ip.network_type` | IP 网络类型 | 数据中心机房 IP 仅告警不阻断；无法确认时暂缓启动与解锁 |
| **F4 · TTL 10 分钟** | 默认告警（可切） | 防泄露检测 | `leak.dns` | DNS 出口防泄露 | Claude 出口在中国大陆以外，检测到中国大陆 DNS（按 [Net.Coffee Claude 页](https://ip.net.coffee/claude/) 逐个查询）。地区待确认时列出具体地址和原因 |
| **F4 · TUN 10 分钟 / 仅 HTTPS 手动** | 默认告警（可切） | 防泄露检测 | `leak.webrtc_udp` | UDP 防泄露 | 四源 RFC 5389 STUN 测出受限区或与 Claude 出口不同的公网 IP |
| **F4 · TTL 30 分钟** | 默认告警（可切） | 时区、语言与设备 | `fp.host_device` | 本机设备环境 | 检出虚拟机、虚拟显卡或常见中文字体 |
| **F4 · TTL 30 分钟** | 默认告警（可切） | 时区、语言与设备 | `fp.browser_render` | 浏览器环境 | 轻量无 WebRTC `WKWebView` 检出软渲染、绘图异常或平台矛盾 |

</details>

## 保护闭环与处置规则

<p align="center">
  <img src="./assets/readme/protection-lifecycle.svg" width="100%" alt="Mori 运行期持续守卫，连续两次出口检测失败或确认阻断异常时急停，锁定后需手动解锁">
</p>

| 检测情形 | 正在运行的 Claude（保护开启时） | 受管启动 / 手动解锁 |
| --- | --- | --- |
| 全部阻断项通过 | 保持运行 | 允许（已有锁定仍须手动解锁） |
| 仅告警项提醒（如机房 IP、未启用的动态检查） | 保持运行并展示提醒 | 允许 |
| 任一阻断项确诊失败（如受限地区、偏离目标国、代理断开、严格网卡 DNS 异常） | 立即停止（`TERM → KILL`）并持久锁定 | 阻止 |
| 保护期间切换系统代理端点或在代理/隧道间切换 | 立即停止并持久锁定，防止进程沿用旧连接 | 阻止 |
| 首次出口检测失败（包括所有来源均超时） | 保持运行，立即复测 | 暂缓 |
| 连续两次出口检测失败 | **第二次失败立即停止并持久锁定** | 阻止 |
| 其他状态未知，如无法读取路由或进程信息 | 保持运行并重试 | 暂缓 |

一次出口检测包含多个来源。只有 Claude 和 Cloudflare 的主、备用站都未返回有效出口，才算一次失败。复测时各站并行请求，跳过常规 10 秒巡检间隔。任一路确认有效出口即清零计数，已确认的地区或 IP 违规仍立即急停。网络恢复后需手动「检查并解锁」。

应用主窗口包含 5 个侧栏页面：**保护概览**（状态总览、22 格门禁矩阵、受管启动与解锁）、**环境检测**（22 项逐条核查、行内切换「阻断 / 告警」、多网卡 DNS 表、出口历史与脱敏诊断导出）、**检测规则**（目标地区、指定 IP、信誉源与自定义安装路径）、**保护测试**（6 种隔离安全演练 + 需明确确认的真实急停测试）以及 **事件记录**（本地分类审计日志）。

## 命令行只读诊断与测试

`mori-diagnostics` 为纯只读诊断工具，绝不启动或终止 Claude，也不修改代理、DNS 或保护状态；未指定网络参数时不发任何外网请求。

```sh
# 运行全部 22 项环境检测（含多物理网卡 DNS 明细）
swift run mori-diagnostics --audit
swift run mori-diagnostics --audit --json

# 可选：显式展示公网 IP（仍绝不输出 API Key 或令牌）
swift run mori-diagnostics --audit --show-ip
swift run mori-diagnostics --network

# 核对已识别的 Claude 安装位置与运行中进程（仅列 PID 与内核路径）
swift run mori-diagnostics --list-installations
swift run mori-diagnostics --list-processes
```

`--audit` 退出码：`0` = 阻断项全部放行，`1` = 存在阻断项失败，`2` = 存在阻断项待确认（`unknown`）。CLI 不包含 WebKit 渲染检查，浏览器环境项请在应用内查看。

### 自动化测试与发布校验

```sh
swift test --disable-sandbox
bash scripts/verify-discovery.sh
bash scripts/verify-protection.sh
bash scripts/verify-resources.sh 1000
python3 scripts/verify-release.py "dist/Mori.app"
```

更多完整验收步骤见 [docs/testing.md](docs/testing.md)。

## 边界与限制

- **进程级急停，不是系统防火墙**：从异常发生到检测到并终止进程之间存在巡检窗口（本机约 2 秒、出口约 10 秒，另受系统调度与网络超时影响）；应用未运行、被强制退出或系统睡眠时无法保护。
- **检测窗口内仍有风险**。首次出口失败到复测完成期间，Claude 仍在运行，可能产生直连流量。固定 IP 与环境检测不能替代完整的网络或容器隔离。
- **诚实 `fail-closed` 语义**：权威 DNS 空结果、STUN 零响应或信誉源缺失风险字段均判为「告警」或「未知」，绝不伪装通过。
- **不改系统设置、不碰账号凭据**：Mori 不修改用户代理、DNS、IPv6 或时区设置，不实现多账号槽位切换或 root 守护服务，不读取 Claude 密码、Cookie 或 Keychain。
- **数据与密钥隔离**：状态与事件保存于 `~/Library/Application Support/Mori/`（目录 `0700`、文件 `0600`）；自定义 HTTPS 信誉源强制 `https://`，可选 API Key 单独存于 `audit-secrets.json`（与目标 URL 绑定），仅经 `/usr/bin/curl` stdin 请求头发送并禁止带头跟随重定向；诊断导出默认擦除全部公网 IPv4 / IPv6、Bearer 令牌与密钥。

<details>
<summary>展开查看：网络选路、进程识别、发布保护与项目结构</summary>

### 通用网络检测与进程匹配

- Mori 确认**代理与隧道选路**时，会校验 macOS 静态 HTTPS 代理端口，通过该代理执行出口探测，代理拒绝连接时不回退直连。同时核对 `1.1.1.1` 与 `8.8.8.8` 的路由是否均经过现存隧道网卡。双开时显示 HTTPS 和 TUN，Claude 仍走系统 HTTPS 代理，UDP 沿用隧道检测。参考路由无法保证所有 UDP 目的地均走隧道。使用 macOS 原生代理 API 确认 Claude 8 个核心域与探测目标的选路，不涉及受保护目标的局域网/无关域例外不会误拦，涉及受保护目标或 `0.0.0.0/0`、`::/0`、`198.18.0.0/15`、公网 CIDR 的绕过规则保持保守阻止。PAC、仅 SOCKS、仅 HTTP 或冲突设置按「未知」处理。
- **受保护进程发现**：Desktop 通过产品 Bundle ID、系统注册表与运行进程外层元数据发现；CLI 支持 PATH、原生多版本目录、Homebrew、npm（按 `package.json` 的 `bin.claude` 解析）及 nvm / asdf / mise / fnm / Volta。特殊安装位置可在「检测规则 → 安装位置」手动指定。CLI 启动前经本机私有套接字向守护实例申请实时许可，急停前按内核真实路径二次复核身份。

### 发布构建保护与目录迁移

- `scripts/build-app.sh` 会在 `.build/` 中创建独立源码副本，对选定类型名与用途线索字符串做可逆混淆（保留持久化字段、`CodingKeys` 与枚举原始值），剥离调试与局部符号、映射构建路径并启用 Hardened Runtime 签名；HTTP 探针参数经有界 stdin 管道传递给 `/usr/bin/curl`，普通进程参数不暴露 URL、代理或 User-Agent。保护映射仅留在 `.build/release-metadata/`，不随包分发。这是降低常规静态搜索便利性的轻量保护，不是防逆向加密壳。
- 首次写入状态时，若 `~/Library/Application Support/Mori/` 尚不存在但存在旧版 `AgentAccountGuardian/` 目录，会自动完整迁移配置、锁定、事件与历史记录（兼容读取 `coffee-history.json`，新记录写入 `exit-history.json`）；只读诊断不会触发迁移。

### 项目结构

```text
Sources/MoriCore/          网络/出口/防泄露探针、进程核验、统一门禁规则与状态存储
Sources/MoriApp/           SwiftUI 主窗口、5 态菜单栏、后台调度与受管启动
Sources/MoriDiagnostics/   只读命令行诊断工具（mori-diagnostics）
Tests/MoriCoreTests/       规则引擎、迁移、隔离与安全进程终止测试
Tests/MoriAppTests/        门禁交互、生命周期与 NSWindow 呈现测试
scripts/                   发布打包、轻量混淆、校验与图标生成脚本
packaging/                 macOS Info.plist 与安装说明元数据
assets/                    应用图标与 README 纯 SVG 视觉资产
docs/                      规格文档、测试指南与设计记录
```

</details>

## 鸣谢与参考项目

Mori 在架构演进与环境审计规则设计过程中，吸收并参考了以下开源项目与检测服务的公开实践，特此致谢：

- **[YOURSJEYO/claude-switcher](https://github.com/YOURSJEYO/claude-switcher)** — 参考了启动前门禁与运行期急停守卫理念，以及原生四源 RFC 5389 UDP STUN、活跃物理网卡 IPv6 扫描、48 小时出口抖动监测、本机设备/中文字体与 Claude Code 认证环境变量审计、自定义 HTTPS 信誉源与脱敏诊断包导出思路。
- **[Lee-xeo/Claude-Cage](https://github.com/Lee-xeo/Claude-Cage)** — 参考了 SHA-256 配置指纹防漂移绑定、多源交错出口探测与多目标一致性校验、离线 APNIC 中国大陆 IPv4 网段零外网强阻断、诚实 fail-closed 判定语义、UA / Client Hints / WebGL / Canvas 渲染一致性校验，以及本地只读 `IP2PROXY.BIN` 离线解析思路。
- **[Net.Coffee](https://ip.net.coffee/claude/)** — 作为默认 IP 信任分与风险标记查询源，同时参考了其 10 国受限地区参照表与随机子域权威 DNS 泄露探测方案。
- **[IP2Location / IP2Proxy LITE](https://lite.ip2location.com/)** — 提供可选离线代理数据库格式（`IP2PROXY.BIN` PX1–PX12），支持完全零外联的本地只读解析。

> Mori 为使用 macOS 原生 Swift / SwiftUI 独立实现的项目，并非上述任何项目的移植或分支；本地网络检测与进程守卫不改变服务端风控判定，也不构成任何账号不受限制的保证。

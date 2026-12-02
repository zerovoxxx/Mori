# Mori

[简体中文](README.md) · [English](README.en.md)

<img src="assets/icon.png" width="128" alt="Mori 小锁卫士图标">

一个面向 macOS、不绑定代理客户端的 Claude 代理守护桌面应用。包含启动前门禁、持续检测、进程急停、异常锁定和手动恢复。

## 功能

- 原生 SwiftUI 主窗口与菜单栏，搭配简笔画小锁图标。
- 自动识别系统静态 HTTPS 代理或实际隧道路由。
- 网络状态与进程检查状态独立展示、分别记录；进程读取失败不会覆盖网络结果，仍会阻止受管启动和解锁。
- 出口地区匹配，以及可选的手动指定出口 IP。
- Claude Desktop / Code 启动门禁、持续监控、异常急停与持久锁定。
- 网络超时保留正在运行的 Claude；手动重新检查通过后才能解锁。
- 左侧第二项「Coffee检测」复用 Net.Coffee 的 API 和判断规则，展示出口、信任分、IP 属性、安全标记、DNS、WebRTC、设备信息及本地出口历史，仅用于展示和提醒，不参与启动门禁或急停。
- 左侧第三项「VPN检测」自动识别 NoLock 或 AKClash，只读核对该客户端的系统代理、TUN 和 ChatGPT 连通性。NoLock 子页还检查保存的 DNS 设置。
- 保护概览的状态文字按正常绿色、异常红色、未知/超时橙色展示，保留顶部状态图标着色；观察模式与未找到安装入口分别提示。
- 安全故障模拟、真实急停测试、只读诊断工具和本地事件记录。

## 运行

需要 macOS 13 或更高版本、Swift 5.9 或更高版本的开发工具、Python 3，以及提供系统隧道或 macOS 静态 HTTPS 代理的网络工具。无第三方包依赖。在项目根目录运行：

```sh
bash scripts/build-app.sh
open "dist/Mori.app"
```

也可以运行 `swift run Mori` 开发调试。发布包启用 Hardened Runtime，使用本机 ad-hoc 签名，未公证；打包脚本默认只构建 Apple Silicon（arm64）版本。需要 Intel 版本时使用 `bash scripts/build-app.sh x86_64`，需要双架构应用时使用 `bash scripts/build-app.sh universal`。

首次打开处于**观察模式**：会检查环境，但不会终止任何 Claude 进程。先进入「出口与规则」，确认目标国家代码及可选的固定 IP，再在「保护概览」启用保护。

「立即检查」仅位于「保护概览」，用于刷新真实环境。测试页的四种模拟不改变真实保护状态。

关闭主窗口后，应用仍在菜单栏运行。退出应用会停止监控和急停；重开默认回到观察模式，已有锁定保留。当前版本不安装系统守护服务、不配置开机启动。

## 名称与发布保护

应用、进程和发布文件统一使用 **Mori**，应用标识为 `dev.local.mori`；诊断工具为 `mori-diagnostics`。功能、界面中的操作含义、进程匹配规则、网络判定、巡检节奏和急停策略保持原有行为。

`scripts/build-app.sh` 默认执行以下发布保护：

- 在 `.build/` 中创建独立源码副本，对选定的本项目类型名及包含用途线索的字符串做可逆混淆；开发源码保持可读。
- 原样保留持久化属性名、`CodingKeys`、枚举原始值和多行脚本正文，避免破坏 JSON 兼容、SwiftUI 与 WebKit。插值表达式和还原后的字符串值保持一致。
- 移除调试和局部符号，映射构建目录信息，保留 Swift 运行所需元数据，再进行 Hardened Runtime 签名和发布包检查。保护映射只放在 `.build/release-metadata/`，不随应用分发。
- HTTP 探针把原有 curl 配置经有界标准输入管道传递，普通进程参数不再包含 URL、代理端点或 User-Agent；实际 HTTP 请求、代理选路、超时和取消逻辑保持一致，线上 User-Agent 保留兼容值。

这是降低常规进程查看、符号查看和静态字符串搜索便利性的轻量保护，不是运行时解密执行的加密壳。内存、界面、可读日志、保留的元数据和源码仍可能说明用途，不能保证 Claude 或其他有本机分析权限的软件无法识别。`swift run` 和普通 `swift build` 用于开发，不经过发布混淆；发布请使用打包脚本。

升级前请先退出旧应用。首次由 Mori 写入状态时，若新目录尚不存在，会将旧的 `~/Library/Application Support/AgentAccountGuardian/` 整体迁移至 `~/Library/Application Support/Mori/`，保留配置、锁定、事件和 Coffee 历史；只读诊断只读取，不迁移。已有 Mori 状态优先且不被旧状态覆盖；新目录存在但缺少状态文件、旧状态仍存在时会报告冲突并阻止写入。旧生成脚本会随目录保留，使用 Mori 重新点击启动即可生成 `Mori Session.command`。

受管 CLI 新参数为 `--session-cli`，仍接受 `--guarded-cli`。旧的 `swift run AccountGuardian` 和 `swift run guardian-diagnostics` 保留为开发兼容入口，不放入发布应用；旧应用路径需更新为 Mori 路径。

## 安装包

运行以下命令生成发布版 DMG、PKG 和 SHA-256 校验文件：

    bash scripts/build-installer.sh arm64

产物位于 dist/，文件名包含版本号和架构。DMG 内含应用与 Applications 快捷入口，可拖拽安装；PKG 将应用安装到 /Applications。参数也支持 x86_64 和 universal。本机构建使用 ad-hoc 应用签名，PKG 未签名，未进行 Apple 公证。

## 保护规则

| 情况 | 正在运行的 Claude | 从本应用启动 / 手动解锁 |
| --- | --- | --- |
| 代理和出口检查通过 | 保持运行 | 允许，已有锁定仍需手动解锁 |
| 同地区内 IP 变化，未启用指定 IP | 提醒并保持运行 | 允许 |
| 出口地区不符合设置 | 急停并锁定 | 阻止 |
| 已启用指定 IP，出口不一致 | 急停并锁定 | 阻止 |
| 系统 HTTPS 代理端口明确拒绝连接 | 急停并锁定 | 阻止 |
| 无系统 HTTPS 代理，且完整探测路由包含非隧道路径 | 急停并锁定 | 阻止 |
| 保护期间切换系统代理端点或代理/隧道模式 | 急停并锁定，避免进程继续使用旧代理 | 阻止 |
| 网络不通、出口查询超时或结果不可信 | 保持运行，显示未知并重试 | 阻止 |
| 无法读取进程、路由或配置 | 保持运行，显示未知并重试 | 阻止 |

指定 IP 是可选的附加限制，不覆盖目标地区要求。「使用当前出口」只填入待保存设置，需要点击保存。自动检测永远不会更新用户固定的 IP 或目标地区。

本机检查约每 2 秒一次，出口查询在上次结束后约 10 秒再次执行；网络请求有最多约 10 秒的超时，系统调度和命令执行还会增加延迟。网络探针独立于本机巡检，网络超时不会阻塞本机异常检查。锁定保持到用户重新检查并解锁；更改设置、暂停保护或重开应用不会清除锁定。

## 通用网络检测

- 通用网络检查依据 macOS 的代理与路由，无需读取代理客户端的进程、安装路径、配置或订阅，也无需 external-controller。「VPN检测」还核对客户端身份和接管归属，其中仅 NoLock 子页读取下文列出的保存设置。
- 优先读取 macOS 静态 HTTPS 代理，验证端口可连接，并让出口探针显式使用同一个代理；代理拒绝请求不会回退直连。
- 没有系统代理时，核对 `1.1.1.1` 和 `8.8.8.8` 的实际路由都经过现存的 `utun`、`tun`、`ppp`、`ipsec` 或 `wg` 隧道。仅存在虚拟网卡不代表检测通过。
- PAC / 自动代理、仅 SOCKS、仅 HTTP、冲突的按网卡设置，以及无法确认的绕过规则显示「未知」。对 Claude 和出口探针使用 macOS 原生代理 API 确认选路；不涉及这些目标的域名或通配例外（如 `*zhihu.com`、`10.*`）不会阻止检测。涉及受保护目标的绕过规则仍被阻止；IP / CIDR 网段例外仍采用保守阻止策略。不能仅凭客户端品牌推断支持；请使用可确认的系统 HTTPS 代理或隧道配置。
- 路由暂缺、网卡切换或代理连接超时只等待重试，不因检测不到信息急停；明确非隧道路由或端口拒绝连接才触发本机异常。
- 通过所选路径访问 `https://www.cloudflare.com/cdn-cgi/trace`，读取 `ip` 和 `loc`。路径变化会废弃旧出口结果，重新检测。
- HTTP 检测使用 macOS 自带的 `/usr/bin/curl`，每次请求使用新连接，具有超时、取消和响应大小限制；忽略用户 curl 配置，不读取 Cookie 或登录凭据。代理拒绝请求后不回退直连。
- 系统代理模式下，请通过本应用启动 Claude Code：启动器会设置代理环境变量并清除旧的代理和绕过变量。外部终端启动的 CLI 可能忽略系统代理，无法保证与探针路径一致。桌面应用仍依赖自身遵循系统代理；自定义应用代理或分流规则需自行验证。

## 保护对象与启动

进程身份优先使用 `proc_pidpath` 返回的真实路径；该接口失败时，使用 `KERN_PROCARGS2` 中内核保存的可执行路径作为备用，不使用可改写的 `argv[0]` 或 `ps` 显示名授权终止。仅匹配当前用户动态发现的 Claude Desktop 应用与 Claude Code 安装入口。其他软件的 Node / Bun 不会仅因名称进入候选；npm 方式必须匹配 Claude Code 的实际脚本入口。已退出或僵尸候选不阻断检查。

无法核实的真实 Claude 候选会单独提示并阻止新的受管启动/解锁，但不会丢弃已核实的目标。网络异常急停时仍终止已核实的 Claude 进程；无法核实的目标不会凭名称误杀。

可分别选择 Claude Desktop 与 Claude Code。Desktop 通过产品 Bundle ID、系统应用注册和运行进程的外层应用元数据发现，不要求固定目录或文件名；监测与启动复用发现结果。CLI 搜索当前 PATH、常见原生/Homebrew/npm 安装、nvm/asdf/mise/fnm/Volta 入口，并保留原生版本目录中的多个版本。npm 模式根据 `package.json` 的产品名称和 `bin.claude` 声明定位脚本，不依赖 `cli.js` 文件名；支持常见 Node 前置参数及进程工作目录下的相对脚本路径。

特殊 shell 别名、无法解析的 shim 或未覆盖的安装器，可以在「出口与规则 → 安装位置」填写可信的 `.app`、原生 CLI 或官方 npm 包声明的脚本入口（或 `~/`），留空使用自动发现。产品 Bundle ID、npm 包名称和有限的安装器布局仍是匹配约定，不是任意进程的签名认证；纯 shell shim 不作为终止目标。macOS 权限限制、未知 Node 参数等仍可能造成漏检，不能保证所有自定义运行方式；可运行 `mori-diagnostics --list-installations --list-processes` 核对。

Claude Desktop 通过系统应用启动接口打开。Claude Code 在 Terminal 中启动，执行前通过本机私有套接字向同一守护实例申请许可。守护实例重新检查代理路径、出口和进程完整性，在执行前最后一次确认设置和锁定状态。Terminal 使用已核实的程序及脚本路径，无法解析的包装命令会被阻止。CLI 初始工作目录由 Terminal 决定，需要项目上下文时可在终端中切换目录后使用应用生成的受管命令：

```sh
"/你的路径/Mori.app/Contents/MacOS/Mori" --session-cli
```

锁定且保护开启期间，从其他入口启动的匹配进程也会在巡检后终止。直接启动 Claude 无法享受启动前门禁；原始 CLI 命令依然存在。急停先发送 TERM，等待后对仍匹配原身份的进程发送 KILL，可能中断未完成的工作。

## 测试

需要核对已识别的 PID 和本机可执行路径时，可运行 `swift run mori-diagnostics --list-processes`。它不会终止进程，也不会输出会话参数。

```sh
swift test --disable-sandbox
bash scripts/verify-discovery.sh
bash scripts/verify-protection.sh
bash scripts/verify-resources.sh 1000
swift run mori-diagnostics --list-installations
swift run mori-diagnostics --network
bash scripts/check-nolock.sh
bash scripts/check-nolock.sh --local-only
python3 scripts/verify-release.py "dist/Mori.app"
```

自动测试覆盖地区/IP 规则、网络未知策略、持久锁定、手动恢复、过期观测、进程匹配与身份复核。真实终止的自动测试只针对测试创建的 `/bin/sleep` 子进程。

`verify-protection.sh` 先实际编译并比较混淆前后的 Unicode、转义、插值、多行字符串与 Codable 夹具，再对混淆后的源码运行 Release 回归测试。发布包检查核对 Mori 元数据、选定敏感标记、Hardened Runtime 签名和开发资料是否泄露，不代表所有用途线索均已消除。

诊断命令不会启动或终止 Claude，不写入保护状态；未指定网络诊断参数时不发网络请求，`--network`、`--coffee` 启用各自的网络诊断，`--nolock` 默认附带 ChatGPT HTTP 连通性检查（`--local-only` 跳过）。公网 IP 默认不输出，如需查看旧网络/Coffee 诊断取得的 IP，可加 `--show-ip`。

界面「保护测试」提供两层验证：

1. **安全模拟**：代理退出、地区漂移、IP 不匹配、网络超时。使用同一判定与锁定模型，但隔离真实设置和进程。不能替代真实网络验证。
2. **真实急停**：启用保护后，明确确认才终止选中的真实 Claude 并锁定。请先保存工作；测试后在概览重新检查并解锁。

更完整的验收步骤见 [docs/testing.md](docs/testing.md)。

## VPN 检测

打开「VPN检测」后，页面约每 5 秒复核本机状态。稳定识别到 NoLock 或 AKClash 核心及其接管状态后，自动切换到对应子页并执行一次完整检测。同一状态下复用已完成的结果，可手动重检。取消本轮检测后仍会观察客户端交接。离开页面、隐藏或关闭窗口时停止观察并取消进行中的检测，再次显示时先复核本机状态。

两个客户端都使用本机端口 7892。页面分别核对核心实例、监听者和隧道路由，并要求 **System proxy 与 TUN 均已开启且归属当前客户端**。两个核心同时运行时显示冲突，完全退出其中一个后会自动识别剩余客户端。AKClash 子页显示实际接管和经确认路径的 ChatGPT 连通性。诊断结果仅供查看，通用守护策略独立运行。

### NoLock 保存设置

NoLock 子页另行检查物理网卡的 `1.1.1.1` / `1.0.0.1` DNS 设置，以及 NoLock 保存的 DNS 复写、`redir-host` 和 Cloudflare DoH 主上游设置。DNS 结果描述保存的配置，实际查询使用的上游或 DoH 需要另行验证。读取失败或无法确认时显示未知。

`Default nameserver` 用于 DNS 服务器域名引导，`Proxy nameserver` 用于代理节点域名解析。这里配置阿里 DoH `https://223.5.5.5/dns-query#DIRECT` / `https://223.6.6.6/dns-query#DIRECT` 属于允许的加密引导，不会自动判成网站 DNS 泄露；`#DIRECT` 说明连接不经过代理，HTTPS 加密仍保留。阿里会看到交给它的引导/节点域名查询，不能将此配置描述为所有 DNS 都只经过 Cloudflare。

`nameserver-policy` 中，`geosite:cn` 使用上述任一或两个阿里 DoH 直连地址时也符合约定，支持字符串或非空数组。该例外只适用于此中国域名分类；其他域名策略使用非 Cloudflare 上游、包含私网 DNS 或无法识别的配置时仍显示提醒或未知。主 DNS 与后备 DNS 的规则不变，检测也不会修改 NoLock 配置。

当前 NoLock 的校内网模式已实测为组合开关，至少联动 DNS 复写与 Use hosts；关闭校内网模式会同时关闭这两项。说明项不把校内网模式等同于 DNS 复写，也不从复写开关推断校内网模式的实时状态或故障。检测不会切换这些开关、刷新订阅、改写网卡 DNS，也不会退出或重启 NoLock。

### NoLock 命令行诊断

`scripts/check-nolock.sh` 调用 `mori-diagnostics --nolock`。两种入口都按 NoLock 命令行规则检查保存设置和本机网络状态。自动选页、客户端归属复核和交接属于图形界面。

```sh
bash scripts/check-nolock.sh               # 保存配置、本机状态与 ChatGPT HTTP 连通性
bash scripts/check-nolock.sh --local-only  # 跳过 ChatGPT HTTP 检查
swift run mori-diagnostics --nolock
```

脚本通过 SwiftPM 增量构建并运行诊断程序，路径包含空格时也可使用。退出码 `0` 表示没有失败或未知项（可能有提醒），`1` 表示存在失败，`2` 表示存在未知；参数冲突返回 `64`。`--local-only` 不能与 `--network` 或 `--coffee` 混用。

NoLock 检测只读取 `com.noapp` 的 `flutter.config` 单个设置键并筛选所需字段，不导出整个偏好文件，不读取账号凭据、订阅正文或控制器。网络检查仅经 Mori 确认的路径请求 ChatGPT trace，不附带登录 Cookie 或账号凭据。没有已确认路径时不悄悄回退直连。HTTP 结果只表示 Mori 对 ChatGPT 的此次请求是否成功，不证明实际 DNS/DoH，也不代表 Safari、Claude 或所有应用的真实路径。原有 Coffee 与保护概览的检测范围不变。

## 项目结构

```text
Sources/MoriCore/              检测、进程识别、规则与状态持久化
Sources/MoriApp/               SwiftUI 界面、监控与受管启动
Sources/MoriDiagnostics/       只读诊断命令
Tests/MoriCoreTests/           规则、迁移和进程终止测试
scripts/                      应用打包与各尺寸图标绘制
packaging/                    macOS 应用元数据
assets/                       README 图标
docs/                         需求、测试步骤与验证记录
```

源码仓库不包含 `.build/`、`dist/`、个人保护配置或运行日志；按构建命令可在本机生成应用。

## 数据与边界

设置和锁定存于 `~/Library/Application Support/Mori/state.json`，事件存于同目录的 `events.json`，最多保留 200 条。目录权限 0700，文件 0600。设置包含预期 IP 和上次检测 IP；事件不记录账号凭据、订阅 URL 或完整进程参数。当前应用不读取 Claude 密码、Cookie 或 Keychain。

这是进程级急停，不是防火墙。检测到终止之间存在时间窗口；应用未运行、被强制退出或系统睡眠时无法保护。允许网络未知时继续运行也是明确的可用性取舍，不能据此宣称故障时绝不直连。

「Coffee检测」在应用启动时自动执行一次，也可手动重新检测；切换页面或关闭后重开窗口不会重复触发启动检测，也不会随两秒本机巡检重复查询第三方。HTTP 请求使用本应用确认的代理或隧道；网络路径或已观测出口 IP 变化后，旧结果会标记失效。该页会将查询的公网 IP 提交给 ip.net.coffee 获取情报；不传送 Claude 凭据，不调用网站的 /api/session 上报，不加载网站统计脚本。Net.Coffee 接口属于网页所用接口，可能变化或限流，失败显示为未知。

信任分直接读取网站的 trust_score，评分分档、地区列表、DNS/UDP、语言和时区判断适配自 [Net.Coffee 页面脚本](https://ip.net.coffee/claude/claude-page.js?v=20260916a)。不计算自己的信誉分，不用低分触发急停。网站规则中 DNS 空结果、缺少 UDP 候选或仅 IPv6 候选可能仍显示未检测到泄露，这不是完整的安全保证。WebRTC 与设备指纹来自应用内临时 WebKit 环境，不代表 Claude Code；UDP 不经过 HTTPS 代理。Canvas、WebGL 和语言/时区信息仅本地展示。

Coffee 出口历史单独保存于同一数据目录的 coffee-history.json，保留最近 6 条，同一 IP 在 24 小时内不重复记录，可在页面清除。命令行可用 swift run mori-diagnostics --coffee 检查 HTTP 与 DNS 部分；默认隐藏公网 IP，浏览器部分在应用页面查看。

Cloudflare 的出口地区可能与服务商判断不同。一次探针只证明该次请求的路径；两个路由探测不证明所有 Claude 域名都正确分流。当前不完整验证 DNS、STUN/WebRTC、IPv6 旁路、所有代理规则，也不实现参考项目的账号切换、设备指纹调整、时区修改或 root 守护。固定 IP 检查同样不能替代完整网络隔离。

## 致谢

设计参考 [YOURSJEYO/claude-switcher](https://github.com/YOURSJEYO/claude-switcher) 的启动检查与进程急停思路，本项目独立使用 Swift / SwiftUI 实现。不是原项目的完整移植，也不构成账号不受限制的保证。

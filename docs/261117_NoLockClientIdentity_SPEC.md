# VPN检测双客户端子页面与自动切换 SPEC

- 创建日期：2026-11-17（沿用原 SPEC 文件名和需求标识）
- 文档状态：已完成
- 最后更新：2026-11-18（Asia/Singapore，主干提交与发布记录收口）
- 仓库：Muri；应用源码中的产品名称为 Mori。
- 范围：macOS「VPN检测」页面、两个客户端子页、仅供该页使用的检测逻辑和相关测试。
- 发布版本：0.6.1（build 17），universal；沿用已提交的版本元数据。
- 当前授权：功能开发、正式安装及清理已完成；用户现要求将全部改动纳入 main、提交推送到 origin/main，完成后本地停留最新 main，见 12.10。
- 阶段限制：当前仅对齐主干、提交和推送已完成的改动；不新增功能、重新构建/安装、强推或改写已发布历史。前一阶段的本机安装与清理证据仍保留。

> 本文第 1–7 节是 2026-11-18 已确认的当前实施合同。第 8–11 节保留上一阶段实现、发布尝试与菜单改名的历史证据；其中“不做 AKClash 子页”“只令旧报告失效并等待手动重检”“继续打包/安装/推送”等旧阶段约定均不能覆盖本节及当前需求。第 12 节记录本次修订和交接。

## 1. 目标与非目标

### 1.1 目标与用户已确认决策

1. 左侧只有一个「VPN检测」入口，顶层页面标题固定「VPN检测」。根据已确认运行的客户端自动呈现 **NoLock 子页**或 **AKClash 子页**，同时切换副标题、诊断卡片、总态、检查范围和帮助说明，不以全局替换品牌文字代替两个真实子页。
2. 两者固定使用混合端口 `7892`；需要分别判断客户端身份、GUI/核心、监听归属、链路与系统接管。双安装不等于双运行；不能仅用端口、进程通名或继承 bundle ID 识别客户端。
3. 用户明确要求 **AKClash 沿用 NoLock 的“双开”要求**：本页对两个客户端均要求 **System proxy 与 TUN 同时开启并具有该客户端的实时归属证据**。此前讨论中的 AKClash“任选其一即可正常”方案未被采用。
4. 两个已确认客户端的核心同时存活时，显示独立冲突状态，明确提示“请完全退出 NoLock 或 AKClash 中的一个，保留一个代理客户端运行”。不选胜者、不合并成功；用户退出其中一个后，页面自动恢复到剩余客户端子页。
5. 页面可见期间自动发现运行状态及客户端交接；稳定确认新客户端/接管版本后自动完成一次该客户端检测。日常只进行串行本地复核，不每 5 秒重复外网请求。
6. 保持只读诊断。NoLock 从客户端菜单完全退出通常会清理内核/代理/TUN；这仍是用户确认的正常预期，实际残留按证据显示，不自动清理。
7. 开发完成后清理 VPN 页面内无调用、已被替换的旧实现和兼容包装；正在被 CLI、脚本或其他功能使用的实现必须保留。
8. **只修改 VPN检测 页面及仅供该页使用的检测逻辑和相关测试，其他页面均不得改变。** 既有未提交/已暂存改动全部保留，只以进入新开发会话时的快照核对本次新增差异。

### 1.2 非目标与阶段边界

- 不新增客户端选择器、代理管理、自动启动/退出/抢占、端口扫描或自定义端口；不支持两个核心同时工作。
- 不读订阅、账号、数据库、IPC 鉴权参数，不解码 NoLock 配置文件，不要求 TCP external-controller，不发送未经核验的私有 IPC 或带动作的探活命令。
- 不改保护概览、Coffee检测、出口与规则、保护测试、事件记录、全局菜单栏、门禁、锁定、急停、受管启动、通用网络策略、退出流程或持久状态。
- 不把 NoLock 的 DNS/Cloudflare/引导 DNS 规范擅自扩大为 AKClash 的配置要求；用户本次确认共享的是“双开”要求。
- 本次不开发正式发布流程，不改版本号、不打包或替换已安装应用、不提交/推送，也不创建 PLAN、安装依赖或项目治理脚手架。新会话仅实施和验证本需求。

## 2. 当前实现核对与待补缺口

以下依据当前工作树（含上一阶段未提交实现），不能把旧阶段的 PASS 当成本扩展已实现。

| 位置 | 当前行为 | 本次要求 |
| --- | --- | --- |
| `Sources/MoriApp/MoriView.swift` | 入口 rawValue 已改为 VPN检测；VPN 分支副标题仍固定 NoLock；其他分支与通用保护内容在同一文件。 | 只改 VPN 专属标题/副标题/按钮/视图/模型绑定；其他分支、导航顺序和样式不变。 |
| `Sources/MoriApp/NoLockView.swift` | 只有 NoLock 子页及其 DNS/保存设置说明，已有窗口可见性观察。 | 拆成 VPN 壳 + 两个实际子页 + 公共未运行/未确认/冲突/切换状态；复用窗口生命周期，不改其他页面。 |
| `Sources/MoriApp/NoLockModel.swift` | 只在可见且已有非失效报告时复核；变化只令报告失效并停止复核，等待手动检查。 | 无报告/失效/未知/未运行/冲突时也能继续可见期间的轻量观察，稳定交接后自动选页和单次重检。 |
| `Sources/MoriCore/NoLockPageInspection.swift` | 已有页面专用身份、启动身份、监听者/TUN 关联；AKClash 仅作为其他客户端，探针只允许 NoLock。 | 复用已核验采集能力，新增活动客户端选择、两套报告及各自探针门控，保持 legacy CLI 入口独立。 |
| `Sources/MoriCore/NoLockPageCollection.swift` | 已处理 root 的 KERN_PROC_PID/proc_pidpath、负 UID、nettop CSV、残缺输出、单键偏好。 | 保留这些证据边界；NoLock 保存设置只在 NoLock 子页需要时读取，不在 AKClash 路径调用。 |
| `Sources/MoriApp/Entry.swift` | 持有页面模型、传给 MoriView、安排启动检测，并在 Mori 退出时调用页面模型 cancel。 | 如更换 VPN 专用模型，仅允许修改该对象的构造/传递/首检安排/取消引用；原退出顺序和其他对象/菜单行为不变。 |
| `Sources/MoriDiagnostics/main.swift:98`、`scripts/check-resources.swift` | CLI 使用 NoLockInspector.inspect；压力脚本仍使用 NoLockNetworkInspector。 | 这些并非废弃兼容代码。检测行为、输出、退出码、网络范围均不得改变。 |

## 3. 已有证据与使用边界

### 3.1 NoLock 本机只读观察

观察时间：2026-11-17 20:51，Asia/Singapore。以下路径、版本和运行实例是样本证据；PID、接口编号、socket 后缀不得写成产品常量。

| 信号 | 已确认事实 | 实现使用方式 |
| --- | --- | --- |
| 应用包 | `/Applications/Nolock.app`；`CFBundleIdentifier=com.noapp`；`CFBundleExecutable=Nolock`；版本 `3.1.2`，构建 `2026062411`。 | 结合实际应用包元数据与可执行路径核对；安装存在与进程运行分开。 |
| GUI / 内核 | GUI 为包内 `Contents/MacOS/Nolock`；内核为同包 `Contents/MacOS/NolockCore`。样本 GUI PID 45918，核心 PID 45925，核心 PPID 为 GUI，核心以 root 运行，文件带 setuid/setgid 位。 | 核对实际可执行路径及所属应用包；PID、启动身份、父子关系仅用于当前快照关联。root 身份不等于常驻服务。 |
| 签名 | 应用及核心为 adhoc，TeamIdentifier 未设置，代码签名校验通过。 | 不要求开发者 Team ID，不把固定文件哈希作为跨版本识别条件；这些信号也不构成防伪认证。 |
| 监听与协议 | 普通权限 `nettop` 确认该核心监听 `127.0.0.1:7892` TCP，并持有该地址的 UDP socket；HTTP CONNECT 和 SOCKS5 的显式代理 HTTPS 请求均成功。 | 实际监听 PID 与核心身份关联，是代理归属证据；协议或请求成功本身不证明身份。UDP socket 存在不代表已验证 UDP 转发。 |
| 系统代理 | HTTP、HTTPS、SOCKS 均指向 `127.0.0.1:7892`，PAC 关闭。 | 读取实际设置，并关联监听者；不能只看地址与端口。 |
| TUN | 样本接口 `utun4`，地址 `198.18.0.1`；核心在该接口上有监听；到 `1.1.1.1` 的实际路由经该接口。 | 关联实际接口、采样路由及核心在对应接口上的监听证据；不硬编码 `utun4`。普通出站流量经过某隧道不足以证明接口归属。 |
| 保存设置 | `com.noapp` 的 `flutter.config` 内 `patchClashConfig.mixed-port=7892`、`tun.enable=true`、`tun.device=noapp`、`tun.auto-route=false`，`networkProps.systemProxy=true`。 | 保存设置与实时状态分开；`noapp` 不是实际系统接口名，`auto-route=false` 也不能推导实际无 TUN 路由。 |
| 控制器 / IPC | 保存的 `external-controller` 为空，9090/9097 拒绝连接；当前私有 IPC 为 `/tmp/NolockSocket_1620.sock`，启动参数包含鉴权数据。另有两个未被当前实例引用的同模式 socket 文件。 | 不要求 TCP 控制器；不发送私有 IPC 指令，不读取或记录鉴权参数，文件存在仅作弱痕迹。 |
| 配置与服务 | 数据位于 `~/Library/Application Support/com.noapp`；有数据库、编码的 `config.yaml`、profiles、lock、marker。常见 LaunchDaemon/Agent 位置未发现专用条目，当前核心为 GUI 子进程。 | 运行检测不依赖这些残留文件，也不通过解码配置、读取数据库或扫描订阅补证；不把单次进程拓扑扩大成所有版本的生命周期承诺。 |

### 3.2 AKClash 源码证据

核对仓库：`/Volumes/Plextor-SSD-128GB/workspace/github/AKClash`。下表源码路径均相对于该仓库内的 `AKClash-desktop/`，不是 Muri 的运行依赖或配置路径。

| 事实 | 精确源码依据 | 对本需求的约束 |
| --- | --- | --- |
| 默认 mixed port 为 7892；源码允许有效自定义值。 | `src-tauri/src/constants.rs:9`；`src-tauri/src/config/clash.rs:205`。 | 7892 不能辨别客户端。自定义能力是源码事实，但本需求按用户决定不实现自定义端口支持。 |
| 产品名 AKClash，bundle identifier 沿用 Clash Verge；默认 Rust 程序名 `clash-verge`，核心为 `verge-mihomo` / `verge-mihomo-alpha`。 | `src-tauri/tauri.conf.json:16`、`src-tauri/tauri.conf.json:29`、`src-tauri/tauri.conf.json:30`；`src-tauri/Cargo.toml:8`；`src-tauri/src/config/verge.rs:247`。 | 不能只搜 AKClash 进程名；继承的 bundle ID、clash/mihomo 子串不能单独证明产品身份。 |
| 支持 sidecar、服务启动、失败回退；Windows 另有后台交接。 | `src-tauri/src/core/manager/lifecycle.rs:75`、`src-tauri/src/core/manager/lifecycle.rs:99`；`src-tauri/src/core/manager/state.rs:79`；`src-tauri/src/core/service.rs:438`。 | 不要求 AKClash 核心必须是 GUI 直接子进程；优先关联实际核心路径、应用包与监听者。 |
| TCP 控制器默认关闭；支持 IPC；系统代理可为固定代理或 PAC。 | `src-tauri/src/config/verge.rs:400`；`src-tauri/src/enhance/mod.rs:480`；`src-tauri/src/utils/dirs.rs:232`；`src-tauri/src/core/sysopt.rs:136`。 | 控制器不可达不能判断未运行；PAC、IPC 或本机地址不能单独判断身份。 |
| `/commands/visible` 恢复窗口，`/commands/scheme` 执行动作；清理规则使用回环地址及已知端口启发式判断。 | `src-tauri/src/utils/server.rs:68`、`src-tauri/src/utils/server.rs:115`；`src-tauri/src/feat/proxy_cleanup.rs:9`、`src-tauri/src/feat/proxy_cleanup.rs:86`。 | 禁用这些动作接口做探活；不移植清理规则充当身份规则。 |

## 4. 实现说明与功能需求

### R1. 身份、运行与归属证据

- 分别记录 NoLock/AKClash GUI 和核心。NoLock 使用真实路径、包内 `com.noapp`/主程序元数据与启动身份交叉核对；AKClash 使用包内产品名 AKClash、真实核心路径、应用包关联和启动身份。通用 clash/mihomo 名称、Clash Verge 继承标识、端口或另一客户端缺席都不能单独证明身份。
- PID 必须绑定微秒级启动身份及真实可执行路径；复核实例消失、PID 复用、路径/身份变化时立即废弃旧关联。不硬编码 PID、hash、Team ID、socket 后缀或 utun 编号。
- 保留普通权限 `proc_pidpath` + `KERN_PROC_PID` 的已核验只读方式，不为 root 读取 `KERN_PROCARGS`。仅完整成功的枚举才能给“未检出”，失败/截断/权限拒绝/无法识别为“未确认”。
- 7892 监听者先取可得的 lsof PID，再用目标核心的单次 `nettop -n -L 1 -p <PID> -J interface,state` 补证。root 在 lsof 不可见不等于无监听；不能 sudo 或安装 helper。
- TUN 只认可真实接口/采样路由与对应核心的本地 Listen 关联；普通 Established 连接经过 utun 不构成归属。只提取必要的本地端口、状态、接口和 PID，禁止完整连接列表、远端地址及参数进入页面/日志/序列化报告。
- AKClash 支持服务核心。GUI 缺席和非直接父子关系不能直接判为未运行或异常；仅描述已观察到的 GUI/核心状态，不在无证据时宣称已确认具体服务方式。

### R2. 一个页面入口、两个真实子页与公共状态

顶层大标题始终为“VPN检测”。副标题和首张卡片随活动客户端切换，例如“检查 NoLock 的代理、TUN 与 DNS，保持网络配置不变”“检查 AKClash 的运行状态、系统接管与连通性”。保持当前组件风格，不新增侧栏入口或手动客户端切换器。

| 证据条件 | 显示位置和内容 |
| --- | --- |
| 仅一个已确认 NoLock 核心 | NoLock 子页；首卡“NoLock 只读诊断”。GUI 缺席仍显示“发现 NoLock 核心，GUI 未检出”的提醒，不认作正常完全退出。 |
| 仅一个已确认 AKClash 核心 | AKClash 子页；首卡“AKClash 只读诊断”；GUI 缺席作为事实提示，不因服务核心缺少 GUI 而阻止正常归属检查。 |
| 两个产品核心同时存活，或多个实例争用同一端点 | 独立冲突状态；两个产品均确认时明确列出 NoLock 与 AKClash，并提示完全退出其中一个。多个同产品实例/第三方归属冲突使用准确的其他冲突文案，不捏造另一产品正在运行。 |
| 两者均未检出且无接管残留 | 公共未运行状态：“未检测到运行中的代理客户端”，说明可手动启动 NoLock 或 AKClash，不标红为仍在运行的 NoLock 故障。 |
| 仅 GUI、核心未就绪 | 公共启动中/未就绪状态，说明实际 GUI 对象；不能由 GUI 或安装包直接得到正常子页总态。 |
| 身份枚举不完整或客户端身份不可确认 | 公共“状态未确认”，说明缺失证据；不按端口猜客户端。已确认客户端但端点/TUN 归属不符，可在该子页显示相应未确认/归属冲突，不给通过。 |
| 无核心但本机系统代理残留且端点拒绝 | 公共残留提醒，列出实际不可用设置；不自动清理。 |
| 检测过程中客户端或接管发生变化 | 公共“正在重新识别代理客户端”；旧子页报告、通过计数和绿色结论立即失效，不短暂套用到新客户端。 |

子页选择由已核验核心身份决定，不能由外网成功或某客户端的保存配置决定。双安装、两个 GUI 或两份配置共存本身不触发双运行。两个已确认核心同时存活即冲突，即使当前只有其中一个拿到 7892，也不按监听者选一个继续成功检测。

### R3. 两页的“双开”要求及内容隔离

两页总态都只在对应客户端身份稳定、没有多核心冲突、必需项目及网络结果满足时才允许通过；未知不能当通过，保存配置通过数不能替代实时接管。

共同必需条件：

1. 实际系统 HTTPS 代理符合既有解析约定，目标为本机固定 7892，TCP 可连接，监听者绑定当前客户端核心。
2. TUN 的真实接口与既有两条采样路由可核验，并具有当前客户端核心的 Listen/接口关联。部分直连保留分流提醒，采样缺失或归属不明为未确认，不直接宣称 DNS 泄露。
3. System proxy 或 TUN 任一未满足均不能总体通过；另一条路径成功或 ChatGPT 成功不能抵消缺失。PAC/自动代理不是“已确认静态 HTTPS 代理”，仍需显示未确认。

**NoLock 子页**保留现有保存的 System proxy/TUN 开关检查、物理网卡 DNS、DNS 复写、redir-host、Cloudflare DoH 主上游、域名策略、后备/引导 DNS 和校内网联动说明；单键读取仍只限 `com.noapp` 的 `flutter.config`。保存设置与实时证据分区、分别标注时间和范围，不宣称保存值一定生效。

**AKClash 子页**包含该客户端 GUI/核心、7892 监听者、TCP、实际系统 HTTPS 代理、TUN/路由、双开约定及 ChatGPT 本次请求。双开是当前页面的用户约定，不宣称 AKClash 产品自身强制双开。只读当前生效接管即可判断该项，不以未经核验的 AKClash 配置文件、保存开关或控制器成为总体通过的前提。

AKClash 子页不读取/渲染 NoLock 保存配置、NoLock DNS 合规项和 NoLock 校内网帮助，也不简单把 Cloudflare/redir-host 等文案换成 AKClash。可展示只读物理网卡 DNS 事实，但不把 NoLock 的固定 DNS 值套作 AKClash 合规标准；实际 DNS/DoH 未验证需明确范围，作为说明而非伪造安全通过。本轮不新增 AKClash 订阅/配置/DNS 文件扫描。

### R4. 双运行提示与自动恢复

- 双运行提示：“检测到 NoLock 与 AKClash 同时运行。请从客户端菜单完全退出其中一个，保留一个代理客户端运行。”补充关闭窗口不等于完全退出的操作说明。
- 显示两个客户端已确认的核心运行事实、7892 当前归属及缺失证据；不合并两者的代理/TUN/外网结果为一次成功。
- 进入冲突立即取消旧的完整检测、挂起请求和旧任务发布资格；冲突期间不发送外网探针，只继续页面可见期间的本地观察。
- 不提供“自动关闭”“自动修复”“切换系统代理”等动作。用户自行完全退出一个后，本地观察确认只剩一个稳定客户端，自动进入对应子页并检测一次，无需重开 Mori 或先点手动检测。
- 冲突退出后若仍有残留/未知，则显示真实残留/未知并继续本地观察，不为了恢复绿色忽略证据。

### R5. 网络请求与隐私边界

- 只使用既有 `https://chatgpt.com/cdn-cgi/trace` HTTPS 端点、HTTP CONNECT/已确认隧道传输；保留 7 秒超时、16,384 字节上限、证书校验、禁止重定向、无账号凭据等原实现约束。不新增 example.com、DNS、Cloudflare 专项或第二套 SOCKS5 外网请求。
- 活动客户端为 NoLock 时只允许 NoLock 关联路径，活动客户端为 AKClash 时只允许 AKClash 关联路径。首次采集、请求前与返回后都核对客户端/监听者/接管版本；同一个 7892 的拥有者变化也必须取消并废弃旧结果。
- 所选路径属于其他、未知、冲突或另一客户端时显示“未发送请求：当前路径未确认属于当前客户端”。不换用另一客户端或普通直连兜底。
- 双开未满足时，可按既有安全路径规则独立检查已归属的一条路径，但不能因此总体通过；系统 HTTPS 代理已启用但失效时不绕过既有路径选择规则偷换直连/TUN。
- 成功只证明这次请求，不代表 Safari、Claude 或所有应用路径，不证明实际 DNS/DoH。NoLock、AKClash 和公共状态的帮助文案必须符合各自的证据范围。
- 不访问控制器、动作 HTTP 路由、scheme 或私有 IPC，不读取鉴权参数。控制器关闭不影响运行身份判断。

### R6. 自动切换、重检与资源生命周期

- 自动首检归属 VPN 页面首次可见生命周期，只安排一次；应用启动处如保留入口安排，仅作用于 VPN 模型，不在隐藏页面持续工作。不得改变 Coffee 或其他页面的启动行为。
- VPN 页可见时，每 5 秒发起一次串行本地复核；重新显示时立即复核。即使当前无报告、报告失效、未运行、未知或冲突，也继续本地观察，以便用户启动/退出客户端后自动恢复。
- 本地复核只读进程身份、固定端点、实际系统代理、接口与已有采样路由，不重读保存配置/DNS，不发外网请求。沿用 Command 的超时、取消和输出上限；nettop 单次采样，无常驻子进程或无限重试。
- 首次稳定确认活动客户端，或核心 PID/启动身份/路径、监听者、系统代理或 TUN 路径形成新的稳定版本时，自动选择子页并安排一次完整检测。将一次发现变化与后续独立复核/请求前采样对应，确认稳定后再发布客户端报告，避免短暂交接造成闪动或旧成功回填。
- 对同一个稳定版本，持续轮询不得重复完整检测。网络超时、403 或未知结果不会自行触发外网重试；保留手动“重新检测”。同客户端切页/重开窗口不重跑有效版本的完整检查，新客户端/新接管版本例外。
- 变化出现立即失效旧报告，取消旧任务和网络请求；客户端、报告、计数、阶段文案和异步结果都受 generation/版本约束。即使旧任务忽略取消晚返回，也不能覆盖新客户端。
- 同一时刻最多一轮完整检测、一轮串行本地复核，不积压；完整检测采本地状态时与轻量复核协调串行，网络等待阶段仍可发现交接并取消请求。
- VPN 的“取消本次检测”只取消当前完整检测并记住已取消的版本，本地身份观察继续；相同版本不自动重新启动，手动重检或新的稳定客户端/接管版本才重新检查。应用退出使用的模型 cancel/停止入口必须取消完整任务及本地观察，保持既有退出语义。
- 页面离开、窗口隐藏/最小化/关闭、应用退出或模型释放时停止本地观察并取消挂起工作。重新显示时先复核再决定是否需要新检测；保留现有只属于 VPN 页的窗口可见性观察与清理，不修改全局窗口处理。

### R7. 废弃代码与兼容包装清理

- 完成两个子页后，按实际引用链清理只属于 VPN 页、已被新逻辑替代的旧模型/报告分支、无调用 helper、重复采集/轮询、旧的手动失效专属分支、临时开关以及仅为旧类名保留的别名/转发包装。
- 正常路径只有一个权威的活动客户端选择和任务生命周期来源；不保留“旧 NoLock 整页 + 新 VPN 整页”两套同时运行的检测模型。可保留实际被 NoLock 子页使用的 NoLock 命名组件，不为改名制造无价值迁移。
- 删除前先检索全部消费者（含 Entry/MoriView、CLI、脚本、测试及条件编译的呈现 harness），迁移页面内调用并证明其覆盖已转移。说明删除项、引用核对和对应测试，不靠删测试或放宽断言变绿。
- `NoLockInspector.inspect()`、共享 `NoLockReport`、`NoLockNetworkInspector`、旧 CLI 选项、兼容开发产品及持久化迁移仍有非页面消费者，不属于此次“废弃兼容代码”清理目标。不得从 Package.swift、CLI、MoriIdentity、StateStore 等扩散删除。
- 原 A02/A18 等页面断言因已确认产品规则改变，可更新为新的 AKClash 子页/自动切换断言，并在记录说明旧→新语义；保留反向安全断言和原有共享层测试，不跳过/弱化。

## 5. 变更范围与隔离约束

新会话先记录当前工作树、暂存区和页面外文件的内容基线，保留前序所有既有改动。以下是后续开发的唯一白名单；本次文档会话只改本文。

| 文件范围 | 允许的目的与限制 |
| --- | --- |
| `Sources/MoriApp/NoLockModel.swift`、`NoLockView.swift` | 调整/拆分为 VPN 壳、NoLock 子页、AKClash 子页及唯一生命周期；允许在迁移完成后删除已无消费者的旧页面文件。 |
| 新增 `Sources/MoriApp/VPN*`、`NoLock*`、`AKClash*` 页面专用 Swift 文件 | 两个子页、公共状态、页面模型和该页可见性观察；不得改其他 View/Model。 |
| `Sources/MoriCore/NoLockPage*.swift`、新增 `VPNPage*.swift` / `AKClashPage*.swift` | 页面专用身份、选择、报告、归属及网络门控；可重组或删除已由新页面逻辑完全替代的文件/类型。 |
| `Sources/MoriApp/MoriView.swift` | 仅 VPN 分支的模型参数/绑定、子页调用、固定标题、动态副标题、检测/取消按钮及本页事件转发；其他 page case、侧栏顺序/样式、页头/页脚共用布局与操作不变。 |
| `Sources/MoriApp/Entry.swift` | 仅 VPN 模型构造/参数传递/首检安排/取消目标的最小接线；不能改变退出确认、保护/Coffee 生命周期、菜单栏或全局窗口行为。 |
| `Tests/MoriCoreTests/NoLockPage*Tests.swift`、新增 `VPNPage*Tests.swift` / `AKClashPage*Tests.swift` | 双客户端身份、报告、门控、隐私、时序与清理回归；可迁移被替代的页面测试并保留覆盖。 |
| `Tests/MoriAppTests/VPN*Tests.swift` / `NoLockPage*Tests.swift` / `AKClash*Tests.swift` | 真实子页渲染、模型状态/交互、窗口可见性与异步隔离；沿用现有测试目标，不改 Package.swift。 |
| 本 SPEC | 状态、最后更新、验收映射、实测/失败/未覆盖和清理记录；不创建新 SPEC/PLAN 或改文档布局。 |

其余文件均不得新增功能改动：`NoLockInspection.swift`、`NoLockNetworkInspection.swift`、LocalInspector、SystemProxyParser、NetworkTransport、ProbeHTTP、MoriModel、MoriPolicy、StateStore、MoriIdentity、CLI/脚本、其他页面和 Package.swift 均只读复用。README、docs/testing.md、docs/verification.md、packaging、版本元数据及前序暂存改动本轮保持原样，不回滚也不继续发布。

范围核对使用“新会话开始快照 → 最终工作树”的增量，不能把全部 HEAD 差异都误认为本轮改动或擅自清理旧工作。若现有白名单内不能满足需求，先收缩为页面内部解决，不以此为由重构保护模型或清理整个仓库。

## 6. 验收标准

A01–A20 沿用原 ID，以下是本次更新后的期望；第 9 节的旧映射/旧 PASS 仅是历史证据。新子页/切换必须另有覆盖最终代码的证据。异常和交接使用注入快照/命令输出夹具，不真实启停 VPN、切换代理或创建 TUN。

| ID | 输入/场景 | 当前预期 |
| --- | --- | --- |
| A01 | 双安装，只有 NoLock 核心，7892/TUN 关联正确 | 自动显示 NoLock 子页，保留既有 DNS 检查；仅沿 NoLock 路径探测。 |
| A02 | 只有 AKClash 核心，7892/系统代理/TUN 均关联 AKClash；NoLock 保存值正常 | 自动显示 AKClash 子页，可经 AKClash 关联路径执行既有探针；不读取/合并 NoLock 保存配置，不显示 NoLock 总体通过。 |
| A03 | 两者无核心，旧配置/marker/lock/socket 尚存 | 公共未运行；若代理残留且拒绝则准确提醒，不清理、不把静态痕迹当运行。 |
| A04 | 完全退出 NoLock 后清理干净 | 本地观察自动进入未运行或剩余 AKClash 子页；旧绿色立即失效，不误报仍在运行的 NoLock 端口拒绝。 |
| A05 | 两者在同一个 7892 上交接，transport 不变 | PID/启动身份/监听者变化使旧结果失效，取消旧任务，稳定后自动切页/检测一次。 |
| A06 | 某客户端核心存活，7892 属于第三方 | 运行与归属分开；不把第三方链路当该客户端通过，不发归属不明的请求。 |
| A07 | GUI 存在但核心未就绪；或核心单独存在 | GUI-only 显示未就绪；NoLock 核心单独存在提醒，AKClash 服务核心不强制 GUI/父子关系。 |
| A08 | TCP external-controller 关闭，9090/9097 不通 | 两客户端的身份/端口/TUN 判断不受影响，不新增控制器或 IPC 前提。 |
| A09 | lsof 漏 root、nettop 可补证；或归属读取全失败 | 前者正确归属，后者未确认；不提权，不把权限问题判为未运行。 |
| A10 | 可见 utun 但无当前核心 Listen 关联；部分直连/缺失 | 当前子页准确显示归属未知、分流提醒或采样未知，不据此推断 DNS 泄露。 |
| A11 | NoLock 或 AKClash 仅系统代理/TUN 其中一个正常 | 两页都不能总体通过；单一路径/HTTPS 成功不能抵消双开必需项。 |
| A12 | AKClash 使用 PAC 或服务核心 | 按真实包/核心路径识别；服务模式不要求 GUI 直接父子；PAC 不能冒充静态 HTTPS 代理通过。 |
| A13 | 两客户端核心同时存活/端点归属冲突 | 冲突页准确提示完全退出一个；停止外网请求，不选监听胜者；继续本地观察自动恢复。 |
| A14 | 两个安装包或两个 GUI，仅一个核心 | 不报双核运行；按唯一已确认核心显示对应子页。 |
| A15 | 保存/实际端口不是固定 7892 | 提醒超出约定，不扫描、不发现自定义端口、不自动修改。 |
| A16 | 冒名、包元数据不符/不可读、PID 复用 | 不误认；不符为其他，不可读为未知，过期关联废弃。 |
| A17 | TCP 可连但 HTTPS 超时/TLS/403/HTML/重定向 | TCP 与请求结论分开；保留既有 HTTP 规则，不将任意 HTML 200 当有效 trace。 |
| A18 | 切页、隐藏/关闭/最小化、取消后重检、超时/截断 | 可见时本地串行观察；隐藏停止；同稳定版本完整检查去重；新版本自动检查；旧任务不能覆盖新页，无常驻子进程或资源增长。 |
| A19 | 夹具含鉴权参数、远端连接、账号字段 | 这些数据不进报告；NoLock 只读单键，AKClash 路径不读取 NoLock 偏好，不扫订阅/数据库/控制器。 |
| A20 | 其他页面、通用策略、CLI/脚本使用原夹具 | 状态、网络范围、门禁、急停、日志、输出和退出码不变；页面外文件相对新会话基线不变，仅允许 VPN 接线例外。 |

新增的用户可见验收必须在真实视图或组件/模型交互层断言；仅 API/枚举测试不算子页交付。

| ID | 用户位置/动作或场景 | 必须观察到的结果与覆盖 |
| --- | --- | --- |
| B01 | 进入 VPN检测，夹具只有 NoLock | 固定 VPN 标题，NoLock 副标题/首卡、保存设置、DNS 帮助实际渲染；NoLock 子页通过条件未变。 |
| B02 | 进入 VPN检测，夹具只有 AKClash 且双开/归属/trace 正常 | AKClash 副标题、首卡、GUI/核心、端口、接管、请求实际渲染并可通过；没有 NoLock 保存设置/DNS 规范/主结论。 |
| B03 | AKClash 只有系统代理，或只有 TUN 可用 | 分别渲染缺失的必需项与不通过总态；不能采用先前讨论的“任一可用即可通过”。 |
| B04 | VPN 页显示期间 NoLock→AKClash，端口不变 | 无手动点击自动切换副标题、子页、计数、规则与请求归属；旧结果先失效，旧请求晚返回不能覆盖 AKClash。 |
| B05 | AKClash→NoLock，含旧 AKClash 请求尚未完成 | 反向切换同样自动且隔离；恢复 NoLock 自己的 DNS/保存设置，不保留 AKClash 结论。 |
| B06 | 两个核心同时出现，不论谁监听 7892 | 渲染两个客户端运行事实及“请完全退出其中一个”；请求数不增长，没有自动退出/修复按钮。 |
| B07 | 冲突页可见，用户行为用夹具模拟退出一个 | 无需重开/手动重检，自动进入剩余客户端并检测一次；若实际证据仍残留/未知则准确保留提示。 |
| B08 | 公共未运行→任一已确认客户端 | 无既有报告也继续发现，自动显示正确子页；静态配置不能触发页面选择。 |
| B09 | 公共未知→可确认客户端；或已确认→权限/输出失败 | 前者自动恢复，后者撤下旧成功并准确未确认；未知阶段不发送外网请求。 |
| B10 | GUI 两个、核心一个；AKClash 只有服务核心 | 不误报双运行，按实际核心选页；服务核心缺 GUI 不产生虚假的未运行。 |
| B11 | 同稳定版本连续多次本地复核、切页重入、窗口重开 | 本地观察串行、外网请求不重复；手动重检可额外一次，稳定新版本只触发一次。 |
| B12 | 用户点“取消本次检测” | 当前完整任务/请求取消，同版本不自动重试；仍能本地发现新的客户端版本；应用退出/模型停止则所有任务均停止。 |
| B13 | 快速交接、PID 复用、同端口拥有者变化、TUN 编号变化 | 版本守卫覆盖子页/阶段/计数/报告；确认稳定前无旧绿色，挂起任务不排队、不发布过期结果。 |
| B14 | 页离开、窗口 orderOut/最小化/关闭、模型释放 | 真实窗口/模型测试证明采集与请求取消，观察者释放；恢复显示先复核；应用其他窗口逻辑未改。 |
| B15 | AKClash 检测夹具中 NoLock 偏好读取会失败或抛出 | AKClash 子页仍可正确完成；NoLock 读取次数为 0；帮助与报告不混入另一客户端配置。 |
| B16 | 两页中只有普通连接经过隧道/第三方端口能代理 | 显示归属未确认且不发送相应请求；未伪造 TUN/客户端通过。 |
| B17 | 清理完成后的引用、文件和测试核对 | 页面内废弃 helper/重复模型/旧别名包装已移除，所有原消费者已迁移；仍被 CLI/脚本使用的共享代码保留，测试未被删除来掩盖缺失。 |
| B18 | 默认进入其他页面、返回 VPN 页、运行原 CLI 夹具 | 其他标题/副标题/布局/按钮/状态和 CLI 输出/退出码不变；新增差异严格在第 5 节白名单。 |

## 7. 验证计划、完成标准与设计取舍

### 7.1 新会话实施与验证

1. 先保存当前源码/测试/页面外文件及暂存状态基线，再复现“AKClash 无子页”“只标失效不自动切换”“双开规则未应用 AKClash”等缺口；高风险状态/并发逻辑先加能失败的夹具测试。
2. 执行现有 `swift test --disable-sandbox --filter NoLock`；新增 VPN 页面测试采用 `VPNPage…Tests` 命名后执行 `swift test --disable-sandbox --filter VPN`；随后 `swift test --disable-sandbox`。允许所需开发编译，不运行发布/安装脚本，不改 Package.swift。
3. 呈现层必须覆盖 B01–B18：真实 NoLock 子页、AKClash 子页、公共状态及实际标题/副标题/检查行；注入检测器/时钟验证自动切换、去重、取消、旧任务隔离和窗口行为。可沿用现有 NSHostingView/ImageRenderer/OCR 方式或现有 MoriAppTests 目标，避免测试只镜像实现或断言控件存在。
4. NoLock 原 DNS/HTTP/取消/超时/隐私测试保留，更新旧页面断言时注明需求变更原因。NoLock/AKClash 均须有正例与第三方/未知/冲突反例，所有状态迁移双向覆盖。
5. 使用 `rg` 核对页面清理后的引用；以新会话基线验证白名单、无页面外新增变化；同夹具比较 legacy 检查项、通用路径决策、CLI 输出/退出码，不能只凭编译声称其他页面未变。执行 `git diff --check`。
6. 不启动/退出 NoLock、AKClash，不改本机代理/TUN/DNS/路由/订阅，不对真实 Claude 执行终止；异常、交接、双运行全用夹具。可只读观察当前本机状态，但不得据此声称真实切换实测。
7. 将最终命令、PASS/FAIL、每项验收映射、清理清单、未覆盖项写回本文并更新状态/最后更新。此前的 46/128/85 或 build 16/17 记录不是本扩展的验收结果；不得复用旧截图/旧测试输出宣称双页和自动切换已完成。

### 7.2 外部参照与设计取舍

已有 NoLock/AKClash 源码与本机只读证据是本次事实来源；没有引入新协议、持久化、依赖或对外契约，不以额外互联网调研替代已确认需求。

| 决策 | 方案及取舍 | 结论与确认方式 |
| --- | --- | --- |
| 两个子页 | 最小文字替换会混入 NoLock DNS/规则；共用 VPN 壳/身份采集/生命周期、分别渲染两套内容可隔离规则，避免两套后台任务 | 采用后者，用户确认 |
| AKClash 通过标准 | 按自身可选模式 vs 本页要求 System proxy 与 TUN 同时开启 | 用户明确确认“双开”；不再询问或采用任选其一方案 |
| 自动刷新 | 每 5 秒完整外网检测 vs 本地观察 + 稳定版本单次完整检测 | 采用后者，用户确认；首次可见首检与同版本去重是范围内实现细节 |
| 双运行处理 | 按监听者挑选胜者 vs 独立冲突提示、用户完全退出一个后自动恢复 | 采用后者，用户确认；保持只读 |
| 兼容与清理 | 保留旧整页并叠加新页 vs 迁移页面消费者后删除无用旧实现 | 采用后者，用户确认；CLI/脚本仍使用的共享入口不属于废弃代码 |

### 7.3 独立核对与完成标准

本扩展跨页面采集/模型/呈现契约，需要开发完成后的页面范围独立 Review。由未参与实现的新审查者基于本次增量、A01–A20/B01–B18 与原有边界核对，可沿用指定技能目录的同级 `open-code-review-delegate`。不为评审安装依赖/脚手架或推送；现有 OCR 工具不可用时如实记录工具缺口，并以实际 diff/引用/测试开展可行的独立核对，不把主开发自查写成独立 Review 通过。所需核对未完成要明确交付缺口。

完成标准：两个真实子页根据已确认运行类型自动呈现；两客户端执行双开要求；冲突提示明确且解除后自动恢复；任务/结果按客户端与版本隔离；页面内无用旧代码已清理且非页面消费者不变；新增验收及必要复核有覆盖最终代码的证据。当前只交付修订 SPEC 与开发会话交接，不在本会话实施，也不继续此前打包/安装/提交/推送。

---

以下第 8–11 节为 2026-11-17 历史记录，保留原文以追溯。其完成结论只覆盖当时范围，不能作为上述新增需求已实现的证据；新的实施以第 1–7 节为准。

## 8. 实施记录（2026-11-17）

- 使用指定 `dev/SKILL.md` 的 SPEC 模式；没有安装、复制技能或引入治理目录。项目及父目录未发现适用的 AGENTS.md / CLAUDE.md。
- 最初读取 `.build/manifest.pif` 出现 I/O code 92；保留原缓存，先增加 `--scratch-path /tmp/muri-nolock-dev/build` 继续验证。稍后原始命令已可执行；最终聚焦、全量及编译均使用原命令通过。未删除或手工修复缓存。这是阶段性验证位置调整，不改变功能或测试范围。
- 首个 A02 反例针对旧页面的共享检测入口复现：7892 可连接却不属于 NoLock 时，仍输出 NoLock 代理通过，两条断言 FAIL。修复通过新增页面包装层完成；共享入口和原断言保持原状。
- 指定技能的 `harness-init/references/claude-md-guide.md` 不存在；没有要求回写项目入口，也未创建入口文件。
- 同级元数据脚本只扫描 `docs/astack`，执行 `list` 返回“无匹配需求”（退出 0），不代表本 SPEC 被校验。本项目沿用 `docs/261117_NoLockClientIdentity_SPEC.md`；不迁移、重命名或安装脚手架。以现有路径检查状态、验收条目、命令及范围。

呈现层验证额外使用同白名单下的 `NoLockPagePresentationTests.swift`，显式编译真实 NoLockModel / NoLockView，并使用 SwiftUI ImageRenderer + Vision OCR 检查实际渲染内容；夹具驱动生命周期，不启动 Mori 的保护模型。异常与交接不切换真实客户端。


## 9. 验收映射与验证记录

### 9.1 实际实现与边界

- 新增 `Sources/MoriCore/NoLockPageInspection.swift`：页面专用报告/总态、身份与归属判断、请求前后复核、固定端口门控和失效指纹。请求前额外复核一次，避免较慢的保存设置/DNS 读取期间已经发生交接。
- 新增 `Sources/MoriCore/NoLockPageCollection.swift`：只读进程枚举、真实路径、包元数据、微秒级启动身份、固定 7892 监听与核心 TUN Listen 关联。root 的 `PROC_PIDTBSDINFO` 在本机被拒绝，实测 `proc_pidpath` 与 `KERN_PROC_PID` 可读，因此使用后者取得启动身份，不读取 `KERN_PROCARGS` 或鉴权参数。兼容负系统 UID、nettop CSV 末尾分隔符和无状态 UDP 行；残缺/混入其他 PID 的输出不生成归属。
- `Sources/MoriApp/NoLockModel.swift`：保持现有启动/重检/取消/transport/IP 事件接口；新报告隔离于保护模型。串行复核只调用本地 sample，不重读配置/DNS，不发外网请求；默认每次完成后等待 5 秒，无排队或重叠。页面重新可见时立即复核，改变/读失败只令报告失效，等待手动重检。
- `Sources/MoriApp/NoLockView.swift`：身份、GUI/核心、监听归属、接管、ChatGPT、物理网卡 DNS 和 NoLock 保存设置分区；总态与保存设置计数隔离。真实 NSHostingView 测试复现了保留窗口隐藏时 `onDisappear` 不触发，故仅在本页观察所属窗口可见性、最小化和关闭，并在卸载时移除观察。无管理或修复动作。
- 新增测试均为 `Tests/MoriCoreTests/NoLockPage*Tests.swift`。呈现测试通过显式编译开关运行，不修改 Package.swift 或安装依赖；正常 Swift 测试还保留全部原测试。
- 原 `NoLockInspection.swift`、`NoLockNetworkInspection.swift`、CLI、脚本、通用网络/保护模型、导航和其他页面均未修改。与进入本任务时保存的 SHA-256 基线相比，只有两个既有 NoLock 页面文件改变，其他 44 个已跟踪 Sources/Tests/scripts 文件逐字节一致；新增 6 文件均在白名单（含本文）。没有 PLAN、提交、推送、安装包或发布。

### 9.2 A01–A20 映射

以下 `testA…` 均位于 `NoLockPageInspectionTests.swift`；`rendered/*.png` 与 OCR 文本、执行日志位于 `/tmp/muri-nolock-dev`，不是持久诊断日志。页面测试使用真实 NoLockView / NoLockModel 组件，异常场景使用注入夹具。

| ID | 实现与验证证据 | 结论 |
| --- | --- | --- |
| A01 | `transport` 仅接受 NoLock 关联路径；`testA01…` 保留原 DNS 检查；active/live 实际渲染逐行断言。当前实机 GUI、root 核心、7892、TUN 及 ChatGPT 均确认通过。 | PASS |
| A02 | 页面独立 `otherClient` 总态和探针门控；`testA02…` 验证请求数为 0、运行通过数为 0，保存配置仍单列；akclash 图验证顶部、监听者和“未发送请求”实际渲染。 | PASS |
| A03 | `testA03A04…` 区分干净未运行与不可用代理残留；inactive/residue 图验证说明/提醒及拒绝连接文案。干净未运行的实时代理/TUN 不再标红。未扫描或清理 marker/lock/socket。 | PASS |
| A04 | 相同测试确认干净退出快照使旧 revision 失效；复核消费端验证变化使旧报告褪色、停止复核。退出清理按已确认正常行为构造夹具，未真实退出客户端。 | PASS（夹具） |
| A05 | `testA05…` 覆盖请求前/请求中交接；transport 不变仍失效。呈现 harness 验证旧任务不能覆盖新任务、同端口复核使顶部变为失效提示，绿色像素显著消失。 | PASS |
| A06 | `testA06…` 分开确认 NoLock 核心与第三方监听；端点不通过、不请求，页面总态冲突。conflict 图验证冲突与不请求文案。 | PASS |
| A07 | `testA07…` 分开 GUI/core 状态；starting/core-only 图验证“核心尚未就绪”“GUI 未检出”。 | PASS |
| A08 | `testA08A09…` 断言采集命令只有 ps/lsof/nettop，没有控制器或 IPC 前提；当前未使用 TCP 控制器完成实机判断。 | PASS |
| A09 | 同一测试覆盖 root 在 lsof 不可见时由 nettop 补证；另有不可读归属、原生 CSV、UDP 行测试。所有归属读取失败时保留已确认进程，端点总态未知、请求数为 0。实机 root 关联通过。 | PASS |
| A10 | `testA10…` 核验 TUN Listen 关联、分流/缺失路由及接口变化失效；unknown 图逐行验证“系统隧道可见，NoLock 归属未确认”，沿用分流提醒，不推断 DNS 泄露。 | PASS |
| A11 | `testA11…` 任一保存开关关闭、或缺失实际 HTTPS 代理均不能总体通过；可归属 TUN 路径仍可独立探测。failure-narrow 图验证红色顶部和实际关闭项，640 pt 下自然换行。 | PASS |
| A12 | `testA12…` 验证无 GUI 父子关系的 AKClash 服务核心及 PAC；继承 bundle ID 不区分产品，产品元数据不符归其他，PAC 不强行推断端点。 | PASS |
| A13 | `testA13…` 覆盖双核心及多个监听者，均阻断请求；conflict 图验证冲突总态，未实现双运行、抢占或修复。 | PASS |
| A14 | `testA14…` 两个 GUI 仅一个核心仍可按 NoLock 正常评估；安装文件不参与运行证据，不按 GUI 数量生成冲突。 | PASS |
| A15 | `testA15…` 保存或实际代理端口非 7892 提醒/阻断；命令只查询 7892，无端口扫描/修改。 | PASS |
| A16 | `testA16…` 覆盖包信息不符/不可读、冒用名称/路径、PID 启动身份变化及采集中 PID 复用；旧关联废弃。 | PASS |
| A17 | `testA17…` 两组测试覆盖 TCP 成功与 HTTPS 结果独立、超时/协议失败；原 NoLockNetworkInspectionTests 保留 TLS、403、HTML、重定向、大小与取消断言。网络项不被 TCP 成功覆盖。 | PASS |
| A18 | `testA18…` 覆盖失败、截断/不可识别输出、负 UID、残缺 lsof 与混入其他 PID。真实窗口测试覆盖显示/隐藏、最小化/恢复、页面卸载/重挂、关闭；模型测试覆盖自动一次、串行最大并发 1、无自动完整重检、取消/重启隔离、失效后停止以及释放时取消完整检测/复核。 | PASS |
| A19 | `testA19…` 检查单个偏好键和报告序列化脱敏；命令断言只使用 comm，不请求 args。远端 Established 行及账号字段不进入报告，TUN 只接受 Listen 证据。源码没有原始连接输出、账号/数据库/订阅读取或控制器调用。 | PASS |
| A20 | `testA20…` 比较相同夹具的 legacy 检查项与汇总，页面调用前后完全相同；128 项全量测试通过；44 个其他文件 SHA 一致。真实 CLI 在页面检测前后 stdout 除时间戳外一致，local-only=0、help=0、无效参数组合=64。 | PASS |

### 9.3 实际命令记录

所有日期为 Asia/Singapore。FAIL 行是已保留的复现/诊断证据，不是当前失败；最终代码由后面的 PASS 重新覆盖验证。未删除、弱化或跳过原测试。

| 日期 | 实际命令 | 结果 | 覆盖范围或失败原因 |
| --- | --- | --- | --- |
| 2026-11-17 | `swift test --disable-sandbox --filter NoLock`（首次） | FAIL | 读取既有 `.build/manifest.pif` I/O code 92；未开始测试。原缓存未删除，使用独立 scratch 继续。 |
| 2026-11-17 | `swift test --disable-sandbox --scratch-path /tmp/muri-nolock-dev/build --filter NoLockPageInspectionTests`（修复前） | FAIL | A02 旧页面误归属反例，1 测试 2 断言失败；见 `red.log`。随后测试改由专用页面入口验证，legacy 语义保留。 |
| 2026-11-17 | `swift test --disable-sandbox --scratch-path /tmp/muri-nolock-dev/build --filter NoLockPageInspectionTests.testA18NegativeSystemUID` | FAIL | 负系统 UID 导致完整枚举误降级，已通过页面专用解析修正；见 `negative-uid-red.log`。 |
| 2026-11-17 | `swift test --disable-sandbox --scratch-path /tmp/muri-nolock-dev/build --filter NoLockPageInspectionTests.testA18Incomplete` | FAIL | 残缺 lsof 和混入其他 PID 的 nettop 输出，2 条反例，已修正；见 `partial-parser-red.log`。 |
| 2026-11-17 | `swift test --disable-sandbox --scratch-path /tmp/muri-nolock-dev/build --filter NoLockPageInspectionTests.testA09UDP` | FAIL | 无状态 UDP 行误当进程头，已修正；见 `udp-parser-red.log`。 |
| 2026-11-17 | `swift test --disable-sandbox --scratch-path /tmp/muri-nolock-dev/build --filter NoLockPageInspectionTests.testA09Native` | FAIL | 实机 nettop CSV 行末逗号，已修正；见 `native-csv-red.log`。 |
| 2026-11-17 | `swift test --disable-sandbox --filter NoLockPageInspectionTests.testA03A04`（正常未运行呈现修复前） | FAIL | 干净退出仍出现实时红色代理项，已降为说明态；见 `inactive-red.log`。 |
| 2026-11-17 | `swift build --disable-sandbox --scratch-path /tmp/muri-nolock-dev/build` | PASS | 阶段性独立缓存编译；后续最终代码使用原始命令验证。 |
| 2026-11-17 | `swiftc -parse-as-library -D NOLOCK_PAGE_PRESENTATION_HARNESS … -o /tmp/muri-nolock-dev/page-harness`（首次） | FAIL | 等待构建完成前读取旧模块，缺少新 accessor；最终改为在构建完成后链接当前 `.build/debug/MoriCore.o`。完整最终命令见下方。 |
| 2026-11-17 | `/tmp/muri-nolock-dev/page-harness`（早期） | FAIL | 长图整页 OCR 缩小漏读、root BSD 信息被拒绝，分别改为分块识别及已只读核验的 KERN_PROC_PID；未将早期结果记为 GUI 通过。 |
| 2026-11-17 | `/tmp/muri-nolock-dev/page-harness --window-only`（窗口修复前） | FAIL | 真实窗口 orderOut 后仍复核；新增页面专用窗口观察。中间宿主初始化/可见事件验证失败后，补齐 AppKit finishLaunching/display 与可见性 KVO；最终通过。 |
| 2026-11-17 | `swift test --disable-sandbox --filter NoLock`（最终） | PASS | 46 项，0 失败：24 项页面专用测试与原有 22 项配置/DNS/网络测试。见 `final-focused.log`。 |
| 2026-11-17 | `swift test --disable-sandbox`（最终） | PASS | MoriCore 126 项 + MoriApp 2 项，共 128 项，0 失败；包含通用网络、保护策略、进程识别、持久化与原生命周期测试。见 `final-full.log`。 |
| 2026-11-17 | `swift build --disable-sandbox`（最终） | PASS | 当前源码完整编译；包含 Mori、诊断 CLI 及兼容开发产品，不打包安装。见 `final-build.log`。 |
| 2026-11-17 | 下方完整 `swiftc` 命令；随后 `/tmp/muri-nolock-dev/page-harness`（最终） | PASS | 85 条真实 SwiftUI 渲染/OCR、NSHostingView 窗口、模型交互/取消和实机只读断言；11 张图包含九种页面总态、额外配置失败窄宽度和当前实机状态。见 `harness.log`、`rendered/`。 |
| 2026-11-17 | `.build/debug/mori-diagnostics --nolock --local-only`（页面实机检测前、后） | PASS | 输出除检测时间外逐字一致，退出码均 0；`--help`=0，单独 `--local-only`=64。未发送 CLI 外网请求。见 `cli-before.txt`、`cli-after.txt`、`cli-comparison.log`。 |
| 2026-11-17 | `python3 /tmp/muri-nolock-dev/verify-scope.py` | PASS | SHA-256 初始基线、白名单、未跟踪新增文件、空白、当前 SPEC 元数据/矩阵与 CLI 逐字比较；见 `scope.log`。 |
| 2026-11-17 | `git diff --check` | PASS | 无空白错误；仍打印既有 non-monotonic pack index 错误，未修复/删除 pack、未重置或丢弃内容。 |
| 2026-11-17 | `python3 /Volumes/Plextor-SSD-128GB/workspace/github/AKClash/.claude/skills/spec/scripts/spec_workflow.py list --root /Volumes/Hitachi-HDD-500GB/github_bk/Muri` | PASS（脚本退出 0，未校验本文） | 返回“无匹配需求”；仅认识 docs/astack，不能用来声明本文元数据校验通过。现有布局由上方专用只读校验覆盖，未迁移文档。 |

最终呈现测试编译命令（项目根目录执行，先完成 Swift 构建）：

```sh
swiftc -parse-as-library -D NOLOCK_PAGE_PRESENTATION_HARNESS -I .build/debug .build/debug/MoriCore.o Sources/MoriApp/NoLockModel.swift Sources/MoriApp/NoLockView.swift Tests/MoriCoreTests/NoLockPageFixtureTests.swift Tests/MoriCoreTests/NoLockPagePresentationTests.swift -o /tmp/muri-nolock-dev/page-harness
/tmp/muri-nolock-dev/page-harness
```

此 harness 明确包含最后的实机只读检查，会按页面同一门控调用既有 ChatGPT 端点；使用当前状态，不切换客户端。只测试窗口生命周期可运行 `page-harness --window-only`，不发送外网请求。原有 SwiftPM 的 MoriAppTests-product 依赖扫描警告在阶段性构建中仍出现，未扩散修改 Package.swift；最终测试无失败。

### 9.4 真实验证边界与交付状态

本次授权目标已完成：页面专用身份隔离、A01–A20 夹具、真实页面组件渲染、窗口/取消生命周期、当前 NoLock 实机只读证据、指定聚焦与全量测试及隔离核验均通过。状态据此更新为“已完成”。

没有执行真实 NoLock/AKClash 退出、切换、双核并行或修改本机代理/TUN/DNS/路由；这些场景按用户边界使用夹具，不宣称做过真实切换。当前实机证据只证明本次 NoLock GUI/root 核心、7892、TUN 关联和一次 ChatGPT 请求，不证明其他应用或实际 DNS/DoH。

呈现证据是实际 NoLockView/NoLockModel 的组件和 AppKit 宿主窗口，未启动完整 Mori 保护应用，也未执行打包后应用的全导航/菜单栏端到端点击回归；其他页面依靠逐字节未变及原有全量测试证明隔离。既有两个手动外链未点击，ImageRenderer 对原生 Link 的 PNG 底部出现不支持占位，这不是本轮产品变更，也不据此宣称链接点击已验收。没有打包、安装、发布或独立提交；这些不属于本次交付阶段。


## 10. 正式构建、安装与提交授权（2026-11-17）

用户在功能验收完成后明确授权“编译构建新的正式版本，替换本机安装的版本。提交所有代码推送到远程”。本阶段替代第 7–9 节仅针对上一实施阶段的“不打包、不安装、不提交、不推送”限制，允许必要的版本元数据和发布验证文档更新；页面功能与通用保护/网络逻辑不扩展。

- 从本机 0.6.0（build 15）universal 升级到 0.6.1（build 16）universal，保持既有 ad-hoc/Hardened Runtime 构建方式。
- 先备份原应用与完整 .git，再执行发布转换对照、混淆后的 Release 测试、正式打包、签名/架构/校验和验证；验证后替换 /Applications/Mori.app。原应用当前未运行，不自动打开或改变保护状态。
- 原有本机网络、NoLock/AKClash 进程与配置、Claude 进程和用户持久状态不变。Git 不强推、不改写远端历史；本地损坏历史对象若影响正常提交/推送，保留备份并仅补充已核验的远程对象。
- 待执行结果写入本文与 docs/verification.md；提交/推送尚未完成，文档状态暂回“开发中”。

发布验证进展：

| 日期 | 实际命令与位置 | 结果 | 说明 |
| --- | --- | --- | --- |
| 2026-11-17 | 原工作区 `bash scripts/verify-protection.sh` | FAIL | 转换输出对照已通过；swift-package 在 Clang AST 依赖扫描中 EXC_BAD_ACCESS/SIGSEGV，Release 测试尚未运行完成。保留原缓存与崩溃记录。 |
| 2026-11-17 | SSD 独立副本 `bash scripts/verify-protection.sh` | PASS | 53 个源码/测试/脚本/打包文件及 Package.swift 与原工作区一致；使用新缓存，转换 Unicode/转义/插值/raw value/多行字符串/Codable 对照通过，混淆后的 Release 126 个 Core + 2 个 App 测试全部通过。81 个类型名、398 处文字、334 个片段。 |

构建与恢复证据位于 `/Users/alex/Library/Caches/MoriReleaseBackups/0.6.1-16-20261117-233617`（原应用和完整 Git 备份、独立构建副本），执行日志位于 `/tmp/muri-nolock-dev/release-logs`。该本机缓存不进入 Git 或发布包。

| 2026-11-17 | SSD 构建副本 `bash scripts/build-installer.sh universal` | PASS | 0.6.1 / build 16，arm64 + x86_64；正式混淆、图标、裁剪、Hardened Runtime/ad-hoc 签名及 DMG/PKG 完成，按字节复制回原 dist。 |
| 2026-11-17 | `python3 scripts/verify-release.py dist/Mori.app`；两架构 `lipo -verify_arch` 和 `vtool -show-build`；`hdiutil verify dist/Mori-0.6.1-universal.dmg` | PASS | 签名、发布静态标记、双架构与最低 macOS 13.0 验证通过。 |
| 2026-11-17 | dist 下 `shasum -a 256 -c Mori-0.6.1-universal.SHA256SUMS` | PASS | DMG、PKG 均 OK；首次误在根目录执行找不到文件，已纠正 cwd，不是校验和不符。 |
| 2026-11-17 | `python3 /tmp/muri-nolock-dev/release-logs/verify-artifacts.py` | PASS | DMG 只读挂载后自动卸载、PKG 展开；包内签名、版本、所有文件一致，安装目标 /Applications。 |
| 2026-11-17 | `python3 /tmp/muri-nolock-dev/release-logs/install-local.py`；`python3 scripts/verify-release.py /Applications/Mori.app` | PASS | 已安装 0.6.1（16）universal，逐文件一致、签名有效；旧包与 .git 已备份，持久状态不变，未启动应用。 |

发布结果和 SHA-256 同步写入 `docs/verification.md` 的 Mori 0.6.1 节。功能与安装验证已完成，提交/推送记录待回写。


## 11. 用户追加菜单改名（2026-11-17）

用户明确要求将菜单“NoLock检测”改为“VPN检测”。本次仅改 `MoriView.Page.nolock` 的显示名，由同一 rawValue 同步侧栏与页面标题，并更新 README、测试说明及安装说明中的入口名称；标识和 NoLock 诊断规则不变。本次用户授权允许该单处导航文案修改，替代此前“不改导航”的本次窄范围限制；不扩成 AKClash 配置检查或通用双客户端管理。

当前 0.6.1（build 16）已安装；改名后的最终包升级为同一版本的 build 17，重新运行发布验证、打包、安装后再提交和推送。运行 AKClash 时，重新检测后的身份/监听者/总态按实际证据变化，NoLock 专用配置说明仍明确保留；切换后先失效并等待手动重检，不自动重跑完整诊断。


## 12. 2026-11-18 双子页扩展、验证记录与交接

### 12.1 变更日志

- 2026-11-17：NoLock 页面身份隔离实现、测试与只读实机核验完成；后续曾获正式构建/安装/提交授权，已安装 build 16，提交曾因既有 Git 对象不可读失败，未完成提交或推送。保留第 8–11 节原始记录。
- 2026-11-18：用户确认“按推荐方案，AKClash 沿用 NoLock 双开要求”，要求先更新原 SPEC，再新开会话交接开发；明确只改 VPN 页面/专用检测/相关测试，其他页面不得改变。本次修订第 1–7 节，新增 B01–B18、清理边界与自动恢复/任务生命周期合同，原文件名/历史验证记录保持不变。
- 当前阶段不继续开发、正式构建、安装或 Git 写操作；新建目标会话后的开发授权仅限本需求的代码、测试、验收、清理及本文回写。先前发布/推送授权在本阶段不执行，需另行明确安排。

### 12.2 文档校验（本轮）

使用现成 spec/dev 技能作为文档和交接约定，不复制技能或安装治理目录。原文件位于 docs，名称/头部沿用现有布局；通用脚本只扫描 docs/astack，可能不认识本文，必须记录真实结果，不能迁移文件或伪称校验通过。本文不是新建需求，不分配新 ID。

| 日期 | 实际命令/检查 | 结果 | 覆盖与限制 |
| --- | --- | --- | --- |
| 2026-11-18 | `python3 /Volumes/Plextor-SSD-128GB/workspace/github/AKClash/.claude/skills/spec/scripts/spec_workflow.py list --root /Volumes/Hitachi-HDD-500GB/github_bk/Muri` | PASS（退出 0，未匹配本文） | 返回“无匹配需求”；不代表本文被脚本校验。 |
| 2026-11-18 | `bash /Volumes/Plextor-SSD-128GB/workspace/github/AKClash/.claude/skills/spec/scripts/spec-lint.sh docs/261117_NoLockClientIdentity_SPEC.md --root /Volumes/Hitachi-HDD-500GB/github_bk/Muri` | FAIL（现有格式不兼容） | 返回“校验目标不是合法 SPEC”；原文件名/头部不符合该技能 docs/astack 命名和元数据约定。按用户指令沿用原路径，不迁移/重命名或安装治理目录。 |
| 2026-11-18 | `python3 /tmp/muri-nolock-dev/spec-check-20261118.py` | PASS | 当前阶段仅原 SPEC 变化，其他 59 个基线文件不变；旧证据和第 8–11 节历史原文保留；当前合同已替换旧 AK/手动重检限制；A01–A20/B01–B18 唯一且齐全，双开/自动切换/冲突/清理/范围/真实验证命令均明确。 |
| 2026-11-18 | `git diff --check` | PASS | 无空白或冲突标记；仍有原 Git pack index 告警，不做 Git 对象/引用写操作，不暂存、提交或推送。 |

### 12.3 已知工作区与交接注意事项

- 当前工作区有前序已暂存和未暂存内容：NoLock 页面实现/测试、菜单名称、README/测试/安装说明、版本元数据和发布验证记录。不得 reset、stash 丢失、覆盖或把它们全算作本次开发新增差异；新会话开始必须重新快照。前序不在本次范围的文件只保留，不继续修改。
- Git 原有 non-monotonic pack index/旧对象问题仍可能打印；旧 .git、应用和构建备份在 `/Users/alex/Library/Caches/MoriReleaseBackups/0.6.1-16-20261117-233617`。两个不可读索引 blob 和损坏工作文件已按远程/原索引 SHA 核对恢复，原字节保留；不是本次功能清理目标。不得顺便修/删 pack、改历史或重做提交/推送。
- 前序默认 Release 缓存在 Clang AST 扫描中崩溃；相同源码在 SSD 新缓存通过。新会话若默认 Swift 开发测试出现 I/O/缓存问题，可保留原目录，使用 `/tmp` 或 SSD 独立 scratch/已核对副本，先记录验证命令位置变化，再执行同等测试，不安装依赖、不弱化测试。
- NoLock/AKClash 证据及 SDK 接口沿第 3 节与当前页面采集源码复用；AKClash 源码根目录 `/Volumes/Plextor-SSD-128GB/workspace/github/AKClash` 仅作只读参考，不修改其业务代码。
- 开发入口使用 `/Volumes/Plextor-SSD-128GB/workspace/github/AKClash/.claude/skills/dev/SKILL.md` 的 SPEC 模式，同级参考/脚本按原目录解析，不安装或复制技能。新会话先读最新本文和相关源码/测试，再实施，不创建 PLAN。


### 12.4 新会话开发交接合同

目标会话名称：VPN检测双子页与自动切换开发。使用已列出的本机 Muri 项目与当前工作树，不创建隔离 worktree，不使用 HEAD 中的旧文档覆盖工作区最新 SPEC。

交接内容以当前第 1–7 节为准：使用指定 dev 技能完成两个真实子页、双方双开约定、自动选页/稳定版本单次检测、冲突提示与解除后自动恢复，完成 A01–A20/B01–B18 对应的数据/模型/呈现层验证，并清理页面内已无调用的旧实现。对 CLI/脚本仍使用的代码、其他页面和前序改动严格保留。

新会话开始先确认适用项目指令、最新 SPEC、当前源码与测试，保存新基线；不得只给计划或以旧验证记录宣称完成，不重复询问已经确认的双开和自动切换方案。完成后更新本文状态、最后更新、清理清单、实际验证与未覆盖项。Swift 测试/必要开发编译获授权；发布构建、安装、版本号修改、Git 暂存/提交/推送和无关代码清理均未获本阶段授权。


### 12.5 新会话开发执行（2026-11-18）

使用原位置的 `dev/SKILL.md`；未复制技能、安装依赖、创建 PLAN 或修改治理目录。新会话开始保存 64 个文件的工作树字节、暂存补丁及 index 副本，之后始终按这个起点核对增量。Git 既有 pack index 告警仍存在；没有修复或删除仓库对象。

实现：

- `VPNPageInspection` 是唯一页面身份/选页/版本/报告与归属门控来源，复用原普通权限采集。两个已确认核心即冲突；对 AKClash 的第三方端口归属判断也采用相同反向安全规则。固定 7892，首次采样、请求前、返回后版本一致才能发布；失效报告不保留旧检查行或通过计数。
- `VPNPageModel` 是唯一任务生命周期。页面首次可见才采样；无报告、未知、未运行、残留、冲突也串行观察。候选需另一轮独立本地确认，随后按稳定版本完整检测一次；同版本轮询/重入不重复外网，手动重检可再一次。采样及 NoLock 保存设置采集共用串行通道，网络等待期间本地观察仍工作。取消本次完整任务保留本地观察并记住该版本；隐藏、最小化、关闭、卸载、退出或释放停止挂起工作。
- `VPNPageView/Content/Heading/Actions` 是 VPN 专属壳、实际标题/副标题及按钮；真实 `NoLockView` 保留原 DNS 与保存约定，真实 `AKClashView` 只显示运行、端口、代理、TUN、双开约定与请求范围。AKClash 路径不调用 NoLock 保存设置/DNS 采集；服务核心缺 GUI 不阻止通过。保存设置采集时间与实时报告时间分开呈现。
- `Entry.swift` 只将页面对象类型替换为新模型；`MoriView.swift` 只更换 VPN 绑定、专属页头/按钮/内容。其他分支、Coffee、保护模型、全局退出顺序及菜单行为保持原样。

回归与语义迁移：

- 修改前先运行 `swift test --disable-sandbox --filter VPN`：4 个测试共 7 条断言 FAIL，复现 AKClash 被当作 otherClient、错误读取 NoLock 偏好、AKClash 对第三方端口未报冲突、隐藏首检、无报告不观察。保留失败证据后才实施。
- A02 从“AKClash 仅阻止误认、不发请求、仍显示 NoLock 保存设置”更新为“真实 AKClash 子页可沿自己的关联路径请求，NoLock 保存设置读取为 0、渲染为 0”；仍保留 AKClash→NoLock 错误监听者及第三方/未知/冲突的拒绝反例。共享 NoLock 检测/网络测试没有弱化、删除或跳过。
- A18 从“变化只失效，停止观察，等待手动检查”更新为“两方向自动交接，失效/未知/无报告继续观察，新稳定版本单次完整检测”；增加忽略取消的旧请求晚返回、PID 复用、同端口拥有者变化、TUN 变化、取消版本记忆、串行采样与保存设置、真实窗口卸载/隐藏/最小化/关闭及释放回归。
- 测试过程中先发现并修复隐藏瞬间已调度采样仍启动的取消竞态，复核采样和保存设置的总并发为 1；截图发现 AKClash 帮助段落截断，已修复换行。初次呈现 harness 静态渲染触发窗口生命周期停止，改用生产页面的同一 `VPNPageContent` 组件测试内容，真实 `VPNPageView` 的窗口测试继续独立验证实际生命周期。
- OCR 对 GUI 的 I/l 和中文“的”有识别差异：保留模型完整精确文案断言，同时按实际字形识别客户端/核心/检查项/结论与禁止混入项；不以 OCR 误差改变产品规则。按钮不依赖 NSButton 子视图或缺失的 AX 子树；在真实 NSHostingView 中按实际渲染文字定位，只向本测试窗口发送鼠标事件，验证取消/手动重检作用及请求数。

清理清单及迁移证据：

| 已替代/删除项 | 最终消费者与保留覆盖 |
| --- | --- |
| `NoLockModel.swift` 整页旧模型、失效后停轮询分支 | Entry/MoriView 全部改用 `VPNPageModel`；模型与真实窗口/按钮测试覆盖取消、重入、自动交接和释放。没有旧类名 alias/转发。 |
| `NoLockPageInspection.swift` 旧页面报告、otherClient 分支及 NoLock-only 门控 | 迁入 `VPNPageInspection.swift` 的双子页报告/选页；原 A01–A20 数据测试迁用新入口，并新增双方正反例；不保留兼容包装。 |
| `NoLockPageCollection.swift` 旧页面采集类型/文件名 | 同一解析/普通权限边界迁入 `VPNPageCollection.swift`；root、负 UID、nettop CSV、截断、PID 再核对、隐私及单键读取测试保留；独立核对后补强末轮复用/消失 PID 的旧关联清除。 |
| 无生产消费者的旧 `changed/revision/observedTransport` 转发与复核 helper | 比较实际版本并在模型层做稳定确认；原版本变化断言与更高层模型交互覆盖保留；只有一个串行观察循环。 |
| `NoLockPagePresentationTests.swift` 条件编译 harness | 迁入现有 MoriAppTests 的 `VPNPagePresentationTests` 与 `VPNPageModelTests`；保留原有效的 active/未运行/残留/starting/coreOnly/unknown/conflict/NoLock 配置失败/窄窗口/旧绿色失效/窗口与释放覆盖，并新增真正 AKClash 子页和真实按钮交互。 |
| 继续保留的共享层 | CLI 仍消费 `NoLockInspector.inspect`/`NoLockReport`，压力脚本仍消费 `NoLockNetworkInspector`；这些文件、Package.swift、策略、传输、HTTP、持久状态和其他页面均逐字节未变。 |

用户追加清理授权：先要求删除开发临时文件、缓存和废弃数据，再明确“原缓存、发布备份——这些也全部删掉”。因此本次最终清理覆盖项目 `.build`、旧/本轮 `/tmp/muri-*` 测试目录、被忽略的 `dist` 历史生成产物，以及 `/Users/alex/Library/Caches/MoriReleaseBackups/0.6.1-16-20261117-233617`。这是后续明确授权，对第 12.3 的“保留原缓存/备份”构成清理例外；仓库 `.git`、既有已暂存/未暂存源码文档、实际安装应用及用户持久状态不属于垃圾清理。先完成基线核对、独立评审和验证记录再删除。测试本身已改为内存中检查图像/文本，不在未来每次运行遗留截图与临时数据。

### 12.6 本扩展验收映射（取代旧阶段第 9 节口径）

下列均为本轮最终实现的夹具/组件测试。简称 N=`Tests/MoriCoreTests/NoLockPageInspectionTests.swift` 的 `NoLockPageInspectionTests`，C=`VPNPageInspectionTests.swift`，M=`Tests/MoriAppTests/VPNPageModelTests.swift`，V=`VPNPagePresentationTests.swift`。N 中的 `testAxx…` 是对应 ID 的实际方法前缀；C/M/V 使用以下实际测试方法名。总体结果以 12.7 的最终命令记录为准。

| ID | 实际改动与验收证据 |
| --- | --- |
| A01 | N.testA01ConfirmedNoLockUsesOwnedTransportAndPreservesDNS；V.testB01B02ActualHeadingsSubpagesAndClientSpecificRows：NoLock 首卡、保存/DNS、实时路径与请求同时验证。 |
| A02 | N.testA02AKClashHasOwnPageAndCannotBorrowNoLockConfiguration；C.testAKClashNeverReadsNoLockConfigurationEvenWhenItWouldFail；V.B01B02：AKClash 通过与错误监听者反例、偏好读取 0、另一页配置不渲染。 |
| A03 | N.testA03A04CleanExitAndResidueDifferAndInvalidateSuccess；V.testB08B09PublicStatesAndUnstableCandidateRemoveOldGreenAndCounts、testResidueStartingCoreOnlyAndNoLockSavedFailureRemainVisible：静态配置不证明运行，残留另列。 |
| A04 | M.testCleanExitAndResidueWithdrawOldSuccessAndAutomaticallyRecover：两客户端退出到干净/残留状态均撤下旧成功，再自动识别另一客户端；不改真实网络。 |
| A05 | N.testA05SamePortHandoffBeforeOrDuringRequestInvalidates；C.testBothDirectionsRevalidateBeforeAndAfterRequestAndSuppressStaleRows；M.testB04B05BidirectionalSamePortHandoffsAndLateResults。 |
| A06 | N.testA06ThirdPartyListenerCannotBorrowCoreIdentity；C.testBothClientsDenyUnknownOtherAndConflictingOwnership：双方第三方监听者均拒绝请求。 |
| A07 | N.testA07GUIAndCoreLifecycleAreIndependent；V.testResidueStartingCoreOnlyAndNoLockSavedFailureRemainVisible；C.testB10TwoGUIsOneCoreAndAKServiceCoreDoNotConflict：实际 GUI/核心行及 NoLock coreOnly 提醒。 |
| A08 | N.testA08A09RootInvisibleLsofFallsBackToNettopWithoutController；C.testAKServiceRootInvisibleLsofUsesOnlyVerifiedBoundedCommands：只出现 ps/lsof/nettop，无控制器/IPC 前提。 |
| A09 | N.testA09UnreadableOwnershipWithConfirmedProcessesRemainsUnknown 及 root/CSV/UDP 解析测试；C 的 AK 服务核心 fallback 正例，全部失败反例不发请求。 |
| A10 | N.testA10TunnelNeedsListenerAssociationAndKeepsSplitWarning；C.testEstablishedTunnelTrafficCannotAuthorizeTunnelForEitherClient；V.testB10B16ServiceCoreTwoGUIsAndUnownedTunnelActuallyRender。 |
| A11 | N.testA11BothSwitchesAndActualProxyRemainRequired；C.testBothClientsRequireBothLivePathsEvenWithHTTPSPass；V.testB03AKClashMissingEitherRequiredPathRendersNonPassingResult，双方双开而非任一即可通过。 |
| A12 | N.testA12ServiceModeAndPACDoNotRequireGUIParent；C.testBrokenEnabledProxyCannotFallBackToOwnedTUNForEitherClient；V.B01B02 的 AK 服务核心可通过但 GUI 未检出。 |
| A13 | N.testA13DualCoresAndConflictingOwnersBlockRequests；C.testSameProductMultipleCoresConflictWithoutInventingOtherProduct；M/V 的 B06B07：双核心冲突取消请求，两方向自动恢复，单产品冲突不捏造另一产品。 |
| A14 | N.testA14TwoGUIsAreNotDualCoreConflict；C.testB10TwoGUIsOneCoreAndAKServiceCoreDoNotConflict；V.B10B16 实际正确子页，无双运行提示。 |
| A15 | N.testA15CustomPortsAreOutsideFixedContract；C.testBrokenEnabledProxyCannotFallBackToOwnedTUNForEitherClient；固定端点代码与引用审计，无端口扫描。 |
| A16 | N.testA16MetadataMismatchUnreadableAndPIDReuseCannotConfirm；C 的两个 testEndValidation… 复用/消失回归；M.testB13PIDReuseOwnerAndTUNChangesInvalidateAndRecheckOnce：微秒启动身份、路径及拥有者变化参与版本。 |
| A17 | N 的两个 testA17…、C.testBothClientsNetworkRulesAndSensitiveDataStayIsolated；原 NoLockNetworkInspectionTests/ProbeHTTPTests 全保留，覆盖超时、TLS/HTTP、HTML/重定向、大小限制与请求取消。 |
| A18 | N 的截断/失败/负 UID/混合 PID 解析；M 的 B11/B12/B13/释放/失败不重试、testAppStopCannotBeRearmedByQueuedVisibleNotification；V 的真实窗口/导航/快速重挂/可见性释放，旧异步结果和阶段均不能覆盖新版本。 |
| A19 | N.testA19OnlySelectedFieldsAndOnePreferenceKeySurvive；C.testBothClientsNetworkRulesAndSensitiveDataStayIsolated、testAKClashNeverReadsNoLockConfigurationEvenWhenItWouldFail：单键、远端/账号不进报告，AK 不读 NoLock。 |
| A20 | N.testA20LegacyContractRemainsUnchangedForSameFixture；新鲜 baseline/current CLI 五组夹具输出/退出码对照；原共享层全量测试；54 个原文件及 index/暂存补丁字节一致，MoriView/Entry 增量逐条核对。 |
| B01 | V.testB01B02ActualHeadingsSubpagesAndClientSpecificRows：生产 Heading/Content 的固定 VPN 标题、NoLock 精确副标题、首卡、保存设置与 DNS 帮助；NoLock 保存开关失败另有窄窗口渲染。 |
| B02 | 同一 V.B01B02：AKClash 精确副标题、首卡、GUI/核心、7892、代理、TUN、请求与成功实际渲染；NoLock 保存设置/Cloudflare/redir-host/校内网均不存在。 |
| B03 | V.testB03AKClashMissingEitherRequiredPathRendersNonPassingResult：系统代理缺失、TUN 缺失分别真实渲染且总体不通过。 |
| B04 | M.testB04B05BidirectionalSamePortHandoffsAndLateResults、V.testB04B05ActualRenderedHandoffsRestoreOnlyCurrentClientContent：NoLock→AKClash 自动切页及旧任务晚返回隔离。 |
| B05 | 上述两项同样反向验证 AKClash→NoLock，恢复 NoLock 保存设置/DNS，无 AK 残留。 |
| B06 | M.testB06B07ConflictCancelsRequestAndAutomaticallyRecoversEitherClient、V.testB06B07ConflictAndRecoveryActuallyRender：实际完全退出提示、两个核心、冲突不增请求，无自动修复/退出按钮。 |
| B07 | 同上，分别保留 NoLock/AKClash 后自动重检一次；M.testCleanExitAndResidueWithdrawOldSuccessAndAutomaticallyRecover 保留残留/未知事实。 |
| B08 | M.testB08B09InactiveUnknownAndPermissionLossContinueDiscovery、testVisiblePageWithoutReportStillObserves；V.B08B09：无报告与未运行仍观察，后续正确选页。 |
| B09 | 同上覆盖未知→已确认及已通过→权限/输出未知；旧绿色与计数撤下，未知期间无请求；V 的重识别图像绿色像素为 0。 |
| B10 | C.testB10TwoGUIsOneCoreAndAKServiceCoreDoNotConflict；V.testB10B16ServiceCoreTwoGUIsAndUnownedTunnelActuallyRender，AK 服务核心无 GUI 仍按实际证据通过。 |
| B11 | M.testB11StableVersionReentryDedupManualRecheckAndSerialCollection、testLocalSavedSettingsAndObserverUseOneSerialLane：采样及保存设置总并发 1；实际窗口/导航重入、快速重挂不重复请求，阶段正确恢复。 |
| B12 | M.testB12CancelOnlyFullTaskRemembersVersionButNewVersionRuns；V.testB12ActualCancelAndRecheckButtonsDriveTheModel：真实按钮鼠标点击，取消停请求但继续观察，同版本不自动重试，重入保持取消阶段，手动和新版本可检测。 |
| B13 | M.testCandidateMustBeIndependentlyConfirmedBeforePageAndProbe、testB13PIDReuseOwnerAndTUNChangesInvalidateAndRecheckOnce、B04B05：候选确认、PID/拥有者/TUN 与异步版本隔离，报告/计数/阶段皆受守卫。 |
| B14 | V.testB14ActualWindowVisibilityCloseAndUnmountCancelAllWork、testVisibilityDeliveryIsDeferredAndSurvivesObserverRelease、testB18ActualNavigationKeepsOtherPagesAndReusesVPNVersion；M.testB14ReleaseCancelsActiveCollectorAndRequest：真实窗口取消、观察者释放、采样/配置/请求三阶段释放；快速重挂等待至少 3 次新采样再验收。 |
| B15 | C.testAKClashNeverReadsNoLockConfigurationEvenWhenItWouldFail；M/V 的 AK 正例读配置为 0，实际 AK 帮助与报告无 NoLock 配置。 |
| B16 | C.testEstablishedTunnelTrafficCannotAuthorizeTunnelForEitherClient、testBothClientsDenyUnknownOtherAndConflictingOwnership；V.B10B16 实际显示归属未确认与未发送请求。 |
| B17 | 12.5 清理清单、18 条增量逐条独立 Review、引用检索无旧页面类型/alias/条件 harness；CLI/脚本共享消费者仍存在，迁移覆盖没有以删断言变绿。 |
| B18 | V.testB18ActualNavigationKeepsOtherPagesAndReusesVPNVersion：真实 MoriView 默认保护概览→VPN→Coffee→VPN，标题/副标题与停止/去重可见；独立临时状态、保护未开启。共享层/CLI 对照及基线审计支持其他页面和原有退出行为未变。 |


### 12.7 最终验证、独立 Review 与实际限制

全部命令在本工作区执行，使用现有 Swift/Xcode 与指定技能，没有安装依赖或替换缓存绕过测试。以下最终 PASS 覆盖最后一次生产代码及测试状态；测试名里的 Failed 指失败场景，不能用该单词搜索替代实际 suite 状态核对。命令输出和截图的结论写入本文后，原始临时证据按用户要求清理，不作为发布文件保留。

| 日期 | 实际命令 | 结果 | 覆盖范围或失败原因 |
| --- | --- | --- | --- |
| 2026-11-18 | 修改前 `swift test --disable-sandbox --filter VPN` | FAIL（预期复现） | 4 例、7 条断言；AK 子页/偏好隔离/第三方冲突、隐藏首检及无报告观察缺口。 |
| 2026-11-18 | `swift test --disable-sandbox --filter 'VPNPageModelTests/testB1[12]'` | FAIL → PASS | 2 例、4 条失败断言复现重入后的完成/取消阶段丢失；加入 AttemptOutcome 后恢复对应阶段且不重复请求。 |
| 2026-11-18 | `swift test --disable-sandbox --filter VPNPagePresentationTests/testVisibility`；`--filter VPNPageModelTests/testAppStop` | FAIL → PASS | 同步发布/重复 false 及 App stop 后排队 true 重新启动；最终延后合并交付，释放仍通知，stop 永久守卫。 |
| 2026-11-18 | 增强重挂断言后的 `swift test --disable-sandbox --filter VPN` | FAIL → PASS | B14 等待至少 3 次新采样后暴露跨 Observer 旧 false 覆盖新 true；模型 UUID owner 丢弃过期实例回调，最新实例先复核。 |
| 2026-11-18 | `swift test --disable-sandbox --filter VPNPagePresentationTests/testSameTurn` | FAIL → PASS | 同一窗口同一 turn 隐藏/重开会吞掉复核边沿；保留物理可见性边沿，5 秒观察时钟夹具证明立即复核、无旧成功、无重复外网。 |
| 2026-11-18 | `swift test --disable-sandbox --filter VPNPageInspectionTests/testEndValidation` | FAIL（2 例、18 断言）→ PASS（2 例） | 末轮 PID 复用/消失仍保留旧实例、监听/TUN关联；现全部清除该 PID 关联，失效 owner 回退未知，枚举仍不完整，不将移除当作未运行。 |
| 2026-11-18 | `swift test --disable-sandbox --filter NoLock` | PASS | Core 48 + App 1，共 49 例；全部原共享 NoLock 数据/网络断言与迁移后的页面覆盖。 |
| 2026-11-18 | `swift test --disable-sandbox --filter VPN` | PASS | Core 14 + App 27，共 41 例；双向切换、双开、冲突与恢复、配置隔离、异步/窗口/按钮/导航。 |
| 2026-11-18 | `swift test --disable-sandbox` | PASS | Core 140 + App 29，共 169 例；0 failures，含全部原有共享层和保护/Coffee/状态测试。 |
| 2026-11-18 | `swift build --disable-sandbox` | PASS | 开发编译；没有执行 Release 转换、打包、版本改动、安装或正式发布。 |
| 2026-11-18 | `python3 /tmp/muri-vpn-dev-20261118/legacy-compare.py` | PASS | 分别编译基线/最终非页面 Core；对原 CLI main 注入同一确定性 NoLock 报告来源，help/参数错误/pass/failure/unknown 五组 stdout、stderr、退出码完全相同，退出码 0/64/0/1/2。无真实网络/进程动作。临时 harness 首次遗漏端点常量导致编译 FAIL，修正夹具后对照 PASS。 |
| 2026-11-18 | `python3 /tmp/muri-vpn-dev-20261118/audit.py`；原 index 字节/哈希对照 | PASS | 18 条白名单新增/修改/删除；54 个基线文件字节未变，暂存补丁与原 index 字节均未变。index SHA-256：`ac30f610def076fa0ff3190ccf88d5eb271cc37545557031836266c176d2a011`。 |
| 2026-11-18 | `rg -n 'NoLockModel\|NoLockPage(Inspector\|Report\|Revision\|Collector\|Visibility\|State)\|otherClient\|NOLOCK_PAGE_PRESENTATION_HARNESS' Sources Tests scripts Package.swift`；legacy 消费者引用检索 | PASS | 旧页面类型/兼容 alias/旧条件 harness 无结果（rg 退出 1 是预期无匹配）；CLI 与脚本的共享 NoLockInspector/NoLockNetworkInspector 消费者仍存在。 |
| 2026-11-18 | `git diff --check`；新增 Swift 文件空白与冲突标记核对 | PASS | 无空白错误或冲突标记。仍有既有 Git pack index 告警，不修复/删除 pack、不改历史。 |
| 2026-11-18 | `python3 /Volumes/Plextor-SSD-128GB/workspace/github/AKClash/.claude/skills/spec/scripts/spec_workflow.py list --root /Volumes/Hitachi-HDD-500GB/github_bk/Muri` | PASS（退出 0，未匹配本文） | 返回“无匹配需求”；仍不是本文格式校验，不迁移原 docs 路径或安装治理目录。用当前路径补充元数据、38 项 ID 和范围核对。 |

独立 Review：按指定 `open-code-review-delegate/SKILL.md` 委派未参与实现的新审查者 `vpn_independent_review`；现有 `ocr` CLI 可用，执行 preview/rule 成功。工具默认基于 HEAD 且排除部分测试/删除，因此审查者扩展到会话开始快照的全部 18 条增量（8 新增、6 修改、4 删除），逐条阅读新/旧文件、引用、测试及失败→通过日志；不是主开发自查。`total_files=18, reviewed_files=18, skipped_files=0, coverage_rate=100%`。

独立核对发现并关闭 3 项 medium/P2：

1. 同版本报告恢复后阶段文案仍是“旧结果失效”。完成/取消/失效的单版本检测结果随版本恢复，B11/B12 回归通过。
2. 不同窗口观察者之间的延后回调缺少归属守卫，快速重挂可导致本地观察停住。最新 owner + 延后交付 + 物理隐藏/显示边沿保护已复核；真实窗口快速重挂需等待至少 3 次新采样，同一轮主线程事件中重开也需立即复核，均通过。App stop 拦截排队的 true。
3. 继承采集器末轮 PID 失效只标 incomplete，仍留旧成功/双运行线索。主开发提请，审查者独立确认后按失效 PID 清除全部旧关联；仍显示 unknown、0 请求，不把缺失证据当未运行。

审查者独立核对最终四门日志、CLI 对照、白名单及 `git diff --check`，最终无未解决 finding、无跳过文件；复核没有修改仓库或安装依赖，仅刷新已有临时 audit/diff。最终日志无 SwiftUI “Publishing changes from within view updates” 警告。SwiftPM 曾输出 MoriAppTests 对 Mori/AccountGuardian 产品依赖扫描提示；没有测试失败，不为此改变 Package.swift 或兼容产品。

实际限制：客户端交接、退出、双运行、PID 复用及异常路径都用注入快照/命令夹具；未真实启停 NoLock/AKClash，未更改本机代理/TUN/DNS/路由，未对真实 Claude 执行终止。已运行真实 SwiftUI 生产组件渲染、NSHostingView 宿主窗口、取消/重检按钮及 MoriView 保护概览→VPN→Coffee→VPN 导航；未启动正式保护应用、未对所有页面做打包后全导航/菜单端到端回归，其他页面依靠不变字节和原有全量测试补证。未点击两个 NoLock 手动外链；没有把该行为写成已验收。没有正式构建/安装/提交/推送，现有版本元数据保持原样。


### 12.8 用户追加清理执行与最终状态

2026-11-18：按用户明确追加授权，在全部最终测试、独立 Review、白名单和暂存区核对完成后，用固定路径 Python 删除生成物；没有通配清理系统或其他项目数据。首次 `shutil.rmtree` 删除原 `.build` 遇到目录项类型不一致的 `EINVAL`（`ModuleCache.noindex/1FZY3RR6Q6UH8` 被尝试 unlink，但重新 lstat 为目录）。随后只对授权路径使用逐项新鲜 `os.lstat`、`os.listdir`、`os.unlink`、`os.rmdir`，原缓存剩余 8,040 条目成功清除；不修文件系统或仓库对象。

| 删除目标 | 结果 |
| --- | --- |
| 项目原 `.build/`（含原缓存与本轮 Debug 测试/开发编译产物） | PASS：已删除，无残留。 |
| 项目 `dist/` 历史 app/DMG/PKG/校验和/预览生成物 | PASS：已删除；无 tracked 文件，未重新打包或安装。 |
| `/tmp/muri-nolock-dev` | PASS：旧阶段 scratch、调试二进制、截图、日志与临时文档/校验脚本全部删除。 |
| `/tmp/muri-vpn-dev-20261118` | PASS：本轮快照、测试/失败日志、渲染图、CLI 对照模块与二进制、审计补丁及脚本全部删除。关键结论已写入本文。 |
| `/Users/alex/Library/Caches/MoriReleaseBackups/0.6.1-16-20261117-233617` | PASS：原应用备份、Git 备份、SSD 构建副本及其中缓存全部删除；空的 MoriReleaseBackups 父目录也移除。 |
| `/tmp/mori-tests.log`、`mori-resources.log`、`mori-package.log`、`mori-protection-tests.log`、`mori-discovery.log` | PASS：项目旧临时日志全部删除。 |

删除后在同一进程中用删除前载入的基线与最终哈希再次核对：54 个页面外/保留基线文件逐字节未变，全部最终源码/测试哈希未变，原 `.git/index` 字节未变，全部 10 项固定清理目标均不存在。仓库 `.git` 与现有源文件、前序文档和版本元数据保留；没有 reset/stash/暂存/提交/推送，没有更改已安装应用或用户持久状态。未清理其他项目或系统共享缓存。

本次交付已完成：A01–A20/B01–B18 映射、最终四门 PASS、独立审查 18/18（无未解决 finding）、页面废弃代码清理及用户追加缓存/备份清理均已收口。后续若安排发布，应另行授权；本阶段不继续原来的发布替换任务。


### 12.9 用户追加正式构建、安装与历史产物清理（2026-11-18）

用户当前要求：“构建编译最新的正式版本，替换本机安装的版本。另外，清理本应用历史的测试安装包以及各种缓存安装包。”该授权替代前一阶段对打包/安装的限制，功能合同和只读网络边界不变。前一阶段代码已完整提交并推送 `ef3b398576d94448d08d0b0b0cc20b87f843df10`，工作区起点干净；不在本次新阶段默认提交/推送发布记录。

- 已安装版本为 0.6.1（build 16），当前未运行；沿用仓库现有 0.6.1（build 17）元数据，构建 arm64 + x86_64 通用版，保持最低 macOS 13.0 及现有 Hardened Runtime/ad-hoc 签名方式。
- 按原位置 `ship/SKILL.md` 的验证/本地交付范围执行。功能源码和构建脚本不变，既有独立评审继续覆盖同一功能实现；另运行转换对照、转换后的 Release 全量测试、正式打包和成品验证。
- 已将 67 个 tracked 文件按字节和模式核对复制到 SSD 临时工作区 `/tmp/mori-release-20261118/source`。此前 HDD 缓存已有 AST 扫描崩溃及删除时目录项类型不一致，本次直接在同源 SSD 副本使用新缓存，不删除/弱化测试或修改脚本绕过检查。
- 安装前核对当前进程；只在新包版本、双架构、最低系统版本、签名、静态标记、DMG/PKG 内容与校验和均通过后替换。安装目录先验证暂存副本，保留旧包到新包安装验证通过，再清理旧包；不自动打开新应用，不改变现有配置/锁定/Coffee 历史。
- 当前用户下载、桌面、用户 Applications、Caches 的定向扫描未发现 Mori/Account Guardian 历史安装包；Spotlight 按当前/旧 bundle ID 仅找到 `/Applications/Mori.app`。发布完成后再次核对，清理本轮临时副本、构建缓存与历史包；仅保留本次正式 DMG/PKG 和 SHA-256 文件，实际安装应用保留。

本阶段已完成，以下命令均在经核对的 SSD 副本执行；安装与最终成品另在实际目标路径验证，详细记录见 `docs/verification.md` 的 build 17 节。

| 日期 | 实际命令/动作 | 结果 | 覆盖 |
| --- | --- | --- | --- |
| 2026-11-18 | `bash scripts/verify-protection.sh` | PASS（退出 0） | 转换语义对照及转换后的 Release Core 140 + App 29，共 169 例。 |
| 2026-11-18 | `bash scripts/build-installer.sh universal` | PASS（退出 0） | arm64 + x86_64，0.6.1（17），现有发布保护/裁剪/runtime/ad-hoc 签名和安装包。 |
| 2026-11-18 | `python3 scripts/verify-release.py`；两架构 lipo/vtool | PASS | Mori 身份、选定静态标记、包内容、严格签名、两架构及最低 macOS 13.0。 |
| 2026-11-18 | DMG verify/只读挂载；PKG expand-full 与 PackageInfo；`shasum -a 256 -c` | PASS | 应用全文件一致、DMG Applications 链接、PKG `/Applications` 目标与两个正式包校验和。 |
| 2026-11-18 | 本机暂存、原子替换与安装后核对 | PASS | `/Applications/Mori.app` 从 16 升级为 17；版本、签名、全文件与双架构符合，3 个持久文件原字节不变。 |
| 2026-11-18 | 历史包定位、旧应用副本及 SSD 临时工作区/缓存清理 | PASS | 旧包在安装成功后删除；无其他历史 Mori/Account Guardian 安装包残留，只保留本次正式 DMG/PKG/校验文件。 |

安装二进制 SHA-256：`3c4531c9a87fa2b59f33514cac51b1313ae0019973e6a4e33d23f5c41578e674`。DMG：`2444856e920fe9fd985be758eb5bcf162368d70f96134898481b4d2a578e1344`；PKG：`20cd08b44d2404035d9bf3bebf11ce02497a9ecac818c966c78dce44de1f3f51`。本机应用未自动启动，不改系统网络/代理客户端或真实 Claude；未修改功能源码、版本元数据、构建脚本或 Git 暂存区。本阶段不新增提交/推送，已有功能提交 `ef3b398` 保持不变。独立 Review 的 18/18 结论仍覆盖相同功能源码。

发布仍沿用项目既有本机 ad-hoc 签名，PKG 未签名且未 Apple 公证；没有扩大成 Developer ID 发布。构建的路径映射/旧 hdiutil 接口提示不影响退出码与成品核验。原始临时日志随缓存清除，结论、版本、命令与校验和已保存在本节及验证记录。


### 12.10 用户追加主干提交与同步授权（2026-11-18）

用户要求“把所有的代码改动都合并到主干分支，提交代码推送到远程”，并补充“完成后，本地切换到主干分支，保持最新的代码”。该授权明确包括上一阶段尚未提交的正式构建、安装和清理记录；第 12.9 节的“不默认提交/推送”只描述当时的本机构建阶段，不限制本次已获授权的 Git 交付。

- 起点已在 `main`，功能提交 `ef3b398576d94448d08d0b0b0cc20b87f843df10` 已包含全部双子页代码。`codex/mori-protection` 已是 main 的祖先，`git branch --no-merged main` 无结果，不需要重复合并或制造额外功能合并提交。当前剩余改动仅本 SPEC 与 `docs/verification.md` 两份正式发布记录。
- 常规 `git fetch --no-write-fetch-head --no-tags origin` 被既有 `refs/codex/` 检查点坏引用阻塞，退出 1。只在本次同步命令使用 `-c fetch.hideRefs=refs/codex/ -c fetch.hideRefs=refs/remotes/origin/HEAD` 排除无关的旧检查点/失效远程 HEAD 引用，针对 `refs/heads/main:refs/remotes/origin/main` 重试 fetch：PASS（退出 0）。没有删除引用、修改持久 Git 配置或改写提交历史。
- 对齐后 `git rev-list --left-right --count HEAD...origin/main` 为 `0 0`，远程 main 仍为 `ef3b398`；实际功能源码、构建脚本和版本元数据未变化，原 169 项开发/Release 测试及 18/18 独立 Review 继续覆盖相同实现。本轮只运行文档/引用/元数据与成品校验，不重新生成已经清理的构建缓存。
- 本次将两份发布记录一并提交到 main，并用普通推送更新 origin/main。交付后核对实际远程提交 SHA、上游、本地 main 和干净工作区一致；保留已安装 0.6.1（17）及当前三份正式产物，清除本次 Git 交付临时快照。最终提交 SHA 见 Git 交付报告，不在提交正文内制造自引用。


| 日期 | 实际核对 | 结果 | 范围 |
| --- | --- | --- | --- |
| 2026-11-18 | `git diff --check`；SPEC 元数据及 A01–A20/B01–B18 映射核对 | PASS | 两份发布记录无空白/冲突标记错误，38 项验收及已完成状态保留。通用 list 返回“无匹配需求”，没有将其当作本文格式校验。 |
| 2026-11-18 | tracked 文件哈希/`git diff --name-only HEAD` | PASS | 除两份文档外功能代码、版本元数据和构建脚本均与提交前一致；没有重新运行不受影响的编译或生成构建缓存。 |
| 2026-11-18 | `python3 scripts/verify-release.py /Applications/Mori.app` | PASS（退出 0） | 本机 build 17 的身份、静态标记、Hardened Runtime 与严格签名仍符合。 |
| 2026-11-18 | dist 内 `shasum -a 256 -c Mori-0.6.1-universal.SHA256SUMS` | PASS（退出 0） | 两份当前正式安装包仍匹配既有 SHA-256，未修改或重新打包。 |

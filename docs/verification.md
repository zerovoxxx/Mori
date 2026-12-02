# 验证记录

## Mori 0.6.5 build 21 正式 DMG 与本机安装（2026-11-26）

- 按用户要求将版本元数据从 0.6.4（build 20）升级为 **0.6.5（build 21）**，功能源码与 0.6.4 保持一致。
- `bash scripts/verify-protection.sh` 的转换输出对照通过，混淆后的 Release **199 项 XCTest** 全部通过（MoriCore 160 项、MoriApp 39 项）。`bash scripts/build-app.sh universal` 正式构建成功，两架构为 arm64 + x86_64，最低 macOS 13.0；选定静态标记、Hardened Runtime 和严格签名检查通过。
- 按既有安装镜像布局生成 `dist/Mori-0.6.5-universal.dmg` 与 `Mori-0.6.5-universal.SHA256SUMS`。`hdiutil verify`、系统临时目录只读挂载、镜像内应用的全文件/权限/符号链接清单、版本与严格签名核验通过，Applications 链接正确；验收后卸载镜像并清理临时目录。应用沿用本机 ad-hoc 签名，未 Apple 公证。
- 将经过同卷暂存校验的应用替换到 `/Applications/Mori.app`，安装副本与正式 DMG 内应用一致，严格签名通过，Launch Services 已刷新。按既有用户要求删除旧 0.6.4 应用，未保留本次旧版备份。
- Mori 起点未运行，安装后保持关闭；用户数据文件在构建和替换前后哈希一致，配置、锁定、事件和历史保持原样。未修改系统网络或 NoLock 配置，未操作真实 Claude。
- DMG SHA-256：`3881f15d14673fda3a09b9897b2cc8a9a26e441ab19b87fedccc74c15126db5e`。安装二进制 SHA-256：`fafa9fa76cd9df6259760b42e3a780a74bb6a83b24733764466def8388a45f33`。

## Mori 0.6.4 build 20 中国域名 DNS 策略与正式安装（2026-11-26）

- `nameserver-policy` 仅对 `geosite:cn` 接受指定的阿里 DoH `#DIRECT` 地址，支持单个字符串、单地址数组、双地址数组及与既有 Cloudflare DoH 的组合；其他匹配范围、未知或不符合约定的上游仍提醒或显示未知。通过文案明确中国域名使用阿里 DoH，主 DNS 与后备 DNS 的规则保持不变。
- 普通开发源码和 `bash scripts/verify-protection.sh` 的混淆后 Release 各通过 **199 项 XCTest**（MoriCore 160 项、MoriApp 39 项）。Release 转换的 Unicode、转义、插值、raw value、多行字符串和 Codable 输出对照通过。
- 版本更新为 **0.6.4（build 20）**。`bash scripts/build-installer.sh universal` 成功生成 arm64 + x86_64 应用、DMG、PKG 和 SHA-256 文件；两架构最低 macOS 13.0，Hardened Runtime 与严格签名验证通过。沿用项目本机 ad-hoc 应用签名、unsigned PKG 和未 Apple 公证方式。
- SHA-256、`hdiutil verify`、只读挂载 DMG 和展开 PKG 检查通过。DMG/PKG 内应用与发布应用的全部文件、权限及符号链接一致；PKG 版本和固定 `/Applications` 安装目标核对通过。临时挂载已卸载，展开文件已清理，未修改系统安装收据。
- 将同卷暂存并校验的正式应用替换到 `/Applications/Mori.app`，安装副本的全文件清单和严格签名再次通过，Launch Services 已刷新。按用户要求，在替换验证成功后删除旧 0.6.3（build 19）应用，未保留本次旧版备份。安装二进制 SHA-256：`6f9b60df374a8c4e051425d0643a5b42a2e3913285e8b0211b6b8bc72631d400`。
- Mori 起点未运行，替换后保持关闭。用户数据文件在构建及安装前后哈希一致，配置、锁定、事件与历史保持原样；未修改系统代理、TUN、DNS 或 NoLock 配置，未操作真实 Claude。没有 Git 提交、推送或远端发布。

## Mori 0.6.1 build 17 双客户端正式构建与安装（2026-11-18）

- 基于已提交并推送的 `ef3b398576d94448d08d0b0b0cc20b87f843df10`，沿用仓库 0.6.1（build 17）元数据，无版本号或功能代码修改。将 67 个 tracked 文件逐字节核对到 SSD 临时副本，在同源新缓存运行现有正式构建脚本；完成后删除副本和缓存。
- `bash scripts/verify-protection.sh`：PASS。Unicode、转义、嵌套插值、raw value、多行文字与 Codable 输出对照一致；转换后的优化 Release 全量 **169 项 XCTest**（Core 140 + App 29）通过。保留所有原测试与断言，实际窗口、按钮、自动交接/冲突、旧异步结果和 PID 末轮验证均在其中。本轮转换 69 个类型名、427 处文字、347 个片段；没有修改转换器。
- `bash scripts/build-installer.sh universal`：PASS。生成 arm64 + x86_64 正式应用、DMG、PKG 与 SHA-256 文件；最低 macOS 13.0，Hardened Runtime，本机 ad-hoc 应用签名。沿用既有 unsigned PKG／未 Apple 公证方式，不声称 Developer ID 分发。构建有 SDK `.pcm` 路径映射警告及 hdiutil 旧接口弃用提示，脚本退出 0，成品各项核验通过，没有为消除提示改变构建规则。
- `python3 scripts/verify-release.py`、逐架构 `lipo -verify_arch` 与 `xcrun vtool -arch … -show-build`：PASS。 收尾时曾从 dist 目录误用相对脚本路径而找不到脚本，随后改用项目绝对路径补验 PASS；不是成品或签名失败。静态标记、身份、签名、双架构和 13.0 目标验证通过；包内不含 Swift 源文件、dSYM 或保护映射表。
- `hdiutil verify`、只读挂载 DMG 后内容/签名/Applications 链接核对、`pkgutil --expand-full` 后内容/签名/PackageInfo 核对：PASS。两者应用逐文件与构建包一致；PKG identifier 为 `dev.local.mori.installer`，安装目标固定 `/Applications`。验证镜像已卸载，未通过安装器修改系统收据。
- 以先验证 `/Applications` 同卷暂存副本、再原子改名替换、失败可恢复旧包的方式将 `/Applications/Mori.app` 从 **0.6.1（16）升级为 0.6.1（17）**。替换后全文件清单、版本、双架构和严格签名再次 PASS；Launch Services 已刷新。安装二进制 SHA-256：`3c4531c9a87fa2b59f33514cac51b1313ae0019973e6a4e33d23f5c41578e674`。
- 本机 Mori 起点未运行，完成后未自动启动；没有启停 NoLock/AKClash、操作真实 Claude 或修改系统代理/TUN/DNS/路由。Mori 的 3 个持久文件在构建及安装前后哈希一致；保护、锁定与 Coffee 历史保持原字节。
- 旧 build 16 应用临时回退副本在新安装验证后删除；SSD 源码/测试/构建缓存、展开的 PKG、临时应用、验证脚本/日志和预览全部清理。下载、桌面、用户 Applications、Caches、Spotlight 当前/旧 bundle ID 及历史 Mori/Account-Guardian DMG/PKG 定向核对未发现其他历史测试包残留。保留已安装新版与 `dist/` 下**仅本次** DMG、PKG、SHA256SUMS 三个正式文件，未保留重复 `dist/Mori.app`。
- 开发阶段的独立 Review 仍覆盖相同功能源码，本阶段没有功能变更。实际客户端切换沿用夹具验收，未启动已安装完整应用做全导航／真实网络故障端到端操作；x86_64 已交叉编译及结构验证，未在 Intel 设备运行。仅发布记录有本地文档改动，没有新增 Git 提交或推送。

```text
2444856e920fe9fd985be758eb5bcf162368d70f96134898481b4d2a578e1344  Mori-0.6.1-universal.dmg
20cd08b44d2404035d9bf3bebf11ce02497a9ecac818c966c78dce44de1f3f51  Mori-0.6.1-universal.pkg
```

## Mori 0.6.1 NoLock 页面身份隔离与正式安装（2026-11-17）

- 版本从 0.6.0（build 15）更新为 **0.6.1（build 16）**，保持 universal（arm64 + x86_64）、macOS 13.0 最低版本、Hardened Runtime 和本机 ad-hoc 签名；PKG 仍按项目既有流程未签名、未公证。
- 页面专用 NoLock 身份/监听者/TUN 关联、请求门控、同端口交接失效和可见期间串行复核已落地，详见 `docs/261117_NoLockClientIdentity_SPEC.md` 的 A01–A20 映射。原始开发源码 128 项全量测试、46 项 NoLock 聚焦测试以及 85 条真实组件渲染/窗口/取消/实机只读断言通过。通用检测、CLI 与其他页面保持原逻辑。
- 原工作区 `bash scripts/verify-protection.sh` 的转换输出对照通过后，swift-package 在 Clang AST 依赖扫描中发生 SIGSEGV。未删除或修复原缓存；将 53 个源码/测试/脚本/打包文件及 Package.swift 按字节核对后复制到 SSD 独立目录，在新缓存运行同一脚本，Unicode、转义、插值、raw value、多行字符串、Codable 对照及混淆后的 Release **128 项 XCTest** 全部通过。转换 81 个类型名、398 处文字、334 个片段；原测试未删除或弱化。
- 在独立构建副本运行 `bash scripts/build-installer.sh universal` 成功，产物按字节复制回本仓库 `dist/`。`python3 scripts/verify-release.py dist/Mori.app`、两架构 `lipo -verify_arch`、`vtool -show-build`、`hdiutil verify` 及在 dist 下执行 `shasum -a 256 -c Mori-0.6.1-universal.SHA256SUMS` 全部通过。曾在仓库根目录误查校验文件，纠正工作目录后通过，文件本身无误。
- DMG 只读挂载校验、PKG 展开检查通过：二者包含的应用与构建包逐文件一致，版本 0.6.1 / build 16，PKG 目标固定 `/Applications`。未使用安装器修改系统收据。
- 已备份原安装应用、原 dist 应用及完整 .git。以先验证暂存副本、再原子替换的方式更新 `/Applications/Mori.app`；严格签名、版本及全包文件 SHA-256 再次核对通过。安装前后 Mori/旧版用户数据的哈希清单一致。Mori 当前未运行，未自动打开应用；未启停 NoLock/AKClash、未操作真实 Claude、未改代理/TUN/DNS/路由或保护状态。
- 安装二进制 SHA-256：`1a2ff2a23c9b11f18f08001bf37e702f9b78755c1d6fc702e21ea7d161530427`。本机回退副本与构建工作区：`/Users/alex/Library/Caches/MoriReleaseBackups/0.6.1-16-20261117-233617`；日志：`/tmp/muri-nolock-dev/release-logs/`，不进入发布包和 Git。
- 当前仅构建与安装完成，提交/推送正在收尾；最终 Git 结果回写同一 SPEC。没有创建 GitHub Release 或上传构建附件。

```text
bf1520fb12a2a9691cd114842667780e82451b8e3c82e6f63a2b496058b6725d  Mori-0.6.1-universal.dmg
0c7b4dba3546aadd6f8650e61dfcca917c48707cb4d612c98855b03f7e4a0629  Mori-0.6.1-universal.pkg
```

## Mori 0.6.0 改名、发布保护与迁移（2026-11-16）

- 应用、SwiftPM 模块、源码目录、可执行文件、诊断命令、Bundle ID 和发布包统一使用 Mori。保留旧 SwiftPM 产品与 `--guarded-cli` 的开发兼容入口；发布应用只包含 Mori 可执行文件，新生成的终端脚本使用 `--session-cli`。
- 发布构建使用独立源码副本，选择性混淆本项目类型名及用途字符串；持久化属性名、CodingKeys、枚举原始值、多行脚本和实际字符串值保持兼容。最终副本（含回归测试源码）转换 69 个类型名、334 处字符串，共 290 个不同片段。裁剪调试／局部符号并启用 Hardened Runtime，再进行签名和静态标记检查；不移除所需 Swift 元数据，不使用运行时解密加载器。
- HTTP 探针改用有界、可取消且不落盘的 stdin 管道传递 curl 配置。回环服务器验证原 URL、User-Agent、Cache-Control 和无 Cookie 行为；挂起请求时读取真实 curl 子进程的内核参数，确认只包含 `--disable --config -`。补充二进制 stdin、双向大流量、提前关闭 stdin、截止时间和管道描述符回收测试。
- 旧数据目录整体迁移，保留状态、锁定、心跳、事件、Coffee 历史及额外文件的原始字节；只读加载不写入。已有 Mori 状态不被覆盖，迁移冲突或损坏会报错。应用启动测试确认迁移后仍回到观察模式，保留原锁定和设置。测试全部使用临时目录，未迁移真实用户数据。
- 普通开发源码与混淆后的 Release 源码各通过 **104 项 XCTest**。额外的实际 Swift 编译／运行对照夹具验证 Unicode、转义、嵌套插值、原始字符串、枚举原始值、多行脚本与 Codable 输出一致。30 项安装发现回归检查通过；新旧诊断命令的 `--help` 输出一致。
- `bash scripts/verify-resources.sh 100` 通过：四批压力场景预热后端口、文件描述符和内存保持平台期，包括新增 stdin 管道参与的 HTTP 成功、失败、取消与 NoLock 重试。最终静置时约 18.83 MiB RSS、49 个 Mach 端口、4 个描述符；原始结果位于本机 `.build/resource-stress.63LWN2/`。
- `bash scripts/build-installer.sh universal` 成功生成 `dist/Mori.app`、`Mori-0.6.0-universal.dmg`、`Mori-0.6.0-universal.pkg` 及 SHA-256 文件。两个架构均验证为 macOS 13.0 起，严格签名与选定敏感标记检查通过，DMG／PKG 校验和复核通过。应用为 ad-hoc 签名，安装包未签名且未公证。修复了原脚本在当前 lipo 下同时校验多个架构时失败的问题，改为逐架构验证。
- 本地 origin 已指向 `https://github.com/zerovoxxx/Mori.git`，移除 upstream。GitHub 的改名、解除 fork 和私有化由用户完成，本轮没有远端写入、提交或推送。没有安装或启动应用、操作真实 Claude，GUI、Terminal 交互和真实用户目录升级仍需手动验收。

混淆只降低常规静态检查的便利性。可读源码、界面、日志、剩余运行时元数据和内存仍可能说明用途，静态检查通过不能解释为无法被识别。

## 资源泄漏修复与压力验证（2026-11-15）

- 命令执行器改用 `posix_spawn`、独立进程组和有截止时间的 `poll/read`，超时或取消时先 TERM，再在至多 100 ms 宽限后 KILL 并回收直接子进程，同时关闭所有管道。普通命令默认三秒和 4 MiB 输出上限；HTTP 使用各自的时间及响应上限。移除持有已退出进程三秒的延迟 watchdog。
- 两个监控循环不再在休眠期间持有模型。释放时取消任务并注销唤醒观察者；模型创建/释放压力验证 100 次全部通过。
- 本机旧实现即使调用 `URLSession.invalidateAndCancel()`，反复创建会话仍出现持续内存增长。复用会话能够降低内存，但 `reset/flush` 在保活服务端夹具中仍复用了连接，不能满足每轮出口探测必须使用新连接的要求。内置出口、Coffee、NoLock HTTP 探针统一改用 macOS 自带 curl，由有界命令执行器回收；忽略 curlrc，显式选取代理且不回退直连，保留 TLS 校验和 NoLock 不跟随重定向的约束。
- HTTP 进程在 Dispatch 后台线程执行，避免阻塞 Swift 协作执行器。12 个 HTTP 请求同时等待时，本机检查仍能在一秒内完成。响应流在读取阶段限制大小；原始二进制正文与状态/最终 URL 分开解析。
- 93 项 XCTest、30 项安装发现回归检查通过；覆盖忽略 TERM、后代持有管道、提前关闭 stdout、输出超限、取消、模型释放、二进制正文、新连接、拒绝重定向和本机巡检不被 HTTP 阻塞。

同一独立回环代理、相同 `-O` 编译条件下执行 5000 次出口失败重试：旧提交的 RSS 约 **318.6 MiB**，修复版结束后约 **7.4 MiB**。修复版后半程 Mach 端口保持 **25**、文件描述符保持 **3**；单独对修复版执行 1000 次重试后的 `leaks --atExit` 报告 **0 leaks / 0 bytes**。

优化编译的完整压力验证：每项四批，第一批预热；下表比较预热结束与最后一批。HTTP 夹具运行于独立 Python 进程，避免服务端内存干扰测量。

| 场景 | 总次数 | Mach 端口 | 文件描述符 | RSS（MiB） |
| --- | ---: | ---: | ---: | ---: |
| 短命令 | 4000 | 27 → 27 | 3 → 3 | 8.08 → 8.12 |
| TCP 端点探测 | 4000 | 37 → 37 | 4 → 4 | 10.06 → 10.09 |
| HTTP 成功响应 | 4000 | 33 → 33 | 4 → 4 | 10.27 → 10.27 |
| 出口失败重试 | 4000 | 33 → 33 | 4 → 4 | 10.38 → 10.42 |
| NoLock 失败重试 | 4000 | 33 → 33 | 4 → 4 | 10.47 → 10.52 |
| HTTP 取消 | 400 | 34 → 34 | 4 → 4 | 10.12 → 10.19 |
| 本机巡检 | 400 | 57 → 57 | 4 → 4 | 18.36 → 18.56 |
| 监控模型创建/释放 | 100 | 58 → 59 | 4 → 4 | 19.17 → 18.50 |

另验证一次真实 HTTP 超时；全部场景通过预热后的端口、描述符和 RSS/physical footprint 判定。最终静置后 RSS 18.42 MiB、physical footprint 7.23 MiB、Mach 端口 51、描述符 4。原始结果保存在本机 `.build/resource-verification-curl/` 的 `report.json`、`samples.csv`、前后对照日志与源码 SHA-256；可用 `bash scripts/verify-resources.sh 1000` 重跑。

- arm64 Release 应用构建及 ad-hoc 签名验证通过，产物为 `dist/Account Guardian.app`。
- 真实只读诊断通过当前系统代理取得 SG 出口，Coffee 返回 78 分，ChatGPT HTTPS 请求成功。Coffee 的第三方服务状态接口仍返回「轻微故障」，正常展示提醒。
- 本轮未修改系统代理、DNS、NoLock 配置或保护状态；进程终止测试只处理测试创建的子进程。未执行整夜 GUI/WebKit 观察，不把有限压力测试解释为所有长期场景均无泄漏。

## 0.5.0 build 14 侧栏对齐（2026-11-14）

- 侧栏菜单改用统一组件：22 点图标列、10 点图文间距、42 点行高与一致内边距。六行文字共用同一左边界，图标按同一中心线排列；选中只改变文字权重与颜色／背景，不改变布局尺寸。
- 使用实际组件在独立 ImageRenderer 程序中渲染浅色／深色与选中／未选中状态，目视确认六行对齐、名称完整、选中背景尺寸一致。渲染不创建 GuardianModel，不读取保护状态或发送网络请求。
- arm64 Release、应用签名和 DMG／PKG 构建通过，更新已安装应用至 build 14。Guardian 当时未运行，未自动打开；下次打开生效。完成后清理本次渲染程序、图片及构建缓存。

## 0.5.0 build 13 简化检测与清理（2026-11-14）

- 按用户要求移除「核心 DNS 实际响应」「Cloudflare 专项检测」「Cloudflare DoH 专项检测」。同时删除本机 id.server 查询、专项域名请求及相关状态／参数；不是仅隐藏界面。保留 ChatGPT 连通性、本机代理／TUN、网卡和保存的 DNS 设置检查，保护策略不变。
- 明确保存的 DNS 设置不能证明核心实际加载配置或实际 DoH。停止本轮 NoLock 配置修复，保留当前可用的网络配置。
- 79 项 XCTest 通过。真实完整 NoLock CLI 仅输出 20 项，退出码 0，ChatGPT HTTPS 请求成功；local-only 正常跳过该 HTTP 请求。Release 二进制不含被移除项目或专项域名字符串。
- 完成 build 13 arm64 Release、DMG／PKG 生成和校验，更新已安装应用并核对二进制与发布副本一致。Guardian 当时未运行，未自动打开应用；下次打开加载新版。
- 清理专用网络诊断目录中的 apply／recover 脚本、watchdog 日志、配置快照与截图，旧 NetworkConfigBackups、Net.Coffee 临时网页／脚本／响应／截图、专用分析目录，以及构建缓存和历史安装备份。确认历史 apply／watchdog 没有活动进程或已加载的 launchd 任务。
- 6 个专用 WebKit 测试缓存目录为空，但带有 macOS 的 sunlnk 系统保护标记，无法删除空目录本身；无缓存文件残留。保留 NoLock 正式配置、订阅、账户数据、活动 IPC 和其他应用的正常数据。
- 收尾确认 System proxy 与 TUN 均开启，macOS HTTP／HTTPS／SOCKS 代理均启用，ChatGPT 请求 HTTP 200。本轮未操作 NoLock 开关、重载配置或修改 DNS。

## 0.5.0 build 12 联动说明与未确认项排查（2026-11-14）

- 校内网说明改为当前版本已实测的组合开关：至少联动 Override DNS 与 Use hosts，关闭校内网模式会同时关闭两者。仍为说明项，不从覆写状态推断校内网实时状态，不操作开关。
- 78 项 XCTest 通过，arm64 Release 打包和严格签名校验通过。备份 build 11 后更新 `/Applications/Account Guardian.app` 至 build 12；确认 Guardian 处于观察模式后重开，安装副本与构建二进制一致，重开后保持观察模式。本轮没有执行窗口交互验收。
- 完整 NoLock CLI 复现三项未知：核心 DNS 无有效响应、两项 Cloudflare 专项 TLS 未建立；ChatGPT HTTPS 请求成功。对本机 1053 的普通 A 与 id.server 查询均 UDP 超时、TCP 拒绝连接，netstat 未发现该监听端口；因此不是仅 id.server 不受支持。
- 保存设置为 redir-host，但普通系统 DNS 和经 utun4 向配置 DNS 地址的 A 查询返回 198.18.0.x 虚拟地址，显示实际解析链路与保存设置存在不一致迹象。不能单凭保存配置证明运行模式或实际 DNS 上游。
- 同一显式 HTTP 代理路径下，ChatGPT 和 Cloudflare 普通 trace 均 HTTP 200；随机 Cloudflare 两项专项域名按域名连接均 curl 35。用 Cloudflare HTTPS DNS API 取得真实地址，再保留原域名 Host/SNI 和证书校验通过该代理连接，两项均 HTTP 200。差异集中在按域名解析、分流或代理转发路径；改变 CONNECT 目标也可能改变规则匹配，尚不能唯一确定具体 DNS 上游、哪条规则或实际配置来源。
- 排查前后 NoLock 单键配置、macOS 系统代理指纹一致，NoLock GUI／核心 PID 均保持 45692／51788。没有重启 NoLock、重载订阅、切换 System proxy／TUN 或改写 DNS；未终止真实 Claude 进程。

## 0.5.0 NoLock 只读检测（2026-11-14）

- 新增「NoLock检测」，将原菜单「coffee检测」改为「Coffee检测」。新页、命令行 `--nolock` 与 `scripts/check-nolock.sh` 复用同一检测引擎，不接入 GuardianPolicy 或急停。
- 78 项 XCTest 全部通过。新增覆盖 System proxy 与 TUN 均必需、配置读取失败、真实代理端口与路由、物理网卡别名的稳定唯一 ID、DNS 主上游／策略／后备／引导、凭据脱敏、TLS 失败保持未知、重定向或 HTML 不得冒充检测成功等情形。
- 本机 `--nolock --local-only` 和脚本入口均通过；`--help` 正常，`--local-only` 单用或与 `--coffee` 混用均在探测前返回 64。原有默认只读诊断仍可运行。
- 本机完整 NoLock 诊断确认 System proxy 和 TUN 开启、两条采样均经过 utun4、三张物理网卡保存 Cloudflare DNS、主 DoH 与阿里加密引导符合约定。核心 DNS 返回 `sin24`，只展示为上游标识；ChatGPT 连通请求成功。另有一项私网 DNS 策略提示核对范围；Cloudflare 两项专项 TLS 请求失败，显示未知而非 DoH 关闭，CLI 返回 2。
- 检测前后，NoLock 单键配置、macOS 系统代理与三张网卡 DNS 的指纹均相同，NoLock GUI／核心 PID 保持 45692／45695。没有修改、重启 NoLock 或终止用户进程。
- 完成 0.5.0（build 11）arm64 Release、应用签名校验和 DMG／PKG 构建，安装包 SHA-256 校验通过。已备份原 0.4.1，将未运行的 `/Applications/Account Guardian.app` 更新至 0.5.0，安装副本的签名与可执行文件校验通过。
- 原生界面已编译通过；本轮未进行真实窗口交互或重启 Mac 验收，未对用户的 Claude 执行急停测试。

## 0.4.1 系统代理绕过规则误判修复（2026-11-14）

- 复现常见系统代理例外列表导致代理路径一直未知、出口探针不发送的问题：旧实现会阻止所有非 `.local` 通配规则，包括 `*zhihu.com`、`127.*` 和 `10.*`。
- 仅对涉及受保护目标的通配规则保留阻止，并用 macOS `CFNetworkCopyProxiesForURL` 核对四个受保护 HTTPS 目标的选路；PAC、按网卡冲突、IP / CIDR 例外等未知策略保持不变。
- 新增回归用例先在旧实现上复现失败；修复后 57 项 XCTest 全部通过，包括混合绕过规则、受保护域名拦截与代理拒绝后不直连。
- 使用修复后的只读诊断核对本机当前配置：系统 HTTPS 代理 `127.0.0.1:7892` 被识别，Cloudflare 与 Claude 出口均为 SG，Net.Coffee 返回 78 分。DNS 返回未检测到泄露；网站服务状态当时为轻微故障，不能视为全部检查通过。
- 完成 0.4.1（build 10）arm64 Release 编译、签名校验及 DMG / PKG 构建。
- 随后按用户授权将 `/Applications/Account Guardian.app` 替换为 0.4.1 并重启，确认运行的是安装目录内的新版本，二进制与发布包一致。界面和事件日志均显示系统 HTTPS 代理已确认、出口 SG 与目标 SG 一致、出口规则通过。保护保持观察模式；未更改系统代理和保护设置，未启动或终止真实 Claude。

## 0.4.0 安装包构建（2026-11-14）

- Coffee 状态由应用持有，启动自动触发一次检测，切换页面或重开窗口不重复触发；保留手动重新检测。首个实时出口观测仅建立基线，不误取消启动检测。
- 完成 0.4.0（build 9）arm64 Release 编译与应用打包，生成 DMG、PKG 和 SHA-256 校验文件。DMG 提供 Applications 拖拽入口，PKG 的安装目标为 /Applications。
- 应用使用本机 ad-hoc 签名；本机无 Developer ID 证书，PKG 未签名，也未进行 Apple 公证。
- 按用户要求，本次只构建安装包，未运行安装器，也未进行安装或启动流程验证。

## Coffee 检测与概览状态布局（2026-11-14）

- 左侧第二项新增「Coffee检测」，直接调用 Net.Coffee 网页接口，保留原有评分分档、地区、DNS/UDP、语言和时区判断；检测结果与启动门禁、急停、锁定状态分离。
- 55 项 XCTest 通过，包括新增的 10 项 Coffee 检查；30 项安装发现回归检查通过。真实终止测试仍只操作测试创建的 sleep 子进程。
- 真实 HTTP/DNS 诊断返回 SG 出口、网站评分 78，风险、归属地、DNS、连通性和服务状态接口均完成。未对真实 Claude 发送信号。
- 在独立临时状态目录运行原生 UI 验证，WebKit 返回 WebRTC 候选、Canvas/WebGL 和设备信息；取消后重新检测成功。主保护设置与锁定保持原状态。
- 检查浅色/深色界面，以及 980、1080、1280 点宽窗口。概览状态文字保留红/绿/橙语义，顶部图标与状态标记仍着色；同排卡片等宽等高，统一 24 点内边距、标题图标宽度和内容间距，长文本自然换行。
- 完成 arm64 应用打包与 ad-hoc 签名验证。未将网站低分、DNS 或 UDP 结果接入急停规则。

## 0.2.3 CLI 进程识别（2026-11-07）

- 修复 `ps comm` 仅返回 `claude` 时漏检原生 CLI：使用 `proc_pidpath` 核实实际可执行路径，并保留 UID、PID 与启动时间复核。
- 无法核实疑似目标时返回检查未知，禁止仅凭进程显示名急停；终止后也不会把路径读取失败误计为已经退出。
- 35 项 XCTest 全部通过，无跳过或失败。覆盖原生 CLI 短名称、伪造名称、未核实身份、桌面主进程及辅助进程、被改名的 Node 入口。终止测试仅操作自身创建的 sleep 子进程。
- 修复后的只读诊断实际识别到两个原生 CLI（PID 94272、77919），对应已安装的 2.1.319 可执行文件。诊断时桌面端已退出；此次未执行真实 Claude 急停。
- 0.2.3（build 7）构建并重开后，实际 GUI 显示「已识别 2 个受保护进程」。保持观察模式，未启用自动急停，也未对真实 Claude 发送信号。

## 0.2.2 图标来源统一（2026-11-07）

- 移除主界面出现时对 `NSApplication.applicationIconImage` 的动态覆盖；Dock 图标统一由应用包的 `CFBundleIconFile` 提供，侧栏插画仍从同一渲染器生成。
- 构建改用全新的临时应用包，签名并验证成功后替换旧包。确认最终 Resources 仅包含 `GuardianSafe.icns` 和 `GuardianMascot.png`，不再夹带旧 `Guardian.icns`。
- 从 macOS `NSWorkspace.icon(forFile:)` 读取打包应用的默认图标并目视确认是小锁。解包 ICNS 检查 10 个尺寸：8 个像素完全相同，16/32 像素的非 Retina 编码有轻微差异，平均通道差异均小于 1/255。
- release 构建、严格签名校验和脚本语法检查通过。刷新此应用的 Launch Services 注册；未重启当前守护或 Dock，未实时观察用户当前旧进程的退出动画。

## 0.2.1 Dock 窗口恢复（2026-11-07）

- 增加应用重新打开事件处理，通过 SwiftUI 的主窗口标识恢复窗口；菜单栏持续监控逻辑不变。
- 独立 SwiftUI 验证程序复用同一 delegate 和窗口修饰器，包含常驻菜单栏。通过系统打开应用请求触发 reopen，连续两次关闭后恢复、一次最小化后恢复均通过，每次仅有一个可见主窗口。
- 验证程序不加载 GuardianModel，不读取保护状态，不启动或终止 Claude。未中断当前守护；未对实际 Dock 进行人工点击验收。
- 0.2.1（build 5）release 构建完成，打包应用通过严格签名校验。

## 0.2 通用代理检测（2026-11-07）

- 30 项 XCTest 全部通过，无跳过或失败；包括不同隧道名称、无关虚拟网卡、部分直连路由、路由缺失、静态 HTTPS 代理、PAC/SOCKS 等未知模式、按网卡配置冲突、绕过规则、CLI 环境清理及路径切换。
- 本地临时 TCP 代理集成测试实际收到 Cloudflare HTTPS CONNECT；返回 403 后出口检测保持未知，没有取得直连出口结果。测试不修改系统代理。
- 自动急停测试只终止自身创建的 `/bin/sleep` 子进程，不终止真实 Claude。
- 只读真实诊断：不读取任何代理客户端配置，识别系统隧道 utun1500，Cloudflare 出口地区 JP；公网地址默认隐藏。未更改保护状态。
- 0.2.0（build 4）release 打包与 ad-hoc 签名完成，`codesign --verify --deep --strict` 通过。保留正在启用保护的旧进程，新包下次重开生效；本轮未做新版 GUI 交互验收。
- 未逐一安装或验收其他品牌代理客户端；支持范围按 README 中的系统网络模式界定。真实 Claude 经系统 HTTPS 代理启动、切换客户端及断网急停仍按 docs/testing.md 手工验收。

## 0.1 初版历史记录

验证日期：2026-11-07。本机 macOS，Clash Party 2.0.4。

### 已完成

- `swift test --disable-sandbox`：19 项 XCTest 全部通过，无跳过或失败。
- 自动急停测试仅创建并终止自己的 `/bin/sleep` 子进程，并验证过期进程身份不会被终止。
- `guardian-diagnostics --network`：识别 Party 内核在线、实际路由使用 utun1500、发现当前用户的 Claude 进程、发现 Claude Code 命令；Cloudflare 返回有效 JP 地区。未输出公网 IP。
- release 构建、`.app` 打包、图标生成、本地 ad-hoc 签名成功。
- 实际打开打包应用，验证主窗口、出口设置和观察模式。
- 在实际界面逐项点击网络超时、地区漂移、IP 不匹配、代理退出模拟，结果符合规则；真实急停按钮在观察模式下禁用。
- 发现并修复 macOS `ps` 列对齐空白导致的路径匹配错误，并添加对应回归输入。

### 尚未执行的破坏性验收

未终止用户正在使用的 Claude，未关闭 Clash Party、TUN 或网络，未执行真实节点切换。真实 Claude 急停、受管启动和网络故障端到端验收，需在用户保存工作后按 docs/testing.md 操作。

模拟和临时进程测试证明规则及终止机制工作，不等于验证所有真实代理分流、IPv6 路径或 Claude 子进程。应用当前留在观察模式。

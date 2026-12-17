# DNS 待确认地址、双连接识别与 UDP 手动检测结果

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261217-52e |
> | 文档状态 | 已完成 |
> | 发布版本 | 1.0.6 |
> | 创建日期 | 2026-12-17 |
> | 最后更新 | 2026-12-17 |
> | 作者 | zerovoxxx |
> | 关联文档 | [DNS 出口复检](261217-lej_DNSLockRecovery_SPEC.md)、[检查频率](261204-db6_UnifiedBlockingFrequencyPolicy_SPEC.md) |
> | 一句话目标 | 在 DNS 提醒中列出地区未确认的地址和原因，单独使用 HTTPS 时保留手动 UDP 结果，确认 TUN 后自动检测。 |

## 目标与非目标

按缺陷修复。1.0.5 的 DNS 提醒可能把已确认的首个出口显示为唯一证据。UDP 手动结果会在重新检测时消失。保留 DNS 泄露判据、保护开关和锁定规则。只使用现有运行记录，不重放网络流量，不改宿主机配置。

## 变更范围

- MoriCore 的 DNSLeakProbe、AuditModels、AuditEvaluator 保留每个地址的查询情况和原因，区分未确认与确诊泄露。
- NetworkInspection 独立校验系统代理和隧道路由。GateAuditRunner、MoriModel 将 HTTPS 下手动 UDP 与全检和定时缓存分开。EnvironmentGateView、MoriView 和 MoriMenuBarPopoverView 区分实际连接和手动状态。
- 同步相关测试和中英文规则说明。沿用隐藏 IP 和诊断脱敏流程，地址不写入事件摘要。

## 实现说明

中等严重度。12 月 17 日 10:14:09 的事件只记录 15/16 通过和 4 项提醒。截图中首个 DNS 为美国 Google，共 18 个。原探测未保留每个地区查询的错误，展示只取首个地址或命中泄露的地址。现有日志不能回溯当时其余解析器，重新查询可能得到另一组地址。

1. 地区查询部分失败时，显示待确认数量和对应 IP、原因。已确认的中国大陆 DNS 按原条件优先判定。没有可用归属时保持未知，不缓存为成功。
2. 单独使用 HTTPS 时的 UDP 结果原来与定时检查共用 10 分钟缓存，强制刷新或缓存到期后，跳过的检查会覆盖上次手动结果。改为在当前会话中保留实测时间、网络和出口。只在点击按钮后测试 UDP。先复核本地连接，必要时补查 Claude 出口，不启动 DNS 或浏览器全检。
3. 未经手动测试时显示灰色，不新增启动或解锁前置条件。网络或出口变化、系统唤醒后仍可查看历史结果，切回原地址也需要手动复测。短暂缺少出口信息时保留结果，待出口确认后再判断是否有效。同一网络下有效的实测失败在切换为阻断时立即生效。
4. 同时开启 HTTPS 代理和 TUN 时，旧版只校验代理。本机系统 HTTPS 代理已开启，两个参考 IPv4 地址的系统路由都经过 utun0。现在分别读取系统代理和路由，确认两条路由均经由现存隧道接口时展示两种连接。保留 HTTPS 的域名、端口和故障处理，代理异常时不回退。隧道切换时清除 UDP 缓存，丢弃过期任务的结果。

## 外部参照与设计取舍

沿用 [Net.Coffee Claude 页](https://ip.net.coffee/claude/) 的 DNS 查询顺序和判据。正常时仍只展示首个 DNS，有问题时突出具体地址。按用户两次明确选择，只有 HTTPS 代理时才手动触发。TUN 单开或与 HTTPS 双开都沿用原自动检测，Claude 仍优先使用已确认的 HTTPS 代理。自动发包前复核路由，参考路由无法保证所有 UDP 目的地均走隧道。保留现有会话边界，避免跨重启持久化 UDP 公网地址。

## 验收标准

1. 首个地址正常、后续多个地区未确认时，摘要有数量，详情逐项列出地址和原因。隐藏 IP 和导出脱敏生效，正常地址不会被标为异常。
2. 仅有 HTTPS 代理时，普通全检、菜单、后台和解锁均不发 UDP。默认未测时不计入告警。点击手动测试不会刷新全检时间，实测后普通刷新或缓存过期不清空上次结果。
3. 同一网络下实测不一致仍按策略生效。网络或出口改变、系统唤醒后，旧结论只作历史展示。超时或没有返回的结果不能显示为通过。
4. 双开时显示 HTTPS 和 TUN，UDP 按照原隧道规则在全检和已启用阻断的巡检中检测。两条参考路由只覆盖一条、接口缺失或仅存在未使用的 utun 时，不误报已确认 TUN。关掉再打开同名隧道时不可复用之前的缓存。

## 验证计划

- 用户禁止在宿主机运行测试。开发期间只执行无窗口编译、静态检查与独立代码评审。按追加的升级要求打包正式版，备份并替换旧版，重启 Mori 后恢复保护，通过应用自身的巡检确认锁定状态。
- 在独立 macOS 环境中可使用 `swift test --disable-sandbox --filter 'IPIntelligenceAndLeakTests|NetworkInspectionTests|UnifiedGateRuleTests|MenuBarPopoverPresentationTests|EnvironmentGatePresentationTests'` 验证。

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-17 | 只读核对事件、系统日志、截图和源码 | 已定位 | 未记录具体查询失败地址，现有 UDP 结果会被重新检测覆盖。 |
| 2026-12-17 | `swift build --disable-sandbox` | PASS | 编译应用、核心模块和诊断工具，未启动应用。 |
| 2026-12-17 | `swift build --disable-sandbox --target MoriCoreTests` | PASS | 只编译。覆盖 DNS 失败地址与脱敏、双开识别、手动结果保留、临时缺少出口与换网。 |
| 2026-12-17 | `swift build --disable-sandbox --target MoriAppTests` | PASS | 只编译。更新未测 UDP 的提醒计数和文案断言，补充同名隧道重连、唤醒与告警转阻断场景。 |
| 2026-12-17 | `ocr delegate preview`、`ocr delegate rule` 与独立静态复核 | PASS | 覆盖 19/19 个相关文件。修复缓存、历史结果、策略切换和界面断言后已复核。 |
| 2026-12-17 | `git diff --check`、`spec-lint.sh` 与 `spec_workflow.py list` | PASS | 只检查代码差异格式及文档元数据。 |
| 2026-12-17 | 1.0.6 发布增量独立静态复核 | PASS | 版本与发布文档一致，累计审查 20/20 个相关文件。 |
| 2026-12-17 | `plutil -lint packaging/Info.plist`、`bash scripts/build-installer.sh x86_64`、`bash scripts/build-installer.sh arm64` | PASS | 1.0.6（构建号 7）两个架构的正式版应用、DMG、PKG 和 SHA-256 清单已生成。应用沿用 ad hoc 签名，安装包未签名，未经 Apple 公证。构建工具提示映射后的预编译模块路径缺失和磁盘映像工具用法即将弃用。 |
| 2026-12-17 | `shasum -a 256 -c`、`hdiutil verify`、只读挂载、`pkgutil --expand-full`、`lipo -archs`、`python3 scripts/verify-release.py` | PASS | 四份安装包的架构、版本、应用签名和包内容已校验，同架构的 DMG 和 PKG 所含应用完全一致。 |
| 2026-12-17 | `diff -qr dist/Mori.app /Applications/Mori.app`、`python3 scripts/verify-release.py /Applications/Mori.app`，核对进程、界面和状态文件 | PASS | 已保留旧版并原子替换为 arm64 版。重启后启用保护，识别到 HTTPS 与 TUN 双开，16/16 个阻断项通过，含网卡 DNS 和 DNS 出口。没有锁定，无需手动解锁。设置与出口基线不变。 |

未在宿主机运行测试套件、保护测试、资源脚本或另外触发完整环境检测。UDP 为告警项，本次启用保护的自动巡检未对其发包，不据此判断 UDP 出口。

## 变更日志

- 2026-12-17 根据 1.0.5 用户反馈定位缺陷，明确手动触发和保留结果的范围。
- 2026-12-17 根据双开时的选路要求，同时展示 HTTPS 与 TUN，保留 HTTPS 作为 Claude 路径。复核并修正同名隧道重连、手动结果失效和阻断规则切换。
- 2026-12-17 升级至 1.0.6（构建号 7），完成双架构打包、本机替换、重启与恢复保护。

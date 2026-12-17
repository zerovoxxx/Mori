# DNS 出口复检与锁定恢复

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261217-lej |
> | 文档状态 | 已完成 |
> | 发布版本 | 1.0.5 |
> | 创建日期 | 2026-12-17 |
> | 最后更新 | 2026-12-17 |
> | 作者 | zerovoxxx |
> | 关联文档 | [锁定提示](261217-qwi_LockRecoveryGuidance_SPEC.md)、[阻断与检测频率](261204-db6_UnifiedBlockingFrequencyPolicy_SPEC.md) |
> | 一句话目标 | DNS 出口按 Net.Coffee 的 Claude 页查询和判定，同一出口的轮询不再丢弃全检结果，手动复检失败可追溯。 |

## 目标与非目标

本机改好网卡设置后，DNS 出口仍无法确认，保护状态仍显示上一次锁定原因。修复探测与结果更新，区分当前问题、历史锁定和待确认的出口变化。沿用手动复检、禁止自动解锁和原有检查项阻断开关。仅调整 DNS 出口这一项的泄露判据，保留网卡 DNS、出口地区和 UDP 行为。升级时备份原应用，保留真实锁定、出口基线和历史事件，不改网络设置。

## 变更范围

- MoriCore 的 DNSLeakProbe 按顺序取样，AuditEvaluator 和 AuditModels 统一判定与说明。IPIntelligenceAndLeakTests、ProbeHTTPTests 覆盖顺序、地区、错误和代理路径。同步 README.md 和 README.en.md 的规则表。
- MoriApp 的 MoriModel 和 ProtectionGateTests 处理锁定后的重复采样、复检和失败记录。MoriView、MoriMenuBarPopoverView 和「环境检测」共用锁定提示。EnvironmentGatePresentationTests 覆盖检测页的 DNS 出口、服务商和锁定提示。
- 网卡 DNS 与 DNS 出口各有独立输入。重试已绕过探测缓存，历史锁定没有写错，不改存储格式。

## 实现说明

高严重度。12 月 16 日 18:46 曾因 DNS 出口受限锁定。12 月 17 日 08:51 全检提示网卡 DNS，09:01 已转到 DNS 出口。09:04 用本机配置只读模拟解锁，16 项通过 15 项。DNS 返回 21 个不同地址，原解码器从第 17 个起整份拒收。另测地区查询一次发送 16 个仅返回 10 个。此前失败解锁只弹窗，不能据此推断每一次历史失败的原因。

1. 按官网 Claude 页触发两次随机域名解析，等待 1.5 秒，最多取两轮列表。复用现有 256 条输入上限，校验并按原顺序去重。逐个查询地区，查到中国大陆 DNS 后停止，保留观察到的地址总数。Claude 出口在中国大陆以外时提示可能泄露并显示命中地址，否则展示第一个地址和服务商。优先使用同一 Claude IP 的 Net.Coffee 地区信息，缺失时用当前 Claude 出口地区。只在该轮复用到同一服务的连接，沿用当前代理或隧道和整轮 18 秒上限。空列表或部分归属保留提示，所有归属不可用、响应错误、超限或取消均不标通过。
2. 已锁定时，旧基线与新出口的差异在普通报告保留。后台重复看到同一新出口时，避免仅因这项差异再次触发锁定并废弃全检。真实路径、出口或规则变化仍使旧结果失效。复检通过且保存成功才更新基线并解锁。
3. 保护状态摘要优先指明本次复检问题或手动确认步骤，保留历史原因。将解锁失败以脱敏事件记录，避免把单纯待解锁报成新的环境故障。

## 外部参照与设计取舍

用户明确要求对齐 [Net.Coffee 的 Claude 页](https://ip.net.coffee/claude/)。核对其 [页面脚本](https://ip.net.coffee/claude/claude-page.js?v=20260916a) 和隔离浏览器的 DNS 流程。一次返回 21 个地址，地区查询 21 次，最大并发 1，未发批量请求，用时约 12 秒。页面只比较中国大陆 DNS 和 Claude 出口，Mori 其他独立规则仍拦截 10 个受限地区。Claude 本身在中国大陆时，网页会继续查余下地址，Mori 查到中国大陆 DNS 即停止，两者均不会据此判为泄露。检测服务故障留作待确认，避免把故障当成没有泄露。

| 决策 | 方案与推荐 | 结论 | 确认方式 |
|---|---|---|---|
| DNS 出口规则 | A 只扩大响应上限并分批查地区，仍会与网页判断不同。B 按网页逐个查询，比较中国大陆 DNS 与 Claude 出口，推荐 B | B | 用户确认 |

## 验收标准

1. 16、19、21 个合法地址均能查全。重复地址只查一次，末尾出现中国大陆 DNS 时非中国大陆出口判失败，其他地区不误判，命中即停。畸形、过大、取消或未确认的结果不能伪装成通过。
2. 已锁定且 IP 改变时，同一新出口的轮询不再丢弃进行中的手动全检。当前已有锁定和旧基线不变，实际换出口、保存失败或新风险仍拦截恢复。
3. 在「环境检测」展开「保护状态」，可以分清当前问题和原锁定。失败解锁留下具体、脱敏的事件。恢复后手动检查能够解除锁定并更新基线。
4. 缺陷先复现后验证。需要独立 Review，涉及跨层检测和保护行为。

## 验证计划

- 聚焦验证 DNS 响应、锁定期间并发、失败日志、保护状态文字。使用只读审计和临时状态副本核对解锁，无需更改真实锁定。
- 用户要求停止在宿主机运行测试，收到后已中止。最终交付验证限于静态审查、编译、打包及文档检查。窗口回归、完整测试、保护与资源脚本保留给独立环境。

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-17 | `swift run mori-diagnostics --audit --json`、临时只读 Swift 探测 | FAIL | 网卡 DNS 通过，DNS 出口响应在 17 个地址时变为未知。手动复检模拟中唯一未通过项为 DNS 出口。 |
| 2026-12-17 | `swift test --disable-sandbox --filter testRepeatedLockedExitDoesNotDiscardManualAudit` | FAIL | 工作区外副本复现。重复采样后没有全检时间，结果过期，DNS 由预期通过变成未知。 |
| 2026-12-17 | `swift test --disable-sandbox --filter 'testDNSPage\|testRepeatedLockedExit\|testLockedDNSFailure'` | PASS | 初版修复后 7 项通过，覆盖 DNS、代理路径、重复采样、界面与解锁重试。 |
| 2026-12-17 | 临时 GateAuditRunner 只读复检、临时目录 MoriModel 状态副本 | PASS | 21 个 DNS 地址，复检 16/16 通过。另一轮全检保留历史锁定与新 IP 待确认，手动复检后仅副本解锁。未强制 UDP 探测。 |
| 2026-12-17 | `swift test --disable-sandbox --filter 'IPIntelligenceAndLeakTests\|ProbeHTTPTests\|ProtectionGateTests\|EnvironmentGatePresentationTests'` | FAIL | 核心 34 项通过。部分窗口文字识别断言失败，包含「检查并解锁」被识别成「检查井解锁」。按用户要求停止，未跑完。 |
| 2026-12-17 | `ocr delegate preview`、`ocr delegate rule` 和独立静态审查 | PASS | 6 个生产文件、4 个测试文件和 3 个文档。修正全部地区查询失败、无效地区码和提前结束时地址计数后复审通过。按建议为服务商显示断言使用两个独立样例。复审阶段的改动未重新运行测试。 |
| 2026-12-17 | `swift build --disable-sandbox`、`bash scripts/build-app.sh` | PASS | 版本升级前编译及本地打包成功，签名和包内容检查通过。 |
| 2026-12-17 | `plutil -lint packaging/Info.plist`、`bash scripts/build-installer.sh x86_64`、`bash scripts/build-installer.sh arm64` | PASS | 1.0.5（构建号 6）两个架构各生成 DMG、PKG 和 SHA-256 清单。应用沿用 ad hoc 签名，安装包未签名，未经 Apple 公证。 |
| 2026-12-17 | `shasum -a 256 -c`、`hdiutil verify`、只读挂载、`pkgutil --expand-full`、`lipo -archs`、`codesign --verify --deep --strict`、`python3 scripts/verify-release.py` | PASS | 四份包内应用版本、架构、签名与静态检查通过，同一架构的应用内容一致。 |
| 2026-12-17 | `diff -qr dist/Mori.app /Applications/Mori.app`、`python3 scripts/verify-release.py /Applications/Mori.app` | PASS | 备份旧版后原子替换。安装内容与 arm64 产物一致，替换前后设置、开关、IP 基线和锁定原因一致。 |
| 2026-12-17 | 1.0.5 合并增量独立静态复审 | PASS | 审查 11 个生产文件、5 个测试文件、5 个文档与配置文件。未发现阻止交付的问题。 |

## 变更日志

- 2026-12-17 根据本机应用日志、只读探测与并发复现确定修复范围。
- 2026-12-17 按用户补充的官网截图和指示调整判据、查询顺序和结果展示，UDP 仅评估保留价值。
- 2026-12-17 完成实现、独立复审和本地打包。按用户要求保留未完成的界面及全量测试记录。
- 2026-12-17 根据追加要求升级至 1.0.5（构建号 6），打包两种架构，备份并替换本机安装版。

# 锁定时显示当前问题并定位到具体检查项

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261217-qwi |
> | 文档状态 | 已完成 |
> | 发布版本 | 1.0.5 |
> | 创建日期 | 2026-12-17 |
> | 最后更新 | 2026-12-17 |
> | 作者 | zerovoxxx |
> | 关联文档 | [就地解锁](261206-sec_ProxySwitchLockAndRecoveryUX_SPEC.md)、[阻断规则](261204-db6_UnifiedBlockingFrequencyPolicy_SPEC.md) |
> | 一句话目标 | 锁定后能从首屏看清哪一项影响解锁、如何处理，以及哪些检测正在等待网络。 |

## 目标与非目标

用户反馈锁定后反复检查仍看不出哪一项需要处理。按提示和定位缺陷处理。保留原锁定记录、启动拦截、手动解锁和全部检测条件。只改诊断说明和呈现，不修改系统网络、不更换客户端、不自动解锁、不迁移数据。

## 变更范围

- MoriCore 的 NetworkInspection 提供具体网卡与冲突设置。MoriModel 汇总显示状态、复检原因和事件说明。
- MoriView、EnvironmentGateView、MoriGatePulseMatrix、MoriMenuBarPopoverView 复用同一归因和计数。主窗口和 WindowLifecycle 的独立弹窗都定位到相关行。
- NetworkInspectionTests 与 MoriAppTests 的窗口、恢复用例覆盖新旧提示、跳转和安全边界。

## 实现说明

严重度高，用户无法定位解锁前置条件。本机 12 月 16 日的超时锁定一直保留。12 月 17 日新检测遇到两块活跃网卡 HTTPS 开关不同，22 项审计结束，16 个阻断项中 7 项通过、1 项原锁定、8 项未知。原首屏始终显示旧原因，完整检测把未知也计入阻断，复检又把没有可用路径概括成检查未完成。

按当前检查结果定位问题，已有锁定单独标记。无路径时，依赖网络且结果未知的项目使用灰色和等待说明。独立失败、超时和状态保存错误仍可见。冲突说明列出网卡、设置差异和操作位置，不输出代理地址或忽略列表内容。沿用项目的 IP 隐藏和手动恢复逻辑。

### 界面文案对照

| 位置 | 类型 | 原文 | 改后 | 改了什么 |
|---|---|---|---|---|
| 概览、菜单栏 | 锁定说明 | 连续 2 次出口检测失败 | 代理与隧道连接、当前网卡差异 | 将原始原因标为锁定时的记录 |
| 环境检测 | 状态 | 正在阻断 | 等待网络 | 只标记依赖网络的未知结果 |
| 解锁弹窗 | 报错 | 本次检查未完成或保护状态已变化，请重试。 | 具体检查项、原因和处理位置 | 查看详情直达相关行 |

保留「检查并解锁」、检查项名称、检测状态原值和历史事件文本，沿用已确认的手动恢复规则。没有需要用户另行决定的事项。

## 外部参照与设计取舍

沿用现有告警写作规范和项目已有的检查项跳转。将触发原因与当前诊断分开呈现，沿用原有详情和复检入口。显示分类仅供界面使用，避免影响授权和审计结果。没有新的持久化或架构决策。

## 验收标准

1. 旧超时锁定与现有代理冲突同时出现时，保护概览、环境检测和菜单栏优先显示具体网络问题。查看详情定位到「代理与隧道连接」，保留手动恢复入口。
2. 代理打开状态、端口或忽略列表冲突仍被拒绝，说明指出网卡与冲突项。相同配置仍可通过。
3. 原场景中环境检测不再显示「9 项阻断」。等待网络的项目在矩阵、列表和筛选中与失败区分，独立故障不被归入等待，真实阻断决策保持不变。
4. 点击「检查并解锁」后失败提示有具体原因，详情能展开对应行，原锁定保持。网络恢复后提示刷新，仍需复检成功才能解锁。保护未开启时先启用保护。
5. 全检前的「需关注」和提醒数排除尚未运行的手动检测。已采集的进程异常仍能定位。多项异常并存时，保留独立超时、已关闭的信誉服务和状态保存错误。复检更新已解决的本机问题。

## 验证计划

- 先用 `swift test --disable-sandbox --filter 'NetworkInspectionTests|EnvironmentGatePresentationTests|ProtectionGateTests'` 中的新用例复现，再验证修复。使用独立临时状态和模拟探针，真实窗口渲染、识别文字并点击复检和详情。
- 运行 `swift build --disable-sandbox`、`swift test --disable-sandbox`、`bash scripts/verify-protection.sh`、`bash scripts/build-app.sh` 和 `swift run mori-diagnostics --audit --json`。以当前配置复查阻断仍有效。
- `git diff --check` 和 SPEC 校验。需要独立 Review，因涉及跨模块诊断和多处呈现。

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-17 | `swift test --disable-sandbox --filter 'testScopedConflictNamesTheInterfaceAndSettingWithoutExposingValues\|testLockedProxyConflictExplainsWaitingChecksAndOpensCurrentIssue'` | FAIL | 修复前复现。网卡差异没有具体字段，旧的超时锁定盖住当前问题，界面显示 9 项阻断。 |
| 2026-12-17 | `swift test --disable-sandbox --filter 'testColdStartPopoverExcludesPendingChecksFromReminders\|testRecoveryBeforeFullAuditCanLocateFailedProcessCheck\|testColdStartConfirmedBlockersAndNonBlockingIssueAccounting'` | PASS | 先复现再修复。保留备用网卡 DNS 提醒，排除待手动检测项，未完成全检也能定位进程异常。 |
| 2026-12-17 | `swift test --disable-sandbox --filter testLockedProxyConflict` | PASS | 临时副本用 SG 目标、Wi-Fi 与以太网复现。实际窗口识别文字并点击复检和详情，7/16 通过、1 项待确认、7 项等待网络、1 项已锁定。「需关注」仅有代理与隧道连接，恢复后手动复检可解锁。 |
| 2026-12-17 | `swift build --disable-sandbox`、`bash scripts/verify-discovery.sh` | PASS | 编译成功，34 项应用发现回归通过。 |
| 2026-12-17 | `swift test --disable-sandbox` | PASS | 140 个 MoriCoreTests、109 个 MoriAppTests 通过，包括网卡、门禁、窗口交互、深浅色菜单和恢复流程。 |
| 2026-12-17 | `bash scripts/verify-resources.sh 1000` | PASS | 8 个阶段资源占用预热后稳定，包括出口重试、取消、轮询和模型生命周期。 |
| 2026-12-17 | `bash scripts/verify-protection.sh` | FAIL | 首次发布版验证 248/249 通过。gRPC 对照页的文字识别结果少了「的」，状态断言正常。保留原断言重跑。 |
| 2026-12-17 | `bash scripts/verify-protection.sh` 复跑 | FAIL | 140 个核心测试及 27 个主窗口测试通过，包括 gRPC 原断言。菜单栏测试进程停在 Vision 文字识别，采样显示线程池已满，终止该次测试进程。 |
| 2026-12-17 | `xcrun xctest -XCTest 'MoriAppTests.MenuBarPopoverPresentationTests,MoriAppTests.MoriModelLifecycleTests,MoriAppTests.ProtectionGateTests' .build/protection-tests/out/Products/Release/MoriAppTests.xctest` | PASS | 使用复跑生成的相同发布版测试包分组验证，82/82 通过。与前 167 个合并后逐一比对名称，249 项与调试版完全一致，无跳过。 |
| 2026-12-17 | `swift run mori-diagnostics --audit --json` | PASS | 本机 10:18 只读复查，系统 HTTPS 代理已确认，阻断项 16/16 全部通过。站点延迟、UDP 手动测试和 CLI 无法检查的浏览器环境属于非阻断项。 |
| 2026-12-17 | `bash scripts/build-app.sh`、`codesign --verify --deep --strict dist/Mori.app` | PASS | arm64 本地构建通过发布包和签名校验，未替换已安装应用。 |
| 2026-12-17 | `ocr delegate preview`、`ocr delegate rule`、`git diff --check` | PASS | 独立审查覆盖本次 12 个文件，跳过 0。已修复并复核出口规则优先级、本机检测刷新、提醒计数和进程识别定位。 |
| 2026-12-17 | `bash scripts/build-installer.sh x86_64`、`bash scripts/build-installer.sh arm64` | PASS | 与 [DNS 出口复检与锁定恢复](261217-lej_DNSLockRecovery_SPEC.md) 合并打包 1.0.5（构建号 6）。合并后的静态审查及安装记录见该文档，按要求未在宿主机重跑测试。 |

## 变更日志

- 2026-12-17 根据本机只读审计、日志和截图确定当前归因、等待状态与详情定位范围。
- 2026-12-17 根据复现和独立审查补齐全检前的提醒与进程定位，保持网络准入策略不变。

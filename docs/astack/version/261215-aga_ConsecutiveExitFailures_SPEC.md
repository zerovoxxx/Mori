# 连续两次出口检测失败立即急停

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261215-aga |
> | 文档状态 | 已完成 |
> | 发布版本 | 1.0.2 |
> | 创建日期 | 2026-12-15 |
> | 最后更新 | 2026-12-15 |
> | 作者 | zerovoxxx |
> | 关联文档 | [统一阻断机制](261204-db6_UnifiedBlockingFrequencyPolicy_SPEC.md) · [代理切换与手动解锁](261206-sec_ProxySwitchLockAndRecoveryUX_SPEC.md) |
> | 一句话目标 | 启用保护后连续两轮无法确认出口，在第二轮返回时立即停止受保护的 Claude 进程并锁定。 |

## 目标与非目标

本地代理仍接收连接、上游节点持续超时时，Mori 过去只暂缓启动。此次新增运行期急停条件，覆盖 Claude Desktop 和 Claude Code。用户确认按连续失败次数执行，无 30 秒等待条件。沿用已启用的保护范围和锁定恢复机制，不改系统代理、进程身份核验、持久化格式或对外接口。

## 变更范围

- `Sources/MoriApp/MoriModel.swift` 负责出口采样、即时复测、事件记录、锁定和保护测试中的网络超时演练。
- `Sources/MoriApp/MoriDialog.swift` 更新启用保护提示。`Tests/MoriAppTests/ProtectionGateTests.swift` 和 `EnvironmentGatePresentationTests.swift` 验证执行结果与实际窗口。
- 术语表、两份 README、`docs/testing.md` 及 `assets/readme/` 中对应的架构与保护流程图同步说明这项例外。
- `scripts/verify-resources.sh` 补齐独立编译 MoriModel 所需的弹窗和主题文件，保留原压力测试及断言。
- `packaging/Info.plist` 设置版本 1.0.2、构建号 3。`packaging/Install.txt` 的中英文说明同步连续失败的急停规则。

## 实现说明

按当前保护配置和网络路径在内存中计数。只在共享的运行期出口采样完成且通过本机路径复核后处理一次。Claude、Cloudflare 和备用站均未取得可用出口才算一轮失败。任一路取得有效出口即可中断连续失败，已确诊的地区、IP、代理等异常仍优先立即急停。手动检查和启动检查复用同一采样，额外的审计、缓存重算和并发等待者不重复计数。

首次失败记录进度并暂缓受管启动，守卫跳过常规巡检间隔，复测时并行查询主站与备用站。主站确诊违规即复核路径并急停，无需等备用站。其余情况一并检查备用站。第二轮仍无法确认出口时直接调用 `trip` 并复用 `scheduleStop` 和既有锁定保存机制。保护开启且未锁定时生效，空闲时也锁定，发现目标后执行停止。暂停、唤醒、配置或路径变更、锁定和解锁不沿用上次计数。没有可核验路径、取消或过期的采样不构成出口失败。

## 外部参照与设计取舍

沿用现有单次采样由多个调用方共享的机制和全量复检解锁规则。按照用户确认的两次连续失败阈值收紧此前对出口未知的处理，其他未知结果维持已有语义。保留健康时的 10 秒频率及各站超时上限，故障复测才增加并行度。实际耗时取决于请求与调度。无需新增依赖或迁移，回退代码时已保存的锁仍需人工复检。

## 验收标准

1. 复现本地代理正常、上游失联。首轮不停止、不锁定，事件能区分两次失败，启动被拦。第二轮返回即锁定并发出停止请求，无额外等待，恢复网络或重启均不会自动解锁。
2. 有效出口（含单站、备用站）打断连续失败，单轮多源失败、多个等待者或 UI 重算不能提前触发。观察模式、旧路径和超过 18 秒采样时限的失败不累积。主站恢复时仍核对复测中备用站已确认的受限地区、目标地区和指定 IP 违规，且保留 Claude 主出口和基线。
3. 在保护概览点击启用保护，确认框可见连续两次失败的后果。在保护测试点击网络超时，能区分短暂超时和连续两次失败，且演练不影响实际进程或保护状态。

## 验证计划

- `swift test --disable-sandbox --filter ProtectionGateTests` 先复现后验证锁定、停止、复测和恢复。`swift test --disable-sandbox --filter EnvironmentGatePresentationTests` 验证窗口文字及操作。
- `swift build --disable-sandbox`、`swift test --disable-sandbox`、`bash scripts/verify-protection.sh`、`bash scripts/build-app.sh` 验证调试版、发布转换和本地应用。用隔离替身验证急停，不终止用户进程。
- 若系统文字识别在长时间运行的窗口测试进程中停滞，保留已完成测试套件的结果，使用同一构建在新进程中重跑受影响的完整套件。逐项比对 `swift test list --disable-sandbox --skip-build`，确保没有漏测。
- `bash scripts/verify-resources.sh 1000` 检查探针、取消重试和模型生命周期的资源使用情况。
- `git diff --check`、`python3 .claude/skills/ak-spec/scripts/spec_workflow.py list --root . --all` 和 SPEC lint 校验变更。需要独立 ak-code-review，重点检查误停、漏停及并发采样，因修改涉及进程急停和交互提示。

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-15 | `swift test --disable-sandbox --filter 'ProtectionGateTests.testSecondExitFailure\|ProtectionGateTests.testExitFailure\|ProtectionGateTests.testAllSimulation'` | FAIL → PASS | 旧逻辑第二次失败仍未锁定，后台未即时复测。实现后 5 项通过。 |
| 2026-12-15 | `swift build --disable-sandbox` 及 `swift test --disable-sandbox --filter 'ProtectionGateTests\|EnvironmentGatePresentationTests.testAC08\|EnvironmentGatePresentationTests.testOverviewActions'` | PASS | 48 项保护测试及 2 项实际窗口测试，含启用确认框新文案、网络超时演练。 |
| 2026-12-15 | `swift test --disable-sandbox` 首轮，随后 `swift test --disable-sandbox --filter MenuBarPopoverPresentationTests.testAC04AndAC05` | FAIL → 单项 PASS | 224/225 通过。菜单栏多场景测试出现模拟进程状态过期，原断言单独重跑通过。 |
| 2026-12-15 | `bash scripts/verify-resources.sh 1000` | FAIL → PASS | 原脚本未编译 MoriDialog 和 MoriTheme。补齐后 8 组资源压力测试均通过。 |
| 2026-12-15 | `bash scripts/verify-protection.sh` | PASS | 隔离发布转换后核心 138 项、应用 87 项全部通过，包括菜单栏多场景测试。 |
| 2026-12-15 | `bash scripts/build-app.sh`、`python3 scripts/verify-release.py dist/Mori.app` | PASS | 本地 arm64 应用通过身份、签名和包内容检查。构建工具报告重映射路径下的预编译模块警告。 |
| 2026-12-15 | `swift run mori-diagnostics --audit --json` | PASS | 22 项只读诊断退出码 0，18 通过、3 告警、1 未知，阻断项均放行。 |
| 2026-12-15 | `python3 scripts/resource-stress-proxy.py` 的 stall 端口和临时 Swift 驱动 | PASS | 真实 curl 出口探针经回环代理，模拟停止函数与进程，临时状态目录。首轮 13.035 秒，复测 8.025 秒，启用后 21.060 秒发出停止请求并验证锁已保存。这是单次观测值。 |
| 2026-12-15 | `swift test --disable-sandbox` 首轮修改后复跑 | PASS | 225/225，先前过期的菜单栏用例保持原断言。 |
| 2026-12-15 | `ocr delegate preview --format json --background-file docs/astack/version/261215-aga_ConsecutiveExitFailures_SPEC.md`、`ocr delegate rule --format json` 和 `git --no-pager diff --no-ext-diff --no-textconv --no-color HEAD` | 需修正 | 独立评审 13/13，含人工补审。发现复测丢失备用站违规、过期失败计数、验收手册过时、启用弹窗断言只覆盖前缀。 |
| 2026-12-15 | `swift test --disable-sandbox --filter 'ProtectionGateTests.testExitRetry\|EnvironmentGatePresentationTests.testOverviewActions'` | FAIL | 两个回归测试复现评审问题。启用确认框完整关键文案通过。 |
| 2026-12-15 | `swift build --disable-sandbox`、`swift test --disable-sandbox --filter 'ProtectionGateTests.testExitRetry\|ProtectionGateTests.testSecondExitFailure\|ProtectionGateTests.testExitFailure\|ProtectionGateTests.testRuntimePartial'` | PASS | 修复后 7/7，含受限备用出口、采样到期后的迟到回调。 |
| 2026-12-15 | `bash scripts/verify-resources.sh 1000` 和 `swift test --disable-sandbox --filter MenuBarPopoverPresentationTests.testHostWindowShrinksAtFixedTopAndRefreshIconStaysInsideItsButton` | PASS | 压力复测通过。并行运行的两套全量测试在同一系统 Vision 文字识别调用停滞，结束本次启动的两个旧版测试进程，原用例单独通过，全量改为串行验证窗口。 |
| 2026-12-15 | `swift test --disable-sandbox --filter ProtectionGateTests.testExitRetryStopsOnConfirmedPrimaryViolation` | FAIL → PASS | 复核确认主站违规时等待备用站可能延误急停。挂起备用站，修正前超时，修正后在释放备用站之前收到停止请求，构建和 6 项相关测试通过。 |
| 2026-12-15 | `bash scripts/build-app.sh`、`python3 scripts/verify-release.py dist/Mori.app`、回环代理复测 | PASS | 最终源码重新打包并通过检查。首轮 13.035 秒，复测 8.027 秒，启用后 21.062 秒请求停止模拟进程，锁已保存。 |
| 2026-12-15 | `ocr delegate preview`、`ocr delegate rule`、`git --no-pager diff HEAD`，独立复核 | PASS | 两轮复核均覆盖 14/14 文件，OCR 选中 3 项，人工补审 11 项。前述问题均已修正，无未决发现。 |
| 2026-12-15 | `bash scripts/verify-discovery.sh` | PASS | 34 项安装和进程识别回归通过，未启动或终止真实 Claude。 |
| 2026-12-15 | `swift test --disable-sandbox`、`swift test --disable-sandbox --filter 'MenuBarPopoverPresentationTests\|MoriModelLifecycleTests\|ProtectionGateTests'` | 分组 PASS | 调试版运行完 138 项核心测试和 24 项环境门禁窗口测试后，菜单栏测试在系统文字识别调用中停滞。中止本次测试进程，新进程完整执行后三组 66 项并通过。按测试名去重，与 Swift 列出的 228 项完全一致。 |
| 2026-12-15 | `bash scripts/verify-protection.sh`、`swift test --disable-sandbox -c release --scratch-path "$PWD/.build/protection-tests" --skip-build --filter 'MenuBarPopoverPresentationTests\|MoriModelLifecycleTests\|ProtectionGateTests'` | 分组 PASS | 发布转换检查通过。整套运行也在相同的菜单栏文字识别步骤停滞，已完成的核心和环境门禁窗口两组均通过。使用脚本产出的同一发布版测试包分组重跑后三组，66/66 通过。 |
| 2026-12-15 | `swift test list --disable-sandbox --skip-build`，对照两套 XCTest 日志 | PASS | 逐项比对清单中的测试名称。调试版和发布版各 228/228 通过，无遗漏。 |
| 2026-12-15 | `bash scripts/verify-resources.sh 1000`、`python3 scripts/verify-release.py dist/Mori.app` | PASS | 最终源码 8 组资源压力复测通过，应用包和签名复核通过。 |
| 2026-12-15 | `git diff --check`、`bash -n scripts/verify-resources.sh`、`bash .claude/skills/ak-spec/scripts/spec-lint.sh docs/astack/version/261215-aga_ConsecutiveExitFailures_SPEC.md`、`python3 .claude/skills/ak-spec/scripts/spec_workflow.py list --root . --all` | PASS | 差异、脚本语法、文档格式和状态检查通过。 |
| 2026-12-15 | `swift build --disable-sandbox`、`swift test --disable-sandbox --filter 'ProtectionGateTests.testSecondExitFailure\|ProtectionGateTests.testExitFailure\|ProtectionGateTests.testExitRetryChecksRestrictedFallback\|ProtectionGateTests.testExitRetryStopsOnConfirmedPrimaryViolation'` | PASS | 提交前在相同基线复核，构建和 6 项急停回归均返回 0。 |
| 2026-12-15 | `swift run --disable-sandbox mori-diagnostics --audit --json`、`python3 scripts/verify-release.py /Applications/Mori.app`、`diff -qr dist/Mori.app /Applications/Mori.app` | PASS | 诊断和应用校验均返回 0。新版启用弹窗显示连续 2 次失败立即急停。恢复保护后界面显示运行中，16 项阻断检查均通过，原有设置未变。 |

## 1.0.2 发布验证

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-15 | `plutil -lint packaging/Info.plist`、`swift build --disable-sandbox`、`swift test --disable-sandbox --filter 'MoriCoreTests\|MenuBarPopoverPresentationTests\|MoriModelLifecycleTests\|ProtectionGateTests'`、`swift test --disable-sandbox --filter EnvironmentGatePresentationTests` | PASS | 构建和两组测试均返回 0。对照 `swift test list --disable-sandbox --skip-build`，228/228 通过。Swift 源码、测试和构建脚本与前次发布转换验证一致。 |
| 2026-12-15 | `bash scripts/build-installer.sh x86_64`、`bash scripts/build-installer.sh arm64` | PASS | 两种架构构建均返回 0，输出 DMG、PKG 与 SHA-256 清单。使用本地 ad hoc 签名，PKG 未签名，未经 Apple 公证。 |
| 2026-12-15 | `shasum -a 256 -c`、`hdiutil verify`、`hdiutil attach -readonly -nobrowse`、`pkgutil --expand-full`、`lipo -archs`、`python3 scripts/verify-release.py`、`diff -qr` | PASS | 改用系统临时目录只读挂载后，四个安装包均通过校验，版本、架构和签名正确。逐架构比对，DMG 与 PKG 中的应用一致，DMG 含更新后的双语说明。 |
| 2026-12-15 | `swift run --disable-sandbox --skip-build mori-diagnostics --audit --json`、`python3 scripts/verify-release.py /Applications/Mori.app`、`diff -qr /Applications/Mori.app dist/Mori.app` | PASS | 诊断和比对均返回 0。Apple Silicon 本机界面显示 1.0.2，原有配置保持一致，恢复保护后 16/16 阻断项通过。Intel 版完成包内容及签名校验。 |

## 变更日志

- 2026-12-15 明确出口检测失败的急停规则与验收边界。
- 2026-12-15 按用户最新指示将阈值调整为连续两轮超时，第二轮失败立即急停。
- 2026-12-15 补齐压力检查的编译输入，以便验证模型和重试资源释放。
- 2026-12-15 记录窗口验证、压力测试和回环代理实测。
- 2026-12-15 发布转换验证通过，进入独立评审。
- 2026-12-15 独立评审后补充复测时备用站违规、超期结果和完整确认框文案的验证，更新验收手册。
- 2026-12-15 采样复核后丢弃逾期的失败结果，使用统一固定规则核对备用站返回的有效出口。
- 2026-12-15 主站已确认违规时跳过等待备用站，补充停止时序回归，独立复核通过。
- 2026-12-15 完成两种构建的全量用例核对、资源压力复测与本地构建验证。
- 2026-12-15 在本机替换应用，核对运行版本并恢复升级前的保护状态。
- 2026-12-15 升级至 1.0.2（构建 3），更新安装说明，完成双架构打包及本机升级验证。

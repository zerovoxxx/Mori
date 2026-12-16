# gRPC 节点独立出口检测

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261216-dr3 |
> | 文档状态 | 已完成 |
> | 发布版本 | 1.0.3 |
> | 创建日期 | 2026-12-16 |
> | 最后更新 | 2026-12-16 |
> | 作者 | zerovoxxx |
> | 关联文档 | [统一阻断机制](261204-db6_UnifiedBlockingFrequencyPolicy_SPEC.md) · [连续两次出口检测失败立即急停](261215-aga_ConsecutiveExitFailures_SPEC.md) |
> | 一句话目标 | 用户可选择通过本机独立代理端口观察 gRPC 节点，保护始终以 Claude 的实际网络路径为准。 |

## 目标与非目标

提供默认关闭的 gRPC 节点开关，复用现有双站检测。用户的代理客户端负责节点、TLS、gRPC 和连接复用，Mori 只使用本机 HTTP CONNECT 入口。假设用户已有单独的监听端口。Mori 无法根据端口或相同的出口 IP 验证上游协议、复用率或路径等价性。不承诺保护开启时减少新建连接，不安装内核、不读写代理配置、节点凭据或服务器。

## 变更范围

- 在 MoriApp 的「检测规则」提供开关、回环端口校验、检测状态及「对照出口」，在概览说明当前检测范围。
- 复用 MoriCore 的 ProxyEndpoint、NetworkTransport 和 EgressConsistencyInspector。只改 Mori 自己的偏好及观察模式调度。保留原系统路径发现、CLI 注入、急停、审计和恢复流程。
- 补充 ProtectionGateTests、EnvironmentGatePresentationTests 及中英文使用说明。

## 实现说明

1. 关闭时沿用现有行为。MoriSettings 增加可选的端口字符串，缺省关闭，随原设置保存，不纳入保护策略指纹。开启时只允许 127.0.0.1 和 1 至 65535 的十进制端口。独立端口和本地系统代理冲突时沿用实际路径，并提示换端口。
2. 观察模式的定时双站请求每 10 秒经专用端口发出。保护开启后所有自动检查仍经过实际代理或隧道。显式环境审计、启动和解锁始终实测原路径。实际路径的首次失败立即复测，两次连续失败即急停。
3. 手动对照以两条路径分别访问 1.1.1.1 和 claude.ai。四份新鲜有效的 IP 和地区全部一致才显示一致。任何一方超时、分流或过期均不可宣告一致。结果只显示摘要及采样时间，最早样本满 25 秒后过期。新一轮独立观测会清除旧对照。守卫在对照过程中或其后发现失败、分流或 IP 变化，取消在途对照并清除旧结果。
4. 独立结果不参与门禁，不更新实际出口、IP 基线、历史、审计缓存、连续失败计数或启动许可。独立检查不阻塞真实路径，切换设置、网络、保护状态和唤醒时丢弃过期结果。失败时不回退直连。

## 外部参照与设计取舍

[Mihomo 监听器](https://wiki.metacubex.one/en/config/inbound/listeners/)可指定独立入站和上游代理，[传输配置](https://wiki.metacubex.one/en/config/proxies/transport/#grpc-opts)由客户端处理。Mori 对接通用端口，避免依赖某个客户端的控制接口，也无需引入第三方库。不同入口可以共享公网 IP，仍可能单独失效。

| 决策 | 方案与推荐 | 结论 | 确认方式 |
|---|---|---|---|
| 保护目标 | 可以降低双站频率或完整保留原定时检查。 | 保护检测不降频、不改变本机使用中的节点 | 用户确认 |
| 开关范围 | 最小方案仅按需对照，推荐允许在观察模式使用独立端口。 | 仅观察模式的定时检测使用独立端口，保护启用后自动检测全部使用实际路径，提供双站出口对照。 | 用户确认 |

关闭开关后恢复原有检测，无需迁移。用户明确要求保护空闲时仍使用实际路径，避免漏掉故障。

## 验收标准

1. 旧配置或新装的「检测规则」开关默认关闭。打开可见固定本机地址和端口输入框。空值、符号、地址及越界端口均不能启用。有效配置可保留，关闭后恢复原有检测。
2. 观察模式选用独立端口后，概览和设置可辨认独立检测状态。双站定时采样不写入实际出口历史或基线。启用保护后立即复查真实路径，即使独立请求尚未结束也不能延迟急停。
3. 点击「对照出口」可区分一致、不一致和无法确认。缺失实际路径时不得直连，旧路径的异步返回不显示为当前结果。
4. 独立端口正常、实际路径连续两次失败时，仍按原逻辑锁定并停止受保护进程。独立端口异常不会造成误停、错误授权或解锁。关闭功能不改变原规则。

## 验证计划

- `swift test --disable-sandbox --filter GRPC` 先验证新增场景，再执行 `swift build --disable-sandbox`。
- `swift test --disable-sandbox` 和 `bash scripts/verify-protection.sh` 覆盖调试及发布转换。按上一版窗口测试经验，将 EnvironmentGatePresentationTests 与其他套件分进程执行，对照 `swift test list --disable-sandbox --skip-build` 确保覆盖每一项。
- `bash scripts/verify-resources.sh 1000` 检查资源，`bash scripts/build-app.sh` 构建本地应用。使用隔离替身，不替换已安装应用。
- `git diff --check`、SPEC lint 和 `python3 .claude/skills/ak-spec/scripts/spec_workflow.py list --root . --all` 校验变更。涉及界面、配置及守卫调度，需独立 ak-code-review 检查结果隔离与并发。

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-16 | `swift test --disable-sandbox --filter GRPC` | FAIL → PASS | 先复现设置字段和检测入口缺失。实现后 7 项通过，覆盖旧配置、真实本机 CONNECT、分流、过期结果、观察调度、连续失败和窗口操作。 |
| 2026-12-16 | `swift test --disable-sandbox --filter 'testGRPCObservationSwitch\|testAC07_Settings'` | FAIL → PASS | Vision 单次将「誉」读成「普」、「并」读成「井」。在同一窗口补充多分辨率复核，保留原文字要求，两项均通过。 |
| 2026-12-16 | `swift build --disable-sandbox` 及 `swift test --disable-sandbox --skip-build` 分组运行 | 编译 PASS，测试 FAIL | 评审前调试版和发布转换版各 223/235 通过。139 项核心、56 项保护及 4 项生命周期测试均通过。12 项窗口测试在文字识别或依赖识别的点击处失败。 |
| 2026-12-16 | `python3 scripts/check-release-transform.py`、`python3 scripts/prepare-release.py`、`swift test --disable-sandbox -c release` | 转换 PASS | 沿用 verify-protection.sh 的转换、暂存路径和测试流程，分进程运行。单独 swift build --build-tests 预编译时模块不兼容，按脚本使用 swift test 后编译成功。 |
| 2026-12-16 | `bash scripts/verify-resources.sh 1000`、`bash scripts/build-app.sh`、`python3 scripts/verify-release.py dist/Mori.app` | PASS | 8 组资源检查、本地 arm64 打包、签名及包内容检查通过。编译器提示重映射路径下的部分模块文件缺失，未影响包校验。 |
| 2026-12-16 | 临时 `swiftc`、`python3` 回环测试，使用 MoriCore 和本机 Mihomo 内核 | PASS | 隔离两端及临时证书，6 轮间隔 10 秒，两个站点共 12 次 CONNECT，记录两条 gRPC + TLS 上游 TCP 连接。模拟端在接到目标 TLS 握手时关闭，没有执行公网出口认证或生产节点压力测试。 |
| 2026-12-16 | `/usr/bin/curl --cacert`、`python3` 及 AKClash 自带的 `verge-mihomo` 对照实验 | PASS | 使用同一对本机 HTTPS 模拟站点、临时证书、单独监听端口和随机测试凭据。每组 6 轮，每轮同时访问两站，间隔 10 秒。VLESS + TCP + TLS 和 VLESS + gRPC + TLS 两组各收到 12 份有效响应。回环中继统计到两组分别新建了 12 和 2 条上游 TCP 连接。结果不代表真实节点，未修改系统证书、客户端或服务器配置。 |
| 2026-12-16 | `git archive HEAD Package.swift Sources Tests packaging` 后在临时目录 `swift test --disable-sandbox --filter` 复跑旧窗口测试 | FAIL（基线复现） | 05353d7 未改动源码上，12 项失败全部复现。旧版另有一项设置页文字误识别，已通过同窗多分辨率复核解决。 |
| 2026-12-16 | `ocr delegate preview --format json --background-file docs/astack/version/261216-dr3_GrpcProbePort_SPEC.md`、`ocr delegate rule --format json`、`git --no-pager diff HEAD` | 复核 PASS | ak-code-review 独立评审 9/9 文件，工具选中 3 个生产文件，另人工补审 3 个测试文件和 3 份文档。发现旧对照超期、过期实际 IP 回显、在途对照晚于真实故障三个展示问题。两轮复核确认均已关闭。 |
| 2026-12-16 | `swift test --disable-sandbox --filter testGRPCComparisonRequiresFour`、`swift test --disable-sandbox --filter testGRPCComparisonInFlight`、`xcrun xctest -XCTest` | FAIL → PASS | 复现新故障未清除已有对照和旧请求覆盖新故障，修复后通过。回归中原急停恢复测试曾超时，使用最终构建将并发覆盖和急停恢复一起独立运行 15 轮，30 次均通过。 |
| 2026-12-16 | 最终 `swift build --disable-sandbox`、`swift test --disable-sandbox --filter 'MoriCoreTests\|ProtectionGateTests\|MoriModelLifecycleTests'` 和发布转换后加 `-c release` | PASS | 两版各 201/201 通过，包括 139 项核心、58 项保护及 4 项生命周期。设置新开关、输入端口、保存、双站对照和概览均通过真实窗口测试。两版新增 9 项均通过。 |
| 2026-12-16 | 最终 `bash scripts/verify-resources.sh 1000`、`bash scripts/build-app.sh`、`python3 scripts/verify-release.py dist/Mori.app`、`codesign --verify --deep --strict dist/Mori.app` | PASS | 8 组测试预热后资源占用平稳，本地 arm64 包验证通过。保留现有版本号和安装状态。 |
| 2026-12-16 | `swift test list --disable-sandbox --skip-build`、两版 `swift test --disable-sandbox --skip-build --filter`、`xcrun xctest -XCTest` | FAIL（已确认基线） | 复核后两版各 237 项均有结果，各 225 项通过。调试版菜单栏窗口测试在 Vision 文字识别处停滞，采样确认后仅结束该测试进程，用同一构建分组复跑。11 项主窗口与 1 项菜单栏测试未通过，逐项比对均在 05353d7 重现。没有新增失败。 |
| 2026-12-16 | `git diff --check`、`bash .claude/skills/ak-spec/scripts/spec-lint.sh docs/astack/version/261216-dr3_GrpcProbePort_SPEC.md`、ak-spec 与 ak-harness-init 的 `spec_workflow.py list --root . --all` | PASS | 差异、文档状态及需求索引校验。 |
| 2026-12-16 | `plutil -lint packaging/Info.plist`、`swift build --disable-sandbox`、`swift test --disable-sandbox --filter 'GRPC\|testSecondExitFailureStopsImmediatelyAndRequiresManualRecovery'` | 窗口首跑 FAIL → 复跑 PASS | 1.0.3（构建号 4）编译与 9 项非窗口测试通过。开关交互测试首轮失败，同一构建以 `--skip-build --filter testGRPCObservationSwitchValidationSaveAndCompare` 单独复跑通过，随后 10 项聚焦测试整组复跑也通过。版本增量独立复核通过，累计覆盖 10/10 文件。 |
| 2026-12-16 | `bash scripts/build-installer.sh x86_64`、`bash scripts/build-installer.sh arm64`、`shasum -a 256 -c`、`hdiutil verify`、`diskutil image attach --readOnly`、`pkgutil --expand-full` | PASS | 两个架构分别生成 DMG、PKG 和校验清单。解包核验四份应用的架构、版本、签名、二进制哈希及 `scripts/verify-release.py`。本地 ad hoc 签名，安装器未签名，未经 Apple 公证。 |
| 2026-12-16 | `diff -qr dist/Mori.app /Applications/Mori.app` 和 `python3 scripts/verify-release.py /Applications/Mori.app` | PASS | 升级后应用与 arm64 构建一致。实际窗口确认版本、保护开关和独立观察默认值，原配置、基线及锁定状态保留。 |

## 变更日志

- 2026-12-16 新增独立检测和真实路径保护边界。
- 2026-12-16 完成设置、观察模式调度和对照界面，记录隔离测试与原版本回归对比。
- 2026-12-16 根据用户确认明确开关范围，按独立评审修正显示时效和并发失效处理。
- 2026-12-16 核对最终构建的全部测试项和上游连接计数，完成本地交付，未变更正式代理配置。
- 2026-12-16 根据发布请求升级至 1.0.3（构建号 4），完成双架构安装包和本机升级验证。

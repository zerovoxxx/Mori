# 「出口与规则」地区选择与保存交互

> **文档信息**
>
> | 字段 | 值 |
> |---|---|
> | 文档类型 | SPEC |
> | 需求 ID | 261204-k8o |
> | 文档状态 | 已完成 |
> | 发布版本 | 未定 |
> | 创建日期 | 2026-12-05 |
> | 最后更新 | 2026-12-05 |
> | 作者 | zerovoxxx |
> | 关联文档 | [主应用 UI 改版](261203-4n1_MainAppUIRedesign_SPEC.md)、[界面文案与交互](261203-7hu_CopyStrategyAndUXPolish_SPEC.md)、[统一阻断策略](261204-db6_UnifiedBlockingFrequencyPolicy_SPEC.md) |
> | 一句话目标 | 在「出口与规则」快速选择目标地区，在固定页头保存并复检，切换侧栏后继续编辑原来的草稿。 |

## 目标与非目标

本需求是现有设置页的交互增强。用户确认平铺 `SG`、`US`、`JP`，其余地区通过可搜索的下拉框选择。「保存并重新检测」固定在页头右侧，有草稿时在按钮左侧提示「有未保存项」。

草稿的保留范围是同一主窗口中的侧栏切换。地区选择和表单校验沿用现有设置与保护策略，保存沿用现有持久化和复检入口。

## 变更范围

| 位置 | 职责 |
|---|---|
| [MoriRegionPicker.swift](../../../Sources/MoriApp/MoriRegionPicker.swift) | 快捷按钮、地区列表、搜索与选择显示 |
| [MoriView.swift](../../../Sources/MoriApp/MoriView.swift) | 固定页头、未保存提示、草稿状态、字段旁的校验提示 |
| [MoriModel.swift](../../../Sources/MoriApp/MoriModel.swift) | 向调用者返回现有保存流程的完成结果 |
| [AuditSecretStore.swift](../../../Sources/MoriCore/AuditSecretStore.swift) | 在设置写入失败时恢复配套密钥的旧文件内容 |
| [Policy.swift](../../../Sources/MoriCore/Policy.swift) | 给现有校验结果补充对应字段，供设置页定位文案 |
| [EnvironmentGatePresentationTests.swift](../../../Tests/MoriAppTests/EnvironmentGatePresentationTests.swift) | 验证设置页的渲染、搜索、侧栏往返、滚动和保存行为 |

## 实现说明

- 快捷按钮按 `SG`、`US`、`JP` 排列。下拉框按代码排列其余正式分配的 ISO 3166-1 alpha-2 地区，取 [IANA tzdb 的 ISO 代码表](https://data.iana.org/time-zones/tzdb/iso3166.tab)中的代码，并通过 `RestrictedRegions` 排除受限地区。使用 Foundation 的简体中文地区名，搜索接受中文名称与大小写不敏感的代码。快捷地区选中时，下拉入口显示「其他地区」。选中其他地区后，入口显示名称和代码。列表外的既有目标值直接显示原编码，由现有校验判定能否保存。
- 主窗口持有草稿。将设置页可编辑的表单值与当前已保存的检测策略合并，比较合并结果与最新保存值来判断改动，保存时复用同一合并逻辑。切换「环境检测」或在菜单栏即时调整的检测动作以最新保存值为准。「菜单栏显示」沿用即时生效的行为。
- 自定义 HTTPS 服务的非空待保存密钥也会触发提示。使用「更新密钥」或顶部保存成功后清除已处理的输入。校验失败时显示对应字段或分组的提示，禁用页头按钮。组合保存时先在内存保留原密钥文件的内容，设置写入失败后恢复该内容，并保留草稿与提示。恢复失败时同时报告设置写入和密钥恢复错误。持久化成功后提示立即消失，复检随后由现有入口执行。

## 验收标准

1. 打开「出口与规则」，目标地区行依次出现 `SG`、`US`、`JP` 和「其他地区」。点击「其他地区」，分别搜索「荷兰」和 `nl` 都会找到同一项。选择后下拉框显示「荷兰（NL）」。搜索受限代码 `CN` 时显示无匹配结果。
2. 已保存的可用列表外代码进入设置页时原样显示。改选其他地区后，仍可在下拉框选回该代码。
3. 初次打开时，按钮旁无提示。选中另一地区后出现「有未保存项」，选回已保存的地区后消失。切换至其他侧栏页再返回，草稿仍为用户所选。期间即时保存的检测策略仍处于新值，后续保存设置沿用该策略。
4. 设置页滚动前后，「保存并重新检测」处于同一页头位置。点击持久化成功后，设置采用新的草稿值，提示消失并重新检测。模拟写入失败时，显示错误并保留提示与草稿。若同时更换服务地址与密钥，设置写入失败后原服务仍可读取原密钥，重试成功后启用新地址与新密钥。
5. 编辑表单得到无效值时，对应字段或分组旁出现错误，点击顶部保存无法应用这次编辑。纠正后可以继续保存。自定义 HTTPS 服务的密钥输入也有未保存提示，超长密钥在字段旁报错。

## 验证计划

- `swift test --disable-sandbox --filter EnvironmentGatePresentationTests` 验证真实 SwiftUI 设置页的布局和交互，包括搜索结果、草稿往返、保存成功与失败、字段校验，以及现有设置页展示。
- `swift build --disable-sandbox` 和 `swift test --disable-sandbox` 验证应用、共享校验和其他调用者。
- `bash scripts/build-app.sh` 验证 macOS 应用打包与发布内容检查。`swift run mori-diagnostics --audit --json` 核对本机只读审计的命令入口与 JSON 输出。
- `git diff --check`、`spec-lint.sh` 与 `spec_workflow.py list --root . --all` 核对文本和工作流元数据。
- 开发验证后由独立子 Agent 按 `ak-code-review` 审查本需求的变更。

## 验证记录

| 日期 | 命令 | 结果 | 备注 |
|---|---|---|---|
| 2026-12-05 | `swift test --disable-sandbox --filter EnvironmentGatePresentationTests` | PASS | 13 项通过，覆盖地区搜索、旧代码、侧栏草稿、固定页头和保存重试。初轮旧代码回选的点击定位命中搜索框，修正为点击结果行后通过 |
| 2026-12-05 | `swift test --disable-sandbox --filter EnvironmentGatePresentationTests.testSettingsCustomKeyDraftValidationAndSaveRetry` | FAIL（修复前） | 复现设置写入失败后原密钥丢失，且新密钥提前写入 |
| 2026-12-05 | `swift test --disable-sandbox --filter EnvironmentGatePresentationTests.testSettings` | PASS | 4 项窗口操作测试通过，覆盖原密钥恢复、重试和小写代码搜索 |
| 2026-12-05 | `swift build --disable-sandbox` | PASS | 调试构建通过 |
| 2026-12-05 | `swift test --disable-sandbox` | PASS | 133 项核心测试和 56 项应用测试通过，含最终设置页的 14 项呈现层测试 |
| 2026-12-05 | `bash scripts/build-app.sh` | PASS | arm64 Mori.app 签名与发布内容检查通过 |
| 2026-12-05 | `swift run mori-diagnostics --audit --json` | PASS | JSON 包含 22 项检查，退出码为 0，本机审计总体状态为 warn |
| 2026-12-05 | `ocr delegate preview --format json`、`ocr delegate rule --format json` | PASS | 独立子 Agent 审查 7/7 个文件，范围内跳过 0 个。修复设置写入失败后的原密钥恢复、首次设置密钥的回滚权限错误和土耳其语环境下的代码搜索后，子 Agent 复核通过 |
| 2026-12-05 | 独立 Swift 验证程序（`swiftc -parse-as-library -I .build/out/Products/Debug`） | PASS | 复核旧密钥恢复、首次设置密钥失败的清理及重试。确认回滚时 `EACCES` 会上报，`ENOENT` 表示密钥文件已不存在。使用 `-AppleLocale tr_TR` 验证 `in` 能匹配 `IN` |
| 2026-12-05 | `git diff --check`、`spec-lint.sh`、`spec_workflow.py list --root . --all` | PASS | 变更文本和 SPEC 元数据通过检查 |
| 2026-12-05 | `swift build --disable-sandbox`、`swift test --disable-sandbox` | PASS | 与 `origin/main` 对齐后的交付检查。构建和全量 189 项测试退出码均为 0。 |

## 变更日志

- 2026-12-05 起草 SPEC，记录用户确认的地区选择、顶部保存和侧栏草稿交互。
- 2026-12-05 实现地区选择、页头保存、侧栏草稿保留及相应表单校验，新增真实窗口交互测试。
- 2026-12-05 根据独立审查修复密钥配套保存的失败回滚、回滚错误反馈及地区代码大小写匹配。

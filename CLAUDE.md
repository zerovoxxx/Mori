# Mori

> 项目导航入口。需求、设计与验收以 `docs/astack/version/*_SPEC.md` 为准。

<!-- 维护原则：只写读代码读不出来、写错会出事的内容；每条规则可检查，能用 lint / 测试 / hook 强制的不要只靠这里；同一件事只写一处，其他章节按名称引用；架构地图、项目红线始终保留章节，没有内容时留空；其余没有内容的章节整节省略，不留空标题。各章写法见 ak-harness-init 的 references/claude-md-guide.md。 -->

## 项目画像

一个面向 macOS、不绑定代理客户端的 Claude 代理守护桌面应用，包含统一 2×2 环境门禁（L1 实时守卫 + L2 22 项启动与恢复审计）、持续检测、进程急停、异常锁定和手动恢复。

## 命令速查

<!-- 从 package script、Makefile、CI 推断，只写仓库里实际可运行的命令；缺少入口时完成可行检查并报告缺口，相同内容和基线的有效验证可复用。 -->

| 质量门 | 命令 | 何时跑 |
|---|---|---|
| 静态检查 / 类型检查 | `swift build --disable-sandbox`（仓库未配置独立 lint） | 每次改动后 |
| 聚焦测试 | `swift test --disable-sandbox --filter <TestCase>`（按 `MoriCoreTests` / `MoriAppTests` 筛选） | 改动后先跑；缺陷修复先复现再修 |
| 完整测试 | `swift test --disable-sandbox`；按影响面补跑 `bash scripts/verify-discovery.sh`、`bash scripts/verify-protection.sh`、`bash scripts/verify-resources.sh 1000` | 跨模块契约、共享代码、高风险变更，或发布前 |
| 构建 / 最终验证 | `bash scripts/build-app.sh`（含 `python3 scripts/verify-release.py dist/Mori.app`）；只读审计 `swift run mori-diagnostics --audit --json` | 交付 / 打包前 |
| 文档 / skill | `git diff --check`；`python3 .claude/skills/ak-harness-init/scripts/spec_workflow.py list --root . --all` | 仅改文档 / skill 时 |

## 架构地图

### 技术栈与工程边界

<!-- 语言 / 框架 / 运行时版本、模块划分、依赖方向，只写已定设计或可证实的实现事实 -->

### 业务子领域与边界

<!-- 子领域职责、归属目录、对外接口，关键模型关系几行加链接 -->

## 项目红线

<!-- 绝对不能逾越的约束与不变量，一条一件事，每条以标签开头；项目特有的暂停点也写在这里：
- [禁止] 例：Worker 不得直连元数据库
- [须授权] 例：删除生产数据、发布版本、破坏性迁移
-->

## 项目约定（特殊约定）

- 错误处理：失败要么就地处理，要么带着原始错误向上传递；不吞错误（空 catch、忽略返回的 error、静默回退）。
- 依赖：不引入新的第三方依赖或测试框架，除非需求要求；确需引入时在汇报中说明理由，并同步锁文件。

<!-- 按需补充本项目自己的通用约定，并增加小节：
### 工程联动与契约：改 A 必须同步 B，例：改 API 响应 → 同步 SDK 并跑契约测试
### 领域实现：业务流程的实现模式与项目选型
### 数据库约束：只写本项目特殊的约束；命名、类型、索引、迁移等公共规范由 ak-db-design 承担，不在此重复
-->

<!-- ## 领域专用词汇
只收有歧义、或与代码命名不一致的词，一词一行。
-->

<!-- ## 知识导航
设计文档、ADR、DDL、runbook 的链接，各配一句何时读。
-->

<!-- astack:workflow:start -->
## AI 协作规范

<!-- 本节由 Harness 维护，升级时整体替换；项目内容请写在上面的章节里。 -->

### 开发原则

- **执行边界**：授权以用户请求为准并持续有效，只读检索、本地草稿、可恢复的修改和常规本地检查直接推进，实现细节按代码证据自行决定；缺失的业务事实可一次性询问，同时继续不依赖它的工作。只在「项目红线」中标 `[须授权]` 的动作（如有），或其他不可逆、难以恢复且尚未获得授权的动作前暂停：不执行该动作，其余工作照常，备好 diff / dry-run 与回退方案并请求授权，未获答复不等于授权；提交、推送、发布只在用户请求的范围内执行。
- **验证与读取**：不删除、弱化或跳过测试 / 断言来让检查变绿，原断言本身错误时才修改并在汇报中说明；从目标文件和相关测试读起，按引用链扩展，不通读全仓。
- 工作类型以用户明确指令为准；未说明时按项目现状推断并说明依据，推断不出时询问，不猜测。专项 skill 按任务需要自动选用，用户指定或排除优先；独立专项任务直接处理。目标和改法都清楚的小改动，以及不用排查就能确认的小问题，直接实施；其余产品变更先走 ak-spec：判定新项目、新功能、缺陷或重构，产出对应方案，再由 ak-dev 实施。技术栈、架构边界、持久数据、对外契约等难以回退的决策，定稿前由用户确认，用户说“你定”即授权。入口内容仅在新项目架构设计阶段自动回写；其余须用户明确决策并要求写入。
- SPEC：`docs/astack/version/<ID>_<PascalSlug>_SPEC.md`；PLAN：`docs/astack/plan/<ID>_<PascalSlug>_PLAN.md`，共用 ID / Slug。新 ID 用 ak-spec skill 的 `python3 scripts/spec_workflow.py id` 生成；用 `python3 scripts/spec_workflow.py list --root <项目根目录>` 按需定位（`--active` 只列未完成，`--all` 含归档），不遍历历史正文。

### 编程哲学

#### 🚀 编码哲学 (Karpathy-Inspired Coding Guidelines)

> "Tradeoff: These guidelines bias toward caution over speed. For trivial tasks, use judgment."

##### Think Before Coding
- **State your assumptions explicitly.** If uncertain, ask.
- **Don't assume. Don't hide confusion. Surface tradeoffs.**
- If multiple interpretations exist, present them - don't pick silently.
- If a simpler approach exists, say so. Push back when warranted.
- **If something is unclear, stop. Name what's confusing. Ask.**

##### Simplicity First
- **Minimum code that solves the problem. Nothing speculative.**
- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.
- **If you write 200 lines and it could be 50, rewrite it.**

##### Surgical Edits
- **Touch only what you must. Clean up only your own mess.**
- Avoid "while I'm here" refactoring of unrelated code.
- Keep diffs small and focused.
- If a change requires touching 10 files, explain why before doing it.
- Don't reformat code unless it's the primary task.

##### Goal-Driven Execution
- **Define success criteria. Loop until verified.**
- "Add validation" → "Write tests for invalid inputs, then make them pass"
- "Fix the bug" → "Write a test that reproduces it, then make them pass"
- "Refactor X" → "Ensure tests pass before and after"
- **Validation is the only path to finality.**
<!-- astack:workflow:end -->

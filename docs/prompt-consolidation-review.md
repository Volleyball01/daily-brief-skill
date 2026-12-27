# Prompt consolidation review

本文件解释此次重构与验收，不是生产任务必读文件，也不定义运行规则。
基线为 `318d764`；规则迁移保持已验证行为，外部资料只用于校准表达和加载方式。

## Authority 与实际读取

> 2026-10 更新（Issue #52 PR 1）：下表已按当前消费边界修正；Collector / Writer 的实际
> normal-path 读取链与变更理由见 [pr1-change-map](../issues/2026-10-06-daily-brief-quality-regression/pr1-change-map.md)。

任务入口只负责角色执行顺序、输入输出、权限和退出条件。
`prompt/README.md` 仅提供 task → canonical entry → 一句话职责；SKILL 保持路由与核心不变量。
共享规则按消费者分成整份可读的稳定契约：

| 文件 | 唯一主要职责 | 消费者 |
|---|---|---|
| daily-run-contract.md | 日期、产物保护、运行摘要 | 内容 rescue；Collector/Writer 仅手动或失败时 |
| daily-research-policy.md | 什么算已核验：来源、新闻核验、时效 | Collector；repair/rescue |
| daily-content-policy.md | 内容批准、Gate、发送、失败报告 | 内容 rescue；Writer 仅失败路径 |
| daily-artifact-schema.md | evidence 字段与形状 | Collector、内容 rescue |
| daily-status-schema.md | 运行状态字段 | 脚本、内容 rescue、维护 |
| evidence-repair.md | 一轮有界 evidence 修复 | Writer 仅 `evidence.status=ANOMALY` |
| brief-style-policy.md | 晨报写作与编辑标准、Mandatory Polish Pass | Writer、写作 rescue |
| writer-worker-contract.md | optional pipeline 的调用及等待 | 仅 pipeline 模式 |

四阶段维护总览不再携带完整阶段执行流程或 evidence/status schema。
Recovery 的确定性恢复算法由现有脚本执行，维护解释留在总览；机械任务入口只调用脚本。
knowledge 字段仍以 `scripts/lib/knowledge-schema.ps1` 为执行 authority，既有 docs 解释字段；
Weekly/Monthly 不再复制完整字段表。config 数值仍只来自 canonical config。
局部 action cue 和明确标为示例的调用保留在任务入口，用于低成本模型执行；它们不另立政策。

链接或 anchor 本身不视为上下文优化。生产入口明确要求整份读取其必读契约；
导航链接不自动递归展开，只有明确任务依赖才读取。已加载文件复用。
Supervisor 在已发送退出和已批准补发分支不加载内容规则；Full Run 到对应阶段再加载。

## 模型能力分工

| 入口 | 设计目标 | 刻意保留 / 删除 |
|---|---|---|
| Collector | 低成本 / Flash / 小模型 | 保留三语首轮→粗排→条件补搜→顺序核验→排序→替换/扩容的顺序、原子写盘示例、四文件失败交接；来源与时效细则移至 research 单一 authority |
| Writer/Sender | 低成本 / Flash / 小模型 | 保留编号流程、evidence 健康判断、有界局修、完整 PatchJsonFile 示例、批准与传输失败的明确区别；正常路径不加载研究或 pipeline 文档 |
| Weekly | 低成本 / Flash / 小模型 | 合并为唯一入口；保留单行 pwsh 调用、OutFile/stale 生命周期、至少两篇日报、Markdown-first、三类 append 调用、一次格式修正与不可重试冲突；删重复 schema 与旧入口 |
| Monthly | 低成本 / Flash / 小模型 | 保留范围、截止、归档回写、追加/重试和通知步骤；删月度字段表/例子的第二份副本，读取已有月度 schema 文档 |
| Recovery | 低成本执行器 | 保留唯一脚本调用、禁内容工作、disabled/error 分支；删任务入口中的机械算法复述 |
| Archive / Reminder | 低成本执行器 | 保持既有显式步骤与边界；本次不新增脚本化行为 |
| Supervisor | 强 reasoning / agentic 模型 | 保留目标、完整 rescue 权限、已发送 no-op、批准补发、产物保护、全部 Gate 和一次 corrective pass；删共享 Gate 细则及通用状态示例的重复副本，由模型选择可靠的修复范围 |
| Full Run | 强 reasoning / agentic 模型 | 薄编排：清楚目标、阶段依赖、权限、成功/停止标准、一次回采和 hard invariants；删预读整个 SKILL/维护总览的要求，不强迫额外推理过程 |

能力分工是 prompt 的设计假设，不硬编码平台模型，也不改变执行配置。
未机械增加“逐步展示思考”、固定推理链或某厂商专用消息格式。
小模型需要的显式边界与工具示例没有为了缩短文件而删除。

## 外部资料如何用于本仓库

本次只采用官方材料中与实际任务相符的原则，未改变 API、模型参数、生产 schema 或预算。

| 官方资料 | 采用的设计判断 |
|---|---|
| [OpenAI prompt engineering](https://developers.openai.com/api/docs/guides/prompt-engineering) 与 [reasoning best practices](https://developers.openai.com/api/docs/guides/reasoning-best-practices) | 普通执行模型需要直接具体的指令；reasoning 模型适合明确目标、约束和成功标准；通过回归核验调整 |
| [Anthropic context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents) 与 [Agent Skills](https://www.anthropic.com/engineering/equipping-agents-for-the-real-world-with-agent-skills) | 高信号上下文、适当抽象层次；progressive disclosure 必须落实到实际加载文件，不能只改引用形式 |
| [Claude prompting practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices) | 对顺序敏感任务保留明确步骤；例子用于稳定高风险调用，不堆砌同义规则 |
| [Gemini prompting strategies](https://ai.google.dev/gemini-api/docs/prompting-strategies) | 清楚 context、输入输出与一致的示例；不强制输出内部 reasoning |
| [DeepSeek reasoning model](https://api-docs.deepseek.com/guides/reasoning_model) 与 [R1 usage recommendations](https://github.com/deepseek-ai/DeepSeek-R1/blob/main/README.md) | 模型专属建议需限定适用范围；未把 R1 的数学、system message、temperature 建议强加给本仓库的跨平台 Agent |
| [智谱智能体指南](https://docs.bigmodel.cn/cn/guide/platform/intelligent-agent) | 明确角色、工具触发与权限限制，按职责整理工作流 |
| [Kimi prompt practices](https://platform.kimi.ai/docs/guide/prompt-best-practice) | 显式指令、分隔输入、参考材料、失败处理与任务分解 |
| [千问 Prompt 模板](https://help.aliyun.com/zh/model-studio/prompt-custom-template) | 复用指令/上下文/输入输出结构，按任务选择组织方式，不统一套模板 |

以上原则用于表达与分层；事实核验、三语首轮、正常质量目标、门禁、发送与恢复边界仍由仓库既有 contract 决定。
官方资料已足够支持这些设计判断，本次没有另引未经验证的社区模板。

## 兼容消费者核对

扫描包括全部仓库引用（含脚本、Settings handoff、tests、当前 docs 和历史快照），
以及本机可读取的 Codex/WorkBuddy automation、Hana 平台任务与非本 skill 的安装指令。
检查结果没有发现独立依赖旧 Daily 入口或 checklist runtime 字段的实际外部 contract。
平台的 Weekly 任务使用 `weekly-runtime.md`；历史/停用任务中的旧名称是“若入口要求继续读取”的条件说明，
不是独立旧路径入口。新 Weekly 不再要求读取第二个 prompt。
这不是对所有未知远程部署的保证；升级自定义任务时应检查其是否自行保存了旧路径。

因此删除四份旧 prompt，不保留 stub；旧内容由 Git history 保留。
`reviewer.checklist_path` 只见 resolver 导出及内部引用，没有生产脚本消费；同步删除该导出及必需文件检查。
P0/P1 checklist 内容迁入 content policy；`reviewer_status=SKIPPED` 等状态兼容值继续保留。
只迁移 current consumers；历史快照、run-reports 与旧验收正文不改写。

## 审查后的 contract 边界修正

run contract 只保留各内容阶段共同的日期、产物/状态保护、按实际职责输出摘要及 out-of-scope。
validator 调用、统一发送、故障邮件例外与当前日期唯一最终成稿约束迁到 content policy；
Collector 不加载该文件，不需要靠自身禁令覆盖共享 contract 中的其他阶段命令。
artifact schema 仍按整份读取，明确 Collector 仅消费证据/collector-status 与本阶段状态字段；
其余状态语义不授予该角色执行权限。本轮未再拆 schema，读取量没有按章节折算。
辅助 prompt 检查新增跨阶段命令边界断言，原 25 项测试重新运行。

## 整份必读链验收

以下是从入口显式读取要求展开的整份 Read 静态预演，不是生产 Agent token 遥测。
基线的“读取适用章节”按不支持可靠章节读取的工具计算整份 policy。
保守地不把基线仅作为说明的 four-stage/schema 链接额外计入 Collector/Writer；
Full Run 的维护总览和 SKILL 是其明确预读要求，计入基线。
每个会话中同一文件只计一次；UTF-8 字节数，CRLF 统一 LF，1 KiB=1024 bytes。
config、runtime JSON、网页和日报数据不计入，因为它们随任务变化且不是本次静态指令重构目标。

缩写：C=Collector，W=Writer，S=Supervisor，F=Full Run；
P=content policy，R=research policy，U=run contract，A=artifact schema，
B=style policy+daily template，K=weather/reading+events schema+notification contract。

| 典型任务 | 基线必读集合 → 本次集合 | 基线 bytes | 本次 bytes | 变化 |
|---|---|---:|---:|---:|
| Collector 正常采集 | C+旧P → C+U+R+A | 48,930 | 39,045 | -20.2% |
| Writer inline 正常写作 | W+旧P+B → W+P+U+A+B | 46,478 | 38,240 | -17.7% |
| Writer 有局部 source repair | W+旧P+B → 正常链+R | 46,478 | 49,958 | +7.5% |
| Supervisor 完整重建 | S+C+W+旧P+B → S+C+W+P+U+R+A+B | 76,783 | 75,064 | -2.2% |
| Full Run 正常全流程 | F+SKILL+维护总览+C+W+旧P+B → F+C+W+P+U+R+A+B | 105,131 | 70,649 | -32.8% |
| Weekly 含三类知识追加/通知 | 旧runtime+旧recap → 唯一runtime+K | 21,428 | 21,895 | +2.2% |
| Recovery 正常机械调用 | 旧入口 → 新入口 | 7,368 | 1,192 | -83.8% |

两项增加明确保留：Writer 局修现在显式读取 schema 和全部研究约束，避免小模型自行推断；
Weekly 读取真实字段文档和通知契约，避免另存 schema 副本。没有把这两项包装为上下文节省。
正常 Writer/Collector 与 Full Run 的整份读取负担下降，且减少了不相关的可选流程。
Supervisor 已发送/批准补发只加载其入口、config 和运行数据，不加载内容链；基线的章节读取时点不够明确，
不宣称该分支的虚假百分比。pipeline、诊断、首次 kind example、归档 INDEX 回写等分支按条件另加载，未冒充免费。
真实模型表现仍需发布后按相同任务做生产 smoke；自动测试不证明模型一定遵循自然语言。

## 行为回归与范围

自动验证涵盖 runtime 解析、config authority、日期/路径/混合 profile、knowledge schema/append/冲突、
status patch、发送门禁、Stage 2/3 权限、Recovery、迁移、Settings 与文档链接。
自然语言辅助断言随 authority 迁移到新文件，未以保留内部旧引用为理由保留 compatibility stub。
脚本执行逻辑仅移除 unused checklist metadata；knowledge/发送/恢复/归档算法未改变。
issue #49 不纳入，Archive/Reminder 不新增行为。原工作区四份 config 修改不复制、不暂存、不重写。
完整套件结果与 commit/head 见本 PR 的验证记录。

# full-run.md

> 用途：「一次完整运行」模式的每日入口（强 Agent / 强模型，一个任务完成当天全部流程）。按 config `schedule.collector`（config 时区）运行。
> 与四阶段流水线（`prompt/collector-runtime.md` → `prompt/writer-sender-runtime.md` → `prompt/gpt-supervisor-runtime.md` → `prompt/recovery-policy.md`）共用同一份 config、同一套质量规则、同一套证据 / 状态文件和发送门禁；本文件只规定「一个任务内怎么串起来」，不重复任何规则或数值。
> 两种模式的区别与选择见 `docs/deployment-modes.md`。

## 1. 你要完成什么

在一个会话里完成当天的早间简报：采集 → 写作 → 校验 → 润色与自检 → 发送，并留下与四阶段流水线完全相同的产物（`evidence/YYYY-MM-DD/`、状态 JSON、简报文件）。这样即使你中途停止，四阶段里的 Supervisor（`schedule.supervisor`）和兜底检查（`schedule.recovery`）仍能按原有契约接手。

## 2. 开始前

1. 本文件只编排：进入 A 时读取 Collector 及其明确必读文件，进入 B 时读取 Writer 及其明确必读文件。已读的共享契约不重复读取；不预读完整 SKILL、部署或维护总览。
2. 每个步骤开始时按该阶段 prompt 运行一次 `pwsh -NoProfile -File "<skill_root>/scripts/resolve-stage-context.ps1"`（`<skill_root>` = `SKILL.md` 所在目录；A 用 `-Stage collector`，B 用 `-Stage writer`；`-RunId`、读取 `ctx.json` 和临时文件都按该 prompt §2）：日期、路径与该阶段需要的设置都来自它，两次输出的 `date` 必须相同。退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`：立即停止并报告原文；不得猜测路径、不得回退历史路径、不得自建替代目录。
3. 用户偏好与运行参数只来自 config（stage context 按键名投影），不自行设定数值。
4. 如果当天状态已经是 `email_sent=true`：什么都不做，结束。

## 3. 执行顺序

| 步骤 | 按哪份规则做 | 产物 |
|------|--------------|------|
| A. 采集 | `prompt/collector-runtime.md` 的全部质量规则（天气、新闻、`deep_reading.enabled` 控制的 Deep Reading、搜索预算、throttle、证据写入策略） | `evidence/YYYY-MM-DD/` 下的证据文件，`collector_status` |
| B. 写作与发送 | `prompt/writer-sender-runtime.md` 的正常路径（从证据写作、`finalize-daily-brief.ps1` 机械检查、Mandatory Chinese Polish Pass、P0/P1 自检、`finalize-daily-brief.ps1 -Mode Approve` 持久化 `SENDABLE` 并经 `send-if-ready.ps1` 发送） | 简报文件、完整状态 JSON |

- 步骤 A 完成并落盘证据后再开始步骤 B；步骤 B 只使用证据里的内容，不凭记忆补写。
- 步骤 B 的 stage context 会对 A 写下的证据做确定性检查；`ANOMALY` 时按 `docs/evidence-repair.md` 有界修复一轮，然后重新走完整门禁。
- 状态写入只用 stage context 的 `paths.status_update` + `-PatchJsonFile`，或 finalize 脚本；`writer_status`、`collector_status` 等字段与四阶段一致。

## 4. 停止条件

- 正式简报发送成功（`email_sent=true`）→ 结束。
- `send-if-ready.ps1` 输出 `DELIVERY_DISABLED_BY_CONFIG`（exit 3，`send_if_ready.enabled=false`）→ 用户选择不自动发送，正常结束，不重试、不改状态。
- validator 修复一次后仍 FAIL，或自检发现 P0/P1 → 按 `docs/daily-content-policy.md` Failure Policy 生成故障报告，不发送，结束。
- 第二次 429 / 来源严重不足 → 按 throttle 规则停止新采集，用已核验材料完成；不足以成稿时不发送。
- 发送层失败（工具 / SMTP）→ 保持 `SENDABLE` / `delivery_allowed=true` / `email_sent=false` 并记录 `error`，结束，留给兜底检查补发。

## 5. 不做的事

- 不修改 config、定时任务、`runtime.local.json` 或其他日期的文件。
- 不启动阻塞式审稿子代理；不绕过 validator 或自检。
- 不自行推断 config 里没有的时间预算（只看 stage context 的 `time_budget.cutoffs`，见 `prompt/collector-runtime.md` §7）。
- 普通成功运行不需要输出总结；失败或手动运行时按 `docs/daily-run-contract.md` Run Summary 简短说明。

# full-run.md

> 用途：「一次完整运行」模式的每日入口（强 Agent / 强模型，一个任务完成当天全部流程）。按 config `schedule.collector`（config 时区）运行。
> 与四阶段流水线（`prompt/collector-runtime.md` → `prompt/writer-sender-runtime.md` → `prompt/gpt-supervisor-runtime.md` → `prompt/recovery-policy.md`）共用同一份 config、同一套质量规则、同一套证据 / 状态文件和发送门禁；本文件只规定「一个任务内怎么串起来」，不重复任何规则或数值。
> 两种模式的区别与选择见 `docs/deployment-modes.md`。

## 1. 你要完成什么

在一个会话里完成当天的早间简报：采集 → 写作 → 校验 → 润色与自检 → 发送，并留下与四阶段流水线完全相同的产物（`evidence/YYYY-MM-DD/`、状态 JSON、简报文件）。这样即使你中途停止，四阶段里的 Supervisor（`schedule.supervisor`）和兜底检查（`schedule.recovery`）仍能按原有契约接手。

## 2. 开始前

1. 读取 `SKILL.md`（路由与不变量）及 `docs/daily-content-policy.md`（时间、来源、门禁与失败政策）；状态字段见 `docs/four-stage-runtime-design.md`。
2. 解析本机路径（`<skill_root>` = `SKILL.md` 所在目录）：
   ```powershell
   pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage writer
   ```
   执行环境不可靠回传 stdout 时追加 `-OutFile "<唯一临时 JSON 路径>"` 再读取。退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`：立即停止并报告原文；不得猜测路径、不得回退历史路径、不得自建替代目录。
3. 读取 `config/daily-brief.config.json`。用户偏好与运行参数只来自 config（登记在 `scripts/settings/config-rules.json` 的 `preferences`），按键名使用，不自行设定数值。
4. 用 config 的 `timezone` 确定唯一本地日期；之后所有日期字段都用这一个日期。
5. 如果当天状态已经是 `email_sent=true`：什么都不做，结束。

## 3. 执行顺序

| 步骤 | 按哪份规则做 | 产物 |
|------|--------------|------|
| A. 采集 | `prompt/collector-runtime.md` 的全部质量规则（天气、新闻、`deep_reading.enabled` 控制的 Deep Reading、搜索预算、throttle、证据写入策略） | `evidence/YYYY-MM-DD/` 下的证据文件，`collector_status` |
| B. 写作与发送 | `prompt/writer-sender-runtime.md` 的正常路径（从证据写作、post-write check、validator、Mandatory Chinese Polish Pass、P0/P1 自检、持久化 `SENDABLE`、`send-if-ready.ps1`） | 简报文件、完整状态 JSON |

- 步骤 A 完成并落盘证据后再开始步骤 B；步骤 B 只使用证据里的内容，不凭记忆补写。
- 你同时持有采集与写作的上下文，因此步骤 B 中发现的局部缺陷可以直接回到步骤 A 的规则补采一次（有界：一轮），然后重新走完整门禁。
- 状态写入只用 `<runtime.status.update_script>` + `-PatchJsonFile`；`writer_status`、`collector_status` 等字段与四阶段一致。

## 4. 停止条件

- 正式简报发送成功（`email_sent=true`）→ 结束。
- `send-if-ready.ps1` 输出 `DELIVERY_DISABLED_BY_CONFIG`（exit 3，`send_if_ready.enabled=false`）→ 用户选择不自动发送，正常结束，不重试、不改状态。
- validator 修复一次后仍 FAIL，或自检发现 P0/P1 → 按 `docs/daily-content-policy.md` Failure Policy 生成故障报告，不发送，结束。
- 第二次 429 / 来源严重不足 → 按 throttle 规则停止新采集，用已核验材料完成；不足以成稿时不发送。
- 发送层失败（工具 / SMTP）→ 保持 `SENDABLE` / `delivery_allowed=true` / `email_sent=false` 并记录 `error`，结束，留给兜底检查补发。

## 5. 不做的事

- 不修改 config、定时任务、`runtime.local.json` 或其他日期的文件。
- 不启动阻塞式审稿子代理；不绕过 validator 或自检。
- 不自行推断 config 里没有的时间预算（见 `docs/daily-content-policy.md` No Invented Time Budgets）。
- 普通成功运行不需要输出总结；失败或手动运行时按 `docs/daily-content-policy.md` Run Summary 简短说明。

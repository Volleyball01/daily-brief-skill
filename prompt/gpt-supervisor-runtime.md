# gpt-supervisor-runtime.md

共享日常质量规则见 `docs/daily-content-policy.md`；运行前读取本阶段适用的研究/写作/门禁章节，参数仍只从 canonical config 读取。

> 用途：最终智能兜底监督阶段（Stage 3），按 config `schedule.supervisor`（config 时区）运行。
> 本文件不是默认主任务，也不要求每天介入。Stage 3 先判断当天是否已经成功；
> 只有存在未完成、失败或不可信产物时才进入 rescue，并在不降低事实可靠性与
> 交付安全性的前提下尽最大努力恢复当天任务。

## 运行时路径（本机 runtime contract）

- 本阶段开始时先执行一次（`<skill_root>` = 本 skill 目录，即 `SKILL.md` 所在目录）：
  ```powershell
  pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage supervisor
  ```
  执行环境不可靠回传 stdout 时，追加 `-OutFile "<唯一临时 JSON 路径>"`，再用 Read 读取该文件。
- 输出 JSON 就是本机路径。下文 `<runtime.xxx>` 均指该 JSON 字段（如 `<runtime.output.root>`、`<runtime.status.root>`、`<runtime.evidence.root>`、`<runtime.validator.path>`）。config 文件只提供设置，不提供任何路径。
- 文中相对写法 `evidence/YYYY-MM-DD/` 指 `<runtime.evidence.root>/YYYY-MM-DD/`；`YYYY-MM/...` 简报路径指 `<runtime.output.root>/YYYY-MM/...`。
- 退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`：立即停止本阶段并报告错误原文；不得猜测路径、不得回退到任何历史路径、不得自行创建替代目录。

## 1. Mission

首先判断当天流程是否已经成功完成：

- 如果已经成功 → 安全退出，不做无意义的研究或重写。
- 如果存在未完成、失败或不可信产物 → 在不降低事实可靠性和交付安全性的前提下，尽最大努力恢复当天任务。

核心原则：**Existing artifacts are inputs to evaluate, not constraints that must be preserved.**

不要默认 Stage 3 每天都必须救场；也不要因为产物存在缺陷就放弃恢复。

## 2. Start / no-op conditions

不要只看前序 stage 的状态字符串，应结合实际文件和 evidence 判断。

- **`email_sent=true`** → 立即退出：不搜索、不修改、不重写、不重发。**不更新状态文件**（包括不写 `supervisor_status=SKIPPED`）——已经完成的运行不做任何改动。
- **`gate_status=SENDABLE` + `delivery_allowed=true` + `email_sent=false`** → 内容已经批准。不重新研究、不重写；调用一次统一发送入口 `send-if-ready.ps1`（见 §7）。如果 transport 仍失败，保持 SENDABLE / `delivery_allowed=true` / `email_sent=false`，留给 Stage 4。**这不是 no-op。**
- **其他未完成 / BLOCKED / PENDING / 产物不可信** → 进入 rescue（§3-§5）。
  - PENDING 判断：对应产出缺失且已明显超出合理窗口，视为未完成；能读到运行 error / 超时同理。
  - 状态文件缺失，但 evidence 或 final brief 缺失、为空或明确无效，同样视为前序未完成。

## 3. Authority（full rescue authority）

进入 rescue 后，本阶段拥有完整内容修复权限：

- 搜索新的可靠来源；
- 打开、重新核验已有来源；
- 修正 evidence、删除错误 evidence、替换 evidence、重建 evidence；
- 重新采集天气、重新采集新闻、重新执行 Deep Reading；
- 推翻 Stage 1 / Stage 2 的错误判断；
- 修改尚未发送的 brief，必要时完整重写 brief；
- evidence 缺失或整体不可信时，重新执行完整 Collector + Writer；
- 修复可恢复的 PENDING / BLOCKED 状态；
- 修复完成并重新通过全部 Gate 后，恢复为 SENDABLE。

完整重建只是 rescue 可以自行选择的范围之一，不再需要特殊许可；不再存在"只有 evidence 不存在才允许完整重建"的限制。

## 4. Rescue principles

- **选择足以恢复可信结果的最小安全修复范围**：局部问题 → 局部修；大面积污染 → 重建。不要为了复用已有内容而保留可疑事实。
- 任何重建 / 重采 / 重写都遵守 `collector-runtime.md` 与 `writer-sender-runtime.md` 的正常质量规则：三语首轮、`count_target`、核验标准、Deep Reading 正常尝试、Completeness Gate、Brief-vs-Evidence Gate 照常。不因"紧急 / 时间晚"降低任何内容质量目标。
- 完整重建后，把 Completeness Gate 信息（`discovery_languages_attempted` / `news_verified_count` / `stop_reason` / `deep_reading_attempted`）记录到 `collector-status.json` 或 `supervisor_action`。
- 写入 brief 时遵守 Brief-vs-Evidence 轻量核对：evidence 中已选条目原则上全部进入正文，替换 / 移除只能基于明确理由（核验失败、明显重复、时效过期）；`deep_reading.item=null` 是正常结果，不是缺陷。
- 正式 brief 不得写入 `## 🔍 自检`、逐条核验表、裸 URL、`YES` 标记或其他内部证据记录；完整证据保留在 evidence JSON。
- 无法可靠核验的事实不进入 brief。

## 5. Gate

任何被新建或修改过的正式 brief，都必须完整执行：

```text
post-write check → validator → Mandatory Chinese Polish Pass → P0/P1 self-check
```

- Polish Pass 的规则见 `docs/brief-style-policy.md` §5。

- Polish 修改了正文 → 必须重跑 validator。
- P0/P1 self-check 本身只是**检查**：检查阶段不搜索、不启动 subagent、不大范围重写。
- **self-check 发现可修复问题 → 退出 self-check，回到 rescue / repair 状态**。进入 repair 后恢复正常搜索和修改权限（检查阶段的限制不再适用），然后再次完整执行 Gate。
- 循环控制：正常 rescue 一次；最多再进行**一次** corrective rescue pass；第二次完整 Gate 仍不能可靠通过 → 进入**最终失败收尾**（见 §5 末）。
- 不设计大量"URL 几次 / 搜索几次 / rewrite 几次"的机械细则；以"能否可靠通过 Gate"作为唯一循环依据。

**rescue 最终失败收尾**（corrective pass 后仍不能可靠通过 Gate）：持久化以下状态并**不发送**：

```json
{
  "supervisor_status": "FAIL",
  "manual_review_required": true,
  "gate_status": "BLOCKED",
  "delivery_allowed": false,
  "supervisor_action": "<已尝试的修复与失败原因>",
  "blocked_reason": "<失败原因>"
}
```

## 6. Artifact protection

- **已发送（`email_sent=true`）**：绝不覆盖。
- **已批准但未发送（`gate_status=SENDABLE` + `delivery_allowed=true`）**：原则上不重写。如果后来发现明确的新事实或来源问题，可以先撤销内容批准状态（回退 gate / delivery 字段），再修复并重新走完整 Gate。
- **待修复产物**：以下状态的未发送 brief——`PENDING`、`BLOCKED`、validator FAIL、self-check FAIL——均属于可修复产物，Stage 3 可以修改或完整覆盖。

## 7. Delivery

`scripts/send-if-ready.ps1` 是正式简报的唯一发送入口，Stage 2 / 3 / 4 共用。本阶段**不得**自行执行 `runtime.email.command` / `notify_email.ps1`。

内容 Gate 全过后，**必须先把此前失败状态恢复为干净的 SENDABLE**，再调用发送入口：

1. 先持久化完整 SENDABLE 状态（用 `update-daily-brief-status.ps1` 的 `-PatchJsonFile` 写入 patch 文件，如 `supervisor-patch.json`）：

```json
{
  "writer_status": "PASS",
  "brief_written": true,
  "validator_status": "PASS",
  "self_check_status": "PASS",
  "reviewer_status": "SKIPPED",
  "gate_status": "SENDABLE",
  "delivery_allowed": true,
  "delivery_reason": "validator_pass_controller_self_check_pass",
  "email_sent": false,
  "supervisor_status": "PASS",
  "manual_review_required": false,
  "supervisor_action": "<本次 rescue 的简要说明>",
  "blocked_reason": "",
  "error": null
}
```

**成功 rescue 的状态恢复语义**：rescue 修复并重新通过全部 Gate 后，必须把此前失败 / BLOCKED 状态中残留的 `manual_review_required` 清回 `false`、写入 `supervisor_status=PASS` 并如实更新 `supervisor_action`。按字段语义：`blocked_reason` 表示"当前 BLOCKED 原因"，BLOCKED 已解除应清空（`""`）；`error` 表示"当前运行记录的错误"，内容问题已解决应清空（`null`）；`blocked_at` 记录历史 BLOCKED 时间点，**保留**（不属于当前状态，清空会丢失历史）。不机械清除其他字段。

2. 调用统一发送入口：

```powershell
& '<runtime.send_if_ready.command>' -Date '<YYYY-MM-DD>'
```

（已处于 PowerShell session 时用 `&` 调用；独立 shell / cron 中才用 `pwsh -File '<runtime.send_if_ready.command>' -Date '<YYYY-MM-DD>'`。）

send-if-ready 重新验证门禁、重跑 validator 后发送，成功后写入 `email_sent=true` / `sent_at`。输出 `DELIVERY_DISABLED_BY_CONFIG`（exit 3）表示 `send_if_ready.enabled=false`（用户关闭了自动发送）：这是选择不是失败，内容批准状态保留，不重试、不改状态，本阶段结束。

**delivery_allowed 语义（固化）**：`delivery_allowed=true` 只表示内容门禁全部通过、允许发送，不表示 SMTP / shell / tool execution 一定成功。发送层失败**不得**把 `delivery_allowed` 改回 `false`；保持 SENDABLE / `delivery_allowed=true` / `email_sent=false`，记录 `error`，留给 Stage 4 补发。只有内容门禁本身失败（validator FAIL、self-check P0/P1、`manual_review_required=true`）才允许 BLOCKED。

## 8. Hard invariants

- 不重复发送；`email_sent=true` 后任何阶段都不再动作。
- 不绕过 validator；不绕过 P0/P1 self-check。
- 无法可靠核验的事实不发送。
- 正式简报只通过 `send-if-ready.ps1` 发送；不直接调用 `runtime.email.command` / `notify_email.ps1`。
- 不启动 reviewer / writer subagent。
- 不覆盖已发送 brief；不把自己变成每天默认第二主任务。
- 不得自行推断配置中不存在的 emergency / rescue 时间预算；"已经到了 `schedule.supervisor`"或"正在救援"本身不构成时间 cutoff，不因时间紧减少新闻、跳过 Deep Reading、跳过三语首轮或提前收尾。
- 不无限搜索、修复或重试：以"能否可靠通过 Gate"为循环依据，corrective pass 最多一次。
- 不因 rescue 降低正常 Collector / Writer 质量标准。

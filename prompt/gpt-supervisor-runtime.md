# gpt-supervisor-runtime.md

先读取 config 并按 §2 判定退出、补发或 rescue；已发送退出不加载内容契约、不修改任何文件。补发只调用发送脚本。实际进入内容 rescue 后，完整读取 `docs/daily-run-contract.md`、`docs/daily-content-policy.md`、`docs/daily-artifact-schema.md`、`docs/daily-status-schema.md`、`docs/brief-style-policy.md`；研究/重采时才加载 `docs/daily-research-policy.md` 与 Collector，写作时加载 Writer（P0/P1 自检清单在 Writer §4）。已加载文件不重复读取。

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

新建或修改 brief 后完整执行内容契约：Brief-vs-Evidence / post-write check → validator →
Mandatory Chinese Polish Pass → P0/P1 self-check。Polish 规则见 `docs/brief-style-policy.md` §5；
修改后重跑 validator。检查期间不搜索、不启动 subagent、不大范围重写。

机械部分统一用 Check（不写状态、不发送；当天首次会按快照写入天气附加行，之后不再变化；
含 post-write check、validator、Brief-vs-Evidence 与新闻 floor）：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/finalize-daily-brief.ps1" -Date '<YYYY-MM-DD>'
```

未输出 `FINALIZE_CHECK: PASS` 不得写 SENDABLE。brief 与 evidence 不一致时同步修正
evidence（替换 / 移除需明确理由）；新闻低于 floor 且无法用已核验条目补足，按下方 FAIL 处理。

发现可修复问题时退出 self-check 回到 rescue，恢复正常搜索与修改权限，再走完整 Gate。
正常 rescue 一次，最多一次 corrective rescue pass；仍不可靠则持久化
`supervisor_status=FAIL`、`manual_review_required=true`、`gate_status=BLOCKED`、
`delivery_allowed=false`，并写明 `supervisor_action` / `blocked_reason`，不发送。
不规定内部思考步骤，也不添加 URL、搜索或 rewrite 的新机械配额。

## 6. Artifact protection

- **已发送（`email_sent=true`）**：绝不覆盖。
- **已批准但未发送（`gate_status=SENDABLE` + `delivery_allowed=true`）**：原则上不重写。如果后来发现明确的新事实或来源问题，可以先撤销内容批准状态（回退 gate / delivery 字段），再修复并重新走完整 Gate。
- **待修复产物**：以下状态的未发送 brief——`PENDING`、`BLOCKED`、validator FAIL、self-check FAIL——均属于可修复产物，Stage 3 可以修改或完整覆盖。

## 7. Delivery

Gate 全过后，通过 `update-daily-brief-status.ps1 -PatchJsonFile` 先合并完整 SENDABLE 状态。
批准字段按 `docs/daily-content-policy.md`，完整字段含义按 `docs/daily-status-schema.md`。
本阶段另外设置 `supervisor_status=PASS`、`manual_review_required=false`、如实写
`supervisor_action`；已解除 BLOCKED 的 `blocked_reason` 清为 `""`，已解决的当前 `error`
清为 null。保留历史 `blocked_at`，不机械清除其他字段。patch 写成 UTF-8 no BOM 文件，
调用 `<runtime.status.update_script>`，不把大段 JSON 塞入命令行。

然后只调用一次：

```powershell
& '<runtime.send_if_ready.command>' -Date '<YYYY-MM-DD>'
```

独立 shell 用 `pwsh -File`；正式简报不得直接调用 `runtime.email.command` / `notify_email.ps1`。
`send_if_ready.enabled=false` 时，exit 3 / `DELIVERY_DISABLED_BY_CONFIG` 是用户选择：正常结束，不重试、不改批准状态。
transport 失败保持 SENDABLE / `delivery_allowed=true` / `email_sent=false`，记录 error，交 Recovery。
`delivery_allowed` 仅表示内容批准，不能由传输层撤销。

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

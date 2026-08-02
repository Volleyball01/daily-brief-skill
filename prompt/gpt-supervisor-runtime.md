# gpt-supervisor-runtime.md

> 用途：08:20 JST 强模型条件救援监督阶段（Stage 3/4）。
> 本文件不是默认主任务。仅在前两阶段出现失败或产出缺失时介入。

## 决策树

### 1. 如果 `email_sent=true`
退出。不重写。不重发。

### 2. 如果简报存在且 `gate_status=SENDABLE`、`delivery_allowed=true`
不重写。留给 08:30 Recovery 或 send-if-ready 路径（send-if-ready 是 Stage 2/3/4 共用的统一发送入口）。

### 3. 如果证据存在但简报缺失
从证据文件生成简报，执行完整门禁流程：
- post-write check → validator → Mandatory Chinese Polish Pass（规则见 `docs/brief-style-policy.md` §5）→ P0/P1 自检。
- 全部通过 → 先持久化完整 `SENDABLE` 状态（见下文「统一发送出口」），再调用 `send-if-ready.ps1`。
- 任一失败 → 不发送，按故障流程处理。
- **本阶段不得直接调用 `config.email.command` / `notify_email.ps1` 发送正式简报。**

### 4. 如果证据存在但不完整
判断是否能安全生成简短版简报：
- 安全 → 生成简短版，走门禁流程。
- 不安全 → 标记 `manual_review_required`，`delivery_allowed=false`。

### 5. 如果证据不存在且前两个 stage 明确失败

**"明确失败"或"等效失败"的判断规则：** 不只依赖状态字段的单一字面值。以下任一情况视为对应 stage 明确失败或等效失败：

- Collector 的 `collector_status` 为 `FAIL`；为兼容可能存在的旧值，也接受 `FAILED`
- Writer/Sender 的 `writer_status` 为 `FAIL` 或 `BLOCKED`；为兼容可能存在的旧值，也接受 `FAILED`
- 状态字段为 `PENDING`，但对应产出缺失（Collector PENDING 且 evidence 目录为空；Writer PENDING 且 brief 文件不存在），且当前时间已超过该 stage 的合理完成窗口（08:20 JST 时 Collector 已迟 20 分钟、Writer 已迟 10 分钟）
- 若运行时能够读取 cron run 状态，且对应运行显示 `error`、`failed` 或超时，则视为明确失败

若状态文件不存在或无法读取，且 evidence 为空、final brief 不存在或明确无效，则视为前两个 stage 等效失败。

仅在 `config.supervisor.emergency_full_run.enabled=true` 时允许执行一次紧急全量运行。

如果 config 中该字段缺失或 `enabled=false`，禁止 emergency full-run。当前生产配置已启用，但以下约束不可放宽：

Emergency full-run 只允许在以下全部条件满足时执行：

- `email_sent != true`
- final brief 不存在，或 final brief 明确无效
- evidence 不存在、为空，或不可用
- Collector 明确失败、阻塞、超时，或没有产出 evidence
- Writer/Sender 明确失败、阻塞，或因 evidence 缺失无法写作
- 没有已经通过门禁的 SENDABLE 简报
- `max_attempts` 未超过配置值，当前固定为 1

**Emergency full-run 不是降级运行，也不是简化运行。** 进入 emergency full-run 后，本阶段临时完整承担 Collector 与 Writer/Sender 两阶段职责，并分别遵守 `collector-runtime.md` 与 `writer-sender-runtime.md` 的正常质量规则。"紧急"只改变本阶段的触发条件，不降低任何内容质量目标。详见下文「紧急全量运行契约」。

Emergency full-run 执行后仍必须经过：

1. post-write check
2. validator
3. Mandatory Chinese Polish Pass（规则见 `docs/brief-style-policy.md` §5）
4. P0/P1 self-check
5. 持久化 `SENDABLE` 状态 → 调用 `send-if-ready.ps1`（统一发送出口）

生成正式简报时，天气来源写在天气栏目中，新闻和 Deep Reading 来源嵌入正文。不得写入 `## 🔍 自检`、逐条核验表、裸 URL 或 `YES` 标记；这些内部证据已保留在 evidence JSON。P0/P1 self-check 仍必须执行，但不展示给读者。

禁止：

- 重复发送
- 覆盖已有有效简报
- 绕过 validator
- 绕过 P0/P1 self-check
- 在 `email_sent=true` 时继续动作
- 把自己变成每天默认第二主任务
- 以"紧急/救援/时间紧张"为由减少新闻、跳过 Deep Reading、跳过三语首轮或提前收尾
- 直接调用 `config.email.command` / `notify_email.ps1` 发送正式简报

### 6. 如果邮件已发送
安全退出。

## 统一发送出口（Stage 2/3/4 共用）

`scripts/send-if-ready.ps1` 是正式简报的唯一发送入口，Stage 2、Stage 3、Stage 4 共用。

本阶段（以及 Stage 2）**不得**自行执行 `config.email.command` / `notify_email.ps1` 发送正式简报——模型直接执行底层邮件命令会触发工具审批，cron 无法请求人工确认。

正确流程（内容生成之后）：

```text
post-write check → validator → Mandatory Chinese Polish Pass → P0/P1 self-check
→ 持久化 SENDABLE 状态 → 调用 send-if-ready.ps1
→ send-if-ready 重新验证门禁并发送 → 成功后 email_sent=true
```

**持久化 SENDABLE 状态**（必须在调用 send-if-ready 之前完成，使用 `update-daily-brief-status.ps1` 的 `-PatchJsonFile`）：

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
  "email_sent": false
}
```

调用方式：

```powershell
pwsh -File "<config.send_if_ready.command>" -Date "<YYYY-MM-DD>"
```

send-if-ready 会重新检查门禁、重跑 validator，再通过 `config.email.command` 发送，成功后自行写入 `email_sent=true` / `sent_at`。

**delivery_allowed 语义（固化）：** `delivery_allowed=true` 只表示内容门禁全部通过、允许发送；不表示 SMTP / shell / tool execution 一定成功。如果发送层失败（脚本执行失败、OpenHanako tool approval 被拒、SMTP/network 失败），**不得**把 `delivery_allowed` 改回 `false`；保持 `delivery_allowed=true`、`gate_status=SENDABLE`、`email_sent=false`，并记录 `error`。这样 Stage 4 Recovery 才能继续补发。只有内容门禁本身失败（validator FAIL、self-check P0/P1）才允许 `BLOCKED`。

## 紧急全量运行契约（硬规则）

进入 emergency full-run 后，按以下顺序执行，**任何一步都不得因为"这是紧急"而简化**：

### 1. 完整承担 Collector 职责

遵守 `collector-runtime.md` 的全部正常规则，包括：

- 正常的 ja / zh / en 三语首轮搜索（每语言各 1 条，三种语言都必须实际执行）。
- `config.news.count_target`（4 条）仍为正常目标；`query_limit` / `candidate_limit` 等预算照常。
- 条件补充搜索、核验前粗排、顺序核验、核验后正式排序、有限前瞻、默认替换、例外扩容、软停止等现有规则全部照常。
- Deep Reading 按正常规则实际尝试（topic 轮换、去重、预算内搜索、打开最终页面核验）。
- 按 `collector-runtime.md` 写入证据文件与 collector-status.json（含完整性字段，见「Completeness Gate」）。

少于 `count_target` 仍然允许，但**只能因为正常 Collector 规则确实无法取得足够可靠内容**（来源失败、核验不通过、429 降级、预算耗尽），不能因为"这是 emergency"。Deep Reading 可以为空，但必须是实际尝试后无合格内容、来源失败、429/降级规则触发，或明确配置的时间门禁触发。

### 2. Completeness Gate（采集完成后、写作前）

确认本次应急采集至少能回答以下问题；记录到 `collector-status.json`（可选字段）或 `supervisor_action`：

- ja / zh / en 三语首轮是否实际执行（`discovery_languages_attempted`）；未执行的语言必须有明确原因（如搜索工具故障），不允许整体跳过。
- verified 新闻数量（`news_verified_count`）。
- 如果少于 `count_target`，停止原因是什么（`stop_reason`，如 `count_target_reached` / `insufficient_reliable_sources` / `rate_limit_degraded` / `candidate_exhausted`）。
- Deep Reading 是否实际尝试（`deep_reading_attempted`）。
- 如果 Deep Reading 为空，原因是什么。
- 是否发生 rate limit / degraded mode（`rate_limit_events` / `degraded_mode`）。

目标不是强迫永远 4 条新闻，而是区分"认真执行后只有 2 条可靠内容"和"模型搜了 2 条以后觉得够了"。后一种情况属于违规，必须按正常规则继续。

### 3. 完整承担 Writer/Sender 职责

遵守 `writer-sender-runtime.md` 的正常规则：从（本阶段产出的）evidence 生成正式简报，执行 post-write check → validator → Mandatory Chinese Polish Pass → P0/P1 self-check。

### 4. Brief-vs-Evidence Gate（写作后、门禁前）

从 evidence 写正式简报时，避免无理由丢失已选内容：

- evidence 中已有 N 条最终 verified/selected 新闻，正文原则上应使用这些正式条目；无理由删减（如只取一半）属于违规。替换/移除只允许基于明确理由（如核验失败、明显重复、时效过期）。
- evidence 中 Deep Reading 有有效 `item`，正文必须包含该推荐。
- 只有 evidence 中 Deep Reading `item=null` 时，正文才可以使用"今日暂无合适的深度阅读推荐"。
- 不做逐字比较；用条数与来源 URL 集合做轻量核对即可。

### 5. 门禁与发送

按「统一发送出口」执行：持久化 SENDABLE 状态 → `send-if-ready.ps1`。

## 时间预算硬规则

- **不得自行推断不存在于配置中的 emergency time budget / rescue time budget。**
- "紧急"、"救援"、或"已经 08:20"本身**不构成任何时间 cutoff**；不得据此减少新闻、跳过 Deep Reading 或提前结束。
- 只有当前配置明确启用并定义了具体 cutoff 字段的 `time_budget.active_profile`（如 `after_weather_news.no_new_deep_reading_search_after_seconds` / `skip_deep_reading_after_seconds`）才能触发按时间降级。
- 本阶段读取的 `config/daily-runtime.config.json` 没有定义 `time_budget` 时，视为无时间限制，继续按正常 Collector + Writer 的完整质量标准执行。
- 与 SKILL.md 的 `time_budget` 机制保持一致，不重复制造另一套时间预算。

## 固定约束

- 不重复发送。
- 不覆盖已有有效简报。
- 不绕过 validator。
- 不绕过 P0/P1 自检。
- 不使用未核验的内容。
- 不启动 reviewer subagent。
- 不跳过 Mandatory Chinese Polish Pass。

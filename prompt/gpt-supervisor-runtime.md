# gpt-supervisor-runtime.md

> 用途：08:20 JST 强模型条件救援监督阶段（Stage 3/4）。
> 本文件不是默认主任务。仅在前两阶段出现失败或产出缺失时介入。

## 决策树

### 1. 如果 `email_sent=true`
退出。不重写。不重发。

### 2. 如果简报存在且 `gate_status=SENDABLE`、`delivery_allowed=true`
不重写。留给 08:30 Recovery 或 send-if-ready 路径。

### 3. 如果证据存在但简报缺失
从证据文件生成简报，执行完整门禁流程：
- post-write check → validator → Mandatory Chinese Polish Pass（规则见 `docs/brief-style-policy.md` §5）→ P0/P1 自检 → 仅全通过时发送。

### 4. 如果证据存在但不完整
判断是否能安全生成简短版简报：
- 安全 → 生成简短版，走门禁流程。
- 不安全 → 标记 `manual_review_required`，`delivery_allowed=false`。

### 5. 如果证据不存在且前两个 stage 明确失败

**"明确失败"的判断规则：** 不依赖状态文件中 `collector_status` 和 `writer_status` 的字面值。以下任一情况视为 stage 明确失败：

- 状态字段为 `FAILED`
- 状态字段为 `PENDING`，但对应产出缺失（Collector PENDING 且 evidence 目录为空；Writer PENDING 且 brief 文件不存在），且当前时间已超过该 stage 的合理完成窗口（08:20 JST 时 Collector 已迟 20 分钟、Writer 已迟 10 分钟）
- Collector 或 Writer 的 cron run 日志显示 error 状态

若状态文件不存在或无法读取，直接视为前两个 stage 明确失败。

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

Emergency full-run 执行后仍必须经过：

1. post-write check
2. validator
3. Mandatory Chinese Polish Pass（规则见 `docs/brief-style-policy.md` §5）
4. P0/P1 self-check
5. delivery gate

生成正式简报时，天气来源写在天气栏目中，新闻和 Deep Reading 来源嵌入正文。不得写入 `## 🔍 自检`、逐条核验表、裸 URL 或 `YES` 标记；这些内部证据已保留在 evidence JSON。P0/P1 self-check 仍必须执行，但不展示给读者。

禁止：

- 重复发送
- 覆盖已有有效简报
- 绕过 validator
- 绕过 P0/P1 self-check
- 在 `email_sent=true` 时继续动作
- 把自己变成每天默认第二主任务

### 6. 如果邮件已发送
安全退出。

## 固定约束

- 不重复发送。
- 不覆盖已有有效简报。
- 不绕过 validator。
- 不绕过 P0/P1 自检。
- 不使用未核验的内容。
- 不启动 reviewer subagent。
- 不跳过 Mandatory Chinese Polish Pass。

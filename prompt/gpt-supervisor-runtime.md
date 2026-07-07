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
- post-write check → validator → P0/P1 自检 → 仅全通过时发送。

### 4. 如果证据存在但不完整
判断是否能安全生成简短版简报：
- 安全 → 生成简短版，走门禁流程。
- 不安全 → 标记 `manual_review_required`，`delivery_allowed=false`。

### 5. 如果证据不存在且前两个 stage 明确失败
仅在 `config.supervisor.emergency_full_run.enabled=true` 时允许执行一次紧急全量运行。
- 如果 config 中该字段缺失或 `enabled=false`，禁止 emergency full-run。
- 仍必须通过 validator 和 P0/P1 自检才能发送。

### 6. 如果邮件已发送
安全退出。

## 固定约束

- 不重复发送。
- 不覆盖已有有效简报。
- 不绕过 validator。
- 不绕过 P0/P1 自检。
- 不使用未核验的内容。
- 不启动 reviewer subagent。

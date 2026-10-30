# Four-stage runtime contract

当前阶段边界与维护说明；不是执行入口。阶段流程由 [prompt routes](../prompt/README.md)
路由。参数由 config 给出，确定性行为以脚本为准。

## Stage boundaries

| Stage | Input | Output / responsibility | Canonical entry |
|---|---|---|---|
| Collector | config、网页来源、只读阅读索引 | 完整可消费 evidence，基础证据先落盘，Deep Reading 后增强 | `prompt/collector-runtime.md` |
| Writer/Sender | evidence、模板 | 有界局部修复、正文、完整 Gate、状态及统一发送 | `prompt/writer-sender-runtime.md` |
| Supervisor | 当日状态与实际产物 | 已发送退出；批准未发送补发；否则恢复内容 | `prompt/gpt-supervisor-runtime.md` |
| Recovery | 状态与已有正文 | 机械复检、已有内容批准后的补发、成功清理 | `prompt/recovery-policy.md` |

Collector 不写正文、不决定发送、不写 knowledge。Writer 的系统性 evidence 问题交 Supervisor。
Supervisor 不是默认第二主任务；重建遵守正常采集和写作质量，最多一次 corrective rescue。
Recovery 不制造内容批准。四阶段或 Full Run 的选择见 [deployment](deployment-modes.md)。

## Artifact contracts

- [Daily artifact schema](daily-artifact-schema.md)：evidence 字段与形状；[status schema](daily-status-schema.md)：运行状态字段与兼容值。
- [Run contract](daily-run-contract.md)：日期、产物保护、状态与运行摘要。
- [Research policy](daily-research-policy.md)：什么算已核验（来源、新闻核验、时效）；搜索、throttle 与时间预算流程在 Collector prompt。
- [Content policy](daily-content-policy.md)：批准、Gate、发送与失败；写作标准在 [style policy](brief-style-policy.md)。
- Stage context：`scripts/resolve-stage-context.ps1` 为 Collector / Writer 确定性给出日期、路径、阶段 config 子集、Deep Reading 去重窗口和 evidence 检查；`scripts/finalize-daily-brief.ps1` 执行 Writer 的机械检查、SENDABLE 持久化与发送。

## Mechanical recovery contract

`scripts/recover-daily-brief.ps1` 是执行 authority；以下解释现有行为，不要求 Agent 复刻算法。

## 配置开关

- `recovery.enabled=false`：脚本输出 `RECOVERY_DISABLED_BY_CONFIG` 并立即结束（exit 0），不检查、不发送、不通知。
- `send_if_ready.enabled=false`（用户关闭自动发送）：已批准（SENDABLE）的简报保持未发送，输出 `AUTO_SEND_DISABLED`（exit 0），状态保留，不发失败通知。

## 职责范围

Recovery 负责：
- 检查今日状态文件，判断是否需要补发。
- 成功发送后按 Success Cleanup policy 清理当日中间产物，并最后删除状态文件；永不删除正式简报或故障报告。
- 可发送但未发送时调用 `send-if-ready.ps1` 补发。
- 小故障（标题日期、占位符、缺失栏目）尝试一次机械修复。
- reviewer 或 gate 仍为 pending 时，只能做机械复检；validator 通过不等于内容无 P0/P1，不能自动补发。
- 如果原状态是 validator FAIL/PENDING，recovery 机械修复后即使 validator 通过，也只能保持 `gate_status=PENDING`、`delivery_allowed=false` 并通知人工确认；只有此前已经有明确的可发送门禁（`gate_status=SENDABLE` 且 `delivery_allowed=true`），才允许恢复到 SENDABLE 后调用 `send-if-ready.ps1`。
- 如果状态文件里的 validator 状态已过期（状态为 FAIL/PENDING，但重跑 validator 已通过），recovery 只更新机械状态并保持人工门禁，不自动发送。
- 无法解决时发桌面通知，保留状态文件供排查。
- **Recovery 不执行内容 P0/P1 审查**。机械复检通过后，`self_check_status` 必须写为 `SKIPPED`（不是 `PASS`），`delivery_allowed` 保持 `false`。

## 补发条件（prior_content_approval 定义）

Recovery 只有在以下全部条件同时满足时，才允许调用 `send-if-ready.ps1` 自动补发：

```text
gate_status=SENDABLE
delivery_allowed=true
validator_status=PASS
brief_written=true
```

如果 status 只是：

```text
validator_status=PASS
self_check_status=SKIPPED
gate_status=PENDING
delivery_allowed=false
```

则 recovery 不得发送，只能保留状态并通知人工确认。

即使 recovery 在脚本中根据旧状态（pre-existing SENDABLE + delivery_allowed=true）恢复为可发送，也必须确保这些字段是在主任务或之前已确认的内容门禁中写入的，而非 recovery 自身推断。

Recovery 不负责：
- 生成简报（不重新采集天气、新闻、深度阅读）。
- 重新调用 GLM reviewer。
- 代替 reviewer 做事实/内容 P0/P1 审查。
- 重写整篇简报。
- 删除正式简报或故障报告。
- 清理失败状态。

## Success Cleanup（成功收尾清理）

### 清理触发条件

Recovery 在确认当日成功发送后，负责清理当日中间产物。清理只在以下全部条件满足时执行：

- `brief_written=true`
- `validator_status=PASS`
- `self_check_status=PASS`
- `gate_status=SENDABLE`
- `delivery_allowed=true`
- `email_sent=true`
- 正式简报文件存在
- 正式简报重新 validator 仍 PASS
- 无 manual_review_required 标记

如果 config 中 `cleanup.success_cleanup.enabled=false`，则不执行清理。

### 清理顺序

1. 重新确认正式简报存在
2. 重新运行 validator，确认正式简报仍 PASS
3. 确认 email_sent=true
4. 清理当天 evidence 目录
5. 清理当天 patch 文件和临时草稿
6. 清理当天 recovered candidate（如无需人工确认）
7. 最后删除 status/YYYY-MM-DD.json

status 文件必须最后删除。

### 成功后可以删除的文件

- `evidence/YYYY-MM-DD/*.json`
- `status/.patch-YYYY-MM-DD*.json`
- `.tmp-YYYY-MM-DD*`（临时草稿）
- 当天 recovered-candidates（如无 manual_review_required）

### 永不删除的文件

- 正式简报 `YYYY-MM-DD-早间简报.md`
- 故障报告 `YYYY-MM-DD-早间简报-故障报告.md`
- session logs
- cron-runs logs
- run-reports / reconstruction-report
- `knowledge/*.jsonl`
- 周报/月报文件
- 其他日期的任何文件

### 失败时必须保留现场

以下情况不得清理 evidence，不得删除 status：

- brief 不存在
- validator FAIL
- self_check_status 不是 PASS
- email_sent 不是 true
- gate_status 不是 SENDABLE
- delivery_allowed 不是 true
- manual_review_required = true
- send-if-ready 失败
- Recovery 无法确认邮件是否成功发送
- 正式简报重新 validator 不通过

## 主任务 vs Recovery

| 方面            | 主任务（`schedule.collector` 起）   | Recovery（`schedule.recovery`）    |
| ------------- | ---------------------- | -------------------------------- |
| 执行者        | 用户 Agent 平台上的定时任务（见 `docs/deployment-modes.md`） | 用户 Agent 平台上的定时任务，只需运行 `pwsh` 脚本 |
| 职责            | 生成、校验、审查、发送、写状态        | 检查状态、可能恢复、成功清理、失败通知              |
| 状态生命周期        | 初始创建 → 逐步更新 → 最终确定     | 读取已有 → 成功后删除 → 失败后保留             |
| send-if-ready | 由 Stage 2/3 作为统一发送入口调用（内容门禁通过并持久化 SENDABLE 状态后） | 作为统一发送入口的调用方之一，条件满足时调用 |
| 桌面通知          | 不需要                    | 失败时通知                            |
| cron 独立性      | 独立 session             | 独立 cron job，无 session 依赖         |

## 发送门禁

`send-if-ready.ps1` 是 Stage 2/3/4 **共用的唯一正式邮件发送入口**，不再是 recovery 专属子动作：Stage 2/3 在内容门禁全部通过并持久化完整 `SENDABLE` 状态后调用它发送；Recovery 在补发条件满足时作为调用方之一调用。
发送前重新跑 validator 确认文件仍然有效。只有满足所有条件才发送：
- `brief_written=true`
- `validator_status=PASS`
- `delivery_allowed=true`
- `gate_status=SENDABLE`
- `email_sent=false`
- 简报文件存在且非空

**发送层失败语义（固化）：** 若发送失败是 transport/tool 层问题（脚本执行失败、Agent 平台工具审批被拒、SMTP/network 失败），send-if-ready 保持 `delivery_allowed=true`、`gate_status=SENDABLE`、`email_sent=false` 并记录 `error`，**不把 `delivery_allowed` 改回 `false`**——`delivery_allowed` 只表示内容门禁通过，不保证传输一定成功。Recovery 看到该状态后仍可继续补发。只有内容门禁本身失败（validator FAIL、self-check P0/P1）才允许 `BLOCKED`。

## 桌面通知

失败时通过 `notify-desktop.ps1` 发送 Windows Toast 通知或 fallback 通知。
通知级别：info / warn / error。

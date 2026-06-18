# Recovery Policy — Daily Brief 08:30 Cron Job

本文件记录了 daily-brief 的 08:30 独立 recovery 设计，供 `scripts/recover-daily-brief.ps1` 及相关脚本参考。
主任务 prompt 和 SKILL 不应包含以下细节。

## 职责范围

Recovery 负责：
- 检查今日状态文件，判断是否需要补发。
- 成功发送后删除状态文件（只删 `status.json`，不删正式简报 `.md`，不删故障报告 `.md`）。
- 可发送但未发送时调用 `send-if-ready.ps1` 补发。
- 小故障（标题日期、占位符、缺失栏目）尝试一次机械修复。
- reviewer 或 gate 仍为 pending 时，只能做机械复检；validator 通过不等于内容无 P0/P1，不能自动补发。
- 无法解决时发桌面通知，保留状态文件供排查。

Recovery 不负责：
- 生成简报（不重新采集天气、新闻、深度阅读）。
- 重新调用 GLM reviewer。
- 代替 reviewer 做事实/内容 P0/P1 审查。
- 重写整篇简报。
- 删除正式简报或故障报告。
- 清理失败状态。

## 08:00 主任务 vs 08:30 Recovery

| 方面 | 08:00 主任务 | 08:30 Recovery |
|------|-------------|----------------|
| Agent | minimax / minimaxai/minimax-m2.7 | minimax / minimaxai/minimax-m2.7 |
| 职责 | 生成、校验、审查、发送、写状态 | 检查状态、可能恢复、成功清理、失败通知 |
| 状态生命周期 | 初始创建 → 逐步更新 → 最终确定 | 读取已有 → 成功后删除 → 失败后保留 |
| send-if-ready | 不由主任务调用 | 条件满足时作为子动作调用 |
| 桌面通知 | 不需要 | 失败时通知 |
| cron 独立性 | 独立 session | 独立 cron job，无 session 依赖 |

## 发送门禁

`send-if-ready.ps1` 是 recovery 的子动作，不是 08:00 主任务的最后一步。
发送前重新跑 validator 确认文件仍然有效。只有满足所有条件才发送：
- `brief_written=true`
- `validator_status=PASS`
- `delivery_allowed=true`
- `gate_status=SENDABLE`
- `email_sent=false`
- 简报文件存在且非空

## 桌面通知

失败时通过 `notify-desktop.ps1` 发送 Windows Toast 通知或 fallback 通知。
通知级别：info / warn / error。

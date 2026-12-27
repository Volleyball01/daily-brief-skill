# Recovery — mechanical task entry

按 config `schedule.recovery` 在独立任务调用现有脚本，不进行内容工作。
脚本从 `<config_root>/daily-brief.config.json` 读取 `recovery.enabled`、`send_if_ready.enabled`
和 `cleanup.success_cleanup.enabled`；数值和开关只以 config 为准。

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/recover-daily-brief.ps1"
```

脚本自行解析本机 runtime、判断已有内容批准、调用 `send-if-ready.ps1`、通知和成功清理。
Agent 不复刻机械算法，不搜索、不生成正文、不替代 P0/P1 自检、不手工清理或改状态。
发送层失败保留 SENDABLE / `delivery_allowed=true` / `email_sent=false`；机械修复不得制造内容批准。

`RECOVERY_DISABLED_BY_CONFIG` / `AUTO_SEND_DISABLED` 是正常配置选择，不重试。
`RUNTIME_CONFIG_ERROR` exit 2：报告原文并停止，不猜路径、不回退。
其他失败报告脚本结果，保留现场，交人工维护；不自行增加修复或发送尝试。
需要诊断时再读 [mechanical recovery contract](../docs/four-stage-runtime-design.md#mechanical-recovery-contract)，
不把维护文档列入正常任务必读链。

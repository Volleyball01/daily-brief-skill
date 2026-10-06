# Daily status schema

运行状态 JSON（`<runtime.status.root>/YYYY-MM-DD.json`）的字段契约。它是
`scripts/update-daily-brief-status.ps1`、`scripts/send-if-ready.ps1`、
`scripts/finalize-daily-brief.ps1`、`scripts/recover-daily-brief.ps1`、Supervisor rescue
与维护者的 authority。Collector 与 Writer/Sender 的正常路径不读取本文件：
它们的状态写入由 stage prompt 给出的最小 patch 或 finalize 脚本完成。
Evidence 文件形状见 [daily artifact schema](daily-artifact-schema.md)。

## Status JSON

```json
{
  "date": "yyyy-MM-dd",
  "run_started": true,
  "brief_written": false,
  "brief_path": "",
  "validator_status": "PENDING",
  "reviewer_status": "PENDING",
  "reviewer_detail": "",
  "self_check_status": "SKIPPED",
  "gate_status": "PENDING",
  "delivery_allowed": false,
  "delivery_reason": "",
  "email_sent": false,
  "sent_at": null,
  "error": null,
  "updated_at": "",
  "throttle_triggered": false,
  "degraded_mode": false,
  "rate_limit_events": 0,
  "sources_attempted": 0,
  "sources_verified": 0,
  "run_type": "main",
  "collector_status": "PENDING",
  "evidence_written": false,
  "writer_status": "PENDING",
  "supervisor_status": "PENDING",
  "supervisor_action": "",
  "blocked_at": "",
  "blocked_reason": "",
  "post_write_check": "NONE",
  "manual_review_required": false
}
```

Field semantics:
- `run_started`: set true at the beginning of the main task.
- `brief_written`: file exists and is non-empty (independent of validator).
- `brief_path`: absolute path of the formal brief. `send-if-ready.ps1` sends only this file, so every patch that sets `gate_status=SENDABLE` must carry it; `update-daily-brief-status.ps1` rejects a SENDABLE patch whose `brief_path` is missing or not an existing non-empty file.
- `validator_status`: `PASS` / `FAIL` / `PENDING`.
- `reviewer_status`: `SELF_CHECK` / `SKIPPED` / `PASS` / `FIX` / `FAIL` / `UNAVAILABLE` / `PENDING`. Routine daily runs should use `SKIPPED`; the older reviewer values remain for compatibility and future fallback only.
- `self_check_status`: `PASS` / `FAIL` / `SKIPPED`.
- `gate_status`: `PENDING` / `SENDABLE` / `BLOCKED`.
- `delivery_allowed`: final gate decision. `true` only when all content gates pass. It expresses **content approval only** — never a guarantee that SMTP / shell / tool execution will succeed. Once `true` with `gate_status=SENDABLE`, a transport or tool failure must not reset it to `false`; keep `email_sent=false` and record `error` so a later stage can resend (see `docs/daily-content-policy.md`).
- `delivery_reason`: descriptive diagnostic string, e.g. `validator_pass_controller_self_check_pass`; kept as a diagnostic, never a control-flow enum.
- `sent_at`: ISO timestamp when email was sent (null if not sent).
- `throttle_triggered`: true if any throttle action (pause, degrade, stop) was taken during source collection.
- `degraded_mode`: true if the task entered degraded mode (429-triggered budget reduction or stop).
- `rate_limit_events`: count of 429 responses received during source collection.
- `sources_attempted`: count of candidate source pages the agent attempted to open.
- `sources_verified`: count of candidate source pages that were successfully opened and used for verification.
- `run_type`: `"main"` for the daily main run; `"recovery"` for the recovery job.
- `collector_status`: `DONE` / `FAIL` / `PENDING`. Stage 1 collector status.
- `evidence_written`: `true` / `false`. Whether evidence files exist for this date.
- `writer_status`: `PASS` / `FAIL` / `BLOCKED` / `PENDING`. Stage 2 writer/sender status.
- `supervisor_status`: `PASS` / `FAIL` / `SKIPPED` / `PENDING`. Stage 3 supervisor status. `SKIPPED` = no-op without action; **`email_sent=true` exits with zero modification and does not write `SKIPPED`**. Historical runs may contain `DONE`; treat it as "executed" (a completed supervisor pass) and do not write `DONE` going forward.
- `supervisor_action`: string describing the supervisor decision taken.
- `blocked_at`: ISO timestamp when the run entered `BLOCKED` (empty if never blocked).
- `blocked_reason`: diagnostic reason for the `BLOCKED` state.
- `post_write_check`: `PASS` / `NONE`. Result of the post-write mechanical check (`scripts/test-brief-written.ps1`).
- `manual_review_required`: `true` / `false`. If `true`, the run needs human review; `send-if-ready.ps1` refuses to send until cleared.


### Mechanical recovery status

Recovery performs mechanical checks only. After mechanical recovery, `self_check_status` is written as `SKIPPED` (never `PASS`), `gate_status` remains `PENDING` and `delivery_allowed` remains false unless prior content approval was present before recovery ran. See [mechanical recovery contract](four-stage-runtime-design.md#mechanical-recovery-contract).

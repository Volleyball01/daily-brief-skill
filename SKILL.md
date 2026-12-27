---
name: daily-brief
description: Generate or review a reliable Chinese morning brief with verified sources, deterministic validation and safe delivery.
---

# Daily Brief Skill

## Purpose

Produce a concise Chinese brief using active config timezone, locations, sources
and budgets. Claims must be supported by opened pages; fewer verified items are
better than quota filling. Read the routed execution prompt, not every document.

## Config Authority

`<config_root>/daily-brief.config.json` is the sole canonical preference/run config.
`<config_root>/profiles/<id>/daily-brief.config.json` contains complete Profile snapshots.
`config_root` is personal, outside this repository, and set in `runtime.local.json`.
`examples/config` only seeds a new machine: formal runs refuse it, and never
fall back to it when the personal config is missing, damaged or invalid.
`scripts/settings/config-rules.json` registers preferences and shared/profile
boundaries; prompts name keys, never establish competing values. Settings writes
all applicable copies after validation (rollback on failure, previous versions in `<config_root>-backups`). See [config and Settings](docs/config-settings-v2.md).
Profiles change location/timezone, not machine paths. A switch replaces canonical
with its snapshot; run one at a time, outside `schedule.collector` through the
whole `schedule.recovery` minute. Do not edit config/templates during a run.

## Local Runtime Contract

`<skill_root>` is the directory containing this file, which may differ from the
Agent workspace/working directory; see [path roles](docs/portable-runtime-and-deployment.md#path-roles). Run once at stage start:

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage <stage>
```

Use only resolver JSON paths (`<runtime.output.root>`, `<runtime.status.root>`,
`<runtime.evidence.root>`, `<runtime.knowledge.*>`, `<runtime.email.command>`, etc.).
Use a unique temporary `-OutFile` when stdout is unreliable, then remove it.
Daily Collector/Writer instead start with `resolve-stage-context.ps1 -RunId` (their §2).
Machine authority: explicit absolute `DAILY_BRIEF_RUNTIME_CONFIG`, otherwise
`~/.daily-brief/runtime.local.json`. Invalid overrides never fall back.
`RUNTIME_CONFIG_ERROR` / exit 2 means stop and report: never guess paths, use old
AppData copies or create substitutes. `data_root` exists outside the repository.
Never change runtime during a run. Details: [runtime architecture](docs/portable-runtime-and-deployment.md).
Only resolver stages `sender`, `reminder` and `all` require email tools. Formal
sending checks at send time; reminders require the tool even for preview.
Doctor alone does not prove reminder readiness: its email check follows Daily
`send_if_ready.enabled`. Check `resolve-runtime.ps1 -Stage reminder` separately.

## Core invariants

- `deep_reading.enabled=false` skips research; `send_if_ready.enabled=false`
  generates/approves but does not deliver (`DELIVERY_DISABLED_BY_CONFIG`, exit 3);
  `recovery.enabled=false` exits early.
- Validator PASS is the **hard gate**, followed by Mandatory Chinese Polish Pass
  ([style policy](docs/brief-style-policy.md)), validator rerun after edits,
  then one controller P0/P1 self-check. Routine daily reviewer: none.
  No searches, subagents or full rewrites during self-check.
- Persist full `SENDABLE` status before formal Daily Brief delivery exclusively
  via `scripts/send-if-ready.ps1`. Transport failure retains content approval
  (`delivery_allowed=true`, `email_sent=false`), recording the error. Recovery
  cannot manufacture content approval through mechanical checks.
- Evidence/status/produced files are handoff artifacts. Config and snapshots
  cannot prove an external task ran or email arrived.
- For the current run/date, retain one final brief or failure report. Do not
  delete, archive, rename, or modify briefs or reports from other dates during
  daily execution. Temporary drafts use `.tmp-` and are cleaned for this run.
- No invented time budgets, unbounded retries or quota filling. Daily content
  stages load only what their canonical prompt routes: Collector and Writer/Sender
  start from `scripts/resolve-stage-context.ps1` (date, paths, stage config subset,
  evidence check) instead of reading full config, status schema or gate policy;
  exception guidance (evidence repair, failure policy) is read only when needed.
  Repository authority is not runtime context.
- No schedule creation, runtime/channel changes, historical data cleanup or
  schema changes without explicit human maintenance instructions.

## Task routing

Production daily entries are the four stage prompts. The executor is decided by the scheduled tasks the user creates on their own Agent platform. Collector and
Writer/Sender are required; Supervisor and Recovery are recommended optional.
Full run is an alternative official contract, not a verified production claim.
Deployment uses the sole [scheduler template](docs/deployment-modes.md#scheduler-task-contract); scheduled tasks enter their routed prompt directly.

| Task | Read before execution |
|---|---|
| Full run | [prompt/full-run.md](prompt/full-run.md) |
| Collector | [prompt/collector-runtime.md](prompt/collector-runtime.md) |
| Writer/Sender | [prompt/writer-sender-runtime.md](prompt/writer-sender-runtime.md) |
| Supervisor | [prompt/gpt-supervisor-runtime.md](prompt/gpt-supervisor-runtime.md) |
| Recovery | [prompt/recovery-policy.md](prompt/recovery-policy.md) |
| Weekly | [prompt/weekly-runtime.md](prompt/weekly-runtime.md) |
| Monthly | [prompt/monthly-recap.md](prompt/monthly-recap.md) |
| Archive | [prompt/monthly-archive.md](prompt/monthly-archive.md) |
| Recap Reminder | [prompt/recap-reminder.md](prompt/recap-reminder.md), task weekly/monthly/archive/monthly-maintenance |
| First setup / new machine / migration | [Getting Started](docs/getting-started.md) |
| Deployment / scheduler handoff | [Deployment modes](docs/deployment-modes.md) |
| Evidence / status fields | [Evidence schema](docs/daily-artifact-schema.md), [status schema](docs/daily-status-schema.md) |
| Maintenance | [documentation map](docs/README.md) |

## Weekly & Monthly Recap

Each `recap.weekly` / `recap.monthly` / `recap.archive` reads enabled, trigger and
schedule from canonical config in its timezone. `trigger = scheduled | reminder`;
absence means scheduled, invalid values fail closed. Disabled tasks exit before
runtime/side effects, including manual starts. Reminder mode makes schedule.time
a reminder time: run only the reminder prompt, then the human starts the task.
Reminder sends one independent email, does not generate/move files or update
INDEX/knowledge, and does not follow the Daily formal-email switch.

Weekly defaults to current ISO week; manual backfill may specify `YYYY-Wxx`
whose Sunday is not in the future. Use `scripts/list-weekly-brief-paths.ps1`.
`YYYY-Wxx-本周回顾.md` goes to Sunday's month, in output or its archive directory
as resolved by the prompt; never recreate an already archived month.

Monthly reads/writes the previous natural month's selected directory: output
with formal briefs, otherwise archive with formal briefs. Both with formal
briefs means stop/report ambiguity, never merge. Deadline exists only when
monthly and archive are enabled and both scheduled: configured archive time
minus 10 minutes, checked before each write/knowledge append. Reminder mode or
disabled archive removes that deadline.

### Monthly Archive

Follow archive prompt conflict, concurrency and INDEX rules. Already archived
months are not moved/renamed again: refresh INDEX for late monthly recaps while
preserving original archive time. Late weekly/monthly archive writes use archive
prompt step 7 to refresh INDEX. Recap/archive tasks do not search or send formal
email; notifications follow [notification contract](docs/notification-contract.md).
Daily does not write knowledge JSONL. Weekly appends first-order events/weather/
deep-reading; monthly writes independent second-order knowledge. Schemas are
routed through [documentation map](docs/README.md).

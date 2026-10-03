# Config & Settings v2

`config/daily-brief.config.json` is the sole configuration authority. Each
Location Profile contains one complete snapshot of this file. Shared fields
propagate to every Profile; `profile`, timezone identifiers and
`weather.locations` remain Profile-specific. Switching replaces the canonical
with the selected snapshot, with the existing transaction and rollback.

Every runtime consumer reads the canonical. The resolver's `config.runtime`
field is a temporary compatibility alias for the same path as `config.brief`;
there is no generated or independently editable stage view. Machine paths
remain exclusively in `runtime.local.json`.

## Explicit migration

Use `pwsh -File scripts/migrate-config.ps1 -ConfigRoot <config-directory>` to
preview; add `-Apply` after reviewing the report. This tool is never invoked
automatically by a daily run or Settings. Migrate an isolated copy first.

The old runtime Topic Library has **4 topics**, the old full config has **6**,
and the new authority explicitly keeps the full config's **6 topics and its
selection priority**. This intentionally converges the production selection
behavior; it is not an invisible file rename. Runtime-only contract fields
are retained; the full config wins known stage metadata differences. Shared
preference conflicts fail closed for review. Unknown runtime-only nested fields
without explicit preservation rules also fail closed with their unresolved
path, before staging or changing originals. The relaxed time budget remains
without a cutoff; migration does not activate the strict budget.

Migration stages and validates the complete new layout before writing, checks
source hashes, backs up every original under `config/.backup/config-v2-*`,
replaces files, removes independent runtime configs and validates readback.
A write failure restores the originals. Repeated migration validates the v2
layout without rewriting it. Roll back **code and config together**; restoring
an old runtime file into v2 is rejected by config validation.

## Search configuration

- News: edit Japanese, Chinese and English discovery queries, plus typed
  supplement queries. Each discovery language retains at least one query;
  the supplement list may be empty, meaning no configured supplemental queries.
  Existing budgets, quality rules and trigger semantics
  remain in force. No new news interest taxonomy is introduced.
- Deep Reading: add, rename, reorder or remove topics and their queries.
  Topic names are unique; each topic needs at least one nonblank query.
  Priority entries must name existing topics. An empty priority uses library
  order; omitted topics follow the explicit priority in library order.
  Deleting or renaming a topic updates priority in the same draft operation.
- The Topic Library may be empty. General discovery remains an independent
  fallback. If both lists are empty, a run may produce legal `null`; disabled
  Deep Reading performs neither topic search nor fallback. Defaults are never
  silently restored.
- Weather queries and nearby references belong to the active Profile only.
  Each location retains at least one query. Preferred source, warning source
  and source priority are displayed; changing source/location structure goes
  through an Agent request.

## Recap, knowledge and archive

`recap.weekly`, `recap.monthly` and `recap.archive` each have `enabled` and
`schedule`. Their existing Agent entry points read these before resolving
runtime or touching data. Disabled entries exit without output, knowledge
append, notification or archive movement. Historical knowledge is preserved.
There is no separate knowledge switch and no new runner or scheduler adapter.

The weekly day remains Sunday; monthly tasks remain on day 1. Settings edits
their time and enabled flag. The monthly completion deadline is derived from
the archive time minus **10 minutes**, preserving the existing preparation
margin. The deadline exists only when monthly and archive are both enabled
and both run automatically (Issue #45, below); with archive disabled there is
no archive-derived deadline. No separate manually maintained deadline is
stored. When it exists, validation requires monthly start < derived deadline <
archive, and the monthly Agent rechecks it before writing or appending
knowledge.
Configuration establishes the required order; it does not prove that an
external Agent actually finished. Existing execution and failure contracts
remain applicable.

### Trigger: run automatically or remind me (Issue #45)

Each recap task has `trigger`: `"scheduled"` or `"reminder"`. An absent field
means `"scheduled"` (the behavior above, unchanged); any other value, including
`null`, fails validation and makes the Agent entry points stop.

- `scheduled`: `schedule.time` is the run time; the platform task runs the
  entry prompt.
- `reminder`: `schedule.time` is the reminder time; the platform task runs
  `prompt/recap-reminder.md`, which reads timezone and recap settings from the
  canonical config, checks which daily briefs and recaps exist, and emails a
  reminder through the runtime email tool. The user starts the recap manually.
  A reminder-mode monthly recap reads and writes
  `archive/YYYY-MM` when the month was already archived (refreshing its
  INDEX.md). Archive skips a month that is already archived.

`monthly-before-archive` and the monthly derived deadline apply only when
monthly and archive are **both enabled and both `scheduled`**. A reminder-mode
monthly has no deadline; a reminder-mode archive's reminder time is not a
monthly deadline; a disabled archive gives no archive-derived deadline.
`enabled` keeps its
meaning in both modes: disabled means no run, no reminder, and a manual start
exits immediately.

`scripts/migrate-config.ps1` makes the default explicit: in preview it reports
`recap_trigger` per file; `-Apply` inserts `"trigger": "scheduled"` after each
task's `enabled` line (no other byte changes, verified by reparse, same backup
and rollback). Running it on the real `config/` is a separate, explicitly
approved step; until then the absent field keeps today's behavior.

## Settings safety and acceptance

Five tabs: daily, preferences, recap/knowledge, engineering and deployment.
Each recap row offers 自动运行 / 提醒我; the time label, explanation and the
derived-deadline hint (only when monthly and archive both run automatically)
follow the choice, and the
schedule-sync request covers the reminder tasks.
Configured state is shown separately from external scheduler state, which is
unknown until inspected on the user's platform. Handoff requests include the
saved old/new schedules and enabled states, timezone, task entry points, and
instructions to inspect live tasks before changing them. Collector and
Writer/Sender are required for staged mode; Supervisor and Recovery are
recommended optional safeguards.

All writes retain the existing SHA guard, run-window protection, staged
validation, backup, byte readback and rollback. Settings does not send email
or modify tasks. Automated tests cover deterministic code and static Agent
contracts; live Agent adherence and real scheduler configuration require
separate manual acceptance and production adoption. Neither is performed by
this implementation.

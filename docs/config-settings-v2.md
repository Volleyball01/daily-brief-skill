# Config & Settings v2

`<config_root>/daily-brief.config.json` is the sole configuration authority.
`config_root` is a personal folder outside the repository, named in
`runtime.local.json` (default `~/.daily-brief/config`). The repository only
carries public data in `config/` (seasonal calendar, places, news source
catalog) and an example in `examples/config`. Each
Location Profile contains one complete snapshot of this file. Shared fields
propagate to every Profile; `profile`, timezone identifiers and
`weather.locations` remain Profile-specific. Switching replaces the canonical
with the selected snapshot, with the existing transaction and rollback.

Every runtime consumer reads the canonical (the resolver's `config.brief`);
there is no generated or independently editable stage view. Machine paths
remain exclusively in `runtime.local.json`.

## Formal runs never use the example

Every formal entry (Collector, Writer, finalize, delivery, recovery, weekly,
monthly, archive, reminder) resolves the personal config through one gate in
`scripts/lib/runtime-paths.ps1` and stops with `RUNTIME_CONFIG_ERROR` (exit 2),
writing and sending nothing, when:

- `runtime.local.json` has no `config_root`, or the folder does not exist;
- the config is missing, is not valid JSON, or fails `validate-config.ps1`;
- the active Profile id starts with `example-`, the reserved mark of
  `examples/config`.

`send-if-ready.ps1` applies the example check a second time to the file it
actually reads. A machine that was never initialized is told to run init; an
initialized one gets a production config error, and nothing is recreated.
`tests/test-config-gate.ps1` covers these cases for every entry.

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
- The current environment (偏好设置 → 当前环境与天气) edits Profile fields
  only: display name, timezone (IANA; `validator_timezone_id` is derived by
  the server through `/api/timezone`) and weather locations (add, remove,
  reorder; the `self` location stays). Each location edits its place, display
  name, latitude/longitude, nearby references, fixed sources and search
  queries. Each location retains at least one query; with fixed sources the
  queries sit under 高级 and are used only when every fixed source fails.
- Fixed weather sources (optional, per location): `forecast_sources[]`
  (`tenki_forecast` with `url`, `open_meteo` using the location's
  latitude/longitude) and `warning_sources[]` (`jma_warning` with `office` and
  7-digit `area`, `tenki_warning` with `url`), each list in order.
  `scripts/fetch-weather.ps1` fetches them for the Collector; locations
  without fixed sources keep the search flow. The window edits both lists;
  each row has a 测试 button (`/api/weather-source-test`) that fetches the
  source once through the same code (`scripts/lib/weather-sources.ps1`): the
  request address is built from the type (tenki path pattern, JMA codes,
  coordinates), only the type's fixed host is accepted (redirects are followed
  only within that host, never requested elsewhere; bodies are capped at 5 MB
  while reading), nothing is saved. A
  failed test does not block saving.
- Air-quality stations and yellow-sand pages (optional, per location; Issue
  #66): `air_sources[]` (`soramame` with 8-digit `station` and optional
  `name`) and `dust_sources[]` (`tenki_yellow_sand` with the tenki.jp
  prefecture `url`, chosen from a prefecture list in the window), each list
  in order. `scripts/add-weather-extras.ps1` uses the first station with
  usable data for the 空气质量 line (none usable: a status line, never the
  CAMS model; empty list: CAMS) and the first readable yellow-sand page (a
  page read with low levels is a success and writes no line). The window
  edits, clears and tests them with the same code
  (`scripts/lib/air-dust-sources.ps1`), and 立即检查 checks them with the
  other sources. The station name is typed by hand (soramame's data files do
  not carry it). The old `air_station` / `yellow_sand_url` fields fail
  validation with a pointer to the new lists.
- Saving a location whose coordinates moved more than 2 km lists its
  place-bound sources (tenki pages, JMA codes, stations, yellow-sand pages;
  not Open-Meteo) in the save dialog as a reminder; saving is not blocked.
- Environments (日常设置 → 当前环境): 新建 copies the active snapshot (or
  starts from it with a new timezone and one location), 删除 removes
  `<config_root>/profiles/<id>/`. The id is `[a-z0-9-]` and cannot change. The active
  and the last environment cannot be deleted. Guards as for a save (run
  window, external changes including the list of environment folders); the
  change is validated on a staged copy of the config, applied, validated again
  and undone on failure.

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
validation, byte readback and rollback (from the original bytes in memory).
Before each change the previous config is copied to `<config_root>-backups/<time>/`
(newest 10 kept), because the folder is outside Git. Settings does not send email
or modify tasks. Automated tests cover deterministic code and static Agent
contracts; live Agent adherence and real scheduler configuration require
separate manual acceptance and production adoption. Neither is performed by
this implementation.

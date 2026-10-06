# Portable runtime and deployment

Stable architecture of how Daily Brief finds its machine state, checks its
environment and reads user preferences. GitHub issues track the
roadmap; this document records the contracts that are implemented. README is
the user entry, `SKILL.md` Agent routing and invariants; setup is in `docs/getting-started.md`.

## 1. Layers

```text
Core (platform-neutral)          config schema + Location Profiles, preference
                                 registry, prompts / workflow contract,
                                 validators, settings UI (HTML/CSS/JS),
                                 Doctor result schema, migration semantics
Machine runtime                  one runtime.local.json per user per machine
OS-specific glue                 runtime location roots, packaged-app checks,
                                 launcher (.cmd), browser launch, desktop
                                 notification, scheduler / tool discovery
Agent platforms (external)       run the stage prompts on a schedule; not
                                 controlled or integrated by this repository
```

Windows + PowerShell 7 is the reference implementation and the only platform
verified on real machines. Other platforms keep the same Core; their glue is
meant to be adapted by the user's own Agent (Issue #37 Phase C). Nothing here
claims macOS / Linux support.

Location Profiles (`config/profiles/<id>/`) answer *where the person is*
(timezone, weather places). The machine runtime answers *where data and
tools are on this computer*. Neither contains the other.

### Path roles

These are path roles, not a requirement to create three separate physical
folders:

| Role | Meaning and authority |
|---|---|
| `skill_root` | Daily Brief source root containing `SKILL.md`, `prompt/`, `scripts/` and `config/`; scripts discover it from their own location. Repository-relative references are based here. |
| `agent_workspace` | The external platform's workspace/working directory. It may equal or differ from `skill_root`; it is not config or runtime path authority. This label introduces no config key or new directory requirement. |
| `data_root` | The existing machine-runtime data path role; derived artifact paths come from the resolver. The existing contract keeps data outside the source repository. |

An Agent workspace can point at the skill or at another accessible location;
this does not change the runtime contract or require a third folder. The
scheduler's absolute skill entry path is machine-local bootstrap state only,
not data/tool path authority. Templates and deployment acceptance are defined
only in [Deployment modes](deployment-modes.md#scheduler-task-contract).

## 2. Machine runtime authority

### Location and resolution order

1. `DAILY_BRIEF_RUNTIME_CONFIG` - absolute path of the file. Explicit and
   final: if it is set and the file is missing, resolution fails; it never
   falls back.
2. The machine authority `<user home>/.daily-brief/runtime.local.json`
   (Windows `%USERPROFILE%\.daily-brief\runtime.local.json`).
3. Nothing else. Missing or invalid means `RUNTIME_CONFIG_ERROR` (exit 2);
   no guessing, no historical paths, no substitute directories.

Implemented once in `scripts/lib/runtime-paths.ps1`; `resolve-runtime.ps1`,
`send-if-ready.ps1`, `recover-daily-brief.ps1`, init, migration, Doctor and
the settings window all use it. The resolution JSON reports `local_config.path`,
`source` (`env:DAILY_BRIEF_RUNTIME_CONFIG` or `default:user-home`) and
`authority`.

### Why the user home

On Windows, packaged (MSIX) desktop apps run with file-system virtualization:
files they write under `%APPDATA%` / `%LOCALAPPDATA%` can be redirected to
`%LOCALAPPDATA%\Packages\<package>\LocalCache\...`, visible only to that
package. Processes the app starts (e.g. `pwsh` launched by an Agent) inherit
the package identity. The pre-#37 default `%APPDATA%\daily-brief\` therefore
produced the real incident: initialized from inside a packaged Agent, the
command reported success, but only that Agent could read the file.

The user home itself is not redirected, which is also why `~/.claude`,
`~/.codex` and `~/.hanako` are shared between packaged and unpackaged
processes. One relative path (`~/.daily-brief/`) on every platform keeps
documentation and Agent-assisted adaptation simple; XDG purity on Linux was
traded for that. The location is vendor-neutral: no Agent product appears in
the path or in the resolution logic.

### Results are verified, not assumed

`scripts/lib/machine-context.ps1` (OS glue) provides:

- execution context from the OS (`GetCurrentPackageFullName`): `packaged` /
  `unpackaged` / `not-applicable` / `unknown`. Not a guess about which
  vendor is running;
- a write guard: a packaged process may not write runtime state into
  `%APPDATA%` / `%LOCALAPPDATA%` (only reachable through an explicit
  override);
- a post-write check: where the OS says the file really is
  (`GetFinalPathNameByHandle`); a path inside a package's `LocalCache` is a
  failure.

Package identity is informational only. Verified on the Windows reference
machine (2026-10-02): a `pwsh` started under the Claude desktop app reported
`unpackaged`, yet saw that app's private copy at the plain
`%APPDATA%\daily-brief\` path (final path inside
`Packages\<package>\LocalCache\Roaming\`); an Explorer-launched process saw
no file there at all; a child that broke away from the package wrote real,
shared files. The final path of an existing file is therefore the signal
that counts:

- legacy copies are reported once per real file; an `%APPDATA%` path that
  is really a package-private file is folded into that entry (`SeenAs`);
- a write (init or migration) whose final path lands in a package's
  `LocalCache` is removed again and fails (`VIRTUALIZED_WRITE`), so the
  command can no longer "succeed" into one app's private storage;
- the Doctor reports `redirected_appdata_view` from that evidence, even for
  an unpackaged process.

`init-runtime.ps1` prints `AUTHORITY_PATH`, the execution context and an
`authority visibility` check, then resolves the full runtime. It is
idempotent (`UNCHANGED`), never overwrites a file that appears while it runs,
rewrites an existing file only with `-Update` (keeping
`runtime.local.json.<timestamp>.bak`), and stops with `LEGACY_RUNTIME_FOUND`
instead of starting a second, diverging config next to an old one
(`-IgnoreLegacy` to start fresh on purpose). `-CreateDataRoot` creates the
data directory only after every check passed.

### Test seam

`DAILY_BRIEF_TEST_ROOTS` names a JSON file replacing the OS folders
(`user_home`, `app_data`, `local_app_data`) and, optionally, the packaged
identity (`package_full_name`) and redirected views (`redirects`: path as
seen -> final path). Results built from it are marked simulated.
Tests use it so they never read or write the real home or AppData; a real
run should never have it set.

## 3. Migration

Pre-#37 locations, detected but never read as the runtime config:

| Kind | Path |
|------|------|
| `appdata` | `%APPDATA%\daily-brief\runtime.local.json` (Linux/macOS `~/.config/daily-brief/`) |
| `package-private` | `%LOCALAPPDATA%\Packages\<package>\LocalCache\Roaming\daily-brief\runtime.local.json` |

When the authority is missing and a legacy copy exists, the resolver error
names the copies and the migration command. `scripts/migrate-runtime.ps1`:

- dry run by default; `-Apply` copies; `-Json` emits `daily-brief/runtime-migration@1`;
- compares copies by settings (`schema_version`, `machine_id`, `data_root`,
  `tools.email_command`), ignoring timestamps and `_` comments;
- copies only when the target is absent and every legacy copy is valid and
  agrees, preferring the `appdata` copy; byte-for-byte, no-overwrite move,
  read back, validated, then resolved;
- fails closed (exit 1) on `conflict` (copies disagree, or the existing
  target differs), `legacy_invalid`, `target_invalid` (the existing target
  cannot be parsed or does not validate, e.g. its `data_root` is gone),
  `target_exists`
  (appeared mid-way), `refused` (packaged process, redirected target);
- never deletes or edits legacy files; re-running reports `already_migrated`.

State machine: `nothing_to_migrate` / `no_legacy` / `already_migrated` /
`ready` (dry run) / `migrated` are exit 0; everything else needs a human or
Agent decision.

Production adoption is an explicit step: before the first scheduled run on
new code, run the migration (or init) on that machine and confirm with the
Doctor; until then every stage fails closed with the migration hint.

## 4. Environment Doctor

`scripts/doctor.ps1` (CLI) / `scripts/lib/doctor.ps1` (`Invoke-DailyBriefDoctor`)
/ settings server `GET /api/doctor` return the same read-only report,
schema `daily-brief/doctor@1`:

```text
{ schema, generated_at, skill_root, overall, overall_label, counts, labels,
  context: { platform, packaged, package_full_name, simulated_roots,
             runtime_path, runtime_source },
  checks: [ { id, category, title, required, status, label, state,
              summary, facts, next_step } ] }
```

Status vocabulary is the one the settings window introduced (PR #39):

| status | label | meaning |
|--------|-------|---------|
| `ok` | 正常 | works |
| `attention` | 需要注意 | works, something to look at (e.g. legacy copy left, uncommitted changes, unverified platform) |
| `unknown` | 无法确认 | cannot be observed from this process / by a script (packaged process, Agent-provided web search, Agent-platform schedules) |
| `error` | 异常 | definitively broken for anything that reads it (invalid runtime file, not initialized at the authority, config/ inconsistent) |

`overall` is the worst status among **required** checks only; optional
capabilities are reported but never change it, so a missing browser or git
never reads as "Daily Brief is broken". Exit code: 1 only for `overall=error`.

| Check | Required | What it observes |
|-------|----------|------------------|
| `platform` | yes | OS / architecture; non-Windows is `attention` (unverified) |
| `execution_context` | yes | packaged / unpackaged process, simulated roots |
| `shell` | yes | PowerShell 7+ |
| `runtime` | yes | resolution at the authority; states `ok` / `not_initialized` / `needs_migration` / `invalid` / `override_missing` / `not_visible` |
| `data_root` | yes | data directory and derived subdirectories |
| `config` | yes | `validate-config.ps1` (rules + canonical / snapshot consistency) |
| `profile` | yes | active Location Profile and its snapshot |
| `email` | while auto-send is on | email tool configured and visible |
| `legacy_runtime` | no | migration plan state of pre-#37 copies |
| `git`, `browser`, `scheduler`, `notification` | no | OS capabilities |
| `web_search` | no | always `unknown`: provided by the executing Agent |
| `agent_tools` | no | facts only: `detected` / `not_detected` / `unknown` per known Agent CLI or home folder |
| `skill_repo` | no | branch, head, uncommitted changes |

Agent tools are detected as facts (command on PATH, `~/.<tool>` folder).
There is no adapter, no API, no control of any Agent, and nothing in Core
depends on which Agent runs a stage. The Doctor writes nothing and makes no
network calls; it is cheap enough (~3 s) for on-demand use, not part of the
daily run.

## 5. Config authority

### Reminder readiness limitation

Resolver stages `sender`, `reminder` and `all` require a visible email tool;
other stages can resolve without it. Reminder email is independent of Daily
formal delivery. The current Doctor email check follows only
`send_if_ready.enabled`, so Daily auto-send off can report `not_needed` even
when an enabled recap uses reminder. Doctor alone does not establish reminder
readiness. When any recap uses `trigger=reminder`, also require:

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage reminder
```

This is a configuration/visibility check, not a mail delivery test. Even reminder
preview requires it. Issue #43 documents this limitation without changing Doctor.

A user preference or run parameter has exactly one source: config.

```text
config (canonicals + Profile snapshots, one value)
  -> prompts / workflow name the key, never the value
  -> scripts read the key
  -> tests check the contract (schema, ranges, behavior follows config)
  -> the settings window writes every copy
```

The registry is `scripts/settings/config-rules.json` -> `preferences.items`:
`{ id (dotted path), label, user_facing, files?, consumers[] }`. `files`
defaults to the sole canonical; `consumers` are the prompts / scripts that read
the key.

| Group | Keys |
|-------|------|
| News | `news.count_min` / `count_target` / `count_max`, `news.timeliness.current_hours` / `recent_hours` / `hard_expiry_days`, `news.region_order`, `news.preferred_sources` |
| Deep Reading | `deep_reading.enabled` / `count_min` / `count_target` / `count_max` / `freshness_days` / `dedupe_days` |
| Delivery | `send_if_ready.enabled` (automatic delivery), `email.subject_format` |
| Schedule | `schedule.collector` / `writer_sender` / `supervisor` / `recovery`, `recovery.enabled` (brief only) |
| Recap | `recap.weekly` / `monthly` / `archive`: enabled, trigger, schedule; see `docs/config-settings-v2.md` |
| Run parameters (`user_facing=false`) | `news.initial_query_limit` / `query_limit` / `candidate_limit`, `news.supplement_queries.max_queries`, `news.selection_policy.post_target_lookahead_limit` |

Enforcement:

- `validate-config.ps1`: every registered key exists in each listed file
  (`preference-missing`) with one value (`preference-cross-file`); snapshots
  follow through the existing shared-drift check; ranges / relations are
  ordinary rules (`count_min <= count_target <= count_max`, schedule
  strictly ascending `schedule-order`, search-budget safety line, ...). The
  browser engine evaluates the same per-file rules.
- `tests/test-config-authority.ps1`: registry integrity, every consumer
  names its key, no prompt / contract doc / script restates a production
  value (`key=value`, `key (value)`, prose such as "约 N 条", schedule times),
  in-range changes accepted and out-of-range rejected, and behavior follows
  config end to end.
- The settings engine's `preferenceFiles(id)` makes the window write a
  registered preference to every listed file and all snapshots.

Behavior that follows the switches:

| Key | Effect |
|-----|--------|
| `deep_reading.enabled=false` | Collector skips Deep Reading; the brief keeps the section with `今日未启用深度阅读推荐。` (accepted by the validator, exclusive with a recommendation) |
| `send_if_ready.enabled=false` | `send-if-ready.ps1` exits 3 `DELIVERY_DISABLED_BY_CONFIG` without touching status; stages treat it as a choice; recovery reports `AUTO_SEND_DISABLED` and does not notify |
| `recovery.enabled=false` | `recover-daily-brief.ps1` exits 0 `RECOVERY_DISABLED_BY_CONFIG` before resolving the runtime |
| `schedule.*` | settings run window = `collector` .. whole `recovery` minute; prompts state their stage by key. It declares the external scheduler's times; changing it does not reschedule jobs |
| `email.subject_format` | subject used by `send-if-ready.ps1` and previewed by the window |

`recovery.time` was replaced by `schedule.recovery`; the runtime config's
`email.enabled` (shown by the window, obeyed by nothing) was removed in
favor of `send_if_ready.enabled`; the legacy full config's
`news.preferred_sources` now equals the runtime list the window edits.

Issue #42 converges the old runtime 4-topic and full 6-topic lists onto the full
6-topic library and priority. Topic/query editors use the sole canonical plus
Profile snapshots. See [Config & Settings v2](config-settings-v2.md). `time_budget`, `throttle` and agent assignments are engineering
configuration, not user preferences.

## 6. Entry points: production vs legacy

| Entry | Role |
|-------|------|
| `prompt/collector-runtime.md`, `writer-sender-runtime.md`, `gpt-supervisor-runtime.md`, `recovery-policy.md` | production four-stage chain |
| `prompt/full-run.md` | "one full run" mode for a strong Agent (Phase C); same config, artifacts and gates as the four stages |

All of them read the same registered keys; none states a value of its own.
Legacy entries are labelled as such instead of deleted.

## 7. OS-specific glue and the Windows reference implementation

| Glue | Windows implementation | Elsewhere |
|------|------------------------|-----------|
| runtime location roots | `GetFolderPath(UserProfile / ApplicationData / LocalApplicationData)` | same calls (.NET); legacy scan limited to `~/.config/daily-brief` |
| packaged-app checks | `GetCurrentPackageFullName`, `GetFinalPathNameByHandle` | `not-applicable` |
| launcher | `Daily Brief 设置.cmd` | to be adapted |
| browser | Chrome / Edge app window (`Find-DailyBriefAppBrowser`), else default browser | to be adapted |
| desktop notification | `notify-desktop.ps1` (toast, balloon fallback) | to be adapted |
| scheduler | external Agent platforms; Task Scheduler available | external |

Windows 11 + PowerShell 7.4 is the verified reference. Core files (config,
Profiles, registry, prompts, validators, settings HTML/CSS/JS, Doctor schema)
contain no OS assumption beyond PowerShell 7 itself.

## 8. Product layer (Phase C, PR #41)

- Settings: the window offers exactly the registry's window-editable
  preferences (`engine.windowPreference`: registered, `user_facing`, not
  `window: false`) and writes each through `preferenceFiles` + `linked` paths
  + the existing save chain (staged validation, backup, rollback, SHA guard,
  run window, Profile-safe planning). `news.count_min` /
  `deep_reading.count_min` are `window: false`: the workflow only defines
  their zero value. `tests/settings-ui.test.js` checks that the controls equal
  the registry.
- Environment page: `scripts/settings/doctor-view.js` renders `/api/doctor`
  (`daily-brief/doctor@1`) with the same four status words; overall stays the
  Doctor's (required checks only); optional checks and Agent-tool facts are
  listed separately; every non-ok check offers its `next_step` and a
  copy-to-your-Agent request. The Doctor never gates saving.
- Run modes, schedules and Agent handoff: `docs/deployment-modes.md`
  ("one full run" via `prompt/full-run.md`, four stages via the stage
  prompts; one config for both). Handoff texts are built by
  `scripts/settings/handoff.js` and only copied by the user.
- Non-Windows adaptation requests target exactly the glue in section 7 and
  keep the Core contracts in sections 2-6 unchanged.

Reviewer checklist 的旧 runtime 导出已移除；P0/P1 的唯一 authority 是 `docs/daily-content-policy.md`，不再需要额外 skill file。

# Deployment modes and Agent handoff

How Daily Brief is run every day and how the user hands deployment work to
their own Agent (Issue #37 Phase C). Architecture contracts (machine runtime,
Doctor, config authority, OS glue) are in
`docs/portable-runtime-and-deployment.md`; the Core run contract is
`SKILL.md`.

## 1. Two modes, one Core

Both modes read the same config (one value per preference), follow the same
quality rules, write the same artifacts and pass the same gates:

```text
config/ + Location Profiles           one source of every preference
prompt/collector-runtime.md           collection quality rules
prompt/writer-sender-runtime.md       writing, validator, polish, self-check, delivery
scripts/send-if-ready.ps1             the only formal delivery entry
scripts/recover-daily-brief.ps1       mechanical recovery
evidence/YYYY-MM-DD/ + status JSON    hand-off artifacts between steps
```

The mode only decides **who runs which step, in how many scheduled tasks**.
Neither mode has config keys of its own; switching modes means changing the
scheduled tasks on the Agent platform, nothing in this repository.

| | One full run (strong Agent) | Four stages (low cost / automation) |
|---|---|---|
| Entry | `prompt/full-run.md` at `schedule.collector` | four prompts at `schedule.*` |
| Suits | a capable model that can hold the whole day in one session | cheaper models, strict automation, platforms with short task limits |
| Scheduled tasks | 1 (+ recommended recovery at `schedule.recovery`) | 2 required + recommended Supervisor / Recovery |
| Failure handling | the run stops at a defined state; recovery (and, if deployed, Supervisor) take over | each stage hands over through evidence / status |
| Reference status | supported contract, not yet run in production | the Windows reference deployment |

## 2. Four-stage contract

Collector and Writer/Sender are required; Supervisor and Recovery are recommended optional. Each deployed stage is a separate task with explicit input, output and stop
condition, so a low-cost model never has to infer the overall workflow.

| Stage (time key) | Prompt | Input | Output | Stops when | Validation |
|------------------|--------|-------|--------|------------|------------|
| Collector (`schedule.collector`) | `prompt/collector-runtime.md` | stage context JSON, web | `evidence/YYYY-MM-DD/*.json`, `collector_status` | evidence complete, or budget / throttle stop | evidence schema in `docs/daily-artifact-schema.md` |
| Writer/Sender (`schedule.writer_sender`) | `prompt/writer-sender-runtime.md` | stage context JSON (incl. evidence check), evidence, template | brief file, status, email via `finalize-daily-brief.ps1` → `send-if-ready.ps1` | sent; delivery disabled by config; content gate failed; evidence systematically untrusted (left to Supervisor) | `finalize-daily-brief.ps1` (post-write check, `validate-daily-brief.ps1`, brief vs evidence), P0/P1 self-check |
| Supervisor (`schedule.supervisor`) | `prompt/gpt-supervisor-runtime.md` | status, evidence, brief | no-op, resend, or rescued brief | `email_sent=true`; resend done; one corrective pass done | same gates as Writer/Sender |
| Recovery (`schedule.recovery`) | `prompt/recovery-policy.md` -> `scripts/recover-daily-brief.ps1` | status | resend of approved brief, cleanup, desktop notice | mechanical checks done | script exit codes; `-DryRun` for checks |

The stage prompts reference config keys and never restate values
(`tests/test-config-authority.ps1`). A stage that cannot proceed stops at a
documented state instead of improvising.

## 3. One full run

`prompt/full-run.md` lets one strong Agent run Collector and Writer/Sender in a
single session, using the same rules and producing the same evidence and
status. Recovery at `schedule.recovery` is still recommended (cheap,
mechanical, no model needed beyond running a script); the Supervisor task is
optional. Because the artifacts are identical, a deployment can move between
the modes without touching config or data.

## 4. Schedules

`schedule.*` (HH:mm, config timezone) **declares** when the external scheduler
runs each step; the settings run window (`schedule.collector` through the
whole `schedule.recovery` minute) is derived from it. Changing it in the
settings window does not reschedule anything: the window offers a "sync
schedules" request for the user's Agent, which then updates the tasks on its
platform (converting from the config timezone if the scheduler uses another).

## 5. Agent handoff

The settings window (tab 部署与 Agent, plus buttons in the other tabs)
generates plain-text requests; the user copies them into a conversation with
whatever Agent they use. There is no API call, CLI dispatch, deeplink, session
control or vendor adapter, and the texts name no Agent product.

| Scenario | Where | Context included |
|----------|-------|------------------|
| Adjust complex settings | 日常设置 / 偏好设置 | current preferences, the user's wish |
| Diagnose / fix one Doctor finding | 工程状态, per check | check id / status / state / summary / next step / facts, process context |
| Diagnose the whole environment | 工程状态, 部署与 Agent | every non-ok Doctor check |
| First deployment (either mode) | 部署与 Agent | platform, profile, schedule, chosen mode |
| Sync scheduled tasks after a schedule change | after saving, 部署与 Agent | changed old/new `schedule.*` and `recap.*` (enabled, trigger, schedule), timezone |
| Adapt to a non-Windows / unverified system | 部署与 Agent | platform facts from the Doctor |

Every request carries the same guard rails: read the repository contracts
first; change user preferences only in config, keeping every copy equal; no
config schema or workflow change; no machine paths in shared files and no
secrets anywhere; nothing during the daily run window; obtain authorization
for concrete email, task or deletion changes (do not repeat an authorization
already covering those changes); finish with
`scripts/validate-config.ps1`, `scripts/doctor.ps1` and the relevant tests,
and report what is verified and what is not. Builders live in
`scripts/settings/handoff.js` (tested by `tests/settings-ui.test.js`).

### Scheduler task contract

**Scheduler task is an entry pointer, not a workflow specification.** This
section is the sole authority for the canonical scheduler template. Settings
handoff requests and other docs point here; they do not keep a second copy.

```text
执行 Daily Brief <任务名>。

读取并严格执行：
<absolute-skill-root>\prompt\<canonical-entry>.md

该绝对路径仅用于定位 Daily Brief skill 入口。
运行规则、配置和其他路径均以该入口及其引用的仓库文件为准；
不要在此任务中复制、重定义或猜测这些内容。
```

Substitute only the task name and the absolute canonical entry path. Four-stage
names are Stage 1 Collector, Stage 2 Writer/Sender, Stage 3 Supervisor and
Stage 4 Recovery, with entries from section 2. Full Run uses section 3's entry;
Weekly, Monthly and Archive use section 7's entries. Reminder names must include
`task=weekly`, `task=monthly`, `task=archive` or `task=monthly-maintenance`, each pointing to
`prompt/recap-reminder.md`. Each recap is covered by one entry; eligible Monthly
Recap + Archive reminders may share a single optional monthly-maintenance entry.
All canonical routes are listed in [Prompt routes](../prompt/README.md).
Use the host's path separator; minor platform formatting must not expand the
prompt or change its meaning. Even mechanical Recovery enters its canonical
prompt, which owns the script invocation.

The substituted absolute path is machine-local **bootstrap** state: it locates
the skill entry, and is not runtime/data path authority. Shared source keeps
placeholders only. Other paths and config continue to come from the entry,
canonical config and resolver. Repository-relative references are based on
`skill_root`, never guessed relative to the Agent working directory. See the
[path roles](portable-runtime-and-deployment.md#path-roles).
Do not add an algorithm summary, config values, evidence/status fields,
validation/failure rules, email or data/tool paths to the scheduler prompt.
Schedule/timezone, enabled state, workspace and model/agent assignment belong
to platform task metadata. Rule/config changes need no prompt rewrite;
schedule/trigger changes still require authorized synchronization, and moving
the skill requires updating its bootstrap entry path.

### Deployment and read-back

The deployment Agent reads SKILL, this document and necessary runtime docs to
understand routing and check capabilities. It need not preload every execution
prompt or summarize their contents. A runtime task reads its routed entry and
that entry's explicit dependencies; the scheduler never adds a full SKILL or
deployment-doc pre-read. Existing dependencies inside an entry remain intact.
Maintenance/debug/migration loads further docs only when needed.

1. Verify an absolute `skill_root` containing SKILL and the chosen canonical
   entry. Inspect actual tasks, mode, current config and platform capabilities.
   An Agent workspace may differ from `skill_root`; verify access to the skill
   and its scripts from that workspace. Missing/inaccessible roots are reported,
   not guessed. No launcher, new workspace config key or scheduler adapter is
   required.
2. Show concrete task differences and the substituted canonical minimal prompt.
   Obtain authorization if the proposed changes are not already covered. With
   scheduler control, use the platform's own capabilities to create/update the
   tasks; do not stop at instructions after the changes are authorized. Avoid
   duplicate tasks and preserve the optional-stage choices.
3. Without scheduler control, output the same manual task spec: name, enabled
   state, schedule/timezone, canonical minimal prompt, and workspace/model/agent
   assignment where applicable. Mark actual state unverified. No speculative
   API call or vendor-specific integration is required.
4. After changes, read back actual **task name, enabled state, schedule/timezone
   and task prompt**. Also check **workspace/working directory** and **model/agent
   assignment** where supported. Compare the stored prompt with the substituted
   canonical template: an Agent/platform-expanded workflow prompt fails
   acceptance. Report unavailable fields as unverified; capability gaps do not
   prove success. If a mismatch cannot be corrected within the authorized
   changes, report it rather than declaring deployment complete.

Settings remains text-only. Repository maintenance does not create or modify
real external tasks or send test email. Real multi-model deployment and platform
read-back require a separate authorized validation session.

## 6. Non-Windows adaptation contract

Windows + PowerShell 7 is the only verified platform. For anything else the
adaptation request asks the user's Agent to:

1. detect OS / architecture / shell / PowerShell 7 / browser / scheduler /
   notification / filesystem (home directory, case sensitivity, path
   separators) and run `scripts/doctor.ps1`;
2. list which Core pieces work unchanged (config, Profiles, registry,
   prompts, validators, settings HTML/CSS/JS, Doctor schema, migration
   semantics) and which glue needs adapting (launcher, browser launch,
   desktop notification, scheduler, external tool discovery);
3. adapt only that glue (section 7 of `docs/portable-runtime-and-deployment.md`),
   without changing config schema, preference semantics, status / evidence
   formats or workflow behavior;
4. run the full test suite and the Doctor, and report results;
5. state explicitly which capabilities remain unverified or unavailable on
   that system. The repository does not claim support for a platform until it
   has been verified on a real machine.

## 7. Weekly / Monthly / Archive handoff

The first deployment request is Daily-focused. Review and synchronize long-term
tasks separately through Settings 定期回顾 / 同步定时任务. Config is desired state:
`recap.*.enabled`, `trigger`, `schedule` in canonical timezone. Actual platform
tasks and execution logs must be inspected; unavailable access means unknown.

| Config | Platform entry |
|---|---|
| weekly scheduled | `prompt/weekly-runtime.md` |
| monthly scheduled | `prompt/monthly-recap.md` |
| archive scheduled | `prompt/monthly-archive.md` |
| independent reminder | `prompt/recap-reminder.md` + task weekly/monthly/archive |
| optional combined Monthly + Archive reminder | `prompt/recap-reminder.md` + task monthly-maintenance, only when eligible below |
| disabled | pause/delete its platform entry after authorization; manual runs also exit |

Keep one covering entry per recap. Changing trigger replaces the old entry, never leaves
both a reminder and scheduled execution active. Handoff shows changed old/new
values; unchanged values are not presented as changes. First inspect actual
state, review the concrete changes, then apply when authorized and read back.
Task text references the prompt and config, never duplicates time, timezone,
email, data paths or execution rules. Do not update real schedules as a side
effect of repository maintenance. Settings itself does not perform integration.

Monthly deadline exists only when monthly and archive are enabled and both
scheduled (absence defaults to scheduled), derived as archive time minus 10
minutes; write-time checks remain in the monthly prompt. Reminder/disabled
archive removes it. Archived-month fallback, conflict handling, INDEX refresh,
archive idempotency and ISO-week backfill are execution prompt contracts.

### Optional combined monthly reminder

`task=monthly-maintenance` checks Monthly Recap and Monthly Archive together,
then sends one email with both sections and the next-step order. Usually finish
Monthly Recap before Archive; when both are complete, report 「本月维护已完成，无需操作」.
It never runs either execution entry, creates a second reminder email or changes
the monthly/archive algorithms. Weekly remains independent.

Eligibility uses the existing canonical config only: both monthly/archive must
be enabled, both triggers must explicitly be reminder, and their day_of_month
and time must match in the single config timezone. No new config key or third
schedule is introduced. Missing/invalid values or different schedules keep the
independent plan; never select one time or modify config to make a merge possible.
Independent reminders remain supported even when eligible. Settings handoff
shows mutually exclusive independent/combined task choices, not actual state.

Inspect actual platform schedule/timezone (including timezone conversion and
any extra recurrence constraints), plus supported workspace/model/agent settings.
Recommend/create the optional combined task only when those settings admit an
unambiguous shared deployment and the user chooses/authorizes it. Otherwise keep
the independent plan or report the specific unresolved differences.
For a combined plan, stop/remove the two old monthly/archive reminders; for an
independent plan, stop/remove the combined reminder. Never keep all three active.
If actual state includes a combined reminder but current config is no longer
eligible, show a concrete task diff: retire combined and restore only the entries
required by current enabled/trigger/schedule, after authorization. Config history
does not prove which platform plan was deployed. Automatic execution tasks are
never combined.

At runtime the reminder entry re-reads current config. Ineligible combined tasks
stop before runtime/material checks or sending and report
「平台上的 monthly-maintenance reminder 已与 config 不一致，请同步定时任务」;
they do not modify config or split platform tasks. The runtime algorithm belongs
only to the reminder prompt. The scheduler still uses the one minimal template,
substituting a task name containing task=monthly-maintenance and its skill entry.

For reminder readiness, run `pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage reminder` before preview
or deployment; Doctor's current email check follows Daily auto-send only.
Preview is prompt-level steps 1–4, no sending. Reminder has its own direct email
contract and is not controlled by `send_if_ready.enabled` for formal Daily mail.

## 8. Repository / machine / platform evidence

Repository controls source, schemas, prompts and intended configuration. Machine
authority controls data/tool locations. Platform controls live tasks, executor,
model routing, job ids, enabled state and run logs; produced evidence/status/
brief files establish what work was saved, not necessarily email arrival.
A source update does not prove deployment. A recreated job id alone is not a
failure: compare time, timezone, entry, enabled state and artifacts. Classify
expected runtime drift, stale reference snapshots and true contract mismatches
before considering a change. Historical snapshots remain reference only;
updating them and synchronizing actual tasks are separate explicit actions.

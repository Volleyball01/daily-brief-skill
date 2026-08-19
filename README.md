# daily-brief-skill

HanaAgent daily morning brief skill. This repository defines the prompt, config, template, validator, tests, and reference cron-job design for generating a Chinese morning brief.

The current production workflow uses a four-stage runtime pipeline:

1. 08:00 Collector
2. 08:10 Writer/Sender
3. 08:20 GPT Supervisor
4. 08:30 Mechanical Recovery

Routine daily delivery does not start blocking reviewer subagents. Writer subagents are not used in the four-stage production path unless a future explicit pipeline mode enables them.

## What This Does

- Collects local weather for the locations configured in the active profile (canonical `config/daily-runtime.config.json` `weather.locations[]`).
- Selects verified daily news from reliable final source pages.
- Adds one Deep Reading recommendation when a suitable source is available.
- Validates the Markdown output with a deterministic PowerShell validator.
- Runs one P0/P1 self-check after validator `PASS`.
- Sends only when the validator hard gate passes and the self-check finds no P0/P1 blocker.

## Profiles

Three switchable profiles live under `config/profiles/` (`japan-osaka`, `china-home`, `china-suzhou`), each a complete snapshot of the two canonical configs (`daily-brief.config.json` + `daily-runtime.config.json`). Switch with:

```powershell
pwsh -File .\scripts\switch-profile.ps1 -Profile china-home
```

Run outside the daily 08:00–08:30 window (measured in the active config timezone). `switch-profile.ps1` is a manual, low-frequency operation: never run it concurrently (two simultaneous switches can overwrite each other mid-swap); run one switch at a time and let it finish. Only `profile.*`, `timezone`, `validator_timezone_id`, and `weather.locations[]` differ between profiles; the switch is verified byte-for-byte against the snapshot and rolls back on failure.

Formal delivery requires:

- validator `PASS` (hard gate)
- self-check `PASS` for P0/P1 blockers

Writer subagent invocation (Agent A primary, Agent C fallback) is available only in the optional legacy pipeline mode. The four-stage production path does not use writer subagents; the Writer/Sender stage reads evidence and writes inline.

## Agent Quick Start

### Production four-stage runtime

For production daily execution, use the stage-specific runtime files:

1. `prompt/collector-runtime.md` — 08:00 Collector
2. `prompt/writer-sender-runtime.md` — 08:10 Writer/Sender
3. `prompt/gpt-supervisor-runtime.md` — 08:20 GPT Supervisor (conditional rescue)
4. `prompt/recovery-policy.md` — 08:30 Mechanical Recovery

Shared runtime config:

- `config/daily-runtime.config.json`

Output template:

- `templates/daily-brief.md`

Status updates must use `-PatchJsonFile`. See `scripts/调用方式.md` for invocation contracts.

### Legacy combined runtime

`prompt/daily-runtime.md` is retained only as a legacy combined entry. Do not use it as the production four-stage entrypoint.

### Repository maintenance

If you are maintaining or debugging the repository, read the full design files:

1. `SKILL.md`
2. `config/daily-brief.config.json`
3. `prompt/prompt.md`
4. `scripts/validate-daily-brief.ps1`
5. `scripts/调用方式.md`

## Repository vs Runtime Boundary

This repository is the design and skill-source repository for the daily brief workflow. It maintains the intended contract: `SKILL.md`, prompt files, config, templates, scripts, tests, docs, and reference cron-job design.

It is not the live HanaAgent runtime database. The runtime system controls active cron jobs, job IDs, enabled or disabled state, `nextRunAt` / `lastRunAt`, actor and executor routing, actual model routing, session logs, status cleanup, and email delivery results.

Source-of-truth rules:

- For actual execution, runtime logs and active runtime records win.
- For intended design and workflow contract, repository docs win.
- `设计参考/cron-jobs.json` is a reference snapshot / desired-state example, not proof of what actually ran.
- Job ID differences between the repository reference and runtime logs are not automatically bugs.
- Do not modify live HanaAgent runtime jobs from this repository unless the user explicitly asks for a system-side operation.

Important boundaries:

- `设计参考/cron-jobs.json` is a reference copy only, not the live HanaAgent runtime source of truth.
- Do not modify HanaAgent runtime core code from this repository.
- Do not send email during tests unless the user explicitly asks for a live send.
- Do not commit generated local artifacts such as `diff.diff` or `report.md`.

## Four-Stage Runtime Design

The production runtime is split into four independent stages to prevent
long-context final-write failures and preserve verified evidence:

| Time | Stage | Agent | Prompt File |
|------|-------|-------|-------------|
| 08:00 | Collector | Agent A | `prompt/collector-runtime.md` |
| 08:10 | Writer/Sender | Agent A | `prompt/writer-sender-runtime.md` |
| 08:20 | GPT Supervisor (conditional rescue) | Agent A | `prompt/gpt-supervisor-runtime.md` |
| 08:30 | Mechanical Recovery | Agent B | `prompt/recovery-policy.md` |

The 08:20 GPT Supervisor is intended to be backed by a stronger GPT-class model in live runtime. In this repository, model routing is intentionally not hardcoded; the runtime agent configuration decides whether it uses a full or mini model.

Structured evidence files (`evidence/YYYY-MM-DD/*.json`) are the boundary
between collection and writing. The validator remains the hard gate. The
P0/P1 self-check remains required before delivery.

Weather evidence shape: `evidence/YYYY-MM-DD/weather.json` = `{ "date", "locations": [...] }` — single-location and multi-location profiles use the same structure. The full field contract is in `docs/four-stage-runtime-design.md` (weather.json section).

See `docs/four-stage-runtime-design.md` for full design details.

`prompt/daily-runtime.md` is retained as a legacy combined entry.

## Key Files

- `SKILL.md`: skill contract, delivery gate, review policy, and failure policy.
- `config/daily-brief.config.json`: timezone, paths, evidence, weather/news/deep-reading budgets, validator/email contracts, self-check settings, and compatible reviewer fields.
- `prompt/daily-runtime.md`: legacy 08:00 combined runtime entry (pointing to new four-stage prompts).
- `prompt/collector-runtime.md`: 08:00 Collector stage prompt.
- `prompt/writer-sender-runtime.md`: 08:10 Writer/Sender stage prompt.
- `prompt/gpt-supervisor-runtime.md`: 08:20 conditional GPT Supervisor rescue prompt.
- `config/daily-runtime.config.json`: minimal routine daily runtime config with concrete paths.
- `prompt/prompt.md`: full maintenance/debug prompt for the main controller.
- `prompt/weekly-runtime.md`: short weekly recap runtime entry.
- `templates/daily-brief.md`: Markdown output template.
- `scripts/validate-daily-brief.ps1`: deterministic validator for saved brief files.
- `scripts/update-daily-brief-status.ps1`: routine status JSON patch writer (supports `-PatchJsonFile`).
- `scripts/test-brief-written.ps1`: fast post-write verification guard.
- `scripts/list-weekly-brief-paths.ps1`: weekly recap path resolver with current/archive/missing output.
- `scripts/调用方式.md`: exact validator, email, and status update invocation contracts.
- `docs/four-stage-runtime-design.md`: four-stage pipeline design and evidence schemas.
- `tests/test-daily-brief-optimization.ps1`: local contract and validator tests.
- `tests/test-status-update-contract.ps1`: status update contract tests (PatchJson/PatchJsonFile).
- `tests/test-brief-written.ps1`: post-write verification tests.
- `设计参考/cron-jobs.json`: reference cron-job configuration for design sync only (four-stage reference).

## Self-Check Design

The four-stage pipeline uses Agent A as the 08:00 Collector (Stage 1) and
08:10 Writer/Sender (Stage 2) controller. The 08:20 GPT Supervisor
(Stage 3, conditional rescue) uses Agent A. The 08:30 Mechanical Recovery
(Stage 4) uses Agent B.

- Collector: source collection, page verification, evidence JSON output.
- Writer/Sender: read evidence, write brief, run post-write check,
  validator, P0/P1 self-check, and email delivery. No web search.
- GPT Supervisor: conditional rescue. Only acts when earlier stages
  failed or produced no output. Same gate rules.
- Mechanical Recovery: checks status, re-validates, calls
  send-if-ready.ps1 only when prior content approval exists. No
  generation, no search, no content review.

The self-check covers only P0/P1 issues: date, location, empty
fields/placeholders/failure text, AI process or debug text, obvious
major unsourced judgments, duplicate paragraphs, and severe structural
breakage. It must not run new searches, start subagents, or rewrite
the full brief.

The validator remains the **hard gate**: validator failure always blocks delivery. A failure report is generated when validator fails after the allowed repair attempt or when controller self-check finds P0/P1 issues.

## Validation

Run from this repository root:

```powershell
pwsh -File .\tests\test-status-update-contract.ps1
pwsh -File .\tests\test-brief-written.ps1
pwsh -File .\tests\test-daily-brief-optimization.ps1
pwsh -File .\tests\test-validator-expression-guard.ps1
pwsh -File .\tests\test-weekly-paths.ps1
pwsh -File .\tests\test-knowledge-append.ps1
pwsh -File .\tests\test-knowledge-validate.ps1
git diff --check
```

Expected result:

- each test script prints `PASS`
- `git diff --check` exits successfully

Git may print Windows line-ending warnings; those are not validation failures.

GitHub Actions runs the same PowerShell test suite on pull requests.

## Privacy Note

This repository is intended to remain private. Some files contain local Windows paths and HanaAgent workspace references. No secrets, API keys, passwords, or email credentials should be committed.

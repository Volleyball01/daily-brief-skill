# daily-brief-skill

HanaAgent daily morning brief skill. This repository defines the prompt, config, template, validator, tests, and reference cron-job design for generating a Chinese morning brief.

The current workflow uses Agent A as the permanent 08:00 main controller. Agent A and Agent C serve as writer subagents. Routine daily delivery no longer starts a blocking reviewer subagent.

## What This Does

- Collects local weather for Osaka Prefecture, Yao City.
- Selects verified daily news from reliable final source pages.
- Adds one Deep Reading recommendation when a suitable source is available.
- Validates the Markdown output with a deterministic PowerShell validator.
- Runs one P0/P1 self-check after validator `PASS`.
- Sends only when the validator hard gate passes and the self-check finds no P0/P1 blocker.

Formal delivery requires:

- validator `PASS` (hard gate)
- self-check `PASS` for P0/P1 blockers

The controller may invoke Agent A as primary writer and Agent C as fallback writer (each at most once, zero retry). If both external writers fail, the controller enters self-writing mode.

## Agent Quick Start

If you are doing routine 08:00 daily execution, use the runtime entry files:

1. `prompt/daily-runtime.md`
2. `config/daily-runtime.config.json`
3. `templates/daily-brief.md`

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

## Key Files

- `SKILL.md`: skill contract, delivery gate, review policy, and failure policy.
- `config/daily-brief.config.json`: timezone, paths, weather/news/deep-reading budgets, validator/email contracts, self-check settings, and compatible reviewer fields.
- `prompt/daily-runtime.md`: short routine 08:00 daily runtime entry.
- `config/daily-runtime.config.json`: minimal routine daily runtime config with concrete paths.
- `prompt/prompt.md`: full maintenance/debug prompt for the main controller.
- `prompt/weekly-runtime.md`: short weekly recap runtime entry.
- `templates/daily-brief.md`: Markdown output template.
- `scripts/validate-daily-brief.ps1`: deterministic validator for saved brief files.
- `scripts/update-daily-brief-status.ps1`: routine status JSON patch writer.
- `scripts/list-weekly-brief-paths.ps1`: weekly recap path resolver with current/archive/missing output.
- `scripts/调用方式.md`: exact validator and email invocation contracts.
- `tests/test-daily-brief-optimization.ps1`: local contract and validator tests.
- `设计参考/cron-jobs.json`: reference cron-job configuration for design sync only.

## Self-Check Design

The 08:00 main controller is:

- agent: `agent-a`
- role: permanent controller

The controller manages the full pipeline: source collection, verified source bundle preparation, writer subagent invocation (Agent A primary, Agent C fallback), writer output sanity check, validator, P0/P1 self-check, and email delivery. External writer subagents are invoked at most once each with zero retry.

The routine sending path does not start a reviewer subagent. The `reviewer_status` field remains for compatibility and should be written as `SKIPPED` during routine runs. Content self-check result belongs to `self_check_status`.

The self-check covers only P0/P1 issues: date, location, empty fields/placeholders/failure text, AI process or debug text, obvious major unsourced judgments, duplicate paragraphs, and severe structural breakage. It must not run new searches, start subagents, or rewrite the full brief.

The validator remains the **hard gate**: validator failure always blocks delivery. A failure report is generated when validator fails after the allowed repair attempt or when controller self-check finds P0/P1 issues.

## Validation

Run from this repository root:

```powershell
pwsh -File .\tests\test-daily-brief-optimization.ps1
git diff --check
```

Expected result:

- test script prints `PASS`
- `git diff --check` exits successfully

Git may print Windows line-ending warnings; those are not validation failures.

## Privacy Note

This repository is intended to remain private. Some files contain local Windows paths and HanaAgent workspace references. No secrets, API keys, passwords, or email credentials should be committed.

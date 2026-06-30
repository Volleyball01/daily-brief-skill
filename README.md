# daily-brief-skill

HanaAgent daily morning brief skill. This repository defines the prompt, config, template, validator, tests, and reference cron-job design for generating a Chinese morning brief.

The current workflow uses MiniMax M2.7 as the permanent 08:00 main controller. GLM-5.1 and Qwen 3.6 Plus serve as writer subagents. Routine daily delivery no longer starts a blocking reviewer subagent.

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

The controller may invoke GLM-5.1 as primary writer and Qwen 3.6 Plus as fallback writer (each at most once, zero retry). If both external writers fail, the controller enters self-writing mode.

## Agent Quick Start

If you are an agent working in this repository, read these files first, in this order:

1. `SKILL.md`
2. `config/daily-brief.config.json`
3. `prompt/prompt.md`
4. `templates/daily-brief.md`
5. `scripts/validate-daily-brief.ps1`
6. `scripts/调用方式.md`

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
- `prompt/prompt.md`: cron prompt used by the M2.7 controller.
- `templates/daily-brief.md`: Markdown output template.
- `scripts/validate-daily-brief.ps1`: deterministic validator for saved brief files.
- `scripts/调用方式.md`: exact validator and email invocation contracts.
- `tests/test-daily-brief-optimization.ps1`: local contract and validator tests.
- `设计参考/cron-jobs.json`: reference cron-job configuration for design sync only.

## Self-Check Design

The 08:00 main controller is:

- agent: `minimax`
- model: `minimaxai/minimax-m2.7`
- role: permanent controller

The controller manages the full pipeline: source collection, verified source bundle preparation, writer subagent invocation (GLM-5.1 primary, Qwen 3.6 Plus fallback), writer output sanity check, validator, P0/P1 self-check, and email delivery. External writer subagents are invoked at most once each with zero retry.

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

# daily-brief-skill

HanaAgent daily morning brief skill. This repository defines the prompt, config, template, validator, tests, and reference cron-job design for generating a Chinese morning brief.

The current workflow keeps agent-a / GLM-5.1 as the main cron controller and requires minimax / MiniMax M2.7 as a reviewer before formal delivery.

## What This Does

- Collects local weather for Osaka Prefecture, Yao City.
- Selects verified daily news from reliable final source pages.
- Adds one Deep Reading recommendation when a suitable source is available.
- Validates the Markdown output with a deterministic PowerShell validator.
- Requires a MiniMax reviewer gate before sending the formal email.

Formal delivery requires both:

- validator `PASS`
- MiniMax reviewer `PASS`

Agent A self-review is allowed only as diagnostics. It must not replace the MiniMax reviewer gate.

## Agent Quick Start

If you are an agent working in this repository, read these files first, in this order:

1. `SKILL.md`
2. `config/daily-brief.config.json`
3. `prompt/prompt.md`
4. `templates/daily-brief.md`
5. `scripts/validate-daily-brief.ps1`
6. `scripts/调用方式.md`

Important boundaries:

- `设计参考/cron-jobs.json` is a reference copy only. It is not guaranteed to be the live HanaAgent runtime cron config.
- Do not modify HanaAgent runtime core code from this repository.
- Do not send email during tests unless the user explicitly asks for a live send.
- Do not commit generated local artifacts such as `diff.diff` or `report.md`.

## Key Files

- `SKILL.md`: skill contract, delivery gate, review policy, and failure policy.
- `config/daily-brief.config.json`: timezone, paths, weather/news/deep-reading budgets, validator/email contracts, and reviewer settings.
- `prompt/prompt.md`: cron prompt used by the agent-a controller.
- `templates/daily-brief.md`: Markdown output template.
- `scripts/validate-daily-brief.ps1`: deterministic validator for saved brief files.
- `scripts/调用方式.md`: exact validator and email invocation contracts.
- `tests/test-daily-brief-optimization.ps1`: local contract and validator tests.
- `设计参考/cron-jobs.json`: reference cron-job configuration for design sync only.

## Reviewer Design

The required reviewer is:

- agent: `minimax`
- model: `minimaxai/minimax-m2.7`
- role: `Agent B`

The reviewer must use the configured audit skill paths:

- `daily-brief-auditor`: primary morning-brief audit guide.
- `source-quality-auditor`: claim-source alignment and hallucination-risk checks.

If the reviewer is unavailable, times out, returns `FAIL`, or still does not return `PASS` after the allowed FIX rounds, the formal brief must not be sent. A failure report should be generated instead.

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

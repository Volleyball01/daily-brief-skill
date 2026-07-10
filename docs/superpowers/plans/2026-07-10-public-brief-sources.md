# Public Brief Sources Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove the reader-facing self-check appendix while retaining weather links, source evidence, and all delivery gates.

**Architecture:** The final Markdown becomes a reader-facing document only. Evidence JSON and status fields remain the internal audit layer; PowerShell checks validate the streamlined public structure without coupling it to internal evidence display.

**Tech Stack:** Markdown, PowerShell 7, JSON, GitHub Actions.

## Global Constraints

- Do not edit the live cron JSON, four-stage schedule, model routing, email command, or status schema.
- Keep the P0/P1 self-check and `validator_pass_controller_self_check_pass` delivery contract unchanged.
- Preserve named Markdown links for every news item and Deep Reading recommendation.
- Save edited Markdown and PowerShell files as UTF-8 without BOM.

---

### Task 1: Change public-output validation contract

**Files:**
- Modify: `tests/test-brief-written.ps1`
- Modify: `scripts/test-brief-written.ps1`
- Modify: `scripts/validate-daily-brief.ps1`

**Interfaces:**
- Consumes: A saved final brief path and expected JST date.
- Produces: `PASS` only when reader-facing required sections and link requirements are valid; does not require `## 🔍 自检`.

- [ ] **Step 1: Write the failing test**

Replace the existing missing-self-check failure fixture with a valid fixture that ends after `## 💬 今日寄语`; assert that `scripts/test-brief-written.ps1` returns `PASS`.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tests\test-brief-written.ps1`

Expected: the no-self-check fixture fails because `scripts/test-brief-written.ps1` still requires `## 🔍 自检`.

- [ ] **Step 3: Write minimal implementation**

Remove `## 🔍 自检` from the post-write required headings and validator required headings. Keep all public-body checks, news Markdown-link checks, Deep Reading source checks, date checks, and placeholder checks intact. Make self-check-specific diagnostics conditional only when a legacy brief contains that heading.

- [ ] **Step 4: Run focused tests to verify they pass**

Run: `pwsh -NoProfile -File .\tests\test-brief-written.ps1; pwsh -NoProfile -File .\tests\test-validator-expression-guard.ps1`

Expected: both scripts print `PASS`.

- [ ] **Step 5: Commit**

```powershell
git add tests/test-brief-written.ps1 scripts/test-brief-written.ps1 scripts/validate-daily-brief.ps1
git commit -m "test: allow streamlined public briefs"
```

### Task 2: Update template and content contracts

**Files:**
- Modify: `templates/daily-brief.md`
- Modify: `prompt/writer-sender-runtime.md`
- Modify: `prompt/gpt-supervisor-runtime.md`
- Modify: `docs/brief-style-policy.md`
- Test: `tests/test-daily-brief-optimization.ps1`

**Interfaces:**
- Consumes: verified weather/news/Deep Reading evidence.
- Produces: a public brief with weather source links, inline news/Deep Reading links, and an internal-only P0/P1 gate.

- [ ] **Step 1: Write the failing test**

Add assertions that the template contains `- 来源：[来源名](链接)`, does not contain `## 🔍 自检`, and that the writer and Supervisor prompts distinguish reader-facing sources from the invisible P0/P1 self-check.

- [ ] **Step 2: Run test to verify it fails**

Run: `pwsh -NoProfile -File .\tests\test-daily-brief-optimization.ps1`

Expected: the new assertions fail because the template and prompts still require the public self-check appendix.

- [ ] **Step 3: Write minimal implementation**

Remove the public self-check appendix from the template. Add one weather-source line. In Writer and Supervisor prompts, state that the final brief must not include verification tables, raw URLs, `YES` markers, or `## 🔍 自检`; retain the invisible P0/P1 gate. In the style policy, permit clause reordering and repetition removal inside one item, then add the event-then-relevance and natural-Chinese editorial rules.

- [ ] **Step 4: Run focused tests to verify they pass**

Run: `pwsh -NoProfile -File .\tests\test-daily-brief-optimization.ps1`

Expected: `PASS`.

- [ ] **Step 5: Commit**

```powershell
git add templates/daily-brief.md prompt/writer-sender-runtime.md prompt/gpt-supervisor-runtime.md docs/brief-style-policy.md tests/test-daily-brief-optimization.ps1
git commit -m "feat: streamline public brief sources"
```

### Task 3: Full verification and review

**Files:**
- Verify: all files from Tasks 1–2

- [ ] **Step 1: Run the full validation suite**

Run:

```powershell
pwsh -NoProfile -File .\tests\test-status-update-contract.ps1
pwsh -NoProfile -File .\tests\test-brief-written.ps1
pwsh -NoProfile -File .\tests\test-daily-brief-optimization.ps1
pwsh -NoProfile -File .\tests\test-validator-expression-guard.ps1
git diff --check origin/main...HEAD
```

Expected: every PowerShell script prints `PASS`; `git diff --check` exits 0.

- [ ] **Step 2: Inspect the final diff**

Run: `git diff --check origin/main...HEAD; git diff --stat origin/main...HEAD; git status --short --branch`

Expected: only the scoped source-presentation, prompt, test, style-policy, specification, and plan files are changed.

- [ ] **Step 3: Request code review**

Provide a reviewer with the design, `origin/main` base SHA, current HEAD SHA, and the requirement that no delivery-gate behavior changed.

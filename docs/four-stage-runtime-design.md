# Four-Stage Runtime Design

## Overview

The daily-brief runtime is split into four independent stages to reduce the
risk of long-context final-write failures and to preserve verified evidence
before writing.

```text
schedule.collector      Collector
  → schedule.writer_sender Writer/Sender
  → schedule.supervisor    GPT Supervisor (conditional rescue)
  → schedule.recovery      Mechanical Recovery
```

Stage times, counts, budgets and timeliness windows are config values
(`schedule.*`, `news.*`, `deep_reading.*`; registry in
`scripts/settings/config-rules.json` `preferences`). This document names the
keys; config holds the values.

Each stage is an independent cron job. Stages pass structured intermediate
artifacts (evidence JSON files) rather than accumulating context in a single
long session.

---

## Stage 1: Collector (`schedule.collector`)

### Purpose
Collect weather, news, and Deep Reading from the web. Open final source
pages. Produce structured evidence JSON files for downstream stages.

### Inputs
- `config/daily-brief.config.json`

### Outputs
- `evidence/YYYY-MM-DD/weather.json`
- `evidence/YYYY-MM-DD/news.json`
- `evidence/YYYY-MM-DD/deep_reading.json`
- `evidence/YYYY-MM-DD/sources.json`
- `evidence/YYYY-MM-DD/collector-status.json`
- Status update: sets `collector_status=DONE`, `evidence_written=true`

### Execution priority
1. Initialize and determine a single date in the configured timezone (config `timezone`).
2. Weather collection — open final source pages, record evidence.
3. News discovery and verification — search, open, verify candidates.
4. Atomically write the complete consumable evidence set (all 4 files):
   - `weather.json`
   - `news.json`
   - `deep_reading.json` (initial `item=null`)
   - `sources.json` (initial `deep_reading_sources=[]`)
5. Set `evidence_written=true` only after all 4 files are successfully written.
6. Deep Reading — optional, bounded search.
7. If a qualified Deep Reading item is found:
   - Safely overwrite `deep_reading.json` (per atomic write contract);
   - Safely overwrite `sources.json` with populated `deep_reading_sources`.
8. If Deep Reading fails, finds nothing, or times out:
   - Keep `item=null`;
   - Keep `deep_reading_sources=[]`;
   - Do not modify already-written files.
9. Write `collector-status.json`, set `collector_status=DONE`.

Writer/Sender can read the complete 4-file evidence set even if Deep Reading has not yet completed. Deep Reading is an optional enhancement, not a prerequisite for evidence handoff.

### News search and selection flow

Stage 1 Collector runs the following internal selection flow (does not change evidence file schemas):

```text
multilingual discovery (ja/zh/en, 1 query each)
→ candidate clustering (event-level dedup)
→ pre-verification rough sort (low-confidence signals only)
→ conditional supplement queries (up to news.supplement_queries.max_queries, only when triggered)
→ sequential verification (open final pages one by one)
→ post-verification formal ranking (verified facts only)
→ limited lookahead after count_target (up to post_target_lookahead_limit more candidates)
→ replacement of lowest-ranked selection (default)
→ exceptional expansion up to count_max (only for independent exceptional events)
```

### Search budgets
- `news.initial_query_limit` (one per language)
- `news.query_limit` (total, including supplements)
- `news.candidate_limit`
- Budget safety: `initial_query_limit + supplement_queries.max_queries <= query_limit - 2` (at least 2 queries reserved for source replacement or verification recovery)

### Selection policy
- `preverify_sort=true`: rough sort before opening pages, using only low-confidence signals
- `postverify_rerank=true`: formal ranking after page verification
- `post_target_lookahead_limit`: verify up to that many more candidates after reaching `count_target`
- `better_candidate_action=replace_lowest_ranked`: replace, not append
- Expansion requires verified exceptional independent event; `region_gap` alone is insufficient

### Timeliness
- Use `latest_substantive_update_at` rather than publication date
- `current`: substantive update within `timeliness.current_hours`
- `recent`: substantive update within `timeliness.recent_hours` (lower priority than current)
- `stale`: no substantive update beyond `recent_hours` (not selected)
- `hard_expired`: no substantive update in `hard_expiry_days` without new major progress (excluded)
- A page published today that only recaps old events is not automatically `current`

### Soft stop
Once approximately `count_target` verified news items satisfy all quality conditions (after lookahead and replacement), stop searching. Search budgets are ceilings, not quotas. Do not exhaust the budget looking for marginally better candidates. Fewer verified items are acceptable.

### Allowed actions
- Web search (bounded by configured budgets)
- Web fetch (open and verify final source pages)
- Write evidence JSON files
- Call `update-daily-brief-status.ps1` with `-PatchJsonFile`

### Forbidden actions
- Write the final Markdown brief
- Run the full validator on a non-existent brief
- Send email
- Decide `delivery_allowed`
- Start reviewer subagent
- Fabricate evidence when collection fails

### Failure behavior

Three distinct failure cases must be distinguished:

#### Case A: Core 4-file evidence set write fails

e.g. weather/news evidence cannot be generated, any single core JSON write fails, JSON validation fails, or the 4-file set is incomplete.

- `evidence_written=false`
- `collector_status=FAIL`
- Writer/Sender must NOT be told evidence is usable.

#### Case B: Core evidence set succeeds, Deep Reading fails or finds nothing

Deep Reading failure is non-fatal and does not trigger overall Collector failure.

- `evidence_written=true`
- `deep_reading.json.item=null`
- `sources.json.deep_reading_sources=[]`
- `collector_status=DONE`

#### Case C: Process interrupted after core set write, before status update

e.g. process crash or timeout after step 5 but before step 9.

- Core evidence files already exist and pass JSON validation — they must NOT be described as unwritten.
- Status file may be incomplete or missing.
- Writer/Supervisor may decide whether to proceed based on existing valid evidence.
- Do not delete or corrupt the already-written 4-file set.

#### Other failure scenarios

- If weather fails: record partial evidence, continue with news and DR
- If news collection fails completely: record empty items, do not fabricate
- On 429 rate limit: follow existing throttle/degrade policy

---

## Stage 2: Writer/Sender (`schedule.writer_sender`)

### Purpose
Read structured evidence from Stage 1. Generate the final Markdown daily
brief. Run post-write check, validator, and P0/P1 self-check. Send only
when all gates pass. Perform **one bounded local repair pass** when
evidence has local defects (single-item URL / source / time / supporting
fact issues); escalate to Stage 3 when evidence is systematically
untrustworthy.

### Inputs
- `config/daily-brief.config.json`
- `templates/daily-brief.md`
- `evidence/YYYY-MM-DD/*.json` (from Collector)

### Outputs
- `YYYY-MM/YYYY-MM-DD-早间简报.md` (final brief)
- Status update: sets `brief_written`, `validator_status`, `self_check_status`,
  `gate_status`, `delivery_allowed`, `email_sent` (the last one is set by
  `send-if-ready.ps1`, not by the model)

### Allowed actions
- Read evidence JSON files
- Generate Markdown brief from evidence only
- **Bounded local repair** (before writing, when local defects are found):
  reopen the item's existing source page; one targeted search per defective
  item to locate the correct URL / source / time; fix single-item `url` /
  `source_name` / `published_at` / `supporting_fact`; delete an item that
  cannot be verified; replace one clearly broken candidate; keep `sources.json`
  consistent with `news.json`. One repair pass overall; total work stays far
  below a full collection run. No new research topics.
- Run `scripts/test-brief-written.ps1` (post-write check)
- Run `scripts/validate-daily-brief.ps1`
- Perform one P0/P1 controller self-check (no new search, no subagents)
- Persist the full `SENDABLE` status, then call `scripts/send-if-ready.ps1`
  (single formal delivery entry shared by Stages 2/3/4)
- Call `update-daily-brief-status.ps1` with `-PatchJsonFile`

### Forbidden actions
- Perform broad / non-targeted web search (only the bounded repair search above)
- Re-fetch sources unless the item is judged a local defect
- Start reviewer subagent
- Send when validator or self-check fails
- Call `runtime.email.command` / `notify_email.ps1` directly for the formal brief
- Create extra reports on success
- Keep repairing when evidence looks systematically untrusted (stop and escalate)

### Failure behavior
- If evidence is missing: one short readiness recheck when Collector still
  looks in progress; otherwise set `writer_status=BLOCKED`, leave
  `delivery_allowed=false`, let GPT Supervisor decide
- If evidence is systematically untrustworthy (most items unverifiable,
  provenance confusion, sources/news mismatch, full re-discovery needed):
  stop repairing, record findings in status, escalate to GPT Supervisor
- If validator fails after one repair attempt: block delivery, write
  `YYYY-MM-DD-早间简报-故障报告.md`
- If self-check finds P0/P1 issue: block delivery, write fault report
- If the send layer fails (script/tool approval/SMTP/network): keep the file,
  do not retry in this stage; keep `gate_status=SENDABLE`,
  `delivery_allowed=true`, `email_sent=false` and record `error` so a later
  stage can resend

---

## Stage 3: GPT Supervisor (`schedule.supervisor`)

### Purpose
Final strong-model rescue supervisor (full rescue authority). This is NOT a
second default main task. It first judges whether the day already succeeded:
`email_sent=true` → exit with no action; content already approved
(`gate_status=SENDABLE` + `delivery_allowed=true` + `email_sent=false`) →
call `send-if-ready.ps1` once (not a no-op). Only unfinished, failed, or
untrusted artifacts enter rescue, where Stage 3 restores the day without
lowering fact reliability or delivery safety.

### Inputs
- Status JSON (from status root)
- Evidence JSON files (if Collector produced any)
- `config/daily-brief.config.json`

### Outputs
- Same as Writer/Sender (brief, patch files)
- Status update: sets `supervisor_status`, `supervisor_action`

### Start / no-op conditions

```text
1. email_sent=true:
   exit. No search, no modification, no rewrite, no resend.

2. gate_status=SENDABLE + delivery_allowed=true + email_sent=false:
   content is approved. Do not re-research or rewrite.
   Call send-if-ready.ps1 once. If transport still fails, keep SENDABLE /
   delivery_allowed=true / email_sent=false and leave for Stage 4.
   This is NOT a no-op.

3. Anything else (unfinished / BLOCKED / PENDING / untrusted artifacts):
   enter rescue. Judge by actual files and evidence, not just status strings.
   PENDING with missing output beyond the expected window counts as
   unfinished; a missing/empty/invalid status file with missing evidence or
   brief also counts as unfinished.
```

### Full rescue authority

In rescue, Stage 3 may: search new reliable sources; open and re-verify
existing sources; fix, delete, replace, or rebuild evidence; re-collect
weather / news / Deep Reading; override Stage 1 / Stage 2 judgments; modify
or fully rewrite the unsent brief; run a full Collector + Writer rebuild
when evidence is missing or broadly untrusted; restore recoverable
PENDING / BLOCKED states; and, after all gates pass again, restore
`SENDABLE`. Full rebuild is an ordinary rescue scope — no special
permission is needed.

### Rescue quality rules

- Choose the smallest safe repair scope that restores a trustworthy result:
  local problems → local fix; broad contamination → rebuild. Never keep
  suspect facts just to reuse existing content.
- Any rebuild / re-collection / rewrite follows the normal quality rules in
  `prompt/collector-runtime.md` and `prompt/writer-sender-runtime.md`:
  1. **Full Collector duties**: tri-lingual first round (ja/zh/en, all three
     languages), normal `count_target`, budget ceilings, conditional
     supplement queries, rough sort, sequential verification, formal
     ranking, lookahead, replacement, soft stop, and an actual Deep Reading
     attempt.
  2. **Completeness gate** before writing: record `discovery_languages_attempted` /
     `news_verified_count` / `deep_reading_attempted` / `stop_reason` (plus
     existing `rate_limit_events` / `degraded_mode`) to `collector-status.json`
     or `supervisor_action`. Fewer than `count_target` is allowed only when
     normal rules genuinely could not produce more reliable content — never
     because "this is a rescue".
  3. **Full Writer duties**: generate brief from evidence, post-write check,
     validator, Mandatory Chinese Polish Pass, P0/P1 self-check.
  4. **Brief-vs-Evidence gate**: selected evidence items should appear in the
     brief; dropping items without a reason is a violation; a valid Deep
     Reading `item` must be included; "今日暂无合适的深度阅读推荐" only when
     `item=null`.
  5. **No invented time budget**: "rescue" / the `schedule.supervisor` time is never a cutoff; only
     an explicitly enabled `time_budget.active_profile` with concrete cutoff
     fields can degrade collection. The runtime config defines no
     `time_budget`; treat it as no time limit and run the full contract.
- Gate loop: normal rescue, then at most one corrective rescue pass; if the
  second full Gate still fails, persist `supervisor_status=FAIL`,
  `manual_review_required=true`, `gate_status=BLOCKED`, `delivery_allowed=false`,
  and record the failure in `supervisor_action` / `blocked_reason`; no send.
  P0/P1 self-check is a check phase only; after finding a repairable
  issue, exit the check phase, return to rescue / repair (search and modify
  rights restored), then run the full Gate again. No mechanical URL/search/
  rewrite counters.

### Delivery

- Persist the full `SENDABLE` status, then call `send-if-ready.ps1`
  (single formal delivery entry for Stages 2/3/4). A successful rescue must
  clear the failed-state residue: `manual_review_required=false`,
  `supervisor_status=PASS`, `supervisor_action` updated; `blocked_reason` /
  `error` cleared as current-state diagnostics, `blocked_at` kept as history.
- `manual_review_required=true` → send-if-ready refuses to send.
- Never `runtime.email.command` / `notify_email.ps1` directly.

### Artifact protection

- Sent (`email_sent=true`): never overwrite.
- Approved but unsent (`SENDABLE` + `delivery_allowed=true`): do not rewrite
  by default; if new facts or source problems appear, revoke the approval
  first, repair, then re-gate.
- Repairable artifacts (unsent briefs in `PENDING` / `BLOCKED` / validator
  FAIL / self-check FAIL): may be modified or fully overwritten.

### Forbidden actions
- Blindly repeat the full workflow every day
- Send if `email_sent=true`
- Bypass validator or self-check
- Overwrite an already-sent brief
- Convert itself into the primary daily workflow
- Reduce news, skip Deep Reading, skip the tri-lingual first round, or stop
  early because of "rescue" / time pressure
- Call `runtime.email.command` / `notify_email.ps1` directly for the formal
  brief
- Reset `delivery_allowed` to `false` on transport/tool failure (keep
  SENDABLE and record `error` instead)
- Start reviewer / writer subagents

---

## Stage 4: Mechanical Recovery + Success Cleanup (`schedule.recovery`)

### Purpose
Mechanical recovery + success cleanup. Checks status, re-validates existing
brief files, calls `send-if-ready.ps1` only when status is already SENDABLE,
notifies on failure. On successful delivery, cleans up same-day intermediate
artifacts.

### Inputs
- Status JSON
- Brief file (if it exists)

### Outputs
- Status cleanup (delete on success)
- Same-day intermediate artifact cleanup (evidence, patch files, temp files)
- Desktop notification (on failure)
- `send-if-ready` call (only when prior content approval exists)

### Allowed actions
- Check status files
- Re-validate existing brief files
- Call `send-if-ready.ps1` only when gate_status=SENDABLE and
  delivery_allowed=true
- Delete status on successful send
- Keep status + notify on failure
- On successful delivery: clean same-day evidence, patch files, and
  temporary drafts (delete status last)

### Success cleanup conditions
Success cleanup is allowed only when all conditions are true:
- `brief_written=true`
- `validator_status=PASS`
- `self_check_status=PASS`
- `gate_status=SENDABLE`
- `delivery_allowed=true`
- `email_sent=true`
- Final brief file exists
- Final brief re-validates as PASS
- No manual review flag is present

### Success cleanup order
1. Re-validate final brief
2. Remove same-day evidence directory
3. Remove same-day patch files and temporary drafts
4. Remove same-day recovered candidates only if no manual review is required
5. Delete status file last

### Forbidden actions
- Regenerate content
- Re-search sources
- Perform content P0/P1 review
- Infer approval from validator alone
- Rewrite the brief
- Auto-send without prior content approval
- Clean evidence on failed or ambiguous runs
- Delete final briefs, fault reports, logs, reconstruction reports,
  knowledge indexes, weekly/monthly outputs, or files from other dates

---

## Evidence File Schemas

### weather.json

Unified single/multi-location schema. One entry per location in config
`weather.locations[]` (same structure regardless of location count):

```json
{
  "date": "2026-08-17",
  "locations": [
    {
      "location": "上海市浦东新区",
      "display_area": "上海·浦东",
      "role": "self",
      "weather": "晴转多云",
      "high_temp": 35.0,
      "low_temp": 27.0,
      "precipitation": "午后 40% → 夜间 20%",
      "warning": "无发布中的气象预警",
      "umbrella_advice": "午后出门建议带伞",
      "sources": [
        {
          "name": "中国天气网",
          "url": "https://www.weather.com.cn/...",
          "supporting_fact": "17日 最高35.0℃/最低27.0℃"
        }
      ]
    },
    {
      "location": "浙江省杭州市滨江区",
      "display_area": "杭州·西兴",
      "role": "other",
      "weather": "多云",
      "high_temp": 33.0,
      "low_temp": 26.0,
      "precipitation": "午后 30%",
      "warning": "无发布中的气象预警",
      "umbrella_advice": "无需带伞",
      "sources": [
        {
          "name": "中国天气网",
          "url": "https://www.weather.com.cn/...",
          "supporting_fact": "17日 最高33.0℃/最低26.0℃"
        }
      ]
    }
  ]
}
```

### news.json

```json
{
  "date": "2026-07-07",
  "items": [
    {
      "title": "新闻标题",
      "summary": "一句话摘要",
      "source_name": "Reuters",
      "url": "https://reuters.com/...",
      "published_at": "2026-07-07T03:00:00Z",
      "region": "日本",
      "supporting_fact": "正文关键事实",
      "verified": "YES"
    }
  ]
}
```

### deep_reading.json

```json
{
  "date": "2026-07-07",
  "item": {
    "title": "推荐标题",
    "source_name": "The Conversation",
    "url": "https://theconversation.com/...",
    "published_at": "2026-07-05",
    "article_type": "政策分析",
    "reason": "用可靠调查数据解释一项长期社会变化",
    "use_case": "公共政策与科技社会影响学习",
    "verified": "YES"
  }
}
```

When weather and news are completed before Deep Reading, the initial evidence set is written with:

```json
{
  "date": "2026-07-07",
  "item": null
}
```

As a placeholder. If Deep Reading succeeds later, this file is atomically replaced with a populated version. If it fails or times out, `item: null` remains — this is a valid outcome and does not block Writer/Sender.

### sources.json

Early evidence set writing (`deep_reading_sources: []`):

```json
{
  "weather_sources": [...],
  "news_sources": [...],
  "deep_reading_sources": []
}
```

When Deep Reading completes later, `sources.json` is atomically updated with populated `deep_reading_sources`.

`weather_sources[]` aggregates weather sources for all locations of the day
(cross-location rollup, audit only, not rendered into the brief body).

### collector-status.json

```json
{
  "collector_status": "DONE",
  "weather_collected": true,
  "news_collected": true,
  "deep_reading_collected": true,
  "sources_verified": 6,
  "sources_attempted": 8,
  "rate_limit_events": 0,
  "degraded_mode": false,
  "completed_at": "2026-07-07T08:01:52+09:00"
}
```

Optional completeness fields (all optional, backward compatible; used by the
Stage 3 completeness gate and audits):

```json
{
  "discovery_languages_attempted": ["ja", "zh", "en"],
  "news_verified_count": 4,
  "deep_reading_attempted": true,
  "stop_reason": "count_target_reached"
}
```

- `discovery_languages_attempted`: languages whose first-round query actually
  executed; normally `["ja","zh","en"]`, missing languages are recorded
  honestly when the search tool failed.
- `news_verified_count`: number of finally ranked verified news items.
- `deep_reading_attempted`: whether Deep Reading search was actually attempted.
- `stop_reason`: e.g. `count_target_reached` / `insufficient_reliable_sources`
  / `rate_limit_degraded` / `candidate_exhausted` / `deep_reading_not_attempted`.

---

## Status Fields

Full schema and field semantics are in the Status Schema section below; no independent status definition is maintained here.

## Gate Flow

```text
Collector → evidence written
    ↓
Writer/Sender → (bounded local repair if local defects) → post-write check
    → validator PASS → P0/P1 self-check PASS
    → persist SENDABLE status → send-if-ready.ps1 (single formal delivery entry)
    ↓ (if Writer fails / brief missing / evidence untrusted)
Supervisor → judge success first → rescue (full authority: re-verify, fix/
    rebuild evidence, rewrite brief, full rebuild if needed) → same gates
    → at most one corrective pass → persist SENDABLE status → send-if-ready.ps1
    ↓ (if still not sendable)
BLOCKED + manual_review_required=true → no send
Recovery → mechanical checks → notify or send-if-ready.ps1 (resend path)
```

The validator remains the **hard gate**. No email is sent without
validator PASS. Stages 2/3/4 deliver exclusively through
`send-if-ready.ps1`; no stage calls `runtime.email.command` directly for
the formal brief.

## Shared artifact field reference

### Evidence

Evidence JSON files are the structured intermediate artifact between
collection (Stage 1) and writing (Stage 2). They live in:

```text
evidence/YYYY-MM-DD/
  weather.json
  news.json
  deep_reading.json
  sources.json
  collector-status.json
```

Evidence is written by Collector, read by Writer/Sender and Supervisor.
It is not embedded in the status JSON. See `docs/four-stage-runtime-design.md`
for complete schemas.

### Status Schema

```json
{
  "date": "yyyy-MM-dd",
  "run_started": true,
  "brief_written": false,
  "brief_path": "",
  "validator_status": "PENDING",
  "reviewer_status": "PENDING",
  "reviewer_detail": "",
  "self_check_status": "SKIPPED",
  "gate_status": "PENDING",
  "delivery_allowed": false,
  "delivery_reason": "",
  "email_sent": false,
  "sent_at": null,
  "error": null,
  "updated_at": "",
  "throttle_triggered": false,
  "degraded_mode": false,
  "rate_limit_events": 0,
  "sources_attempted": 0,
  "sources_verified": 0,
  "run_type": "main",
  "collector_status": "PENDING",
  "evidence_written": false,
  "writer_status": "PENDING",
  "supervisor_status": "PENDING",
  "supervisor_action": "",
  "blocked_at": "",
  "blocked_reason": "",
  "post_write_check": "NONE",
  "manual_review_required": false
}
```

Field semantics:
- `run_started`: set true at the beginning of the main task.
- `brief_written`: file exists and is non-empty (independent of validator).
- `validator_status`: `PASS` / `FAIL` / `PENDING`.
- `reviewer_status`: `SELF_CHECK` / `SKIPPED` / `PASS` / `FIX` / `FAIL` / `UNAVAILABLE` / `PENDING`. Routine daily runs should use `SKIPPED`; the older reviewer values remain for compatibility and future fallback only.
- `self_check_status`: `PASS` / `FAIL` / `SKIPPED`.
- `gate_status`: `PENDING` / `SENDABLE` / `BLOCKED`.
- `delivery_allowed`: final gate decision. `true` only when all content gates pass. It expresses **content approval only** — never a guarantee that SMTP / shell / tool execution will succeed. Once `true` with `gate_status=SENDABLE`, a transport or tool failure must not reset it to `false`; keep `email_sent=false` and record `error` so a later stage can resend (see `docs/daily-content-policy.md`).
- `delivery_reason`: descriptive string, e.g. `validator_pass_controller_self_check_pass`.
- `sent_at`: ISO timestamp when email was sent (null if not sent).
- `throttle_triggered`: true if any throttle action (pause, degrade, stop) was taken during source collection.
- `degraded_mode`: true if the task entered degraded mode (429-triggered budget reduction or stop).
- `rate_limit_events`: count of 429 responses received during source collection.
- `sources_attempted`: count of candidate source pages the agent attempted to open.
- `sources_verified`: count of candidate source pages that were successfully opened and used for verification.
- `run_type`: `"main"` for the daily main run; `"recovery"` for the recovery job.
- `collector_status`: `DONE` / `FAIL` / `PENDING`. Stage 1 collector status.
- `evidence_written`: `true` / `false`. Whether evidence files exist for this date.
- `writer_status`: `PASS` / `FAIL` / `BLOCKED` / `PENDING`. Stage 2 writer/sender status.
- `supervisor_status`: `PASS` / `FAIL` / `SKIPPED` / `PENDING`. Stage 3 supervisor status. `SKIPPED` = no-op without action; **`email_sent=true` exits with zero modification and does not write `SKIPPED`**. Historical runs may contain `DONE`; treat it as "executed" (a completed supervisor pass) and do not write `DONE` going forward.
- `supervisor_action`: string describing the supervisor decision taken.
- `blocked_at`: ISO timestamp when the run entered `BLOCKED` (empty if never blocked).
- `blocked_reason`: diagnostic reason for the `BLOCKED` state.
- `post_write_check`: `PASS` / `NONE`. Result of the post-write mechanical check (`scripts/test-brief-written.ps1`).
- `manual_review_required`: `true` / `false`. If `true`, the run needs human review; `send-if-ready.ps1` refuses to send until cleared.
- `delivery_reason`: descriptive diagnostic string, e.g. `validator_pass_controller_self_check_pass`; kept as a diagnostic, never a control-flow enum.


### Mechanical recovery status

Recovery performs mechanical checks only. After mechanical recovery, `self_check_status` is written as `SKIPPED` (never `PASS`), `gate_status` remains `PENDING` and `delivery_allowed` remains false unless prior content approval was present before recovery ran. See `prompt/recovery-policy.md`.

# Four-Stage Runtime Design

## Overview

The daily-brief runtime is split into four independent stages to reduce the
risk of long-context final-write failures and to preserve verified evidence
before writing.

```text
08:00 Collector
  → 08:10 Writer/Sender
  → 08:20 GPT Supervisor (conditional rescue)
  → 08:30 Mechanical Recovery
```

Each stage is an independent cron job. Stages pass structured intermediate
artifacts (evidence JSON files) rather than accumulating context in a single
long session.

---

## Stage 1: 08:00 Collector

### Purpose
Collect weather, news, and Deep Reading from the web. Open final source
pages. Produce structured evidence JSON files for downstream stages.

### Inputs
- `config/daily-runtime.config.json`

### Outputs
- `evidence/YYYY-MM-DD/weather.json`
- `evidence/YYYY-MM-DD/news.json`
- `evidence/YYYY-MM-DD/deep_reading.json`
- `evidence/YYYY-MM-DD/sources.json`
- `evidence/YYYY-MM-DD/collector-status.json`
- Status update: sets `collector_status=DONE`, `evidence_written=true`

### Execution priority
1. Initialize and determine a single JST date.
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
→ conditional supplement queries (up to 2, only when triggered)
→ sequential verification (open final pages one by one)
→ post-verification formal ranking (verified facts only)
→ limited lookahead after count_target (up to 2 more candidates)
→ replacement of lowest-ranked selection (default)
→ exceptional expansion to 5-6 (only for independent exceptional events)
```

### Search budgets
- `initial_query_limit=3` (one per language)
- `query_limit=8` (total, including supplements)
- `candidate_limit=12`
- Budget safety: `initial_query_limit + supplement_queries.max_queries(2) = 5 <= query_limit - 2` (at least 2 queries reserved for source replacement or verification recovery)

### Selection policy
- `preverify_sort=true`: rough sort before opening pages, using only low-confidence signals
- `postverify_rerank=true`: formal ranking after page verification
- `post_target_lookahead_limit=2`: verify up to 2 more candidates after reaching 4
- `better_candidate_action=replace_lowest_ranked`: replace, not append
- Expansion requires verified exceptional independent event; `region_gap` alone is insufficient

### Timeliness
- Use `latest_substantive_update_at` rather than publication date
- `current`: substantive update within 24h
- `recent`: substantive update within 24-72h (lower priority than current)
- `stale`: no substantive update in 72h+ (not selected)
- `hard_expired`: no substantive update in `hard_expiry_days` (7 days) without new major progress (excluded)
- A page published today that only recaps old events is not automatically `current`

### Soft stop
Once approximately `count_target` (≈4) verified news items satisfy all quality conditions (after lookahead and replacement), stop searching. Search budgets are ceilings, not quotas. Do not exhaust the budget looking for marginally better candidates. Fewer verified items are acceptable.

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

## Stage 2: 08:10 Writer/Sender

### Purpose
Read structured evidence from Stage 1. Generate the final Markdown daily
brief. Run post-write check, validator, and P0/P1 self-check. Send only
when all gates pass.

### Inputs
- `config/daily-runtime.config.json`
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
- Run `scripts/test-brief-written.ps1` (post-write check)
- Run `scripts/validate-daily-brief.ps1`
- Perform one P0/P1 controller self-check (no new search, no subagents)
- Persist the full `SENDABLE` status, then call `scripts/send-if-ready.ps1`
  (single formal delivery entry shared by Stages 2/3/4)
- Call `update-daily-brief-status.ps1` with `-PatchJsonFile`

### Forbidden actions
- Perform broad web search
- Re-fetch all sources (unless evidence is invalid)
- Start reviewer subagent
- Send when validator or self-check fails
- Call `config.email.command` / `notify_email.ps1` directly for the formal brief
- Create extra reports on success

### Failure behavior
- If evidence is missing: set `writer_status=BLOCKED`, leave
  `delivery_allowed=false`, let GPT Supervisor decide
- If validator fails after one repair attempt: block delivery, write
  `YYYY-MM-DD-早间简报-故障报告.md`
- If self-check finds P0/P1 issue: block delivery, write fault report
- If the send layer fails (script/tool approval/SMTP/network): keep the file,
  do not retry in this stage; keep `gate_status=SENDABLE`,
  `delivery_allowed=true`, `email_sent=false` and record `error` so a later
  stage can resend

---

## Stage 3: 08:20 GPT Supervisor

### Purpose
Conditional strong-model rescue supervisor. This is NOT a second default
main task. It only acts when earlier stages clearly failed or produced
no output.

### Inputs
- Status JSON (from status root)
- Evidence JSON files (if Collector succeeded)
- `config/daily-runtime.config.json`

### Outputs
- Same as Writer/Sender (if emergency generation is triggered)
- Status update: sets `supervisor_status`, `supervisor_action`

### Decision tree

```text
1. If email_sent=true:
   exit. Do not rewrite. Do not resend.

2. If brief exists, validator_status=PASS, gate_status=SENDABLE,
   delivery_allowed=true:
   do not rewrite. Leave for recovery / send-if-ready.

3. If evidence exists and brief is missing:
   generate brief from evidence only.
   run post-write check, validator, P0/P1 self-check.
   if all gates pass, persist the full SENDABLE status, then call
   send-if-ready.ps1 (single formal delivery entry for Stages 2/3/4).

4. If evidence exists but is partial:
   decide whether a shorter verified brief is safe.
   if safe, write shorter brief and run gates.
   if unsafe, mark manual review required.

5. If no evidence exists and previous jobs clearly failed or stalled:
   one emergency full-run is allowed only when
   `config.supervisor.emergency_full_run.enabled=true`.
   If the config field is missing or `enabled=false`, emergency full-run
   is forbidden.
   Still must pass validator and self-check before sending.

6. If email was already sent:
   exit safely.
```

### Allowed actions
- Read status and evidence files
- Generate brief from evidence in a short-context run
- Run full validator and P0/P1 self-check
- Persist the full `SENDABLE` status, then call `send-if-ready.ps1`
  (single formal delivery entry for Stages 2/3/4)
- Perform one emergency full-run (only when configured, and both prior
  stages clearly failed)

### Emergency full-run mode

In this deployment, `config.supervisor.emergency_full_run.enabled=true`.

This means the 08:20 GPT Supervisor may perform one emergency full-run only when Collector and Writer/Sender both failed or produced no usable evidence, and no email has been sent.

This is a strong fallback path, not a daily second main task.

The live runtime is expected to route this stage to a GPT-class model. The repository does not hardcode the exact model name; model selection is controlled by HanaAgent runtime / agent default configuration.

**An emergency full-run is a full-quality run, not a degraded run.**
"Emergency" changes only the trigger condition; it never lowers content quality
targets. When it triggers, Stage 3 temporarily assumes both Collector and
Writer/Sender duties and must follow the normal quality rules in
`prompt/collector-runtime.md` and `prompt/writer-sender-runtime.md`:

1. **Full Collector duties** (per `collector-runtime.md`): tri-lingual first
   round (ja/zh/en, all three languages), normal `count_target` (4), budget
   ceilings, conditional supplement queries, pre-verification rough sort,
   sequential verification, post-verification formal ranking, limited
   lookahead, replacement, exceptional expansion, soft stop, and an actual
   Deep Reading attempt.
2. **Completeness gate** before writing: record in `collector-status.json`
   (optional fields: `discovery_languages_attempted`,
   `news_verified_count`, `deep_reading_attempted`, `stop_reason`, plus the
   existing `rate_limit_events` / `degraded_mode`). Fewer than `count_target`
   is allowed only when normal Collector rules genuinely could not produce
   more reliable content — never because "this is an emergency".
3. **Full Writer duties** (per `writer-sender-runtime.md`): generate the
   brief from evidence, post-write check, validator, Mandatory Chinese Polish
   Pass, P0/P1 self-check.
4. **Brief-vs-Evidence gate**: verified/selected evidence items should appear
   in the brief; dropping items without a reason is a violation; a valid Deep
   Reading `item` must be included, and "今日暂无合适的深度阅读推荐" is only
   allowed when `item=null`. Lightweight count/URL-set comparison, no
   word-by-word diff.
5. **No invented time budget**: no stage may infer an emergency time budget
   that is not in config. "Emergency" / "rescue" / "08:20" is never itself a
   cutoff. Only an explicitly enabled `time_budget.active_profile` with
   concrete cutoff fields can trigger time-based degradation. The runtime
   config this stage reads defines no `time_budget`; treat it as no time
   limit and run the full quality contract.

Even in emergency full-run mode, the Supervisor must pass the same gates as Writer/Sender:

- post-write check
- validator PASS
- P0/P1 self-check PASS
- `gate_status=SENDABLE`
- `delivery_allowed=true`
- `email_sent != true`
- delivery through `send-if-ready.ps1` only (never `config.email.command`
  directly)

### Forbidden actions
- Blindly repeat the full workflow every day
- Send if `email_sent=true`
- Bypass validator or self-check
- Overwrite an already-valid sent brief
- Convert itself into the primary daily workflow
- Reduce news, skip Deep Reading, skip the tri-lingual first round, or stop
  early because of "emergency" / "rescue" / time pressure
- Call `config.email.command` / `notify_email.ps1` directly for the formal
  brief
- Reset `delivery_allowed` to `false` on transport/tool failure (keep
  SENDABLE and record `error` instead)

---

## Stage 4: 08:30 Mechanical Recovery + Success Cleanup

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

```json
{
  "date": "2026-07-07",
  "location": "大阪府八尾市",
  "weather": "阴转晴",
  "high_temp": 31.1,
  "low_temp": 21.5,
  "precipitation": "午前 30% → 午后 20%",
  "warning": "大阪府八尾市当前无发布中的警报或注意报",
  "umbrella_advice": "无需带伞",
  "sources": [
    {
      "name": "tenki.jp",
      "url": "https://tenki.jp/...",
      "supporting_fact": "07日07:00発表 最高31.1℃/最低21.5℃"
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
Stage 3 emergency completeness gate and audits):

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

New status fields for the four-stage design:

| Field | Values | Description |
|-------|--------|-------------|
| `collector_status` | `PENDING` / `DONE` / `FAIL` | Collector stage result |
| `evidence_written` | `true` / `false` | Whether evidence files were written |
| `writer_status` | `PENDING` / `PASS` / `FAIL` / `BLOCKED` | Writer/Sender stage result |
| `supervisor_status` | `PENDING` / `PASS` / `FAIL` / `SKIPPED` | GPT Supervisor result |
| `supervisor_action` | string | Description of supervisor action taken |
| `delivery_allowed` | `true` / `false` | Content gate decision only. `true` means all content gates passed and sending is allowed; it never guarantees SMTP/shell/tool success. Once `true` with `gate_status=SENDABLE`, a transport failure must not reset it to `false` — keep `email_sent=false` and record `error` so a later stage can resend. |

## Gate Flow

```text
Collector → evidence written
    ↓
Writer/Sender → post-write check → validator PASS → P0/P1 self-check PASS
    → persist SENDABLE status → send-if-ready.ps1 (single formal delivery entry)
    ↓ (if Writer fails or brief missing)
Supervisor → checks evidence → conditional generation → same gates
    → persist SENDABLE status → send-if-ready.ps1
    ↓ (if all stages fail to produce sendable brief)
Recovery → mechanical checks → notify or send-if-ready.ps1 (resend path)
```

The validator remains the **hard gate**. No email is sent without
validator PASS. Stages 2/3/4 deliver exclusively through
`send-if-ready.ps1`; no stage calls `config.email.command` directly for
the formal brief.

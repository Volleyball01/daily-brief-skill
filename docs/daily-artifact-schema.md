# Daily artifact schema

Evidence/status 字段契约。Collector、Writer/Sender 和内容 rescue 完整读取；
不要求运行阶段读取四阶段维护总览。knowledge JSONL 属于另一套 schema。


消费边界：Collector 使用 Evidence File Schemas（含 collector-status.json），并只更新
Status Schema 中本阶段的 `run_started` / `collector_status` / `evidence_written` 及采集诊断字段。
Writer/Supervisor/Gate/发送/机械 Recovery 字段描述的是其他阶段的数据语义；
不授予 Collector 写作、运行正式 validator、批准内容或发送权限。完整读取不等于执行所有阶段职责。

## Evidence File Schemas

### weather.json

Unified single/multi-location schema. One entry per location in config
`weather.locations[]` (same structure regardless of location count):

```json
{
  "date": "2026-08-17",
  "locations": [
    {
      "location": "示例城市A",
      "display_area": "示例地区A",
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
      "location": "示例城市B",
      "display_area": "示例地区B",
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

## Status Schema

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
- `brief_path`: absolute path of the formal brief. `send-if-ready.ps1` sends only this file, so every patch that sets `gate_status=SENDABLE` must carry it; `update-daily-brief-status.ps1` rejects a SENDABLE patch whose `brief_path` is missing or not an existing non-empty file.
- `validator_status`: `PASS` / `FAIL` / `PENDING`.
- `reviewer_status`: `SELF_CHECK` / `SKIPPED` / `PASS` / `FIX` / `FAIL` / `UNAVAILABLE` / `PENDING`. Routine daily runs should use `SKIPPED`; the older reviewer values remain for compatibility and future fallback only.
- `self_check_status`: `PASS` / `FAIL` / `SKIPPED`.
- `gate_status`: `PENDING` / `SENDABLE` / `BLOCKED`.
- `delivery_allowed`: final gate decision. `true` only when all content gates pass. It expresses **content approval only** — never a guarantee that SMTP / shell / tool execution will succeed. Once `true` with `gate_status=SENDABLE`, a transport or tool failure must not reset it to `false`; keep `email_sent=false` and record `error` so a later stage can resend (see `docs/daily-content-policy.md`).
- `delivery_reason`: descriptive diagnostic string, e.g. `validator_pass_controller_self_check_pass`; kept as a diagnostic, never a control-flow enum.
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


### Mechanical recovery status

Recovery performs mechanical checks only. After mechanical recovery, `self_check_status` is written as `SKIPPED` (never `PASS`), `gate_status` remains `PENDING` and `delivery_allowed` remains false unless prior content approval was present before recovery ran. See [mechanical recovery contract](four-stage-runtime-design.md#mechanical-recovery-contract).

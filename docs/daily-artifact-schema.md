# Daily artifact schema

Evidence 文件契约：Collector 写入、Writer/Sender 读取、内容 rescue 修正的同日中间产物。
Collector 每次运行完整读取本文件。运行状态（status JSON）字段见
[daily status schema](daily-status-schema.md)，那是脚本、Supervisor 与维护者的契约，
不属于 Collector / Writer 的正常运行上下文。knowledge JSONL 属于另一套 schema。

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
      "verified": "YES",
      "why_it_matters": "为什么值得这位读者今天知道（编辑理由，可选）"
    }
  ]
}
```

`why_it_matters` 可选、向后兼容：Collector 写入入选理由（影响谁、改变什么、接下来看什么），
只基于已核验事实；Writer 把它当作编辑判断而不是待照抄的正文。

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

---

运行状态字段（`collector_status`、`evidence_written` 等）见 [daily status schema](daily-status-schema.md)。

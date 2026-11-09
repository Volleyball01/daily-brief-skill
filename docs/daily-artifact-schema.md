# Daily artifact schema

Evidence 文件契约：Collector 写入、Writer/Sender 读取、内容 rescue 修正的同日中间产物。
Collector 每次运行完整读取本文件。运行状态（status JSON）字段见
[daily status schema](daily-status-schema.md)，那是脚本、Supervisor 与维护者的契约，
不属于 Collector / Writer 的正常运行上下文。knowledge JSONL 属于另一套 schema。

## Evidence File Schemas

### weather.json

Unified single/multi-location schema: one entry per location in config
`weather.locations[]`, in that order (same structure regardless of location count):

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
    }
  ]
}
```

### weather-fetch.json（脚本结果，非 Collector 产物）

`scripts/fetch-weather.ps1` 在 Collector 开头写入，`weather.json` 仍只由 Collector 写。
每个地点一项；`scripted=false` 表示没有配置固定来源，按搜索流程采集。

```json
{
  "schema": "daily-brief/weather-fetch@1",
  "date": "2026-11-09",
  "locations": [
    {
      "id": "yao", "display_area": "大阪·八尾", "scripted": true,
      "forecast": {
        "weather": { "value": "曇時々雨", "source": "tenki_forecast:https://tenki.jp/...", "language": "ja" },
        "high_temp": { "value": 16.0, "source": "...", "language": "ja" },
        "low_temp": { "value": 11.0, "source": "...", "language": "ja" },
        "precipitation": { "value": { "slots": [{ "period": "06-12", "pop": 60 }], "text": "06-12 60%" }, "source": "...", "language": "ja" },
        "complete": true, "missing": []
      },
      "warning": {
        "status": "active | none | unconfirmed | not_configured",
        "items": [{ "name": "乾燥注意報", "level": "注意報", "status": "発表", "verified": true }],
        "lifted_today": [], "source": "jma_warning:270000/2721200", "data_time": "2026-11-09T09:01:00+09:00",
        "cross_check": { "with": "tenki_warning:...", "agree": true, "detail": "一致" },
        "note": null,
        "text": "乾燥注意報 发布中"
      },
      "sources": [{ "name": "tenki.jp", "url": "https://tenki.jp/...", "supporting_fact": "..." }],
      "attempts": [{ "source": "...", "request": "ok", "parse": "ok", "valid": "ok", "timely": "ok", "state": "ok", "detail": "", "data_time": "..." }]
    }
  ]
}
```

`attempts[]` 对每次请求分开记录请求、解析、数据有效、时效四项和总体状态
（`ok` / `attention` / `failed` / `unconfirmed`）。JMA r8 每类警报只保留最新一份报告，
报告日期旧不算过期（`timely=n/a`）；部分报告结构不完整时（`coverage=partial`）没找到警报只能算 `unconfirmed`。
代码表里没有的 JMA 代码保留为 `verified=false`，不单独作为结论：有 tenki 时用 tenki，否则为 `unconfirmed`。
`unconfirmed` 的警报不能写成"无"。同一来源连续两次 `failed` 才降级 24 小时。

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

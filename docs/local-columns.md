# 按星期的生活栏目

周四「本周末活动」、周日「本周日本流行」「本周搜索热点」。Collector 和 Writer 只在这两天按需读取本文。来源配置在「本人」地点的 `weather.locations[].local_columns`（随 Profile 切换；没有这个字段的 Profile 不出这些栏目）。任何一步失败都只省略对应栏目，不影响天气、新闻、发送。

## Collector

其他日子跳过本节。运行：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/fetch-local-columns.ps1" -Date <ctx.date>
```

读 `<evidence_dir>/local-columns-fetch.json`。某列 `status` 不是 `ok` 就把该栏目写成 `null`，不搜索补救、不重试。核验通过的条目写入 `local_columns.json`（形状见下文「证据格式」，原子写入同 Collector prompt §8；它不属于核心四文件，写失败不影响 `evidence_written`）。本节预算独立：每个栏目最多 3 次搜索、打开 3 个页面，不计入新闻和 Deep Reading 的预算；时间预算 `skip_deep_reading_after_seconds` 已到时跳过本节。

- **周四 · 本周末活动**（`events`）：从 `candidates` 挑 2～3 个本周末（`weekend`）确实在办、对住在这个地点的人有吸引力的活动。优先本周末才有的（节庆、市集、限期展览开幕或闭幕），长期常设或纯商业促销（自助餐、优惠）靠后；类型尽量不重复。每个打开活动页（Walkerplus 详情页或主办方官网）核对日期、时间、地点，以及是否需要预约或购票、截止时间。核对不了的不选。`when` 写本周末的具体日期和时间，`where` 写市区 + 场所，`highlight` 一句中文，`reservation` 不需要预约时为 `null`。`list_url` 用第一个来源的列表页。
- **周日 · 本周日本流行**（`music`）：取 `items` 前 3 名，照抄名次、歌名、歌手（不翻译）。每首搜索一次官方 MV（歌手或唱片公司的官方 YouTube 频道上传），确认是官方的才写 `mv_url`，否则 `null`；不按歌名拼链接。
- **周日 · 本周搜索热点**（`trends`）：从 `items` 挑 3 个话题。同一事件的多个关键词算一个；跳过私人的死亡、疾病、事故和纯八卦（人们会搜，但不适合放进晨报）；优先有公共影响或生活相关的（灾害、天气、系统故障、体育赛事、政策、大型发布）。每个话题搜索一次，找到可靠来源说明为什么上热搜，`summary` 写一句中文。这是编辑挑选，不是搜索量排名，不写搜索量数字。

## Writer

只在 `local_columns.json` 存在、对应字段不为 `null` 且 `items` 非空时写；没有就整栏不写，不写「暂无」。只写 evidence 里的条目，不增删、不补充。周四写活动，周日写音乐和热搜，放在「今日值得读」和「今日寄语」之间：

```markdown
## 🎡 本周末活动

<weekend> · 提前看好，需要预约的早点订。

1. **名称**（必要时括注中文意思）— 日期时间 · 地点。一句亮点。需预约：…。[活动页](<url>)

更多：[<list_name>](<list_url>)

## 🎵 本周日本流行

[<chart>](<chart_url>) · <published 写成 M/D> 公布

1. **歌名** · 歌手 · [MV](<mv_url>)

## 🔎 本周搜索热点

Google 日本过去 7 天搜索量上升最多的话题里挑了三个：

1. **话题** — <summary>。[<source_name>](<url>)

数据：[Google Trends 日本 · 过去 7 天](<source_url>)
```

- 活动：没有 `reservation` 时去掉「需预约」那句；名称保留原文。「时间 · 地点」照格式写（日期写成 `11/21（六）`，地点以市区町村开头），finalize 靠它找活动的日期和城市。
- finalize 会把这三个栏目和 `local_columns.json` 对照（活动和热搜的链接、歌名和 MV 链接、条目数）：对不上的整栏删掉，其余照常发送；所以只照抄证据里的条目和链接。
- 活动栏里的「- 连休：」「- 周末天气：」「- 天气·城市：」行和每个活动下缩进的「- 天气：」行由 finalize 在周四写入（`scripts/add-weekend-weather.ps1`），不要自己加、改或删。
- 音乐：歌名、歌手照抄原文，不翻译；没有 `mv_url` 时不写 MV 链接。
- 热搜：不写搜索量数字或排名。

## 证据格式

### local-columns-fetch.json（脚本结果，非 Collector 产物）

`scripts/fetch-local-columns.ps1` 写入，只在周四（events）和周日（music、trends）有列；其他日子 `columns` 为空对象。来源配置在「本人」地点的 `weather.locations[].local_columns`。

```json
{
  "schema": "daily-brief/local-columns-fetch@1",
  "date": "2026-11-22",
  "weekday": "Sunday",
  "location": "大阪·八尾",
  "columns": {
    "events": { "status": "ok", "weekend": { "from": "2026-11-21", "to": "2026-11-23" },
                "sources": [{ "name": "大阪府", "url": "https://www.walkerplus.com/event_list/weekend/ar0727/", "pages": 3, "error": null }],
                "candidates": [{ "title": "…", "url": "https://www.walkerplus.com/event/…/", "period": "2026年11月21日(土)～11月22日(日)",
                                 "status": null, "summary": "…", "area": "大阪府 大阪市北区", "place": "…", "tags": ["…"], "source": "大阪府" }] },
    "music": { "status": "ok", "chart": "Billboard JAPAN Hot 100", "url": "https://www.billboard-japan.com/charts/detail?a=hot100",
               "published": "2026-11-11", "items": [{ "rank": 1, "title": "…", "artist": "…" }] },
    "trends": { "status": "ok", "url": "https://trends.google.com/trending?geo=JP&hl=ja&hours=168", "window_hours": 168, "total": 2466,
                "items": [{ "topic": "…", "volume": 1000000, "started_at": "2026-11-16T03:10+00:00", "active": true, "related": ["…"] }] }
  }
}
```

`status`：`ok` / `failed`（带 `error`）/ `not_configured`。`volume` 是 Google 的分档近似搜索量（如 1000000 = 100万+），只用于挑选，不写成排名。

### local_columns.json（可选，Collector 写）

只在周四、周日写；其他日子不写。字段为 `null` 表示该栏目今天没有（未到星期、来源失败或没有合格条目），Writer 省略该栏目。

```json
{
  "date": "2026-11-22",
  "events": null,
  "music": {
    "chart": "Billboard JAPAN Hot 100",
    "chart_url": "https://www.billboard-japan.com/charts/detail?a=hot100",
    "published": "2026-11-11",
    "items": [{ "rank": 1, "title": "…", "artist": "…", "mv_url": "https://www.youtube.com/watch?v=…" }]
  },
  "trends": {
    "source_url": "https://trends.google.com/trending?geo=JP&hl=ja&hours=168",
    "items": [{ "topic": "…", "summary": "一句话说明相关事件", "url": "https://…", "source_name": "NHK" }]
  }
}
```

周四的 `events`：

```json
{
  "weekend": "11/21–11/23",
  "list_url": "https://www.walkerplus.com/event_list/weekend/ar0727/",
  "list_name": "Walkerplus 大阪府本周末",
  "items": [{ "title": "…", "when": "11/21（六）–11/22（日）10:00–17:00", "where": "大阪市北区 · 某公园",
              "highlight": "一句话亮点", "reservation": "需预约，截止 11/20" , "url": "https://…" }]
}
```

`mv_url` 只放核实过的官方 MV（官方频道上传），否则为 `null`；`reservation` 不需要时为 `null`。

### 周末天气（finalize 写，不是 Collector 产物）

周四 finalize 运行 `scripts/add-weekend-weather.ps1`：周六、周日 = 当天 + 2、+ 3 天；连休由 `scripts/lib/jp-holidays.ps1` 按祝日法规则计算（不需要每年的数据文件，年末年始 12/29–1/3 算休息日），超过两天才写「- 连休：」行。城市表来自 `local_columns.weekend_weather.cities`，每个活动按「地点」开头的市区町村对照 `config/places/<places>.json`（tenki.jp 的预报页和坐标）。天气读 tenki.jp 各地 10 日预报页，和邮件里的跳转一致。覆盖的日子是周六、周日，有连休时是连休里出刊日（周四）之后的每一天（出刊日当天和之前不算）。每行最多两天：城市表是覆盖日子的前两天（平常是周六、周日，连休从周五开始时是周五、周六）；活动只开一天就只写那一天，开好几天的写它在覆盖日子里的前两天，所以只在连休周一开的活动也有天气。活动的「时间」能读懂单日、范围（`11/21（六）–11/23（一）`）、并列的几天（`11/21（六）・22（日）`）、`～11/23（一）`（开到某天）和 `11/21（六）～`（从某天起），星期写成 `（周一・祝）` 也可以。读到的值存在 `<evidence_dir>/weekend-weather.json`，Check 和 Approve 用同一份，写出的文字相同；Approve 没有这份快照时不改简报。所有请求合计最多 60 秒，超时的地点不写。重名的町（如大阪府和兵庫県都有太子町）要在地点前写府县名，否则不写天气。取不到天气、地点对不上时只是少一行（运行报告里有 `item N without weather` 说明原因），不影响发送。法律改动（新增或临时移动祝日）时在 `jp-holidays.ps1` 的 `$script:JpHolidayOverrides` 里加日期。

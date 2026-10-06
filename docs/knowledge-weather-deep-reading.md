# Knowledge: Weather & Deep Reading — Schema & Design

## 概述

为降低日报主任务的去重成本，将天气和深度阅读的历史记录沉淀为轻量 JSONL 文件，由周报任务在生成周报时一并追加。

**原则**：
- 字段契约的执行 authority 是 `scripts/lib/knowledge-schema.ps1`；本文件解释字段含义，不另立一套规则（见 [knowledge schema](knowledge-schema.md)）
- append-only：只追加，不重写；写入、schema gate 与去重由 `scripts/append-knowledge.ps1` 完成
- 不做向量检索
- 不做全文索引
- 不自动清理
- 日报主任务不写入这两个 jsonl
- 周报任务读取本周日报后顺手提取并追加

只允许下表列出的字段；可选字段没有内容时省略，不写 `null`；字符串必须非空白。

## weather.jsonl

### 字段

| 字段 | 必填 | 类型 | 说明 |
|------|------|------|------|
| `date` | 是 | string | 日期 `YYYY-MM-DD` |
| `location` | 是 | string | 地点（如"大阪府八尾市"） |
| `condition` | 是 | string | 天气状况 |
| `high_c` | 否 | number | 最高气温（摄氏度） |
| `low_c` | 否 | number | 最低气温（摄氏度）；两者都有时 `high_c` ≥ `low_c` |
| `precipitation_summary` | 否 | string | 降水摘要；已知无降水写 `"无降水"`，日报没有降水信息时省略，不写占位文本 |
| `warnings` | 否 | array of string | 警报/注意报列表，可为 `[]` |
| `umbrella_advice` | 否 | string | 带伞建议 |
| `source_file` | 见来源规则 | string | 来源日报文件名 `YYYY-MM-DD-早间简报.md`（只写文件名） |
| `source_name` | 见来源规则 | string | 来源网站名称 |
| `source_url` | 见来源规则 | string | 来源 URL（`http(s)://`） |
| `created_from` | 是 | string | 创建来源，如 `"weekly-recap"` |

来源字段规则：
- 来自日报正文时，`source_file` 必填（周报写入的记录一律属于这一类）。
- 来自历史天气回填时，`source_name` 和 `source_url` 必填，且必须成对出现。
- 至少有一类来源信息存在。

### 去重键

- weather 记录去重键 = `date + location`：同键且内容完全相同时跳过（幂等）；同键但内容不同时追加脚本报告 `duplicate_key_conflict` 并整批拒绝，不静默保留旧记录（见 [knowledge schema](knowledge-schema.md#去重与冲突)）。
- deep_reading 记录去重键 = `date + url`；events 记录去重键 = `period + source_file + topic`。
- 同一性采用精确（Ordinal）字符串比较：仅大小写不同的字符串视为不同键，不做大小写折叠或归一化；`scripts/resolve-display-area-map.ps1` 使用同一语义。
- weather 记录的 `location` 必须为非空、非纯空白字符串；缺失或空白时追加脚本拒绝写入（fail closed）。
- 历史数据若使用旧字段名（`weather`、`temp_high` 等），用 `scripts/migrate-knowledge-schema.ps1` 预览并迁移，见 [knowledge schema](knowledge-schema.md#历史数据迁移)。

### 示例

```json
{"date":"2026-06-28","location":"大阪府八尾市","condition":"雨","high_c":27,"low_c":22,"precipitation_summary":"上午雨，下午转弱","warnings":["雷注意報"],"umbrella_advice":"建议带伞","source_file":"2026-06-28-早间简报.md","created_from":"weekly-recap"}
```

## deep_reading.jsonl

### 字段

全部必填。

| 字段 | 类型 | 说明 |
|------|------|------|
| `date` | string | 日期 `YYYY-MM-DD` |
| `title` | string | 文章标题 |
| `url` | string | 文章链接（`http(s)://`） |
| `source` | string | 来源机构名称 |
| `topic` | string | 主题分类 |
| `article_type` | string | 文章类型（如 research report, analysis） |
| `why_it_matters` | string | 推荐理由 |
| `learning_direction` | string | 适用学习方向 |
| `source_file` | string | 来源日报文件名 `YYYY-MM-DD-早间简报.md` |
| `created_from` | string | 创建来源，如 `"weekly-recap"` |

### 示例

```json
{"date":"2026-06-28","title":"Example article title","url":"https://example.com/article","source":"Pew Research Center","topic":"公共政策","article_type":"research report","why_it_matters":"适合用于理解社会态度变化。","learning_direction":"公共政策 / 社会调查","source_file":"2026-06-28-早间简报.md","created_from":"weekly-recap"}
```

## 文件位置

| 内容 | 路径 |
|------|------|
| 天气日志（live） | `<runtime.knowledge.root>/weather.jsonl` |
| 深度阅读日志（live） | `<runtime.knowledge.root>/deep_reading.jsonl` |
| Schema 执行 authority | `scripts/lib/knowledge-schema.ps1` |
| 字段说明（本文件） | `docs/knowledge-weather-deep-reading.md` |
| 示例数据 | `examples/weather.example.jsonl` |
| 示例数据 | `examples/deep_reading.example.jsonl` |

## 使用方式

- 日报主任务：不直接读取 jsonl；`scripts/resolve-stage-context.ps1 -Stage collector` 合并 `deep_reading.dedupe_days` 窗口内的 jsonl 记录与近期日报（含已归档月份）中的推荐 URL，作为 `deep_reading_recent` 交给 Collector 去重（jsonl 按周追加，近几天只存在于日报中）。
- 周报任务：生成周报后，提取本周每日日报中的 weather / deep reading 部分，经 `append-knowledge.ps1` 追加到对应 jsonl。
- 不记录 API key、真实账户、隐私路径或邮件信息。

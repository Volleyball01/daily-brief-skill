# Knowledge: Weather & Deep Reading — Schema & Design

## 概述

为降低 08:00 日报主任务的去重成本，将天气和深度阅读的历史记录沉淀为轻量 JSONL 文件，由周报任务在生成周报时一并追加。

**原则**：
- append-only：只追加，不重写；去重由 `scripts/append-knowledge.ps1` 按 kind 的去重键完成（权威实现，本文件字段说明以脚本实际行为为准）
- 不做向量检索
- 不做全文索引
- 不自动清理
- 日报主任务不写入这两个 jsonl
- 周报任务读取本周日报后顺手提取并追加

## weather.jsonl

### 字段

| 字段 | 类型 | 说明 |
|------|------|------|
| `date` | string | 日期 `YYYY-MM-DD` |
| `location` | string | 地点（如"大阪府八尾市"） |
| `condition` | string | 天气状况 |
| `high_c` | number | 最高气温（可选） |
| `low_c` | number | 最低气温（可选） |
| `precipitation_summary` | string | 降水摘要 |
| `warnings` | array of string | 警报/注意报列表（可选） |
| `umbrella_advice` | string | 带伞建议（可选） |
| `source_file` | string | 来源日报文件名；来自日报正文时必填 |
| `source_name` | string | 来源网站名称；来自历史天气回填时必填（可选） |
| `source_url` | string | 来源 URL；来自历史天气回填时必填（可选） |
| `created_from` | string | 创建来源，如 `"weekly-recap"` |

来源字段规则：
- 来自日报正文时，`source_file` 必填。
- 来自历史天气回填时，`source_name` 和 `source_url` 必填。
- 至少有一类来源信息存在。

### 去重键

- weather 记录去重键 = `date + location`：同一日期同一地点的记录只保留首次追加的一条。
- deep_reading 记录去重键 = `date + url`；events 记录去重键 = `period + source_file + topic`。
- 同一性采用精确（Ordinal）字符串比较：仅大小写不同的字符串视为不同键，不做大小写折叠或归一化；`scripts/resolve-display-area-map.ps1` 使用同一语义。
- weather 记录的 `location` 必须为非空、非纯空白字符串；缺失或空白时追加脚本拒绝写入（fail closed）。
- 历史兼容：现有全部 weather 记录 `location` 均为同一地点，新去重键不产生冲突，无需迁移。

### 示例

```json
{"date":"2026-06-28","location":"大阪府八尾市","condition":"雨","high_c":27,"low_c":22,"precipitation_summary":"上午雨，下午转弱","warnings":["雷注意報"],"umbrella_advice":"建议带伞","source_file":"2026-06-28-早间简报.md","created_from":"weekly-recap"}
```

## deep_reading.jsonl

### 字段

| 字段 | 类型 | 说明 |
|------|------|------|
| `date` | string | 日期 `YYYY-MM-DD` |
| `title` | string | 文章标题 |
| `url` | string | 文章链接 |
| `source` | string | 来源机构名称 |
| `topic` | string | 主题分类 |
| `article_type` | string | 文章类型（如 research report, analysis） |
| `why_it_matters` | string | 推荐理由 |
| `learning_direction` | string | 适用学习方向 |
| `source_file` | string | 来源日报文件名 |
| `created_from` | string | 创建来源，如 `"weekly-recap"` |

### 示例

```json
{"date":"2026-06-28","title":"Example article title","url":"https://example.com/article","source":"Pew Research Center","topic":"公共政策","article_type":"research report","why_it_matters":"适合用于理解社会态度变化。","learning_direction":"公共政策 / 社会调查","source_file":"2026-06-28-早间简报.md","created_from":"weekly-recap"}
```

## 文件位置

| 内容 | 路径 |
|------|------|
| 天气日志（live） | `<runtime.output.root>/knowledge/weather.jsonl` |
| 深度阅读日志（live） | `<runtime.output.root>/knowledge/deep_reading.jsonl` |
| Schema 定义（本文件） | `docs/knowledge-weather-deep-reading.md` |
| 示例数据 | `examples/weather.example.jsonl` |
| 示例数据 | `examples/deep_reading.example.jsonl` |

## 使用方式

- 日报主任务：读取 jsonl 做去重（优先），jsonl 不存在时 fallback 到日报正文提取。
- 周报任务：生成周报后，提取本周每日日报中的 weather / deep reading 部分，追加到对应 jsonl。
- 不记录 API key、真实账户、隐私路径或邮件信息。

# Knowledge Schema — Authority & Gate

四类 knowledge JSONL 的字段契约只有一个可执行 authority：
`scripts/lib/knowledge-schema.ps1`。下表中的文档解释字段含义，prompt 告诉 Agent
生成哪些 key；真正接受或拒绝数据的是脚本。文档与脚本不一致时以脚本为准，并应修正文档。

| Kind | 文件 | 字段说明 | 去重键 |
|---|---|---|---|
| `weather` | `weather.jsonl` | [Weather/Reading schema](knowledge-weather-deep-reading.md) | `date` + `location` |
| `deep_reading` | `deep_reading.jsonl` | [Weather/Reading schema](knowledge-weather-deep-reading.md) | `date` + `url` |
| `events` | `events.jsonl` | [Events schema](knowledge-index-mvp.md) | `period` + `source_file` + `topic` |
| `monthly` | `monthly_knowledge.jsonl` | [Monthly knowledge](monthly-knowledge-design.md) | `period` + `topic` |

去重键为精确（Ordinal）字符串比较。

## 共同规则

- 只允许 schema 中列出的 key（大小写一致）；未知字段、历史字段名（如 `temp_high`、`reason`、`week`）一律拒绝。
- 必填字段必须存在；可选字段没有内容时省略，`null` 不是合法值，也不用占位文本凑必填。
- 字符串与字符串数组元素必须非空白；数字字段必须是 JSON number，不能是 `"32"` 这样的字符串。
- 枚举、日期（真实日历日）、周期格式、URL（`http(s)://`）和来源文件名格式由脚本检查。

## 去重与冲突

同一去重键的两条记录按 canonical 内容（schema 字段顺序重新序列化后的整行）比较：

| 情况 | append | validate |
|---|---|---|
| 内容完全相同 | 跳过（`skipped`，重跑幂等） | `duplicate_key` |
| 内容不同 | `duplicate_key_conflict`，整批拒绝、不写入 | `duplicate_key_conflict` |

冲突从不自动取舍：既不静默保留旧记录，也不覆盖。需要人工决定保留哪条并直接修订文件（修订后用 validator 复核）。

## 两个入口

| 脚本 | 作用 |
|---|---|
| `scripts/append-knowledge.ps1` | 唯一写入口（`-Kind weather\|deep_reading\|events\|monthly`）。新记录任一违反 schema 或出现 `duplicate_key_conflict` 即整批拒绝、不写入；历史行必须可解析且符合 schema，否则整批拒绝并指出文件与行号；按 canonical 字段顺序重新序列化，UTF-8 no BOM 追加。 |
| `scripts/validate-knowledge.ps1` | 只读校验目录内四个文件，逐行输出 `文件:行号: [kind] 类别 字段: 原因`（类别：`missing_field` / `unknown_field` / `type` / `value` / `provenance` / `duplicate_key` / `duplicate_key_conflict` / Invalid JSON）。全部合规才退出 0。 |

Agent 不得手工拼接或直接改写 knowledge JSONL；被 schema gate 拒绝时按错误修正后最多重试一次，`duplicate_key_conflict` 不重试（见 weekly / monthly prompt）。


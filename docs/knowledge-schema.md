# Knowledge Schema — Authority, Gate & Migration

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

| 情况 | append | validate | migrate |
|---|---|---|---|
| 内容完全相同 | 跳过（`skipped`，重跑幂等） | `duplicate_key` | 删除后一条（无信息损失，报告 `duplicate_removed`） |
| 内容不同 | `duplicate_key_conflict`，整批拒绝、不写入 | `duplicate_key_conflict` | unresolved |
| 已有行是旧 schema | 跳过并计数 `legacy_key_skipped`、逐条列出，不阻塞追加 | `duplicate_key` | unresolved |

冲突从不自动取舍：既不静默保留旧记录，也不覆盖。需要人工决定保留哪条并直接修订文件（修订后用 validator 复核）。旧 schema 行在迁移前无法与新记录比较内容，只跳过并报告，避免迁移前把生产追加路径锁死。

## 三个入口

| 脚本 | 作用 |
|---|---|
| `scripts/append-knowledge.ps1` | 唯一写入口（`-Kind weather\|deep_reading\|events\|monthly`）。新记录任一违反 schema 或出现 `duplicate_key_conflict` 即整批拒绝、不写入；检查历史行可解析；按 canonical 字段顺序重新序列化，UTF-8 no BOM 追加。历史行能解析但不符合 schema 时不阻塞追加，只计数 `history_noncanonical`。 |
| `scripts/validate-knowledge.ps1` | 只读校验目录内四个文件，逐行输出 `文件:行号: [kind] 类别 字段: 原因`（类别：`missing_field` / `unknown_field` / `type` / `value` / `provenance` / `duplicate_key` / `duplicate_key_conflict` / Invalid JSON）。全部合规才退出 0。 |
| `scripts/migrate-knowledge-schema.ps1` | 历史数据升级。默认只预览；`-Apply` 才写，且默认要求 unresolved=0。 |

Agent 不得手工拼接或直接改写 knowledge JSONL；被 schema gate 拒绝时按错误修正后最多重试一次，`duplicate_key_conflict` 不重试（见 weekly / monthly prompt）。

## 历史数据迁移

schema gate 之前写入的数据可能使用旧字段名。迁移流程不依赖 validator 先通过，目标状态是：

**preview unresolved=0 → `-Apply` → validate 0 violations。**

1. 在数据副本上运行预览，阅读每个文件的 variant、mapping 与 unresolved 清单（可加 `-ReportFile` 输出 JSON）。
2. unresolved 不为 0 时，由人工修订这些行后重新预览。此时 `-Apply` 会拒绝（退出 1），任何文件都不改，避免留下 canonical / legacy 混合状态。
3. unresolved=0 后由用户确认 `-Apply`：只重写有变化的文件，写前在同目录生成 `<file>.<timestamp>.pre-migration.bak`，写入前复核文件未被并发修改，原子替换。
4. 运行 `validate-knowledge.ps1`，应为 0 violations。

`-Apply -AllowPartial` 是显式 opt-in：转换可转换的行，unresolved 行留在原处。只在明确接受混合状态时使用。

迁移只做规范化，不重新解释事实：

- 改名：`weather`→`condition`，`temp_high` / `high_temp_c` / `high_temp`→`high_c`，`temp_low` / `low_temp_c` / `low_temp`→`low_c`，`precip_summary` / `precipitation`→`precipitation_summary`，`warning`（仅数组）→`warnings`；`reason`→`why_it_matters`，`direction` / `use_for`→`learning_direction`。旧名与新名同时存在且值不同 → unresolved。
- 无歧义的数字字符串转 number / integer；`null` 的可选字段删除。
- 派生字段 `week`、`recap_date` 只有在能由该记录 `date` 推出（ISO 周一致 / 不早于记录日期）时才删除，否则 unresolved。
- 删除空行，以及与前面某行去重键和 canonical 内容都完全相同的重复行。
- **不猜来源**：缺 `source_file`、`created_from` 等 provenance 时不按日期推断，列为 unresolved。字符串形式的 `warnings`、不在枚举内的值、同键不同内容同样不猜。
- unresolved 与无法解析的行不被解释或修改，记录文本原样写回；不同的记录不会被删除。重写的文件整体统一为 UTF-8 no BOM、LF 换行，因此不承诺整文件字节级不变。
- 重复运行不会再改动已迁移数据。

别名表在 `scripts/lib/knowledge-schema.ps1`（`KnowledgeLegacyAliases`），只供迁移使用；遇到新的历史写法应先在预览中确认，再扩展别名表与测试。

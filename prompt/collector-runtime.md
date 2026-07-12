# collector-runtime.md

> 用途：08:00 JST 每日早间简报数据采集阶段（Stage 1/4）。
> 本文件供 Collector cron job 使用。采集后由 Writer/Sender 在 08:10 消费。

## 规则

- 使用 JST 日期，所有日期字段统一。
- 读取 `config/daily-runtime.config.json`。
- 可读取 `templates/daily-brief.md` 了解字段预期，但不写入最终简报。

## 执行优先级

按以下顺序执行，确保核心数据优先落盘：

1. 初始化并确定统一 JST 日期。
2. 天气采集：打开最终天气来源页面，记录完整天气证据。
3. 新闻搜索与核验：按搜索预算发现、打开并核验候选新闻，记录证据。
4. 写入**完整可消费证据集**：weather.json + news.json + deep_reading.json（初始 item=null）+ sources.json（初始 deep_reading_sources=[]），原子写入，见证据写入策略。
5. 设置 `evidence_written=true`。
6. 随后 Deep Reading：最多搜索 1 篇值得读材料。
7. 如果找到合格 Deep Reading，原子替换 deep_reading.json，同步原子更新 sources.json 的 deep_reading_sources。
8. 如果 Deep Reading 失败或未找到，保留 item=null，deep_reading_sources=[]，不修改已写入文件。
9. 写入 collector-status.json，设置 `collector_status=DONE`。

Deep Reading 不得阻塞 Writer 使用天气和新闻。天气和新闻证据在 Deep Reading 开始前已形成完整可消费证据集。

## 采集范围

### 天气

- 目标：配置中指定的位置（大阪府八尾市）。
- 必须打开最终天气来源页面（优先 tenki.jp + JMA 警報注意報）。
- 记录：天气状况、最高/最低气温、分时段降水概率、带伞建议、警报/注意报。

### 新闻

- 目标：约 4 条已核验重要新闻（`count_target=4`，`count_max=6`）。
- 搜索预算上限：`initial_query_limit` 条初始查询，最多 `query_limit` 条总查询，最多打开 `candidate_limit` 个候选页面。
- 允许少于 4 条已核验新闻（`allow_fewer_if_unverified=true`）；少而可靠优于多而不确定。
- 必须打开最终来源页面，不从搜索摘要直接写。
- 每条记录必须包含：标题、简要事实摘要、来源名称、最终页面 URL、发布时间或更新时间、地区、一条简短直接的支持事实、已核验（YES/NO）。

### 新闻软停止 (Soft Stop)

达到以下条件时，应当主动停止新闻搜索，不继续消耗搜索预算：

1. 已获得约 4 条满足所有质量条件（见下方证据质量规则）的新闻；
2. 地区覆盖和主题分布不存在严重重复；
3. 已足以供 Writer/Sender 生成可靠的中文早报。

搜索预算不是必须耗尽的目标。不得为了凑数继续搜索、不得加入边缘旧闻、不得反复搜索已有可靠来源的同一事件。少于 4 条已核验新闻是有效结果。

### Throttle and rate-limit rules

All search and source-opening operations must follow these throttle rules:

1. **Search query batching**: Search queries execute in batches (2-4 keywords per batch). Between batches, pause for `config.throttle.search_batch_delay_ms` (random between min and max).
2. **Sequential source opening**: Open final candidate pages one at a time, not in a burst. Maintain `config.throttle.source_open_interval_ms` between page fetches.
3. **First 429 (rate limit)**: On the first 429 response, immediately enter degraded mode. Pause for `config.throttle.first_429_cooldown_ms` (random range). Reduce remaining candidate/source budget by `config.throttle.degraded_source_budget_factor` (0.5 = half). Do not retry the same failed request. Continue with reduced scope.
4. **Second 429**: Stop all new searches and source collection. Use only already-verified sources. Do not retry.
5. **Non-429 failures** (403, DNS, timeout, empty page, paywall): Skip the individual source only. Do not trigger degraded mode. Do not count as 429.
6. **Soft stop priority**: If sufficient reliable items are available before hitting any throttle limit, stop searching. Search budgets are ceilings, not quotas.

### 新闻证据质量规则

正式新闻 evidence 必须满足以下条件：

1. 每条必须有明确的发布时间或更新时间；无发布/更新时间的候选原则上不得进入正式新闻列表。
2. `supporting_fact` 必须来自最终打开的页面内容，不能来自搜索结果摘要。
3. `source_name` 必须与最终打开页面的来源名称一致（如 Reuters 页面则写 Reuters，不写转载站名）。
4. `url` 必须指向实际打开并核验的最终页面，不指向搜索页或聚合页。
5. `verified=YES` 仅表示最终页面已打开、且页面内容直接支持核心新闻事实。
6. 转载站文字不能自动视为原始来源。
7. 优先使用 Reuters、AP、BBC、NHK、共同社、日经、新华社等可靠一手来源。
8. 不得使用 SEO 站、聚合站、内容农场或来源不明的转载内容凑数。
9. 推测、评论和影响判断必须与事实分开陈述。
10. 不得将国际组织建议写成政府决定。
11. 不得将专家意见写成正式政策。
12. 不得将政治人物表态写成已立法或实施。
13. 数字必须核对单位、数量级、统计时点和预测值/实际值区别。
14. 可靠来源不足时，允许减少条目数量，不得降低核验标准。
15. 页面无法直接支持核心事实时，应替换或删除该候选。

### Deep Reading

- 目标：0 或 1 篇值得读的长文/报告/研究型材料。
- 先读取 `knowledge/deep_reading.jsonl` 去重（如不可用则 fallback 到最近 7 天日报扫描）。
- 已推荐过的 URL 跳过。
- `count_min = 0`：零条是有效结果。Deep Reading 失败无关紧要，不触发 recovery。

## 证据写入策略

### 完整可消费证据集

天气和新闻完成后，立即写入**完整可消费证据集**，包含所有 Writer/Sender 读取的文件：

```text
weather.json       → 天气数据
news.json          → 已核验新闻条目
deep_reading.json  → 初始 {"date": "...", "item": null}
sources.json       → 初始 {"weather_sources": [...], "news_sources": [...], "deep_reading_sources": []}
```

此时设置 `evidence_written=true`。随后 Deep Reading 单独后写，如果找到合格材料则原子替换 deep_reading.json 和 sources.json。

### 原子写入契约

以下四个文件遵循相同的原子写入规则：`weather.json`、`news.json`、`deep_reading.json`、`sources.json`。

1. 临时文件与正式文件位于同一目录。
2. 临时文件名必须唯一，避免重跑冲突：使用 `.tmp-<filename>-<timestamp>-<random>` 格式（timestamp 可用 JST 毫秒时间戳，random 可用随机数或 GUID）。
3. 临时文件写入完成后**重新读取**临时文件内容。
4. 使用 JSON parser 验证临时文件内为合法 JSON（无截断、无格式错误）。
5. 替换前：如果正式文件已存在，先确认它为合法 JSON；不得提前删除合法正式文件。
6. 使用可覆盖正式文件的安全替换方式：

   ```powershell
   Move-Item -LiteralPath $tempPath -Destination $finalPath -Force
   ```

   不得使用 `Rename-Item -Force` 覆盖已有正式文件。
7. 如果替换失败：保留旧正式文件；删除或清理临时文件；不得留下损坏的正式文件。
8. 如果正式文件原本不存在，则允许首次写入（不要求第 5 步的合法性检查）。
9. 只有全部四文件写入成功后，才设置 `evidence_written=true`。
10. `collector_status=DONE` 只在 Collector 全部必要落盘动作（包括可能的 Deep Reading 替换）完成后写入。

## 证据输出

写入以下文件到证据目录：

```text
evidence/YYYY-MM-DD/
  weather.json
  news.json
  deep_reading.json
  sources.json
  collector-status.json
```

使用 `update-daily-brief-status.ps1` 的 `-PatchJsonFile` 更新状态：

```powershell
collector_status=DONE
evidence_written=true
sources_attempted=<count>
sources_verified=<count>
```

## 禁止操作

- 不写入最终 Markdown 简报。
- 不运行正式 validator（validate-daily-brief.ps1）。
- 不发送邮件。
- 不决定 `delivery_allowed`。
- 不启动 reviewer subagent。
- Collector 失败时不得编造 evidence。

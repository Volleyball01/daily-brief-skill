# collector-runtime.md

共享日常质量规则见 `docs/daily-content-policy.md`；运行前读取本阶段适用的研究/写作/门禁章节，参数仍只从 canonical config 读取。

> 用途：每日早间简报数据采集阶段（Stage 1/4），按 config `schedule.collector`（config 时区）运行。
> 本文件供 Collector 定时任务使用。采集后由 Writer/Sender 在 `schedule.writer_sender` 消费。

## 运行时路径（本机 runtime contract）

- 本阶段开始时先执行一次（`<skill_root>` = 本 skill 目录，即 `SKILL.md` 所在目录）：
  ```powershell
  pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage collector
  ```
  执行环境不可靠回传 stdout 时，追加 `-OutFile "<唯一临时 JSON 路径>"`，再用 Read 读取该文件。
- 输出 JSON 就是本机路径。下文 `<runtime.xxx>` 均指该 JSON 字段（如 `<runtime.output.root>`、`<runtime.status.root>`、`<runtime.evidence.root>`、`<runtime.validator.path>`）。config 文件只提供设置，不提供任何路径。
- 文中相对写法 `evidence/YYYY-MM-DD/` 指 `<runtime.evidence.root>/YYYY-MM-DD/`；`YYYY-MM/...` 简报路径指 `<runtime.output.root>/YYYY-MM/...`。
- 退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`：立即停止本阶段并报告错误原文；不得猜测路径、不得回退到任何历史路径、不得自行创建替代目录。

## 规则

- 使用 config 中的 timezone 日期，所有日期字段统一。
- 读取 `config/daily-brief.config.json`。
- 用户偏好与运行参数只来自 `config/daily-brief.config.json`（登记在 `scripts/settings/config-rules.json` 的 `preferences`）。下文用键名引用（如 `news.count_target`），不写具体数值；数值一律以 config 为准，本文件不是第二个事实源。
- 可读取 `templates/daily-brief.md` 了解字段预期，但不写入最终简报。

## 执行优先级

按以下顺序执行，确保核心数据优先落盘（天气 + 新闻一旦核验完成立即形成完整可消费证据集，Deep Reading 是随后增强，不得推迟基础证据可见）：

1. 初始化并确定统一本地日期（config 中的 timezone）。
2. 天气采集：打开最终天气来源页面，记录完整天气证据。
3. 新闻搜索与核验：按搜索预算发现、打开并核验候选新闻，记录证据。
4. 写入**完整可消费证据集**：weather.json + news.json + deep_reading.json（初始 item=null）+ sources.json（初始 deep_reading_sources=[]），原子写入，见证据写入策略。
5. 设置 `evidence_written=true`。
6. 随后 Deep Reading（仅当 `deep_reading.enabled=true`；为 false 时跳过本步和第 7 步，保留 item=null，`deep_reading_attempted=false`，`stop_reason` 记 `deep_reading_disabled`）：找到 `deep_reading.count_target` 篇值得读材料即停止，最多 `deep_reading.count_max` 篇。
7. 如果找到合格 Deep Reading，原子替换 deep_reading.json，同步原子更新 sources.json 的 deep_reading_sources。
8. 如果 Deep Reading 失败或未找到，保留 item=null，deep_reading_sources=[]，不修改已写入文件。
9. 写入 collector-status.json，设置 `collector_status=DONE`，并写入以下**可选完整性字段**（供 Completeness Gate 与审计使用，全部可选、保持向后兼容）：
   - `discovery_languages_attempted`：本次首轮实际执行的语言数组，正常为 `["ja","zh","en"]`；某语言因搜索工具故障未执行时如实记录缺失项。
   - `news_verified_count`：最终正式排序的 verified 新闻条数。
   - `deep_reading_attempted`：Deep Reading 是否实际执行过搜索尝试（`true` / `false`）。
   - `stop_reason`：采集停止原因，例如 `count_target_reached` / `insufficient_reliable_sources` / `rate_limit_degraded` / `candidate_exhausted` / `deep_reading_not_attempted`。
   - 已有的 `sources_attempted` / `sources_verified` / `rate_limit_events` / `degraded_mode` 继续按现状写入。

Deep Reading 不得阻塞 Writer 使用天气和新闻。天气和新闻证据在 Deep Reading 开始前已形成完整可消费证据集。

## 采集范围

### 天气

- 目标：按 config `weather.locations[]` 逐地点采集；每个地点使用该条目的 `location` / `display_area`、`preferred_source` / `warning_source`、`source_priority` / `search_queries`（`nearby_reference` 仅作搜索定位上下文，不写入简报）。
- 每个地点必须打开最终天气来源页面（按 config 来源优先级）。
- 记录（每地点）：天气状况、最高/最低气温、分时段降水概率、带伞建议、警报/注意报。

### 新闻

- 目标：约 `news.count_target` 条已核验重要新闻，最多 `news.count_max` 条；`news.count_min` 为 0 时零条也是有效结果。
- 搜索预算上限：首轮 `news.initial_query_limit` 条固定查询（ja / zh / en 每语言各取第 1 条），最多 `news.query_limit` 条总查询，最多打开 `news.candidate_limit` 个候选页面。
- `news.allow_fewer_if_unverified` 为 true 时允许少于 `news.count_target` 条；少而可靠优于多而不确定。
- 必须打开最终来源页面，不从搜索摘要直接写。
- 每条记录必须包含：标题、简要事实摘要、来源名称、最终页面 URL、发布时间或更新时间、地区、一条简短直接的支持事实、已核验（YES/NO）。

### 新闻搜索流程

#### 三语首轮搜索

1. `discovery_queries` 按 ja、zh、en 三个分桶组织，每种语言是一个数组。
2. 首轮只执行每个语言数组的第 1 条查询，共 3 条。三种语言都必须实际执行，不能只选择其中两种。
3. 遵守现有 batch pacing、source interval 和 429 降级规则。
4. 将结果合并为候选池。
5. 按事件去重：同一事件多来源应聚合为一个候选簇，不按 URL 简单去重。
6. 如果某一语言的首轮查询因搜索故障未返回结果，不得自动跳过该语言的配额；可以在后续补充查询中选择该语言的其他查询词重试。

#### 核验前粗排

核验前只允许使用搜索阶段可安全观察到的低置信度信息进行粗排：
- 来源是否明显可靠。
- 标题和发布日期提示是否新近。
- 所属地区。
- 是否与已有候选重复。
- 标题是否明确表现为常规更新或潜在重大事件。
- 是否有多个不同可靠来源同时报道同一事件。

核验前禁止：
- 把搜索摘要中的伤亡、人数、金额或政策状态当作已确认事实。
- 根据未经打开页面确认的数字做精确重要性排名。
- 为了计算媒体覆盖密度额外无限搜索。

粗排只决定"先打开谁"，不决定最终入选。

#### 条件补充搜索

首轮合并去重并粗排后，检查是否满足补充查询触发条件：
- `candidate_pool_insufficient`：首轮去重后没有足够高质量候选支撑后续核验。
- `priority_region_gap`：`news.region_order` 前两位中存在完全未覆盖地区，且该地区可能有重要候选。
- `high_impact_gap`：首轮候选全部偏常规，缺少任何可能具有大规模、历史性或系统性影响的候选。

满足至少一个条件时，从 `supplement_queries` 中选择最能补足当前缺口的查询执行，但：
- 最多执行 `news.supplement_queries.max_queries` 条补充查询。
- 每执行一条后合并结果、事件级去重、重新粗排，再判断是否需要执行下一条。
- 一条补充查询已解决缺口时立即停止补搜。
- 预算安全：`news.initial_query_limit + news.supplement_queries.max_queries <= news.query_limit - 2`（validate-config 规则 `news-query-budget-safety` 保证），至少保留 2 条查询额度用于补找可靠原始来源或替换失败来源。
- 三个触发条件只决定是否补搜，不决定最终扩容。

#### 顺序核验

按粗排顺序逐个打开最终来源页面，严格遵守现有 evidence 质量规则：
- 必须打开最终页面。
- `supporting_fact` 来自页面正文。
- 时间、数字、单位和政策状态需要核对。
- 失败源直接跳过；429 按既有规则降级。
- 只将 `verified=YES` 的候选进入正式候选池。

#### 核验后正式排序

只有完成最终页面核验后，才能按以下维度正式排序：
1. **实质性时效**：最新实质性进展越近，优先级越高。
2. **影响规模**：已核验的受影响人数、范围或关键系统影响。
3. **历史性**：已由可靠页面确认的首次、里程碑或制度性变化。
4. **系统性影响**：跨国、跨市场、关键基础设施或长期政策影响。
5. **来源支持**：可靠一级来源的直接支持和独立交叉印证。
6. **地区与主题平衡**：用于打破相近候选之间的平局，不覆盖前五项的重要性判断。

不设置固定话题优先级，不预设战争、科技、医学、经济谁天然更重要。

### 新闻软停止 (Soft Stop) 与替换

#### 达到目标条数后的有限前瞻

获得 `news.count_target` 条 verified 候选后，不立即机械停止。检查粗排列表中是否仍有候选具备"合理可能明显优于当前最低项"的迹象。如果有：
- 最多再核验 `news.selection_policy.post_target_lookahead_limit` 个候选。
- 不超过 `candidate_limit`。
- 若新候选正式排序更高，替换当前最低项。
- 若没有更优候选，保留已选条目并软停止。

如果剩余候选明显是重复、低质量、过期或常规更新，则不执行前瞻核验，直接软停止。

#### 默认替换原则

`news.selection_policy.better_candidate_action`（`replace_lowest_ranked`）：发现更好的候选时，默认替换当前最低排名条目，不默认增加条数。达到目标条数后，更优候选优先替换弱项，而不是直接扩容。

#### 扩容到目标条数以上（例外路径）

扩容是例外路径，必须先完成替换判断。候选只有同时满足以下条件，才可以作为超出 `news.count_target` 的条目：
1. 已完成最终页面核验。
2. 与已选条目是独立事件，不是同一事件的另一个角度。
3. 本身属于异常重大事件，而不是单纯为了地区平衡。
4. 当前已选条目都达到正常质量，不存在明显应被替换的弱项。
5. 至少满足下列高重要性锚点中的两项：
   - 已核验影响规模明显高于普通候选，或影响多个国家/关键系统。
   - 已核验为历史首次、重大里程碑或制度性变化。
   - 存在明确的跨国、系统性或持续公共影响。
   - 有新的重大实质性进展，并得到可靠来源直接支持。
   - 有至少两个相互独立的可靠来源交叉支持核心事实。

限制：
- `region_gap` 不能单独触发扩容。
- 每个候选只判断一次，不做递归追加循环。
- 最终总数不得超过 `news.count_max`（`news.selection_policy.expansion.max_count` 与之相同）。
- 找不到满足条件的额外条目时，`news.count_target` 条是正常成功结果。

#### 时效性规则

- 候选每条应记录内部临时字段（不进入 evidence schema）：
  - `latest_substantive_update_at`：最新实质性进展时间。
  - `publication_time`：页面发布时间。
  - `recency_class`：`current | recent | stale`。
- `current`：最新实质性进展在 `news.timeliness.current_hours` 小时内。
- `recent`：最新实质性进展在 `current_hours` 到 `news.timeliness.recent_hours` 小时之间，仍可候选，但同等重要性下低于当日进展。
- `stale`：超过 `recent_hours` 小时且没有新的实质性进展，原则上不入选。
- 页面今天发布但只回顾旧事件，不得自动归为 `current`。
- `hard_expired`：超过 `news.timeliness.hard_expiry_days` 天且无新的重大实质性进展，直接排除。只有出现新的重大实质性进展时，才按该新进展重新判断。
- `news.timeliness.use_latest_substantive_update` 为 true 时：优先使用最新实质性进展时间而非文章发布日期。

搜索预算不是必须耗尽的目标。不得为了凑数继续搜索、不得加入边缘旧闻、不得反复搜索已有可靠来源的同一事件。少于 `news.count_target` 条已核验新闻是有效结果。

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
7. 优先使用 `news.preferred_sources` 中的可靠一手来源；名单之外的可靠一手来源仍可入选。
8. 不得使用 SEO 站、聚合站、内容农场或来源不明的转载内容凑数。
9. 推测、评论和影响判断必须与事实分开陈述。
10. 不得将国际组织建议写成政府决定。
11. 不得将专家意见写成正式政策。
12. 不得将政治人物表态写成已立法或实施。
13. 数字必须核对单位、数量级、统计时点和预测值/实际值区别。
14. 可靠来源不足时，允许减少条目数量，不得降低核验标准。
15. 页面无法直接支持核心事实时，应替换或删除该候选。

### Deep Reading

- `deep_reading.enabled=false`：整段跳过，不搜索（见执行优先级第 6 步）。
- 目标：找到 `deep_reading.count_target` 篇值得读的长文/报告/研究型材料即停止，最多 `deep_reading.count_max` 篇；优先 `deep_reading.freshness_days` 天内的内容。
- 先读取 `knowledge/deep_reading.jsonl` 去重（只读，不写回；如不可用则 fallback 到最近 `deep_reading.dedupe_days` 天日报扫描）。
- 已推荐过的 URL 跳过。
- `deep_reading.count_min` 为 0 时零条是有效结果。Deep Reading 失败无关紧要，不触发 recovery。

## 证据写入策略

### 完整可消费证据集

天气和新闻完成后，立即写入**完整可消费证据集**，包含所有 Writer/Sender 读取的文件：

```text
weather.json       → 天气数据
news.json          → 已核验新闻条目
deep_reading.json  → 初始 {"date": "...", "item": null}
sources.json       → 初始 {"weather_sources": [...], "news_sources": [...], "deep_reading_sources": []}
```

`weather.json` 统一为 `{ "date", "locations": [...] }`：单/多地点同一结构，每地点一条，字段含 `location` / `display_area` / `role`（self|partner）/ `weather` / `high_temp` / `low_temp` / `precipitation` / `warning` / `umbrella_advice` / `sources[]`，字段名与四阶段设计文档一致。

此时设置 `evidence_written=true`。随后 Deep Reading 单独后写，如果找到合格材料则原子替换 deep_reading.json 和 sources.json。

### 原子写入契约

以下四个文件遵循相同的原子写入规则：`weather.json`、`news.json`、`deep_reading.json`、`sources.json`。

1. 临时文件与正式文件位于同一目录。
2. 临时文件名必须唯一，避免重跑冲突：使用 `.tmp-<filename>-<timestamp>-<random>` 格式（timestamp 可用 config 时区毫秒时间戳，random 可用随机数或 GUID）。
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

collector-status.json 的完整性字段（`discovery_languages_attempted` / `news_verified_count` / `deep_reading_attempted` / `stop_reason`）只写入 collector-status.json 本身，不需要进入 status/YYYY-MM-DD.json。

## 禁止操作

- 不写入最终 Markdown 简报。
- 不运行正式 validator（validate-daily-brief.ps1）。
- 不发送邮件。
- 不决定 `delivery_allowed`。
- 不写入、不追加、不修改 `knowledge/*.jsonl`（weather / deep_reading / events 索引由周报通过 `append-knowledge.ps1` 统一维护）；仅允许读取 `knowledge/deep_reading.jsonl` 用于去重。
- 不启动 reviewer subagent。
- Collector 失败时不得编造 evidence。

## Topic Library 与独立发现查询（Issue #42）

查询权威键：`news.discovery_queries.ja`、`news.discovery_queries.zh`、`news.discovery_queries.en` 与 `news.supplement_queries.queries`；按已有三语首轮、补充触发和预算规则执行。

读取 `deep_reading.topic_queries` 与 `deep_reading.selection_priority`：按 priority 中的顺序排列主题，未列入 priority 的主题按库内顺序追加；priority 为空时直接使用库内顺序。沿用 `docs/daily-content-policy.md` Deep Reading 的按日期轮换主题规则。仅从库中选择，不从平铺查询推断主题。
Topic Library 可以为零，绝不恢复默认主题。`deep_reading.discovery_queries` 是独立通用发现 fallback：没有主题或主题查询没有合格结果时，若非空且 enabled=true，可在现有搜索预算内使用；也为空时产出合法 deep_reading=null，交给 Writer 表示今日暂无合适推荐。disabled 时不搜索，也不使用 fallback。
迁移明确从旧运行库 4 主题与完整库 6 主题收敛到完整的 6 主题及原 selection_priority；这是可见的行为收敛。

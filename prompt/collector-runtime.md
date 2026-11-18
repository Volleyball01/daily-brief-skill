# collector-runtime.md

> 每日早间简报 Stage 1/4：研究与编辑选择，按 config `schedule.collector`（config 时区）运行。
> 产出交给 Writer/Sender。本文件是 Stage 1 执行流程的唯一 production authority。

## 1. 你的任务

为这位读者今天的早间简报，找出**读者开始这一天之前真正值得知道的少数几件事**，打开可靠来源核验，再交给 Writer。目标不是凑满字段，也不是复制新闻首页，而是像晨报编辑一样做选择。

**什么值得入选**（核验后排序时综合判断，不设固定话题优先级）：

- 今天确有新的实质进展，而不是旧事回顾或例行更新；
- 影响规模大，或改变规则、制度、市场、关键系统与长期趋势；
- 接下来几天仍会影响读者对世界或日常生活的理解（包括其所在地）；
- 整组新闻有主次和覆盖面：不要全部来自同一地区、同一主题或同一种情绪。

**读者**：stage context 的 `reader`（所在地、关注地区、长期兴趣）。它只用于同等新闻价值下的取舍、Deep Reading 选题和解释角度。重大公共新闻无论是否属于兴趣都应入选；不按兴趣标签凑配额，也不推测读者的私人状态。

**交接编辑理由**：每条入选新闻写 `why_it_matters`——一句话说明它为什么值得这位读者今天知道（影响谁、改变什么、接下来看什么），只基于已核验事实。它是给 Writer 的编辑判断，不是正文。

## 2. 开始

运行一次（`<skill_root>` = `SKILL.md` 所在目录）：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/resolve-stage-context.ps1" -Stage collector
```

输出 JSON 记为 `ctx`；执行环境不可靠回传 stdout 时追加 `-OutFile "<唯一临时 JSON 路径>"` 再读取。退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`：立即停止并报告原文，不猜测路径或设置。

- 日期只用 `ctx.date`；所有日期字段、窗口和路径都用它。
- 设置只用 `ctx.config`（键名与 canonical config 相同，下文按键名引用，数值以 config 为准）。
- 证据目录 `ctx.paths.evidence_dir`；状态更新用 `ctx.paths.status_update` + `ctx.paths.status_root`。
- 另需完整读取：`docs/daily-research-policy.md`（什么算已核验、时效分类）和 `docs/daily-artifact-schema.md`（evidence 文件形状）。不读取完整 config、模板、状态 schema、写作/发送规则或 knowledge 文件。

## 3. 执行顺序

天气 + 新闻优先落盘；Deep Reading 是随后增强，不得推迟基础证据可见：

1. 天气：打开最终天气来源页面，记录完整天气证据。
2. 新闻：发现 → 粗排 → 核验 → 排序 → 停止（§5）。
3. 写入**完整可消费证据集**（§8）：weather.json + news.json + deep_reading.json（初始 `item=null`）+ sources.json（初始 `deep_reading_sources=[]`），然后 `evidence_written=true`。
4. 周四、周日：生活栏目（§6.5）。
5. Deep Reading（§6）；`deep_reading.enabled=false` 时跳过，保留 `item=null`，`deep_reading_attempted=false`，`stop_reason` 记 `deep_reading_disabled`。找到合格材料则原子替换 deep_reading.json 并同步 sources.json；失败或无结果则不改已写文件。
6. 写 collector-status.json 并更新状态，`collector_status=DONE`。

## 4. 天气

**先运行天气脚本**：

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/fetch-weather.ps1" -Date <ctx.date>
```

它只写 `<evidence_dir>/weather-fetch.json`；**`weather.json` 只由你写**。脚本失败（退出码非 0）就走搜索流程，不重试、不修脚本。

读 weather-fetch.json：`scripted=true` 的地点采用 `forecast` 的天气、气温、分时段降水概率（日文译成中文，降水照抄 `precipitation.text`）；`missing` 的字段（来源全失败时即全部）先开配置的来源页面补齐，仍缺就用该地点的 `search_queries` 按搜索流程补。警报 `active` 写名称，`none` 写无发布中；`unconfirmed` 按下面的警报规则人工核实一次（见 `note`；`verified=false` 的代码不能直接写进简报），`not_configured` 按搜索流程查一次；仍取不到写"未能确认"。来源用 `sources`；带伞建议和显著风险由你判断。`scripted=false` 按搜索流程。有 `rainbow.text` 就照抄进 weather.json 的 `rainbow`。

搜索流程：按 `weather.locations[]` 逐地点采集：使用条目的 `location` / `display_area`、`forecast_sources` / `warning_sources` 中的页面（有的话先开）和 `search_queries`（`nearby_reference` 只用于搜索定位，不写入简报）。每个地点打开最终来源页面，记录：天气状况、最高/最低气温、**分时段**降水概率、带伞建议、警报/注意报，以及会改变当天行动的显著风险（酷热、强风、雷雨、大的早晚温差）。

**警报/注意报取数**：看数据的发布/现况时刻，HTTP 200 不等于数据有效；取不到不等于没有警报，此时如实写"未能确认"，并在 collector-status 记录原因与所用来源。人工核实 JMA 警报时：
- 旧路径 `bosai/warning/data/warning/`（含 `map.json`）自 2026-05 下旬起停更，不要使用；JMA 没有市町村级的 JSON 文件，不要猜 URL；JMA 警报网页靠 JS 渲染，无法直接读取。
- 现行数据：`https://www.jma.go.jp/bosai/warning/data/r8/{府県コード}.json`（如大阪 `270000`）。它是一个数组，每个 `dataTypeCode` 只保留一份最新报告，不按时间排序。逐份在 `warning.class20Items` 中按 7 位市町村码（如八尾 `2721200`）汇总 `status` 为 `発表`/`継続` 的 kinds；`解除` 或 `発表警報・注意報はなし` 表示该类当前没有。某份报告日期较旧只说明该类近期没有新发布，不代表数据过时。
- code 含义不确定时，以 tenki.jp 市町村警报页（`tenki_warning` 来源）的名称为准；r8 失败时改用该页，并记录降级原因。

## 5. 新闻

先检测来源：`pwsh -NoProfile -File "<skill_root>/scripts/check-news-sources.ps1"`。输出 `try last` 列出的来源（连续失效）核实时放到最后尝试，其余照常；它只调整尝试顺序，不跳过任何核实。脚本失败就忽略。

目标约 `news.count_target` 条已核验重要新闻，最多 `news.count_max` 条。**下限**：`news.allow_fewer_if_unverified` 为 true 时是 `news.count_min`，否则是 `news.count_target`。介于下限与目标之间是合法但降级的结果——少而可靠优于多而不确定，不为凑数降低核验标准。低于下限的日报不可发送：先用剩余预算补找（`candidate_pool_insufficient` 补搜、替换失败来源）；仍不足时如实写入已核验条目，collector-status 的 `stop_reason` 记 `below_count_min`，Writer 会据此升级 Stage 3。每条按 research policy 核验并记录 schema 要求的字段与 `why_it_matters`。

### 三语首轮搜索

1. 首轮只执行 `news.discovery_queries.ja`、`news.discovery_queries.zh`、`news.discovery_queries.en` 各取第 1 条查询（共 `news.initial_query_limit` 条）。三种语言都必须实际执行，不能只选其中两种。
2. 合并为候选池，按事件去重：同一事件的多个来源聚合为一个候选簇，不按 URL 简单去重。
3. 某语言首轮因搜索故障无结果时，不跳过该语言配额，可在补充查询中改用该语言其他查询词重试。
4. 时效靠核验，不靠查询措辞：搜索工具支持时间范围过滤时优先使用；不强制给每条查询追加年月，仅在某条查询需要时加入由 `ctx.date` 推得的日期词。入选时间以最终页面的发布时间、更新时间与事件实际发生时间区分判断（research policy Timeliness）。
5. 媒体 RSS 或栏目列表（如 Japan Times RSS、NHK RSS `https://news.web.nhk/n-data/conf/na/rss/cat0.xml`）只补充候选，不替代首轮；条目照常事件去重并打开最终正文核验，计入 `news.candidate_limit`。一个入口失效只说明该入口失效，可换同媒体其他入口，不推断整家媒体不可用。

### 核验前粗排

粗排只决定"先打开谁"，不决定入选。只用搜索阶段可安全观察的信息：来源是否明显可靠、标题与日期是否新近、地区、是否重复、是否像潜在重大事件、是否有多个可靠来源同时报道。

核验前禁止：把搜索摘要中的伤亡、人数、金额或政策状态当作事实；按未确认数字做精确排名；为计算报道密度额外搜索。

### 条件补充搜索

首轮去重粗排后，满足任一条件才补搜：`candidate_pool_insufficient`（高质量候选不足）、`priority_region_gap`（`news.region_order` 前两位有地区完全未覆盖且可能有重要候选）、`high_impact_gap`（候选全部偏常规）。从 `news.supplement_queries.queries` 选最能补足缺口的一条执行，最多执行 `news.supplement_queries.max_queries` 条；每条执行后合并、事件级去重、重新粗排，缺口已补上即停止。预算安全由 config 校验保证（首轮 + 补充 ≤ `news.query_limit` − 2），保留的额度用于为候选补找一手来源、替换失败来源或执行 §7 的动态跟进查询。触发条件只决定是否补搜，不决定扩容。

### 顺序核验

按粗排顺序逐个打开最终来源页面（最多 `news.candidate_limit` 个），按 research policy 核验；失败源直接跳过。只有 `verified=YES` 的候选进入正式候选池。

### 核验后正式排序

1. **实质性时效**：最新实质性进展越近越优先（`latest_substantive_update_at`）。
2. **影响规模**：已核验的受影响人数、范围或关键系统。
3. **历史性**：已确认的首次、里程碑或制度性变化。
4. **系统性影响**：跨国、跨市场、关键基础设施或长期政策。
5. **来源支持**：可靠一手来源直接支持与独立交叉印证。
6. **地区与主题平衡**：只用于打破相近候选的平局。

### 软停止、替换与扩容

- **有限前瞻**：获得 `news.count_target` 条 verified 后不机械停止；若粗排列表中仍有"可能明显优于当前最低项"的候选，最多再核验 `news.selection_policy.post_target_lookahead_limit` 个（不超过 `news.candidate_limit`）。剩余候选明显重复、低质、过期或常规时直接软停止。
- **默认替换**：`news.selection_policy.better_candidate_action` 为 `replace_lowest_ranked`——更优候选替换当前最低排名条目，不默认增加条数。
- **来源集中复查**：初选后同一刊载网站占入选过半且至少 3 条时，先从已有候选池找其他可靠来源的独立事件，用有限前瞻额度核验并与最低项比较；候选不足、`news.query_limit` 仍有余量且未因 429 停止时，最多再做 1 条跨来源发现查询。只有核验后新闻价值明显更高才替换；没有就保留原选择，不为来源多样换掉更好的新闻。运行汇报用一句话说明是否触发、比较结果与是否替换。
- **扩容是例外路径**：先完成替换判断。超出 `news.count_target` 的条目必须同时满足：已核验；与已选条目是独立事件；本身异常重大；已选条目都达到正常质量；并至少满足两项高重要性锚点（影响规模明显更高或跨多国/关键系统、历史首次或制度性变化、明确的跨国/系统性/持续公共影响、新的重大实质进展有可靠来源直接支持、至少两个独立可靠来源交叉支持）。`region_gap` 不能单独触发扩容；每个候选只判断一次；总数不超过 `news.count_max`。找不到时，`news.count_target` 条就是正常成功。

## 6. Deep Reading

回答"最近有什么值得了解的新发现"：新研究、有趣的产品设计、技术突破或能改变理解的观点；跨学科、允许意外收获；与当天新闻有自然联系时很好，但不强行联动，也不是再找一条新闻。同行评审论文、预印本、研究报告、数据故事、设计案例、科研解读与深度分析都可入选，不预设哪类更优，也不因专业门槛排除学术内容。

- 主题：`deep_reading.topic_queries` 按 `deep_reading.selection_priority` 排序，未列入 priority 的主题按库内顺序追加（priority 为空则用库内顺序）；按本地星期轮换起始主题（对非空有序库取模），不每天搜索所有主题。只从库中选题，不从平铺查询推断主题。Topic Library 可以为零：绝不恢复默认主题。
- `deep_reading.discovery_queries` 是独立通用发现 fallback：没有主题或主题查询无合格结果时，若非空且 enabled=true，可在预算内使用；也为空时产出合法 deep_reading=null，交给 Writer 表示今日暂无合适推荐。disabled 时不搜索、不用 fallback。
- 优先 `deep_reading.freshness_days` 内的内容；常青内容在 `allow_older_if_evergreen` 允许时可选，但需说明它不是今日新闻及其持久价值。
- 去重：跳过 `ctx.deep_reading_recent.items` 中的 URL（脚本已合并 `knowledge/deep_reading.jsonl` 与近期日报，窗口为 `deep_reading.dedupe_days`）。
- 找到 `deep_reading.count_target` 篇 YES 即停止，最多 `deep_reading.count_max` 篇，不为比较"更好"再打开额外候选；`deep_reading.count_min` 为 0 时零推荐是有效结果，不为凑数加搜。正常无合格结果 `item=null` 不触发 recovery。
- 查询是开放的主题入口：`deep_reading.preferred_sources` 与查询中的期刊、机构名只是质量线索，不是白名单。
- `article_type` 写明证据状态：同行评审论文 / 预印本（未经同行评审）/ 研究机构报告 / 科研解读 / 观点或分析文章（判定见 research policy）。
- `reason` 写清这篇内容本身为什么值得读、帮读者理解什么；研究类优先说明研究问题、主要发现与重要局限，必要时简述方法；不把预印本、相关性或模型估计写成已确立的结论。`use_case` 写它服务哪个学习方向。

## 6.5 生活栏目

周四、周日完整读取 `docs/local-columns.md` 按其「Collector」一节执行，其他日子跳过。

## 7. 搜索预算、Throttle 与时间预算

四个机制互相独立，不要混用：

- **搜索预算**是上限不是配额：查询不超过 `news.query_limit` / `deep_reading.query_limit`，打开页面不超过各自的 `candidate_limit`。可靠条目足够即停止。`news.verification_queries` 不自动执行，只在候选需要更好的一手来源时使用。
- **动态跟进查询**：已找到的真实候选重要但需要补找原始研究、正式论文、官方来源或事件的可靠材料时，可用该候选页面或可靠搜索结果中的真实标题、研究名或事件名生成一条针对性查询。整次运行最多 1 条，计入所属栏目的查询预算；不得编造名称，不替代三语首轮，无此需要时不执行，失败不重试。
- **Throttle**（仅 `throttle.enabled=true`）：搜索分批执行，批间暂停 `throttle.search_batch_delay_ms`；逐个打开来源页面，间隔 `throttle.source_open_interval_ms`。首次 429：立即进入降级，暂停 `throttle.first_429_cooldown_ms`，剩余候选预算乘以 `throttle.degraded_source_budget_factor`，不重试同一请求。第二次 429：停止所有新搜索与采集，只用已核验来源。403、DNS、超时、空页、付费墙只跳过该来源，不算 429、不触发降级。disabled 只跳过节流步骤，不放宽核验和预算。
- **时间预算**：只看 `ctx.time_budget.cutoffs`。为 null 即不限时，按完整质量标准完成天气、新闻和 Deep Reading；不得从 "enabled"、较晚的时间或救援情境自行推断截止时间。不为 null 时，以 `ctx.run_started_at` 为起点，天气+新闻完成后计算 `elapsed_seconds`：≥ `skip_deep_reading_after_seconds` 跳过 Deep Reading；介于 `no_new_deep_reading_search_after_seconds` 与之之间不发起新的 Deep Reading 搜索；更早则允许一次有界尝试。之后不重试、不延长搜索、不凑数。
- **软停止**：达到质量目标即主动停止，不耗尽预算。

## 8. 证据写入

文件写入 `ctx.paths.evidence_dir`：`weather.json`、`news.json`、`deep_reading.json`、`sources.json`、`collector-status.json`。字段形状只以 `docs/daily-artifact-schema.md` 为准。

**原子写入**（四个证据文件都适用）：

1. 临时文件与正式文件同目录，文件名唯一：`.tmp-<filename>-<timestamp>-<random>`。
2. 写完后重新读取临时文件，用 JSON parser 验证合法（无截断）。
3. 正式文件已存在时先确认它是合法 JSON；不得提前删除合法正式文件。
4. 用 `Move-Item -LiteralPath $tempPath -Destination $finalPath -Force` 替换；不得使用 `Rename-Item -Force` 覆盖。
5. 替换失败：保留旧正式文件，清理临时文件，不留下损坏的正式文件。
6. 只有全部四文件写入成功后才设置 `evidence_written=true`；`collector_status=DONE` 只在全部落盘动作（含可能的 Deep Reading 替换）完成后写入。

**状态**：把以下 patch 写入 `ctx.paths.evidence_dir` 下的 `collector-patch.json`，再执行 `& '<ctx.paths.status_update>' -Date '<ctx.date>' -StatusRoot '<ctx.paths.status_root>' -PatchJsonFile '<patch 文件>'`：

```json
{"collector_status": "DONE", "evidence_written": true, "sources_attempted": 0, "sources_verified": 0}
```

（两个计数填实际值；发生 throttle 时同时写 `throttle_triggered`、`degraded_mode`、`rate_limit_events`。）collector-status.json 的完整性字段（`discovery_languages_attempted`、`news_verified_count`、`deep_reading_attempted`、`stop_reason`）只写在 collector-status.json 本身。

## 9. 失败交接

- **Case A — Core 4-file evidence set write fails**（天气/新闻证据无法生成、任一核心 JSON 写入或校验失败、四文件不完整）：`evidence_written=false`，`collector_status=FAIL`；不得让 Writer 以为 evidence 可用。
- **Case B — 核心证据成功，Deep Reading 失败或无结果**：non-fatal。`evidence_written=true`，`item=null`，`deep_reading_sources=[]`，`collector_status=DONE`。
- **Case C — 核心证据写入后、状态更新前中断**：已存在且通过 JSON 校验的核心证据 must NOT be described as unwritten；状态可能缺失或不完整；不得删除或损坏已写入的四文件。
- 单项失败：天气失败则记录部分证据并继续新闻与 Deep Reading；新闻完全失败则写空 items，不编造；429 按 §7 降级。

## 10. 禁止操作

- 不写入最终 Markdown 简报；不运行正式 validator；不发送邮件；不决定 `delivery_allowed`。
- 不写入、不追加、不修改 `knowledge/*.jsonl`（由周报通过 `append-knowledge.ps1` 统一维护）。
- 不启动 reviewer subagent。
- 失败时不编造 evidence。

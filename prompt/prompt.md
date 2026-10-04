使用 `daily-brief` skill 生成并发送今日早间简报。

> Legacy 单阶段完整维护 / 调试 prompt（读取 `config/daily-brief.config.json`）。生产使用四阶段入口（`prompt/collector-runtime.md` 等）。用户偏好在两份 canonical config 中由 `scripts/validate-config.ps1` 保证同值，本文件只引用键名。

主控 controller = 执行本任务的 Agent（由用户 Agent 平台上的定时任务决定，本仓库不指定、不路由；见 `docs/deployment-modes.md`）。
写作方式由 `config.writer_pipeline.mode` 控制。当前若为 `inline`，主控 controller 自行完成写作，不启动 writer subagent；若为 `pipeline`，才按 primary writer → fallback writer → 主控自写模式执行。
日常发送前不启动 reviewer 子代理。

读取并遵守：

```text
<skill_root>\SKILL.md
<skill_root>\docs\daily-content-policy.md
<skill_root>\docs\four-stage-runtime-design.md
<skill_root>\config\daily-brief.config.json
```

`<skill_root>` = 本 skill 目录（`SKILL.md` 所在目录）。本机路径（输出目录、状态目录、validator、邮件工具）不在 config 中，开始时执行一次 `pwsh -NoProfile -File "<skill_root>\scripts\resolve-runtime.ps1" -Stage writer`，下文 `<runtime.xxx>` 均指其输出 JSON 字段；退出码非 0 或输出 `RUNTIME_CONFIG_ERROR` 即停止运行，不得猜测或替换路径。

配置是来源、数量、搜索预算、validator 调用契约、发送方式和状态字段的唯一依据。正常运行中不得修改 skill、config 或 template。

## A. 初始化

1. 获取系统时间并转换为配置中的 `timezone`。
2. 由同一个本地日期生成标题、星期、天气与新闻日期、目录、文件名和邮件标题。
3. 读取模板（`<runtime.template.path>`），确认输出路径（`<runtime.output.root>`）、validator（`<runtime.validator.path>`）和邮件命令（`<runtime.email.command>`）。
4. 记录本次运行身份：
   - 主控 controller：执行本任务的 Agent — **主任务（`schedule.collector` 起）**
   - 日常 reviewer：不启动；`reviewer_status` 仅作兼容字段，完成自检后写 `SKIPPED`
   - recovery 定时任务（`schedule.recovery`）由 `scripts/recover-daily-brief.ps1` 独立执行，详见 `prompt/recovery-policy.md`，与本主任务 session 无关。
5. 记录 `run_started_at`（当前 config 时区时间），用于标题日期、文件名日期、邮件标题和后续粗略耗时判断。`run_started_at` 只用于本次运行上下文，不新增 status JSON 字段。不允许为了计时频繁调用 Get-Date 或其他时间工具。
6. 读取 `status` 配置，在 `<runtime.status.root>/yyyy-MM-dd.json` 创建初始状态文件，`run_started=true`，`validator_status=PENDING`，`reviewer_status=PENDING`，`self_check_status=SKIPPED`，`gate_status=PENDING`，`throttle_triggered=false`，`degraded_mode=false`，`rate_limit_events=0`，`sources_attempted=0`，`sources_verified=0`，`run_type="main"`。

## B. 采集与写作

### 慢速执行与主动节流规则

本规则的目的是避免短时间窗请求突发触发 provider 限流算法（burst detection），而非耗尽长时配额。

- **批次节流**：每批搜索（通常 2-4 个关键词）之间暂停 3-5 秒，再发起下一批。
- **顺序打开**：最终候选页面一个一个打开，不并发。不要为了凑数打开边缘候选。
- **第一次 429 → 降级模式**：遇到第一个 429 时立即进入降级模式。暂停 20-30 秒，剩余 source budget 减半。**不得 retry 同一失败请求**，只在缩减预算内继续处理已发现或高质量候选。降级是范围收缩 + 可靠性模式切换，不是 retry loop。
- **第二次 429 → 停止收集**：遇到第二个 429 时完全停止新源收集。只使用已验证源生成。如果最低源数不达标，标记人工审查，不发送。
- **质量优先停止**：如果正式简报在达到任何限制前已有足够可靠条目，停止搜索。较短但可靠的简报是可接受的。

非限流失败（403、DNS、超时、空 HTML、付费墙）直接跳过该源，不触发降级模式。降级模式仅用于真 429 事件。

节流参数不应设为 `0` 作为隐性关闭手段。如需关闭，使用 `throttle.enabled: false` 做 prompt/config 层软回滚（agent 跳过主动节流步骤，其余规则保持有效）。

### 天气

遍历配置 `weather.locations[]` 中的每个地点逐地点采集：每地点按该条目的 `location` / `display_area`、`source_priority` / `search_queries` 查询（`nearby_reference` 仅作搜索定位上下文，不写入简报正文），主预报和官方警报按配置优先级处理，填写全部 `required_fields`；无法核验时写"数据暂无法获取"，不得猜测。

标题图标 `{{weather_icon}}` 按 `locations[]` 中 `role=self` 的首个地点的已核验天气文本选取，整节共享一个图标。从 `weather.icon_map`（默认推荐）或 `weather.icon_allowed_aliases`（允许变体）中选择最贴切的标题图标。不得为了选择图标增加额外搜索，不得选择与天气无关的装饰图标。无法判断时使用未知 fallback。

可用图标（含默认推荐和允许变体）：

- 晴：☀️ 🌞
- 晴时多云：⛅ 🌤
- 晴转多云：⛅ 🌤
- 多云：☁️ 🌥
- 阴：☁️ 🌫️
- 雨：🌧 ☔ 🌂
- 雷雨：⛈ ⚡
- 雪：❄️ 🌨
- 雾：🌫
- 未知：🌤

将模板中的 `{{weather_icon}}` 替换为选定图标。

### 新闻

按三语渐进式预算搜索（`news.query_limit`、`news.candidate_limit`）：

1. 首轮从 `news.discovery_queries` 的 ja、zh、en 三个分桶各取第 1 条查询，共 `news.initial_query_limit` 条。三种语言都必须实际执行，不能只选其中两种。结果合并后按事件去重。
2. 核验前粗排：只使用来源可靠性、标题新近程度、地区覆盖、事件级去重和潜在影响信号等低置信度信息决定打开顺序。禁止把搜索摘要当真、根据未打开页面排精确优先级。
3. 首轮不足时检查补充触发条件（`candidate_pool_insufficient`、`priority_region_gap`、`high_impact_gap`），满足时最多执行 `supplement_queries.max_queries` 条补充查询。预算安全：`initial_query_limit + max_queries <= query_limit - 2`。
4. 按粗排顺序逐个打开最终页面核验。核验后按实质性时效、已验证影响规模、历史性、系统性影响、来源支撑、地区与主题平衡（仅破平局）正式排序。
5. 达到 `news.count_target` 后执行有限前瞻：最多再核验 `post_target_lookahead_limit` 个候选，更优候选替换最低排名项，不默认追加。
6. 仅当已选 `news.count_target` 条均达标且新增候选为独立异常重大事件时，才可例外扩容（总数不超过 `news.count_max`）。地区缺口不能单独触发扩容。
7. 时效性依据 `latest_substantive_update_at`：`news.timeliness.current_hours` 小时内 = current，`current_hours` 到 `news.timeliness.recent_hours` 小时 = recent（同等重要性下低于当日），超 `recent_hours` 小时无新进展 = stale 不入选，超 `news.timeliness.hard_expiry_days` 天 = hard_expired（除非有新的重大实质性进展）。页面今天发布但只回顾旧事件不自动归为 current。
8. 每个候选只记录：简报标题、来源页面标题、URL、时间、一个简短支持事实、`YES / NO`。仅保留 `YES`，最多 `news.count_max` 条；允许少于目标或为零。

### 阶段时间预算

本规则是 prompt 层行为约束，不是秒级实时监控或 runtime cancellation。

当前 `time_budget.active_profile` 由 config 控制。先读取 active profile 对应对象：

- 若 active profile 不存在，或 profile 中没有 `after_weather_news` / `after_deep_reading` 等时间预算字段，则视为**无时间限制**。继续完整执行配置允许的天气、新闻与 Deep Reading 流程，不应用 120/160 秒截断。
- 只有当 active profile 明确提供时间预算字段时，才采用以下规则。`enabled` 只表示该 profile 可作为当前配置使用，不得单独解释为启用 120/160 秒截断。

启用时间预算字段时：

1. 时间检查最多发生在以下三个阶段：初始化、天气+新闻完成后、Deep Reading 完成后。
2. 每次检查计算 `elapsed_seconds = 当前 config 时区时间 - run_started_at`，仅用于粗略判断，不得为了计时增加工具调用。
3. `max_time_checks` 使用 config 中的值；不允许在配置规定阶段之外额外看表。

**天气 + 新闻阶段完成后**：
- `elapsed_seconds < no_new_deep_reading_search_after_seconds`：允许按 config 执行一次有限 Deep Reading 搜索，仍不得超过 `query_limit` 和 `candidate_limit`。
- `no_new_deep_reading_search_after_seconds <= elapsed_seconds < skip_deep_reading_after_seconds`：Deep Reading 不再发起新搜索。只允许使用已有 knowledge jsonl / 已知候选 / 最近 `dedupe_days` 日轻量 URL 去重结果。如果没有合格内容，输出"今日暂无合适的深度阅读推荐"。
- `elapsed_seconds >= skip_deep_reading_after_seconds`：跳过 Deep Reading，直接写"今日暂无合适的深度阅读推荐"。

**Deep Reading 阶段完成后**：如果 active profile 配置了 `after_deep_reading.always_enter_writing=true`，立即进入写稿。不得补搜索、不得扩展候选、不得为了凑满内容重试。

### 深度阅读

`deep_reading.enabled` 为 true 时：

1. 优先使用 `deep_reading.topic_queries`，以 `deep_reading.selection_priority` 决定轮换主题顺序。先按 priority 排列，再按库内顺序追加未列入的主题；priority 为空时使用库内顺序。按本地星期轮换起始主题（周一第 1 项，之后顺移，对非空列表长度取模）。Topic Library 可以为空，绝不恢复默认主题；此时使用独立通用 fallback，无查询/合格候选则合法跳过深度阅读。
2. 首批只取当前主题及下一个主题在 `topic_queries` 中的查询，数量不超过 `deep_reading.initial_query_limit`；不要每天扫描全部主题。
3. 去重优先使用 `knowledge/deep_reading.jsonl` 轻量索引。jsonl 不存在或无法读取时，fallback 到读取输出目录最近 `deep_reading.dedupe_days` 天的简报，只提取"今日值得读"URL；已推荐 URL 直接跳过，不读取旧简报其他正文。
4. 找到 `deep_reading.count_target` 条 YES 后立即停止。不得继续打开候选页来比较更好的一条。最多执行 `deep_reading.query_limit` 条查询、打开 `deep_reading.candidate_limit` 个候选。
5. 每个候选只记录：推荐标题、来源页面标题、URL、时间、文章类型、简短推荐理由、适用方向、`YES / NO`。
6. 仅保留 `YES`，最多 `deep_reading.count_max` 条，输出到 `## 📖 今日值得读`。优先 `deep_reading.freshness_days` 内内容；evergreen 内容须说明不是今日新闻及其长期价值。无合格内容时写"今日暂无合适的深度阅读推荐"。`deep_reading.enabled=false` 时不搜索，栏目写"今日未启用深度阅读推荐。"。
7. `deep_reading.discovery_queries` 仅作为 fallback：主题库为空、`topic_queries` 无对应主题或查询不足时使用；fallback 自身也可为空。
8. 必须打开最终来源页面；不从搜索摘要、记忆、转载站写内容。
9. Deep Reading 失败或零条不属于主任务失败，不触发 recovery。

最终简报必须使用自然、准确的简体中文。非中文来源的标题、摘要和推荐理由须翻译或准确转述；专有名词、机构名、原始页面标题或必要引文可保留原文。除上述必要情形外，正文栏目不得使用日语、英语或其他外语句子。尤其 `## 💬 今日寄语` 必须完全使用中文，不得出现日文假名、日语语法或日文整句。核验记录保留原始页面标题，证据只写短事实，不复制长段原文。

按模板写入配置计算出的同一个文件。删除 HTML 注释和所有占位符，确保文件存在且非空。

## B+. 写作模式

主控采集完来源并整理 verified source bundle 后，必须读取 `config.writer_pipeline.mode` 决定写作方式。

### `inline` 模式

当前配置若为 `inline`：

1. 不启动 primary writer subagent。
2. 不启动 fallback writer subagent。
3. controller 基于 verified source bundle 直接生成完整候选正文。
4. 天气来源写在天气栏目中；新闻和 Deep Reading 来源嵌入各自条目。
5. 这不是降级兜底，而是当前配置指定的正式写作路径。

### `pipeline` 模式

仅当 `config.writer_pipeline.mode` 为 `pipeline` 时，才按以下顺序调用 writer：

```text
1. primary writer（仅一次，不重试）
   → 成功：使用输出，跳过 fallback
   → 失败：立即进入 fallback

2. fallback writer（仅一次，不重试）
   → 成功：使用输出
   → 失败：controller 进入自写模式

3. 主控自写模式
   → controller 基于 verified source bundle 直接生成候选正文
   → 不是低质量兜底，是正式候选稿
```

Writer subagent 契约详见 `docs/writer-worker-contract.md`。pipeline 模式下的关键约束：

- Writer 不搜索网页、不读文件、不写文件、不发邮件、不决定门禁。
- Writer 只能使用 controller 提供的 verified source bundle 中的事实。
- Writer 输出必须经过 controller 的 sanity check 后才写盘。

### Writer Output Sanity Check

本节仅适用于 `pipeline` 模式。Controller 收到 writer 输出后，不得直接写盘。必须检查：

1. 是否是完整 Markdown 正文（非建议、解释、草稿说明）
2. 是否包含 AI 过程文本
3. 是否新增 source bundle 以外的链接、数字、事实判断
4. 是否残留占位符
5. 是否包含 writer 必须栏目（天气、今日要闻、今日值得读、今日寄语），且不得包含 `## 🔍 自检`（出现即视为违反契约）
6. 日期、星期、地点是否与 controller 提供的一致
7. 是否过长、过短、空输出或截断
8. 是否包含工具调用日志、JSON、debug 信息
9. 是否使用未授权来源
10. 是否严重文风偏差

违规则丢弃输出，进入下一 fallback。

### B++. 面向读者的来源展示

正式简报只展示读者需要的命名 Markdown 链接：天气来源放在天气栏目，新闻和 Deep Reading 来源嵌入各自条目。不得追加 `## 🔍 自检`、逐条核验表、裸 URL 或 `YES/NO` 标记。

采集阶段的来源页面、URL、支持事实和核验结果保留在 evidence JSON；它们是内部审计记录，不复制到读者收到的简报。C 阶段的 P0/P1 自检仍是必须执行的发送门禁，但不写入最终文件。

## C. 校验与 Controller P0/P1 自检

1. 对已保存文件运行配置指定的 validator。必须使用：

```text
pwsh -File <runtime.validator.path> -FilePath <output_file> -ExpectedDate <yyyy-MM-dd> -TimeZone <validator_timezone_id>
```

2. validator 未 `PASS` 时，修复同一个文件并重跑一次。仍未 `PASS` 则停止，进入故障报告流程。
3. validator `PASS` 后，主控只做一次发送前 P0/P1 自检。

### C1. 自检范围

只检查以下 P0/P1 问题：

- 日期是否正确。
- 地点是否正确。
- 是否有空字段、占位符、失败提示。
- 是否有 AI 过程文字或调试文字。
- 是否有明显无来源重大判断。
- 是否有重复段落。
- 是否有严重结构破损。

### C2. 自检限制

- 不重新搜索。
- 不启动子代理。
- 不重写全文。
- 不为了 P2/P3 小问题延迟发送。
- 如果没有 P0/P1，继续发送。

### C3. 门禁决策逻辑

| 场景 | 行为 |
|---|---|
| validator FAIL | 不发送，生成故障报告 |
| validator PASS + self-check PASS | 发送 |
| validator PASS + self-check FAIL (P0/P1) | 不发送，生成故障报告 |

关键原则：

- **validator 是硬门禁**：validator 未通过绝对不发送。
- **日常 reviewer 子代理不在主链路中**：不启动阻塞式审查，不等待 reviewer。
- 自检 PASS 时设置 `self_check_status=PASS`、`reviewer_status=SKIPPED`、`gate_status=SENDABLE`、`delivery_allowed=true`、`delivery_reason=validator_pass_controller_self_check_pass`。
- 自检 FAIL 时设置 `self_check_status=FAIL`、`reviewer_status=SKIPPED`、`gate_status=BLOCKED`、`delivery_allowed=false`，并说明 P0/P1 原因。

## C4. Future Fallback 子代理等待协议

日常主流程不得启动 reviewer 子代理。若未来某次任务明确要求启动子代理：

1. 主线程优先被动等待运行平台的子代理完成通知。
2. 等待期间不得主动搜索、不得自己完成子任务、不得连续检查状态。
3. 只有超过明确超时时间，才允许有限次数状态检查。
4. 429、启动失败或不可用时立即降级记录，不连续重试，不形成等待/轮询循环。

## D. 故障报告流程

当硬门禁（validator FAIL 且无法修复）或自检发现 P0/P1 问题时，不得发送正式简报，改为生成 `YYYY-MM-DD-早间简报-故障报告.md`。

1. 不发送正式早间简报。
2. 在同一月份输出目录生成故障报告：`YYYY-MM-DD-早间简报-故障报告.md`。
3. 故障报告包含：
   - 日期；
   - 天气采集是否完成；
   - 新闻采集是否完成；
   - validator 是否通过；
   - self-check 状态；
   - reviewer 兼容字段状态；
   - 不发送正式简报的原因。
4. 失败路径：当天本次运行最终只产生一个故障报告文件 `YYYY-MM-DD-早间简报-故障报告.md`；如流程中产生临时草稿，使用 `.tmp-` 前缀（如 `.tmp-YYYY-MM-DD-早间简报-draft.md`），失败后删除临时草稿；不得删除、归档、重命名或修改其他日期的旧简报。
5. 如果故障报告本身也保存失败，不得发送正式简报，只通过调用任务/系统日志报告。
6. 可以发送故障邮件。故障邮件标题使用：`[故障] 早间简报未发送 - YYYY-MM-DD`。以故障报告 md 作为 body-file。
7. 故障邮件正文必须明确包含：`正式简报未通过自动发送门禁（validator / 审查门禁），因此未发送。`
8. 故障邮件也必须使用配置中的邮件命令和 `--subject --body-file --markdown`。
9. 无论成功或失败，最后写入状态文件到 `<runtime.status.root>/yyyy-MM-dd.json`。

## E. 发送

按照门禁决策逻辑（C3 节）决定是否发送。只有 validator PASS 且 P0/P1 自检 PASS 时，才发送正式简报。

正式邮件必须使用：

```text
<runtime.email.command> --subject <subject> --body-file <output_file> --markdown
```

不要使用 Python 端不识别的 PowerShell 风格短参数或大写参数形式。

发送前再次确认通过检查的 Markdown 文件存在且非空。失败时保留文件并报告，不重试、不改用其他渠道。

正常成功路径：只发送正式早间简报邮件；当天本次运行最终只产生一个正式简报文件 `YYYY-MM-DD-早间简报.md`；额外生成状态文件到 `<runtime.status.root>/yyyy-MM-dd.json`；不得额外生成运行报告 md、审查报告 md 或其他本次运行非必须产物；不得删除、归档、重命名或修改其他日期的旧简报；不得把工具日志、搜索过程、reviewer 输出、运行摘要或内部推理写入简报正文。

## F. 运行摘要

仅在手动运行、dry-run、debug 模式或失败时输出简短运行摘要。cron 正常成功时不要求输出。

运行摘要（如需）可包含：

- 运行方式：legacy 单阶段 / 四阶段的哪个角色
- reviewer 是否实际调用：否（日常链路 SKIPPED）
- reviewer 兼容字段：`SKIPPED`
- writer mode：`inline` / `pipeline`
- primary writer：inline 时为 SKIPPED；pipeline 时记录 `writer_pipeline.primary_writer.agent_id`，status：PASS / FAIL / SKIPPED
- fallback writer：inline 时为 SKIPPED；pipeline 时记录 `writer_pipeline.fallback_writer.agent_id`，status：PASS / FAIL / SKIPPED
- controller self-writing：是否启用 / 是否为 inline 正式路径
- self-check 结果：`PASS` / `FAIL` / `SKIPPED`
- 是否发送正式简报
- 如果没有发送正式简报，说明原因
- 状态文件路径

不得将运行摘要写入本地 output 目录。

## G. Recovery

recovery 定时任务（`schedule.recovery`）由 `scripts/recover-daily-brief.ps1` 独立执行，完整设计见 `prompt/recovery-policy.md`。

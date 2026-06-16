使用 `daily-brief` skill 生成并发送今日早间简报。

主控 agent 固定为：agent-a / z-ai/glm-5.1。
事实审查 reviewer 固定为：minimax / minimaxai/minimax-m2.7（Agent B）。

读取并遵守：

```text
<skill_root>\SKILL.md
<skill_root>\config\daily-brief.config.json
```

配置是路径、来源、数量、搜索预算、reviewer、validator、发送方式的唯一依据。正常运行中不得修改 skill、config 或 template。

## A. 初始化

1. 获取系统时间并转换为配置中的 `timezone`。
2. 由同一个本地日期生成标题、星期、天气与新闻日期、目录、文件名和邮件标题。
3. 读取配置指定的模板，确认输出路径、validator、reviewer 和邮件命令。
4. 记录本次运行身份：
   - 主控 agent：agent-a / z-ai/glm-5.1
   - reviewer agent：minimax / minimaxai/minimax-m2.7
5. 读取 `reviewer.audit_skills` 配置。MiniMax reviewer 的主审查手册是 `daily-brief-auditor`，事实来源补充手册是 `source-quality-auditor`。

## B. 采集与写作

### 天气

查询配置中的准确地点。主预报和官方警报按配置优先级处理，填写全部 `required_fields`；无法核验时写“数据暂无法获取”，不得猜测。

根据已核验的天气文本，从 `weather.icon_map`（默认推荐）或 `weather.icon_allowed_aliases`（允许变体）中选择最贴切的标题图标。不得为了选择图标增加额外搜索，不得选择与天气无关的装饰图标。无法判断时使用未知 fallback。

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

按渐进式预算搜索：

1. 先从 `news.discovery_queries` 选择 `news.initial_query_limit` 条，优先覆盖日本、中国和综合国际新闻。
2. 从结果中筛选候选并打开最终来源页面。只在首批不足时继续查询，最多执行 `news.query_limit` 条查询、打开 `news.candidate_limit` 个候选。
3. 达到 `news.count_target` 且地区与主题分布合理后立即停止。`verification_queries` 只用于补找可靠原始来源，不默认全部执行。
4. 每个候选只记录：简报标题、来源页面标题、URL、时间、一个简短支持事实、`YES / NO`。仅保留 `YES`，最多 `news.count_max` 条；允许少于目标或为零。

### 深度阅读

`deep_reading.enabled` 为 true 时：

1. 优先使用 `deep_reading.topic_queries`，以 `deep_reading.selection_priority` 决定轮换主题顺序。按本地星期轮换起始主题：周一从 `selection_priority` 第 1 项开始，之后每天顺移一项。
2. 首批只取当前主题及下一个主题在 `topic_queries` 中的查询，数量不超过 `deep_reading.initial_query_limit`；不要每天扫描全部主题。
3. 搜索前快速读取输出目录最近 `deep_reading.dedupe_days` 天的简报，只提取“今日值得读”URL；已推荐 URL 直接跳过，不读取旧简报其他正文。
4. 只有首批无合格内容时才继续，最多执行 `deep_reading.query_limit` 条查询、打开 `deep_reading.candidate_limit` 个候选；找到 `deep_reading.count_target` 条后立即停止。
5. 每个候选只记录：推荐标题、来源页面标题、URL、时间、文章类型、简短推荐理由、适用方向、`YES / NO`。
6. 仅保留 `YES`，最多 `deep_reading.count_max` 条，输出到 `## 今日值得读`。优先 `deep_reading.freshness_days` 内内容；evergreen 内容须说明不是今日新闻及其长期价值。无合格内容时写“今日暂无合适的深度阅读推荐”。
7. `deep_reading.discovery_queries` 仅作为 fallback：`topic_queries` 无对应主题或查询不足时使用。
8. 必须打开最终来源页面；不从搜索摘要、记忆、转载站写内容。

最终简报使用自然、准确的中文。非中文来源的标题、摘要和推荐理由须翻译或准确转述；专有名词可保留原文。核验记录保留原始页面标题，证据只写短事实，不复制长段原文。

按模板写入配置计算出的同一个文件。删除 HTML 注释和所有占位符，确保文件存在且非空。

## C. 校验与 MiniMax 交叉审查

1. 对已保存文件运行配置指定的 validator。必须使用：

```text
pwsh -File <validator.path> -FilePath <output_file> -ExpectedDate <yyyy-MM-dd> -TimeZone <validator_timezone_id>
```

2. validator 未 `PASS` 时，修复同一个文件并重跑一次。仍未 `PASS` 则停止正式发送，进入故障报告流程。
3. validator `PASS` 后，必须调用 `subagent(agent="minimax")` 或系统实际支持的等价 MiniMax reviewer 调用方式，让Agent B / MiniMax M2.7 执行事实审查。
4. 如果 subagent 调用失败、超时或没有启动Agent B reviewer，最多重试 3 次。3 次后仍不可用，reviewer 结果记为 `UNAVAILABLE`，停止正式发送，进入故障报告流程。
5. 传给 MiniMax reviewer 的材料只包括：输出文件路径、JST 日期、配置规则摘要、`reviewer.audit_skills` 中两份审查手册路径、天气核验记录、每条保留新闻的紧凑核验记录、深度阅读核验记录。不传递冗长搜索日志或整页网页正文。
6. MiniMax reviewer 必须按一个子 agent、一次审查执行：先遵守 `daily-brief-auditor` 做整份早间简报、覆盖面、结构、来源质量和自动化流程审查；再用 `source-quality-auditor` 的规则检查 claim-source alignment、日期新鲜度、来源可信度、链接健康和幻觉风险。
7. MiniMax reviewer 必须检查：
   - 天气地点是否为大阪府八尾市；
   - 天气日期是否为当天 JST；
   - 新闻是否来自可靠最终来源；
   - 新闻是否与当天日期相符；
   - 是否存在事实幻觉、夸大、无法从来源推出的结论；
   - 深度阅读是否与当日要闻或日本/东亚议题有关；
   - 是否有占位符、过程文字、伪链接、重复新闻；
   - 是否符合 daily-brief 的栏目结构和语气要求。
8. 普通低风险内容只复查记录；记录异常或涉及战争、灾害、重大政治/外交、剧烈市场波动、公共安全、重大公共卫生时，MiniMax reviewer 必须重新打开来源。
9. MiniMax reviewer 将审查结论映射到发送门禁：
   - `PASS`：无 P0/P1；最多只有不影响发送的 P2/P3 小问题；
   - `FIX`：存在可修复的 P1/P2，Agent A修正后可重新审查；
   - `FAIL`：存在 P0，或核心事实无法从来源核验，或来源不可访问导致审查不完整。
10. MiniMax reviewer 只允许返回以下结构之一：

```text
PASS
```

```text
FIX
- 问题：
- 修改建议：
```

```text
FAIL
- 问题：
- 不允许发送原因：
```

11. 收到 `FIX` 后，Agent A最多修正同一文件并重新提交 MiniMax reviewer 2 次。2 次后仍未 `PASS`，停止正式发送，进入故障报告流程。
12. 收到 `FAIL` 时，不发送正式简报，进入故障报告流程。
13. Agent A可以做严格自检，但自检只能作为诊断记录，不能替代 MiniMax reviewer，也不能作为正式发送门禁。
14. 正式简报发送门禁是：validator `PASS` + MiniMax reviewer `PASS`。

## D. 故障报告流程

当任一正式发送门禁失败时，包括 validator 修复一次后仍未通过、MiniMax reviewer 不可用/超时/失败/非 `PASS`、多次 `FIX` 后仍未 `PASS`，均不得发送正式简报，改为生成 `YYYY-MM-DD-早间简报-故障报告.md`。

1. 不发送正式早间简报。
2. 在同一月份输出目录生成故障报告：`YYYY-MM-DD-早间简报-故障报告.md`。
3. 故障报告包含：
   - 日期；
   - 天气采集是否完成；
   - 新闻采集是否完成；
   - validator 是否通过；
   - MiniMax reviewer 状态；
   - 不发送正式简报的原因。
4. 失败路径：当天本次运行最终只产生一个故障报告文件 `YYYY-MM-DD-早间简报-故障报告.md`；如流程中产生临时草稿，使用 `.tmp-` 前缀（如 `.tmp-YYYY-MM-DD-早间简报-draft.md`），失败后删除临时草稿；不得删除、归档、重命名或修改其他日期的旧简报。
5. 如果故障报告本身也保存失败，不得发送正式简报，只通过调用任务/系统日志报告。
6. 可以发送故障邮件。故障邮件标题使用：`[故障] 早间简报未发送 - YYYY-MM-DD`。以故障报告 md 作为 body-file。
7. 故障邮件正文必须明确包含：`正式简报未通过自动发送门禁（validator / MiniMax 交叉审查），因此未发送。`
8. 故障邮件也必须使用配置中的邮件命令和 `--subject --body-file --markdown`。

## E. 发送

只有 validator `PASS` 且 MiniMax reviewer `PASS` 时，才发送正式简报。

正式邮件必须使用：

```text
<email.command> --subject <subject> --body-file <output_file> --markdown
```

不要使用 Python 端不识别的 PowerShell 风格短参数或大写参数形式。

发送前再次确认通过检查的 Markdown 文件存在且非空。失败时保留文件并报告，不重试、不改用其他渠道。

正常成功路径：只发送正式早间简报邮件；当天本次运行最终只产生一个正式简报文件 `YYYY-MM-DD-早间简报.md`；不得额外生成运行报告 md、审查报告 md、`sent.flag` 或其他本次运行产物；不得删除、归档、重命名或修改其他日期的旧简报；不得把工具日志、搜索过程、reviewer 输出、运行摘要或内部推理写入简报正文。

## F. 运行摘要

仅在手动运行、dry-run、debug 模式或失败时输出简短运行摘要。cron 正常成功时不要求输出。

运行摘要（如需）可包含：
- 主控 agent：agent-a / z-ai/glm-5.1
- reviewer agent：minimax / minimaxai/minimax-m2.7
- reviewer 是否实际调用成功
- reviewer 结果：`PASS` / `FIX` / `FAIL` / `UNAVAILABLE`
- 是否发送正式简报
- 如果没有发送正式简报，说明原因

不得将运行摘要写入本地 output 目录。

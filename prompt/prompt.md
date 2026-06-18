使用 `daily-brief` skill 生成并发送今日早间简报。

主控 agent 固定为：minimax / minimaxai/minimax-m2.7（Agent B）。
轻量 reviewer / writing adviser 固定为：agent-a / z-ai/glm-5.1（Agent A）。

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
   - 主控 agent：minimax / minimaxai/minimax-m2.7（Agent B）— **08:00 主任务**
   - reviewer agent：agent-a / z-ai/glm-5.1（Agent A）
   - 另有 08:30 独立 recovery cron job（minimax），与本主任务无关。
5. 读取 `prompt/reviewer-checklist.md` 作为 reviewer 主指南，`reviewer.audit_skills` 中的 `daily-brief-auditor` 和 `source-quality-auditor` 作为补充参考。
6. 读取 `status` 配置，在 `status.root/yyyy-MM-dd.json` 创建初始状态文件，`run_started=true`，`validator_status=PENDING`，`reviewer_status=PENDING`，`gate_status=PENDING`。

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

## C. 校验与审查

1. 对已保存文件运行配置指定的 validator。必须使用：

```text
pwsh -File <validator.path> -FilePath <output_file> -ExpectedDate <yyyy-MM-dd> -TimeZone <validator_timezone_id>
```

2. validator 未 `PASS` 时，修复同一个文件并重跑一次。仍未 `PASS` 则停止，进入故障报告流程。
3. validator `PASS` 后，启动 GLM reviewer（agent-a / z-ai/glm-5.1）执行内容审查。

### C1. Reviewer 等待策略

启动 reviewer 后，**禁止连续轮询 (tight polling / continuous polling)**。等待策略写死：

1. 等待 30 秒后第一次检查 reviewer 状态。
2. 如果仍 pending，等待 60 秒后第二次检查。
3. 如果仍 pending，等待 90 秒后第三次检查。
4. 最多检查 3 次。
5. 总等待超过 180 秒则标记 `reviewer_unavailable`，停止等待。
6. `reviewer_unavailable` 后不得继续轮询。

### C2. Reviewer 输入

传给青言 reviewer 的材料包括：输出文件路径、JST 日期、`reviewer-checklist.md` 内容、天气核验记录、每条保留新闻的紧凑核验记录、深度阅读核验记录。不传递冗长搜索日志或整页网页正文。

涉及战争、灾害、重大政治/外交、剧烈市场波动、公共安全或重大公共卫生等高危新闻时，必须重新打开来源做独立复查，并将复查结果附在 reviewer 材料中。

### C3. Reviewer 输出

reviewer 必须返回以下结构之一：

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

严重级别定义：
- P0（阻断）：日期/地点错误、核心事实无来源支撑、事实幻觉、核心声明的主要来源不可访问。
- P1（高）：来源可信度存疑、需要新鲜来源时使用了过时来源、缺少关键链接、结构缺陷影响阅读。
- P2（中）：格式、语气或措辞小问题，不阻断。
- P3（低）：修饰性或偏好建议。

只有 P0/P1 问题才允许阻止发送。

### C4. 门禁决策逻辑

| 场景 | 行为 |
|---|---|
| validator FAIL | 不发送，生成故障报告 |
| validator PASS + reviewer PASS | 发送 |
| validator PASS + reviewer FIX | 主控修复一次，重新跑 validator，通过后发送 |
| validator PASS + reviewer timeout / 429 / no clear decision | 主控自检，无 P0/P1 则发送，记录 `reviewer_unavailable` |
| validator PASS + reviewer FAIL (P0/P1) | 不发送，生成故障报告 |
| validator PASS + reviewer FAIL (only P2/P3) | 发送（非阻断） |

关键原则：
- **validator 是硬门禁**：validator 未通过绝不发送。
- **reviewer 是软门禁**：reviewer 的 advisory 意见，仅在 P0/P1 FAIL 时阻断；超时/不可用则由主控自检兜底发送。
- 主控可以自检，但自检不能替代 reviewer 门禁逻辑。

## D. 故障报告流程

当硬门禁（validator FAIL 且无法修复）或 reviewer FAIL 且含 P0/P1 问题时，不得发送正式简报，改为生成 `YYYY-MM-DD-早间简报-故障报告.md`。

1. 不发送正式早间简报。
2. 在同一月份输出目录生成故障报告：`YYYY-MM-DD-早间简报-故障报告.md`。
3. 故障报告包含：
   - 日期；
   - 天气采集是否完成；
   - 新闻采集是否完成；
   - validator 是否通过；
   - reviewer 状态；
   - 不发送正式简报的原因。
4. 失败路径：当天本次运行最终只产生一个故障报告文件 `YYYY-MM-DD-早间简报-故障报告.md`；如流程中产生临时草稿，使用 `.tmp-` 前缀（如 `.tmp-YYYY-MM-DD-早间简报-draft.md`），失败后删除临时草稿；不得删除、归档、重命名或修改其他日期的旧简报。
5. 如果故障报告本身也保存失败，不得发送正式简报，只通过调用任务/系统日志报告。
6. 可以发送故障邮件。故障邮件标题使用：`[故障] 早间简报未发送 - YYYY-MM-DD`。以故障报告 md 作为 body-file。
7. 故障邮件正文必须明确包含：`正式简报未通过自动发送门禁（validator / 审查门禁），因此未发送。`
8. 故障邮件也必须使用配置中的邮件命令和 `--subject --body-file --markdown`。
9. 无论成功或失败，最后写入状态文件到 `status.root/yyyy-MM-dd.json`。

## E. 发送

按照门禁决策逻辑（C4 节）决定是否发送。只有 validator PASS 且门禁规则允许时，才发送正式简报。

正式邮件必须使用：

```text
<email.command> --subject <subject> --body-file <output_file> --markdown
```

不要使用 Python 端不识别的 PowerShell 风格短参数或大写参数形式。

发送前再次确认通过检查的 Markdown 文件存在且非空。失败时保留文件并报告，不重试、不改用其他渠道。

正常成功路径：只发送正式早间简报邮件；当天本次运行最终只产生一个正式简报文件 `YYYY-MM-DD-早间简报.md`；额外生成状态文件到 `status.root/yyyy-MM-dd.json`；不得额外生成运行报告 md、审查报告 md 或其他本次运行非必须产物；不得删除、归档、重命名或修改其他日期的旧简报；不得把工具日志、搜索过程、reviewer 输出、运行摘要或内部推理写入简报正文。

## F. 运行摘要

仅在手动运行、dry-run、debug 模式或失败时输出简短运行摘要。cron 正常成功时不要求输出。

运行摘要（如需）可包含：
- 主控 agent：minimax / minimaxai/minimax-m2.7（Agent B）
- reviewer agent：agent-a / z-ai/glm-5.1（Agent A）
- reviewer 是否实际调用成功
- reviewer 结果：`PASS` / `FIX` / `FAIL` / `UNAVAILABLE` / `SKIPPED`
- 是否发送正式简报
- 如果没有发送正式简报，说明原因
- 状态文件路径

不得将运行摘要写入本地 output 目录。

## G. Recovery 独立任务（08:30 cron job）

本 prompt 仅供 **08:00 主任务** 使用。08:30 recovery 由 `scripts/recover-daily-brief.ps1` 执行，不依赖本主任务的 session。

Recovery 职责：
- 检查今日状态文件。
- 成功发送后删除状态文件（只删 status JSON，不删正式简报 md，不删故障报告 md）。
- 可发送但未发送则调用 send-if-ready.ps1 补发。
- 小故障（标题日期、占位符、缺失栏目）尝试一次机械修复。
- 无法解决则发桌面通知，保留状态文件供排查。
- 成功后只删除 status JSON。

Recovery 不负责：
- 生成简报（不重新采集天气、新闻、深度阅读）。
- 重新调用 GLM reviewer。
- 重写整篇简报。
- 删除正式简报或故障报告。
- 清理失败状态。

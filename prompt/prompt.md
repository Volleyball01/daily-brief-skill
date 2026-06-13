使用 `daily-brief` skill 生成并发送今日早间简报。

读取并遵守：

```text
<skill_root>\SKILL.md
<skill_root>\config\daily-brief.config.json
```

配置是路径、来源、数量、搜索预算和发送方式的唯一依据。正常运行中不得修改 skill、config 或 template。

## A. 初始化

1. 获取系统时间并转换为配置中的 `timezone`。
2. 由同一个本地日期生成标题、星期、天气与新闻日期、目录、文件名和邮件标题。
3. 读取配置指定的模板，确认输出路径、validator 和邮件命令。

## B. 采集与写作

### 天气

查询配置中的准确地点。主预报和官方警报按配置优先级处理，填写全部 `required_fields`；无法核验时写“数据暂无法获取”，不得猜测。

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
3. 搜索前快速读取输出目录最近 `deep_reading.dedupe_days` 天的简报，只提取"今日值得读"URL；已推荐 URL 直接跳过，不读取旧简报其他正文。
4. 只有首批无合格内容时才继续，最多执行 `deep_reading.query_limit` 条查询、打开 `deep_reading.candidate_limit` 个候选；找到 `deep_reading.count_target` 条后立即停止。
5. 每个候选只记录：推荐标题、来源页面标题、URL、时间、文章类型、简短推荐理由、适用方向、`YES / NO`。
6. 仅保留 `YES`，最多 `deep_reading.count_max` 条，输出到 `## 今日值得读`。优先 `deep_reading.freshness_days` 内内容；evergreen 内容须说明不是今日新闻及其长期价值。无合格内容时写"今日暂无合适的深度阅读推荐"。
7. `deep_reading.discovery_queries` 仅作为 fallback：`topic_queries` 无对应主题或查询不足时使用。
8. 必须打开最终来源页面；不从搜索摘要、记忆、转载站写内容。

最终简报使用自然、准确的中文。非中文来源的标题、摘要和推荐理由须翻译或准确转述；专有名词可保留原文。核验记录保留原始页面标题，证据只写短事实，不复制长段原文。

按模板写入配置计算出的同一个文件。删除 HTML 注释和所有占位符，确保文件存在且非空。

## C. 校验与修复

1. 对已保存文件运行配置指定的 validator。
2. reviewer 只接收输出路径、日期、配置规则和紧凑核验记录，不传递整页正文或冗长搜索日志。
3. reviewer 检查天气、新闻、深度阅读及来源匹配。普通低风险内容只复查记录；记录异常或涉及战争、灾害、重大政治/外交、剧烈市场波动、公共安全、重大公共卫生时，必须重新打开来源。
4. 通过返回 `PASS`；否则返回 `FIX`、问题和修改建议。收到 `FIX` 后修改同一文件，重跑 validator 并只复核受影响内容；仍不通过则停止发送。
5. reviewer 不可用时按同一合同严格自检一次。

## D. 发送

确认文件存在、非空且两项检查通过后，使用配置中的邮件命令和 `--body-file` 发送；按配置启用 Markdown。失败时保留文件并报告，不重试、不改用其他渠道。

禁止创建 scheduler、归档或删除旧简报、添加 `sent.flag`，以及把工具日志、搜索过程、reviewer 输出或内部推理写入简报。

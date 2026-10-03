本文件是 daily-brief skill 周报任务的指令文件。SKILL.md 的「Weekly & Monthly Recap」章节定义了入口和约束，本文件定义具体执行规则。

## 读取

1. 日报输入路径由 `prompt/weekly-runtime.md` 调用 `scripts/list-weekly-brief-paths.ps1` 得到；本文件只处理 runtime 已确认 `exists=true` 的日报，不自行查找或拼接路径。
2. 读取本周实际存在的日报 Markdown 文件。
3. 如果本周日报不足 2 篇，跳过生成，不发通知。

## 写作要求

- 不重新搜索网页、新闻、天气或 Deep Reading。
- 只读已存在的日报 Markdown 文件。
- 以"本周发生了什么"为主线，以主题聚合而非逐天罗列。
- 每个主题摘要 1-3 句，允许直接引用日报原文。
- 避免简单重复日报标题；提取跨天模式或趋势。
- 日报缺失或天气内容不足时，跳过/标记缺失，不补写，不重新搜索天气。


## 知识库追加（附属步骤）

周报生成后，顺手提取本周每日日报中的天气和深度阅读信息，追加到知识库 JSONL。

### 天气提取

1. 遍历本周已读取的每份日报，从天气段落提取：日期、地点、天气状况、气温、降水摘要、警报、带伞建议。
2. 先用 `scripts/resolve-display-area-map.ps1`（无参数）取得稳定映射：该脚本聚合 `config/profiles/*/daily-brief.config.json` 全部 Profile 的 `weather.locations[]`，输出 `display_area -> location`（同一地点被多个 Profile 声明时仍为单条映射，`profiles[]` 列全）。Profile 可能在一周中切换，不能只用当前 canonical config 的 locations 映射。
3. 每份日报的 `## 今日天气` 下可能有 1..N 个 `### <display_area>` block，每个 block 提取一条记录；`location` 字段取映射中与该 block 标题一致的 `display_area` 对应的 `location` 值。映射的 `conflicts`（同一 display_area 被不同 Profile 映射到不同 location）不得猜测：跳过该 block 并在周报维护备注中标记冲突。无法对应时跳过该 block。
4. 如果某日日报中的天气信息足够详细（至少包含天气状况和气温），直接使用日报内容，不重新搜索。
5. 如果某日日报缺失或天气信息明显不足（如"数据暂无法获取"），跳过该日并在周报中标记缺失；不重新搜索天气。
6. 将所有天气记录整理成 JSON 数组文件（UTF-8 no BOM，写入 `$env:TEMP`），调用 `append-knowledge.ps1 -File <runtime.output.root>\knowledge\weather.jsonl -Kind weather -RecordsJsonFile <记录数组文件>` 追加。
7. 如果 `knowledge/` 目录或 `weather.jsonl` 不存在，脚本静默创建。
8. 如果 jsonl 写入失败（含历史行非法导致 fail closed），不影响已生成的周报 Markdown。

### 深度阅读提取

1. 遍历本周已读取的每份日报，从"今日值得读"段落提取：日期、标题、URL、来源、主题、文章类型、推荐理由、适用方向。
2. 如果某天没有深度阅读（显示"今日暂无合适的深度阅读推荐"），跳过该天，不报错。
3. 将所有深度阅读记录整理成 JSON 数组文件（UTF-8 no BOM，写入 `$env:TEMP`），调用 `append-knowledge.ps1 -File <runtime.output.root>\knowledge\deep_reading.jsonl -Kind deep_reading -RecordsJsonFile <记录数组文件>` 追加。
4. 如果 `knowledge/` 目录或 `deep_reading.jsonl` 不存在，脚本静默创建。
5. 如果 jsonl 写入失败（含历史行非法导致 fail closed），不影响已生成的周报 Markdown。

### 事件提取

1. 基于本周已成功写盘的周报 Markdown，提取本周的 1-3 个关键事件；如果周报内容不足以形成可靠事件，可少于 1 条或跳过。
2. 每个事件按以下 schema 整理为记录（写入 `<runtime.output.root>/knowledge/events.jsonl` 前先形成记录对象）：
   - `period`：`YYYY-Wxx`（本周 ISO 周编号）
   - `topic`：主题名（2-8 字）
   - `what_changed`：本周发生了什么变化（1-3 句）
   - `why_it_matters`：为什么值得关注（1-2 句）
   - `source_file`：`YYYY-Wxx-本周回顾.md`
   - `tags`：标签列表（2-4 个）
3. 每条记录必须是一行合法 JSON object，不写 Markdown，不写尾随逗号。
4. 将所有事件记录整理成 JSON 数组文件（UTF-8 no BOM，写入 `$env:TEMP`），调用 `append-knowledge.ps1 -File <runtime.output.root>\knowledge\events.jsonl -Kind events -RecordsJsonFile <记录数组文件>` 追加；去重（`period` + `source_file` + `topic`）由脚本完成，已存在相同键的记录不重复追加，不需要手工读取现有文件查重。
5. 事件字段不得包含 API key、真实账户、私人路径、邮件原文或可识别的私人通信内容；必要时改写为泛化描述。
6. 如果 `knowledge/` 目录或 `events.jsonl` 不存在，脚本静默创建。
7. 如果 jsonl 写入失败（含历史行非法导致 fail closed），不影响已生成的周报 Markdown。

### 约束

- 不重新搜索新闻。
- 不重新搜索天气。
- 不重新搜索 Deep Reading。
- 知识库追加统一通过 `append-knowledge.ps1` 完成：脚本先逐行校验现有 jsonl（历史行非法即 fail closed，报告文件与行号并拒绝追加），再按 kind 去重（weather: date+location；deep_reading: date+url；events: period+source_file+topic），追加行由 JSON serializer 重新生成，UTF-8 no BOM。weather 记录的 `location` 必须非空非纯空白，否则脚本拒绝追加。不得手工拼接 JSONL 行。
- 记录数组文件传给脚本后即弃用；不要重复使用同一临时文件。
- jsonl 写入失败属于非阻塞失败，只在运行摘要/维护备注中说明，不额外发桌面通知。
- 不允许记录 API key、真实账户、隐私路径或邮件信息。
- 月报 events 提取不在本次变更中实现，作为后续跟进事项追踪。

## 输出

- 文件名：`YYYY-Wxx-本周回顾.md`
- 保存到周日日期所属月份的目录：`<runtime.output.root>/<sunday-YYYY-MM>/YYYY-Wxx-本周回顾.md`；该月已归档时按 `prompt/weekly-runtime.md` 写入归档目录。
- 如果文件已存在，覆盖（重新生成）。

## 通知

生成成功后发送通知。通知消息格式：

```json
{
  "title": "📋 本周简报回顾已生成",
  "body": "YYYY-Wxx 本周回顾.md 已保存至 <runtime.output.root>/YYYY-MM/",
  "audience": "owner",
  "channels": ["bridge-owner-wechat", "desktop", "console"]
}
```

通知失败不影响已生成的 Markdown 文件。

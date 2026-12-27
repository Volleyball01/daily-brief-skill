# weekly-runtime.md

> 用途：每周简报回顾任务运行时短指令。
> 周报只汇总已有日报，不重新搜索新闻、天气或 Deep Reading。
>
> 本文件是唯一周报执行入口；知识字段按需要读取现有 schema 文档，整份读取也可运行。

## 配置开关与期望调度

先读取唯一权威 `<config_root>/daily-brief.config.json` 的 `recap.weekly.enabled`、`recap.weekly.schedule` 和 `timezone`，再解析本机 runtime 或读取数据。
用 `pwsh -NoProfile -File "<skill_root>/scripts/resolve-config.ps1"` 取得它的绝对路径；输出 `RUNTIME_CONFIG_ERROR` 或退出码非 0 时立即停止并报告原文，不写作、不发信，也不改用示例配置。
`enabled=false` 时立即结束：不解析 runtime、不读写日报/知识库、不发通知、不移动目录。手动触发同样遵守开关。
schedule 是期望的外部触发时刻，不证明外部定时任务已建立；执行日期、周/月范围与时间判断都使用 config 时区。平台上的现有任务必须由用户自己的 Agent 单独核对和同步。

每周触发日与时刻读取 `recap.weekly.schedule.weekday` / `recap.weekly.schedule.time`。知识提取从属于成功周报，不设独立 knowledge 开关。

触发方式读取 `recap.weekly.trigger`：缺省（字段不存在）= `scheduled`，平台任务到点直接执行本文件；`reminder` 时 `schedule.time` 只是提醒时刻（由 `prompt/recap-reminder.md` 发提醒），周报由用户之后手动触发本文件，规则完全相同；其他任何值（含 `null`）立即停止，不解析 runtime、不读写数据，报告「recap.weekly.trigger 无效」并建议运行 `scripts/validate-config.ps1`。

## 1. 日期范围

- 使用 `<config_root>/daily-brief.config.json` 中的 timezone（如 `Asia/Tokyo` / `Asia/Shanghai`）确定的本地日期。
- 默认范围：config 时区今天所在的 ISO 周（周一至周日）。
- 手动补跑：用户在触发时明确给出 ISO 周（如 `2026-W39`）时，范围改为该周的周一至周日；只接受 `YYYY-Wxx` 且该周日不晚于 config 时区今天，格式不对或是未来的周时停止并说明，不猜测。补跑只换周范围，其余规则不变。
- 不使用 UTC 日期替代 config 时区周范围。

## 2. 日报路径查找

### 首轮读取和解释器硬性要求

- 必须使用 `pwsh`（PowerShell 7）。禁止使用 `powershell.exe` 或 Windows PowerShell 5.1。
- 第一轮只能完整读取本文件；在读取完成前，不得并行调用路径脚本或执行其他路径检查。
- 路径脚本必须使用下面唯一允许的调用模板，并提供四个必选参数 + `-OutFile`。
- 禁止无参数调用。
- 禁止把脚本调用改写为 `powershell -Command`、dot-source 或任何自制等价逻辑。

### 运行时路径解析（本机 runtime contract，先于路径清单脚本）

本文件不写死任何机器路径。`<skill_root>` = 本 skill 目录（包含 `SKILL.md`、本文件所在 `prompt/` 的上一级目录）。数据目录只来自本机 runtime 解析结果，调用模板（单行）：

```powershell
pwsh -NoProfile -File "<skill_root>\scripts\resolve-runtime.ps1" -Stage weekly -OutFile "<tmp_runtime_json>"
```

- `<tmp_runtime_json>` = 唯一临时 JSON 路径，形如 `$env:TEMP\daily-brief-runtime-<YYYY-Wxx>-<8 位随机值>.json`（与 `-OutFile` 生命周期规则相同：运行前不存在、运行后确认退出码 0 且文件非空，读取后删除）。
- 退出码 0：用 Read 工具读取该 JSON，取 `output.root` 作为 `<output_root>`、`output.archive_root` 作为 `<archive_root>`、`knowledge.*_index` 作为 knowledge 文件路径。
- 退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`：记录错误原文并结束本次周报任务。不得猜测路径、不得回退到任何历史路径、不得自行创建替代目录。

使用路径清单脚本获取本周日报路径。唯一允许的调用模板（必须单行，反引号续行在 exec_command 传递时会塌陷导致参数丢失）：

```powershell
pwsh -NoProfile -File "<skill_root>\scripts\list-weekly-brief-paths.ps1" -StartDate "<week_start>" -EndDate "<week_end>" -OutputRoot "<output_root>" -ArchiveRoot "<archive_root>" -OutFile "<tmp_json_path>"
```

`<week_start>` / `<week_end>` 为 ISO 周起止日；root 参数只取上述 runtime 输出。
`<tmp_json_path>` 为运行前不存在的唯一临时 JSON，例如
`$env:TEMP\weekly-brief-paths-<YYYY-Wxx>-<8 位随机值>.json`。
必须使用 `-OutFile` + Read；外层 shell 可能丢失 stdout 或使中文乱码（mojibake），
禁止捕获 stdout、失败后回退 stdout 或复用旧文件。

**临时文件生命周期**：

1. 运行前：确认目标路径不存在（脚本对已存在的文件 fail closed，报错退出，绝不覆盖）。
2. 运行后：必须同时确认进程退出码为 0，且文件存在、非空、可解析为 JSON 数组。
3. 读取：确认通过后使用 Read 工具读取该文件。
4. 清理：成功读取后删除临时文件；删除失败可忽略，不影响结果。

脚本输出 JSON 数组（任意日期范围始终为数组），每项包含 date / path / exists / source。
Agent 只读取脚本输出文件，不读取脚本源码，不自行构造路径，不探索目录，不手动执行 `Test-Path`，也不复刻脚本逻辑。

非零退出码（含 `POWERSHELL_7_REQUIRED`）、退出码 0 但输出文件缺失/为空/无效，
均记录路径解析失败并停止本次任务。不调试、不读源码、不拼路径、不换解释器；
不得把失败伪装成 `source=missing`。临时文件已存在时报错：不得读取旧结果（stale 防护）。

如果脚本成功返回某日 `source=missing`，按脚本结果跳过该日并在周报中说明缺失，不得质疑、手动验证或重新解析。

## 3. Markdown-first 产物策略

### 周报输出路径与命名

- 文件名：`YYYY-Wxx-本周回顾.md`（Wxx 为 ISO 周编号，两位补零，如 W31、W06）。
- 路径：`<output_root>/<周日所属YYYY-MM>/YYYY-Wxx-本周回顾.md`（`<output_root>` = runtime `output.root`）。
- 跨月周按周日所在月份归档。
- 补跑场景：若周日所属月份目录不存在，创建后再写入。
- 周日所属月份已被归档（`<output_root>/<YYYY-MM>` 不存在、`<archive_root>/<YYYY-MM>` 存在）：写入 `<archive_root>/<YYYY-MM>/`，不得重新创建 `<output_root>/<YYYY-MM>`；写盘成功后按 `prompt/monthly-archive.md` 第 7 步的补充更新规则更新该目录的 INDEX.md（失败只记 warning）。
- 若文件已存在，覆盖重新生成。

执行顺序固定：

1. 读取脚本输出的本周可用日报路径。
2. 达到可生成条件（至少 2 篇 `exists=true` 日报）后，立即先写出周报 Markdown。
3. Markdown 成功写盘后，再追加 `weather.jsonl`、`deep_reading.jsonl`、`events.jsonl`（调用契约见下方「知识库追加（P2）」小节）。
4. knowledge 追加失败不影响 Markdown 产物。
5. 通知发送最后执行。

### 知识库追加（P2）

知识库追加统一调用：

`<skill_root>\scripts\append-knowledge.ps1`

禁止手工拼接 JSONL 行；禁止用命令行参数直接塞大段 JSON；禁止 Raw append JSON 文本。

**JSON 生成规则**：Agent 先按本周已有日报整理记录，写成 UTF-8 no BOM 的 JSON 数组临时文件，再交给 `append-knowledge.ps1`。每类 knowledge 使用独立、唯一的临时输入文件，例如：

- `$env:TEMP\weekly-knowledge-weather-<YYYY-Wxx>-<random>.json`
- `$env:TEMP\weekly-knowledge-reading-<YYYY-Wxx>-<random>.json`
- `$env:TEMP\weekly-knowledge-events-<YYYY-Wxx>-<random>.json`

**临时 RecordsJsonFile 生命周期**：使用前目标不存在；UTF-8 no BOM；调用完成后删除临时输入文件；不复用旧临时文件；清理失败只记 warning。

**三类调用**：

weather——整理本周已有日报中的天气记录，写成 JSON 数组临时文件后调用：

```
pwsh -NoProfile -File "<skill_root>\scripts\append-knowledge.ps1" -File "<runtime.knowledge.weather_index>" -Kind weather -RecordsJsonFile "<tmp_records_json>"
```

deep_reading——同理，`Kind = deep_reading`：

```
pwsh -NoProfile -File "<skill_root>\scripts\append-knowledge.ps1" -File "<runtime.knowledge.deep_reading_index>" -Kind deep_reading -RecordsJsonFile "<tmp_records_json>"
```

events——同理，`Kind = events`：

```
pwsh -NoProfile -File "<skill_root>\scripts\append-knowledge.ps1" -File "<runtime.knowledge.events_index>" -Kind events -RecordsJsonFile "<tmp_records_json>"
```

**去重契约**：由 `append-knowledge.ps1` 自动完成，Agent 不得自己读取历史 jsonl 做手工查重（同 key 且内容相同跳过；同 key 内容不同整批拒绝，报告 `duplicate_key_conflict`）：

- weather：`date` + `location`
- deep_reading：`date` + `url`
- events：`period` + `source_file` + `topic`

**Schema gate**：记录的 JSON key 与类型见 `docs/knowledge-weather-deep-reading.md`、`docs/knowledge-index-mvp.md` 和 `examples/` 对应 kind 示例；不得自行命名或增加字段，可选字段缺失时省略，不写 null（执行权威 `scripts/lib/knowledge-schema.ps1`）。`append-knowledge.ps1` 写入前校验每条新记录，任一不合格则整批拒绝、一行都不写，并在错误输出中列出 record 序号与字段。被 schema gate 拒绝时，每个 kind 最多修正一次：只按错误修正字段名/类型/格式，写入新的唯一临时文件（不复用旧文件）后重新调用；不得为通过校验编造日报中没有的内容。第二次仍失败即按下方失败策略处理。同 key 但内容不同（`duplicate_key_conflict`）不属于可修正的格式错误：不重试、不改 key 绕过，直接按失败策略处理并在 warning 中写明冲突 key。

**失败策略**：`append-knowledge.ps1` 任意失败（含上面一次重试后仍被拒绝）：记录 warning；不影响已经成功写盘的周报 Markdown；不因此删除或回滚 Markdown；不自行绕过脚本手工追加；不因 knowledge 失败重新搜索内容。

## 写作要求

- 不重新搜索网页；不重新搜索新闻；不重新搜索天气；不重新搜索 Deep Reading。
- 新闻、天气和文章内容只取自本周已存在的日报 Markdown；日报缺失或天气内容不足时，标明缺失后跳过。

读者每天已经看过日报。周报要让他用 5 分钟知道：这周什么变了，哪些事连得起来，接下来盯什么。

### 结构与篇幅

全文 1,500–2,200 字，上限 2,500 字（去掉链接和空白后的字符数）。写盘前用脚本统计，超出就删次要内容。

| 部分 | 内容 | 篇幅 |
|---|---|---|
| 本周三句话 | 本周最重要的变化，只看这里也够 | 约 150 字 |
| 主题（3–4 个，各自成节） | 发生了什么变化、为什么重要、什么还没有结果 | 每个 150–300 字 |
| 其他值得记住的 | 重要但不属于上述主题的单条消息 | 最多 5 条，每条 1–2 句 |
| 值得回头读 | 挑 2 篇深度阅读，附链接，说明为什么值得读和主要局限 | 每篇 1–2 句 |
| 下周看点 | 有日期或明确结果的后续 | 3–5 条 |
| 天气 | 整周走势、异常和预警 | 1–2 句 |

素材少的一周可以更短，某部分没有合适内容就省略。

### 取舍

- 优先写一周内有变化的、影响读者日常生活的、后面还有进展的，其余留在日报里。
- 除要闻外，也看日报的「本周搜索热点」，召回、涨价、停运这类生活消息常在那里。
- 同一主题里的新闻要有共同的原因、影响或走向；连不起来的放进「其他值得记住的」。

### 写法

- 主题按当周新闻来定，标题直接写出变化，如「日本：一边减税，一边加息」。
- 每个主题先讲变化，再讲影响，写成连贯的自然段。日报日期放在句末括号里，如（12-15）。
- 用直接的陈述句和日常用词，句式随内容变化。数字只留能说明变化的。
- 正文只写读者需要的内容，不写生成过程和写作说明。
- 归纳要能从日报事实推出，推测用「可能」等词标明。计划、草案和单方说法按原状态写，如「计划通过」「据伊朗称」。
- 以周日晚上为准：已经过期的提醒不写，已有后续的事写最新进展。

写完对照日报核对一遍数字、日期、链接和事件状态，再写盘。


## 知识提取判断

只处理路径脚本已确认 `exists=true` 的日报。
Markdown 写盘成功后才开始提取；准备记录时完整读取
`docs/knowledge-weather-deep-reading.md`、`docs/knowledge-index-mvp.md`；首次使用某 kind 可读取对应 example。
字段以 `scripts/lib/knowledge-schema.ps1` 执行校验；不要读取脚本源码来复刻 schema gate。

### 天气

调用 `scripts/resolve-display-area-map.ps1`（无参数）取得全部 `<config_root>/profiles/*` 的映射，
不能只用当前 canonical。按每份日报天气段落 1..N 个地点 block 提取；location 取 display_area 映射值。
`conflicts` 或无法对应时跳过 block，维护备注说明，不得猜测。
天气信息足够详细（至少有状况与气温）才提取；缺失/不可用时跳过并标记，不补搜。
周报记录使用来源日报文件名 `source_file` 和 `created_from="weekly-recap"`，不写网站来源字段。

### 深度阅读

每篇文章提取一条；无推荐时跳过，不报错。缺失必填信息且不能从日报条目直接得出时跳过并说明，不编造。
保留 `created_from="weekly-recap"`（数据 provenance 值，不是运行入口路径）。

### 事件

基于已保存周报提取 1-3 个关键事件；不足时可少于 1 条或跳过。主题 2-8 字，
变化摘要 1-3 句、意义 1-2 句、标签 2-4 个；来源为周报文件名。
不得记录 API key、账户、私有路径、邮件原文或可识别通信；必要时改写为泛化描述。
月报不写 events，独立维护二阶知识。

目录创建、字段校验、序列化与去重由 append 脚本负责，不重复追加相同 canonical 内容。
jsonl 写入失败按上方失败策略处理，不额外发桌面通知。

## 通知

生成成功后发送通知。通知消息格式：

```json
{
  "title": "📋 本周简报回顾已生成",
  "body": "YYYY-Wxx 本周回顾.md 已保存至 <本次实际输出路径>",
  "audience": "owner",
  "channels": ["bridge-owner-wechat", "desktop", "console"]
}
```

通知失败不影响已生成的 Markdown 文件。

通知渠道与 fallback 读取 `docs/notification-contract.md`；通知失败不影响 Markdown。

## 运行记忆

**运行记忆**：运行平台要求你读写自己的跨次记忆时适用，没有就跳过。记忆只作参考，与本文件冲突时以本文件为准。写入保持简短：本次结果一行，有新经验才改对应的一条；不写当日新闻和天气内容，不整篇重写。

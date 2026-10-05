# weekly-runtime.md

> 用途：每周简报回顾任务运行时短指令。
> 周报只汇总已有日报，不重新搜索新闻、天气或 Deep Reading。
>
> 入口链：真实任务 / 手动提醒 → 本文件（唯一运行入口）→ `<skill_root>\prompt\weekly-recap.md`（写作 + schema 详细规则）

## 0. 规则加载与权威层级

1. Agent 第一轮必须先完整读取本文件（`weekly-runtime.md`）。
2. 完整读取本文件后、正式读取日报或生成周报之前，必须完整读取：

   `<skill_root>\prompt\weekly-recap.md`

3. `weekly-recap.md` 的职责限定为：周报内容写作规则；weather / deep_reading / events 提取字段与 schema；knowledge 内容与隐私约束。
4. 本文件是运行机制的最高权威，负责：日期范围、日报路径解析、list-weekly-brief-paths.ps1、-OutFile、临时文件生命周期、Markdown-first、周报输出路径与命名、append-knowledge.ps1 调用方式、RecordsJsonFile 生命周期、搜索限制、失败策略、执行顺序。
5. 若 `weekly-recap.md` 与本文件在"怎么执行"方面冲突，一律以本文件（`weekly-runtime.md`）为准。
6. 读取 `weekly-recap.md` 不得导致 Agent：自行查找或拼接日报路径；绕过 list-weekly-brief-paths.ps1；重新搜索新闻、天气或 Deep Reading；绕过 append-knowledge.ps1；手工追加 JSONL。

## 配置开关与期望调度（Issue #42）

先读取唯一权威 `config/daily-brief.config.json` 的 `recap.weekly.enabled`、`recap.weekly.schedule` 和 `timezone`，再解析本机 runtime 或读取数据。
`enabled=false` 时立即结束：不解析 runtime、不读写日报/知识库、不发通知、不移动目录。手动触发同样遵守开关。
schedule 是期望的外部触发时刻，不证明外部定时任务已建立；执行日期、周/月范围与时间判断都使用 config 时区。平台上的现有任务必须由用户自己的 Agent 单独核对和同步。

每周触发日与时刻读取 `recap.weekly.schedule.weekday` / `recap.weekly.schedule.time`。知识提取从属于成功周报，不设独立 knowledge 开关。

触发方式读取 `recap.weekly.trigger`（Issue #45）：缺省（字段不存在）= `scheduled`，平台任务到点直接执行本文件；`reminder` 时 `schedule.time` 只是提醒时刻（由 `prompt/recap-reminder.md` 发提醒），周报由用户之后手动触发本文件，规则完全相同；其他任何值（含 `null`）立即停止，不解析 runtime、不读写数据，报告「recap.weekly.trigger 无效」并建议运行 `scripts/validate-config.ps1`。

## 1. 日期范围

- 使用 `config/daily-brief.config.json` 中的 timezone（如 `Asia/Tokyo` / `Asia/Shanghai`）确定的本地日期。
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

参数说明：
- `<skill_root>` = 本 skill 目录（见上方「运行时路径解析」）
- `<output_root>` = runtime 解析结果的 `output.root`
- `<archive_root>` = runtime 解析结果的 `output.archive_root`
- `<tmp_json_path>` = 唯一临时 JSON 路径，形如 `$env:TEMP\weekly-brief-paths-<YYYY-Wxx>-<8 位随机值>.json`，每次调用生成新名，不与上一轮冲突。

**输出通道说明（必须遵守）**：必须使用 `-OutFile` 将脚本输出写入临时 JSON 文件，再用 Read 工具读取该文件。不得尝试捕获 pwsh 子进程的 stdout——部分执行环境的 shell 工具不回传 stdout 内容，或在捕获中文路径时产生 GBK/UTF-8 编码错配（mojibake）。`-OutFile` 模式让编码全程在 pwsh 7 进程内闭环，绕开外层管道。

**临时文件生命周期**：

1. 运行前：确认目标路径不存在（脚本对已存在的文件 fail closed，报错退出，绝不覆盖）。
2. 运行后：必须同时确认进程退出码为 0，且文件存在、非空、可解析为 JSON 数组。
3. 读取：确认通过后使用 Read 工具读取该文件。
4. 清理：成功读取后删除临时文件；删除失败可忽略，不影响结果。

脚本输出 JSON 数组（任意日期范围始终为数组），每项包含 date / path / exists / source。
Agent 只读取脚本输出文件，不读取脚本源码，不自行构造路径，不探索目录，不手动执行 `Test-Path`，也不复刻脚本逻辑。

如果脚本返回非零退出码，或输出 `POWERSHELL_7_REQUIRED` 等错误：

- 记录明确的路径解析失败并结束本次生产周报任务。
- 不读取脚本源码，不探索目录，不手动拼接路径，不改用其他解释器，也不进入调试循环。
- 不把失败改写成一组 `source=missing` 结果。
- 若脚本退出码为 0 但 `-OutFile` 临时文件不存在或为空，同样视为路径解析失败，按上述规则结束任务。
- 若脚本因临时文件已存在而报错退出，不得读取该已存在文件作为结果（stale 防护）。
- 失败后不得回退尝试捕获 stdout，不得手工拼路径。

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
pwsh -NoProfile -File "<skill_root>\scripts\append-knowledge.ps1" -File "<output_root>\knowledge\weather.jsonl" -Kind weather -RecordsJsonFile "<tmp_records_json>"
```

deep_reading——同理，`Kind = deep_reading`：

```
pwsh -NoProfile -File "<skill_root>\scripts\append-knowledge.ps1" -File "<output_root>\knowledge\deep_reading.jsonl" -Kind deep_reading -RecordsJsonFile "<tmp_records_json>"
```

events——同理，`Kind = events`：

```
pwsh -NoProfile -File "<skill_root>\scripts\append-knowledge.ps1" -File "<output_root>\knowledge\events.jsonl" -Kind events -RecordsJsonFile "<tmp_records_json>"
```

**去重契约**：由 `append-knowledge.ps1` 自动完成，Agent 不得自己读取历史 jsonl 做手工查重（同 key 且内容相同跳过；同 key 内容不同整批拒绝，报告 `duplicate_key_conflict`）：

- weather：`date` + `location`
- deep_reading：`date` + `url`
- events：`period` + `source_file` + `topic`

**Schema gate**：记录的 JSON key 与类型以 `weekly-recap.md` 列出的字段为准（执行权威 `scripts/lib/knowledge-schema.ps1`）。`append-knowledge.ps1` 写入前校验每条新记录，任一不合格则整批拒绝、一行都不写，并在错误输出中列出 record 序号与字段。被 schema gate 拒绝时，每个 kind 最多修正一次：只按错误修正字段名/类型/格式，写入新的唯一临时文件（不复用旧文件）后重新调用；不得为通过校验编造日报中没有的内容。第二次仍失败即按下方失败策略处理。同 key 但内容不同（`duplicate_key_conflict`）不属于可修正的格式错误：不重试、不改 key 绕过，直接按失败策略处理并在 warning 中写明冲突 key。

**失败策略**：`append-knowledge.ps1` 任意失败（含上面一次重试后仍被拒绝）：记录 warning；不影响已经成功写盘的周报 Markdown；不因此删除或回滚 Markdown；不自行绕过脚本手工追加；不因 knowledge 失败重新搜索内容。

## 4. 内容规则

- 按主题聚合，不简单逐日罗列。
- 不重新搜索新闻。
- 不重新搜索天气。
- 不重新搜索 Deep Reading。
- 所有事实来自本周日报。
- 如果日报缺失，明确标记缺失，不补写。

## 5. 失败策略

- 平台上限前优先保证 Markdown 产物。
- 若 knowledge 追加失败，记录 warning，但任务不应因此丢失周报 Markdown（契约见「知识库追加（P2）」小节）。

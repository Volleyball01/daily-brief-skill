# weekly-runtime.md

> 用途：每周简报回顾任务运行时短指令。
> 周报只汇总已有日报，不重新搜索新闻、天气或 Deep Reading。

## 1. 日期范围

- 使用 Asia/Tokyo / JST。
- 周报范围按任务定义计算。
- 不使用 UTC 日期替代 JST 周范围。

## 2. 日报路径查找

### 首轮读取和解释器硬性要求

- 必须使用 `pwsh`（PowerShell 7）。禁止使用 `powershell.exe` 或 Windows PowerShell 5.1。
- 第一轮只能完整读取本文件；在读取完成前，不得并行调用路径脚本或执行其他路径检查。
- 路径脚本必须使用下面唯一允许的调用模板，并提供全部四个参数。
- 禁止无参数调用。
- 禁止把脚本调用改写为 `powershell -Command`、dot-source 或任何自制等价逻辑。

使用路径清单脚本获取本周日报路径。唯一允许的调用模板（必须单行，反引号续行在 exec_command 传递时会塌陷导致参数丢失）：

```powershell
pwsh -NoProfile -File "<skill_root>\scripts\list-weekly-brief-paths.ps1" -StartDate "<week_start>" -EndDate "<week_end>" -OutputRoot "<output_root>" -ArchiveRoot "<archive_root>"
```

参数说明：
- `<skill_root>` = `<skill_root>`
- `<output_root>` = `<data_root>`
- `<archive_root>` = `<data_root>\archive`

脚本输出 JSON 数组，每项包含 date / path / exists / source。
Agent 只读取脚本输出，不读取脚本源码，不自行构造路径，不探索目录，不手动执行 `Test-Path`，也不复刻脚本逻辑。

如果脚本返回非零退出码，或输出 `POWERSHELL_7_REQUIRED` 等错误：

- 记录明确的路径解析失败并结束本次生产周报任务。
- 不读取脚本源码，不探索目录，不手动拼接路径，不改用其他解释器，也不进入调试循环。
- 不把失败改写成一组 `source=missing` 结果。

如果脚本成功返回某日 `source=missing`，按脚本结果跳过该日并在周报中说明缺失，不得质疑、手动验证或重新解析。

## 3. Markdown-first 产物策略

执行顺序固定：

1. 读取脚本输出的本周可用日报路径。
2. 达到可生成条件（至少 2 篇 `exists=true` 日报）后，立即先写出周报 Markdown。
3. Markdown 成功写盘后，再追加 `weather.jsonl`、`deep_reading.jsonl`、`events.jsonl`。
4. knowledge 追加失败不影响 Markdown 产物。
5. 通知发送最后执行。

## 4. 内容规则

- 按主题聚合，不简单逐日罗列。
- 不重新搜索新闻。
- 不重新搜索 Deep Reading。
- 所有事实来自本周日报。
- 如果日报缺失，明确标记缺失，不补写。

## 5. 失败策略

- 平台上限前优先保证 Markdown 产物。
- 若 knowledge 追加失败，记录 warning，但任务不应因此丢失周报 Markdown。

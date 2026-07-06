# weekly-runtime.md

> 用途：每周简报回顾任务运行时短指令。  
> 周报只汇总已有日报，不重新搜索新闻、天气或 Deep Reading。

## 1. 日期范围

- 使用 Asia/Tokyo / JST。
- 周报范围按任务定义计算。
- 不使用 UTC 日期替代 JST 周范围。

## 2. 日报路径查找

使用路径清单脚本获取本周日报路径：

```powershell
pwsh -File <skill_root>/scripts/list-weekly-brief-paths.ps1 `
  -StartDate <week_start> -EndDate <week_end> `
  -OutputRoot <output_root> -ArchiveRoot <archive_root>
```

参数说明：
- `<skill_root>` = `<skill_root>`
- `<output_root>` = `<data_root>`
- `<archive_root>` = `<data_root>\archive`

脚本输出 JSON 数组，每项包含 date / path / exists / source。
Agent 只读取脚本输出，不自行构造路径，不探索目录。

如果某日 source 为 `missing`，跳过该日并在周报中说明缺失，不得卡住或探索。

## 3. Markdown-first 产物策略

执行顺序固定：

1. 读取脚本输出的本周可用日报路径。
2. 先写出周报 Markdown。
3. 再追加 `weather.jsonl`、`deep_reading.jsonl`、`events.jsonl`。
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

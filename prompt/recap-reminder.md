# recap-reminder.md

> 用途：定期回顾「提醒我」模式的提醒任务指令文件。只检查材料是否齐全并发一封提醒邮件；不生成周报 / 月报，不归档。
>
> 入口链：平台上的提醒任务 → 本文件（唯一入口），任务需指定 `<task>` 为 `weekly` / `monthly` / `archive` / `monthly-maintenance`。Scheduler template 的唯一 authority 是 `docs/deployment-modes.md`，部署时使用；运行时直接读取本文件。入口绝对路径仅用于 bootstrap，不是 runtime/data path authority；任务正文不得复制规则、时区、时刻、数据/工具路径或邮箱。

## 0. 规则加载

1. 先完整读取本文件，再做任何操作。
2. 唯一配置权威是 `<config_root>/daily-brief.config.json`（`<skill_root>` = 本 skill 目录，即 `SKILL.md` 所在目录）。用 `pwsh -NoProfile -File "<skill_root>/scripts/resolve-config.ps1"` 取得它的绝对路径；输出 `RUNTIME_CONFIG_ERROR` 或退出码非 0 时立即停止并报告原文，不写作、不发信，也不改用示例配置。时区、开关、触发方式和时刻都只从这里读取，不使用平台任务里的任何时区或时刻。
3. 本任务只读：不写日报 / 周报 / 月报 / INDEX / 知识库，不移动目录，不修改 config 或平台任务，不搜索网页。

## 1. 读取设置并决定是否提醒

每次运行重新读取当前 config。独立 selector 读取 `timezone` 与 `recap.<task>.enabled`、`recap.<task>.trigger`、`recap.<task>.schedule`。触发方式字段分别是 `recap.weekly.trigger`、`recap.monthly.trigger`、`recap.archive.trigger`，缺省（字段不存在）= `scheduled`。

### 合并 selector：monthly-maintenance

本分支先于独立 selector 的 enabled/trigger 判断。只读取现有
`recap.monthly.enabled`、`recap.monthly.trigger`、`recap.monthly.schedule` 与
`recap.archive.enabled`、`recap.archive.trigger`、`recap.archive.schedule` 及 `timezone`；
不得读取或新建 `recap.monthly_maintenance`，不使用 `recap.<task>` 拼出新的配置键。

只有两者 `enabled=true`、`trigger=reminder` 且 `schedule.day_of_month` 和 `schedule.time`
完全相同、配置有效时才继续；缺省 trigger 仍是 scheduled，不满足合并条件。
任一关闭、改为 scheduled、trigger 无效、日期/时刻不同或缺失时，立即停止：
不解析 runtime、不检查材料、不生成临时正文、不发送邮件，报告
「平台上的 monthly-maintenance reminder 已与 config 不一致，请同步定时任务」。
不自行改 config，不自行拆任务。继续时使用两者一致的现有 schedule，绝不选择其中一个不同时间。

### 独立 selector：weekly / monthly / archive

合并模式资格检查通过后跳过本表，直接计算时间并进入第 2–5 步。

| 情况 | 处理 |
|------|------|
| 平台任务没有给出 `<task>`，或不是 weekly / monthly / archive / monthly-maintenance | 停止，不发邮件，报告平台任务说明不完整 |
| `enabled=false` | 立即结束，不解析 runtime、不发邮件；报告「已关闭，可用设置窗口的『同步定时任务』移除这个提醒任务」 |
| `trigger=scheduled`（含缺省） | 立即结束，不发邮件（该回顾已改为自动运行，避免重复）；报告「平台上的提醒任务已过时，请同步定时任务」 |
| `trigger=reminder` | 继续 |
| 其他 trigger 值（含 `null`） | 停止，不发邮件；报告「recap.<task>.trigger 无效」并建议运行 `scripts/validate-config.ps1` |

用 config `timezone` 计算「今天」和当前时刻。周回顾的提醒日是 `recap.weekly.schedule.weekday`，月回顾 / 月归档的提醒日是 `schedule.day_of_month`；合并模式使用两者一致的该字段。今天不是提醒日时仍然发送，但在正文开头加一行「这封提醒的平台时刻与 config 不一致（可能切换过环境），请用设置窗口的『同步定时任务』核对」。

## 2. 运行时路径

```powershell
pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage reminder -OutFile "<唯一临时 JSON 路径>"
```

- 退出码 0：用 Read 读取该 JSON，下文 `<runtime.xxx>` 均指其中字段；读取后删除临时文件。
- 退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`（包括本机没有配置邮件工具）：立即停止并报告错误原文；不得改用其他邮件方式、不得猜测路径、不得创建目录。

## 3. 检查材料是否齐全（只读）

月份目录规则与 `prompt/monthly-recap.md`「读取」第 2 步相同：`<runtime.output.root>/YYYY-MM/` 与 `<runtime.output.archive_root>/YYYY-MM/` 中只有一处有正式日报 `YYYY-MM-DD-早间简报.md` 时用那一处；两处都有时在正文中如实写出两处都有，不做判断。

- **weekly**：范围是 config 时区今天所在的 ISO 周（周一至周日）。日报路径只用 `scripts/list-weekly-brief-paths.ps1`（调用模板、`-OutFile` 与临时文件规则见 `prompt/weekly-runtime.md` 第 2 节），列出已有 / 缺失的日期；再检查周日所属月份目录中是否已有 `YYYY-Wxx-本周回顾.md`。周报至少需要 2 篇日报。
- **monthly**：目标为上一个自然月。统计该月正式日报篇数（月报至少需要 5 篇）与缺失日期；列出周日落在该月的各 ISO 周的 `YYYY-Wxx-本周回顾.md` 是否存在；检查 `YYYY-MM-月度回顾.md` 是否已存在；说明该月是否已归档。
- **archive**：目标为上一个自然月。说明该月仍在 `<runtime.output.root>`（待归档）还是已在 `<runtime.output.archive_root>`（已归档，归档会跳过）；月度回顾是否已生成（`recap.monthly.enabled=true` 而月报尚未生成时，建议先手动运行月回顾）；正式日报篇数。

- **monthly-maintenance**：目标同为上一个自然月，一次检查上述 monthly 与 archive 两部分，共享同一份目录/文件存在性清单。分别记录正式日报数量与缺失日期/周、月报是否存在、是否已归档及是否适合归档。不连续启动 task=monthly 和 task=archive；不执行月回顾/归档入口。

不读取正文内容，不判断质量，不补写任何文件。

### 合并提醒的下一步

按存在性清单生成两个独立小节「Monthly Recap」与「Monthly Archive」，再给出操作顺序。
目录两处都有正式日报或归档状态无法确认时，明确报告歧义、先请用户核对，不建议直接归档或宣称完成。

| 月报 / 归档状态 | 正文与下一步 |
|---|---|
| 月报存在且已归档 | 两部分都写已完成，最终写「本月维护已完成，无需操作」 |
| 月报存在但未归档 | 月报已完成；目录明确且有可归档材料时提示执行 Monthly Archive，否则说明材料不足/歧义，先核对 |
| 月报不存在且未归档 | 材料足够（至少 5 篇日报）时先 Monthly Recap，再 Monthly Archive；材料不足时先说明缺失，不宣称现在适合归档 |
| 月报不存在但已归档 | 归档已完成；材料足够时提示在已归档月份补 Monthly Recap，其 INDEX 刷新遵守既有月报入口；无需重复归档。材料不足时先说明缺失 |

两部分均须说明材料是否足够、月报是否已生成、归档是否完成、现在应做什么；只判断准备度，不改回顾/归档业务逻辑。

## 4. 提醒正文

写成 Markdown 临时文件（UTF-8 no BOM，唯一文件名，如 `$env:TEMP/daily-brief-recap-reminder-<task>-<8 位随机值>.md`）：

- 标题（邮件主题）：`Daily Brief 回顾提醒：<每周回顾 YYYY-Wxx | 每月回顾 YYYY-MM | 每月归档 YYYY-MM | 月度维护 YYYY-MM>`
- 第一段：现在该做什么，以及是否可以开始（材料够 / 不够、已完成 / 未完成）。已完成（文件已存在 / 已归档）时写明「已完成，无需操作」，仍然发送。
- 齐全情况：已有几篇、缺哪几天 / 哪几周。
- 手动触发方式（复制给自己的 Agent）：
  - 每周回顾：执行 `prompt/weekly-runtime.md`；补跑旧的一周时附上 ISO 周，如 `2026-W39`。
  - 每月回顾：执行 `prompt/monthly-recap.md`；提醒模式没有截止时间，上月已归档也可以运行。
  - 每月归档：执行 `prompt/monthly-archive.md`；已归档的月份会跳过，不会重复移动。
- 结尾一行：提醒时间来自 config（独立 selector 为 `recap.<task>.schedule`；合并为一致的 `recap.monthly.schedule` 与 `recap.archive.schedule`，时区 `<timezone>`）。
- 合并模式只生成一个标题、一个临时正文文件，包含两个小节和最终顺序；两者完成也发送一封完成提醒。

正文不得包含密钥、账户、邮箱地址或本机绝对路径。

## 5. 发送

```powershell
& "<runtime.email.command>" --subject "<标题>" --body-file "<临时正文文件>" --markdown
```

- 合并模式在发送前再次核对当前 config；若合并条件失效，删除临时正文并报告上述 stale-task 提示，不发送、不拆任务。
- 只用 runtime 解析出的邮件工具；收件人由该工具决定。不得调用其他邮件命令或通知通道替代。
- 所有 selector（含 monthly-maintenance）共用本发送步骤，只发送一次；合并模式不是两次独立 reminder 调用。退出码非 0 时报告失败原文，不重试。
- 发送后删除临时正文文件；删除失败只记 warning。
- 用户要求「只预览 / 测试」时：完成第 1–4 步，把标题和正文输出给用户，不执行发送。

## 6. 运行摘要

报告：`<task>`、config 时区下的今天、是否发送（或为何没有发送）、齐全情况一句话。

# recap-reminder.md

> 用途：定期回顾「提醒我」模式（Issue #45）的提醒任务指令文件。只检查材料是否齐全并发一封提醒邮件；不生成周报 / 月报，不归档。
>
> 入口链：平台上的提醒任务 → 本文件（唯一入口）。平台任务说明只写「按 `<skill_root>/prompt/recap-reminder.md` 发送 `<task>` 提醒」，`<task>` 为 `weekly` / `monthly` / `archive`；不得在平台任务里写规则、时区、时刻、路径或邮箱。

## 0. 规则加载

1. 先完整读取本文件，再做任何操作。
2. 唯一配置权威是 `<skill_root>/config/daily-brief.config.json`（`<skill_root>` = 本 skill 目录，即 `SKILL.md` 所在目录）。时区、开关、触发方式和时刻都只从这里读取，不使用平台任务里的任何时区或时刻。
3. 本任务只读：不写日报 / 周报 / 月报 / INDEX / 知识库，不移动目录，不修改 config 或平台任务，不搜索网页。

## 1. 读取设置并决定是否提醒

读取 `timezone` 与 `recap.<task>.enabled`、`recap.<task>.trigger`、`recap.<task>.schedule`。触发方式字段分别是 `recap.weekly.trigger`、`recap.monthly.trigger`、`recap.archive.trigger`，缺省（字段不存在）= `scheduled`。

| 情况 | 处理 |
|------|------|
| 平台任务没有给出 `<task>`，或不是 weekly / monthly / archive | 停止，不发邮件，报告平台任务说明不完整 |
| `enabled=false` | 立即结束，不解析 runtime、不发邮件；报告「已关闭，可用设置窗口的『同步定时任务』移除这个提醒任务」 |
| `trigger=scheduled`（含缺省） | 立即结束，不发邮件（该回顾已改为自动运行，避免重复）；报告「平台上的提醒任务已过时，请同步定时任务」 |
| `trigger=reminder` | 继续 |
| 其他 trigger 值（含 `null`） | 停止，不发邮件；报告「recap.<task>.trigger 无效」并建议运行 `scripts/validate-config.ps1` |

用 config `timezone` 计算「今天」和当前时刻。周回顾的提醒日是 `recap.weekly.schedule.weekday`，月回顾 / 月归档的提醒日是 `schedule.day_of_month`。今天不是提醒日时仍然发送，但在正文开头加一行「这封提醒的平台时刻与 config 不一致（可能切换过环境），请用设置窗口的『同步定时任务』核对」。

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

不读取正文内容，不判断质量，不补写任何文件。

## 4. 提醒正文

写成 Markdown 临时文件（UTF-8 no BOM，唯一文件名，如 `$env:TEMP/daily-brief-recap-reminder-<task>-<8 位随机值>.md`）：

- 标题（邮件主题）：`Daily Brief 回顾提醒：<每周回顾 YYYY-Wxx | 每月回顾 YYYY-MM | 每月归档 YYYY-MM>`
- 第一段：现在该做什么，以及是否可以开始（材料够 / 不够、已完成 / 未完成）。已完成（文件已存在 / 已归档）时写明「已完成，无需操作」，仍然发送。
- 齐全情况：已有几篇、缺哪几天 / 哪几周。
- 手动触发方式（复制给自己的 Agent）：
  - 每周回顾：执行 `prompt/weekly-runtime.md`；补跑旧的一周时附上 ISO 周，如 `2026-W39`。
  - 每月回顾：执行 `prompt/monthly-recap.md`；提醒模式没有截止时间，上月已归档也可以运行。
  - 每月归档：执行 `prompt/monthly-archive.md`；已归档的月份会跳过，不会重复移动。
- 结尾一行：提醒时间来自 config（`recap.<task>.schedule`，时区 `<timezone>`）。

正文不得包含密钥、账户、邮箱地址或本机绝对路径。

## 5. 发送

```powershell
& "<runtime.email.command>" --subject "<标题>" --body-file "<临时正文文件>" --markdown
```

- 只用 runtime 解析出的邮件工具；收件人由该工具决定。不得调用其他邮件命令或通知通道替代。
- 只发送一次；退出码非 0 时报告失败原文，不重试。
- 发送后删除临时正文文件；删除失败只记 warning。
- 用户要求「只预览 / 测试」时：完成第 1–4 步，把标题和正文输出给用户，不执行发送。

## 6. 运行摘要

报告：`<task>`、config 时区下的今天、是否发送（或为何没有发送）、齐全情况一句话。

# Monthly recap — task entry

## 配置开关与期望调度

先读取唯一权威 `<config_root>/daily-brief.config.json` 的 `recap.monthly.enabled`、`recap.monthly.schedule` 和 `timezone`，再解析本机 runtime 或读取数据。
用 `pwsh -NoProfile -File "<skill_root>/scripts/resolve-config.ps1"` 取得它的绝对路径；输出 `RUNTIME_CONFIG_ERROR` 或退出码非 0 时立即停止并报告原文，不写作、不发信，也不改用示例配置。
`enabled=false` 时立即结束：不解析 runtime、不读写日报/知识库、不发通知、不移动目录。手动触发同样遵守开关。
schedule 是期望的外部触发时刻，不证明外部定时任务已建立；执行日期、周/月范围与时间判断都使用 config 时区。平台上的现有任务必须由用户自己的 Agent 单独核对和同步。

## 触发方式

同时读取 `recap.monthly.trigger`：缺省（字段不存在）= `scheduled`。
- `scheduled`（自动运行）：`schedule.time` 是运行时刻，平台任务到点直接执行本文件；归档也启用且自动运行时受下文派生截止时间约束。
- `reminder`（提醒我）：`schedule.time` 只是提醒时刻（由 `prompt/recap-reminder.md` 发提醒邮件），月报由用户在之后任意时间手动触发本文件；不检查派生截止时间，上月目录已被归档时按下文「读取」从归档目录读取并写回。
- 其他任何值（含 `null`）：立即停止，不解析 runtime、不写盘，报告「recap.monthly.trigger 无效」并建议运行 `scripts/validate-config.ps1`。
`enabled=false` 时两种方式都立即结束（见上）。

本文件是 daily-brief skill 月报任务的指令文件。SKILL.md 的「Weekly & Monthly Recap」章节定义了入口和约束，设计文档见 `docs/monthly-recap-design.md`，本文件定义具体执行规则。

## 运行时路径（本机 runtime contract）

- 本阶段开始时先执行一次（`<skill_root>` = 本 skill 目录，即 `SKILL.md` 所在目录）：
  ```powershell
  pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage monthly
  ```
  执行环境不可靠回传 stdout 时，追加 `-OutFile "<唯一临时 JSON 路径>"`，再用 Read 读取该文件。
- 输出 JSON 就是本机路径。下文 `<runtime.xxx>` 均指该 JSON 字段（如 `<runtime.output.root>`、`<runtime.status.root>`、`<runtime.evidence.root>`、`<runtime.validator.path>`）。config 文件只提供设置，不提供任何路径。
- 退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`：立即停止本阶段并报告错误原文；不得猜测路径、不得回退到任何历史路径、不得自行创建替代目录。

## 时间约束

- 每月触发日与时刻只读取 `recap.monthly.schedule.day_of_month` / `recap.monthly.schedule.time`；使用当前 config 的 `timezone`，不得假设固定 JST。
- 派生截止时间只在 monthly 与 archive **都启用且都是 `trigger=scheduled`**（字段缺省即 scheduled）时存在；这时它约束本次运行。以下任一情况没有截止时间，任何时间运行都允许，跳过本条全部截止检查：`recap.monthly.trigger=reminder`；`recap.archive.trigger=reminder`（归档的提醒时刻不是月报的截止时间）；`recap.archive.enabled=false`（没有自动归档，就没有由归档推导的截止时间）。
- 截止时间唯一计算规则：同一触发日的 `recap.archive.schedule.time` 减去 10 分钟（归档准备余量）；不得另存 completion_deadline。截止时间存在时，每次写盘或追加知识前重新检查当前 config 时区时间；到达派生截止时间即停止，失败通知，不写半成品、不重试。截止时间存在时必须满足 monthly 开始 < 派生截止 < archive 开始；先运行 config 校验，失败立即停止。

## 读取

1. 读取 `<config_root>/daily-brief.config.json` 的 `timezone` 字段，作为本任务统一的时区基准。获取系统时间并转换为该时区。计算刚结束的上一个自然月 YYYY-MM。例如在 config 时区 2026-07-01 运行时，目标月份为 2026-06。
2. 确定上月目录 `<month_dir>`（只看是否存在正式日报 `YYYY-MM-DD-早间简报.md`）：
   - `<runtime.output.root>/YYYY-MM/` 有正式日报、`<runtime.output.archive_root>/YYYY-MM/` 没有 → `<month_dir>` = 前者（尚未归档）。
   - 前者不存在或没有正式日报、归档目录有 → `<month_dir>` = `<runtime.output.archive_root>/YYYY-MM/`（已归档；手动运行时常见）。
   - 两处都有正式日报 → 停止，不写盘，报告两处路径，由用户决定；不得合并、移动或猜测。
   - 两处都没有 → 视为日报不足（见第 4 步）。
3. 读取 `<month_dir>` 下上月所有日报和周报 Markdown。
4. 如果上月日报少于 5 篇，跳过生成，不发通知。

## 写作要求

- 不重新搜索网页。
- 只读已存在的 Markdown 文件。
- 以"月份趋势"为主线，从周报中提取跨周模式。
- 每个主题 2-5 句，允许引用日报或周报原文。
- 最后加一节"下月关注方向"（2-3 个预期主题），基于本月趋势做合理推断。


## 输出

- 文件名：`YYYY-MM-月度回顾.md`
- 保存到读取时确定的 `<month_dir>`：未归档时为 `<runtime.output.root>/YYYY-MM/`，已归档时写回 `<runtime.output.archive_root>/YYYY-MM/`。不得为已归档月份重新创建 `<runtime.output.root>/YYYY-MM/`。
- 如果文件已存在，覆盖（重新生成）。
- 写回归档目录时（月报晚于归档写入），月报写盘成功后按 `prompt/monthly-archive.md` 第 7 步的格式重新扫描该目录并更新其中的 INDEX.md：保留原「归档时间」，加一行「索引更新时间」，统计与表格包含本月报。INDEX 更新失败不影响已生成的月报，只在运行摘要中说明。

## 通知

生成成功后发送通知。通知消息格式：

```json
{
  "title": "📦 月度简报回顾已生成",
  "body": "YYYY-MM 月度回顾.md 已保存至 <month_dir>",
  "audience": "owner",
  "channels": ["bridge-owner-wechat", "desktop", "console"]
}
```

通知失败不影响已生成的 Markdown 文件。

## 知识库追加（二级知识沉淀）

月报不得写入 `knowledge/events.jsonl`。该文件由周报独占维护，记录一阶事实（"发生了什么"）。

月报沉淀的是二阶知识——跨周综合、结构识别和趋势判断（"这些事情连起来意味着什么"）。落库目标为 `<runtime.knowledge.monthly_index>`（`monthly_knowledge.jsonl`）。月报 Markdown 写盘成功后，把符合硬约束的记录交给 `append-knowledge.ps1 -Kind monthly` 写入；不设候选或 pending 步骤。

### 判断与字段

提取前完整读取 `docs/monthly-knowledge-design.md`（来源锚定、时间跨度、类型标记、结构性增益、禁止把预测写作事实与字段）；
字段执行 authority 是 `scripts/lib/knowledge-schema.ps1`，格式参考 `examples/monthly_knowledge.example.jsonl`。
这里只负责从已有材料生成可靠二阶判断，不复制 schema 表。缺失来源或跨度不足时跳过，不为校验编造。

### 写入

1. 把本月全部记录写成 JSON 数组临时文件（UTF-8 no BOM，唯一路径，形如 `$env:TEMP\monthly-knowledge-<YYYY-MM>-<8 位随机值>.json`；使用前不存在，不复用旧文件）。
2. 调用（单行）：

   ```powershell
   pwsh -NoProfile -File "<skill_root>/scripts/append-knowledge.ps1" -File "<runtime.knowledge.monthly_index>" -Kind monthly -RecordsJsonFile "<tmp_records_json>"
   ```

3. 调用结束后删除临时文件；删除失败只记 warning。
4. 截止时间存在时，调用前按「时间约束」重新检查。

禁止手工拼接 JSONL 行，禁止绕过脚本直接追加或改写 `monthly_knowledge.jsonl`。

### 去重

由 `append-knowledge.ps1` 按 `period` + `topic` 去重：已有同键记录且内容完全相同时跳过（重跑幂等）；同键但内容不同时报告 `duplicate_key_conflict` 并整批拒绝，不会静默保留旧记录，也不会自动覆盖。不要读取现有 `monthly_knowledge.jsonl` 手工查重。

### 容错

- schema gate 拒绝时（错误输出列出 record 序号与字段），最多修正一次：只按错误修正字段名/类型/格式，写入新的唯一临时文件后重新调用；不得为通过校验虚构来源周次或放宽判断。第二次仍失败即放弃本次知识写入。`duplicate_key_conflict` 不可重试：不得改 `topic` 或 `period` 绕过，在运行摘要中写明冲突的 key 与新旧判断的差异，由用户决定是否人工修订已有记录。
- jsonl 写入失败（含上述重试失败、历史行非法导致 fail closed）只在运行摘要中说明，不影响已生成的月报 Markdown 和已发送的通知。

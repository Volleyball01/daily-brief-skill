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

- 每月 1 日 00:05 由 cron 触发执行（早于 01:00 月度归档任务）。触发时刻以 runtime 主机时钟为准；本任务内部的所有日期与时间判断一律使用**当前生效 config 的 timezone**（`config/daily-brief.config.json` → `timezone` 字段），不得假设固定 JST。
- 必须在 00:50（当前生效 config 时区）前完成。超时未写盘 → 失败通知，不写半成品。

## 读取

1. 读取 `config/daily-brief.config.json` 的 `timezone` 字段，作为本任务统一的时区基准。获取系统时间并转换为该时区。计算刚结束的上一个自然月 YYYY-MM。例如在 config 时区 2026-07-01 00:05 运行时，目标月份为 2026-06。
2. 读取 `<runtime.output.root>/YYYY-MM/` 目录下上月所有日报和周报 Markdown。
3. 如果上月日报少于 5 篇，跳过生成，不发通知。

## 写作要求

- 不重新搜索网页。
- 只读已存在的 Markdown 文件。
- 以"月份趋势"为主线，从周报中提取跨周模式。
- 每个主题 2-5 句，允许引用日报或周报原文。
- 最后加一节"下月关注方向"（2-3 个预期主题），基于本月趋势做合理推断。


## 输出

- 文件名：`YYYY-MM-月度回顾.md`
- 保存到 `<runtime.output.root>/YYYY-MM/` 目录。
- 如果文件已存在，覆盖（重新生成）。

## 通知

生成成功后发送通知。通知消息格式：

```json
{
  "title": "📦 月度简报回顾已生成",
  "body": "YYYY-MM 月度回顾.md 已保存至 <runtime.output.root>/YYYY-MM/",
  "audience": "owner",
  "channels": ["bridge-owner-wechat", "desktop", "console"]
}
```

通知失败不影响已生成的 Markdown 文件。

## 知识库追加（二级知识沉淀）

月报不得写入 `knowledge/events.jsonl`。该文件由周报独占维护，记录一阶事实（"发生了什么"）。

月报沉淀的是二阶知识——跨周综合、结构识别和趋势判断（"这些事情连起来意味着什么"）。最终落库目标为 `<runtime.output.root>/knowledge/monthly_knowledge.jsonl`。月报生成 Markdown 后，将符合硬约束的知识记录直接追加到该文件。

### 硬约束

每条月报知识记录必须满足：
- 来源锚定：引用 ≥2 个一阶事件（周报 events.jsonl 中的记录，或不同周次的周报 Markdown 文件）
- 时间跨度：覆盖范围 ≥14 天
- 类型标记：`insight`（跨周综合）/ `trend`（趋势判断）/ `watchlist`（后续观察变量）/ `open_question`（开放问题）/ `forecast`（预测）
- 结构性增益：说明这条记录比单个周报事件多了什么理解（不是复述，而是连接、转向、弧线或持续变量识别）
- 禁止把预测写作事实；预测应标注 `type: forecast` 并注明置信度

### 字段与示例

每条记录为一行合法 JSON，包含以下字段：

```jsonl
{"period":"2026-06","granularity":"month","type":"insight","topic":"波斯湾冲突弧线","thesis":"美伊冲突走完从升级到脆弱停火的完整弧线","shifts":["美伊关系从军事对抗转向外交谈判框架"],"carry":["（首月无 carry）"],"open":["7月多哈会谈能否落实海峡通行"],"note":"波斯湾部分把握较大，W23-W26周报素材充分","source_periods":["2026-W23","2026-W24","2026-W25","2026-W26"],"structural_gain":"将四周分散事件综合为完整弧线","span_days":28,"confidence":"high"}
```

- thesis：月报不是周报的扩写而是反刍。周报没有论点只有列表，月报必须有判断。
- shifts：沉淀认知而非重复新闻。"发布了政策"是事件，"监管基调从宽松转向收紧"是认知。
- carry：跨月接力，让下月报知道上月判断被验证或修正了什么。
- open：未闭合线索，显式标记避免下月遗忘。
- note：元认知注释，记录写这条时的把握程度，为未来的自我校准留存档案。
- span_days：覆盖天数，硬约束要求 ≥14。
- confidence：`high` / `medium` / `low`，必填。

### 写入

月报生成 Markdown 后，将符合硬约束的记录直接追加到 `monthly_knowledge.jsonl`。不设候选或 pending 步骤——月报在自己的知识库领地内拥有完整写入权限。

### 去重

追加前读取现有 `monthly_knowledge.jsonl`。如果已存在相同 `period` + `topic` 且 `thesis` 无实质变化的记录，跳过。

### 容错

jsonl 写入失败不影响已生成的月报 Markdown 和已发送的通知。

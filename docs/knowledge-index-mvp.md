# Knowledge Index MVP — Schema & Design

## 概述

knowledge index 是周回顾的一阶事件日志。目的：为周报/月报中的跨期主题提供一个极简的、可追加的事件日志。

**MVP 原则**：
- append-only：只追加，不重写
- 去重：追加前按 `period` + `source_file` + `topic` 检查已有记录，内容完全相同则跳过，内容不同则报告 `duplicate_key_conflict` 并整批拒绝
- 不做向量检索
- 不做全文索引
- 不自动清理（后续可选）

## Schema

每行一个 JSON object（JSONL 格式）：

```json
{
  "period": "2026-W26",
  "topic": "日本货币政策与日元走势",
  "what_changed": "本周多次出现日元、物价与政策预期相关内容。",
  "why_it_matters": "该主题可能继续影响日本生活成本与市场预期。",
  "source_file": "2026-W26-本周回顾.md",
  "tags": ["日本", "经济", "货币政策"]
}
```

字段说明：

| 字段 | 类型 | 说明 |
|------|------|------|
| `period` | string | ISO 周 `YYYY-Wxx` 或月份 `YYYY-MM` |
| `topic` | string | 主题名（2-8 字） |
| `what_changed` | string | 本周/月发生了什么变化（1-3 句） |
| `why_it_matters` | string | 为什么值得关注（1-2 句） |
| `source_file` | string | 来源周报/月报文件名 |
| `tags` | array of string | 标签列表（2-4 个） |

字段全部必填，不允许其他字段。执行 authority 是 `scripts/lib/knowledge-schema.ps1`
（见 [knowledge schema](knowledge-schema.md)）：`append-knowledge.ps1` 对新记录做 schema gate，
脚本只检查格式（`period` 为 `YYYY-Wxx` 或 `YYYY-MM`、`source_file` 为周报/月报文件名、
`tags` 为非空字符串数组）；条数、字数等写作要求仍由 prompt 约束。

## 当前写入边界

- `prompt/weekly-runtime.md` 读取 `prompt/weekly-recap.md`，生成周回顾后通过
  `scripts/append-knowledge.ps1` 追加一阶 events。
- Daily 可读索引做去重，但不追加。Monthly 不写 events，使用独立二阶知识文件。
- 字段表保留现存 schema 的兼容范围，当前 writer 权限由 execution prompt 决定；
  不因整理文档改变 schema。回顾由 Agent 依 prompt 生成，不需要额外生成脚本。
## 文件位置

| 内容 | 路径 |
|------|------|
| 事件日志（live） | `<runtime.knowledge.events_index>` |
| Schema 定义（本文件） | `docs/knowledge-index-mvp.md` |
| 示例数据 | `examples/events.example.jsonl` |

# Knowledge Index MVP — Schema & Design

## 概述

knowledge index 是 Issue #6 的 Phase 4。目的：为周报/月报中的跨期主题提供一个极简的、可追加的事件日志。

**MVP 原则**：
- append-only：只追加，不重写
- 去重：追加前按 `period` + `source_file` + `topic` 检查已有记录，重复则跳过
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

## 使用前提

- 需先有 `build-weekly-recap` 和 `build-monthly-recap` 脚本（本 PR 不包含，后续实现）
- 脚本在生成周报/月报后，在最后追加 1-3 条 events 到 `knowledge/events.jsonl`
- `knowledge/` 目录首次运行时由脚本创建

## 文件位置

| 内容 | 路径 |
|------|------|
| 事件日志（live） | `<runtime.output.root>/knowledge/events.jsonl` |
| Schema 定义（本文件） | `docs/knowledge-index-mvp.md` |
| 示例数据 | `examples/events.example.jsonl` |

本文件是 daily-brief skill 月报任务的指令文件。SKILL.md 的「Weekly & Monthly Recap」章节定义了入口和约束，设计文档见 `docs/monthly-recap-design.md`，本文件定义具体执行规则。

## 时间约束

- 每月 1 日 00:05 JST 执行（早于 01:00 月度归档任务）。
- 必须在 00:50 JST 前完成。超时未写盘 → 失败通知，不写半成品。

## 文件锁

生成期间维护 `.monthly-recap.lock` 锁文件。锁文件使用 `New-Item` 原子创建。产生锁冲突时（与 01:00 归档任务竞态），暂停重试最多 3 次，仍冲突则放弃本次月报生成。

## 读取

1. 获取系统时间并转换为 JST。日期为上个月的 1 日（次月 1 日执行时处理为上上月）。
2. 读取 `<archive.root>/YYYY-MM/` 目录下上月所有日报和周报 Markdown。
3. 如果上月日报少于 5 篇，跳过生成，不发通知。

## 写作要求

- 不重新搜索网页。
- 只读已存在的 Markdown 文件。
- 以"月份趋势"为主线，从周报中提取跨周模式。
- 每个主题 2-5 句，允许引用日报或周报原文。
- 最后加一节"下月关注方向"（2-3 个预期主题），基于本月趋势做合理推断。
- 篇幅控制在 600-1000 字。

## 输出

- 文件名：`YYYY-MM-月度回顾.md`
- 保存到 `<output.root>/YYYY-MM/` 目录。
- 如果文件已存在，覆盖（重新生成）。

## 通知

生成成功后发送通知。通知消息格式：

```json
{
  "title": "📦 月度简报回顾已生成",
  "body": "YYYY-MM 月度回顾.md 已保存至 <output.root>/YYYY-MM/",
  "audience": "owner",
  "channels": ["bridge-owner-wechat", "desktop", "console"]
}
```

通知失败不影响已生成的 Markdown 文件。

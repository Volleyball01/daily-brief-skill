本文件是 daily-brief skill 周报任务的指令文件。SKILL.md 的「Weekly & Monthly Recap」章节定义了入口和约束，本文件定义具体执行规则。

## 读取

1. 获取系统时间并转换为 JST（Asia/Tokyo）。
2. 由同一个本地日期计算当前周的 ISO 周数及所属月份。
3. 读取 `<output.root>/YYYY-MM/` 目录下本周（周一至周日）所有 `YYYY-MM-DD-早间简报.md` 文件。

## 写作要求

- 不重新搜索网页。
- 只读已存在的日报 Markdown 文件。
- 如果本周日报不足 2 篇，跳过生成，不发通知。
- 以"本周发生了什么"为主线，以主题聚合而非逐天罗列。
- 每个主题摘要 1-3 句，允许直接引用日报原文。
- 避免简单重复日报标题；提取跨天模式或趋势。
- 篇幅控制在 300-600 字，不要写全文。

## 输出

- 文件名：`YYYY-Wxx-本周回顾.md`
- 保存到 `<output.root>/YYYY-MM/` 目录。
- 如果文件已存在，覆盖（重新生成）。

## 通知

生成成功后发送通知。通知消息格式：

```json
{
  "title": "📋 本周简报回顾已生成",
  "body": "YYYY-Wxx 本周回顾.md 已保存至 <output.root>/YYYY-MM/",
  "audience": "owner",
  "channels": ["bridge-owner-wechat", "desktop", "console"]
}
```

通知失败不影响已生成的 Markdown 文件。

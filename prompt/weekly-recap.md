本文件是 daily-brief skill 周报任务的指令文件。SKILL.md 的「Weekly & Monthly Recap」章节定义了入口和约束，本文件定义具体执行规则。

## 读取

1. 获取系统时间并转换为 JST（Asia/Tokyo）。
2. 计算当前 JST 日期所属 ISO 周的周一至周日 7 个日期。
3. 对每一天分别按该日期的 `YYYY-MM` 定位目录：

   * 先查 `<output.root>/YYYY-MM/YYYY-MM-DD-早间简报.md`
   * 如果不存在，再查 `<archive.root>/YYYY-MM/YYYY-MM-DD-早间简报.md`
4. 读取这 7 个日期中实际存在的日报 Markdown 文件。
5. 如果本周日报不足 2 篇，跳过生成，不发通知。

## 写作要求

- 不重新搜索网页。
- 只读已存在的日报 Markdown 文件。
- 以"本周发生了什么"为主线，以主题聚合而非逐天罗列。
- 每个主题摘要 1-3 句，允许直接引用日报原文。
- 避免简单重复日报标题；提取跨天模式或趋势。
- 篇幅控制在 300-600 字，不要写全文。

## 输出

- 文件名：`YYYY-Wxx-本周回顾.md`
- 保存到周日日期所属月份的目录：`<output.root>/<sunday-YYYY-MM>/YYYY-Wxx-本周回顾.md`。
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

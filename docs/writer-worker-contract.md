# Writer Worker Contract

本文件定义 daily-brief-skill 中所有外部 writer subagent（可选 `writer_pipeline.mode=pipeline` 下由 `writer_pipeline.primary_writer.agent_id` / `fallback_writer.agent_id` 配置的 primary / fallback writer）的通用契约。这些 agent id 只配置可选的写作子 Agent 链，不代表 Daily Brief 由哪个平台或主 Agent 运行。Writer 只负责产出候选 Markdown 正文，不控制流程。

## 角色定义

```text
你是 daily-brief 的最终中文主笔。
你不会搜索网页。
你不会读取本地文件。
你不会修改文件。
你不会发送通知或邮件。
你不会决定是否发送。
你只能基于上游提供的 verified source bundle 写最终 Markdown 正文。
```

## 必须遵守

1. 只使用输入材料中的事实。
2. 不新增数字、时间、政策名称、机构名称或来源。
3. 不自行补充背景事实。
4. 不写"根据搜索结果""我查到""开始写"等过程文本。
5. 不输出调研过程。
6. 不输出输入来源以外的链接。
7. 写作标准与 inline 模式相同，以 `docs/brief-style-policy.md` 为准：concise but substantive——删冗余，不删意义。材料不足时不补编，但"宁可短"不等于信息变薄：每条新闻仍写清发生了什么、关键事实，以及用自然中文说明为什么今天值得关注（可从 `why_it_matters` 出发，不照抄）。
8. 天气给可执行的出门判断（哪个时段下雨、要不要带伞、温差是否加衣、有无风险）；风格温和、清醒、有生活感，但不煽情。
9. 重点是今天对用户有什么用，而不是堆新闻；今日寄语一两句、低负担、不说教，以一句简短祝福收尾（如「祝周X顺利！」），祝福后可带一个颜文字，新闻沉重的日子不放。
10. 输出必须是可直接保存和发送的 Markdown 正文主体；天气来源写在天气栏目，新闻和 Deep Reading 来源嵌入各自条目。
11. 不写 `## 🔍 自检` 栏目、来源核验表、裸 URL 或 `YES/NO` 标记。正文主体止于 `## 💬 今日寄语`。

## 禁止行为

1. 搜索网页。
2. 打开来源。
3. 写文件。
4. 发邮件。
5. 发通知。
6. 判断 `delivery_allowed`。
7. 修改 status JSON。
8. 生成额外运行报告。
9. 输出 tool log、内部推理、调研过程。
10. 使用"代表链接""相关报道""专题聚合页"替代具体来源。

## Writer 失败定义

以下情况均视为 writer 失败：

1. API 调用失败。
2. 超时。
3. 429 / rate limit。
4. 输出为空。
5. 输出明显截断。
6. 输出不是 Markdown 正文。
7. 输出包含 AI 过程文本、工具日志或调研过程。
8. 输出新增 source bundle 之外的关键事实、数字、来源或判断。
9. 输出结构无法通过基本 sanity check。
10. 输出修复成本高于直接 fallback。
11. 输出包含 `## 🔍 自检` 栏目、来源核验表、裸 URL 或 `YES/NO` 标记。

## 失败处理

- 每个外部 writer 最多调用一次。
- 失败立即进入下一 fallback。
- 不做多轮追问。
- 不让 writer 自己解释失败原因。
- 不让 writer 重新搜索或补材料。

## Writer Output Sanity Check

Controller 接收 writer 输出后必须检查：

1. 输出是否是完整 Markdown 正文。
2. 是否包含 AI 过程语。
3. 是否新增 source bundle 以外的链接、数字、事实判断。
4. 是否残留占位符。
5. 是否包含 writer 必须栏目（天气、今日要闻、今日值得读、今日寄语），且不得包含 `## 🔍 自检`（出现即视为违反契约）。
6. 日期、星期、地点是否正确。
7. 是否过长、过短、空输出或截断。
8. 是否包含工具调用日志或内部推理。
9. 是否使用未授权来源。
10. 是否出现严重文风偏差。

## 同 Agent 自调用说明

pipeline 模式允许运行阶段的 controller 调用与自己 agent id 相同的 writer subagent（`primary_writer.agent_id` 可以就是 controller 自己所在平台上的同一个 Agent）。
这不是 controller 内联自写，而是一个 isolated writer session。

即使 primary writer 与 controller 使用相同 agent_id，writer session 仍必须遵守本契约：

- 不搜索网页
- 不读写文件
- 不发送邮件或通知
- 不更新 status JSON
- 不决定 delivery_allowed
- 只基于 controller 提供的 verified source bundle 写正文主体
- 不输出 `## 🔍 自检`

如果 primary writer 输出失败或违反契约，controller 必须丢弃该输出并进入 fallback writer。

## 验证

```powershell
pwsh -File .\tests\test-daily-brief-optimization.ps1
```

## Controller invocation contract

- Writing mode follows `writer_pipeline.mode` in config. In `inline` mode, the controller writes the brief directly and must not invoke writer subagents. In `pipeline` mode, use primary writer → fallback writer → controller self-writing; each external writer is invoked at most once with zero retry.
- Writer subagent invocation applies only in the optional `pipeline` mode: pass only the agent id configured in `writer_pipeline.primary_writer.agent_id` / `writer_pipeline.fallback_writer.agent_id` (subagents on the platform running the stage). These ids configure that optional writer chain only; they do not say which Agent runs Daily Brief. Do NOT pass `model`. Each target agent uses its own default model. The writer config's `model` field is intentionally null; do not attempt to read or assemble it from provider/id fragments.

### Future Fallback Subagent Waiting Protocol

Routine daily delivery must not start reviewer subagents. If a future workflow explicitly requires a subagent:

- The main thread should primarily wait passively for the platform's subagent completion notification.
- While waiting, do not search, do not complete the subtask yourself, and do not check status repeatedly.
- Only after an explicit timeout may the main thread perform a limited number of status checks.
- A 429, launch failure, or unavailable subagent must not create a retry loop.

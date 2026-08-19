# Controller Self-Check Checklist — Daily Brief

本文件保留 `reviewer-checklist.md` 名称以兼容旧引用。日常 08:00 主链路中，它不是子代理 reviewer 指南，而是 controller 发送前一次性 P0/P1 自检 checklist。

## 使用范围

- 只在 validator `PASS` 后执行。
- 只检查 P0/P1。
- 不重新搜索。
- 不启动子代理。
- 不重写全文。
- 没有 P0/P1 时继续发送。

## P0/P1 检查项

### 1. 日期

- 标题日期是否等于本次 config 时区日期？
- 标题星期是否与该日期匹配？
- 天气、新闻窗口、文件名、邮件标题是否使用同一个日期？
- **P0**: 日期错误或多处日期不一致。
- **P1**: 星期错误但日期一致。

### 2. 地点

- 天气地点是否与 config `weather.locations[]` 中的 `display_area` 一一对应（数量、顺序、名称）？
- 是否误用相邻城市或泛化区域替代？
- **P0**: 地点错误。

### 3. 空字段、占位符、失败提示

- 是否残留 `{{...}}`、`X℃`、`example.com`、HTML 注释或模板说明？
- 是否有空链接、空标题、空来源、空推荐理由？
- 是否把“失败”“无法获取”“TODO”等过程状态误留在正式内容中？
- **P0**: 核心栏目空缺或正式内容残留占位符。
- **P1**: 非核心字段空缺但影响阅读或可信度。

### 4. AI 过程文字或调试文字

- 是否出现“我将”“以下是”“工具调用”“搜索结果”“validator 输出”“debug”等过程说明？
- 是否把运行摘要、内部判断、审查输出写入简报正文？
- **P0**: 明显 AI 过程或调试文字进入正文。

### 5. 明显无来源重大判断

- 是否出现战争、灾害、重大政治/外交、剧烈市场波动、公共安全、公共卫生等重大判断，但没有对应来源链接或核验记录？
- 是否有无法从来源推出的重大结论、数字或因果判断？
- **P0**: 核心重大判断无来源支撑。
- **P1**: 表述过强，需要降级为来源可支持的说法。

### 6. 重复段落

- 是否有整段或核心条目重复？
- 是否同一新闻被拆成多个重复条目？
- **P1**: 重复影响阅读或误导信息量。

### 7. 严重结构破损

- 是否缺失天气、今日要闻、今日值得读、今日寄语等规定栏目？
- Markdown 标题层级、列表或链接是否严重破坏阅读？
- **P0**: 缺失核心栏目。
- **P1**: 结构破损影响阅读。

## 输出到状态字段

自检无 P0/P1：

```text
self_check_status=PASS
reviewer_status=SKIPPED
gate_status=SENDABLE
delivery_allowed=true
delivery_reason=validator_pass_controller_self_check_pass
```

自检发现 P0/P1：

```text
self_check_status=FAIL
reviewer_status=SKIPPED
gate_status=BLOCKED
delivery_allowed=false
delivery_reason=blocked_controller_self_check_p0_p1
```

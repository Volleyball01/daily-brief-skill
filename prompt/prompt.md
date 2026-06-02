使用 daily-brief skill 生成今日早间简报。

请先读取并遵守每日简报技能说明。

然后读取配置文件：

```text
<skill_root>\config\daily-brief.config.json
```

根据配置文件中的 timezone、output、template、validator、email、weather、news 设置执行任务。

执行流程：

1. 使用系统时间工具获取当前时间，并确认 Asia/Tokyo / JST 日期。
2. 不要自行推理日期；标题日期、星期、天气日期、新闻时间范围、输出目录、文件名、邮件标题必须全部使用同一个 JST 日期。
3. 按配置读取外部 Markdown 模板。
4. 按配置搜索大阪府八尾市今日天气。
5. 按配置搜索今日或昨日可靠重大新闻。
6. 根据模板生成中文 Markdown 草稿。
7. 将草稿保存到预期输出文件路径，作为待审 Markdown 文件。
   - 确保输出月份目录存在。
   - 如果当天文件已存在，可以覆盖。
   - 保存后确认文件存在且非空。
8. 调用 subagent 分身审查待审文件。
   传给 subagent：
   - Markdown 草稿全文
   - 配置摘要（timezone、output、template.path、validator.path）
   - validator 脚本路径
   - 预期 JST 日期
   - 预期输出文件路径

   subagent 必须执行：
   1. 对预期输出文件路径运行 validator 脚本做格式检查。
   2. 自行检查天气地点、新闻来源、链接匹配、新闻排序、是否凑数。
   3. 只返回 PASS 或 FIX。

   返回格式必须为：
   ```
   PASS
   ```
   或：
   ```
   FIX
   - 问题：
   - 修改建议：
   ```

9. 如果 subagent 返回 PASS，进入邮件发送。
10. 如果 subagent 返回 FIX，根据问题修改同一个输出文件，然后再次运行 validator 脚本。
11. 如果复验仍失败或无法修复，不发送邮件并报告失败。
12. 发送前再次确认正式 Markdown 文件存在且非空。
13. 使用配置中的邮件工具，通过 `--body-file` 发送刚保存并通过检查的 Markdown 文件。

本任务不做以下事情：

* 不创建 cron
* 不修改 scheduler
* 不归档旧简报
* 不删除旧文件
* 不修改 skill 文件
* 不修改 config 文件
* 不修改 template 文件
* 不添加 sent.flag 幂等保护

失败处理：

* 天气获取失败：不要编造天气，天气栏写“数据暂无法获取”，继续生成其余部分。
* 新闻不足：只写已核验新闻，不要为了凑数使用低质量来源。
* subagent 调用失败：主 Agent 自行严格自检，通过后继续。
* validator 检查失败：根据错误修改；无法修复则不发送邮件。
* 文件保存失败：不发送邮件，并报告失败。
* 邮件发送失败：保留已生成 Markdown 文件，不删除、不重写、不额外发送微信或桌面通知。

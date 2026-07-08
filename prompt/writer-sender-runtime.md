# writer-sender-runtime.md

> 用途：08:10 JST 每日早间简报写作与发送阶段（Stage 2/4）。
> 本文件供 Writer/Sender cron job 使用。仅从证据文件恢复内容，不进行网络搜索。

## 规则

- 使用 JST 日期，所有日期字段统一。
- 读取 `config/daily-runtime.config.json`。
- 读取 `templates/daily-brief.md` 作为输出格式模板。

## 输入

从 `evidence/YYYY-MM-DD/` 目录读取 JSON 证据文件（由 Collector 在 08:00 写入）：

```text
weather.json      → 天气数据
news.json         → 已核验新闻条目
deep_reading.json → 深度阅读推荐（或 null）
sources.json      → 来源汇总
```

## 输出流程

1. 验证证据文件存在、内容完整。
2. 从证据生成最终 Markdown 简报。
3. 写入 `YYYY-MM/YYYY-MM-DD-早间简报.md`。
4. 运行 post-write check：
   ```powershell
   pwsh -File <config.post_write_check.script> -FilePath <output_file> -ExpectedDate <YYYY-MM-DD>
   ```
5. 运行 validator：
   ```powershell
   pwsh -File <config.validator.path> -FilePath <output_file> -ExpectedDate <YYYY-MM-DD> -TimeZone <config.validator_timezone_id>
   ```
6. validator PASS 后，执行一次 P0/P1 自检（不搜索、不启动子代理、不重写全文）。
7. 自检通过后发邮件；不通过则生成故障报告。

## 禁止操作

- 不进行网络搜索。
- 不重新抓取来源页面（除非证据文件明显无效）。
- 不启动 reviewer subagent。
- 不绕过 validator 或自检发送。
- 不在成功路径上创建额外报告。

## 证据缺失处理

如果证据文件不存在或为空：

- 不自作主张从记忆生成。
- 设置 `writer_status=BLOCKED`，`delivery_allowed=false`。
- 留给 08:20 GPT Supervisor 决策。

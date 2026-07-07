# collector-runtime.md

> 用途：08:00 JST 每日早间简报数据采集阶段（Stage 1/4）。
> 本文件供 Collector cron job 使用。采集后由 Writer/Sender 在 08:10 消费。

## 规则

- 使用 JST 日期，所有日期字段统一。
- 读取 `config/daily-runtime.config.json`。
- 可读取 `templates/daily-brief.md` 了解字段预期，但不写入最终简报。

## 采集范围

### 天气

- 目标：配置中指定的位置（大阪府八尾市）。
- 必须打开最终天气来源页面（优先 tenki.jp + JMA 警報注意報）。
- 记录：天气状况、最高/最低气温、分时段降水概率、带伞建议、警报/注意报。

### 新闻

- 目标：约 4 条已核验重要新闻。
- 必须打开最终来源页面，不从搜索摘要直接写。
- 每条记录：标题、摘要、来源名、URL、发布时间、支持事实、已核验（YES/NO）。

### Deep Reading

- 目标：0 或 1 篇值得读的长文/报告/研究型材料。
- 先读取 `knowledge/deep_reading.jsonl` 去重（如不可用则 fallback 到最近 7 天日报扫描）。
- 已推荐过的 URL 跳过。
- `count_min = 0`：零条是有效结果。

## 证据输出

写完所有证据字段后，写入：

```text
evidence/YYYY-MM-DD/
  weather.json
  news.json
  deep_reading.json
  sources.json
  collector-status.json
```

使用 `update-daily-brief-status.ps1` 的 `-PatchJsonFile` 更新状态：

```powershell
collector_status=DONE
evidence_written=true
sources_attempted=<count>
sources_verified=<count>
```

## 禁止操作

- 不写入最终 Markdown 简报。
- 不运行正式 validator（validate-daily-brief.ps1）。
- 不发送邮件。
- 不决定 `delivery_allowed`。
- 不启动 reviewer subagent。

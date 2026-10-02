# daily-runtime.md

> 用途：每日早间简报单阶段运行时短指令（**legacy 合并式入口**，不是生产入口）。
> 用户偏好与运行参数只来自 `config/daily-runtime.config.json`（键名引用，不写具体数值），与四阶段入口共用同一份 config。
> 本文件只保留 routine run 必需规则。维护说明、架构说明、历史背景请看 SKILL.md 和 docs，不在 routine run 中读取。
>
> **注：新四阶段生产设计已部署。**
> 新生产运行时请使用：
> - `prompt/collector-runtime.md`    — `schedule.collector` 数据采集
> - `prompt/writer-sender-runtime.md` — `schedule.writer_sender` 写作与发送
> - `prompt/gpt-supervisor-runtime.md` — `schedule.supervisor` 条件救援
> - `prompt/recovery-policy.md`      — `schedule.recovery` 机械故障恢复
>
> 当前文件保留为 legacy 兼容入口，未完成四阶段切换前仍可用。
> 「一次完整运行」（强 Agent）模式的入口是 `prompt/full-run.md`，不再以本文件为基础；两种运行方式见 `docs/deployment-modes.md`。

## 运行时路径（本机 runtime contract）

- 本阶段开始时先执行一次（`<skill_root>` = 本 skill 目录，即 `SKILL.md` 所在目录）：
  ```powershell
  pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage writer
  ```
  执行环境不可靠回传 stdout 时，追加 `-OutFile "<唯一临时 JSON 路径>"`，再用 Read 读取该文件。
- 输出 JSON 就是本机路径。下文 `<runtime.xxx>` 均指该 JSON 字段（如 `<runtime.output.root>`、`<runtime.status.root>`、`<runtime.evidence.root>`、`<runtime.validator.path>`）。config 文件只提供设置，不提供任何路径。
- 文中相对写法 `evidence/YYYY-MM-DD/` 指 `<runtime.evidence.root>/YYYY-MM-DD/`；`YYYY-MM/...` 简报路径指 `<runtime.output.root>/YYYY-MM/...`。
- 退出码非 0 或输出 `RUNTIME_CONFIG_ERROR`：立即停止本阶段并报告错误原文；不得猜测路径、不得回退到任何历史路径、不得自行创建替代目录。

## 1. 时间与日期

- 使用 `config/daily-runtime.config.json` 中的 timezone（如 `Asia/Tokyo` / `Asia/Shanghai`）确定的本地日期。
- 每次运行先确认当前时区日期。
- 输出日期、文件名、邮件标题、validator ExpectedDate 必须一致。
- 不要使用 UTC 日期作为日报日期。

## 2. 必读文件

routine run 只读取：

1. `config/daily-runtime.config.json`（仅设置，不含路径）
2. `templates/daily-brief.md`
3. `scripts/resolve-runtime.ps1 -Stage writer` 的输出（本机路径，见「运行时路径」）

除非出现 debug/recovery 指令，不读取完整 `SKILL.md`、总 config、reviewer checklist 或脚本源码。

## 3. 采集范围

### 天气

- 目标：`config/daily-runtime.config.json` 的 `weather.locations[]` 中的每个地点（`location` / `display_area` / `source_priority` 以 config 为准；`nearby_reference` 仅作搜索定位上下文，不写入简报）。
- 必须打开最终天气来源页面。
- 需要包含天气、气温、降水概率、带伞建议、警报/注意报。

### 新闻

- 目标：约 `news.count_target` 条重要新闻（可替换最低项，例外扩容但不超过 `news.count_max`）。
- 必须打开最终来源页面。
- 不从搜索摘要、记忆、转载站直接写正文。
- 三语首轮搜索（ja/zh/en 各 1 条），条件补充最多 `news.supplement_queries.max_queries` 条。核验前粗排、核验后正式排序。达到 `news.count_target` 后可有限前瞻核验，更优候选优先替换最低排名项。地区缺口不能单独触发扩容。时效性依据最新实质性进展。

### Deep Reading

- `deep_reading.enabled=false` 时跳过，栏目写"今日未启用深度阅读推荐。"；否则目标 `deep_reading.count_target` 篇值得读的长文/报告/研究型材料。
- 若 Deep Reading 搜索失败或无合格结果，不视为主任务失败。
- 先读取 `knowledge/deep_reading.jsonl` 做 URL 去重；如不可用，fallback 到最近 `deep_reading.dedupe_days` 天日报正文中的 Deep Reading URL。
- 已推荐过的 URL 跳过。

## 4. 来源核验

每个来源 fetch 后，立即提取紧凑证据：

- title
- url
- published_at / updated_at，如可得
- source
- supporting_fact，一句话
- verified: YES / NO

写作和自检只使用这些紧凑证据，不复制长段原文。

## 5. 写作语言

- 最终简报必须使用自然、准确的简体中文。
- 非中文来源的标题、摘要和推荐理由须翻译或准确转述。
- 专有名词、机构名、原始页面标题或必要引文可保留原文。
- 除上述必要情形外，正文栏目不得使用日语、英语或其他外语整句。
- `## 💬 今日寄语` 必须完全使用中文，不得出现日文假名、日语语法或日文整句。

## 6. 输出文件

- 按 runtime config 计算输出路径。
- 输出文件名格式：`YYYY-MM-DD-早间简报.md`。
- 删除模板注释和所有占位符。
- 文件必须存在且非空。

## 7. Validator 调用契约

不要读取 validator 脚本源码来理解参数。

使用固定格式：

```powershell
pwsh -File <runtime.validator.path> -FilePath <output_file> -ExpectedDate <yyyy-MM-dd> -TimeZone <validator_timezone_id>
```

需要让 validator 同步写入状态时：

```powershell
pwsh -File <runtime.validator.path> -FilePath <output_file> -ExpectedDate <yyyy-MM-dd> -TimeZone <validator_timezone_id> -StatusRoot <runtime.status.root>
```

validator 未 PASS，不得发送。

## 8. 状态 JSON 写入

- 不要用 write 工具直接传 JSON object。
- 状态初始化和更新必须使用 `update-daily-brief-status.ps1` 脚本。
- `write` 工具只允许写字符串内容。

调用方式（生产环境必须使用 `-PatchJsonFile`）：

```powershell
$date = "<yyyy-MM-dd>"
$statusRoot = "<runtime.status.root>"
$patchFile = Join-Path $statusRoot ".patch-$date.json"

$patchJson = @'
{
  "brief_written": true,
  "validator_status": "PASS"
}
'@
[System.IO.File]::WriteAllText($patchFile, $patchJson, [System.Text.UTF8Encoding]::new($false))

pwsh -File <runtime.status.update_script> `
  -Date $date `
  -StatusRoot $statusRoot `
  -PatchJsonFile $patchFile
```

`-PatchJson`（命令行 JSON 字符串）仅在简单手动兼容场景使用。生产环境统一使用 `-PatchJsonFile`。

`update-daily-brief-status.ps1` 是 routine run 中状态写入的唯一方式。不要在日常运行流程中自动 fallback 到 PowerShell inline。极端应急方案仅记录在维护文档中，供人工决策时使用。

## 9. 发送门禁

validator `PASS` 后，controller 必须做一次发送前 P0/P1 自检：

- 只检查日期错误、地点错误、空字段/占位符/失败提示、AI 过程或调试文字、明显无来源重大判断、重复段落、严重结构破损。
- 不重新搜索，不启动子代理，不重写全文，不为了 P2/P3 小问题延迟发送。
- 自检 PASS 时写入 `self_check_status=PASS`、`reviewer_status=SKIPPED`、`gate_status=SENDABLE`、`delivery_allowed=true`、`delivery_reason=validator_pass_controller_self_check_pass`。
- 自检 FAIL 时写入 `self_check_status=FAIL`、`reviewer_status=SKIPPED`、`gate_status=BLOCKED`、`delivery_allowed=false`、`delivery_reason=blocked_controller_self_check_p0_p1`，不得发送。

只有同时满足以下条件才允许发送：

- brief_written = true
- validator_status = PASS
- self_check_status = PASS
- gate_status = SENDABLE
- delivery_allowed = true
- delivery_reason = validator_pass_controller_self_check_pass
- email_sent != true

发送后更新 status。

## 10. 失败与降级

- Weather 失败：写可用天气来源和安全建议；若完全不可得，明确标注天气不可得。
- News 不足：写已核验的合格条目，不为凑数使用未经打开的来源。
- Deep Reading 失败：可跳过，不触发 Recovery。
- 429 / timeout：停止追加搜索，使用已核验材料生成最小可用日报。

# Daily content policy

唯一的写作、内容门禁与失败政策。Writer/Sender 和进入内容 rescue 的 Supervisor
完整读取本文件；Collector 不读取写作/门禁政策。研究标准见
[research policy](daily-research-policy.md)，日期与产物约束见
[run contract](daily-run-contract.md)，字段见 [artifact schema](daily-artifact-schema.md)。
执行顺序和各角色修复权限由 canonical prompt 定义，脚本控制实际校验、发送和状态写入。

## Writing

- Write the final brief in natural, accurate Chinese.
- Translate or faithfully paraphrase non-Chinese titles, summaries, and recommendation reasons. Proper nouns may retain their original form.
- Preserve original source-page titles in verification records; add a Chinese translation only when useful.
- Keep news summaries short, weather advice practical, and evidence notes concise.
- Avoid sensationalism, preaching, internal reasoning, tool logs, and self-introduction.
- Start directly with an H1 and follow the template headings.
- Remove template comments and placeholders.
- Every news item and Deep Reading recommendation must include exactly one clickable Markdown link: `[source name or short label](URL)`. Link text must be informative (source name, short summary), never generic placeholders like "来源" "链接" or "点击查看".

## File, Validation and Delivery

These rules apply to Writer/Sender, content rescue and the writing/delivery part of Full Run.
Collector does not execute them.

- Use the run contract date in title, weekday, weather scope, news window, folder, file name, and delivery subject.
- Save before running a validator that expects a file path.
- Run the validator with: `pwsh -File <runtime.validator.path> -FilePath <output_file> -ExpectedDate <yyyy-MM-dd> -TimeZone <validator_timezone_id>`.
- Repair the same file; do not create uncontrolled copies.
- Never deliver a missing, empty, or failed file.
- Deliver through the single formal entry `scripts/send-if-ready.ps1`: `pwsh -File <runtime.send_if_ready.command> -Date <yyyy-MM-dd>`. Stage 2 / Stage 3 / Stage 4 must not call `runtime.email.command` / `notify_email.ps1` directly for the formal brief. `send-if-ready` re-verifies the full gate, re-runs the validator, sends via `runtime.email.command`, and sets `email_sent=true` / `sent_at` on success.
- For the current run/date, create exactly one final artifact:
  - success: `YYYY-MM-DD-早间简报.md`
  - failure: `YYYY-MM-DD-早间简报-故障报告.md`

## Content approval

### delivery_allowed Semantics (Not Resettable by the Delivery Layer)

`delivery_allowed=true` means exactly one thing: **all content gates passed (validator PASS + Mandatory Chinese Polish Pass + P0/P1 self-check PASS) and sending is allowed.**

It does **not** mean: **the current SMTP / shell / tool execution is guaranteed to succeed.**

Therefore, once all content gates pass and `gate_status=SENDABLE`, `delivery_allowed=true` are written:

- A later failure — email script execution, a tool approval rejected by the Agent platform, SMTP/network/transport failure — must **not** reset `delivery_allowed` back to `false`.
- Instead, keep `delivery_allowed=true`, `gate_status=SENDABLE`, `email_sent=false`, and record the `error` / transport failure separately.
- This is what allows Stage 3 / Stage 4 Recovery to resend later.

Only a **content-gate failure itself** (validator FAIL, self-check P0/P1, validator re-run FAIL) may return to `BLOCKED` / `delivery_allowed=false`.

## Controller P0/P1 Self-Check

validator PASS 且 Polish Pass 完成后执行一次自检。不重新搜索、不启动子代理、不重写全文；
这些限制只适用于检查阶段。Supervisor 可退出检查回到 rescue，再完整执行 Gate，corrective pass 最多一次。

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

Status severity definitions:

- P0 (blocking): wrong date/location, unsupported core fact, hallucinated claim, inaccessible primary source for a core claim.
- P1 (high): source credibility concern, stale source when fresh required, missing critical link, structural defect that breaks reading.
- P2 (medium): minor formatting, tone, or wording issue; non-blocking.
- P3 (low): cosmetic or preference-level suggestion.

Only P0/P1 issues block delivery. P2/P3 issues alone do not block and must not trigger extra search or full rewrites.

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

## Gate Flow

1. Run validator first.
2. Validator FAIL → fault report, no send.
3. Validator PASS → run Mandatory Chinese Polish Pass（规则见 `docs/brief-style-policy.md` §5）. If modifications were made, rerun validator; if validator FAIL, enter repair/fault flow.
4. Validator PASS (or no modification needed) → controller performs one P0/P1 self-check without new search, subagents, or full rewrite.
5. Self-check PASS → persist full `SENDABLE` status, then call `scripts/send-if-ready.ps1` (single formal delivery entry for Stages 2/3/4). The complete status patch also sets `writer_status=PASS`, `brief_written=true`, `brief_path=<absolute path of the validated formal brief>`, `validator_status=PASS`, `email_sent=false`; use `scripts/update-daily-brief-status.ps1 -PatchJsonFile`, never replace the full status object.
6. Self-check FAIL with P0/P1 → fault report, no send.

## Failure Policy

- Insufficient verified content: publish fewer items, including zero.
- Validator is the **hard gate**. Validator failure: repair and rerun once; if unresolved, do not deliver.
- Controller P0/P1 self-check is required after validator `PASS` and Mandatory Chinese Polish Pass completes. If no P0/P1 is found, send; if any P0/P1 is found, do not send.
- Save failure: do not deliver.
- When the hard gate blocks formal delivery (unresolved validator failure or self-check P0/P1 failure), create `YYYY-MM-DD-早间简报-故障报告.md` containing date, weather collection status, news collection status, validator status, self-check status, compatible reviewer status, and the reason formal delivery was skipped.
- If saving the failure report itself fails, do not attempt formal delivery; report through the calling task/system log only.
- If a draft is temporarily needed during the process, use a `.tmp-` prefix (e.g. `.tmp-YYYY-MM-DD-早间简报-draft.md`). On success, rename or write it to the formal filename. On failure, delete the temporary draft. Do not delete, archive, rename, or modify briefs or reports from other dates.
- A failure email is the documented direct-email exception; the formal brief itself never bypasses `send-if-ready`. A failure email is allowed. Its subject should follow `[故障] 早间简报未发送 - YYYY-MM-DD`. Use the failure report md as the body-file. The failure email body must contain: `正式简报未通过自动发送门禁（validator / 审查门禁），因此未发送。`
- Delivery failure: preserve the file, do not retry unless configured, and report through the calling task. Preserve content approval and record transport error as defined in Content approval.
- Write status file after every run, regardless of success or failure.


Routine daily reviewer: none. `reviewer_status=SKIPPED` is retained as status compatibility.

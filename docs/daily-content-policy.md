# Daily content policy

内容门禁、发送与失败政策。Supervisor 进入内容 rescue 时完整读取；Writer/Sender 只在
失败路径读取（正常路径的门禁由 `scripts/finalize-daily-brief.ps1` 执行）。Collector 不读取。
写作标准见 [brief style policy](brief-style-policy.md)，研究标准见
[research policy](daily-research-policy.md)，字段见 [artifact schema](daily-artifact-schema.md)
与 [status schema](daily-status-schema.md)。执行顺序和各角色修复权限由 canonical prompt 定义，
脚本控制实际校验、发送和状态写入。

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
检查清单与 P0/P1 判定见 `prompt/writer-sender-runtime.md` §4（唯一 authority）。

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
5. Self-check PASS → persist full `SENDABLE` status, then call `scripts/send-if-ready.ps1` (single formal delivery entry for Stages 2/3/4). Writer/Sender does both through `scripts/finalize-daily-brief.ps1 -Mode Approve`; Supervisor writes the patch itself, and only after `scripts/finalize-daily-brief.ps1 -Date <date>` (Check mode: never writes status or sends; its only write is the deterministic weather extras, fixed for the day by `<evidence>/<date>/weather-extras.json` on the first Check, so later Checks and Approve leave the brief unchanged; then post-write check, validator, Brief-vs-Evidence, news floor) prints `FINALIZE_CHECK: PASS`. The complete status patch also sets `writer_status=PASS`, `brief_written=true`, `brief_path=<absolute path of the validated formal brief>`, `validator_status=PASS`, `email_sent=false`; use `scripts/update-daily-brief-status.ps1 -PatchJsonFile`, never replace the full status object.
6. Self-check FAIL with P0/P1 → fault report, no send.

## Failure Policy

- News count contract (one floor, from config): the floor is `news.count_min`, or `news.count_target` when `news.allow_fewer_if_unverified=false`. At or above the floor but below `news.count_target` is a legitimate, degraded brief: publish the verified items and never lower verification standards to fill the target. Below the floor the brief is not sendable (zero news never is): Writer/Sender blocks and leaves the day to Supervisor rescue; if rescue still cannot reach the floor with verified items, create the failure report and do not send. Deep Reading `item=null` remains a normal outcome.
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

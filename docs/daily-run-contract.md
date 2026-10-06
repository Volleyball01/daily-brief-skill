# Daily run contract

日报各阶段的共同运行约束。参数只来自 canonical config；确定性行为以现有脚本为准。
实际进入 rescue 的 Supervisor 完整读取本文件。Collector 与 Writer/Sender 的日期与路径由
`scripts/resolve-stage-context.ps1` 确定性给出，只在手动 / 调试运行或失败需要 Run Summary 时读取本文件。
运行阶段不要求完整读取安装、部署或四阶段维护说明。

### Time

- Obtain current time from the system and convert UTC to the configured timezone.
- Use the same local date in all date-bearing inputs and outputs of your stage, including weather/news windows, evidence/status dates and file paths.
- Never infer today's date from memory, conversation, schedule text, or file names.

### Files and Run State

- The **status JSON file** under `<runtime.status.root>` is the sole run-state metadata artifact.
- Evidence JSON files under `evidence/YYYY-MM-DD/` are the approved same-day intermediate artifacts between Collector, Writer/Sender, and Supervisor.
- Do not create any other metadata files.
- Do not delete, archive, rename, or modify briefs or reports from other dates.
- After each run, write a status file to `<runtime.status.root>/YYYY-MM-DD.json` with the full status schema (see `docs/daily-status-schema.md`).

## Run Summary

Output a brief run summary only when running manually, in dry-run or debug mode, or when the process fails. Normal cron success does not require a summary. Never write the summary to the local output directory.

When a summary is needed, include only entries relevant to the stage that actually ran:
- stage / role that ran (Collector, Writer/Sender, Supervisor, Recovery, or one full run);
- reviewer result: `SKIPPED` for routine runs; older values may appear only in fallback/manual contexts;
- primary writer (`pipeline` mode only, configured agent id), status: PASS / FAIL / SKIPPED;
- fallback writer (`pipeline` mode only, configured agent id), status: PASS / FAIL / SKIPPED;
- controller self-writing: enabled or not;
- self-check result: `PASS`, `FAIL`, or `SKIPPED`;
- whether the formal brief was sent;
- if not sent, the reason.

## Out of Scope

Unless explicitly requested, do not create or modify schedules, change `runtime.local.json` / machine paths or delivery channels, archive/delete/rename old briefs, rewrite config/templates during a run, or add idempotency flags.

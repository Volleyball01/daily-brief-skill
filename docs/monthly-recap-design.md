# Monthly Recap / Archive — current overview

Execution authorities: `prompt/monthly-recap.md` and `prompt/monthly-archive.md`.
This overview routes to them; it supplies no separate schedule or algorithm.

## Config and deadline

Use sole canonical config `recap.monthly` / `recap.archive`, in its timezone.
Each reads enabled, trigger (`scheduled | reminder`, absent = scheduled), schedule.
Disabled tasks exit before runtime, including manual starts. Reminder runs only
`prompt/recap-reminder.md`; actual Monthly/Archive starts manually afterwards.
Deadline exists only if both tasks are enabled and scheduled: archive time minus
10 minutes, checked before every write/knowledge append. Otherwise none exists.
No fixed JST deadline or platform job id is part of the current contract.

## Month directory and writes

Monthly chooses the previous natural month. Use output when it contains formal
briefs and archive does not; use archive when output is absent/has no formal briefs
and archive has them. Both with formal briefs means stop/report both, never merge.
Read and write the selected directory. Insufficient material skips per prompt.
After a late write in archive, refresh INDEX via archive prompt step 7, preserving
original archive time and recording index update time. INDEX failure warns without
undoing the saved recap. Monthly writes second-order knowledge only, not events.

Archive follows its original target-conflict, visible-concurrency and post-move
verification rules. Source absent + archived formal briefs means already archived:
no second move, rename or _BCK; refresh INDEX for late recap/count changes, ensure
current month directory only if missing, notify only when INDEX changes. With
source present, retain the existing conflict flow. Scheduled archive cannot move
before its configured time; manual reminder-mode archive has no start-time rule.

## Related contracts

- Weekly ISO-week backfill and archived Sunday-month output: `prompt/weekly-runtime.md`.
- INDEX generation/refresh: `prompt/monthly-archive.md` step 7.
- Second-order schema: [monthly knowledge](monthly-knowledge-design.md).
- Notification channel priority: [notification contract](notification-contract.md).
- Installation and activation: [Getting Started](getting-started.md).

Old fixed times and platform jobs were historical initial designs, retained in
Git history rather than mixed into this current overview. Their removal changes
no runtime behavior. Schema qualification wording remains unchanged: the monthly
knowledge document requires distinct weeks while prompt mentions multiple events;
this existing wording difference is not resolved by repository hygiene.

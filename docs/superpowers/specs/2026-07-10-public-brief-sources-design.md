# Public Brief Sources Design

## Goal

Make the delivered morning brief read as a finished personal briefing: remove the public `## 🔍 自检` appendix, keep weather sources visible inside the weather section, and leave all internal verification and delivery gates unchanged.

## Non-goals

- Do not change the four-stage cron schedule, live cron job records, provider routing, evidence schema, status schema, P0/P1 self-check, validator delivery gate, or email command.
- Do not remove collected evidence or source-to-claim records from `evidence/YYYY-MM-DD/`.
- Do not rewrite existing delivered briefs.

## Design

The final Markdown contains only the reader-facing sections: weather, news, Deep Reading, and daily note. The weather section includes one required `来源：` bullet with one or two named Markdown links. News and Deep Reading retain their existing inline Markdown source links.

The old public self-check appendix is removed from the output template and is no longer required by the post-write check or validator. The invisible P0/P1 self-check remains mandatory: it continues to set `self_check_status`, `gate_status`, `delivery_allowed`, and `delivery_reason` before sending. Full claim-to-source evidence remains in the existing evidence JSON files.

Writer and Supervisor prompts explicitly distinguish reader-facing sources from internal verification. The style policy adds positive editorial guidance: write each news item as a concise Chinese briefing with the event first and its relevance second, without adding facts beyond evidence. The Polish Pass may reorder clauses within one item and remove repeated wording, but may not add sources, facts, or judgments.

## Acceptance criteria

- A valid brief without `## 🔍 自检` passes post-write check and validator.
- A valid brief with a weather `来源：` Markdown link passes post-write check and validator.
- Existing news and Deep Reading Markdown-link requirements remain enforced.
- Internal P0/P1 delivery status requirements remain unchanged.
- Prompt, template, tests, and style policy agree that public self-check content is not part of the delivered brief.
- All PowerShell tests pass and the working tree passes `git diff --check`.

## Scope

- `templates/daily-brief.md`
- `scripts/test-brief-written.ps1`
- `scripts/validate-daily-brief.ps1`
- `tests/test-brief-written.ps1`
- `tests/test-daily-brief-optimization.ps1`
- `prompt/writer-sender-runtime.md`
- `prompt/gpt-supervisor-runtime.md`
- `docs/brief-style-policy.md`

The live cron configuration needs no edit because its four jobs already load the runtime prompts from this repository.

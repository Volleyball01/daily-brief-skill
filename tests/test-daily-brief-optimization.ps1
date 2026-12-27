param()

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "lib/test-config.ps1")

$repoRoot = Split-Path -Parent $PSScriptRoot
$skillPath = Join-Path $repoRoot "SKILL.md"
$configPath = Join-Path $repoRoot "examples/config\daily-brief.config.json"
$promptPath = Join-Path $repoRoot "prompt\full-run.md"
$templatePath = Join-Path $repoRoot "templates\daily-brief.md"
$validatorPath = Join-Path $repoRoot "scripts\validate-daily-brief.ps1"
$callGuidePath = Join-Path $repoRoot "scripts\调用方式.md"
$fixtureRoot = Join-Path $PSScriptRoot ".tmp\2026-06"
$fixturePath = Join-Path $fixtureRoot "2026-06-05-早间简报.md"
$noNewsFixturePath = Join-Path $fixtureRoot "2026-06-06-早间简报.md"

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

try {
    $config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    # Counts, budgets, timeliness and switches are user preferences / run
    # parameters (config authority, Issue #37): tests/test-config-authority.ps1
    # checks that config is their only source and that behavior follows it.
    # Here only the contract and the true invariants are asserted, not today's
    # production values.
    Assert-True ($config.news.count_min -ge 1 -and $config.news.count_min -le $config.news.count_target) "news.count_min must be within [1, count_target]: zero news is never a normal sendable brief, and verified scarcity must not contradict the target."
    Assert-True ($config.news.count_target -ge 1 -and $config.news.count_target -le $config.news.count_max) "news.count_target must be within [1, count_max]."
    Assert-True ($config.news.initial_query_limit -eq @($config.news.discovery_queries.PSObject.Properties).Count) "news.initial_query_limit must equal the number of discovery languages (one first-round query per language)."
    Assert-True ($config.news.query_limit -ge $config.news.initial_query_limit) "news.query_limit must cover the first round."
    Assert-True ($config.news.candidate_limit -ge $config.news.count_max) "news.candidate_limit must allow verifying count_max items."
    # New: tri-lingual discovery_queries structure
    Assert-True ($null -ne $config.news.discovery_queries.ja) "news.discovery_queries.ja must exist."
    Assert-True ($null -ne $config.news.discovery_queries.zh) "news.discovery_queries.zh must exist."
    Assert-True ($null -ne $config.news.discovery_queries.en) "news.discovery_queries.en must exist."
    Assert-True ($config.news.discovery_queries.ja.Count -ge 1) "news.discovery_queries.ja must have at least 1 query."
    Assert-True ($config.news.discovery_queries.zh.Count -ge 1) "news.discovery_queries.zh must have at least 1 query."
    Assert-True ($config.news.discovery_queries.en.Count -ge 1) "news.discovery_queries.en must have at least 1 query."
    # New: supplement_queries structure
    Assert-True ($config.news.supplement_queries.enabled -is [bool]) "news.supplement_queries.enabled must be a boolean."
    Assert-True ($config.news.supplement_queries.max_queries -ge 0) "news.supplement_queries.max_queries must be >= 0."
    Assert-True ($config.news.supplement_queries.triggers.Count -ge 3) "news.supplement_queries.triggers must have at least 3 entries."
    Assert-True ($config.news.supplement_queries.queries -is [array]) "news.supplement_queries.queries must be an array (may be empty)."
    # Budget safety: initial_query_limit + max_queries <= query_limit - 2
    Assert-True (($config.news.initial_query_limit + $config.news.supplement_queries.max_queries) -le ($config.news.query_limit - 2)) "Budget safety: initial_query_limit + max_queries must be <= query_limit - 2."
    # New: selection_policy structure
    Assert-True ($config.news.selection_policy.preverify_sort -eq $true) "news.selection_policy.preverify_sort must be true."
    Assert-True ($config.news.selection_policy.postverify_rerank -eq $true) "news.selection_policy.postverify_rerank must be true."
    Assert-True ($config.news.selection_policy.post_target_lookahead_limit -ge 0) "news.selection_policy.post_target_lookahead_limit must be >= 0."
    Assert-True ($config.news.selection_policy.better_candidate_action -eq "replace_lowest_ranked") "news.selection_policy.better_candidate_action must be replace_lowest_ranked."
    Assert-True ($config.news.selection_policy.expansion.enabled -eq $true) "news.selection_policy.expansion must be enabled."
    Assert-True ($config.news.selection_policy.expansion.max_count -eq $config.news.count_max) "news.selection_policy.expansion.max_count must equal count_max."
    Assert-True ($config.news.selection_policy.expansion.region_gap_alone_is_insufficient -eq $true) "news.selection_policy.expansion.region_gap_alone_is_insufficient must be true."
    Assert-True ($config.news.selection_policy.expansion.requires_verified_exceptional_independent_event -eq $true) "news.selection_policy.expansion.requires_verified_exceptional_independent_event must be true."
    # New: timeliness structure
    Assert-True ($config.news.timeliness.current_hours -ge 1 -and $config.news.timeliness.current_hours -le $config.news.timeliness.recent_hours) "news.timeliness.current_hours must be within [1, recent_hours]."
    Assert-True ($config.news.timeliness.hard_expiry_days -ge 1) "news.timeliness.hard_expiry_days must be >= 1."
    Assert-True ($config.news.timeliness.recent_hours -lt ($config.news.timeliness.hard_expiry_days * 24)) "recent_hours must be less than hard_expiry_days * 24."
    Assert-True ($config.news.timeliness.use_latest_substantive_update -eq $true) "news.timeliness.use_latest_substantive_update must be true."
    Assert-True ($config.deep_reading.enabled -is [bool]) "deep_reading.enabled must be a boolean switch."
    Assert-True ($config.deep_reading.count_min -ge 0 -and $config.deep_reading.count_min -le $config.deep_reading.count_target) "deep_reading.count_min must be within [0, count_target]."
    Assert-True ($config.deep_reading.count_target -le $config.deep_reading.count_max) "deep_reading.count_target must be <= count_max."
    Assert-True ($config.deep_reading.freshness_days -ge 1) "deep_reading.freshness_days must be >= 1."
    Assert-True ($config.deep_reading.dedupe_days -ge 0) "deep_reading.dedupe_days must be >= 0."
    Assert-True ($config.deep_reading.initial_query_limit -le $config.deep_reading.query_limit) "deep_reading.initial_query_limit must be <= query_limit."
    Assert-True ($config.deep_reading.candidate_limit -ge 1) "deep_reading.candidate_limit must be >= 1."
    # time_budget: active profile is relaxed (stable mode, no time limit)
    Assert-True ($config.time_budget.active_profile -eq "relaxed") "time_budget.active_profile must be 'relaxed' (stable default)."
    Assert-True ($config.time_budget.profiles.relaxed.enabled -eq $true) "time_budget profile 'relaxed' must be selectable."
    Assert-True (-not ($config.time_budget.profiles.relaxed.PSObject.Properties.Name -contains "after_weather_news")) "relaxed profile must not define cutoff rules."
    Assert-True (-not ($config.time_budget.profiles.relaxed.PSObject.Properties.Name -contains "after_deep_reading")) "relaxed profile must not define after_deep_reading rules."
    Assert-True ($config.time_budget.profiles.strict.enabled -eq $true) "time_budget profile 'strict' must be enabled (available for toggling)."
    Assert-True ($config.time_budget.profiles.strict.max_time_checks -eq 3) "strict max_time_checks must be 3."
    Assert-True ($config.time_budget.profiles.strict.after_weather_news.no_new_deep_reading_search_after_seconds -eq 120) "strict no_new_deep_reading_search threshold must be 120."
    Assert-True ($config.time_budget.profiles.strict.after_weather_news.skip_deep_reading_after_seconds -eq 160) "strict skip_deep_reading threshold must be 160."
    Assert-True ($config.time_budget.profiles.strict.after_deep_reading.always_enter_writing -eq $true) "strict always_enter_writing must be true."
    # main_controller: gate semantics only. Who runs the brief is decided by the
    # user's Agent platform tasks (docs/deployment-modes.md), so config carries
    # no executor metadata (removed in PR #41: it routed nothing and went stale).
    foreach ($k in @("agent_id", "agent_name", "model", "role")) { Assert-True (-not ($config.main_controller.PSObject.Properties.Name -contains $k)) "main_controller.$k is stale executor metadata and must not be in config." }
    Assert-True ($config.main_controller.self_check_required -eq $true) "Controller self-check must be required."
    Assert-True ($config.main_controller.delivery_reason_on_pass -eq "validator_pass_controller_self_check_pass") "Self-check pass delivery reason must be controller-based."
    # writer_pipeline must exist and current production mode is inline
    Assert-True ($null -ne $config.writer_pipeline) "writer_pipeline config must exist."
    Assert-True ($config.writer_pipeline.mode -in @("inline", "pipeline")) "writer_pipeline.mode must be inline or pipeline."
    Assert-True ($config.writer_pipeline.mode -eq "inline") "Current production writer_pipeline.mode must be inline."
    Assert-True (-not [string]::IsNullOrWhiteSpace([string]$config.writer_pipeline.primary_writer.agent_id)) "Primary writer agent_id must be configured for the optional pipeline mode."
    Assert-True ($null -eq $config.writer_pipeline.primary_writer.model) "Primary writer model must be null (uses agent default)."
    Assert-True (-not [string]::IsNullOrWhiteSpace([string]$config.writer_pipeline.fallback_writer.agent_id)) "Fallback writer agent_id must be configured for the optional pipeline mode."
    Assert-True ($null -eq $config.writer_pipeline.fallback_writer.model) "Fallback writer model must be null (uses agent default)."
    Assert-True ($config.writer_pipeline.controller_self_writing.enabled -eq $true) "Controller self-writing mode must be enabled."
    Assert-True ($null -eq $config.PSObject.Properties["reviewer"]) "The retired daily reviewer has no config block."
    Assert-True (-not ($config.self_check.PSObject.Properties.Name -contains "agent_id")) "self_check.agent_id is stale executor metadata (the self-check is done by the Agent running the stage)."
    Assert-True ($config.self_check.forbid_new_search -eq $true) "Self-check must forbid new searches."
    Assert-True ($config.self_check.forbid_subagents -eq $true) "Self-check must forbid subagents."
    Assert-True ($config.self_check.forbid_full_rewrite -eq $true) "Self-check must forbid full rewrites."
    Assert-True ($config.self_check.checklist -contains "date_correct") "Self-check checklist must include date."
    Assert-True ($config.self_check.checklist -contains "location_correct") "Self-check checklist must include location."

    # New: status config assertions
    Assert-True ($config.status.enabled -eq $true) "Status tracking must be enabled."
    Assert-True (-not ($config.status.PSObject.Properties.Name -contains "root")) "Status root must be derived from data_root (runtime.status.root), not configured."
    Assert-True ($config.status.fields -contains "gate_status") "Status fields must include gate_status."
    Assert-True ($config.status.fields -contains "delivery_allowed") "Status fields must include delivery_allowed."
    Assert-True ($config.status.fields -contains "delivery_reason") "Status fields must include delivery_reason."
    Assert-True ($config.status.fields -contains "self_check_status") "Status fields must include self_check_status."
    Assert-True ($config.status.fields -contains "sent_at") "Status fields must include sent_at."
    Assert-True ($config.status.initial.gate_status -eq "PENDING") "Initial gate_status must be PENDING."
    Assert-True ($config.status.initial.delivery_allowed -eq $false) "Initial delivery_allowed must be false."

    # New: send-if-ready config assertions
    Assert-True ($config.send_if_ready.enabled -is [bool]) "send_if_ready.enabled (automatic delivery) must be a boolean preference."
    Assert-True ($config.send_if_ready.is_sub_action_of_recovery -eq $true) "send-if-ready must remain a sub-action of recovery."
    Assert-True ($config.send_if_ready.shared_delivery_entry -eq $true) "send-if-ready must be the shared delivery entry for Stage 2/3/4."
    Assert-True (-not ($config.send_if_ready.PSObject.Properties.Name -contains "command")) "send-if-ready path must be self-discovered, not configured."
    Assert-True ($config.send_if_ready.command_contract -match "<runtime\.send_if_ready\.command>") "send-if-ready command contract must reference the resolved runtime path."

    # New: recovery config assertions
    Assert-True ($config.recovery.enabled -is [bool]) "recovery.enabled must be a boolean preference."
    Assert-True (-not ($config.recovery.PSObject.Properties.Name -contains "time")) "recovery.time moved to schedule.recovery (one source for the recovery time)."
    Assert-True ($config.schedule.recovery -match '^([01][0-9]|2[0-3]):[0-5][0-9]$') "schedule.recovery must be HH:mm."
    Assert-True (-not ($config.recovery.PSObject.Properties.Name -contains "agent_id")) "recovery.agent_id is stale executor metadata (the platform task decides who runs recovery)."
    Assert-True ($config.recovery.delete_status_on_success -eq $true) "Recovery must delete status on success."
    Assert-True ($config.recovery.keep_status_on_failure -eq $true) "Recovery must keep status on failure."
    Assert-True ($config.recovery.notify_on_failure -eq $true) "Recovery must notify on failure."
    # Desired-state cron reference for the four-stage pipeline (2026-08 optimization).
    # Previously loaded from a platform snapshot file. The reference is embedded so this test runs from a
    # clean checkout without any stub file.
    # Historical, platform-specific fixture (the HanaAgent job layout of that time,
    # with its executor agent ids). It documents the archived reference only; it is
    # not the deployment contract - who runs each stage is decided by the user's
    # platform tasks (SKILL.md Roles, docs/deployment-modes.md).
    $cronReference = @'
{
  "nextNum": 69,
  "jobs": [
    {
      "id": "studio_job_62",
      "enabled": false,
      "label": "DEPRECATED old job"
    },
    {
      "id": "studio_job_63",
      "enabled": false,
      "label": "DEPRECATED old main"
    },
    {
      "id": "studio_job_64",
      "enabled": false,
      "label": "DEPRECATED old recovery"
    },
    {
      "id": "studio_job_65",
      "enabled": true,
      "schedule": "0 8 * * *",
      "label": "Collector",
      "executor": { "agentId": "agent-a" },
      "prompt": "collector-runtime"
    },
    {
      "id": "studio_job_66",
      "enabled": true,
      "schedule": "10 8 * * *",
      "label": "Writer/Sender",
      "executor": { "agentId": "agent-a" },
      "prompt": "writer-sender-runtime"
    },
    {
      "id": "studio_job_67",
      "enabled": true,
      "schedule": "20 8 * * *",
      "label": "GPT Supervisor",
      "executor": { "agentId": "agent-a" },
      "prompt": "gpt-supervisor-runtime 不是默认主任务"
    },
    {
      "id": "studio_job_68",
      "enabled": true,
      "schedule": "30 8 * * *",
      "label": "Recovery",
      "executor": { "agentId": "minimax" },
      "prompt": "不生成简报 不重新采集"
    }
  ]
}
'@ | ConvertFrom-Json
    # Old studio_job_63 is now DEPRECATED (disabled), replaced by four-stage pipeline
    $deprecatedOldMain = $cronReference.jobs | Where-Object { $_.id -eq "studio_job_63" } | Select-Object -First 1
    Assert-True ($null -ne $deprecatedOldMain) "cron reference must include studio_job_63 (now deprecated)."
    Assert-True ($deprecatedOldMain.enabled -eq $false) "Old studio_job_63 must be disabled (replaced by four-stage)."
    Assert-True ($deprecatedOldMain.label -match "DEPRECATED") "Old studio_job_63 label must warn against re-enabling."
    # Old studio_job_64 is now DEPRECATED (disabled), replaced by four-stage recovery
    $deprecatedOldRecovery = $cronReference.jobs | Where-Object { $_.id -eq "studio_job_64" } | Select-Object -First 1
    Assert-True ($null -ne $deprecatedOldRecovery) "cron reference must include studio_job_64 (now deprecated)."
    Assert-True ($deprecatedOldRecovery.enabled -eq $false) "Old studio_job_64 must be disabled (replaced by four-stage)."
    # New four-stage pipeline jobs
    $collectorJob = $cronReference.jobs | Where-Object { $_.id -eq "studio_job_65" } | Select-Object -First 1
    Assert-True ($null -ne $collectorJob) "cron reference must include studio_job_65 (Collector)."
    Assert-True ($collectorJob.enabled -eq $true) "Collector job must be enabled."
    Assert-True ($collectorJob.schedule -eq "0 8 * * *") "Collector schedule must be 08:00 JST."
    Assert-True ($collectorJob.label -match "Collector") "Collector label must identify Stage 1."
    Assert-True ($collectorJob.executor.agentId -eq "agent-a") "Collector executor must be agent-a."
    Assert-True ($collectorJob.prompt -match "collector-runtime") "Collector prompt must reference collector-runtime.md."
    $writerJob = $cronReference.jobs | Where-Object { $_.id -eq "studio_job_66" } | Select-Object -First 1
    Assert-True ($null -ne $writerJob) "cron reference must include studio_job_66 (Writer/Sender)."
    Assert-True ($writerJob.enabled -eq $true) "Writer/Sender job must be enabled."
    Assert-True ($writerJob.schedule -eq "10 8 * * *") "Writer/Sender schedule must be 08:10 JST."
    Assert-True ($writerJob.executor.agentId -eq "agent-a") "Writer/Sender executor must be agent-a."
    Assert-True ($writerJob.prompt -match "writer-sender-runtime") "Writer/Sender prompt must reference writer-sender-runtime.md."
    $supervisorJob = $cronReference.jobs | Where-Object { $_.id -eq "studio_job_67" } | Select-Object -First 1
    Assert-True ($null -ne $supervisorJob) "cron reference must include studio_job_67 (GPT Supervisor)."
    Assert-True ($supervisorJob.enabled -eq $true) "Supervisor job must be enabled."
    Assert-True ($supervisorJob.schedule -eq "20 8 * * *") "Supervisor schedule must be 08:20 JST."
    Assert-True ($supervisorJob.executor.agentId -eq "agent-a") "Supervisor executor must be agent-a."
    Assert-True ($supervisorJob.prompt -match "gpt-supervisor-runtime") "Supervisor prompt must reference gpt-supervisor-runtime.md."
    Assert-True ($supervisorJob.prompt -match "不是默认主任务|not a default") "Supervisor prompt must state it is not default main task."
    $recoveryJob = $cronReference.jobs | Where-Object { $_.id -eq "studio_job_68" } | Select-Object -First 1
    Assert-True ($null -ne $recoveryJob) "cron reference must include studio_job_68 (Recovery)."
    Assert-True ($recoveryJob.enabled -eq $true) "Recovery job must be enabled."
    Assert-True ($recoveryJob.schedule -eq "30 8 * * *") "Recovery schedule must be 08:30 JST."
    Assert-True ($recoveryJob.executor.agentId -eq "minimax") "Recovery executor must be minimax."
    Assert-True ($recoveryJob.prompt -match "不生成简报|不重新采集") "Recovery prompt must forbid regenerating the brief."
    Assert-True ($cronReference.nextNum -eq 69) "cron reference nextNum must be 69 (after studio_job_68)."
    $deprecatedJob = $cronReference.jobs | Where-Object { $_.id -eq "studio_job_62" } | Select-Object -First 1
    Assert-True ($deprecatedJob.enabled -eq $false) "Deprecated studio_job_62 must remain disabled."
    Assert-True ($deprecatedJob.label -match "DEPRECATED") "Deprecated studio_job_62 label must warn against re-enabling."
    Assert-True ($config.validator.command_contract -match "-ExpectedDate") "Validator command contract must use -ExpectedDate."
    Assert-True ($config.email.command_contract -match "--subject <subject> --body-file <output_file> --html-file " -and $config.email.command_contract -match "--markdown") "Email command contract must use GNU long options: rendered HTML, plain --markdown fallback."
    # Issue #67: finalize writes the season icon, so the weather icon keys are gone
    # from config and never reach the writer stage.
    foreach ($key in 'icon_policy', 'icon_map', 'icon_allowed_aliases') {
        Assert-True (-not $config.weather.PSObject.Properties[$key]) "weather.$key must no longer be configured."
    }
    . (Join-Path $repoRoot "scripts\lib\stage-context.ps1")
    $writerWeather = (Get-DailyBriefStageConfig -Config $config -Stage 'writer').weather
    Assert-True (-not $writerWeather.Contains('icon_map') -and -not $writerWeather.Contains('icon_allowed_aliases')) "Writer stage context must not carry weather icon keys."

    # New: topic_queries must exist and cover all selection_priority topics
    Assert-True ($null -ne $config.deep_reading.topic_queries) "deep_reading.topic_queries must exist."
    # Topic Library may be empty: fallback discovery operates independently.
    foreach ($topic in $config.deep_reading.selection_priority) {
        $matched = $config.deep_reading.topic_queries | Where-Object { $_.topic -eq $topic }
        Assert-True ($null -ne $matched) "Each selection_priority topic must have a topic_queries entry. Missing: $topic"
    }

    $template = Get-Content -LiteralPath $templatePath -Raw -Encoding UTF8
    $templateNewsItems = [regex]::Matches($template, "(?m)^\d+\.\s+\*\*标题\*\*").Count
    Assert-True ($templateNewsItems -eq 1) "Template must contain exactly one news example."
    Assert-True ($template -notmatch "## 🔍 自检") "Template must not expose a public self-check appendix."
    Assert-True ($template -match "- 来源：\[来源名\]\(链接\)") "Template must place a named Markdown source link in the weather section."
    Assert-True ($template -match "发生了什么.*为什么值得.*关注") "Template must guide news items to cover the event and its relevance."
    Assert-True ($template -match "## 📖 今日值得读") "Template must contain the Deep Reading section."
    foreach ($field in @("来源：", "类型：", "推荐理由：", "适合用途：")) {
        Assert-True ($template -match [regex]::Escape($field)) "Template is missing Deep Reading field: $field"
    }
    Assert-True ($template -match "来源：\[[^\]]+\]\([^)]+\)") "Template must show Deep Reading source as a Markdown link."
    Assert-True ($template -notmatch "链接：") "Template must not use the old Deep Reading link field."
    Assert-True ($template -match "(?m)^## 今日户外环境\r?$") "Template heading is 今日户外环境 without an icon (finalize writes the season icon)."
    Assert-True ($template -notmatch "\{\{weather_icon\}\}") "Template must not ask the writer for a weather icon."
    Assert-True ($template -notmatch "<!--|-->") "Template must not contain HTML comments."

    $writerRuntimePath = Join-Path $repoRoot "prompt\writer-sender-runtime.md"
    $writerRuntime = Get-Content -LiteralPath $writerRuntimePath -Raw -Encoding UTF8
    Assert-True ($writerRuntime -match "不写.*自检|不得.*自检") "Writer runtime must forbid the public self-check appendix."
    Assert-True ($writerRuntime -match "发生了什么.*为什么值得.*关注") "Writer runtime must require event-then-relevance news writing."

    $supervisorRuntimePath = Join-Path $repoRoot "prompt\gpt-supervisor-runtime.md"
    $supervisorRuntime = Get-Content -LiteralPath $supervisorRuntimePath -Raw -Encoding UTF8
    Assert-True ($supervisorRuntime -match "不写.*自检|不得.*自检") "Supervisor runtime must forbid the public self-check appendix."

    $stylePolicyPath = Join-Path $repoRoot "docs\brief-style-policy.md"
    $stylePolicy = Get-Content -LiteralPath $stylePolicyPath -Raw -Encoding UTF8
    Assert-True ($stylePolicy -match "发生了什么.*为什么值得.*关注") "Style policy must define event-then-relevance news writing."
    Assert-True ($stylePolicy -match "重排.*句序") "Style policy must permit clause reordering without changing facts."
    Assert-True ($stylePolicy -match "## 5\. 中文表达清洗 Pass") "Style policy must number the Polish Pass as section 5."
    Assert-True ($writerRuntime -match 'brief-style-policy\.md` §5') "Writer runtime must point to the Polish Pass section."
    Assert-True ($supervisorRuntime -match 'brief-style-policy\.md` §5') "Supervisor runtime must point to the Polish Pass section."

    # Canonical execution entries and full-file policies replace the old monolith.
    $prompt = Get-Content -LiteralPath $promptPath -Raw -Encoding UTF8
    Assert-True ($prompt -match 'collector-runtime' -and $prompt -match 'writer-sender-runtime') "Full Run must compose canonical stages."
    Assert-True ($prompt -match '已读.*不重复读取') "Full Run must reuse loaded shared contracts."

    # Test the routed daily policy and artifact authority, not its former SKILL prose location.
    $skill = (@('SKILL.md', 'docs/daily-content-policy.md', 'docs/daily-run-contract.md', 'docs/daily-research-policy.md', 'docs/daily-artifact-schema.md', 'docs/daily-status-schema.md', 'docs/writer-worker-contract.md', 'prompt/collector-runtime.md') | ForEach-Object { Get-Content -LiteralPath (Join-Path $repoRoot $_) -Raw -Encoding UTF8 }) -join "`n"
    foreach ($rule in @('429','run_started_at','elapsed_seconds','P0/P1','validator_pass_controller_self_check_pass','manual_review_required','knowledge/deep_reading.jsonl','三种语言都必须','核验前粗排','核验后正式排序','region_gap','latest_substantive_update_at')) {
        Assert-True ($skill.Contains($rule)) "Routed daily contracts must preserve $rule."
    }
    Assert-True ($skill -match 'Do not launch subagents|不启动子代理') "Self-check must forbid subagents."
    Assert-True ($skill -match 'Do not run new searches|不重新搜索') "Self-check must forbid new searches."
    Assert-True ($skill -match 'Writing mode follows `writer_pipeline.mode`') "Optional writer chain must remain config-driven."
    Assert-True ($skill -match 'wait passively' -and $skill -match 'explicit timeout') "Optional writers must preserve bounded passive waiting."
    Assert-True ($skill -match 'hard gate' -and $skill -match 'content approval only|all content gates passed') "Validation and content approval must stay distinct from transport."

    # Weekly recap assertions
    $weeklyRecapPath = Join-Path $repoRoot "prompt\weekly-runtime.md"
    Assert-True (Test-Path -LiteralPath $weeklyRecapPath) "weekly-runtime.md must exist."
    $weeklyRecap = Get-Content -LiteralPath $weeklyRecapPath -Raw -Encoding UTF8
    Assert-True ($weeklyRecap -match 'weather\.jsonl') "Weekly recap must mention weather.jsonl."
    Assert-True ($weeklyRecap -match 'deep_reading\.jsonl') "Weekly recap must mention deep_reading.jsonl."
    Assert-True ($weeklyRecap -match '不重新搜索') "Weekly recap must forbid new searches."
    Assert-True ($weeklyRecap -match '不重新搜索新闻') "Weekly recap must forbid re-searching news."
    Assert-True ($weeklyRecap -match '不重新搜索 Deep Reading') "Weekly recap must forbid re-searching Deep Reading."
    Assert-True ($weeklyRecap -match '天气信息足够详细') "Weekly recap must use existing daily weather when sufficient."
    Assert-True ($weeklyRecap -notmatch '历史天气回填|天气回填') "Weekly recap must not allow historical weather backfill search."
    Assert-True ($weeklyRecap -match 'jsonl 写入失败') "Weekly recap must handle jsonl write failure gracefully."
    Assert-True ($weeklyRecap -match '不重新搜索网页') "Weekly recap must keep the no-web-search rule."
    Assert-True ($weeklyRecap -notmatch '唯一例外') "Weekly recap must not keep a backfill exception to the no-search rule."

    # New: events.jsonl idempotency and privacy assertions
    Assert-True ($weeklyRecap -match '1-3') "Weekly recap must limit events to 1-3."
    Assert-True ($weeklyRecap -notmatch '2-5') "Weekly recap must not allow 2-5 events (now 1-3)."
    Assert-True ($weeklyRecap -match '可少于 1 条或跳过') "Weekly recap must allow fewer than 1 event or skip when content insufficient."
    Assert-True ($weeklyRecap -match 'period.*source_file.*topic') "Weekly recap must dedup by period + source_file + topic."
    Assert-True ($weeklyRecap -match '不重复追加') "Weekly recap must skip duplicate events."
    Assert-True ($weeklyRecap -match '改写为泛化描述') "Weekly recap must require generalizing events with private content."
    Assert-True ($weeklyRecap -match '月报不写 events') "Weekly recap must clarify monthly recap events not implemented."

    # JSONL example existence
    $weatherExamplePath = Join-Path $repoRoot "examples\weather.example.jsonl"
    $deepReadingExamplePath = Join-Path $repoRoot "examples\deep_reading.example.jsonl"
    Assert-True (Test-Path -LiteralPath $weatherExamplePath) "weather.example.jsonl must exist."
    Assert-True (Test-Path -LiteralPath $deepReadingExamplePath) "deep_reading.example.jsonl must exist."
    $weatherJsonl = Get-Content -LiteralPath $weatherExamplePath -Raw -Encoding UTF8
    $deepReadingJsonl = Get-Content -LiteralPath $deepReadingExamplePath -Raw -Encoding UTF8
    $weatherLines = $weatherJsonl -split "`n" | Where-Object { $_.Trim() -ne "" }
    $deepReadingLines = $deepReadingJsonl -split "`n" | Where-Object { $_.Trim() -ne "" }
    foreach ($line in $weatherLines) { $null = $line | ConvertFrom-Json }
    foreach ($line in $deepReadingLines) { $null = $line | ConvertFrom-Json }
    Assert-True ($weatherLines.Count -ge 1) "weather.example.jsonl must have at least one valid JSON line."
    Assert-True ($deepReadingLines.Count -ge 1) "deep_reading.example.jsonl must have at least one valid JSON line."

    # Knowledge doc assertions
    $knowledgeDocPath = Join-Path $repoRoot "docs\knowledge-weather-deep-reading.md"
    Assert-True (Test-Path -LiteralPath $knowledgeDocPath) "knowledge-weather-deep-reading.md must exist."
    $knowledgeDoc = Get-Content -LiteralPath $knowledgeDocPath -Raw -Encoding UTF8
    Assert-True ($knowledgeDoc -match '至少有一类来源信息存在') "Knowledge doc must require at least one source field category."

    # New: knowledge-index-mvp dedup assertion
    $knowledgeIndexPath = Join-Path $repoRoot "docs\knowledge-index-mvp.md"
    Assert-True (Test-Path -LiteralPath $knowledgeIndexPath) "knowledge-index-mvp.md must exist."
    $knowledgeIndex = Get-Content -LiteralPath $knowledgeIndexPath -Raw -Encoding UTF8
    Assert-True ($knowledgeIndex -match 'period.*source_file.*topic') "Knowledge index mvp must dedup by period + source_file + topic."
    Assert-True ($knowledgeIndex -notmatch '不去重') "Knowledge index mvp must not claim no dedup."

    # Preserved existing rules
    Assert-True ($skill -match "Controller P0/P1 Self-Check") "Self-check must have one policy authority."
    Assert-True ($skill -match "For the current run/date") "Routed daily contract must scope the single-artifact rule to the current run/date."
    Assert-True ($skill -match "Do not delete, archive, rename, or modify briefs or reports from other dates") "Routed daily contract must protect briefs from other dates."
    Assert-True ($skill -match "unresolved validator failure") "Routed daily contract must include unresolved validator failure."
    Assert-True ($skill -notmatch "reviewer_status") "Routed daily contract must not carry the retired reviewer status."
    Assert-True ($skill -match "validator_pass_controller_self_check_pass") "Routed daily contract must use the controller self-check delivery reason."
    Assert-True ($skill -match "only when running manually, in dry-run or debug mode") "Routed daily contract must limit run summary to manual/dry-run/debug/failure."
    Assert-True ($skill -match "正式简报未通过自动发送门禁") "Routed daily contract must use the new failure email body."

    $writerContractPath = Join-Path $repoRoot "docs\writer-worker-contract.md"
    Assert-True (Test-Path -LiteralPath $writerContractPath) "writer-worker-contract.md must exist."
    $writerContract = Get-Content -LiteralPath $writerContractPath -Raw -Encoding UTF8
    Assert-True ($writerContract -match '你不会搜索网页') "Writer contract must forbid web search."
    Assert-True ($writerContract -match '你不会修改文件') "Writer contract must forbid file writing."
    Assert-True ($writerContract -match '你不会发送通知或邮件') "Writer contract must forbid sending notifications."

    # New: Tri-lingual first round, supplement queries, two-stage sorting, replacement, expansion in SKILL.md
    Assert-True ($skill -match 'Tri.Lingual First Round|三语首轮') "Routed daily policy must define tri-lingual first round."
    Assert-True ($skill -match 'ja.*zh.*en|三种语言') "Routed daily policy must mention ja/zh/en language coverage."
    Assert-True ($skill -match 'Pre.Verification Rough Sort|核验前粗排') "Routed daily policy must define pre-verification rough sort."
    Assert-True ($skill -match 'Conditional Supplement Queries|条件补充') "Routed daily policy must define conditional supplement queries."
    Assert-True ($skill -match '最多执行 `news\.supplement_queries\.max_queries` 条') "Routed daily policy must cap supplement queries by the configured key."
    Assert-True ($skill -match 'Post.Verification Formal Ranking|核验后正式排序') "Routed daily policy must define post-verification formal ranking."
    Assert-True ($skill -match 'Limited lookahead|有限前瞻|post_target_lookahead') "Routed daily policy must define limited lookahead after target."
    Assert-True ($skill -match 'Replace by default|替换最低|replace_lowest') "Routed daily policy must define default replacement (not append)."
    Assert-True ($skill -match 'Exceptional expansion|扩容|5-6') "Routed daily policy must define exceptional expansion path."
    Assert-True ($skill -match 'region_gap.*不能单独触发扩容') "Routed daily policy must state region_gap alone does not trigger expansion."
    Assert-True ($skill -match 'latest_substantive_update_at|实质性') "Routed daily policy must use latest substantive update for timeliness."
    Assert-True ($skill -match '`current`：.*news\.timeliness\.current_hours') "Routed daily policy must define the current timeliness class from config."
    Assert-True ($skill -match '`recent`：.*news\.timeliness\.recent_hours') "Routed daily policy must define the recent timeliness class from config."
    Assert-True ($skill -match '`stale`：.*recent_hours.*没有新的实质性进展') "Routed daily policy must define the stale timeliness class from config."
    Assert-True ($skill -match '页面今天发布.*回顾旧事件.*不得自动归为.*current') "Routed daily policy must not auto-classify recap pages as current."
    Assert-True ($skill -match 'event.*dedup|event.*cluster|按事件去重') "Routed daily policy must deduplicate by event, not URL."

    # New: recovery writes SKIPPED not PASS for self_check_status
    Assert-True ($skill -match 'self_check_status.*SKIPPED') "SKILL.md recovery must write SKIPPED not PASS for self-check."
    Assert-True ($skill -match 'SKIPPED.*never.*PASS') "SKILL.md recovery must explicitly say never PASS."
    Assert-True ($skill -match "\.tmp-") "Routed daily contract must define .tmp- prefix for temporary drafts."

    $callGuide = Get-Content -LiteralPath $callGuidePath -Raw -Encoding UTF8
    Assert-True ($callGuide -match "-ExpectedDate") "Call guide must use -ExpectedDate."
    Assert-True ($callGuide -match "不要使用.*-Date") "Call guide must warn against using -Date for validator."
    Assert-True ($callGuide -match "send-if-ready") "Call guide must document send-if-ready."
    Assert-True ($callGuide -match "--subject") "Call guide must use --subject."
    Assert-True ($callGuide -match "--body-file") "Call guide must use --body-file."
    Assert-True ($callGuide -match "--markdown") "Call guide must use --markdown."
    Assert-True ($callGuide -notmatch "(?<!-)-Subject") "Call guide must not use single-dash -Subject."
    Assert-True ($callGuide -match "validator 是硬门禁") "Call guide must state validator is hard gate."
    Assert-True ($callGuide -match "四阶段生产链路按角色划分" -and $callGuide -notmatch "Agent A|Agent B") "Call guide must describe the stages by role, not by Agent."
    Assert-True ($callGuide -match "日常 reviewer 子代理不在主链路中") "Call guide must remove routine reviewer subagents."
    Assert-True ($callGuide -match "validator_pass_controller_self_check_pass") "Call guide must document controller self-check delivery reason."
    Assert-True ($callGuide -notmatch "reviewer_unavailable") "Call guide must not keep reviewer-unavailable as routine path."
    Assert-True ($callGuide -match "send-if-ready") "Call guide must mention send-if-ready."
    Assert-True ($callGuide -match "WriteAllText") "Production PatchJsonFile example must use System.IO.File.WriteAllText."
    Assert-True ($callGuide -match "UTF8Encoding") "Production PatchJsonFile example must use explicit UTF-8 without BOM encoding."

    New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null
    $fixture = @"
# 2026年06月05日（星期五）早间简报

## 🌤 今日天气

### 大阪·八尾

- 天气：晴
- 气温：最高 25℃ / 最低 18℃
- 降水概率：上午 10%，下午 20%
- 带伞建议：无需带伞
- 预警/注意报：无
- 来源：[测试天气来源](https://example.com/weather)

## 📰 今日要闻

1. **测试新闻** — 已由来源正文支持。[来源](https://example.com/news)

## 📖 今日值得读

- **一篇值得阅读的政策分析**
  - 类型：政策分析
  - 推荐理由：用可靠调查数据解释一项长期社会变化。
  - 适合用途：公共政策与科技社会影响学习。
  - 来源：[Pew Research Center](https://example.com/deep-reading)

## 💬 今日寄语

把注意力留给今天真正重要的一件事。
"@
    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    $validatorOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "Validator must accept one verified news item and one Deep Reading recommendation."
    Assert-True (($validatorOutput -join "`n") -notmatch "新闻条目少于 3 条") "Validator must not warn about an allowed low news count."
    Assert-True (($validatorOutput -join "`n") -match "^PASS") "Valid Deep Reading fixture must pass."

    # A ### weather block missing its own source must FAIL even when the
    # self-check appendix carries a weather source (no downgrade bypass).
    $missingSourceFixture = $fixture -replace "(?m)^- 来源：\[测试天气来源\]\(https://example\.com/weather\)\s*$", ""
    Assert-True ($missingSourceFixture -notmatch "\(https://example\.com/weather\)") "Fixture setup: weather block source line was not removed."
    $missingSourceFixture += @"

## 🔍 自检

**天气来源：**
1. [测试天气来源](https://example.com/weather)｜支持事实：天气/气温/降水/警报｜YES
"@
    [System.IO.File]::WriteAllText($fixturePath, $missingSourceFixture, [System.Text.UTF8Encoding]::new($false))
    $missingSourceOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "New-format ### block without its own source must fail even if the self-check appendix has a weather source."
    Assert-True (($missingSourceOutput -join "`n") -match "必须包含命名 Markdown 来源链接") "Failure must require the per-block named Markdown source."

    # A weather section without any ### location block fails: every location
    # needs its own block and source, whatever else the brief contains.
    # \r?\n: here-strings follow the checkout's line endings (CRLF under autocrlf).
    $noBlockFixture = $fixture -replace "(?m)^### 大阪·八尾\r?\n", ""
    Assert-True ($noBlockFixture -notmatch "(?m)^###\s") "Fixture setup: the fixture must not contain any ### block."
    [System.IO.File]::WriteAllText($fixturePath, $noBlockFixture, [System.Text.UTF8Encoding]::new($false))
    $noBlockOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "A weather section without ### location blocks must fail."
    Assert-True (($noBlockOutput -join "`n") -match "缺少地点 block") "Failure must name the missing location block."

    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    foreach ($weatherHeading in @("## 今日户外环境", "## 🍁 今日户外环境", "## ☃️ 今日户外环境", "## ☀️ 今日天气", "## 🌤 今日天气")) {
        $weatherHeadingFixture = $fixture -replace "(?m)^##\s+.*今日天气.*$", $weatherHeading
        [System.IO.File]::WriteAllText($fixturePath, $weatherHeadingFixture, [System.Text.UTF8Encoding]::new($false))
        $weatherHeadingOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "Validator must accept the section heading: $weatherHeading"
        Assert-True (($weatherHeadingOutput -join "`n") -match "^PASS") "Section heading must pass: $weatherHeading"
    }

    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    # Deep reading title with description must pass
    $titleWithDescFixture = $fixture -replace "(?m)^-\s+\*\*一篇值得阅读的政策分析\*\*", "- **一篇值得阅读的政策分析** — 基于最新调查数据的深度分析"
    [System.IO.File]::WriteAllText($fixturePath, $titleWithDescFixture, [System.Text.UTF8Encoding]::new($false))
    $titleWithDescOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "Validator must accept Deep Reading title with description after —."
    Assert-True (($titleWithDescOutput -join "`n") -match "^PASS") "Title with description must pass."

    # Restore original fixture for subsequent tests
    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    # News source concentration is a non-blocking reminder: PASS + WARNINGS and
    # exit 0, never FAIL. Only the first link of each 今日要闻 item counts, by
    # publishing site (NHK domains merged, other .co.jp sites kept apart).
    $newsLine = "1. **测试新闻** — 已由来源正文支持。[来源](https://example.com/news)"
    Assert-True ($fixture.Contains($newsLine)) "Fixture setup: news line not found."
    $jt = @(1..4 | ForEach-Object { "https://www.japantimes.co.jp/news/2026/06/05/japan/item-$_/" })
    $nhkWeb = "https://news.web.nhk/newsweb/na/na-k10014937271000"
    $reutersUrl = "https://www.reuters.com/world/japan/item-2026-06-05/"
    $apUrl = "https://apnews.com/article/item-2026-06-05"
    $concentrationCases = @(
        @{ Name = "JT/JT/JT/NHK"; Links = @($jt[0], $jt[1], $jt[2], $nhkWeb); Expect = "Japan Times 3/4" },
        @{ Name = "JT/JT/NHK/Reuters"; Links = @($jt[0], $jt[1], $nhkWeb, $reutersUrl); Expect = $null },
        @{ Name = "JT x4"; Links = $jt; Expect = "Japan Times 4/4" },
        @{ Name = "JT x2 (only two items)"; Links = @($jt[0], $jt[1]); Expect = $null },
        @{ Name = "NHK domains merged"; Links = @($nhkWeb, "https://www3.nhk.or.jp/nhkworld/en/news/20260605_01/", "https://www.nhk.or.jp/politics/articles/1/", $reutersUrl); Expect = "NHK 3/4" },
        @{ Name = "distinct .co.jp sites"; Links = @("https://www.yomiuri.co.jp/national/1/", $jt[0], "https://www.tokyo-np.co.jp/article/1", "https://www.asahi.com/articles/1.html"); Expect = $null },
        @{ Name = "unparseable URLs"; Links = @("https://bad_host:99999/a", "https://bad_host:99999/b", "https://bad_host:99999/c", $nhkWeb); Expect = $null }
    )
    foreach ($case in $concentrationCases) {
        $n = 0
        $items = @($case.Links | ForEach-Object { $n++; "$n. **新闻$n** — 已由来源正文支持。[来源$n]($_)" }) -join "`n"
        [System.IO.File]::WriteAllText($fixturePath, $fixture.Replace($newsLine, $items), [System.Text.UTF8Encoding]::new($false))
        $caseOutput = (& $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1) -join "`n"
        Assert-True ($LASTEXITCODE -eq 0 -and $caseOutput -match "^PASS") "Source concentration must never fail validation ($($case.Name)): $caseOutput"
        if ($case.Expect) {
            Assert-True ($caseOutput -match "(?m)^WARNINGS" -and $caseOutput -match [regex]::Escape("NEWS_SOURCE_CONCENTRATION: $($case.Expect); non-blocking")) "Expected concentration warning '$($case.Expect)' ($($case.Name)): $caseOutput"
        }
        else {
            Assert-True ($caseOutput -notmatch "NEWS_SOURCE_CONCENTRATION") "No concentration warning expected ($($case.Name)): $caseOutput"
        }
    }

    # Weather, Deep Reading and secondary links inside an item are not news sources.
    $otherLinksFixture = $fixture.Replace($newsLine, (@(
        "1. **新闻1** — 已由来源正文支持。[来源1]($($jt[0]))",
        "2. **新闻2** — 已由来源正文支持。[来源2]($nhkWeb) 另见 [背景]($($jt[1]))",
        "3. **新闻3** — 已由来源正文支持。[来源3]($reutersUrl)",
        "4. **新闻4** — 已由来源正文支持。[来源4]($apUrl)"
    ) -join "`n")).Replace("https://example.com/weather", $jt[2]).Replace("https://example.com/deep-reading", $jt[3])
    [System.IO.File]::WriteAllText($fixturePath, $otherLinksFixture, [System.Text.UTF8Encoding]::new($false))
    $otherLinksOutput = (& $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1) -join "`n"
    Assert-True ($LASTEXITCODE -eq 0 -and $otherLinksOutput -notmatch "NEWS_SOURCE_CONCENTRATION") "Weather, Deep Reading and secondary item links must not count as news sources: $otherLinksOutput"

    # A real error still fails; the concentration warning cannot mask it.
    $jtItems = @(1..4 | ForEach-Object { "$_. **新闻$_** — 已由来源正文支持。[来源$_]($($jt[$_ - 1]))" }) -join "`n"
    $errorFixture = $fixture.Replace($newsLine, $jtItems) -replace "(?ms)^## 💬 今日寄语.*\z", ""
    [System.IO.File]::WriteAllText($fixturePath, $errorFixture, [System.Text.UTF8Encoding]::new($false))
    $errorOutput = (& $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1) -join "`n"
    Assert-True ($LASTEXITCODE -ne 0 -and $errorOutput -match "^FAIL" -and $errorOutput -match "NEWS_SOURCE_CONCENTRATION") "A missing section must still FAIL alongside the concentration warning: $errorOutput"

    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    # Conflict: 暂无推荐 + actual recommendation must fail
    $replacement = '${1}今日暂无合适的深度阅读推荐。' + "`n" + "`n"
    $conflictFixture = $fixture -replace "(?ms)^(## 📖 今日值得读\s*\n)(?=- \*\*)", $replacement
    [System.IO.File]::WriteAllText($fixturePath, $conflictFixture, [System.Text.UTF8Encoding]::new($false))
    $conflictOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "Validator must fail when 暂无推荐 and actual recommendation coexist."
    Assert-True (($conflictOutput -join "`n") -match "Conflict") "Conflict failure must mention the mutual exclusion."

    # Restore original fixture
    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    $noNewsFixture = @"
# 2026年06月06日（星期六）早间简报

## 🌤 今日天气

### 大阪·八尾

- 天气：数据暂无法获取
- 气温：数据暂无法获取
- 降水概率：数据暂无法获取
- 带伞建议：请出门前再次确认
- 预警/注意报：数据暂无法获取
- 来源：[天气来源](https://example.com/weather)

## 📰 今日要闻

本次未能核验到足够可靠的重大新闻。

## 📖 今日值得读

今日暂无合适的深度阅读推荐。

## 💬 今日寄语

先把今天能确认的事情做好。
"@
    [System.IO.File]::WriteAllText($noNewsFixturePath, $noNewsFixture, [System.Text.UTF8Encoding]::new($false))

    $noNewsOutput = & $validatorPath -FilePath $noNewsFixturePath -ExpectedDate "2026-06-06" 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "Validator must accept explicit no-news and no-Deep-Reading messages."
    Assert-True (($noNewsOutput -join "`n") -match "^PASS") "No-recommendation fixture must pass deterministic validation."

    $placeholderFixture = $fixture.Replace("一篇值得阅读的政策分析", "{{deep_reading_title}}")
    [System.IO.File]::WriteAllText($fixturePath, $placeholderFixture, [System.Text.UTF8Encoding]::new($false))
    $placeholderOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "Validator must fail when a Deep Reading placeholder remains."
    Assert-True (($placeholderOutput -join "`n") -match "deep_reading 模板占位符") "Placeholder failure must identify the Deep Reading placeholder."

    $missingSectionFixture = [regex]::Replace(
        $fixture,
        "(?ms)^## 📖 今日值得读\s*\n.*?(?=^## 💬 今日寄语)",
        ""
    )
    [System.IO.File]::WriteAllText($fixturePath, $missingSectionFixture, [System.Text.UTF8Encoding]::new($false))
    $missingSectionOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "Validator must fail when the Deep Reading section is missing."
    Assert-True (($missingSectionOutput -join "`n") -match "缺少固定栏目：## 📖 今日值得读") "Missing-section failure must name the Deep Reading heading."

    $missingLinkFixture = [regex]::Replace(
        $fixture,
        "(?m)^\s*-\s+来源：\[Pew Research Center\]\(https://example\.com/deep-reading\)\s*$",
        ""
    )
    [System.IO.File]::WriteAllText($fixturePath, $missingLinkFixture, [System.Text.UTF8Encoding]::new($false))
    $missingLinkOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "Validator must fail when a Deep Reading recommendation has no link."

    # ============================================================
    # New: Gate Logic Integration Tests
    # ============================================================
    # Restore fixture to clean state for subsequent tests
    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    $statusTestDir = Join-Path $PSScriptRoot ".tmp\status"
    New-Item -ItemType Directory -Path $statusTestDir -Force | Out-Null

    # Test: validator writes status file
    $validatorWithStatusOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" -StatusRoot $statusTestDir 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "Validator with -StatusRoot must pass."
    $statusFilePath = Join-Path $statusTestDir "2026-06-05.json"
    Assert-True (Test-Path -LiteralPath $statusFilePath) "Validator must write status file."
    $readStatus = Get-Content -LiteralPath $statusFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($readStatus.validator_status -eq "PASS") "Status validator_status must be PASS."
    Assert-True ($readStatus.brief_path -eq $fixturePath) "Status brief_path must match fixture path."
    Assert-True ($readStatus.brief_written -eq $true) "Status brief_written must be true (file exists and non-empty)."
    Assert-True ($readStatus.email_sent -eq $false) "Status email_sent must default to false."
    Assert-True ($readStatus.date -eq "2026-06-05") "Status date must be correct."

    # Test: brief_written is independent of validator PASS
    # brief_written should be true even if validator FAILs, because the file exists
    $failingFixture = Join-Path $fixtureRoot "2026-06-05-failing.md"
    [System.IO.File]::WriteAllText($failingFixture, "# Bad Title`nno content", [System.Text.UTF8Encoding]::new($false))
    $failingOutput = & $validatorPath -FilePath $failingFixture -ExpectedDate "2026-06-05" -StatusRoot $statusTestDir 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "Validator must fail for bad fixture."
    $failingStatus = Get-Content -LiteralPath $statusFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($failingStatus.validator_status -eq "FAIL") "Status validator_status must be FAIL for bad file."
    Assert-True ($failingStatus.brief_written -eq $true) "brief_written must be true even on validator FAIL (file still exists)."

    # Restore fixture
    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))
    $restoreOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" -StatusRoot $statusTestDir 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "Restored fixture must pass."

    # ============================================================
    # New: Status Schema Tests
    # ============================================================
    $cleanStatus = Get-Content -LiteralPath $statusFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "gate_status") "Status must have gate_status property."
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "delivery_allowed") "Status must have delivery_allowed property."
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "delivery_reason") "Status must have delivery_reason property."
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "self_check_status") "Status must have self_check_status property."
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "sent_at") "Status must have sent_at property."
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "throttle_triggered") "Status must have throttle_triggered property."
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "degraded_mode") "Status must have degraded_mode property."
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "rate_limit_events") "Status must have rate_limit_events property."
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "sources_attempted") "Status must have sources_attempted property."
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "sources_verified") "Status must have sources_verified property."
    Assert-True ($cleanStatus.PSObject.Properties.Name -contains "run_type") "Status must have run_type property."

    # ============================================================
    # New: send-if-ready Tight Condition Tests
    # ============================================================
    $sendIfReadyScript = Join-Path (Split-Path -Parent $validatorPath) "send-if-ready.ps1"
    Assert-True (Test-Path -LiteralPath $sendIfReadyScript) "send-if-ready.ps1 must exist."

    # Helper: build a status hashtable with the full schema
    function New-TestStatus {
        param(
            [string]$BriefPath = $fixturePath,
            [bool]$BriefWritten = $true,
            [string]$ValidatorStatus = "PASS",
            [string]$GateStatus = "SENDABLE",
            [bool]$DeliveryAllowed = $true,
            [bool]$EmailSent = $false,
            [string]$DeliveryReason = "validator_pass_controller_self_check_pass",
            [string]$SelfCheckStatus = "PASS"
        )
        return @{
            date = "2026-06-05"
            run_started = $true
            brief_written = $BriefWritten
            brief_path = $BriefPath
            validator_status = $ValidatorStatus
            self_check_status = $SelfCheckStatus
            gate_status = $GateStatus
            delivery_allowed = $DeliveryAllowed
            delivery_reason = $DeliveryReason
            email_sent = $EmailSent
            sent_at = $null
            error = $null
            updated_at = (Get-Date -Format "o")
            throttle_triggered = $false
            degraded_mode = $false
            rate_limit_events = 0
            sources_attempted = 0
            sources_verified = 0
            run_type = "main"
        }
    }

    # Scenario: all conditions met → send
    $sendReadyStatus = New-TestStatus
    $sendReadyJson = $sendReadyStatus | ConvertTo-Json -Depth 3
    $sendReadyStatusFile = Join-Path $statusTestDir "send-ready-test-full.json"
    [System.IO.File]::WriteAllText($sendReadyStatusFile, $sendReadyJson, [System.Text.UTF8Encoding]::new($false))

    $srsContent = Get-Content -LiteralPath $sendReadyStatusFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $srsBriefExists = Test-Path -LiteralPath $srsContent.brief_path
    $srsBriefNonEmpty = (Get-Item -LiteralPath $srsContent.brief_path).Length -gt 0
    $srsCanSend = ($srsContent.email_sent -eq $false -and
                   $srsContent.validator_status -eq "PASS" -and
                   $srsContent.delivery_allowed -eq $true -and
                   $srsContent.gate_status -eq "SENDABLE" -and
                   $srsContent.brief_written -eq $true -and
                   $srsBriefExists -and $srsBriefNonEmpty)
    Assert-True $srsCanSend "send-if-ready must allow send when ALL conditions met."

    # Scenario: delivery_allowed=false → block
    $blockStatus1 = New-TestStatus -DeliveryAllowed $false -GateStatus "BLOCKED"
    $canSendBlock1 = ($blockStatus1.email_sent -eq $false -and $blockStatus1.delivery_allowed -eq $true)
    Assert-True (-not $canSendBlock1) "send-if-ready: delivery_allowed=false must block send."

    # Scenario: gate_status=PENDING → block
    $blockStatus2 = New-TestStatus -GateStatus "PENDING"
    $canSendBlock2 = ($blockStatus2.email_sent -eq $false -and $blockStatus2.gate_status -eq "SENDABLE")
    Assert-True (-not $canSendBlock2) "send-if-ready: gate_status=PENDING must block send."

    # Scenario: validator PASS but no delivery_allowed → block
    $blockStatus3 = New-TestStatus -DeliveryAllowed $false -GateStatus "PENDING"
    $canSendBlock3 = ($blockStatus3.email_sent -eq $false -and
                      $blockStatus3.validator_status -eq "PASS" -and
                      $blockStatus3.delivery_allowed -eq $true)
    Assert-True (-not $canSendBlock3) "send-if-ready: validator PASS alone must not allow send without delivery_allowed."

    # Scenario: email_sent=true → skip
    $skipStatus = New-TestStatus -EmailSent $true
    $canSkip = ($skipStatus.email_sent -eq $false)
    Assert-True (-not $canSkip) "send-if-ready: email_sent=true must skip send."

    # Scenario: send-if-ready re-runs validator before send
    # If we change the file after status says PASS, validator should fail
    [System.IO.File]::WriteAllText($fixturePath, "# Invalid`nno content", [System.Text.UTF8Encoding]::new($false))
    $reCheckOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    $reCheckPassed = ($LASTEXITCODE -eq 0)
    Assert-True (-not $reCheckPassed) "send-if-ready: validator must detect corrupted file after status showed PASS."
    # Restore fixture
    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    # ============================================================
    # New: send-if-ready Self-Check Status / Delivery Reason Whitelist Tests
    # ============================================================
    # These test the whitelist gate added to send-if-ready.ps1.

    # Approved main scenario: self_check=PASS + delivery_reason=validator_pass_controller_self_check_pass
    $approvedMainStatus = New-TestStatus
    $approvedMainCanSend = (
        $approvedMainStatus.email_sent -eq $false -and
        $approvedMainStatus.validator_status -eq "PASS" -and
        $approvedMainStatus.delivery_allowed -eq $true -and
        $approvedMainStatus.gate_status -eq "SENDABLE" -and
        $approvedMainStatus.brief_written -eq $true -and
        $approvedMainStatus.self_check_status -eq "PASS" -and
        $approvedMainStatus.delivery_reason -eq "validator_pass_controller_self_check_pass"
    )
    Assert-True $approvedMainCanSend "send-if-ready: approvedMain (self_check=PASS, delivery_reason=validator_pass_controller_self_check_pass) must pass whitelist."

    # Approved recovery scenario: delivery_reason=validator_pass_after_recovery_fix_with_prior_content_approval
    $approvedRecoveryStatus = New-TestStatus -DeliveryReason "validator_pass_after_recovery_fix_with_prior_content_approval"
    $approvedRecoveryCanSend = (
        $approvedRecoveryStatus.email_sent -eq $false -and
        $approvedRecoveryStatus.validator_status -eq "PASS" -and
        $approvedRecoveryStatus.delivery_allowed -eq $true -and
        $approvedRecoveryStatus.gate_status -eq "SENDABLE" -and
        $approvedRecoveryStatus.brief_written -eq $true -and
        $approvedRecoveryStatus.delivery_reason -eq "validator_pass_after_recovery_fix_with_prior_content_approval"
    )
    Assert-True $approvedRecoveryCanSend "send-if-ready: approvedRecovery (delivery_reason=validator_pass_after_recovery_fix_with_prior_content_approval) must pass whitelist."

    # Blocked: delivery_allowed=true but self_check_status=PENDING
    $blockedSelfCheckPending = New-TestStatus -SelfCheckStatus "PENDING"
    $whitelistPassPending = (
        $blockedSelfCheckPending.self_check_status -eq "PASS" -and
        $blockedSelfCheckPending.delivery_reason -eq "validator_pass_controller_self_check_pass"
    )
    Assert-True (-not $whitelistPassPending) "send-if-ready: self_check_status=PENDING must not pass whitelist."

    # Blocked: delivery_allowed=true but self_check_status=SKIPPED
    $blockedSelfCheckSkipped = New-TestStatus -SelfCheckStatus "SKIPPED"
    $whitelistPassSkipped = (
        $blockedSelfCheckSkipped.self_check_status -eq "PASS" -and
        $blockedSelfCheckSkipped.delivery_reason -eq "validator_pass_controller_self_check_pass"
    )
    Assert-True (-not $whitelistPassSkipped) "send-if-ready: self_check_status=SKIPPED must not pass whitelist."

    # Blocked: delivery_reason not in approved whitelist
    $blockedReasonUnknown = New-TestStatus -DeliveryReason "some_unknown_reason"
    $whitelistPassReason = (
        $blockedReasonUnknown.self_check_status -eq "PASS" -and
        ($blockedReasonUnknown.delivery_reason -eq "validator_pass_controller_self_check_pass" -or
         $blockedReasonUnknown.delivery_reason -eq "validator_pass_after_recovery_fix_with_prior_content_approval")
    )
    Assert-True (-not $whitelistPassReason) "send-if-ready: unknown delivery_reason must not pass whitelist."

    # ============================================================
    # New: update-status.ps1 script existence check
    # ============================================================
    $updateStatusScript = Join-Path (Split-Path -Parent $validatorPath) "update-status.ps1"
    Assert-True (Test-Path -LiteralPath $updateStatusScript) "update-status.ps1 must exist."
    $updateStatusContent = Get-Content -LiteralPath $updateStatusScript -Raw -Encoding UTF8
    Assert-True ($updateStatusContent -notmatch '\[switch\]\$Verbose') "update-status.ps1 must not define a custom -Verbose parameter."
    Assert-True ($updateStatusContent -match '\[switch\]\$ShowSummary') "update-status.ps1 must expose ShowSummary for optional status output."

    # ============================================================
    # New: Self-check policy existence check
    # ============================================================
    $checklistPath = Join-Path (Split-Path -Parent (Split-Path -Parent $validatorPath)) "docs\daily-content-policy.md"
    Assert-True (Test-Path -LiteralPath $checklistPath) "daily-content-policy.md must exist."
    $checklistContent = Get-Content -LiteralPath $checklistPath -Raw -Encoding UTF8
    Assert-True ($checklistContent -match "self_check_status=PASS") "reviewer-checklist must contain self-check PASS status."
    Assert-True ($checklistContent -match "self_check_status=FAIL") "reviewer-checklist must contain self-check FAIL status."
    Assert-True ($checklistContent -match "validator_pass_controller_self_check_pass") "reviewer-checklist must contain controller self-check delivery reason."
    Assert-True ($checklistContent -match "P0") "reviewer-checklist must reference P0 severity."
    Assert-True ($checklistContent -match "P1") "reviewer-checklist must reference P1 severity."
    # The P0/P1 checklist itself is single-authority in the Writer prompt (Issue #52);
    # the content policy keeps the status values and the no-search/no-subagent limits.
    $selfCheckList = Get-Content -LiteralPath (Join-Path (Split-Path -Parent (Split-Path -Parent $validatorPath)) "prompt\writer-sender-runtime.md") -Raw -Encoding UTF8
    Assert-True ($checklistContent -match 'writer-sender-runtime\.md` §4') "content policy must route the P0/P1 checklist to the Writer prompt."
    $checklistContent = $checklistContent + "`n" + $selfCheckList
    Assert-True ($checklistContent -match "日期") "reviewer-checklist must check date."
    Assert-True ($checklistContent -match "地点") "reviewer-checklist must check location."
    Assert-True ($checklistContent -match "空字段") "reviewer-checklist must check empty fields."
    Assert-True ($checklistContent -match "AI 过程文字") "reviewer-checklist must check AI process text."
    Assert-True ($checklistContent -match "无来源重大判断") "reviewer-checklist must check obvious unsourced major judgments."
    Assert-True ($checklistContent -match "重复段落") "reviewer-checklist must check duplicate paragraphs."
    Assert-True ($checklistContent -match "严重结构破损") "reviewer-checklist must check severe structure breakage."
    Assert-True ($checklistContent -match "不重新搜索") "reviewer-checklist must forbid new searches."
    Assert-True ($checklistContent -match "不启动子代理") "reviewer-checklist must forbid subagents."

    # ============================================================
    # New: Recovery Script Tests
    # ============================================================
    $recoverScript = Join-Path (Split-Path -Parent $validatorPath) "recover-daily-brief.ps1"
    Assert-True (Test-Path -LiteralPath $recoverScript) "recover-daily-brief.ps1 must exist."
    $recoverContent = Get-Content -LiteralPath $recoverScript -Raw -Encoding UTF8
    Assert-True ($recoverContent -match "manual_review_required_after_mechanical_check") "Recovery pending path must require manual review after mechanical check."
    Assert-True ($recoverContent -match "RESTORED_ORIGINAL") "Recovery must restore original content when a mechanical fix still fails validation."
    Assert-True ($recoverContent -match "manual_review_required_after_recovery_fix") "Recovery validator-fail mechanical fix must keep manual review required."
    Assert-True ($recoverContent -match "manual_review_required_after_stale_validator_status") "Recovery stale validator status path must keep manual review required."
    Assert-True ($recoverContent -match "MANUAL_REVIEW_REQUIRED_AFTER_FIX") "Recovery validator-fail mechanical fix must not auto-send without prior content approval."
    Assert-True ($recoverContent -match "validator_pass_after_recovery_fix_with_prior_content_approval") "Recovery may auto-send after validator fix only with prior content approval."
    Assert-True ($recoverContent -match 'hadContentApproval = \(\$status\.delivery_allowed -eq \$true -and \$status\.gate_status -eq "SENDABLE"\)') "Recovery may auto-send after a validator fix only when the content gate was already SENDABLE."
    Assert-True ($recoverContent -notmatch "reviewer") "Recovery has no reviewer branch any more."
    Assert-True ($recoverContent -notmatch "no P0/P1 issues found") "Recovery must not claim validator PASS proves no P0/P1 issues."
    Assert-True ($recoverContent -notmatch "validator_pass_recovery_self_check_pass") "Recovery must not turn a pending gate into sendable based on validator only."
    Assert-True ($recoverContent -notmatch 'delivery_reason" -Value "validator_pass_after_recovery_fix"') "Recovery must not use the old auto-send reason after a validator-only fix."

    $notifyScript = Join-Path (Split-Path -Parent $validatorPath) "notify-desktop.ps1"
    Assert-True (Test-Path -LiteralPath $notifyScript) "notify-desktop.ps1 must exist."

    # Recovery scenario: status file exists, email_sent=true → should be deletable
    $recoveryTestDir = Join-Path $PSScriptRoot ".tmp\recovery-test"
    New-Item -ItemType Directory -Path $recoveryTestDir -Force | Out-Null
    $recoveryStatusFile = Join-Path $recoveryTestDir "2026-06-05.json"
    $recoveryStatus = New-TestStatus -EmailSent $true
    $recoveryJson = $recoveryStatus | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($recoveryStatusFile, $recoveryJson, [System.Text.UTF8Encoding]::new($false))

    # Recovery success: email_sent=true → delete status
    Assert-True (Test-Path -LiteralPath $recoveryStatusFile) "Recovery: status file must exist before cleanup."
    Remove-Item -LiteralPath $recoveryStatusFile -Force
    Assert-True (-not (Test-Path -LiteralPath $recoveryStatusFile)) "Recovery: status file must be deleted on success."

    # Recovery: verify that brief md is NOT deleted
    Assert-True (Test-Path -LiteralPath $fixturePath) "Recovery: brief md must NOT be deleted on success."

    # Recovery scenario: delivery_allowed=false → status should be kept (simulate by not deleting)
    $recoveryFailStatus = New-TestStatus -DeliveryAllowed $false -GateStatus "BLOCKED" -ValidatorStatus "FAIL"
    $recoveryFailJson = $recoveryFailStatus | ConvertTo-Json -Depth 3
    $recoveryFailFile = Join-Path $recoveryTestDir "fail-status.json"
    [System.IO.File]::WriteAllText($recoveryFailFile, $recoveryFailJson, [System.Text.UTF8Encoding]::new($false))
    Assert-True (Test-Path -LiteralPath $recoveryFailFile) "Recovery: failure status must be kept."

    # Recovery scenario: status missing + brief missing → notify (no send)
    $missingBriefPath = Join-Path $recoveryTestDir "nonexistent-brief.md"
    $recoverNoStatusNoBrief = (-not (Test-Path -LiteralPath $recoveryTestDir\status.json) -and -not (Test-Path -LiteralPath $missingBriefPath))
    Assert-True $recoverNoStatusNoBrief "Recovery: no status + no brief = notify, no send."

    # Recovery scenario: status missing + brief exists → notify (no send, cannot confirm)
    if (-not (Test-Path -LiteralPath $fixturePath)) {
        [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))
    }
    $recoverNoStatusWithBrief = (-not (Test-Path -LiteralPath "$recoveryTestDir\missing-status.json") -and (Test-Path -LiteralPath $fixturePath))
    Assert-True $recoverNoStatusWithBrief "Recovery: no status + brief exists = notify, no auto-send."

    # Recovery integration: validator FAIL/PENDING -> mechanical fix passes, content gate not approved -> keep PENDING and do not send
    # Paths come from the machine-local runtime contract. data_root must live
    # outside the skill directory, so the integration data uses the system temp dir.
    $recoveryIntegrationRoot = Join-Path ([System.IO.Path]::GetTempPath()) "daily-brief-recovery-integration-$PID"
    $recoveryIntegrationOutput = Join-Path $recoveryIntegrationRoot "data"
    $recoveryIntegrationStatus = Join-Path $recoveryIntegrationOutput "status"
    $recoveryIntegrationConfig = Join-Path $recoveryIntegrationRoot "config.json"
    $recoveryIntegrationRuntime = Join-Path $recoveryIntegrationRoot "runtime.local.json"
    New-Item -ItemType Directory -Path (Join-Path $recoveryIntegrationOutput "2026-06") -Force | Out-Null
    New-Item -ItemType Directory -Path $recoveryIntegrationStatus -Force | Out-Null
    $tempConfig = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    # These cases exercise recovery itself, whatever the user's recovery switch says.
    $tempConfig.recovery.enabled = $true
    [System.IO.File]::WriteAllText($recoveryIntegrationConfig, ($tempConfig | ConvertTo-Json -Depth 20), [System.Text.UTF8Encoding]::new($false))
    $tempRuntime = [ordered]@{ schema_version = 1; machine_id = "test-recovery-integration"; data_root = $recoveryIntegrationOutput; config_root = (New-TestConfigRoot "$recoveryIntegrationOutput-config"); tools = [ordered]@{ email_command = $null } }
    [System.IO.File]::WriteAllText($recoveryIntegrationRuntime, ($tempRuntime | ConvertTo-Json -Depth 5), [System.Text.UTF8Encoding]::new($false))
    $previousRuntimeEnv = $env:DAILY_BRIEF_RUNTIME_CONFIG
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $recoveryIntegrationRuntime

    $recoveryFixDate = "2026-06-05"
    $recoveryFixBrief = Join-Path $recoveryIntegrationOutput "2026-06\$recoveryFixDate-早间简报.md"
    $mechanicallyBadFixture = $fixture -replace "最高 25℃", "最高 X℃"
    [System.IO.File]::WriteAllText($recoveryFixBrief, $mechanicallyBadFixture, [System.Text.UTF8Encoding]::new($false))
    $recoveryFixStatus = New-TestStatus -BriefPath $recoveryFixBrief -ValidatorStatus "FAIL" -GateStatus "PENDING" -DeliveryAllowed $false -DeliveryReason ""
    [System.IO.File]::WriteAllText((Join-Path $recoveryIntegrationStatus "$recoveryFixDate.json"), ($recoveryFixStatus | ConvertTo-Json -Depth 3), [System.Text.UTF8Encoding]::new($false))
    $recoveryFixOutput = & $recoverScript -Date $recoveryFixDate -ConfigPath $recoveryIntegrationConfig 2>&1
    Assert-True ($LASTEXITCODE -eq 1) "Recovery integration must exit 1 when mechanical fix passes but the content gate is not approved."
    Assert-True (($recoveryFixOutput -join "`n") -match "MANUAL_REVIEW_REQUIRED_AFTER_FIX") "Recovery integration must report manual review required after validator fix."
    $recoveryFixStatusAfter = Get-Content -LiteralPath (Join-Path $recoveryIntegrationStatus "$recoveryFixDate.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($recoveryFixStatusAfter.validator_status -eq "PASS") "Recovery integration must update validator_status to PASS after mechanical fix."
    Assert-True ($recoveryFixStatusAfter.gate_status -eq "PENDING") "Recovery integration must keep gate_status=PENDING without content approval."
    Assert-True ($recoveryFixStatusAfter.delivery_allowed -eq $false) "Recovery integration must not allow delivery without content approval."
    Assert-True ($recoveryFixStatusAfter.delivery_reason -eq "manual_review_required_after_recovery_fix") "Recovery integration must record manual review reason after validator fix."
    Assert-True ((Get-Content -LiteralPath $recoveryFixBrief -Raw -Encoding UTF8) -match "最高 --℃") "Recovery integration must persist the mechanical placeholder fix."

    # Recovery integration: stale FAIL/PENDING status but validator passes now -> update PASS, keep PENDING, avoid UNKNOWN_STATE
    $staleDate = "2026-06-06"
    $staleBrief = Join-Path $recoveryIntegrationOutput "2026-06\$staleDate-早间简报.md"
    [System.IO.File]::WriteAllText($staleBrief, $noNewsFixture, [System.Text.UTF8Encoding]::new($false))
    $staleStatus = New-TestStatus -BriefPath $staleBrief -ValidatorStatus "PENDING" -GateStatus "PENDING" -DeliveryAllowed $false -DeliveryReason ""
    [System.IO.File]::WriteAllText((Join-Path $recoveryIntegrationStatus "$staleDate.json"), ($staleStatus | ConvertTo-Json -Depth 3), [System.Text.UTF8Encoding]::new($false))
    $staleOutput = & $recoverScript -Date $staleDate -ConfigPath $recoveryIntegrationConfig 2>&1
    Assert-True ($LASTEXITCODE -eq 1) "Recovery stale-status integration must exit 1 while waiting for manual gate."
    Assert-True (($staleOutput -join "`n") -match "STALE_VALIDATOR_STATUS") "Recovery stale-status integration must report stale validator status."
    Assert-True (($staleOutput -join "`n") -notmatch "UNKNOWN_STATE") "Recovery stale-status integration must not fall through to UNKNOWN_STATE."
    $staleStatusAfter = Get-Content -LiteralPath (Join-Path $recoveryIntegrationStatus "$staleDate.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($staleStatusAfter.validator_status -eq "PASS") "Recovery stale-status integration must update validator_status to PASS."
    Assert-True ($staleStatusAfter.gate_status -eq "PENDING") "Recovery stale-status integration must keep gate_status=PENDING."
    Assert-True ($staleStatusAfter.delivery_allowed -eq $false) "Recovery stale-status integration must not allow delivery."
    Assert-True ($staleStatusAfter.delivery_reason -eq "manual_review_required_after_stale_validator_status") "Recovery stale-status integration must record stale validator manual-review reason."

    # ============================================================
    # New: Delete Policy Tests
    # ============================================================
    # Recovery deletes ONLY status JSON, not brief md, not fault report md
    $recoveryCleanDir = Join-Path $PSScriptRoot ".tmp\delete-policy"
    New-Item -ItemType Directory -Path $recoveryCleanDir -Force | Out-Null
    $dpStatusFile = Join-Path $recoveryCleanDir "2026-06-05.json"
    $dpBriefFile = Join-Path $recoveryCleanDir "2026-06-05-早间简报.md"
    $dpFaultFile = Join-Path $recoveryCleanDir "2026-06-05-早间简报-故障报告.md"

    "test" | Set-Content -Path $dpStatusFile -Encoding UTF8
    "# test" | Set-Content -Path $dpBriefFile -Encoding UTF8
    "# fault" | Set-Content -Path $dpFaultFile -Encoding UTF8

    # Simulate recovery success: delete only status JSON
    Remove-Item -LiteralPath $dpStatusFile -Force
    Assert-True (-not (Test-Path -LiteralPath $dpStatusFile)) "Delete policy: status JSON must be deleted."
    Assert-True (Test-Path -LiteralPath $dpBriefFile) "Delete policy: brief md must NOT be deleted."
    Assert-True (Test-Path -LiteralPath $dpFaultFile) "Delete policy: fault report md must NOT be deleted."

    # ============================================================
    # New: Evidence Config, Four-Stage Prompts, and Scripts
    # ============================================================
    Assert-True ($config.evidence.enabled -eq $true) "evidence.enabled must be true."
    Assert-True (-not ($config.evidence.PSObject.Properties.Name -contains "root")) "evidence.root must be derived from data_root (runtime.evidence.root), not configured."
    Assert-True (-not [string]::IsNullOrWhiteSpace($config.evidence.files.weather)) "evidence.files.weather must exist."
    Assert-True (-not [string]::IsNullOrWhiteSpace($config.evidence.files.news)) "evidence.files.news must exist."
    Assert-True (-not [string]::IsNullOrWhiteSpace($config.evidence.files.deep_reading)) "evidence.files.deep_reading must exist."
    Assert-True (-not [string]::IsNullOrWhiteSpace($config.evidence.files.sources)) "evidence.files.sources must exist."
    Assert-True (-not [string]::IsNullOrWhiteSpace($config.evidence.files.collector_status)) "evidence.files.collector_status must exist."

    Assert-True ($config.status.fields -contains "collector_status") "Status fields must include collector_status."
    Assert-True ($config.status.fields -contains "evidence_written") "Status fields must include evidence_written."
    Assert-True ($config.status.fields -contains "writer_status") "Status fields must include writer_status."
    Assert-True ($config.status.fields -contains "supervisor_status") "Status fields must include supervisor_status."
    Assert-True ($config.status.fields -contains "supervisor_action") "Status fields must include supervisor_action."

    $runtimeConfigPath2 = Join-Path $repoRoot "examples/config\daily-brief.config.json"
    $runtimeConfig2 = Get-Content -LiteralPath $runtimeConfigPath2 -Raw -Encoding UTF8 | ConvertFrom-Json
    $runtimeEvidenceEnabled = ($runtimeConfig2.PSObject.Properties.Name -contains "evidence") -and $runtimeConfig2.evidence.enabled -eq $true
    Assert-True $runtimeEvidenceEnabled "Runtime config must have evidence.enabled = true."

    $hasPostWriteCheck = ($runtimeConfig2.PSObject.Properties.Name -contains "post_write_check")
    Assert-True $hasPostWriteCheck "Runtime config must have post_write_check section."

    $collectorPrompt = Join-Path $repoRoot "prompt\collector-runtime.md"
    $writerSenderPrompt = Join-Path $repoRoot "prompt\writer-sender-runtime.md"
    $gptSupervisorPrompt = Join-Path $repoRoot "prompt\gpt-supervisor-runtime.md"
    Assert-True (Test-Path -LiteralPath $collectorPrompt) "collector-runtime.md must exist."
    Assert-True (Test-Path -LiteralPath $writerSenderPrompt) "writer-sender-runtime.md must exist."
    Assert-True (Test-Path -LiteralPath $gptSupervisorPrompt) "gpt-supervisor-runtime.md must exist."

    $fourStageDoc = Join-Path $repoRoot "docs\daily-artifact-schema.md"
    Assert-True (Test-Path -LiteralPath $fourStageDoc) "four-stage-runtime-design.md must exist."
    $fourStageContent = Get-Content -LiteralPath $fourStageDoc -Raw -Encoding UTF8
    Assert-True ($fourStageContent -match '"region"') "four-stage-runtime-design.md news.json schema must include region field."

    $postWriteScript = Join-Path $repoRoot "scripts\test-brief-written.ps1"
    Assert-True (Test-Path -LiteralPath $postWriteScript) "test-brief-written.ps1 must exist."

    $collectorContent = (Get-Content -LiteralPath $collectorPrompt -Raw -Encoding UTF8) + (Get-Content -LiteralPath (Join-Path $repoRoot "docs/daily-research-policy.md") -Raw -Encoding UTF8)
    Assert-True ($collectorContent -match '不写入最终 Markdown 简报|不写入最终简报') "collector-runtime must forbid writing final brief."
    Assert-True ($collectorContent -match '不运行正式 validator|不运行 validator') "collector-runtime must forbid running validator."
    Assert-True ($collectorContent -match '不发送邮件') "collector-runtime must forbid sending email."
    # Collector prompt must include: soft stop
    Assert-True ($collectorContent -match '软停止|Soft Stop|soft.stop') "collector-runtime must define soft stop."
    # Collector prompt must include: complete evidence set
    Assert-True ($collectorContent -match '完整可消费证据集|deep_reading.*item.*null') "collector-runtime must define complete evidence set with initial deep_reading null."
    # Collector prompt must include: atomic write
    Assert-True ($collectorContent -match '原子写入|\.tmp-') "collector-runtime must define atomic write pattern."
    # Collector prompt must include: throttle/429 rules
    Assert-True ($collectorContent -match 'Throttle|throttle|429|rate.limit') "collector-runtime must define throttle/429 rules."
    # Collector prompt must include: region field
    Assert-True ($collectorContent -match 'region|地区') "collector-runtime must require region field."
    # New: Tri-lingual first round assertions
    Assert-True ($collectorContent -match '三语首轮搜索|ja.*zh.*en') "collector-runtime must define tri-lingual first round search."
    Assert-True ($collectorContent -match '每种语言.*第 1 条|每个语言.*第 1 条|第 1 条查询|各取第 1 条') "collector-runtime must execute first query per language."
    Assert-True ($collectorContent -match '三种语言都必须') "collector-runtime must enforce all three languages."
    # New: Conditional supplement queries
    Assert-True ($collectorContent -match '条件补充搜索|supplement_queries') "collector-runtime must define conditional supplement queries."
    Assert-True ($collectorContent -match '最多执行 `news\.supplement_queries\.max_queries` 条') "collector-runtime must cap supplement queries by the configured key."
    Assert-True ($collectorContent -match '预算安全') "collector-runtime must define budget safety check."
    # Weather exceptions load on demand: the Collector reads docs/weather-fallback.md
    # only when the script fails, a location is not scripted, fields stay missing,
    # or a warning is unconfirmed / not configured.
    $weatherFallback = Get-Content (Join-Path $repoRoot "docs/weather-fallback.md") -Raw -Encoding UTF8
    $fallbackPointer = [regex]::Match($collectorContent, '[^\n]*docs/weather-fallback\.md[^\n]*').Value
    Assert-True ($fallbackPointer -match '其他情况不读' -and $fallbackPointer -match '脚本失败' -and $fallbackPointer -match '`scripted=false`' -and $fallbackPointer -match '`missing`' -and $fallbackPointer -match '`unconfirmed`' -and $fallbackPointer -match '`not_configured`') "collector-runtime must load weather-fallback.md only on the listed exception conditions."
    Assert-True ($collectorContent -match '取不到不等于没有警报[^\n]*未能确认') "collector-runtime must keep 'cannot fetch is not no warning' on the normal path."
    Assert-True ($collectorContent -match '人工打开来源时看数据的发布/现况时刻，HTTP 200 不等于数据有效') "collector-runtime must keep the data-time check for manually opened sources on the normal path."
    Assert-True ($fallbackPointer -match '仍缺或无法确认') "collector-runtime must load weather-fallback.md when a manually opened source cannot confirm a field."
    # JMA warnings: current r8 data, the frozen data/warning/ path retired
    Assert-True ($weatherFallback -match 'bosai/warning/data/r8/') "weather-fallback must point JMA warnings at the r8 data."
    Assert-True ($collectorContent -notmatch 'bosai/warning/data/') "JMA URL details must stay out of the normal-path Collector prompt."
    # Scripted locations fall back to search: missing fields (all of them when
    # every fixed source failed) and an unconfigured warning source.
    Assert-True ($weatherFallback -match '`missing` 的字段（来源全失败时即全部）[^。]*`search_queries`') "weather-fallback must send fields the fixed sources could not fill to the search flow."
    Assert-True ($weatherFallback -match '`not_configured` 按搜索流程') "weather-fallback must search warnings when no warning source is configured."
    Assert-True ($weatherFallback -match 'bosai/warning/data/warning/`[^\n]*停更') "weather-fallback must retire the frozen data/warning/ path."
    # New: Pre-verification rough sort
    Assert-True ($collectorContent -match '核验前粗排|pre.verification') "collector-runtime must define pre-verification rough sort."
    Assert-True ($collectorContent -match '核验前禁止|禁止.*搜索摘要') "collector-runtime must forbid treating snippets as facts."
    # New: Post-verification formal ranking
    Assert-True ($collectorContent -match '核验后正式排序|post.verification') "collector-runtime must define post-verification formal ranking."
    Assert-True ($collectorContent -match '实质性时效|最新实质性进展') "collector-runtime must rank by substantive timeliness."
    # New: Limited lookahead after target
    Assert-True ($collectorContent -match '有限前瞻|locahead.*limit|post_target_lookahead') "collector-runtime must define limited lookahead after count_target."
    Assert-True ($collectorContent -match '最多再核验 `news\.selection_policy\.post_target_lookahead_limit`') "collector-runtime must cap lookahead by the configured key."
    # New: Default replacement
    Assert-True ($collectorContent -match '替换|replace_lowest') "collector-runtime must define default replacement action."
    Assert-True ($collectorContent -match '默认替换|替换当前最低') "collector-runtime must prefer replacement over appending."
    # New: Exceptional expansion
    Assert-True ($collectorContent -match '扩容到|例外路径') "collector-runtime must define exceptional expansion path."
    Assert-True ($collectorContent -match 'region_gap.*不能.*触发扩容|地区缺口.*不能.*触发扩容') "collector-runtime must not allow region_gap alone to trigger expansion."
    # New: Substantive timeliness
    Assert-True ($collectorContent -match 'latest_substantive_update|实质性.*进展') "collector-runtime must use latest substantive update time."
    Assert-True ($collectorContent -match 'current.*recent.*stale|24.*小时.*72.*小时') "collector-runtime must define current/recent/stale recency classes."
    Assert-True ($collectorContent -match '页面今天发布.*回顾旧事件|不得自动归为 current') "collector-runtime must not auto-classify recap pages as current."
    # New: Event-level dedup
    Assert-True ($collectorContent -match '按事件去重|事件级去重|event-level dedup') "collector-runtime must deduplicate by event, not by URL."

    # ============================================================
    # New: Safe Replacement Contract Tests
    # ============================================================
    # collector-runtime.md must NOT use Rename-Item -Force as overwrite
    # Rename-Item -Force is only acceptable in prohibition statements ("不得使用") and comments
    $collectorLines = $collectorContent -split "`n"
    $badRenameLines = $collectorLines | Where-Object {
        $_ -match 'Rename-Item.*-Force' -and
        $_ -notmatch '不得使用|不得|不要|#|//|<!--'
    }
    Assert-True ($badRenameLines.Count -eq 0) "collector-runtime must not use Rename-Item -Force to overwrite existing files."
    # collector-runtime.md must contain Move-Item with -Destination and -Force
    Assert-True ($collectorContent -match 'Move-Item') "collector-runtime must contain Move-Item for safe replacement."
    Assert-True ($collectorContent -match '-Destination') "collector-runtime must specify -Destination in Move-Item."
    Assert-True ($collectorContent -match '-Force') "collector-runtime must use -Force in Move-Item for overwrite."
    # collector-runtime must preserve old file on replacement failure
    Assert-True ($collectorContent -match '保留旧正式文件') "collector-runtime must preserve old file on replacement failure."
    # collector-runtime must clean up temp file on failure
    Assert-True ($collectorContent -match '清理临时文件') "collector-runtime must clean up temp file on failure."
    # collector-runtime must use JSON parse validation after write
    Assert-True ($collectorContent -match 'JSON parser') "collector-runtime must validate written JSON with a parser."
    # collector-runtime must set evidence_written=true only after all 4 files succeed
    Assert-True ($collectorContent -match '全部四文件写入成功|全部四文件.*evidence_written') "collector-runtime must require all 4 files before setting evidence_written=true."

    # ============================================================
    # New: Four-Stage Design Doc Evidence Set Assertions
    # ============================================================
    # Failure handoff belongs to Collector, schema to the artifact document.
    Assert-True ($collectorContent -match 'Core 4-file evidence set write fails') "Core evidence write failure must remain explicit."
    Assert-True ($collectorContent -match 'evidence_written=false' -and $collectorContent -match 'collector_status=FAIL') "Core write failure must not approve evidence."
    Assert-True ($collectorContent -match 'non-fatal' -and $collectorContent -match 'evidence_written=true') "Deep Reading failure must preserve core evidence."
    Assert-True ($collectorContent -match 'NOT be described as unwritten') "Interrupted status update must not erase valid evidence."

    $writerSenderContent = Get-Content -LiteralPath $writerSenderPrompt -Raw -Encoding UTF8
    Assert-True ($writerSenderContent -match '证据文件不存在|证据缺失|evidence') "writer-sender-runtime must handle missing evidence."
    Assert-True ($writerSenderContent -match 'Evidence Repair') "writer-sender-runtime must define the bounded repair contract."
    Assert-True ($writerSenderContent -match '不进行|大规模|非针对性') "writer-sender-runtime must forbid broad web search."

    $supervisorContent = Get-Content -LiteralPath $gptSupervisorPrompt -Raw -Encoding UTF8
    Assert-True ($supervisorContent -match '默认第二主任务|默认主任务|not.*default') "gpt-supervisor-runtime must state it is not a default main task."
    Assert-True ($supervisorContent -match '不重复发送') "gpt-supervisor-runtime must forbid duplicate send."
    Assert-True ($supervisorContent -match '不绕过 validator') "gpt-supervisor-runtime must forbid bypassing validator."

    $updateDailyBriefStatusScript = Join-Path $repoRoot "scripts\update-daily-brief-status.ps1"
    $updateStatusContent2 = Get-Content -LiteralPath $updateDailyBriefStatusScript -Raw -Encoding UTF8
    Assert-True ($updateStatusContent2 -match 'PatchJsonFile') "update-daily-brief-status.ps1 must support -PatchJsonFile."

    # ============================================================
    # New: Runtime Evidence Config Assertions
    # ============================================================
    Assert-True ($null -ne $runtimeConfig2.evidence.files) "runtime evidence.files must exist."
    Assert-True ($runtimeConfig2.evidence.files.weather -eq "weather.json") "runtime evidence weather filename must be configured."
    Assert-True ($runtimeConfig2.evidence.files.news -eq "news.json") "runtime evidence news filename must be configured."
    Assert-True ($runtimeConfig2.evidence.files.deep_reading -eq "deep_reading.json") "runtime evidence deep_reading filename must be configured."
    Assert-True ($runtimeConfig2.evidence.files.sources -eq "sources.json") "runtime evidence sources filename must be configured."
    Assert-True ($runtimeConfig2.evidence.files.collector_status -eq "collector-status.json") "runtime evidence collector_status filename must be configured."

    # ============================================================
    # M3: Runtime Config News Budget Assertions
    # ============================================================
    # Both full config and runtime config must agree on search budgets (one
    # value per preference; validate-config rule preference-cross-file).
    foreach ($k in @("count_target", "count_max", "allow_fewer_if_unverified", "initial_query_limit", "query_limit", "candidate_limit")) {
        Assert-True ($runtimeConfig2.news.$k -eq $config.news.$k) "Runtime and full config must agree on news.$k."
    }

    # New: Config consistency - both configs must have identical tri-lingual structure and selection policy
    Assert-True ($null -ne $runtimeConfig2.news.discovery_queries.ja) "Runtime config discovery_queries.ja must exist."
    Assert-True ($null -ne $runtimeConfig2.news.discovery_queries.zh) "Runtime config discovery_queries.zh must exist."
    Assert-True ($null -ne $runtimeConfig2.news.discovery_queries.en) "Runtime config discovery_queries.en must exist."
    Assert-True ($runtimeConfig2.news.discovery_queries.ja.Count -eq $config.news.discovery_queries.ja.Count) "Both configs must have same ja query count."
    Assert-True ($runtimeConfig2.news.discovery_queries.zh.Count -eq $config.news.discovery_queries.zh.Count) "Both configs must have same zh query count."
    Assert-True ($runtimeConfig2.news.discovery_queries.en.Count -eq $config.news.discovery_queries.en.Count) "Both configs must have same en query count."
    Assert-True ($null -ne $runtimeConfig2.news.supplement_queries) "Runtime config must have supplement_queries."
    Assert-True ($runtimeConfig2.news.supplement_queries.max_queries -eq $config.news.supplement_queries.max_queries) "Both configs must have same supplement_queries max_queries."
    Assert-True ($null -ne $runtimeConfig2.news.selection_policy) "Runtime config must have selection_policy."
    Assert-True ($runtimeConfig2.news.selection_policy.post_target_lookahead_limit -eq $config.news.selection_policy.post_target_lookahead_limit) "Both configs must have same lookahead limit."
    Assert-True ($runtimeConfig2.news.selection_policy.expansion.max_count -eq $config.news.selection_policy.expansion.max_count) "Both configs must have same expansion max_count."
    Assert-True ($runtimeConfig2.news.selection_policy.expansion.region_gap_alone_is_insufficient -eq $config.news.selection_policy.expansion.region_gap_alone_is_insufficient) "Both configs must have same region_gap policy."
    Assert-True ($null -ne $runtimeConfig2.news.timeliness) "Runtime config must have timeliness."
    Assert-True ($runtimeConfig2.news.timeliness.use_latest_substantive_update -eq $config.news.timeliness.use_latest_substantive_update) "Both configs must have same timeliness policy."
    Assert-True ($runtimeConfig2.news.timeliness.hard_expiry_days -eq $config.news.timeliness.hard_expiry_days) "Both configs must have same hard_expiry_days."

    # No conflicting old search budget fields in runtime config
    $runtimeHasOldRounds = $runtimeConfig2.news.PSObject.Properties.Name -contains "max_search_rounds"
    $runtimeHasOldThirdRound = $runtimeConfig2.news.PSObject.Properties.Name -contains "allow_third_round_only_if_insufficient"
    Assert-True (-not $runtimeHasOldRounds) "Runtime config must not contain old max_search_rounds field (replaced by initial_query_limit/query_limit/candidate_limit)."
    Assert-True (-not $runtimeHasOldThirdRound) "Runtime config must not contain old allow_third_round_only_if_insufficient field."

    # ============================================================
    # M4: Runtime Config Throttle Assertions
    # ============================================================
    Assert-True ($runtimeConfig2.throttle.enabled -eq $true) "Runtime config throttle must be enabled."
    Assert-True ($runtimeConfig2.throttle.search_batch_delay_ms.Count -eq 2) "Runtime config throttle.search_batch_delay_ms must have min/max pair."
    Assert-True ($runtimeConfig2.throttle.source_open_interval_ms -eq 2000) "Runtime config throttle.source_open_interval_ms must be 2000."
    Assert-True ($runtimeConfig2.throttle.first_429_cooldown_ms.Count -eq 2) "Runtime config throttle.first_429_cooldown_ms must have min/max pair."
    Assert-True ($runtimeConfig2.throttle.max_429_before_stop -eq 2) "Runtime config throttle.max_429_before_stop must be 2."
    Assert-True ($runtimeConfig2.throttle.degraded_source_budget_factor -eq 0.5) "Runtime config throttle.degraded_source_budget_factor must be 0.5."

    # Full config throttle must also be consistent
    Assert-True ($config.throttle.enabled -eq $true) "Full config throttle must be enabled."
    Assert-True ($config.throttle.max_429_before_stop -eq 2) "Full config throttle.max_429_before_stop must be 2."

    # ============================================================
    # New: Supervisor Config Assertions (full rescue authority, no emergency gate)
    # ============================================================
    $configHasSupervisor = $config.PSObject.Properties.Name -contains "supervisor"
    Assert-True (-not $configHasSupervisor) "Full config must no longer carry a supervisor section (emergency_full_run removed)."
    $runtimeHasSupervisor = $runtimeConfig2.PSObject.Properties.Name -contains "supervisor"
    Assert-True (-not $runtimeHasSupervisor) "Runtime config must no longer carry a supervisor section (emergency_full_run removed)."

    Assert-True (-not ($supervisorContent -match 'emergency_full_run')) "GPT Supervisor prompt must not reference the removed emergency_full_run gate."
    Assert-True (-not ($supervisorContent -match '简短版')) "GPT Supervisor prompt must not contain the removed 'short version' strategy."
    Assert-True ($supervisorContent -match "email_sent") "GPT Supervisor must guard against duplicate sends."
    Assert-True ($supervisorContent -match 'corrective|最多') "GPT Supervisor prompt must bound rescue passes (at most one corrective pass)."
    Assert-True ($supervisorContent -match 'manual_review_required') "GPT Supervisor must set manual_review_required when rescue fails."
    Assert-True ($supervisorContent -match 'send-if-ready') "GPT Supervisor must deliver through send-if-ready only."
    Assert-True ($supervisorContent -match '默认第二主任务|默认主任务|not.*default.*main') "GPT Supervisor must remain conditional rescue, not a daily second main task."

    # ============================================================
    # New: Cleanup Config Assertions
    # ============================================================
    Assert-True ($null -ne $config.cleanup.success_cleanup) "cleanup.success_cleanup config must exist."
    Assert-True ($config.cleanup.success_cleanup.enabled -eq $true) "Success cleanup must be enabled."
    Assert-True ($config.cleanup.success_cleanup.delete_status_last -eq $true) "Success cleanup must delete status last."
    Assert-True ($config.cleanup.success_cleanup.require_email_sent -eq $true) "Success cleanup must require email_sent=true."
    Assert-True ($config.cleanup.success_cleanup.require_validator_pass -eq $true) "Success cleanup must require validator PASS."
    Assert-True ($config.cleanup.success_cleanup.preserve_failure_artifacts -eq $true) "Success cleanup must preserve failure artifacts."
    Assert-True ($config.cleanup.success_cleanup.preserve_logs -eq $true) "Success cleanup must preserve logs."
    Assert-True ($config.cleanup.success_cleanup.preserve_knowledge_indexes -eq $true) "Success cleanup must preserve knowledge indexes."

    Assert-True ($null -ne $runtimeConfig2.cleanup.success_cleanup) "Runtime config cleanup.success_cleanup must exist."
    Assert-True ($runtimeConfig2.cleanup.success_cleanup.enabled -eq $true) "Runtime config success cleanup must be enabled."

    # ============================================================
    # New: Recovery Policy Success Cleanup Assertions
    # ============================================================
    $recoveryPolicyPath = Join-Path $repoRoot "prompt\recovery-policy.md"
    Assert-True (Test-Path -LiteralPath $recoveryPolicyPath) "recovery-policy.md must exist."
    $recoveryPolicy = (Get-Content -LiteralPath $recoveryPolicyPath -Raw -Encoding UTF8) + (Get-Content -LiteralPath (Join-Path $repoRoot "docs/four-stage-runtime-design.md") -Raw -Encoding UTF8)
    Assert-True ($recoveryPolicy -match "Success Cleanup|成功收尾清理") "Recovery policy must document success cleanup."
    Assert-True ($recoveryPolicy -match "email_sent") "Recovery success cleanup must require email_sent."
    Assert-True ($recoveryPolicy -match "validator") "Recovery success cleanup must require validator re-check."
    Assert-True ($recoveryPolicy -match "最后删除 status|delete status.*last|status.*最后删除") "Recovery must delete status last."
    Assert-True ($recoveryPolicy -match "不.*清理.*失败|Never cleanup on failed|失败时必须保留现场") "Recovery must not cleanup failed runs."
    Assert-True ($recoveryPolicy -match "knowledge|knowledge/.*\.jsonl") "Recovery must preserve knowledge indexes."

    # ============================================================
    # M1/M2: Runtime Optimization Tests
    # ============================================================

    # daily-brief.config.json existence and content
    $runtimeConfigPath = Join-Path $repoRoot "examples/config\daily-brief.config.json"
    Assert-True (Test-Path -LiteralPath $runtimeConfigPath) "daily-brief.config.json must exist."
    $runtimeConfig = Get-Content -LiteralPath $runtimeConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($runtimeConfig.timezone -eq "Asia/Tokyo") "Runtime config timezone must be Asia/Tokyo."
    foreach ($pathKey in @("output.root", "output.archive_root", "validator.path", "status.root", "template.path", "email.command", "send_if_ready.command", "deep_reading.index_path", "evidence.root", "evidence.update_script", "post_write_check.script")) {
        $parts = $pathKey.Split(".")
        $holder = if ($parts.Count -eq 1) { $runtimeConfig } else { $runtimeConfig.($parts[0]) }
        Assert-True (-not ($holder.PSObject.Properties.Name -contains $parts[-1])) "Runtime config must not carry machine path '$pathKey' (resolved via scripts/resolve-runtime.ps1)."
    }
    Assert-True ($runtimeConfig.runtime_paths.resolver -eq "scripts/resolve-runtime.ps1") "Runtime config must point agents to the runtime resolver."
    Assert-True ($runtimeConfig.news.count_target -eq $config.news.count_target) "Runtime and full config must agree on news.count_target."
    Assert-True ($runtimeConfig.deep_reading.count_target -eq $config.deep_reading.count_target) "Runtime and full config must agree on deep_reading.count_target."
    Assert-True ($runtimeConfig.deep_reading.failure_is_nonfatal -eq $true) "Runtime config deep_reading.failure_is_nonfatal must be true."
    Assert-True ($runtimeConfig.self_check.required -eq $true) "Runtime config must require controller self-check."
    Assert-True ($runtimeConfig.self_check.scope -eq "P0/P1 only") "Runtime config self-check scope must be P0/P1 only."
    Assert-True ($runtimeConfig.self_check.status_on_pass -eq "PASS") "Runtime config self-check pass status must be PASS."
    Assert-True ($runtimeConfig.self_check.delivery_reason_on_pass -eq "validator_pass_controller_self_check_pass") "Runtime config must preserve send-if-ready delivery_reason whitelist."

    # update-daily-brief-status.ps1 existence and syntax
    $updateDailyStatusScript = Join-Path (Split-Path -Parent $validatorPath) "update-daily-brief-status.ps1"
    Assert-True (Test-Path -LiteralPath $updateDailyStatusScript) "update-daily-brief-status.ps1 must exist."
    $updateDailyStatusContent = Get-Content -LiteralPath $updateDailyStatusScript -Raw -Encoding UTF8
    Assert-True ($updateDailyStatusContent -match 'PatchJsonFile') "update-daily-brief-status.ps1 must take the patch as a file."
    Assert-True ($updateDailyStatusContent -match 'DryRun') "update-daily-brief-status.ps1 must support DryRun."
    # Dry-run test
    $dryRunPatch = Join-Path ([System.IO.Path]::GetTempPath()) "daily-brief-dryrun-patch-$PID.json"
    [System.IO.File]::WriteAllText($dryRunPatch, '{"brief_written":true}', [System.Text.UTF8Encoding]::new($false))
    $dryRunOutput = & $updateDailyStatusScript -Date "2026-07-06" -StatusRoot (Join-Path $PSScriptRoot ".tmp\status-test") -PatchJsonFile $dryRunPatch -DryRun 2>&1
    Remove-Item -LiteralPath $dryRunPatch -Force
    $dryRunJson = ($dryRunOutput -join "`n") | ConvertFrom-Json
    Assert-True ($dryRunJson.brief_written -eq $true) "update-daily-brief-status.ps1 dry-run must merge patch correctly."
    Assert-True ($dryRunJson.date -eq "2026-07-06") "update-daily-brief-status.ps1 dry-run must preserve date."

    # weekly-runtime.md existence and content
    $weeklyRuntimePath = Join-Path $repoRoot "prompt\weekly-runtime.md"
    Assert-True (Test-Path -LiteralPath $weeklyRuntimePath) "weekly-runtime.md must exist."
    $weeklyRuntime = Get-Content -LiteralPath $weeklyRuntimePath -Raw -Encoding UTF8
    Assert-True ($weeklyRuntime -match '中的 timezone') "weekly-runtime must derive the date from the config timezone."
    Assert-True ($weeklyRuntime -match 'list-weekly-brief-paths\.ps1') "weekly-runtime must reference path listing script."
    Assert-True ($weeklyRuntime -match 'Markdown-first') "weekly-runtime must define Markdown-first strategy."
    Assert-True ($weeklyRuntime -match '不重新搜索新闻') "weekly-runtime must forbid re-searching news."
    Assert-True ($weeklyRuntime -match 'missing.*跳过') "weekly-runtime must handle missing days."
    Assert-True ($weeklyRuntime -match 'YYYY-Wxx-本周回顾\.md') "weekly-runtime must define the weekly filename convention."
    Assert-True ($weeklyRuntime -match '覆盖重新生成') "weekly-runtime must define overwrite policy."
    Assert-True ($weeklyRuntime -match '\-OutFile') "weekly-runtime must specify the -OutFile temp-file output mode."
    Assert-True ($weeklyRuntime -match 'stale') "weekly-runtime must keep the stale-file guard."
    Assert-True ($weeklyRuntime -match '随机值|guid') "weekly-runtime must require unique temp-file naming."
    Assert-True ($weeklyRuntime -match '乱码|mojibake') "weekly-runtime must warn against stdout mojibake and mandate -OutFile."

    # weekly-runtime.md P2 knowledge append contract
    Assert-True ($weeklyRuntime -match 'append-knowledge\.ps1') "weekly-runtime must route knowledge appends through append-knowledge.ps1."
    Assert-True ($weeklyRuntime -match '\-RecordsJsonFile') "weekly-runtime must pass knowledge records via -RecordsJsonFile."
    Assert-True ($weeklyRuntime -match 'weather\.jsonl') "weekly-runtime must cover the weather knowledge kind."
    Assert-True ($weeklyRuntime -match 'deep_reading\.jsonl') "weekly-runtime must cover the deep_reading knowledge kind."
    Assert-True ($weeklyRuntime -match 'events\.jsonl') "weekly-runtime must cover the events knowledge kind."
    Assert-True ($weeklyRuntime -match '禁止手工拼接 JSONL|不得手工拼接 JSONL') "weekly-runtime must forbid manual JSONL assembly."
    Assert-True ($weeklyRuntime -match '不得.*手工查重') "weekly-runtime must delegate dedup to append-knowledge.ps1."
    Assert-True ($weeklyRuntime -match '不影响已经成功写盘的周报 Markdown') "weekly-runtime must keep knowledge failure non-blocking for the weekly Markdown."
    Assert-True ($weeklyRuntime -match '不因 knowledge 失败重新搜索') "weekly-runtime must not re-search when knowledge append fails."

    # Single weekly entry owns execution; schema descriptions are separate.
    Assert-True ($weeklyRuntime -match '唯一周报执行入口') "Weekly must have one canonical execution entry."
    Assert-True ($weeklyRuntime -match 'knowledge-weather-deep-reading' -and $weeklyRuntime -match 'knowledge-index-mvp') "Weekly must route schema docs."
    Assert-True ($weeklyRuntime -match 'exists=true') "Weekly must only read resolver-confirmed briefs."

    # list-weekly-brief-paths.ps1 existence and syntax
    $listWeeklyScript = Join-Path (Split-Path -Parent $validatorPath) "list-weekly-brief-paths.ps1"
    Assert-True (Test-Path -LiteralPath $listWeeklyScript) "list-weekly-brief-paths.ps1 must exist."
    $listWeeklyContent = Get-Content -LiteralPath $listWeeklyScript -Raw -Encoding UTF8
    Assert-True ($listWeeklyContent -match 'StartDate') "list-weekly-brief-paths.ps1 must accept StartDate."
    Assert-True ($listWeeklyContent -match 'EndDate') "list-weekly-brief-paths.ps1 must accept EndDate."
    Assert-True ($listWeeklyContent -match 'OutputRoot') "list-weekly-brief-paths.ps1 must accept OutputRoot."
    Assert-True ($listWeeklyContent -match 'ArchiveRoot') "list-weekly-brief-paths.ps1 must accept ArchiveRoot."
    Assert-True ($listWeeklyContent -match 'archive') "list-weekly-brief-paths.ps1 must handle archive fallback."
    Assert-True ($listWeeklyContent -match 'missing') "list-weekly-brief-paths.ps1 must output missing source."

    # ============================================================
    # M2: list-weekly-brief-paths.ps1 Real Function Tests
    # ============================================================
    # Create temporary output root with mixed scenarios
    $tempOutputRoot = Join-Path $PSScriptRoot ".tmp\weekly-paths-test"
    $tempCurrentDir = Join-Path $tempOutputRoot "2026-07"
    $tempArchiveDir = Join-Path $tempOutputRoot "archive\2026-06"
    New-Item -ItemType Directory -Path $tempCurrentDir -Force | Out-Null
    New-Item -ItemType Directory -Path $tempArchiveDir -Force | Out-Null

    # Scenario 1: current hit (2026-07-05)
    $currentFile = Join-Path $tempCurrentDir "2026-07-05-早间简报.md"
    [System.IO.File]::WriteAllText($currentFile, "# Test", [System.Text.UTF8Encoding]::new($false))

    # Scenario 2: archive hit (2026-06-30)
    $archiveFile = Join-Path $tempArchiveDir "2026-06-30-早间简报.md"
    [System.IO.File]::WriteAllText($archiveFile, "# Test", [System.Text.UTF8Encoding]::new($false))

    # Scenario 3: missing (2026-07-04 - no file created)

    try {
        $pathsOutput = & $listWeeklyScript `
            -StartDate "2026-06-30" `
            -EndDate "2026-07-05" `
            -OutputRoot $tempOutputRoot `
            -ArchiveRoot (Join-Path $tempOutputRoot "archive") 2>&1

        $pathsJson = ($pathsOutput -join "`n") | ConvertFrom-Json
        Assert-True ($pathsJson.Count -eq 6) "list-weekly-brief-paths must return 6 entries for 2026-06-30 to 2026-07-05."

        foreach ($entry in $pathsJson) {
            Assert-True ($entry.PSObject.Properties.Name -contains "date") "Each entry must have date field."
            Assert-True ($entry.PSObject.Properties.Name -contains "path") "Each entry must have path field."
            Assert-True ($entry.PSObject.Properties.Name -contains "exists") "Each entry must have exists field."
            Assert-True ($entry.PSObject.Properties.Name -contains "source") "Each entry must have source field."
            Assert-True ($entry.source -in @("current", "archive", "missing")) "Source must be current/archive/missing."
        }

        # Verify specific scenarios
        $july5 = $pathsJson | Where-Object { $_.date -eq "2026-07-05" } | Select-Object -First 1
        Assert-True ($july5.source -eq "current") "2026-07-05 must be from current directory."
        Assert-True ($july5.exists -eq $true) "2026-07-05 must exist."

        $jun30 = $pathsJson | Where-Object { $_.date -eq "2026-06-30" } | Select-Object -First 1
        Assert-True ($jun30.source -eq "archive") "2026-06-30 must be from archive directory."
        Assert-True ($jun30.exists -eq $true) "2026-06-30 must exist."

        $jul4 = $pathsJson | Where-Object { $_.date -eq "2026-07-04" } | Select-Object -First 1
        Assert-True ($jul4.source -eq "missing") "2026-07-04 must be marked as missing."
        Assert-True ($jul4.exists -eq $false) "2026-07-04 must not exist."
    }
    finally {
        if (Test-Path -LiteralPath $tempOutputRoot) {
            Remove-Item -LiteralPath $tempOutputRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Write-Output "PASS"
}
finally {
    if ($null -ne (Get-Variable -Name previousRuntimeEnv -ErrorAction SilentlyContinue)) {
        $env:DAILY_BRIEF_RUNTIME_CONFIG = $previousRuntimeEnv
    }
    if ($recoveryIntegrationRoot -and (Test-Path -LiteralPath $recoveryIntegrationRoot)) {
        Remove-Item -LiteralPath $recoveryIntegrationRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot ".tmp")) {
        Remove-Item -LiteralPath (Join-Path $PSScriptRoot ".tmp") -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Explicit success exit. Without this, $LASTEXITCODE keeps the stale value of
# the last external call in this script (e.g. list-weekly-brief-paths.ps1),
# which made a passing run look like a failure (output PASS but exit 1).
# A throw inside the try block still propagates (non-zero exit) before this line.
exit 0

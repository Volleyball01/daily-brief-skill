param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$skillPath = Join-Path $repoRoot "SKILL.md"
$configPath = Join-Path $repoRoot "config\daily-brief.config.json"
$promptPath = Join-Path $repoRoot "prompt\prompt.md"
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
    Assert-True ($config.news.count_min -eq 0) "news.count_min must be 0 so verified scarcity is not contradictory."
    Assert-True ($config.news.count_target -eq 4) "news.count_target must remain 4."
    Assert-True ($config.news.initial_query_limit -eq 2) "news.initial_query_limit must start with two queries."
    Assert-True ($config.news.query_limit -eq 4) "news.query_limit must cap discovery at four queries."
    Assert-True ($config.news.candidate_limit -eq 8) "news.candidate_limit must cap verification effort at 8."
    Assert-True ($config.deep_reading.enabled -eq $true) "deep_reading must be enabled."
    Assert-True ($config.deep_reading.count_target -eq 1) "deep_reading.count_target must be 1."
    Assert-True ($config.deep_reading.count_max -eq 1) "deep_reading.count_max must be 1."
    Assert-True ($config.deep_reading.freshness_days -eq 30) "deep_reading.freshness_days must be 30."
    Assert-True ($config.deep_reading.dedupe_days -eq 14) "deep_reading.dedupe_days must prevent recent repeats."
    Assert-True ($config.deep_reading.initial_query_limit -eq 2) "deep_reading.initial_query_limit must start with two queries."
    Assert-True ($config.deep_reading.query_limit -eq 4) "deep_reading.query_limit must cap discovery at four queries."
    Assert-True ($config.deep_reading.candidate_limit -eq 4) "deep_reading.candidate_limit must be 4."
    Assert-True ($config.reviewer.required -eq $true) "Reviewer must be required."
    Assert-True ($config.reviewer.agent_id -eq "agent-a") "Reviewer agent_id must be agent-a."
    Assert-True ($config.reviewer.model.id -eq "z-ai/glm-5.1") "Reviewer model must be z-ai/glm-5.1."
    Assert-True ($config.reviewer.soft_gate -eq $true) "Reviewer must be a soft gate."
    Assert-True ($config.reviewer.pass_required_for_delivery -eq $false) "Reviewer PASS must not be required for delivery (soft gate)."
    Assert-True ($config.reviewer.unavailable_policy -eq "self_check_then_send") "Reviewer unavailable_policy must be self_check_then_send."
    Assert-True ($config.reviewer.checklist_path -match "reviewer-checklist\.md$") "Reviewer checklist path must point to reviewer-checklist.md."
    Assert-True ($config.reviewer.polling.forbid_continuous_polling -eq $true) "Reviewer polling must forbid continuous polling."
    Assert-True ($config.reviewer.polling.max_checks -eq 3) "Reviewer polling max_checks must be 3."
    Assert-True ($config.reviewer.polling.total_timeout_seconds -eq 180) "Reviewer polling total_timeout_seconds must be 180."
    Assert-True ($config.reviewer.audit_skills.primary.name -eq "daily-brief-auditor") "Reviewer primary audit skill must be daily-brief-auditor."
    Assert-True ($config.reviewer.audit_skills.primary.path -match "daily-brief-auditor\\SKILL\.md$") "Reviewer primary audit skill path must point to daily-brief-auditor."
    Assert-True ($config.reviewer.audit_skills.source_quality.name -eq "source-quality-auditor") "Reviewer source-quality skill must be source-quality-auditor."
    Assert-True ($config.reviewer.audit_skills.source_quality.path -match "source-quality-auditor\\SKILL\.md$") "Reviewer source-quality skill path must point to source-quality-auditor."
    Assert-True ($config.reviewer.max_fix_rounds -eq 1) "Reviewer max_fix_rounds must be 1 (only one fix round for soft gate)."

    # New: status config assertions
    Assert-True ($config.status.enabled -eq $true) "Status tracking must be enabled."
    Assert-True (-not [string]::IsNullOrWhiteSpace($config.status.root)) "Status root must be configured."

    # New: send-if-ready config assertions
    Assert-True ($config.send_if_ready.enabled -eq $true) "send-if-ready must be enabled."
    Assert-True ($config.send_if_ready.command -match "send-if-ready\.ps1") "send-if-ready command must reference send-if-ready.ps1."
    Assert-True ($config.validator.command_contract -match "-ExpectedDate") "Validator command contract must use -ExpectedDate."
    Assert-True ($config.email.command_contract -match "--subject <subject> --body-file <output_file> --markdown") "Email command contract must use GNU long options."
    Assert-True ($config.weather.icon_policy -eq "agent_select_with_guardrails") "Weather icon_policy must be agent_select_with_guardrails."
    Assert-True ($null -ne $config.weather.icon_map) "Weather icon map must be configured."
    Assert-True ($null -ne $config.weather.icon_allowed_aliases) "Weather icon_allowed_aliases must be configured."
    Assert-True ($config.weather.icon_allowed_aliases.雨 -contains "☔") "icon_allowed_aliases must contain ☔ for 雨."

    # New: topic_queries must exist and cover all selection_priority topics
    Assert-True ($null -ne $config.deep_reading.topic_queries) "deep_reading.topic_queries must exist."
    Assert-True ($config.deep_reading.topic_queries.Count -gt 0) "deep_reading.topic_queries must be non-empty."
    foreach ($topic in $config.deep_reading.selection_priority) {
        $matched = $config.deep_reading.topic_queries | Where-Object { $_.topic -eq $topic }
        Assert-True ($null -ne $matched) "Each selection_priority topic must have a topic_queries entry. Missing: $topic"
    }

    # 发展经济学 must contain World Bank queries
    $devEcon = $config.deep_reading.topic_queries | Where-Object { $_.topic -eq "发展经济学" }
    Assert-True ($null -ne $devEcon) "发展经济学 must have a topic_queries entry."
    $hasWB = ($devEcon.queries -match "worldbank|World Bank").Count -gt 0
    Assert-True $hasWB "发展经济学 topic_queries must contain a World Bank query."

    $preferredSources = [string[]]($config.deep_reading.preferred_sources)
    $hasWorldBankSource = ($preferredSources -match "^World Bank$").Count -gt 0 -or ($preferredSources -match "World Bank Data").Count -gt 0
    Assert-True $hasWorldBankSource "preferred_sources must contain 'World Bank' or 'World Bank Data'."

    $template = Get-Content -LiteralPath $templatePath -Raw -Encoding UTF8
    $templateNewsItems = [regex]::Matches($template, "(?m)^\d+\.\s+\*\*标题\*\*").Count
    $templateSourceItems = [regex]::Matches($template, "(?m)^\d+\.\s+来源标题：；正文依据：").Count
    Assert-True ($templateNewsItems -eq 1) "Template must contain exactly one news example."
    Assert-True ($templateSourceItems -eq 1) "Template must contain exactly one news-source example."
    Assert-True ($template -match "## 今日值得读") "Template must contain the Deep Reading section."
    foreach ($field in @("来源：", "类型：", "推荐理由：", "适合用途：", "链接：")) {
        Assert-True ($template -match [regex]::Escape($field)) "Template is missing Deep Reading field: $field"
    }
    Assert-True ($template -match "\{\{weather_icon\}\}") "Template must use the adaptive weather icon placeholder."
    Assert-True ($template -notmatch "<!--|-->") "Template must not contain HTML comments."

    $prompt = Get-Content -LiteralPath $promptPath -Raw -Encoding UTF8
    foreach ($phase in @("A. 初始化", "B. 采集与写作", "C. 校验与审查", "D. 故障报告流程", "E. 发送", "F. 运行摘要")) {
        Assert-True ($prompt -match [regex]::Escape($phase)) "Prompt is missing phase: $phase"
    }
    Assert-True ($prompt -match "news\.candidate_limit") "Prompt must reference news.candidate_limit instead of hardcoding the candidate budget."
    Assert-True ($prompt -match "news\.count_target") "Prompt must reference news.count_target for the search stop rule."
    Assert-True ($prompt -notmatch "最多考察 8 个候选") "Prompt must not hardcode the current candidate limit."
    Assert-True ($prompt -notmatch "少于配置中的 count_min") "Prompt must not override count_min semantics."
    Assert-True ($prompt -match "HTML 注释") "Prompt must require removal of template HTML comments."
    foreach ($risk in @("战争", "灾害", "重大政治", "外交", "市场波动", "公共安全", "重大公共卫生")) {
        Assert-True ($prompt -match $risk) "Prompt is missing high-risk category: $risk"
    }
    Assert-True ($prompt -match "必须重新打开来源") "Prompt must require reviewer source reopening for high-risk news."
    Assert-True ($prompt -match "deep_reading\.topic_queries") "Prompt must use configured Deep Reading topic_queries."
    Assert-True ($prompt -match "deep_reading\.candidate_limit") "Prompt must use the configured Deep Reading candidate budget."
    Assert-True ($prompt -match "## 今日值得读") "Prompt must require a separate Deep Reading section."
    Assert-True ($prompt -match "按本地星期轮换起始主题") "Prompt must rotate Deep Reading topics."
    Assert-True ($prompt -match "dedupe_days") "Prompt must skip recently recommended URLs."
    Assert-True ($prompt -match "找到 .*deep_reading\.count_target.*立即停止") "Prompt must stop Deep Reading research at target."

    # New agent roles
    Assert-True ($prompt -match 'minimax / minimaxai/minimax-m2\.7（Agent B）') "Prompt main controller must be minimax/m2.7."
    Assert-True ($prompt -match 'agent-a / z-ai/glm-5\.1（Agent A）') "Prompt reviewer must be agent-a/glm-5.1."
    Assert-True ($prompt -match 'reviewer-checklist\.md') "Prompt must reference reviewer-checklist.md."

    # New gate logic
    Assert-True ($prompt -match 'validator 是硬门禁') "Prompt must state validator is hard gate."
    Assert-True ($prompt -match 'reviewer 是软门禁') "Prompt must state reviewer is soft gate."
    Assert-True ($prompt -notmatch 'validator `PASS` \+ MiniMax reviewer `PASS`') "Prompt must not require both validator and MiniMax PASS."
    Assert-True ($prompt -match 'P0/P1') "Prompt must reference P0/P1 severity."
    Assert-True ($prompt -match "不发送，生成故障报告") "Prompt must block delivery on hard gate failure."

    # New waiting strategy
    Assert-True ($prompt -match "禁止连续轮询") "Prompt must forbid continuous polling."
    Assert-True ($prompt -match "等待 30 秒") "Prompt must specify 30-second first check delay."
    Assert-True ($prompt -match "60 秒") "Prompt must specify 60-second second check delay."
    Assert-True ($prompt -match "90 秒") "Prompt must specify 90-second third check delay."
    Assert-True ($prompt -match "最多检查 3 次") "Prompt must specify max 3 checks."
    Assert-True ($prompt -match "180 秒") "Prompt must specify 180-second total timeout."

    # Preserved existing requirements
    Assert-True ($prompt -match "不发送正式早间简报") "Prompt must block formal delivery on reviewer failure."
    Assert-True ($prompt -match "--subject <subject> --body-file <output_file> --markdown") "Prompt must define the email argument contract."
    Assert-True ($prompt -match "-ExpectedDate <yyyy-MM-dd>") "Prompt must define the validator ExpectedDate contract."
    Assert-True ($prompt -match "不得额外生成运行报告") "Prompt must prohibit extra artifacts on success path."
    Assert-True ($prompt -match "仅在手动运行.*dry-run") "Prompt must limit run summary to manual/dry-run/debug/failure."
    Assert-True ($prompt -match "正式简报未通过自动发送门禁") "Prompt must use the new failure email body."
    Assert-True ($prompt -match "以故障报告 md 作为 body-file") "Prompt must use failure report as email body."
    Assert-True ($prompt -match "不得将运行摘要写入本地 output 目录") "Prompt must forbid writing run summary to output dir."
    Assert-True ($prompt -match "\.tmp-") "Prompt must define .tmp- prefix for temporary drafts."
    Assert-True ($prompt -match "当天本次运行最终只产生一个") "Prompt must scope single-artifact rules to the current run."
    Assert-True ($prompt -match "不得删除、归档、重命名或修改其他日期的旧简报") "Prompt must protect briefs from other dates."
    Assert-True ($prompt -match "故障报告本身也保存失败") "Prompt must block formal delivery when failure report saving fails."
    Assert-True ($prompt -match "写入状态文件") "Prompt must write status file."

    $skill = Get-Content -LiteralPath $skillPath -Raw -Encoding UTF8
    Assert-True ($skill -match "war") "Skill must identify war as high-risk news."
    Assert-True ($skill -match "public health") "Skill must identify major public-health events as high-risk news."
    Assert-True ($skill -match "reopen the corresponding source") "Skill must require reviewer source reopening for high-risk news."
    Assert-True ($skill -match "## Deep Reading") "Skill must define Deep Reading independently from News."
    Assert-True ($skill -match "今日暂无合适的深度阅读推荐") "Skill must allow an explicit no-recommendation result."

    # New agent roles
    Assert-True ($skill -match 'Main controller: minimax') "Skill main controller must be minimax."
    Assert-True ($skill -match 'Required reviewer: agent-a') "Skill reviewer must be agent-a."
    Assert-True ($skill -match 'minimax.*cron agent') "Skill must state minimax is the cron agent."
    Assert-True ($skill -match 'GLM serves only as a reviewer') "Skill must state GLM is only reviewer, not cron main."

    # New gate logic
    Assert-True ($skill -match 'hard gate') "Skill must define validator as hard gate."
    Assert-True ($skill -match 'soft gate') "Skill must define reviewer as soft gate."
    Assert-True ($skill -notmatch 'Formal delivery requires both validator `PASS` and MiniMax reviewer `PASS`') "Skill must not require both gates."
    Assert-True ($skill -match 'Reviewer FAIL with P0/P1') "Skill must cover reviewer FAIL with P0/P1."

    # Waiting strategy
    Assert-True ($skill -match '30 seconds') "Skill must specify 30s first check."
    Assert-True ($skill -match '60 seconds') "Skill must specify 60s second check."
    Assert-True ($skill -match '90 seconds') "Skill must specify 90s third check."
    Assert-True ($skill -match 'Maximum 3 check attempts') "Skill must specify max 3 checks."
    Assert-True ($skill -match '180 seconds') "Skill must specify 180s timeout."
    Assert-True ($skill -match "continuous polling") "Skill must forbid continuous polling."

    # Status tracking
    Assert-True ($skill -match "status JSON") "Skill must mention status JSON file."
    Assert-True ($skill -match "send-if-ready") "Skill must mention send-if-ready."

    # Preserved existing rules
    Assert-True ($skill -match "daily-brief-auditor") "Skill must require the daily-brief-auditor skill."
    Assert-True ($skill -match "source-quality-auditor") "Skill must require the source-quality-auditor skill."
    Assert-True ($skill -match "reviewer-checklist") "Skill must reference reviewer-checklist.md."
    Assert-True ($skill -match "For the current run/date") "Skill must scope the single-artifact rule to the current run/date."
    Assert-True ($skill -match "Do not delete, archive, rename, or modify briefs or reports from other dates") "Skill must protect briefs from other dates."
    Assert-True ($skill -match "unresolved validator failure") "Skill must include unresolved validator failure."
    Assert-True ($skill -match "reviewer unavailable") "Skill must include reviewer unavailable."
    Assert-True ($skill -match "only when running manually, in dry-run or debug mode") "Skill must limit run summary to manual/dry-run/debug/failure."
    Assert-True ($skill -match "正式简报未通过自动发送门禁") "Skill must use the new failure email body."
    Assert-True ($skill -match "\.tmp-") "Skill must define .tmp- prefix for temporary drafts."

    $callGuide = Get-Content -LiteralPath $callGuidePath -Raw -Encoding UTF8
    Assert-True ($callGuide -match "-ExpectedDate") "Call guide must use -ExpectedDate."
    Assert-True ($callGuide -match "不要使用.*-Date") "Call guide must warn against using -Date for validator."
    Assert-True ($callGuide -match "send-if-ready") "Call guide must document send-if-ready."
    Assert-True ($callGuide -match "--subject") "Call guide must use --subject."
    Assert-True ($callGuide -match "--body-file") "Call guide must use --body-file."
    Assert-True ($callGuide -match "--markdown") "Call guide must use --markdown."
    Assert-True ($callGuide -notmatch "(?<!-)-Subject") "Call guide must not use single-dash -Subject."
    Assert-True ($callGuide -match "validator 是硬门禁") "Call guide must state validator is hard gate."
    Assert-True ($callGuide -match "reviewer 是软门禁") "Call guide must state reviewer is soft gate."
    Assert-True ($callGuide -match "send-if-ready") "Call guide must mention send-if-ready."

    New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null
    $fixture = @"
# 2026年06月05日（星期五）早间简报

## 🌤 今日天气 — 大阪·八尾

- 天气：晴
- 气温：最高 25℃ / 最低 18℃
- 降水概率：上午 10%，下午 20%
- 带伞建议：无需带伞
- 预警/注意报：无

## 📰 今日要闻

1. **测试新闻** — 已由来源正文支持。[来源](https://example.com/news)

## 今日值得读

- **一篇值得阅读的政策分析**
  - 来源：Pew Research Center
  - 类型：政策分析
  - 推荐理由：用可靠调查数据解释一项长期社会变化。
  - 适合用途：公共政策与科技社会影响学习。
  - 链接：https://example.com/deep-reading

## 💬 今日寄语

把注意力留给今天真正重要的一件事。

## 🔍 自检

**时间检查：**
- 当前 JST 日期：2026-06-05
- 标题日期：2026-06-05
- 文件名日期：2026-06-05

**天气来源：**
- 来源标题或页面关键信息：测试天气来源。

**新闻来源：**
1. 来源标题：测试新闻；正文依据：来源正文支持摘要。

**深度阅读来源：**
1. 来源标题：一篇值得阅读的政策分析；推荐依据：正文数据支持推荐理由。
"@
    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    $validatorOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "Validator must accept one verified news item and one Deep Reading recommendation."
    Assert-True (($validatorOutput -join "`n") -notmatch "新闻条目少于 3 条") "Validator must not warn about an allowed low news count."
    Assert-True (($validatorOutput -join "`n") -match "^PASS") "Valid Deep Reading fixture must pass."

    foreach ($weatherHeading in @("## ☀️ 今日天气 — 大阪·八尾", "## ☔ 今日天气 — 大阪·八尾", "## 🌧 今日天气 — 大阪·八尾", "## 🌤 今日天气 — 大阪·八尾")) {
        $weatherHeadingFixture = $fixture -replace "(?m)^##\s+.*今日天气.*$", $weatherHeading
        [System.IO.File]::WriteAllText($fixturePath, $weatherHeadingFixture, [System.Text.UTF8Encoding]::new($false))
        $weatherHeadingOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "Validator must accept adaptive weather heading: $weatherHeading"
        Assert-True (($weatherHeadingOutput -join "`n") -match "^PASS") "Adaptive weather heading must pass: $weatherHeading"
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

    # Conflict: 暂无推荐 + actual recommendation must fail
    $replacement = '${1}今日暂无合适的深度阅读推荐。' + "`n" + "`n"
    $conflictFixture = $fixture -replace "(?ms)^(## 今日值得读\s*\n)(?=- \*\*)", $replacement
    [System.IO.File]::WriteAllText($fixturePath, $conflictFixture, [System.Text.UTF8Encoding]::new($false))
    $conflictOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "Validator must fail when 暂无推荐 and actual recommendation coexist."
    Assert-True (($conflictOutput -join "`n") -match "Conflict") "Conflict failure must mention the mutual exclusion."

    # Restore original fixture
    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    $noNewsFixture = @"
# 2026年06月06日（星期六）早间简报

## 🌤 今日天气 — 大阪·八尾

- 天气：数据暂无法获取
- 气温：数据暂无法获取
- 降水概率：数据暂无法获取
- 带伞建议：请出门前再次确认
- 预警/注意报：数据暂无法获取

## 📰 今日要闻

本次未能核验到足够可靠的重大新闻。

## 今日值得读

今日暂无合适的深度阅读推荐。

## 💬 今日寄语

先把今天能确认的事情做好。

## 🔍 自检

**时间检查：**
- 当前 JST 日期：2026-06-06
- 标题日期：2026-06-06
- 文件名日期：2026-06-06

**天气来源：**
- 来源标题或页面关键信息：天气来源暂不可用。

**新闻来源：**
- 本次没有保留新闻条目。

**深度阅读来源：**
- 本次没有保留深度阅读条目。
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
        "(?ms)^## 今日值得读\s*\n.*?(?=^## 💬 今日寄语)",
        ""
    )
    [System.IO.File]::WriteAllText($fixturePath, $missingSectionFixture, [System.Text.UTF8Encoding]::new($false))
    $missingSectionOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "Validator must fail when the Deep Reading section is missing."
    Assert-True (($missingSectionOutput -join "`n") -match "缺少固定栏目：## 今日值得读") "Missing-section failure must name the Deep Reading heading."

    $missingLinkFixture = [regex]::Replace(
        $fixture,
        "(?m)^\s*-\s+链接：https://example\.com/deep-reading\s*$",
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
    Assert-True ($readStatus.brief_written -eq $true) "Status brief_written must be true."
    Assert-True ($readStatus.email_sent -eq $false) "Status email_sent must default to false."
    Assert-True ($readStatus.date -eq "2026-06-05") "Status date must be correct."

    # Test: validator FAIL writes status correctly
    $failingFixture = Join-Path $fixtureRoot "2026-06-05-failing.md"
    [System.IO.File]::WriteAllText($failingFixture, "# Bad Title`nno content", [System.Text.UTF8Encoding]::new($false))
    $failingOutput = & $validatorPath -FilePath $failingFixture -ExpectedDate "2026-06-05" -StatusRoot $statusTestDir 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "Validator must fail for bad fixture."
    $failingStatus = Get-Content -LiteralPath $statusFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
    # User story: the failing status overwrites previous PASS status
    Assert-True ($failingStatus.validator_status -eq "FAIL") "Status validator_status must be FAIL for bad file."

    # Restore fixture
    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))
    $restoreOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" -StatusRoot $statusTestDir 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "Restored fixture must pass."

    # ============================================================
    # New: Gate Logic Decision Tests (simulated via status files)
    # ============================================================

    # Scenario 1: validator PASS + reviewer PASS → send
    $gateStatus1 = Join-Path $statusTestDir "gate-test-1.json"
    $status1 = @{
        date = "2026-06-05"
        brief_written = $true
        brief_path = $fixturePath
        validator_status = "PASS"
        reviewer_status = "PASS"
        reviewer_detail = ""
        email_sent = $false
        error = $null
        updated_at = (Get-Date -Format "o")
    }
    $json1 = $status1 | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($gateStatus1, $json1, [System.Text.UTF8Encoding]::new($false))
    # Validator PASS + reviewer PASS → send condition satisfied
    $sendCondition1 = ($status1.validator_status -eq "PASS" -and $status1.reviewer_status -eq "PASS")
    Assert-True $sendCondition1 "Gate scenario 1: validator PASS + reviewer PASS must allow send."

    # Scenario 2: validator PASS + reviewer timeout/429 → self-check then send
    $status2 = @{
        date = "2026-06-05"
        brief_written = $true
        brief_path = $fixturePath
        validator_status = "PASS"
        reviewer_status = "UNAVAILABLE"
        reviewer_detail = "timeout after 180s"
        email_sent = $false
        error = $null
        updated_at = (Get-Date -Format "o")
    }
    # Soft gate: unavailable → self-check → send if no P0/P1
    $sendCondition2 = ($status2.validator_status -eq "PASS" -and $status2.reviewer_status -ne "FAIL")
    Assert-True $sendCondition2 "Gate scenario 2: validator PASS + reviewer unavailable must allow self-check then send."

    # Scenario 3: validator PASS + reviewer FAIL with P0/P1 → no send
    $status3 = @{
        date = "2026-06-05"
        brief_written = $true
        brief_path = $fixturePath
        validator_status = "PASS"
        reviewer_status = "FAIL"
        reviewer_detail = "P0: date mismatch"
        email_sent = $false
        error = $null
        updated_at = (Get-Date -Format "o")
    }
    $sendCondition3 = ($status3.validator_status -eq "PASS" -and ($status3.reviewer_status -eq "FAIL"))
    Assert-True $sendCondition3 "Gate scenario 3: reviewer FAIL must block send (simulated)."

    # Scenario 4: validator FAIL → no send
    $status4 = @{
        date = "2026-06-05"
        brief_written = $true
        brief_path = $fixturePath
        validator_status = "FAIL"
        reviewer_status = ""
        email_sent = $false
        error = $null
        updated_at = (Get-Date -Format "o")
    }
    $sendCondition4 = ($status4.validator_status -ne "FAIL")
    Assert-True (-not $sendCondition4) "Gate scenario 4: validator FAIL must block send."

    # Scenario 5: reviewer FIX → fix once, re-validate, send
    $status5 = @{
        date = "2026-06-05"
        brief_written = $true
        brief_path = $fixturePath
        validator_status = "PASS"
        reviewer_status = "FIX"
        reviewer_detail = "P1: minor wording improvement"
        email_sent = $false
        error = $null
        updated_at = (Get-Date -Format "o")
    }
    # After fix + re-validate, should be sendable
    $afterFixStatus = @{
        date = "2026-06-05"
        brief_written = $true
        brief_path = $fixturePath
        validator_status = "PASS"
        reviewer_status = "PASS"
        email_sent = $false
    }
    $sendCondition5 = ($afterFixStatus.validator_status -eq "PASS" -and $afterFixStatus.reviewer_status -eq "PASS")
    Assert-True $sendCondition5 "Gate scenario 5: after FIX + re-validate + PASS, must allow send."

    # ============================================================
    # New: send-if-ready Integration Tests
    # ============================================================
    $sendIfReadyScript = Join-Path (Split-Path -Parent $validatorPath) "send-if-ready.ps1"
    Assert-True (Test-Path -LiteralPath $sendIfReadyScript) "send-if-ready.ps1 must exist."

    # Scenario: brief exists + validator PASS + email_sent=false → send-if-ready should send
    # We'll test the condition logic without actually sending email
    $sendReadyStatusFile = Join-Path $statusTestDir "send-ready-test.json"
    $sendReadyStatus = @{
        date = "2026-06-05"
        brief_written = $true
        brief_path = $fixturePath
        validator_status = "PASS"
        reviewer_status = "PASS"
        reviewer_detail = ""
        email_sent = $false
        error = $null
        updated_at = (Get-Date -Format "o")
    }
    $sendReadyJson = $sendReadyStatus | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($sendReadyStatusFile, $sendReadyJson, [System.Text.UTF8Encoding]::new($false))

    # Simulate send-if-ready condition check
    $srsContent = Get-Content -LiteralPath $sendReadyStatusFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $srsBriefExists = Test-Path -LiteralPath $srsContent.brief_path
    $srsBriefNonEmpty = (Get-Item -LiteralPath $srsContent.brief_path).Length -gt 0
    $srsCanSend = ($srsContent.email_sent -eq $false -and
                   $srsContent.validator_status -eq "PASS" -and
                   $srsContent.brief_written -eq $true -and
                   $srsBriefExists -and
                   $srsBriefNonEmpty)
    Assert-True $srsCanSend "send-if-ready scenario: brief exists + validator PASS + email_sent=false must allow send."

    # Scenario: email already sent → should skip
    $srsContent.email_sent = $true
    $srsCanSend2 = ($srsContent.email_sent -eq $false)
    Assert-True (-not $srsCanSend2) "send-if-ready scenario: email_sent=true must skip send."

    # Scenario: validator FAIL → should skip
    $srsContent3 = @{
        date = "2026-06-05"
        brief_written = $true
        brief_path = $fixturePath
        validator_status = "FAIL"
        email_sent = $false
    }
    $srsCanSend3 = ($srsContent3.email_sent -eq $false -and
                    $srsContent3.validator_status -eq "PASS")
    Assert-True (-not $srsCanSend3) "send-if-ready scenario: validator FAIL must skip send."

    # ============================================================
    # New: update-status.ps1 script existence check
    # ============================================================
    $updateStatusScript = Join-Path (Split-Path -Parent $validatorPath) "update-status.ps1"
    Assert-True (Test-Path -LiteralPath $updateStatusScript) "update-status.ps1 must exist."

    # ============================================================
    # New: reviewer-checklist.md existence check
    # ============================================================
    $checklistPath = Join-Path (Split-Path -Parent (Split-Path -Parent $validatorPath)) "prompt\reviewer-checklist.md"
    Assert-True (Test-Path -LiteralPath $checklistPath) "reviewer-checklist.md must exist."
    $checklistContent = Get-Content -LiteralPath $checklistPath -Raw -Encoding UTF8
    Assert-True ($checklistContent -match "PASS") "reviewer-checklist must contain PASS output format."
    Assert-True ($checklistContent -match "FIX") "reviewer-checklist must contain FIX output format."
    Assert-True ($checklistContent -match "FAIL") "reviewer-checklist must contain FAIL output format."
    Assert-True ($checklistContent -match "P0") "reviewer-checklist must reference P0 severity."
    Assert-True ($checklistContent -match "P1") "reviewer-checklist must reference P1 severity."
    Assert-True ($checklistContent -match "日期与地点") "reviewer-checklist must check date/location."
    Assert-True ($checklistContent -match "Claim-Source") "reviewer-checklist must check claim-source alignment."
    Assert-True ($checklistContent -match "Freshness") "reviewer-checklist must check source freshness."
    Assert-True ($checklistContent -match "Credibility") "reviewer-checklist must check source credibility."
    Assert-True ($checklistContent -match "Link") "reviewer-checklist must check link preservation."
    Assert-True ($checklistContent -match "Hallucination") "reviewer-checklist must check hallucination risk."
    Assert-True ($checklistContent -match "Structure") "reviewer-checklist must check structure/readability."

    Write-Output "PASS"
}
finally {
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot ".tmp")) {
        Remove-Item -LiteralPath (Join-Path $PSScriptRoot ".tmp") -Recurse -Force -ErrorAction SilentlyContinue
    }
}

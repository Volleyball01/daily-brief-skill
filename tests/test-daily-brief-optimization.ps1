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
    Assert-True ($config.reviewer.required -eq $true) "MiniMax reviewer must be required."
    Assert-True ($config.reviewer.agent_id -eq "minimax") "Reviewer agent_id must be minimax."
    Assert-True ($config.reviewer.model.id -eq "minimaxai/minimax-m2.7") "Reviewer model must be minimaxai/minimax-m2.7."
    Assert-True ($config.reviewer.pass_required_for_delivery -eq $true) "Reviewer PASS must be required for delivery."
    Assert-True ($config.reviewer.audit_skills.primary.name -eq "daily-brief-auditor") "Reviewer primary audit skill must be daily-brief-auditor."
    Assert-True ($config.reviewer.audit_skills.primary.path -match "daily-brief-auditor\\SKILL\.md$") "Reviewer primary audit skill path must point to daily-brief-auditor."
    Assert-True ($config.reviewer.audit_skills.source_quality.name -eq "source-quality-auditor") "Reviewer source-quality skill must be source-quality-auditor."
    Assert-True ($config.reviewer.audit_skills.source_quality.path -match "source-quality-auditor\\SKILL\.md$") "Reviewer source-quality skill path must point to source-quality-auditor."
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
    foreach ($phase in @("A. 初始化", "B. 采集与写作", "C. 校验与 MiniMax 交叉审查", "D. 故障报告流程", "E. 发送", "F. 运行摘要")) {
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
    Assert-True ($prompt -match 'subagent\(agent="minimax"\)') "Prompt must require the MiniMax reviewer subagent."
    Assert-True ($prompt -match 'validator `PASS` \+ MiniMax reviewer `PASS`') "Prompt must require both validator and MiniMax PASS before sending."
    Assert-True ($prompt -match "最多重试 3 次") "Prompt must retry unavailable MiniMax reviewer up to three times."
    Assert-True ($prompt -match "重新提交 MiniMax reviewer 2 次") "Prompt must cap MiniMax FIX rounds at two."
    Assert-True ($prompt -match "不发送正式早间简报") "Prompt must block formal delivery on reviewer failure."
    Assert-True ($prompt -match "reviewer\.audit_skills") "Prompt must pass configured reviewer audit skills to MiniMax."
    Assert-True ($prompt -match "daily-brief-auditor") "Prompt must require the daily-brief-auditor skill."
    Assert-True ($prompt -match "source-quality-auditor") "Prompt must require the source-quality-auditor skill."
    Assert-True ($prompt -match "claim-source alignment") "Prompt must require source-quality claim-source checks."
    Assert-True ($prompt -match "无 P0/P1") "Prompt must map source-quality severity into PASS/FIX/FAIL."
    Assert-True ($prompt -match "--subject <subject> --body-file <output_file> --markdown") "Prompt must define the email argument contract."
    Assert-True ($prompt -match "-ExpectedDate <yyyy-MM-dd>") "Prompt must define the validator ExpectedDate contract."
    Assert-True ($prompt -notmatch "reviewer 不可用时按同一合同严格自检一次") "Prompt must not allow self-review fallback delivery."
    Assert-True ($prompt -match "不得额外生成运行报告 md.*审查报告 md") "Prompt must prohibit extra artifacts on success path."
    Assert-True ($prompt -notmatch "每次运行结束报告必须包含") "Prompt must not require a run report for every run."
    Assert-True ($prompt -match "仅在手动运行.*dry-run") "Prompt must limit run summary to manual/dry-run/debug/failure."
    Assert-True ($prompt -match "正式简报未通过自动发送门禁") "Prompt must use the new failure email body."
    Assert-True ($prompt -match "以故障报告 md 作为 body-file") "Prompt must use failure report as email body."
    Assert-True ($prompt -notmatch "草稿文件路径") "Prompt must not require draft path in failure report."
    Assert-True ($prompt -match "不得将运行摘要写入本地 output 目录") "Prompt must forbid writing run summary to output dir."
    Assert-True ($prompt -match "\.tmp-") "Prompt must define .tmp- prefix for temporary drafts."
    Assert-True ($prompt -notmatch "output 目录只保留") "Prompt must not imply the whole output directory should contain only today's artifact."
    Assert-True ($prompt -match "当天本次运行最终只产生一个") "Prompt must scope single-artifact rules to the current run."
    Assert-True ($prompt -match "不得删除、归档、重命名或修改其他日期的旧简报") "Prompt must protect briefs from other dates."
    Assert-True ($prompt -match "任一正式发送门禁失败") "Prompt must cover all formal delivery gate failures."
    Assert-True ($prompt -match "validator 修复一次后仍未通过") "Prompt must cover unresolved validator failure."
    Assert-True ($prompt -match 'MiniMax reviewer 不可用/超时/失败/非 `PASS`') "Prompt must cover reviewer unavailable/timed out/failed/not PASS."
    Assert-True ($prompt -match '多次 `FIX` 后仍未 `PASS`') "Prompt must cover repeated FIX without PASS."
    Assert-True ($prompt -match "故障报告本身也保存失败") "Prompt must block formal delivery when failure report saving fails."

    $skill = Get-Content -LiteralPath $skillPath -Raw -Encoding UTF8
    Assert-True ($skill -match "war") "Skill must identify war as high-risk news."
    Assert-True ($skill -match "public health") "Skill must identify major public-health events as high-risk news."
    Assert-True ($skill -match "reopen the corresponding source") "Skill must require reviewer source reopening for high-risk news."
    Assert-True ($skill -match "## Deep Reading") "Skill must define Deep Reading independently from News."
    Assert-True ($skill -match "今日暂无合适的深度阅读推荐") "Skill must allow an explicit no-recommendation result."
    Assert-True ($skill -match 'subagent\(agent="minimax"\)') "Skill must require the MiniMax reviewer subagent."
    Assert-True ($skill -match "daily-brief-auditor") "Skill must require the daily-brief-auditor skill for MiniMax."
    Assert-True ($skill -match "source-quality-auditor") "Skill must require the source-quality-auditor skill for MiniMax."
    Assert-True ($skill -match "claim-source alignment") "Skill must include source-quality auditor priorities."
    Assert-True ($skill -match "Map source-quality severity") "Skill must map source-quality severity into delivery gates."
    Assert-True ($skill -match 'Formal delivery requires both validator `PASS` and MiniMax reviewer `PASS`') "Skill must require both review gates."
    Assert-True ($skill -notmatch "Reviewer unavailable: perform one strict self-review") "Skill must not allow reviewer-unavailable self-review delivery."
    Assert-True ($skill -notmatch "output directory must contain only the") "Skill must not imply the whole output directory should contain only today's artifact."
    Assert-True ($skill -match "For the current run/date") "Skill must scope the single-artifact rule to the current run/date."
    Assert-True ($skill -match "Do not delete, archive, rename, or modify briefs or reports from other dates") "Skill must protect briefs and reports from other dates."
    Assert-True ($skill -match "When any delivery gate blocks formal delivery") "Skill must cover every formal delivery gate failure."
    Assert-True ($skill -match "unresolved validator failure") "Skill must include unresolved validator failure."
    Assert-True ($skill -match "reviewer unavailable") "Skill must include reviewer unavailable."
    Assert-True ($skill -match "repeated FIX without PASS") "Skill must include repeated FIX without PASS."
    Assert-True ($skill -notmatch "Every run report must state") "Skill must not require a run report for every run."
    Assert-True ($skill -match "only when running manually, in dry-run or debug mode") "Skill must limit run summary to manual/dry-run/debug/failure."
    Assert-True ($skill -match "正式简报未通过自动发送门禁") "Skill must use the new failure email body."
    Assert-True ($skill -notmatch "draft path") "Skill must not require draft path in failure report."
    Assert-True ($skill -match "\.tmp-") "Skill must define .tmp- prefix for temporary drafts."

    $callGuide = Get-Content -LiteralPath $callGuidePath -Raw -Encoding UTF8
    Assert-True ($callGuide -match "-ExpectedDate") "Call guide must use -ExpectedDate."
    Assert-True ($callGuide -notmatch "\s-Date\s") "Call guide must not use -Date."
    Assert-True ($callGuide -match "--subject") "Call guide must use --subject."
    Assert-True ($callGuide -match "--body-file") "Call guide must use --body-file."
    Assert-True ($callGuide -match "--markdown") "Call guide must use --markdown."
    Assert-True ($callGuide -notmatch "(?<!-)-Subject") "Call guide must not use single-dash -Subject."
    Assert-True ($callGuide -match "daily-brief-auditor") "Call guide must mention the daily-brief auditor skill."
    Assert-True ($callGuide -match "source-quality-auditor") "Call guide must mention the source-quality auditor skill."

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

    Write-Output "PASS"
}
finally {
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot ".tmp")) {
        Remove-Item -LiteralPath (Join-Path $PSScriptRoot ".tmp") -Recurse -Force
    }
}

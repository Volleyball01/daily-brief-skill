param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$skillPath = Join-Path $repoRoot "SKILL.md"
$configPath = Join-Path $repoRoot "config\daily-brief.config.json"
$promptPath = Join-Path $repoRoot "prompt\prompt.md"
$templatePath = Join-Path $repoRoot "templates\daily-brief.md"
$validatorPath = Join-Path $repoRoot "scripts\validate-daily-brief.ps1"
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
    Assert-True ($config.news.candidate_limit -eq 8) "news.candidate_limit must cap search effort at 8."

    $template = Get-Content -LiteralPath $templatePath -Raw -Encoding UTF8
    $templateNewsItems = [regex]::Matches($template, "(?m)^\d+\.\s+\*\*标题\*\*").Count
    $templateSourceItems = [regex]::Matches($template, "(?m)^\d+\.\s+来源标题：；正文依据：").Count
    Assert-True ($templateNewsItems -eq 1) "Template must contain exactly one news example."
    Assert-True ($templateSourceItems -eq 1) "Template must contain exactly one news-source example."
    Assert-True ($template -notmatch "<!--|-->") "Template must not contain HTML comments."

    $prompt = Get-Content -LiteralPath $promptPath -Raw -Encoding UTF8
    foreach ($phase in @("A. 初始化", "B. 采集与写作", "C. 校验与修复", "D. 发送")) {
        Assert-True ($prompt -match [regex]::Escape($phase)) "Prompt is missing phase: $phase"
    }
    Assert-True ($prompt -match "news\.candidate_limit") "Prompt must reference news.candidate_limit instead of hardcoding the candidate budget."
    Assert-True ($prompt -match "news\.count_target") "Prompt must reference news.count_target for the search stop rule."
    Assert-True ($prompt -notmatch "最多考察 8 个候选") "Prompt must not hardcode the current candidate limit."
    Assert-True ($prompt -notmatch "少于配置中的 count_min") "Prompt must not override count_min semantics."
    Assert-True ($prompt -match "HTML 注释") "Prompt must require removal of template HTML comments."
    Assert-True ($prompt -match "战争、灾害、重大政治事件、重大外交冲突、金融市场剧烈波动、公共安全事件、重大公共卫生事件") "Prompt must enumerate high-risk news categories."
    Assert-True ($prompt -match "必须重新打开对应来源页面复核") "Prompt must require reviewer source reopening for high-risk news."

    $skill = Get-Content -LiteralPath $skillPath -Raw -Encoding UTF8
    Assert-True ($skill -match "war") "Skill must identify war as high-risk news."
    Assert-True ($skill -match "public health") "Skill must identify major public-health events as high-risk news."
    Assert-True ($skill -match "must reopen") "Skill must require reviewer source reopening for high-risk news."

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

<!-- 不应出现在正式简报中的模板注释 -->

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
"@
    [System.IO.File]::WriteAllText($fixturePath, $fixture, [System.Text.UTF8Encoding]::new($false))

    $validatorOutput = & $validatorPath -FilePath $fixturePath -ExpectedDate "2026-06-05" 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "Validator must accept one verified news item."
    Assert-True (($validatorOutput -join "`n") -notmatch "新闻条目少于 3 条") "Validator must not warn about an allowed low news count."
    Assert-True (($validatorOutput -join "`n") -match "WARNINGS") "HTML comment residue must produce a warning."
    Assert-True (($validatorOutput -join "`n") -match "HTML 注释") "HTML comment warning must explain the residue."
    Assert-True (($validatorOutput -join "`n") -notmatch "^FAIL") "HTML comment residue must not become an error."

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
"@
    [System.IO.File]::WriteAllText($noNewsFixturePath, $noNewsFixture, [System.Text.UTF8Encoding]::new($false))

    $noNewsOutput = & $validatorPath -FilePath $noNewsFixturePath -ExpectedDate "2026-06-06" 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "Validator must accept an explicit no-reliable-news message."
    Assert-True (($noNewsOutput -join "`n") -match "^PASS") "No-news fixture must pass deterministic validation."

    Write-Output "PASS"
}
finally {
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot ".tmp")) {
        Remove-Item -LiteralPath (Join-Path $PSScriptRoot ".tmp") -Recurse -Force
    }
}

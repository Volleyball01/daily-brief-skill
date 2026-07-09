param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$validatorPath = Join-Path $repoRoot "scripts\validate-daily-brief.ps1"

$testRoot = Join-Path $PSScriptRoot ".tmp\validator-guard"
$fixtureRoot = Join-Path $testRoot "2026-07"

function Invoke-ValidatorForTest {
    param(
        [string]$FilePath,
        [string]$ExpectedDate
    )

    $output = & pwsh -NoProfile -File $validatorPath -FilePath $FilePath -ExpectedDate $ExpectedDate 2>&1
    $exitCode = $LASTEXITCODE

    return [PSCustomObject]@{
        ExitCode = $exitCode
        Output = ($output -join "`n")
    }
}

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw "FAIL: $Message"
    }
}

# Base valid fixture that should PASS all standard checks
# Uses a date far enough in the past (2026-07-09) so the test name works
# with the year/month folder structure.
$validBrief = @"
# 2026年07月09日（星期四）早间简报

## 🌤 今日天气 — 大阪·八尾

- 天气：晴
- 气温：最高 32℃ / 最低 25℃
- 降水概率：10%
- 带伞建议：无需带伞
- 预警/注意报：无

## 📰 今日要闻

1. **测试新闻** — 来自来源正文。[来源](https://example.com/news-source)

## 📖 今日值得读

- **一篇测试文章**
  - 类型：分析
  - 推荐理由：测试数据。
  - 适合用途：测试。
  - 来源：[Example](https://example.com/deep-reading)

## 💬 今日寄语

今天天气不错，适合出去走走。

## 🔍 自检

**天气来源：**
- 测试天气来源。

**新闻来源：**
1. 来源标题：测试新闻；正文依据：来源支持。

**深度阅读来源：**
1. 来源标题：测试文章；推荐依据：数据支持。
"@

try {
    New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null

    # ============================================================
    # Case A: Public body internal process noise → FAIL
    # ============================================================
    Write-Output "[Case A] Public body internal process noise should FAIL..."

    $caseA = $validBrief.Replace('- 预警/注意报：无', '- 预警/注意报：无发布中（JMA页面JS渲染受限，经其他网站交叉核验）')
    $caseAPath = Join-Path $fixtureRoot "2026-07-09-早间简报.md"
    [System.IO.File]::WriteAllText($caseAPath, $caseA, [System.Text.UTF8Encoding]::new($false))

    $result = Invoke-ValidatorForTest -FilePath $caseAPath -ExpectedDate "2026-07-09"
    $caseAExitCode = $result.ExitCode
    $caseAOutputText = $result.Output

    Assert-True ($caseAExitCode -ne 0) "[Case A] Validator should exit non-zero for internal noise in public body."
    Assert-True ($caseAOutputText -match "^FAIL") "[Case A] Validator output should start with FAIL."
    Assert-True ($caseAOutputText -match "JS渲染") "[Case A] FAIL reason should mention JS渲染."

    Write-Output "  PASS"

    # ============================================================
    # Case B: Motto contains Japanese kana → FAIL
    # ============================================================
    Write-Output "[Case B] Motto with Japanese kana should FAIL..."

    $caseB = $validBrief.Replace('今天天气不错，适合出去走走。', '近畿昨日梅雨明け，今天正式入暑。')
    $caseBPath = Join-Path $fixtureRoot "2026-07-09-早间简报.md"
    [System.IO.File]::WriteAllText($caseBPath, $caseB, [System.Text.UTF8Encoding]::new($false))

    $result = Invoke-ValidatorForTest -FilePath $caseBPath -ExpectedDate "2026-07-09"
    $caseBExitCode = $result.ExitCode
    $caseBOutputText = $result.Output

    Assert-True ($caseBExitCode -ne 0) "[Case B] Validator should exit non-zero for kana in motto."
    Assert-True ($caseBOutputText -match "^FAIL") "[Case B] Validator output should start with FAIL."
    Assert-True ($caseBOutputText -match "假名") "[Case B] FAIL reason should mention 假名."

    Write-Output "  PASS"

    # ============================================================
    # Case C: Motto contains long English fragment → FAIL
    # ============================================================
    Write-Output "[Case C] Motto with long English fragment should FAIL..."

    $caseC = $validBrief.Replace('今天天气不错，适合出去走走。', 'Today is a very hot day, so please remember to drink water and take care of yourself.')
    $caseCPath = Join-Path $fixtureRoot "2026-07-09-早间简报.md"
    [System.IO.File]::WriteAllText($caseCPath, $caseC, [System.Text.UTF8Encoding]::new($false))

    $result = Invoke-ValidatorForTest -FilePath $caseCPath -ExpectedDate "2026-07-09"
    $caseCExitCode = $result.ExitCode
    $caseCOutputText = $result.Output

    Assert-True ($caseCExitCode -ne 0) "[Case C] Validator should exit non-zero for long English in motto."
    Assert-True ($caseCOutputText -match "^FAIL") "[Case C] Validator output should start with FAIL."
    Assert-True ($caseCOutputText -match "英文") "[Case C] FAIL reason should mention 英文."

    Write-Output "  PASS"

    # ============================================================
    # Case D: Template rule leak in public body → FAIL
    # ============================================================
    Write-Output "[Case D] Template rule leak in public body should FAIL..."

    $caseD = $validBrief.Replace('- 预警/注意报：无', '- 预警/注意报：（规则：只写预警内容或"无"。不解释数据来源、采集过程、JS渲染等技术细节。）')
    $caseDPath = Join-Path $fixtureRoot "2026-07-09-早间简报.md"
    [System.IO.File]::WriteAllText($caseDPath, $caseD, [System.Text.UTF8Encoding]::new($false))

    $result = Invoke-ValidatorForTest -FilePath $caseDPath -ExpectedDate "2026-07-09"
    $caseDExitCode = $result.ExitCode
    $caseDOutputText = $result.Output

    Assert-True ($caseDExitCode -ne 0) "[Case D] Validator should exit non-zero for template rule leak."
    Assert-True ($caseDOutputText -match "^FAIL") "[Case D] Validator output should start with FAIL."
    Assert-True ($caseDOutputText -match "规则") "[Case D] FAIL reason should mention 规则."

    Write-Output "  PASS"

    # ============================================================
    # Case E: Normal Chinese brief → PASS
    # ============================================================
    Write-Output "[Case E] Normal Chinese brief should PASS..."

    $caseEPath = Join-Path $fixtureRoot "2026-07-09-早间简报.md"
    [System.IO.File]::WriteAllText($caseEPath, $validBrief, [System.Text.UTF8Encoding]::new($false))

    $result = Invoke-ValidatorForTest -FilePath $caseEPath -ExpectedDate "2026-07-09"
    $caseEExitCode = $result.ExitCode
    $caseEOutputText = $result.Output

    Assert-True ($caseEExitCode -eq 0) "[Case E] Validator should exit 0 for a clean brief."
    Assert-True ($caseEOutputText -match "^PASS") "[Case E] Validator output should start with PASS."

    Write-Output "  PASS"

    # ============================================================
    # Summary
    # ============================================================
    Write-Output ""
    Write-Output "All 5 expression-quality-guard tests PASS."
    Write-Output "PASS"
}
finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

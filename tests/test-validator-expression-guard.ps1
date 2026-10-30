param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$validatorPath = Join-Path $repoRoot "scripts\validate-daily-brief.ps1"

$testRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-validator-guard-" + [guid]::NewGuid().ToString("N"))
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

## 🌤 今日天气

### 大阪·八尾

- 天气：晴
- 气温：最高 32℃ / 最低 25℃
- 降水概率：10%
- 带伞建议：无需带伞
- 预警/注意报：无
- 来源：[测试天气来源](https://example.com/weather)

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
    # Case B: the motto kana check is switched off ($enforceMottoKanaCheck = $false
    # in validate-daily-brief.ps1), so kaomoji with kana-range characters pass.
    # If the check is turned back on, flip this case to expect FAIL / 假名 again.
    # ============================================================
    Write-Output "[Case B] Motto with a kaomoji (kana-range characters) should PASS while the kana check is off..."

    $caseB = $validBrief.Replace('今天天气不错，适合出去走走。', '今天天气不错，适合出去走走。ヽ(・ω・)ノ')
    $caseBPath = Join-Path $fixtureRoot "2026-07-09-早间简报.md"
    [System.IO.File]::WriteAllText($caseBPath, $caseB, [System.Text.UTF8Encoding]::new($false))

    $result = Invoke-ValidatorForTest -FilePath $caseBPath -ExpectedDate "2026-07-09"
    $caseBExitCode = $result.ExitCode
    $caseBOutputText = $result.Output

    Assert-True ($caseBExitCode -eq 0) "[Case B] A kaomoji in the motto must not fail validation while the kana check is off. Output: $caseBOutputText"
    Assert-True ($caseBOutputText -notmatch "假名") "[Case B] No 假名 error while the kana check is off."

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
    # Case F: Valid dual-location brief (2 ### blocks, each with
    #         its own named Markdown source) → PASS
    # ============================================================
    Write-Output "[Case F] Dual-location brief with per-block sources should PASS..."

    $dualLocationBlock = @"
### 上海·浦东

- 天气：晴转多云
- 气温：最高 35℃ / 最低 27℃
- 降水概率：午后 30%
- 带伞建议：午后出门建议带伞
- 预警/注意报：高温黄色预警
- 来源：[中国天气网](https://example.com/weather-shanghai)

### 杭州·西兴

- 天气：多云
- 气温：最高 34℃ / 最低 26℃
- 降水概率：10%
- 带伞建议：无需带伞
- 预警/注意报：无
- 来源：[中国天气网](https://example.com/weather-hangzhou)

## 📰 今日要闻
"@
    # \r?\n: here-strings follow the checkout's line endings (CRLF under autocrlf).
    $caseF = $validBrief -replace "(?ms)^### 大阪·八尾.*?\r?\n\r?\n(?=## 📰)", $dualLocationBlock
    Assert-True (($caseF -match "(?m)^### 上海·浦东") -and ($caseF -match "(?m)^### 杭州·西兴")) "[Case F] Fixture setup: dual-location blocks were not substituted."
    $caseFPath = Join-Path $fixtureRoot "2026-07-09-早间简报.md"
    [System.IO.File]::WriteAllText($caseFPath, $caseF, [System.Text.UTF8Encoding]::new($false))

    $result = Invoke-ValidatorForTest -FilePath $caseFPath -ExpectedDate "2026-07-09"
    $caseFExitCode = $result.ExitCode
    $caseFOutputText = $result.Output

    Assert-True ($caseFExitCode -eq 0) "[Case F] Validator should exit 0 for a valid dual-location brief."
    Assert-True ($caseFOutputText -match "^PASS") "[Case F] Validator output should start with PASS."

    Write-Output "  PASS"

    # ============================================================
    # Case G: Second location block missing its own source must FAIL,
    #         even if a weather source exists in the self-check
    #         appendix (no downgrade bypass)
    # ============================================================
    Write-Output "[Case G] Second location block without source should FAIL (self-check must not downgrade)..."

    $caseG = $caseF -replace "(?m)^- 来源：\[中国天气网\]\(https://example\.com/weather-hangzhou\)\s*$", ""
    Assert-True ($caseG -notmatch "weather-hangzhou") "[Case G] Fixture setup: Hangzhou block source line was not removed."
    $caseG += @"

## 🔍 自检

**天气来源：**
1. [中国天气网](https://example.com/weather-hangzhou)｜支持事实：天气/气温｜YES
"@
    $caseGPath = Join-Path $fixtureRoot "2026-07-09-早间简报.md"
    [System.IO.File]::WriteAllText($caseGPath, $caseG, [System.Text.UTF8Encoding]::new($false))

    $result = Invoke-ValidatorForTest -FilePath $caseGPath -ExpectedDate "2026-07-09"
    $caseGExitCode = $result.ExitCode
    $caseGOutputText = $result.Output

    Assert-True ($caseGExitCode -ne 0) "[Case G] Validator should exit non-zero when a ### block lacks its own source."
    Assert-True ($caseGOutputText -match "^FAIL") "[Case G] Validator output should start with FAIL."
    Assert-True ($caseGOutputText -match "杭州·西兴") "[Case G] FAIL reason should name the offending block."

    Write-Output "  PASS"

    # ============================================================
    # Summary
    # ============================================================
    Write-Output ""
    Write-Output "All 7 expression-quality-guard tests PASS."
    Write-Output "PASS"
}
finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

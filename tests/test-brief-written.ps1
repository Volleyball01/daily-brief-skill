param(
    [switch]$KeepTemp
)

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$postWriteScript = Join-Path $repoRoot "scripts\test-brief-written.ps1"

$tempRoot = Join-Path $PSScriptRoot ".tmp"
if (Test-Path -LiteralPath $tempRoot) {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

$allPassed = $true

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        Write-Output "FAIL: $Message"
        $script:allPassed = $false
    }
}

function Assert-ExitCode {
    param([string[]]$Output, [int]$ExpectedCode)
    if ($global:LASTEXITCODE -ne $ExpectedCode) {
        Write-Output "FAIL: Expected exit code $ExpectedCode, got $global:LASTEXITCODE for: $($Output -join ' ')"
        $script:allPassed = $false
    }
}

# Create a valid fixture brief
$validFixture = @"
# 2026年07月07日（星期二）早间简报

## 🌤 今日天气 — 大阪·八尾

- 天气：晴
- 气温：最高 31℃ / 最低 22℃
- 降水概率：上午 10%，下午 20%
- 带伞建议：无需带伞
- 预警/注意报：无

## 📰 今日要闻

1. **测试新闻** — 摘要。[来源](https://example.com/news)

## 📖 今日值得读

- **一篇值得阅读的政策分析**
  - 类型：政策分析
  - 推荐理由：用可靠调查数据解释一项长期社会变化。
  - 适合用途：公共政策与科技社会影响学习。
  - 来源：[Pew Research Center](https://example.com/deep-reading)

## 💬 今日寄语

把注意力留给今天真正重要的一件事。

## 🔍 自检

**天气来源：**
1. 来源名｜URL｜支持事实：天气/气温/降水/警报｜YES

**新闻来源：**
1. 来源名｜URL｜支持事实：一句话｜YES
"@

$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)

# ================================================================
# Case 1: Valid fixture passes
# ================================================================
Write-Output "=== Case 1: Valid fixture passes ==="
$validFile = Join-Path $tempRoot "valid.md"
[System.IO.File]::WriteAllText($validFile, $validFixture, $Utf8NoBom)
$output1 = & $postWriteScript -FilePath $validFile -ExpectedDate "2026-07-07" 2>&1
Assert-ExitCode $output1 0
Assert-True (($output1 -join "`n") -match "^PASS") "Case 1: must output PASS"

# ================================================================
# Case 2: Missing file fails
# ================================================================
Write-Output "=== Case 2: Missing file fails ==="
$missingFile = Join-Path $tempRoot "nonexistent.md"
$output2 = & $postWriteScript -FilePath $missingFile -ExpectedDate "2026-07-07" 2>&1
Assert-ExitCode $output2 1

# ================================================================
# Case 3: Empty file fails
# ================================================================
Write-Output "=== Case 3: Empty file fails ==="
$emptyFile = Join-Path $tempRoot "empty.md"
[System.IO.File]::WriteAllText($emptyFile, "", $Utf8NoBom)
$output3 = & $postWriteScript -FilePath $emptyFile -ExpectedDate "2026-07-07" 2>&1
Assert-ExitCode $output3 1

# ================================================================
# Case 4: File with placeholders fails
# ================================================================
Write-Output "=== Case 4: Placeholder file fails ==="
$placeholderFixture = $validFixture -replace "最高 31℃", "最高 X℃"
$placeholderFile = Join-Path $tempRoot "placeholder.md"
[System.IO.File]::WriteAllText($placeholderFile, $placeholderFixture, $Utf8NoBom)
$output4 = & $postWriteScript -FilePath $placeholderFile -ExpectedDate "2026-07-07" 2>&1
Assert-ExitCode $output4 1
Assert-True (($output4 -join "`n") -match "最高 X℃") "Case 4: must detect placeholder: 最高 X℃"

# ================================================================
# Case 5: Missing required section fails
# ================================================================
Write-Output "=== Case 5: Missing self-check section fails ==="
$noSelfCheck = $validFixture -replace "(?ms)^## 🔍 自检\s*\n.*$", ""
$noSelfCheckFile = Join-Path $tempRoot "no-selfcheck.md"
[System.IO.File]::WriteAllText($noSelfCheckFile, $noSelfCheck, $Utf8NoBom)
$output5 = & $postWriteScript -FilePath $noSelfCheckFile -ExpectedDate "2026-07-07" 2>&1
Assert-ExitCode $output5 1
Assert-True (($output5 -join "`n") -match "自检") "Case 5: must mention missing self-check section"

# ================================================================
# Case 6: Wrong date fails
# ================================================================
Write-Output "=== Case 6: Wrong date fails ==="
$wrongDateFile = Join-Path $tempRoot "wrong-date.md"
$wrongDateFixture = $validFixture -replace "2026年07月07日", "2026年07月08日"
[System.IO.File]::WriteAllText($wrongDateFile, $wrongDateFixture, $Utf8NoBom)
$output6 = & $postWriteScript -FilePath $wrongDateFile -ExpectedDate "2026-07-07" 2>&1
Assert-ExitCode $output6 1
Assert-True (($output6 -join "`n") -match "日期|date") "Case 6: must mention date mismatch"

# ================================================================
# Summary
# ================================================================
if ($allPassed) {
    Write-Output "PASS"
    exit 0
}
else {
    Write-Output "FAIL"
    exit 1
}

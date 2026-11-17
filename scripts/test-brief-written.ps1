<#
.SYNOPSIS
  Fast post-write verification for daily brief files.

.DESCRIPTION
  A cheap deterministic check immediately after the model writes the brief,
  before the full validator runs. Checks file existence, size, date, required
  sections, and absence of template placeholders.

  This is NOT a replacement for validate-daily-brief.ps1.

.PARAMETER FilePath
  Path to the Markdown daily brief file.

.PARAMETER ExpectedDate
  Expected date in yyyy-MM-dd format.

.PARAMETER MinBytes
  Minimum file size in bytes (default: 500).

.EXAMPLE
  .\test-brief-written.ps1 -FilePath "D:\...\2026-07-07-早间简报.md" -ExpectedDate "2026-07-07"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$FilePath,

    [Parameter(Mandatory = $true)]
    [string]$ExpectedDate,

    [Parameter(Mandatory = $false)]
    [int]$MinBytes = 500
)

$ErrorActionPreference = "Stop"

$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$OutputEncoding = $Utf8NoBom

$errors = New-Object System.Collections.Generic.List[string]

function Add-Error {
    param([string]$Message)
    $errors.Add($Message) | Out-Null
}

# 1. File existence
if (-not (Test-Path -LiteralPath $FilePath)) {
    Add-Error "File does not exist: $FilePath"
    Write-Output "FAIL"
    $errors | ForEach-Object { Write-Output "- $_" }
    exit 1
}

$item = Get-Item -LiteralPath $FilePath

# 2. File size
if ($item.Length -eq 0) {
    Add-Error "File is empty: $FilePath"
}

if ($item.Length -lt $MinBytes) {
    Add-Error "File size ($($item.Length) bytes) is less than minimum ($MinBytes bytes)"
}

# 3. Read as UTF-8
try {
    $content = Get-Content -LiteralPath $FilePath -Raw -Encoding UTF8
}
catch {
    Add-Error "Cannot read file as UTF-8: $($_.Exception.Message)"
    $content = ""
}

if ([string]::IsNullOrWhiteSpace($content)) {
    Add-Error "File content is empty or whitespace only"
}

$contentNormalized = $content -replace "`r`n", "`n" -replace "`r", "`n"
$lines = $contentNormalized -split "`n"

# Remove BOM from first line
if ($lines.Count -gt 0) {
    $lines[0] = $lines[0] -replace "^\uFEFF", ""
}

# 4. First line must be H1
if ($lines.Count -eq 0 -or -not ($lines[0] -match "^#\s+")) {
    Add-Error "First line must be a level-1 heading (#)"
}

# 5. Title date matches expected date
$expectedChinesePadded = $null
$expectedChineseCompact = $null
try {
    $dateObj = [datetime]::ParseExact($ExpectedDate, "yyyy-MM-dd", $null)
    $expectedChinesePadded = $dateObj.ToString("yyyy年MM月dd日")
    $expectedChineseCompact = "{0}年{1}月{2}日" -f $dateObj.Year, $dateObj.Month, $dateObj.Day
}
catch {
    Add-Error "Invalid ExpectedDate format: $ExpectedDate"
}

$titleLine = if ($lines.Count -gt 0) { $lines[0].Trim() } else { "" }
$dateOk = ($titleLine -match [regex]::Escape($expectedChinesePadded)) -or
          ($titleLine -match [regex]::Escape($expectedChineseCompact))
if (-not $dateOk) {
    Add-Error "Title does not contain expected date. Expected: $expectedChinesePadded or $expectedChineseCompact"
}

# 6. Required sections
$requiredSections = @(
    "## .*(今日户外环境|今日天气)",
    "## 📰 今日要闻",
    "## 📖 今日值得读",
    "## 💬 今日寄语"
)

foreach ($pattern in $requiredSections) {
    if ($contentNormalized -notmatch "(?m)$pattern") {
        Add-Error "Missing required section matching: $pattern"
    }
}

# 7. Weather source must be visible as a named Markdown link.
$weatherSectionMatch = [regex]::Match(
    $contentNormalized,
    "(?ms)^##\s+.*(?:今日户外环境|今日天气)[^\n]*\n(?<body>.*?)(?=^##\s|\z)"
)
$weatherContent = if ($weatherSectionMatch.Success) { $weatherSectionMatch.Groups["body"].Value } else { "" }
$weatherSourcePattern = "(?m)^-\s+来源：\s*\[[^\]]+\]\(https?://[^)]+\)(?:\s*·\s*\[[^\]]+\]\(https?://[^)]+\))*\s*$"
if ($weatherContent -notmatch $weatherSourcePattern) {
    Add-Error "Weather section must include a named Markdown source link: - 来源：[来源名](URL)"
}

# 8. Template placeholders must not remain
$placeholderPatterns = @(
    "YYYY年MM月DD日",
    "星期X",
    "{{weather_icon}}",
    "最高 X℃",
    "最低 X℃",
    "[来源](链接)",
    "**推荐标题**"
)

foreach ($pattern in $placeholderPatterns) {
    if ($contentNormalized -match [regex]::Escape($pattern)) {
        Add-Error "Template placeholder still present: $pattern"
    }
}

# Output result
if ($errors.Count -eq 0) {
    Write-Output "PASS"
    exit 0
}
else {
    Write-Output "FAIL"
    $errors | ForEach-Object { Write-Output "- $_" }
    exit 1
}

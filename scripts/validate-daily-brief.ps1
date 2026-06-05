<#
.SYNOPSIS
  Validate a daily brief Markdown file.

.DESCRIPTION
  This script performs deterministic format and basic content checks for a daily morning brief.
  It is designed to be used by an agent or a subagent before sending the brief by email.

.PARAMETER FilePath
  Path to the Markdown daily brief file.

.PARAMETER ExpectedDate
  Expected date in yyyy-MM-dd format. If omitted, the script uses today's date in Asia/Tokyo.

.PARAMETER TimeZone
  Timezone ID. Default: Tokyo Standard Time.

.EXAMPLE
  .\validate-daily-brief.ps1 -FilePath "<data_root>\2026-06\2026-06-02-早间简报.md"

.EXAMPLE
  .\validate-daily-brief.ps1 -FilePath "D:\...\2026-06-02-早间简报.md" -ExpectedDate "2026-06-02"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$FilePath,

    [Parameter(Mandatory = $false)]
    [string]$ExpectedDate,

    [Parameter(Mandatory = $false)]
    [string]$TimeZone = "Tokyo Standard Time"
)

$ErrorActionPreference = "Stop"

function Resolve-TimeZoneId {
    param([string]$TimeZoneId)
    switch ($TimeZoneId) {
        "Asia/Tokyo" { return "Tokyo Standard Time" }
        "JST" { return "Tokyo Standard Time" }
        default { return $TimeZoneId }
    }
}

$TimeZone = Resolve-TimeZoneId -TimeZoneId $TimeZone

$errors = New-Object System.Collections.Generic.List[string]
$warnings = New-Object System.Collections.Generic.List[string]

function Add-Error {
    param([string]$Message)
    $errors.Add($Message) | Out-Null
}

function Add-Warning {
    param([string]$Message)
    $warnings.Add($Message) | Out-Null
}

function Get-JapaneseWeekday {
    param([datetime]$Date)

    switch ($Date.DayOfWeek) {
        "Sunday"    { return "日" }
        "Monday"    { return "一" }
        "Tuesday"   { return "二" }
        "Wednesday" { return "三" }
        "Thursday"  { return "四" }
        "Friday"    { return "五" }
        "Saturday"  { return "六" }
        default     { return "" }
    }
}

function Get-JstToday {
    param([string]$TimeZoneId)

    try {
        $tz = [System.TimeZoneInfo]::FindSystemTimeZoneById($TimeZoneId)
        return [System.TimeZoneInfo]::ConvertTimeFromUtc([DateTime]::UtcNow, $tz).Date
    }
    catch {
        Add-Warning "无法使用时区 '$TimeZoneId'，改用本机当前日期。"
        return (Get-Date).Date
    }
}

# 1. Resolve expected date
if ([string]::IsNullOrWhiteSpace($ExpectedDate)) {
    $expectedDateObj = Get-JstToday -TimeZoneId $TimeZone
    $ExpectedDate = $expectedDateObj.ToString("yyyy-MM-dd")
}
else {
    try {
        $expectedDateObj = [datetime]::ParseExact($ExpectedDate, "yyyy-MM-dd", $null)
    }
    catch {
        Add-Error "ExpectedDate 格式错误，应为 yyyy-MM-dd，例如 2026-06-02。当前值：$ExpectedDate"
        $expectedDateObj = $null
    }
}

# 2. File existence
if (-not (Test-Path -LiteralPath $FilePath)) {
    Add-Error "文件不存在：$FilePath"
    Write-Output "FAIL"
    $errors | ForEach-Object { Write-Output "- $_" }
    exit 1
}

$item = Get-Item -LiteralPath $FilePath

if ($item.Length -eq 0) {
    Add-Error "文件为空：$FilePath"
}

# 3. Read file
try {
    $content = Get-Content -LiteralPath $FilePath -Raw -Encoding UTF8
}
catch {
    Add-Error "无法以 UTF-8 读取文件：$($_.Exception.Message)"
    $content = ""
}

if ([string]::IsNullOrWhiteSpace($content)) {
    Add-Error "文件内容为空或只有空白字符。"
}

# Normalize line endings
$contentNormalized = $content -replace "`r`n", "`n" -replace "`r", "`n"
$lines = $contentNormalized -split "`n"

# Remove BOM from first line if present
if ($lines.Count -gt 0) {
    $lines[0] = $lines[0] -replace "^\uFEFF", ""
}

# 4. Must start with H1
if ($lines.Count -eq 0 -or -not ($lines[0] -match "^#\s+")) {
    Add-Error "Markdown 正文必须直接从一级标题 # 开始，不能有空行、YAML frontmatter 或其他内容。"
}

# 5. No YAML frontmatter
if ($lines.Count -gt 0 -and $lines[0].Trim() -eq "---") {
    Add-Error "文件开头检测到 YAML frontmatter，日报正文不应包含 frontmatter。"
}

# 6. Title date and weekday (supports padded and compact date formats, 星期X and 周X)
$expectedTitleDateChinesePadded = $null
$expectedTitleDateChineseCompact = $null
$expectedWeekday = $null

if ($expectedDateObj -ne $null) {
    $expectedTitleDateChinesePadded = $expectedDateObj.ToString("yyyy年MM月dd日")
    $expectedTitleDateChineseCompact = "{0}年{1}月{2}日" -f $expectedDateObj.Year, $expectedDateObj.Month, $expectedDateObj.Day
    $expectedWeekday = Get-JapaneseWeekday -Date $expectedDateObj

    $titleLine = if ($lines.Count -gt 0) { $lines[0].Trim() } else { "" }

    $dateOk = ($titleLine -match [regex]::Escape($expectedTitleDateChinesePadded)) -or
              ($titleLine -match [regex]::Escape($expectedTitleDateChineseCompact))
    if (-not $dateOk) {
        Add-Error "标题日期不匹配。期望包含：$expectedTitleDateChinesePadded 或 $expectedTitleDateChineseCompact；实际标题：$titleLine"
    }

    $weekOk = ($titleLine -match "星期$expectedWeekday") -or ($titleLine -match "周$expectedWeekday")
    if (-not $weekOk) {
        Add-Error "标题星期不匹配。期望：星期$expectedWeekday 或 周$expectedWeekday；实际标题：$titleLine"
    }
}

# 7. File path date check
$fileName = [System.IO.Path]::GetFileName($FilePath)

if ($fileName -notmatch "^\d{4}-\d{2}-\d{2}-早间简报\.md$") {
    Add-Error "文件名格式错误。应为 yyyy-MM-dd-早间简报.md；实际：$fileName"
}
else {
    $fileDate = $fileName.Substring(0, 10)
    if ($fileDate -ne $ExpectedDate) {
        Add-Error "文件名日期与期望日期不一致。期望：$ExpectedDate；实际：$fileDate"
    }
}

# 8. Parent folder yyyy-MM check
$parentFolder = Split-Path -Leaf (Split-Path -Parent $FilePath)

if ($ExpectedDate -match "^(\d{4}-\d{2})-\d{2}$") {
    $expectedMonthFolder = $Matches[1]
    if ($parentFolder -ne $expectedMonthFolder) {
        Add-Warning "父目录名可能不符合 yyyy-MM。期望：$expectedMonthFolder；实际：$parentFolder"
    }
}

# 9. Required sections
$requiredSections = @(
    "## 🌤 今日天气",
    "## 📰 今日要闻",
    "## 💬 今日寄语",
    "## 🔍 自检"
)

foreach ($section in $requiredSections) {
    if ($contentNormalized -notmatch [regex]::Escape($section)) {
        Add-Error "缺少固定栏目：$section"
    }
}

# 10. Basic weather fields
$weatherFields = @(
    "- 天气：",
    "- 气温：",
    "- 降水概率：",
    "- 带伞建议：",
    "- 预警/注意报："
)

foreach ($field in $weatherFields) {
    if ($contentNormalized -notmatch [regex]::Escape($field)) {
        Add-Warning "天气栏目可能缺少字段：$field"
    }
}

# 11. News Markdown links
$linkMatches = [regex]::Matches($contentNormalized, "\[[^\]]+\]\((https?://[^)]+)\)")
$noNewsMessage = $contentNormalized -match "未能核验到.+可靠.+新闻" -or
                 $contentNormalized -match "没有.+可靠.+新闻"

if ($linkMatches.Count -lt 1 -and -not $noNewsMessage) {
    Add-Error "未检测到任何 Markdown 新闻来源链接。"
}

# Check numbered news items roughly
$newsItemMatches = [regex]::Matches($contentNormalized, "(?m)^\d+\.\s+\*\*.+?\*\*.+?\[.+?\]\(https?://.+?\)")

if ($newsItemMatches.Count -lt 1) {
    if (-not $noNewsMessage) {
        Add-Error "未检测到规范的新闻条目，也未说明本次没有可核验的可靠新闻。"
    }
}

# Detect duplicate source URLs, which usually indicate accidental link reuse.
$sourceUrls = @($linkMatches | ForEach-Object { $_.Groups[1].Value })
$duplicateUrls = @($sourceUrls | Group-Object | Where-Object { $_.Count -gt 1 })

foreach ($duplicate in $duplicateUrls) {
    Add-Warning "检测到重复来源链接，请确认是否为同一事件或误用链接：$($duplicate.Name)"
}

# 12. Verification section quality
if ($contentNormalized -match "## 🔍 自检") {
    if ($contentNormalized -notmatch "天气来源") {
        Add-Warning "自检部分未检测到“天气来源”。"
    }

    if ($contentNormalized -notmatch "新闻来源") {
        Add-Warning "自检部分未检测到“新闻来源”。"
    }

    if ($contentNormalized -match "已核验\s*$" -or $contentNormalized -match "均已核验") {
        Add-Warning "自检内容可能过于笼统，不应只写“已核验”。"
    }
}

# 13. Forbidden process / AI chatter
$forbiddenPatterns = @(
    "作为AI",
    "作为 AI",
    "我是一个AI",
    "我是一个 AI",
    "工具调用",
    "搜索过程",
    "思考过程",
    "以下是我",
    "我将",
    "我会先",
    "审稿助理返回",
    "subagent",
    "PASS",
    "FIX"
)

foreach ($pattern in $forbiddenPatterns) {
    if ($contentNormalized -match [regex]::Escape($pattern)) {
        Add-Warning "正文可能混入过程性或 AI 自我说明文字：$pattern"
    }
}

# 14. Template HTML comment residue
if ($contentNormalized -match "<!--" -or $contentNormalized -match "-->") {
    Add-Warning "正文中可能残留模板 HTML 注释，请在正式简报或邮件发送前删除。"
}

# 15. Suspicious empty placeholders
$placeholderPatterns = @(
    "**标题**",
    "[来源](链接)",
    "最高 X℃",
    "最低 X℃",
    "星期X",
    "YYYY年MM月DD日",
    "YYYY-MM-DD",
    "MM月DD日"
)

foreach ($pattern in $placeholderPatterns) {
    if ($contentNormalized -match [regex]::Escape($pattern)) {
        Add-Error "检测到未替换的模板占位符：$pattern"
    }
}

# 16. Self-check empty content checks
if ($contentNormalized -match "来源标题：\s*；") {
    Add-Warning "自检部分存在空的来源标题。"
}

if ($contentNormalized -match "(?m)正文依据：\s*$") {
    Add-Warning "自检部分存在空的正文依据。"
}

if ($contentNormalized -match "(?m)关键句或正文依据：\s*$") {
    Add-Warning "自检部分存在空的关键句或正文依据。"
}

# 17. Output result
if ($errors.Count -eq 0) {
    Write-Output "PASS"

    if ($warnings.Count -gt 0) {
        Write-Output ""
        Write-Output "WARNINGS"
        $warnings | ForEach-Object { Write-Output "- $_" }
    }

    exit 0
}
else {
    Write-Output "FAIL"
    $errors | ForEach-Object { Write-Output "- $_" }

    if ($warnings.Count -gt 0) {
        Write-Output ""
        Write-Output "WARNINGS"
        $warnings | ForEach-Object { Write-Output "- $_" }
    }

    exit 1
}

<#
.SYNOPSIS
  Validate a daily brief Markdown file.

.DESCRIPTION
  This script performs deterministic format and basic content checks for a daily morning brief.
  It is designed to be used by an agent or a subagent before sending the brief by email.

.PARAMETER FilePath
  Path to the Markdown daily brief file.

.PARAMETER ExpectedDate
  Expected date in yyyy-MM-dd format. If omitted, the script uses today's date in the configured timezone.

.PARAMETER TimeZone
  Timezone ID. Default: Tokyo Standard Time.

.EXAMPLE
  .\validate-daily-brief.ps1 -FilePath "<runtime.output.root>\2026-06\2026-06-02-早间简报.md"

.EXAMPLE
  .\validate-daily-brief.ps1 -FilePath "D:\...\2026-06-02-早间简报.md" -ExpectedDate "2026-06-02"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$FilePath,

    [Parameter(Mandatory = $false)]
    [string]$ExpectedDate,

    [Parameter(Mandatory = $false)]
    [string]$TimeZone = "Tokyo Standard Time",

    [Parameter(Mandatory = $false)]
    [string]$StatusRoot = ""
)

$ErrorActionPreference = "Stop"

# Force UTF-8 output to prevent garbled text when called from non-UTF-8 shells
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$OutputEncoding = $Utf8NoBom

function Resolve-TimeZoneId {
    param([string]$TimeZoneId)
    # IANA-style aliases for Windows timezone ids. Callers normally pass the
    # Windows id (validator_timezone_id) directly; aliases are a convenience.
    $aliasMap = @{
        "Asia/Tokyo"    = "Tokyo Standard Time"
        "Asia/Shanghai" = "China Standard Time"
        "JST"           = "Tokyo Standard Time"
    }
    if ($aliasMap.ContainsKey($TimeZoneId)) { return $aliasMap[$TimeZoneId] }
    return $TimeZoneId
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
    "## 📰 今日要闻",
    "## 📖 今日值得读",
    "## 💬 今日寄语"
)

foreach ($section in $requiredSections) {
    if ($contentNormalized -notmatch [regex]::Escape($section)) {
        Add-Error "缺少固定栏目：$section"
    }
}

if ($contentNormalized -notmatch "(?m)^##\s+.*今日天气") {
    Add-Error "缺少固定栏目：## 今日天气（可带天气图标）"
}

# 10. Weather fields and sources, per ### block (multi-location format)
$weatherFields = @(
    "- 天气：",
    "- 气温：",
    "- 降水概率：",
    "- 带伞建议：",
    "- 预警/注意报："
)

$weatherSectionMatch = [regex]::Match(
    $contentNormalized,
    "(?ms)^##\s+.*今日天气[^\n]*\n(?<body>.*?)(?=^##\s|\z)"
)
$weatherContent = if ($weatherSectionMatch.Success) { $weatherSectionMatch.Groups["body"].Value } else { "" }

$weatherBlocks = [regex]::Matches(
    $weatherContent,
    "(?ms)^###\s+(?<area>[^\n]+)\n(?<body>.*?)(?=^###\s|\z)"
)

$weatherSourcePattern = "(?m)^-\s+来源：\s*\[[^\]]+\]\(https?://[^)]+\)(?:\s*·\s*\[[^\]]+\]\(https?://[^)]+\))*\s*$"
$legacyWeatherSourcePattern = "(?ms)^## 🔍 自检.*?天气来源.*?\[[^\]]+\]\(https?://[^)]+\)"
$hasLegacyWeatherSource = $contentNormalized -match $legacyWeatherSourcePattern

# Legacy format is identified independently: the WHOLE brief uses the old
# single-location layout (no ### weather block anywhere). A document that
# contains any ### weather block is new format and is never downgraded by the
# self-check appendix: every block must carry its own named Markdown source.
$isLegacyWeatherFormat = $weatherBlocks.Count -eq 0

if ($isLegacyWeatherFormat) {
    if ($hasLegacyWeatherSource) {
        Add-Warning "已识别为历史旧版单地点天气格式（无 ### 地点 block），靠自检栏目天气来源通过；新简报请使用 ### 地点 block 格式。"
    }
    else {
        Add-Error "今日天气栏目缺少天气来源：新格式要求每个 ### 地点 block 自带命名 Markdown 来源链接（- 来源：[来源名](URL)）；历史旧格式要求自检栏目含天气来源链接。"
    }
}

foreach ($block in $weatherBlocks) {
    $blockName = $block.Groups["area"].Value.Trim()
    $blockContent = $block.Groups["body"].Value

    foreach ($field in $weatherFields) {
        if ($blockContent -notmatch [regex]::Escape($field)) {
            Add-Warning "天气栏目地点 block「$blockName」可能缺少字段：$field"
        }
    }

    if ($blockContent -notmatch $weatherSourcePattern) {
        Add-Error "天气栏目地点 block「$blockName」必须包含命名 Markdown 来源链接：- 来源：[来源名](URL)。"
    }
}

# 11. News Markdown links
$linkMatches = [regex]::Matches($contentNormalized, "\[[^\]]+\]\((https?://[^)]+)\)")
$newsSectionMatch = [regex]::Match(
    $contentNormalized,
    "(?ms)^## 📰 今日要闻[^\n]*\n(?<body>.*?)(?=^##\s|\z)"
)
$newsContent = if ($newsSectionMatch.Success) { $newsSectionMatch.Groups["body"].Value } else { "" }
$newsLinkMatches = [regex]::Matches($newsContent, "\[[^\]]+\]\((https?://[^)]+)\)")
$noNewsMessage = $contentNormalized -match "未能核验到.+可靠.+新闻" -or
                 $contentNormalized -match "没有.+可靠.+新闻"

if ($newsLinkMatches.Count -lt 1 -and -not $noNewsMessage) {
    Add-Error "未检测到任何 Markdown 新闻来源链接。"
}

# Check numbered news items roughly
$newsItemMatches = [regex]::Matches($newsContent, "(?m)^\d+\.\s+\*\*.+?\*\*.+?\[.+?\]\(https?://.+?\)")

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

# 11b. News source concentration: a non-blocking reminder for maintainers.
# Counts the publishing site of the first link in each numbered 今日要闻 item
# (weather, Deep Reading and secondary links are ignored). Never an error and
# never a gate: concentration alone does not make a brief unsendable.
function Get-NewsPublisherKey {
    param([string]$Url)
    $uri = $null
    if (-not [System.Uri]::TryCreate($Url, [System.UriKind]::Absolute, [ref]$uri)) { return $null }
    $hostName = $uri.Host.ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($hostName)) { return $null }
    # NHK publishes news on both news.web.nhk and *.nhk.or.jp.
    if ($hostName -eq "nhk" -or $hostName.EndsWith(".nhk") -or $hostName -eq "nhk.or.jp" -or $hostName.EndsWith(".nhk.or.jp")) { return "NHK" }
    $hostName = $hostName -replace "^(www\d*|m|amp)\.", ""
    if ($hostName -eq "japantimes.co.jp") { return "Japan Times" }
    return $hostName
}

$newsItemBlocks = [regex]::Matches($newsContent, "(?ms)^\d+\.\s+(?<body>.*?)(?=^\d+\.\s|\z)")
$newsPublishers = @(foreach ($block in $newsItemBlocks) {
    $firstLink = [regex]::Match($block.Groups["body"].Value, "\[[^\]]+\]\((https?://[^)\s]+)\)")
    if ($firstLink.Success) { [pscustomobject]@{ Key = (Get-NewsPublisherKey $firstLink.Groups[1].Value) } }
})
$newsLinkedCount = $newsPublishers.Count
$topPublisher = @($newsPublishers | Where-Object { $null -ne $_.Key } | Group-Object Key | Sort-Object Count -Descending | Select-Object -First 1)
if ($newsLinkedCount -ge 3 -and $topPublisher.Count -eq 1 -and $topPublisher[0].Count -ge 3 -and ($topPublisher[0].Count * 2) -gt $newsLinkedCount) {
    Add-Warning "NEWS_SOURCE_CONCENTRATION: $($topPublisher[0].Name) $($topPublisher[0].Count)/$newsLinkedCount; non-blocking"
}

# 12. Deep Reading format
$deepReadingSectionMatch = [regex]::Match(
    $contentNormalized,
    "(?ms)^## 📖 今日值得读\s*\n(?<body>.*?)(?=^##\s|\z)"
)

if ($deepReadingSectionMatch.Success) {
    $deepReadingContent = $deepReadingSectionMatch.Groups["body"].Value
    # No-recommendation markers: nothing qualified today, or Deep Reading is
    # turned off in config (deep_reading.enabled=false). The section heading
    # itself stays required either way.
    $noDeepReadingMessage = $deepReadingContent -match "今日暂无合适的深度阅读推荐|今日未启用深度阅读推荐"

    $mutexCheck = $noDeepReadingMessage -and ($deepReadingContent -match "(?m)^-\s+\*\*")
    if ($mutexCheck) {
        Add-Error "[Conflict] Deep reading section cannot contain both no-recommendation message and actual recommendation items"
    }

    if (-not $noDeepReadingMessage) {
        $deepReadingTitleMatch = [regex]::Match(
            $deepReadingContent,
            "(?m)^-\s+\*\*(?<title>[^*]+)\*\*.*$"
        )

        if (-not $deepReadingTitleMatch.Success -or
            [string]::IsNullOrWhiteSpace($deepReadingTitleMatch.Groups["title"].Value)) {
            Add-Error "「今日值得读」存在推荐时必须包含非空标题。"
        }

        $deepReadingFields = @(
            "来源",
            "类型",
            "推荐理由",
            "适合用途"
        )

        foreach ($field in $deepReadingFields) {
            $fieldPattern = "(?m)^\s*-\s+" + [regex]::Escape($field) + "：\s*\S.*$"
            if ($deepReadingContent -notmatch $fieldPattern) {
                Add-Error "「今日值得读」存在推荐时必须包含非空字段：$field"
            }
        }

        $deepReadingLinkPattern = "(?m)^\s*-\s+来源：\s*\[[^\]]+\]\(https?://[^)]+\)\s*$"
        if ($deepReadingContent -notmatch $deepReadingLinkPattern) {
            Add-Error "「今日值得读」存在推荐时，来源行必须包含 Markdown 格式链接：来源：[来源名](URL)。不得使用裸 URL 或旧版「链接：」格式。"
        }
    }
}

# 13. Verification section quality
if ($contentNormalized -match "## 🔍 自检") {
    if ($contentNormalized -notmatch "天气来源") {
        Add-Warning "自检部分未检测到「天气来源」。"
    }

    if ($contentNormalized -notmatch "新闻来源") {
        Add-Warning "自检部分未检测到「新闻来源」。"
    }

    if ($contentNormalized -match "已核验\s*$" -or $contentNormalized -match "均已核验") {
        Add-Warning "自检内容可能过于笼统，不应只写「已核验」。"
    }
}

# 14. Forbidden process / AI chatter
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

# 15. Template HTML comment residue
if ($contentNormalized -match "<!--" -or $contentNormalized -match "-->") {
    Add-Error "正文中残留模板 HTML 注释，正式简报或邮件发送前必须删除。"
}

# 16. Suspicious empty placeholders
$placeholderPatterns = @(
    "**标题**",
    "[来源](链接)",
    "最高 X℃",
    "最低 X℃",
    "星期X",
    "YYYY年MM月DD日",
    "YYYY-MM-DD",
    "MM月DD日",
    "{{weather_icon}}",
    "**推荐标题**",
    "来源名称",
    "文章类型",
    "为什么值得读",
    "可用于哪个方向",
    "https://example.com/article",
    "来源：[来源名称](链接)",
    "一句中文的、温暖、具体、实用的话",
    "display_area"
)

foreach ($pattern in $placeholderPatterns) {
    if ($contentNormalized -match [regex]::Escape($pattern)) {
        Add-Error "检测到未替换的模板占位符：$pattern"
    }
}

if ($contentNormalized -match "\{\{deep_reading_[^}]+\}\}") {
    Add-Error "检测到未替换的 deep_reading 模板占位符。"
}

# 17. Public body: no internal collection / process noise (HARD FAIL)
#    Scan all content before "## 🔍 自检" for internal process words.
$publicBodyNoiseKeywords = @(
    'JS渲染',
    'JS 渲染',
    '交叉核验',
    '采集过程',
    '采集受限',
    '页面受限',
    '页面加载受限',
    '抓取失败',
    'fetch失败',
    '无法访问',
    '访问受限',
    '工具调用',
    '调试',
    'debug'
)

$publicBody = ($contentNormalized -split "(?m)^## 🔍 自检", 2)[0]

foreach ($keyword in $publicBodyNoiseKeywords) {
    if ($publicBody -match [regex]::Escape($keyword)) {
        Add-Error "公开正文包含内部采集/调试信息：$keyword。请移除过程说明，只保留用户可用结论。"
        break
    }
}

# 18. Motto: no Japanese kana characters
#    The motto (## 💬 今日寄语) must be pure Chinese; kana detected = hard FAIL.
#    Currently OFF: models now write natural Chinese reliably, and kaomoji in the
#    motto often use kana-range characters (・ ノ ヽ). Set to $true to re-enable.
$enforceMottoKanaCheck = $false
$mottoSectionMatch = [regex]::Match(
    $contentNormalized,
    "(?ms)^## 💬 今日寄语\s*\n(?<body>.*?)(?=^##\s|\z)"
)
if ($enforceMottoKanaCheck -and $mottoSectionMatch.Success) {
    $mottoText = $mottoSectionMatch.Groups["body"].Value
    $kanaMatches = [regex]::Matches($mottoText, '[\u3040-\u309F\u30A0-\u30FF]')
    if ($kanaMatches.Count -gt 0) {
        $kanaList = ($kanaMatches | ForEach-Object {
            $char = $_.Value
            $cp = [int][char]$char
            $type = if ($cp -ge 0x3040 -and $cp -le 0x309F) { '平假名' } else { '片假名' }
            "「$char」(U+$($cp.ToString('X4'))，$type)"
        }) -join '、'
        Add-Error "寄语中包含日语假名：$kanaList。请改为自然中文表达，例如将梅雨明け改为出梅/梅雨季结束，将热中症改为中暑。"
    }
}

# 19. Motto: no long English fragments (HARD FAIL)
#    The motto must use natural Chinese. Long English fragments are rejected.
if ($mottoSectionMatch.Success) {
    $mottoText = $mottoSectionMatch.Groups["body"].Value
    # Conservative rule: continuous English fragment > ~30 chars
    if ($mottoText -match '[A-Za-z][A-Za-z\s,.;:!?''''"()-]{30,}') {
        Add-Error "今日寄语中包含较长英文片段。寄语应使用自然中文表达。"
    }
}

# 20. Template rule leak in public body (HARD FAIL)
#    Public body must not contain template rule explanations.
$templateRuleLeaks = @(
    '规则：',
    '不解释数据来源',
    '不解释采集过程',
    'JS渲染等技术细节',
    '只写预警内容'
)

foreach ($keyword in $templateRuleLeaks) {
    if ($publicBody -match [regex]::Escape($keyword)) {
        Add-Error "公开正文包含模板规则说明：$keyword。模板规则说明不是用户可见内容，请移除。"
        break
    }
}

# 21. Self-check empty content checks
if ($contentNormalized -match "来源标题：\s*；") {
    Add-Warning "自检部分存在空的来源标题。"
}

if ($contentNormalized -match "(?m)正文依据：\s*$") {
    Add-Warning "自检部分存在空的正文依据。"
}

if ($contentNormalized -match "(?m)关键句或正文依据：\s*$") {
    Add-Warning "自检部分存在空的关键句或正文依据。"
}

# 22. Write status file if StatusRoot provided
if (-not [string]::IsNullOrWhiteSpace($StatusRoot)) {
    $dateForStatus = $ExpectedDate
    if ([string]::IsNullOrWhiteSpace($dateForStatus)) {
        $dateForStatus = (Get-JstToday -TimeZoneId $TimeZone).ToString("yyyy-MM-dd")
    }

    if (-not (Test-Path -LiteralPath $StatusRoot)) {
        New-Item -ItemType Directory -Path $StatusRoot -Force | Out-Null
    }

    $statusFile = Join-Path $StatusRoot "$dateForStatus.json"

    $status = if (Test-Path -LiteralPath $statusFile) {
        Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    else {
        [PSCustomObject]@{
            date = $dateForStatus
            run_started = $true
            brief_written = $false
            brief_path = ""
            validator_status = "PENDING"
            reviewer_status = "PENDING"
            reviewer_detail = ""
            self_check_status = "SKIPPED"
            gate_status = "PENDING"
            delivery_allowed = $false
            delivery_reason = ""
            email_sent = $false
            sent_at = $null
            error = $null
            updated_at = ""
            throttle_triggered = $false
            degraded_mode = $false
            rate_limit_events = 0
            sources_attempted = 0
            sources_verified = 0
            run_type = "main"
        }
    }

    $status.brief_path = $FilePath
    $status.brief_written = (Test-Path -LiteralPath $FilePath) -and ((Get-Item -LiteralPath $FilePath).Length -gt 0)
    $status.validator_status = if ($errors.Count -eq 0) { "PASS" } else { "FAIL" }
    $status.updated_at = (Get-Date -Format "o")

    if ($errors.Count -gt 0) {
        $status.error = ($errors -join "; ")
    }
    else {
        $status.error = $null
    }

    $json = $status | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))
}

# 23. Output result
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

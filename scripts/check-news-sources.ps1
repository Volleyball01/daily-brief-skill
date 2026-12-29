#Requires -Version 7.0
<#
.SYNOPSIS
  Check that the preferred news sources can be reached (Collector, before news).

.DESCRIPTION
  For every news.preferred_sources name with an entry in
  config/news-source-catalog.json, fetch the entry once and judge it on four
  separate points:
    request   ok | fail            network / HTTP status
    parse     ok | fail | skip     feed XML, JSON(P) or an HTML page as expected
    valid     ok | fail | skip     items / a page title present
    timely    ok | stale | unknown | n/a | skip
                                   newest date vs the source's fresh_hours;
                                   n/a when the source is not checked for it
  and one state:
    ok           usable
    attention    usable with a caveat (no date found), or a first hard failure
    failed       hard failure (404/410, structure, stale) on two checks in a row
    unconfirmed  could not tell: timeout, 401/403/429, 5xx, network error
    not_checked  the catalog entry has "check": false (the site refuses
                 automated requests, so a check could never tell); nothing is
                 fetched and the Collector verifies the source as usual

  Results go to the "news:<id>" entries of <status>/source-health.json (the
  weather sources share the file under their own keys). The Collector reads
  them and tries failed entries last; it never skips verification because of
  them. Deep-reading sources are not checked.

  Exit codes: 0 done (also when sources failed); 2 config or runtime error.

.PARAMETER ConfigPath
  Default: the runtime's brief config.
.PARAMETER CatalogPath
  Default: the skill's config/news-source-catalog.json (public data).
.PARAMETER HealthPath
  Default: <status root>/source-health.json.
.PARAMETER NoWrite
  Do not update the health file (settings window "立即检查").
.PARAMETER Json
  Print the results as JSON instead of the summary line.
.PARAMETER OutFile
  With -Json: write the JSON (UTF-8) to this file instead of printing it, so
  a caller never decodes it through a console code page.
.PARAMETER Now
  Tests only: ISO-8601 instant used as "now".

  Test seam: $env:DAILY_BRIEF_TEST_NEWS_SOURCES names a directory standing in
  for the network: <id>.body answers (with <id>.status for another HTTP status,
  or the word "timeout"); no file = a network failure.
#>

param(
    [string]$ConfigPath,
    [string]$CatalogPath,
    [string]$HealthPath,
    [switch]$NoWrite,
    [switch]$Json,
    [string]$OutFile,
    [string]$Now
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
. (Join-Path (Join-Path $PSScriptRoot 'lib') 'runtime-paths.ps1')

$FailuresToFail = 2
$MaxBytes = 5MB
$Inv = [cultureinfo]::InvariantCulture

function Stop-WithError([string]$Message) { Write-Output "RUNTIME_CONFIG_ERROR: $Message"; exit 2 }

try {
    if ([string]::IsNullOrWhiteSpace($ConfigPath) -or (-not $NoWrite -and [string]::IsNullOrWhiteSpace($HealthPath))) {
        $runtime = Resolve-DailyBriefRuntime -Stage collector
        if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = $runtime.config.brief }
        if ([string]::IsNullOrWhiteSpace($HealthPath)) { $HealthPath = Join-Path $runtime.status.root 'source-health.json' }
    }
    if ([string]::IsNullOrWhiteSpace($CatalogPath)) { $CatalogPath = Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'config') 'news-source-catalog.json' }
    $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $catalog = Get-Content -LiteralPath $CatalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
}
catch { Stop-WithError $_.Exception.Message }

$nowUtc = if ($Now) { [DateTimeOffset]::Parse($Now, $Inv).ToUniversalTime() } else { [DateTimeOffset]::UtcNow }
$stamp = $nowUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')

$health = @{}
if ($HealthPath -and (Test-Path -LiteralPath $HealthPath -PathType Leaf)) {
    try { $health = Get-Content -LiteralPath $HealthPath -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable } catch { $health = @{} }
    if ($health -isnot [hashtable]) { $health = @{} }
}

function Invoke-NsFetch($Entry) {
    $seam = $env:DAILY_BRIEF_TEST_NEWS_SOURCES
    if ($seam) {
        $body = Join-Path $seam "$($Entry.id).body"
        $statusFile = Join-Path $seam "$($Entry.id).status"
        $status = if (Test-Path -LiteralPath $statusFile) { (Get-Content -LiteralPath $statusFile -Raw).Trim() } else { '200' }
        if ($status -eq 'timeout') { return @{ ok = $false; status = 0; error = 'simulated timeout' } }
        if (-not (Test-Path -LiteralPath $body -PathType Leaf)) { return @{ ok = $false; status = 0; error = 'simulated network failure' } }
        return @{ ok = ($status -eq '200'); status = [int]$status; text = [IO.File]::ReadAllText($body, $Utf8NoBom); error = "HTTP $status" }
    }
    try {
        $resp = Invoke-WebRequest -Uri $Entry.url -TimeoutSec 15 -MaximumRedirection 3 -UserAgent 'daily-brief-skill/1 (source check)' -SkipHttpErrorCheck
        $status = [int]$resp.StatusCode
        if ([long]$resp.RawContentLength -gt $MaxBytes) { return @{ ok = $false; status = 0; error = "响应过大（$($resp.RawContentLength) 字节）" } }
        return @{ ok = ($status -eq 200); status = $status; text = [string]$resp.Content; error = "HTTP $status" }
    }
    catch { return @{ ok = $false; status = 0; error = $_.Exception.Message } }
}

function ConvertTo-NsDate([string]$Text) {
    $t = $Text.Trim()
    $d = [DateTimeOffset]::MinValue
    $styles = [Globalization.DateTimeStyles]::AssumeUniversal
    if ([DateTimeOffset]::TryParse($t, $Inv, $styles, [ref]$d)) { return $d.ToUniversalTime() }
    # RFC 822 with a zone name ("GMT", "+0900" already parse above).
    if ([DateTimeOffset]::TryParseExact(($t -replace ' (GMT|UT|UTC)$', ' +0000'), 'ddd, dd MMM yyyy HH:mm:ss zzz', $Inv, $styles, [ref]$d)) { return $d.ToUniversalTime() }
    return $null
}

# Judge one fetched entry. Returns the four points, detail, data_time, items.
function Test-NsEntry($Entry, [string]$Text) {
    $r = [ordered]@{ request = 'ok'; parse = 'skip'; valid = 'skip'; timely = 'skip'; detail = ''; data_time = $null; items = $null }
    $dates = [System.Collections.Generic.List[DateTimeOffset]]::new()
    $dateOnly = $false; $offset = [TimeSpan]::Zero
    switch ([string]$Entry.kind) {
        'feed' {
            try { $x = [xml]$Text } catch { $r.parse = 'fail'; $r.detail = '返回的不是合法的 RSS/Atom XML。'; return $r }
            $r.parse = 'ok'
            $items = @($x.SelectNodes("//*[local-name()='item' or local-name()='entry']"))
            $r.items = $items.Count
            if (-not $items.Count) { $r.valid = 'fail'; $r.detail = '订阅里没有条目。'; return $r }
            $r.valid = 'ok'
            foreach ($n in $x.SelectNodes("//*[local-name()='pubDate' or local-name()='date' or local-name()='updated' or local-name()='published']")) {
                $d = ConvertTo-NsDate $n.InnerText
                if ($d) { $dates.Add($d) }
            }
        }
        default {
            if ($Entry.kind -eq 'json') {
                $body = $Text.Trim() -replace '^[A-Za-z_$][\w$]*\(', '' -replace '\);?\s*$', ''
                try { $null = $body | ConvertFrom-Json -Depth 50 } catch { $r.parse = 'fail'; $r.detail = '返回的不是合法的 JSON。'; return $r }
                $r.parse = 'ok'; $r.valid = 'ok'
            }
            else {
                $title = [regex]::Match($Text, '(?is)<title[^>]*>\s*([^<]+?)\s*</title>')
                if (-not $title.Success -or $Text.Length -lt 1000) { $r.parse = 'fail'; $r.detail = '页面里找不到标题，结构可能已改变或被拦截。'; return $r }
                $r.parse = 'ok'; $r.valid = 'ok'
            }
            if ($Entry.date_pattern) {
                # Matched times are in the source's zone (tz, default UTC).
                $tz = [string]$Entry.tz
                if ($tz) { $offset = [TimeSpan]::Parse($tz.TrimStart('+', '-'), $Inv); if ($tz.StartsWith('-')) { $offset = $offset.Negate() } }
                foreach ($m in [regex]::Matches($Text, [string]$Entry.date_pattern)) {
                    $g = $m.Groups
                    try {
                        if (-not $g['H'].Success) { $dateOnly = $true }
                        $h = if ($g['H'].Success) { [int]$g['H'].Value } else { 12 }
                        $mi = if ($g['M'].Success) { [int]$g['M'].Value } else { 0 }
                        $dates.Add([DateTimeOffset]::new([int]$g['y'].Value, [int]$g['m'].Value, [int]$g['d'].Value, $h, $mi, 0, $offset).ToUniversalTime())
                    }
                    catch { }
                }
                $r.items = $dates.Count
            }
        }
    }
    # Newest date that is not in the future (allow a day for zones read as UTC).
    $usable = @($dates | Where-Object { $_ -le $nowUtc.AddDays(1) })
    $newest = if ($usable.Count) { ($usable | Sort-Object -Descending)[0] } else { $null }
    if ($newest) { $r.data_time = if ($dateOnly) { $newest.ToOffset($offset).ToString('yyyy-MM-dd') } else { $newest.ToString('yyyy-MM-ddTHH:mm:ssZ') } }
    if ($null -eq $Entry.fresh_hours) { $r.timely = 'n/a' }
    elseif (-not $newest) { $r.timely = 'unknown'; $r.detail = '读不到日期，无法判断是否在更新。' }
    elseif (($nowUtc - $newest).TotalHours -gt [double]$Entry.fresh_hours) { $r.timely = 'stale'; $r.detail = "最新内容是 $($r.data_time)，超过 $($Entry.fresh_hours) 小时没有更新。" }
    else { $r.timely = 'ok' }
    return $r
}

$results = [System.Collections.Generic.List[object]]::new()
$preferred = @($config.news.preferred_sources | ForEach-Object { [string]$_ })
foreach ($name in $preferred) {
    $entry = @($catalog.sources | Where-Object { $_.name -eq $name }) | Select-Object -First 1
    $key = if ($entry) { "news:$($entry.id)" } else { $null }
    $res = [ordered]@{ name = $name; id = if ($entry) { $entry.id } else { $null }; url = if ($entry) { $entry.url } else { $null }; checked_at = $stamp }
    if (-not $entry) {
        $res.state = 'unconfirmed'; $res.request = 'skip'; $res.parse = 'skip'; $res.valid = 'skip'; $res.timely = 'skip'
        $res.detail = '来源目录里没有这个名字，无法自动检测。'; $res.data_time = $null
        $results.Add($res); continue
    }
    if ($entry.check -eq $false) {
        # Never fetched: a check would only ever say "unconfirmed".
        $res.state = 'not_checked'
        foreach ($k in 'request', 'parse', 'valid', 'timely') { $res[$k] = 'skip' }
        $res.detail = if ($entry.check_note) { [string]$entry.check_note } else { '这个来源拒绝程序访问，不做自动检测；采集时照常人工核实。' }
        $res.data_time = $null
        $health[$key] = [ordered]@{ kind = 'news'; name = $name; state = 'not_checked'; last_checked = $stamp; detail = $res.detail; data_time = $null; failed_count = 0; request = 'skip'; parse = 'skip'; valid = 'skip'; timely = 'skip'; last_ok = $null }
        $results.Add($res); continue
    }
    $resp = Invoke-NsFetch $entry
    if (-not $resp.ok) {
        $j = [ordered]@{ request = 'fail'; parse = 'skip'; valid = 'skip'; timely = 'skip'; detail = "请求失败：$($resp.error)"; data_time = $null }
        $hard = $resp.status -in 404, 410
    }
    else {
        $j = Test-NsEntry $entry $resp.text
        $hard = $j.parse -eq 'fail' -or $j.valid -eq 'fail' -or $j.timely -eq 'stale'
    }
    foreach ($k in 'request', 'parse', 'valid', 'timely', 'detail', 'data_time') { $res[$k] = $j[$k] }
    $prev = if ($health[$key]) { $health[$key] } else { @{} }
    $count = if ($hard) { [int]$prev.failed_count + 1 } elseif ($resp.ok) { 0 } else { [int]$prev.failed_count }
    $res.state = if ($hard) { if ($count -ge $FailuresToFail) { 'failed' } else { 'attention' } }
    elseif (-not $resp.ok) { 'unconfirmed' }
    elseif ($j.timely -eq 'unknown') { 'attention' }
    else { 'ok' }
    if ($hard -and $count -lt $FailuresToFail) { $res.detail = "$($res.detail)（第一次失败，再失败一次判为失效）" }
    $h = [ordered]@{ kind = 'news'; name = $name; state = $res.state; last_checked = $stamp; detail = $res.detail; data_time = $res.data_time; failed_count = $count }
    foreach ($k in 'request', 'parse', 'valid', 'timely') { $h[$k] = $res[$k] }
    $h.last_ok = if ($res.state -eq 'ok' -or ($resp.ok -and -not $hard)) { $stamp } else { $prev.last_ok }
    $health[$key] = $h
    $results.Add($res)
}

if (-not $NoWrite) {
    try {
        $dir = Split-Path -Parent $HealthPath
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $tmp = "$HealthPath.$PID.tmp"
        [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $health -Depth 8), $Utf8NoBom)
        Move-Item -LiteralPath $tmp -Destination $HealthPath -Force
    }
    catch { Write-Output "NEWS_SOURCES_WARNING: cannot save source health: $($_.Exception.Message)" }
}

if ($Json) {
    $text = ConvertTo-Json -InputObject @{ checked_at = $stamp; sources = @($results) } -Depth 6
    if ($OutFile) { [IO.File]::WriteAllText($OutFile, $text, $Utf8NoBom) } else { $text }
    exit 0
}
$by = { param($s) @($results | Where-Object { $_.state -eq $s }) }
$failed = @(& $by 'failed')  # @(): a single match would otherwise count its keys
Write-Output ("NEWS_SOURCES: ok={0} attention={1} failed={2} unconfirmed={3} not_checked={4}{5}" -f @(& $by 'ok').Count, @(& $by 'attention').Count, $failed.Count, @(& $by 'unconfirmed').Count, @(& $by 'not_checked').Count, $(if ($failed.Count) { '; try last: ' + (@($failed | ForEach-Object { $_.name }) -join ', ') } else { '' }))
exit 0

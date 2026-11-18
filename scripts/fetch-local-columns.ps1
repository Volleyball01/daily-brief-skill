#Requires -Version 7.0
<#
.SYNOPSIS
  Fetch the candidates of the weekday columns (Collector, stage 1).

.DESCRIPTION
  The brief's weekday columns come from the "self" weather location's
  local_columns (weather.locations[].local_columns, Profile-specific):
    Thursday  events   本周末活动: local_columns.event_sources, each a
                       Walkerplus 今週末 list (walkerplus_weekend, area arNNNN),
                       first $EventPages pages.
    Sunday    music    本周日本流行: Billboard JAPAN Hot 100, top 10 (market JP).
              trends   本周搜索热点: Google Trends 急上昇 past 7 days (market
                       JP), the 30 topics with the largest search volume.
  Other weekdays: nothing to fetch (columns = {}), the file is still written.
  -Kind forces columns regardless of the weekday (manual runs, tests).

  Writes <evidence>/<date>/local-columns-fetch.json: the script's result only;
  the Collector chooses, verifies and writes local_columns.json from it.
  Each column has status ok / failed (with error) / not_configured. A failed
  column is not retried; the Collector leaves that column out.

  Google Trends: the page embeds its data as JSON (AF_initDataCallback ds:0);
  this is Google's undocumented page format. When it changes, trends fails
  with a parse error and the column is left out.

  Exit codes: 0 done (also when sources failed: see the file); 2 config or
  runtime error.

  Test seam: $env:DAILY_BRIEF_TEST_WEATHER_SOURCES (scripts/lib/weather-sources.ps1):
  <type>.body or <type>@<path>.body answers a request; no file = network failure.

.PARAMETER Date
  yyyy-MM-dd (ctx.date).
.PARAMETER Kind
  Optional: events, music, trends (comma-separated) instead of the weekday's.
.PARAMETER ConfigPath
  Default: the runtime's brief config.
.PARAMETER OutFile
  Default: <evidence root>/<Date>/local-columns-fetch.json.
#>

param(
    [Parameter(Mandatory = $true)][string]$Date,
    [string]$Kind,
    [string]$ConfigPath,
    [string]$OutFile
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
. (Join-Path (Join-Path $PSScriptRoot 'lib') 'runtime-paths.ps1')
. (Join-Path (Join-Path $PSScriptRoot 'lib') 'weather-sources.ps1')

$script:WsHosts['walkerplus_weekend'] = 'www.walkerplus.com'
$script:WsHosts['billboard_japan'] = 'www.billboard-japan.com'
$script:WsHosts['google_trends'] = 'trends.google.com'
$EventPages = 3
$MusicTop = 10
$TrendsTop = 30
$Schema = 'daily-brief/local-columns-fetch@1'

function Stop-WithError([string]$Message) { Write-Output "RUNTIME_CONFIG_ERROR: $Message"; exit 2 }
function Get-Text([string]$Html) { return [Net.WebUtility]::HtmlDecode(($Html -replace '<[^>]+>', ' ' -replace '\s+', ' ')).Trim() }

if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') { Stop-WithError "invalid -Date '$Date' (expected yyyy-MM-dd)." }
$kinds = @()
if ($Kind) {
    $kinds = @($Kind -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    foreach ($k in $kinds) { if ($k -notin @('events', 'music', 'trends')) { Stop-WithError "invalid -Kind '$k' (events, music, trends)." } }
}

try {
    if ([string]::IsNullOrWhiteSpace($ConfigPath) -or [string]::IsNullOrWhiteSpace($OutFile)) {
        $runtime = Resolve-DailyBriefRuntime -Stage collector
        if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = $runtime.config.brief }
        if ([string]::IsNullOrWhiteSpace($OutFile)) { $OutFile = Join-Path (Join-Path $runtime.evidence.root $Date) 'local-columns-fetch.json' }
    }
    $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
}
catch { Stop-WithError $_.Exception.Message }

$day = [datetime]::ParseExact($Date, 'yyyy-MM-dd', $null)
if (-not $kinds.Count) {
    $kinds = switch ($day.DayOfWeek) { 'Thursday' { @('events') } 'Sunday' { @('music', 'trends') } default { @() } }
}
$self = @($config.weather.locations | Where-Object { [string]$_.role -eq 'self' }) | Select-Object -First 1
if ($null -eq $self) { $self = @($config.weather.locations) | Select-Object -First 1 }
$lc = $self.local_columns

# ------------------------------------------------------------------- events
function Get-WalkerplusEvents([string]$Html, [string]$SourceName) {
    $items = @()
    foreach ($m in [regex]::Matches($Html, '(?s)<li class="m-mainlist__item">(.*?)</li>\s*(?=<li class="m-mainlist__item">|</ul>|\s*$)')) {
        $b = $m.Groups[1].Value
        $t = [regex]::Match($b, '(?s)<a href="(/event/[^"]+)">\s*<span class="m-mainlist-item__ttl">(.*?)</span>')
        if (-not $t.Success) { continue }
        $period = [regex]::Match($b, '(?s)<p class="m-mainlist-item-event__period">(.*?)</p>').Groups[1].Value
        $open = Get-Text ([regex]::Match($period, '(?s)<span[^>]*>(.*?)</span>').Groups[1].Value)
        $periodText = Get-Text ($period -replace '(?s)<span[^>]*>.*?</span>', '')
        $map = Get-Text ([regex]::Match($b, '(?s)<p class="m-mainlist-item__map">(.*?)</p>').Groups[1].Value)
        $items += [ordered]@{
            title    = Get-Text $t.Groups[2].Value
            url      = "https://www.walkerplus.com$($t.Groups[1].Value)"
            period   = $periodText
            status   = $(if ($open) { $open } else { $null })
            summary  = Get-Text ([regex]::Match($b, '(?s)class="m-mainlist-item__txt"[^>]*>(.*?)</a>').Groups[1].Value)
            area     = $map
            place    = Get-Text ([regex]::Match($b, '(?s)<p class="m-mainlist-item-event__place">(.*?)</p>').Groups[1].Value)
            tags     = @([regex]::Matches($b, '(?s)class="m-mainlist-item__tagsitemlink"[^>]*>(.*?)</a>') | ForEach-Object { Get-Text $_.Groups[1].Value })
            source   = $SourceName
        }
    }
    return , $items
}

function Get-Events {
    $sources = @($lc.event_sources | Where-Object { $_ -and [string]$_.type -eq 'walkerplus_weekend' -and [string]$_.area -match '^ar[0-9]{4}$' })
    if (-not $sources.Count) { return [ordered]@{ status = 'not_configured' } }
    $out = [ordered]@{ status = 'failed'; weekend = $null; sources = @(); candidates = @() }
    $seen = @{}
    # Each source's list must be for this weekend: its 今週末 range has to cover the coming Saturday and Sunday.
    $sat = $day.AddDays((([int][DayOfWeek]::Saturday - [int]$day.DayOfWeek) + 7) % 7)
    $satKey = $sat.ToString('yyyy-MM-dd'); $sunKey = $sat.AddDays(1).ToString('yyyy-MM-dd')
    foreach ($s in $sources) {
        $list = "https://www.walkerplus.com/event_list/weekend/$($s.area)/"
        $rec = [ordered]@{ name = [string]$s.name; url = $list; pages = 0; error = $null }
        for ($p = 1; $p -le $EventPages; $p++) {
            $url = if ($p -eq 1) { $list } else { "$list$p.html" }
            $r = Invoke-WsFetch -Type 'walkerplus_weekend' -Url $url
            if (-not $r.ok) { if ($p -eq 1) { $rec.error = $r.error }; break }
            if ($p -eq 1) {
                $w = [regex]::Match($r.text, '今週末(\d{4})年(\d{1,2})月(\d{1,2})日[^～~]*[～~](?:(\d{4})年)?(\d{1,2})月(\d{1,2})日')
                if (-not $w.Success) { $rec.error = 'page has no 今週末 range (page format changed?)'; break }
                $y2 = if ($w.Groups[4].Success) { $w.Groups[4].Value } else { $w.Groups[1].Value }
                $range = [ordered]@{ from = '{0}-{1:00}-{2:00}' -f $w.Groups[1].Value, [int]$w.Groups[2].Value, [int]$w.Groups[3].Value
                                     to = '{0}-{1:00}-{2:00}' -f $y2, [int]$w.Groups[5].Value, [int]$w.Groups[6].Value }
                if ($range.from -gt $satKey -or $range.to -lt $sunKey) { $rec.error = "page weekend $($range.from)..$($range.to) is not the weekend of $satKey"; break }
                if (-not $out.weekend) { $out.weekend = $range }
            }
            $found = Get-WalkerplusEvents $r.text ([string]$s.name)
            if (-not $found.Count) { if ($p -eq 1) { $rec.error = 'no event items found (page format changed?)' }; break }
            $rec.pages = $p
            foreach ($e in $found) { if (-not $seen.ContainsKey($e.url)) { $seen[$e.url] = $true; $out.candidates += $e } }
        }
        $out.sources += $rec
    }
    if (-not $out.candidates.Count) {
        $out.error = 'no source returned events for this weekend: ' + (@($out.sources | Where-Object { $_.error } | ForEach-Object { "$($_.name): $($_.error)" }) -join '; ')
        return $out
    }
    $out.status = 'ok'
    return $out
}

# -------------------------------------------------------------------- music
function Get-Music {
    if ([string]$lc.market -ne 'JP') { return [ordered]@{ status = 'not_configured' } }
    $url = 'https://www.billboard-japan.com/charts/detail?a=hot100'
    $out = [ordered]@{ status = 'failed'; chart = 'Billboard JAPAN Hot 100'; url = $url; published = $null; items = @() }
    $r = Invoke-WsFetch -Type 'billboard_japan' -Url $url
    if (-not $r.ok) { $out.error = $r.error; return $out }
    $titles = @([regex]::Matches($r.text, '(?s)<p class="musuc_title">(.*?)</p>') | ForEach-Object { Get-Text $_.Groups[1].Value })
    $artists = @([regex]::Matches($r.text, '(?s)<p class="artist_name">(.*?)</p>') | ForEach-Object { Get-Text $_.Groups[1].Value })
    $pub = [regex]::Match($r.text, '(\d{4})/(\d{2})/(\d{2})\s*公開')
    if ($pub.Success) { $out.published = "$($pub.Groups[1].Value)-$($pub.Groups[2].Value)-$($pub.Groups[3].Value)" }
    if (-not $titles.Count -or $titles.Count -ne $artists.Count) { $out.error = "parse: $($titles.Count) titles, $($artists.Count) artists (page format changed?)"; return $out }
    # A chart without its publication date, or older than two weeks, is not this week's chart.
    if (-not $out.published) { $out.error = 'parse: no publication date (page format changed?)'; return $out }
    $age = ($day - [datetime]::ParseExact($out.published, 'yyyy-MM-dd', $null)).TotalDays
    if ($age -lt 0 -or $age -gt 14) { $out.error = "chart published $($out.published), not within 14 days of $Date"; return $out }
    for ($i = 0; $i -lt [math]::Min($MusicTop, $titles.Count); $i++) { $out.items += [ordered]@{ rank = $i + 1; title = $titles[$i]; artist = $artists[$i] } }
    $out.status = 'ok'
    return $out
}

# ------------------------------------------------------------------- trends
function Get-Trends {
    if ([string]$lc.market -ne 'JP') { return [ordered]@{ status = 'not_configured' } }
    $url = 'https://trends.google.com/trending?geo=JP&hl=ja&hours=168'
    $out = [ordered]@{ status = 'failed'; url = $url; window_hours = 168; total = 0; items = @() }
    $r = Invoke-WsFetch -Type 'google_trends' -Url $url -TimeoutSec 30
    if (-not $r.ok) { $out.error = $r.error; return $out }
    $m = [regex]::Match($r.text, "(?s)AF_initDataCallback\(\{key: 'ds:0', hash: '[^']*', data:(.*?), sideChannel:")
    if (-not $m.Success) { $out.error = 'parse: no ds:0 data (page format changed?)'; return $out }
    try { $data = $m.Groups[1].Value | ConvertFrom-Json -Depth 64 -NoEnumerate }
    catch { $out.error = "parse: $($_.Exception.Message)"; return $out }
    $rows = @($data[1])
    $parsed = foreach ($row in $rows) {
        $row = @($row)
        if ($row.Count -lt 10 -or -not ($row[0] -is [string])) { continue }
        # A row with an odd field is skipped, never the whole column.
        $start = $null
        try { if ($row[3] -and @($row[3]).Count) { $start = [DateTimeOffset]::FromUnixTimeSeconds([long]@($row[3])[0]).ToString('yyyy-MM-ddTHH:mmzzz') } }
        catch { continue }
        [ordered]@{
            topic      = [string]$row[0]
            volume     = $(if ($row[6] -is [ValueType]) { [long]$row[6] } else { 0 })
            started_at = $start
            active     = ($null -eq $row[4])
            related    = @(@($row[9]) | Where-Object { $_ -is [string] } | Select-Object -First 8)
        }
    }
    $parsed = @($parsed)
    if (-not $parsed.Count) { $out.error = 'parse: no trend rows'; return $out }
    $out.total = $parsed.Count
    $out.items = @($parsed | Sort-Object { - $_.volume } | Select-Object -First $TrendsTop)
    $out.status = 'ok'
    return $out
}

$columns = [ordered]@{}
foreach ($k in $kinds) {
    # Each column is on its own: an unexpected error fails that column only, the others are still written.
    try {
        $columns[$k] = switch ($k) {
            'events' { if ($lc) { Get-Events } else { [ordered]@{ status = 'not_configured' } } }
            'music' { if ($lc) { Get-Music } else { [ordered]@{ status = 'not_configured' } } }
            'trends' { if ($lc) { Get-Trends } else { [ordered]@{ status = 'not_configured' } } }
        }
    }
    catch { $columns[$k] = [ordered]@{ status = 'failed'; error = "unexpected: $($_.Exception.Message)" } }
}
$doc = [ordered]@{
    schema     = $Schema
    date       = $Date
    weekday    = [string]$day.DayOfWeek
    fetched_at = [DateTimeOffset]::Now.ToString('o')
    location   = [string]$self.display_area
    columns    = $columns
}
$dir = Split-Path -Parent $OutFile
if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
$tmp = "$OutFile.tmp-$PID"
[IO.File]::WriteAllText($tmp, ($doc | ConvertTo-Json -Depth 10), $Utf8NoBom)
[IO.File]::Move($tmp, $OutFile, $true)

if (-not $columns.Count) { Write-Output "LOCAL_COLUMNS: none on $($day.DayOfWeek)" }
foreach ($k in $columns.Keys) {
    $c = $columns[$k]
    $n = switch ($k) { 'events' { @($c.candidates).Count } default { @($c.items).Count } }
    Write-Output ("LOCAL_COLUMNS: $k $($c.status)" + $(if ($c.status -eq 'ok') { " ($n)" } elseif ($c.error) { ": $($c.error)" } else { '' }))
}
Write-Output "LOCAL_COLUMNS_FILE: $OutFile"
exit 0

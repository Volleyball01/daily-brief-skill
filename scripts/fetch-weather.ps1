#Requires -Version 7.0
<#
.SYNOPSIS
  Fetch today's weather from each location's fixed sources (Collector, stage 1).

.DESCRIPTION
  For every weather.locations[] entry that has forecast_sources and/or
  warning_sources, fetch them in order and write the script's own result to
  <evidence>/<date>/weather-fetch.json. This file is the script's output
  only: weather.json is written by the Collector alone, from this file.

  Forecast: fields (weather, high/low temperature, precipitation by period)
  are filled from the first usable source and completed from the next ones
  when a field is missing. A stale page is never used.
  Warnings: every configured warning source is tried (a warning source that
  failed recently is still tried); the first usable one in configured order
  is the answer, the next usable one is the cross-check. None usable =
  "unconfirmed", never "none".

  Rainbow: every location with latitude/longitude also gets "rainbow"
  (lib/rainbow.ps1): status possible / none / unavailable and, when possible,
  the hours, the side of the sky and a ready sentence. The Collector copies
  the sentence into weather.json; finalize writes the "- 彩虹：" line from it.

  Locations without fixed sources (scripted=false) stay with the Collector's
  search flow. Each source attempt records request / parse / valid / timely
  and a state (scripts/lib/weather-sources.ps1). A source judged "failed" on
  two checks in a row is moved to the end of the order for 24 hours (memory
  in <status>/source-health.json), then tried normally again; one success
  clears it. "unconfirmed" (timeout, 403, 5xx) never demotes a source.


  Exit codes: 0 done (also when sources failed: see the file); 2 config or
  runtime error.

.PARAMETER Date
  yyyy-MM-dd (ctx.date).
.PARAMETER ConfigPath
  Default: the runtime's brief config.
.PARAMETER OutFile
  Default: <evidence root>/<Date>/weather-fetch.json.
.PARAMETER HealthPath
  Default: <status root>/source-health.json.
.PARAMETER Now
  Tests only: ISO-8601 instant used as "now" for the health memory.

  Test seam: $env:DAILY_BRIEF_TEST_WEATHER_SOURCES names a directory standing
  in for the network: <type>.body answers a request (with <type>.status for an
  HTTP status other than 200); no file = a network failure. Requests are
  logged to requests.log.
#>

param(
    [Parameter(Mandatory = $true)][string]$Date,
    [string]$ConfigPath,
    [string]$OutFile,
    [string]$HealthPath,
    [string]$Now
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
. (Join-Path (Join-Path $PSScriptRoot 'lib') 'runtime-paths.ps1')
. (Join-Path (Join-Path $PSScriptRoot 'lib') 'weather-sources.ps1')
. (Join-Path (Join-Path $PSScriptRoot 'lib') 'rainbow.ps1')

$DegradeHours = 24
$FailuresToDemote = 2

function Stop-WithError([string]$Message) { Write-Output "RUNTIME_CONFIG_ERROR: $Message"; exit 2 }

if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') { Stop-WithError "invalid -Date '$Date' (expected yyyy-MM-dd)." }

try {
    if ([string]::IsNullOrWhiteSpace($ConfigPath) -or [string]::IsNullOrWhiteSpace($OutFile) -or [string]::IsNullOrWhiteSpace($HealthPath)) {
        $runtime = Resolve-DailyBriefRuntime -Stage collector
        if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = $runtime.config.brief }
        if ([string]::IsNullOrWhiteSpace($OutFile)) { $OutFile = Join-Path (Join-Path $runtime.evidence.root $Date) 'weather-fetch.json' }
        if ([string]::IsNullOrWhiteSpace($HealthPath)) { $HealthPath = Join-Path $runtime.status.root 'source-health.json' }
    }
    $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
}
catch { Stop-WithError $_.Exception.Message }


$nowUtc = if ($Now) { [DateTimeOffset]::Parse($Now, [cultureinfo]::InvariantCulture).ToUniversalTime() } else { [DateTimeOffset]::UtcNow }

# ---------------------------------------------------------------- health memory
$health = @{}
if (Test-Path -LiteralPath $HealthPath -PathType Leaf) {
    try { $health = Get-Content -LiteralPath $HealthPath -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable } catch { $health = @{} }
    if ($health -isnot [hashtable]) { $health = @{} }
}

# ConvertFrom-Json turns ISO strings into DateTime; accept both forms.
function ConvertTo-Instant($Value) {
    if ($Value -is [datetime]) { return [DateTimeOffset]::new($Value.ToUniversalTime(), [TimeSpan]::Zero) }
    return [DateTimeOffset]::Parse([string]$Value, [cultureinfo]::InvariantCulture)
}

function Test-Degraded([string]$Key) {
    $h = $health[$Key]
    if (-not $h -or -not $h.degraded_until) { return $false }
    return ((ConvertTo-Instant $h.degraded_until) -gt $nowUtc)
}

function Update-Health([string]$Key, $Attempt) {
    $h = if ($health[$Key]) { $health[$Key] } else { @{} }
    $stamp = $nowUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
    $h.state = $Attempt.state; $h.last_checked = $stamp; $h.detail = $Attempt.detail
    switch ($Attempt.state) {
        { $_ -in 'ok', 'attention' } { $h.last_ok = $stamp; $h.failed_since = $null; $h.failed_count = 0; $h.degraded_until = $null }
        'failed' {
            # One failure can be a hiccup; demote only on a repeated one.
            if (-not $h.failed_since) { $h.failed_since = $stamp }
            $h.failed_count = [int]$h.failed_count + 1
            if ($h.failed_count -ge $FailuresToDemote) { $h.degraded_until = $nowUtc.AddHours($DegradeHours).ToString('yyyy-MM-ddTHH:mm:ssZ') }
        }
        default { }   # unconfirmed: keep whatever was known
    }
    $health[$Key] = $h
}

# ---------------------------------------------------------------- fetching
# Fixed addresses, fetching and adapters: Invoke-WsSource (lib/weather-sources.ps1).
function Invoke-Source($Src, $Loc) {
    $key = Get-WsSourceKey $Src $Loc
    $degraded = Test-Degraded $key
    $a = Invoke-WsSource $Src $Loc $Date ([string]$config.timezone)
    $attempt = [ordered]@{ source = $a.source; type = $a.type; url = $a.url; degraded_before = $degraded }
    foreach ($k in 'request', 'parse', 'valid', 'timely', 'state', 'detail', 'data_time', 'data') { $attempt[$k] = $a[$k] }
    Update-Health $key $attempt
    return $attempt
}
function Get-SourceName([string]$Type) {
    switch ($Type) {
        'tenki_forecast' { 'tenki.jp' }
        'tenki_warning' { 'tenki.jp 警報・注意報' }
        'jma_warning' { '気象庁 警報・注意報' }
        'open_meteo' { 'Open-Meteo（模型预报）' }
        default { $Type }
    }
}

# Rainbow hint for any location with coordinates, scripted or not (after the
# weather sources, so their request order is unchanged).
function Add-Rainbow($Entry, $Loc) {
    $r = Get-RainbowHint $Loc $Date ([string]$config.timezone)
    if ($r) { $Entry.rainbow = $r }
}

# ---------------------------------------------------------------- per location
$fields = @('weather', 'high_temp', 'low_temp', 'precipitation')
$out = [ordered]@{
    schema       = 'daily-brief/weather-fetch@1'
    date         = $Date
    generated_at = $nowUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
    locations    = @()
}

foreach ($loc in @($config.weather.locations)) {
    $fsrc = @($loc.forecast_sources | Where-Object { $_ })
    $wsrc = @($loc.warning_sources | Where-Object { $_ })
    $entry = [ordered]@{ id = [string]$loc.id; display_area = [string]$loc.display_area; scripted = ($fsrc.Count + $wsrc.Count) -gt 0 }
    if (-not $entry.scripted) {
        $entry.note = '没有配置固定来源，按搜索流程采集。'
        Add-Rainbow $entry $loc
        $out.locations += $entry
        continue
    }
    $attempts = [System.Collections.Generic.List[object]]::new()

    # Forecast: non-demoted sources first, then demoted ones; fill field by field.
    $forecast = [ordered]@{}
    foreach ($f in $fields) { $forecast[$f] = $null }
    $ordered = @($fsrc | Where-Object { -not (Test-Degraded (Get-WsSourceKey $_ $loc)) }) + @($fsrc | Where-Object { Test-Degraded (Get-WsSourceKey $_ $loc) })
    foreach ($src in $ordered) {
        if (@($fields | Where-Object { $null -eq $forecast[$_] }).Count -eq 0) { break }
        $a = Invoke-Source $src $loc
        $attempts.Add($a)
        if ($a.parse -ne 'ok' -or $a.timely -eq 'stale' -or -not $a.data) { continue }
        foreach ($f in $fields) {
            if ($null -eq $forecast[$f] -and $null -ne $a.data[$f]) {
                $forecast[$f] = [ordered]@{ value = $a.data[$f]; source = $a.source; language = $a.data.language }
            }
        }
    }
    $missing = @($fields | Where-Object { $null -eq $forecast[$_] })
    $forecast.complete = ($fsrc.Count -gt 0 -and $missing.Count -eq 0)
    $forecast.missing = $missing

    # Warnings: try every source. The answer is the first source, in configured
    # order, with a definite state (active / none) and no unverified code names;
    # the next definite one is the cross-check. A source with unknown codes or
    # partial coverage never answers on its own: without a confirming source
    # the state is "unconfirmed" and the Collector verifies by hand.
    $warning = [ordered]@{ status = 'unconfirmed'; items = @(); lifted_today = @(); source = $null; data_time = $null; cross_check = $null; note = $null }
    $candidates = @()
    foreach ($src in $wsrc) {
        $a = Invoke-Source $src $loc
        $attempts.Add($a)
        if ($a.state -in 'ok', 'attention' -and $a.data) { $candidates += $a }
    }
    $definite = @($candidates | Where-Object { $_.data.status -in 'active', 'none' })
    # Partial coverage: what was found is real, but other kinds may be missing,
    # so it is not a complete answer either.
    $answer = @($definite | Where-Object { @($_.data.unverified_codes).Count -eq 0 -and $_.data.coverage -ne 'partial' }) | Select-Object -First 1
    $doubtful = @($candidates | Where-Object { @($_.data.unverified_codes).Count -gt 0 -or $_.data.coverage -eq 'partial' })
    if ($answer) {
        $warning.status = $answer.data.status; $warning.items = $answer.data.items; $warning.lifted_today = $answer.data.lifted_today
        $warning.source = $answer.source; $warning.data_time = $answer.data_time
        $other = @($definite | Where-Object { $_ -ne $answer }) | Select-Object -First 1
        if ($other) {
            $cmp = Compare-WarningResults $answer.data $other.data
            $warning.cross_check = [ordered]@{ with = $other.source; agree = $cmp.agree; detail = $cmp.detail }
        }
        if ($doubtful.Count) { $warning.note = "已用 $($answer.source) 的结果；$(@($doubtful | ForEach-Object { "$($_.source)：$($_.detail)" }) -join '；')" }
    }
    elseif ($candidates.Count) {
        # Only doubtful data: keep what was seen for the Collector, but do not claim it.
        $first = $candidates[0]
        $warning.items = $first.data.items; $warning.source = $first.source; $warning.data_time = $first.data_time
        $warning.note = "没有能独立确认的警报来源：$(@($doubtful | ForEach-Object { "$($_.source)：$($_.detail)" }) -join '；')"
    }
    elseif ($wsrc.Count -eq 0) { $warning.status = 'not_configured' }
    $warning.text = switch ($warning.status) {
        'active' { (@($warning.items | ForEach-Object { $_.name }) -join '、') + ' 发布中' }
        'none' { '没有发布中的警报・注意報' }
        'not_configured' { '没有配置警报来源' }
        default { if ($warning.note) { "未能确认（$($warning.note)）" } else { '未能确认（警报来源都没有取到可用数据）' } }
    }

    # Evidence-shaped sources (name / url / supporting_fact) for the Collector.
    $used = @($attempts | Where-Object { $_.state -in 'ok', 'attention' -and $_.data })
    $entry.sources = @($used | ForEach-Object {
            $d = $_.data
            [ordered]@{ name = Get-SourceName $_.type; url = $_.url; supporting_fact = "$(Get-WsSummary $_)（$($_.data_time)）" }
        })
    $entry.forecast = $forecast
    $entry.warning = $warning
    $entry.attempts = @($attempts | ForEach-Object { $x = [ordered]@{}; foreach ($k in $_.Keys) { if ($k -ne 'data') { $x[$k] = $_[$k] } }; $x })
    Add-Rainbow $entry $loc
    $out.locations += $entry
}

# ---------------------------------------------------------------- write
function Write-JsonAtomic([string]$Path, $Object) {
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = "$Path.$PID.tmp"
    [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $Object -Depth 12), $Utf8NoBom)
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}
Write-JsonAtomic $OutFile $out
try { Write-JsonAtomic $HealthPath $health } catch { Write-Output "WEATHER_FETCH_WARNING: cannot save source health: $($_.Exception.Message)" }

$scripted = @($out.locations | Where-Object { $_.scripted })
$summary = @($scripted | ForEach-Object { "$($_.display_area): forecast=$(if ($_.forecast.complete) { 'complete' } else { 'missing ' + ($_.forecast.missing -join '/') }) warning=$($_.warning.status)" }) -join '; '
$rainbows = @($out.locations | Where-Object { $_.rainbow -and $_.rainbow.status -eq 'possible' } | ForEach-Object { $_.display_area })
if ($rainbows.Count) { $summary += "; rainbow possible: $($rainbows -join ', ')" }
Write-Output "WEATHER_FETCH: $OutFile scripted=$($scripted.Count)/$(@($out.locations).Count) $summary"
exit 0

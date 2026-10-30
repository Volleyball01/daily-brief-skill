#Requires -Version 7.0
<#
.SYNOPSIS
  Adds deterministic weather extras to each region of the brief's weather
  section: sunrise/sunset, moon phase, US AQI, UV index and humidity, fixed
  for the day by a snapshot.

.DESCRIPTION
  Sunrise/sunset and moon phase are computed locally from the date and the
  location's latitude/longitude (config weather.locations[]). The air line,
  UV index and humidity come from the free Open-Meteo APIs, which serve model
  forecasts (CAMS for air quality), not station measurements:
    - air: the highest hourly us_aqi (US EPA AQI, computed by Open-Meteo
      as the largest of the PM2.5, PM10, O3, NO2, SO2 and CO indexes) from
      06:00 to 21:00 local time, rounded half away from zero, with the EPA
      category of that integer. At least 12 of the 16 hours (75%, the usual
      EPA completeness rule for averages) must have a value; with 12-15 the
      line says how many hours it covers and that the value is the peak of
      those hours. Missing hours are never read as 0.
    - UV: the day's highest hourly UV index; humidity: the 06–21 h range.
  An Open-Meteo item without a value still gets a line, so the email can show
  why: 暂不可用 (request failed or offline), 今日暂无数据 (no value at all),
  or for air 数据不足（白天仅 N/16 小时有预测） (1-11 hours). The reason is
  also recorded in the snapshot.

  The lines are written by this script, never by the writing agent:
    - 日出日落：06:17 / 17:12
    - 月相：🌔 盈凸月 · 78%
    - 空气质量：良好 · 美标 AQI 42（白天预测最高）
      (12-15 hours: 良好 · 美标 AQI 42（预测仅覆盖白天 13/16 小时，为已覆盖时段最高值）)
    - 紫外线：中等 · 3
    - 湿度：45–78%
    - 环境数据来源：Open-Meteo 模型预报（空气质量、紫外线、湿度）；空气质量为 Copernicus CAMS 模型预报的美标 AQI，非监测站实测
  The source line names only the Open-Meteo items that have a value (none: no
  source line); the region's own "- 来源：" line stays the source of the rest
  of the block. Each "### <display_area>" block of the weather section is one
  region; a section without such blocks is left alone.

  Snapshot (-SnapshotPath, finalize passes <evidence root>/<date>/weather-extras.json):
  the first run records, per location (display_area + coordinates) and for
  the date and time zone, every line it wrote and why any item is missing.
  Later runs rebuild the lines from the snapshot without any request, so
  Check and Approve write the same bytes whatever the network does. A
  location whose name or coordinates changed, or a changed time zone, is
  computed afresh; matching locations are reused. A failed or offline first
  run is final for the day as well; an item that fails but already has a
  value in the brief keeps it and is recorded (an air line is kept only in
  the current 美标 AQI wording, and never from a brief whose snapshot is of
  an older schema). Without -SnapshotPath nothing is
  cached. With -Frozen (finalize Approve) nothing is ever computed: a region
  without a matching current snapshot entry is left exactly as reviewed.

  Re-running never duplicates lines. Regions without coordinates are left
  alone. The script never fails the run: it always exits 0 and reports
  WEATHER_EXTRAS lines, except for invalid arguments (exit 2). Files are
  replaced atomically (temp file + rename).

.PARAMETER BriefPath
  The formal brief Markdown file.
.PARAMETER Date
  yyyy-MM-dd, the brief date.
.PARAMETER ConfigPath
  The brief config (weather.locations, timezone).
.PARAMETER SnapshotPath
  Optional. The day's snapshot JSON file.
.PARAMETER Offline
  Skip the Open-Meteo requests (tests, or no network). With -SnapshotPath the
  offline result is recorded and kept for the day like any other first run.
.PARAMETER Frozen
  Rebuild lines from a current snapshot only; never fetch, compute or write
  the snapshot (used by finalize -Mode Approve).
#>

param(
    [Parameter(Mandatory = $true)][string]$BriefPath,
    [Parameter(Mandatory = $true)][string]$Date,
    [Parameter(Mandatory = $true)][string]$ConfigPath,
    [string]$SnapshotPath,
    [switch]$Offline,
    [switch]$Frozen
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$Inv = [cultureinfo]::InvariantCulture

# 4: an item without a value gets a status line; 3 dropped it; 1 and 2 held China HJ 633 estimates.
$SnapshotVersion = 4
$AirFirstHour = 6; $AirLastHour = 21   # daytime window, local time, both included
$AirMinHours = 12                      # 75% of the window
$LineOrder = @('日出日落', '月相', '空气质量', '紫外线', '湿度')
$OpenMeteoItems = @('空气质量', '紫外线', '湿度')
$SourceLabel = '环境数据来源'
$Unavailable = '暂不可用'; $NoData = '今日暂无数据'
$ExtraLabels = $LineOrder + $SourceLabel
$ExtraLinePattern = '^\s*[-*+]\s+(' + ($ExtraLabels -join '|') + ')：(.*)$'

function Get-JulianDay([datetime]$utc) {
    return ($utc - [datetime]::new(2000, 1, 1, 12, 0, 0, [DateTimeKind]::Utc)).TotalDays + 2451545.0
}

function ConvertFrom-JulianDay([double]$jd) {
    return [datetime]::new(2000, 1, 1, 12, 0, 0, [DateTimeKind]::Utc).AddDays($jd - 2451545.0)
}

function Get-SunTimes {
    # Sunrise equation (NOAA-style approximation, about one minute).
    # Returns $null for polar day/night.
    param([datetime]$Day, [double]$Lat, [double]$Lon, [TimeZoneInfo]$Zone)
    $rad = [math]::PI / 180
    $jd0 = Get-JulianDay ([datetime]::new($Day.Year, $Day.Month, $Day.Day, 0, 0, 0, [DateTimeKind]::Utc))
    $n = [math]::Ceiling($jd0 - 2451545.0 + 0.0008)
    $jStar = $n - $Lon / 360.0
    $m = (357.5291 + 0.98560028 * $jStar) % 360
    $c = 1.9148 * [math]::Sin($m * $rad) + 0.0200 * [math]::Sin(2 * $m * $rad) + 0.0003 * [math]::Sin(3 * $m * $rad)
    $lambda = ($m + $c + 180 + 102.9372) % 360
    $transit = 2451545.0 + $jStar + 0.0053 * [math]::Sin($m * $rad) - 0.0069 * [math]::Sin(2 * $lambda * $rad)
    $sinDec = [math]::Sin($lambda * $rad) * [math]::Sin(23.4397 * $rad)
    $cosDec = [math]::Cos([math]::Asin($sinDec))
    $cosW = ([math]::Sin(-0.833 * $rad) - [math]::Sin($Lat * $rad) * $sinDec) / ([math]::Cos($Lat * $rad) * $cosDec)
    if ([math]::Abs($cosW) -gt 1) { return $null }
    $w = [math]::Acos($cosW) / $rad
    $rise = [TimeZoneInfo]::ConvertTimeFromUtc((ConvertFrom-JulianDay ($transit - $w / 360)), $Zone)
    $set = [TimeZoneInfo]::ConvertTimeFromUtc((ConvertFrom-JulianDay ($transit + $w / 360)), $Zone)
    return [pscustomobject]@{ Rise = $rise.ToString('HH:mm'); Set = $set.ToString('HH:mm') }
}

function Get-MoonPhase {
    # Mean synodic month from the new moon of 2000-01-06 18:14 UTC; within about a day.
    param([datetime]$Day, [TimeZoneInfo]$Zone)
    $synodic = 29.530588853
    $localNoon = [datetime]::new($Day.Year, $Day.Month, $Day.Day, 12, 0, 0, [DateTimeKind]::Unspecified)
    $jd = Get-JulianDay ([TimeZoneInfo]::ConvertTimeToUtc($localNoon, $Zone))
    $age = (($jd - 2451550.26) % $synodic + $synodic) % $synodic
    $names = @('新月', '蛾眉月', '上弦月', '盈凸月', '满月', '亏凸月', '下弦月', '残月')
    $icons = @('🌑', '🌒', '🌓', '🌔', '🌕', '🌖', '🌗', '🌘')
    $index = [int][math]::Floor(($age + $synodic / 16) / ($synodic / 8)) % 8
    $lit = [math]::Round((1 - [math]::Cos(2 * [math]::PI * $age / $synodic)) / 2 * 100)
    return "$($icons[$index]) $($names[$index]) · $lit%"
}

function Get-UsAqiGrade([int]$value) {
    # US EPA AQI category names in Chinese.
    if ($value -le 50) { return '良好' } elseif ($value -le 100) { return '中等' } elseif ($value -le 150) { return '对敏感人群不健康' }
    elseif ($value -le 200) { return '不健康' } elseif ($value -le 300) { return '非常不健康' } else { return '危险' }
}

function Get-UvText([double]$uv) {
    $label = if ($uv -lt 3) { '低' } elseif ($uv -lt 6) { '中等' } elseif ($uv -lt 8) { '高' } elseif ($uv -lt 11) { '很高' } else { '极高' }
    return "$label · $([math]::Round($uv))"
}

function Invoke-OpenMeteo {
    # Test seam: $env:DAILY_BRIEF_TEST_OPEN_METEO names a directory standing in
    # for the network. Each request is logged to requests.log and answered from
    # <kind>_<lat>_<lon>.json or <kind>.json; no file = a network failure.
    param([string]$Kind, [string]$Url, [double]$Lat, [double]$Lon)
    $seam = $env:DAILY_BRIEF_TEST_OPEN_METEO
    if ($seam) {
        $tag = [string]::Format($Inv, '{0}_{1}', $Lat, $Lon)
        [IO.File]::AppendAllText((Join-Path $seam 'requests.log'), "$Kind $tag`n")
        foreach ($name in @("${Kind}_$tag.json", "$Kind.json")) {
            $p = Join-Path $seam $name
            if (Test-Path -LiteralPath $p -PathType Leaf) { return (Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json) }
        }
        throw "simulated network failure ($Kind)"
    }
    return Invoke-RestMethod -Uri $Url -TimeoutSec 10
}

function ConvertTo-Reading($v) {
    # A finite, non-negative number, or $null.
    $d = 0.0
    if ($null -eq $v -or -not [double]::TryParse([string]$v, [Globalization.NumberStyles]::Float, $Inv, [ref]$d) -or [double]::IsNaN($d) -or [double]::IsInfinity($d) -or $d -lt 0) { return $null }
    return $d
}

function Get-HourlyByLocalHour {
    # Valid readings of $Day by local hour ($From..$To): @{ hour = value }.
    # Open-Meteo writes hourly.time as wall time at one fixed utc_offset_seconds
    # for the whole request (it ignores DST changes), so each time is turned
    # into the location's real local time first. Unreadable times or values
    # and other dates are skipped; a repeated hour keeps its larger value.
    param($Times, $Values, [string]$Day, [TimeZoneInfo]$Zone, $OffsetSeconds, [int]$From = 0, [int]$To = 23)
    $out = @{}
    $times = @($Times); $values = @($Values); $off = 0
    $shift = [int]::TryParse([string]$OffsetSeconds, [ref]$off)
    for ($i = 0; $i -lt [math]::Min($times.Count, $values.Count); $i++) {
        $t = $times[$i]
        $s = if ($t -is [datetime]) { $t.ToString('yyyy-MM-ddTHH:mm', $Inv) } else { [string]$t }
        $dt = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($s, 'yyyy-MM-ddTHH:mm', $Inv, [Globalization.DateTimeStyles]::None, [ref]$dt)) { continue }
        if ($shift) { $dt = [TimeZoneInfo]::ConvertTimeFromUtc([datetime]::SpecifyKind($dt.AddSeconds(-$off), [DateTimeKind]::Utc), $Zone) }
        if ($dt.ToString('yyyy-MM-dd', $Inv) -ne $Day -or $dt.Hour -lt $From -or $dt.Hour -gt $To) { continue }
        $d = ConvertTo-Reading $values[$i]
        if ($null -ne $d -and (-not $out.ContainsKey($dt.Hour) -or $d -gt $out[$dt.Hour])) { $out[$dt.Hour] = $d }
    }
    return $out
}

function Test-HasValue([string]$Line) {
    # A real reading, not one of the status lines.
    return [bool]$Line -and $Line -notmatch '^(暂不可用|今日暂无数据|数据不足)'
}

function Get-AirAndUv {
    # Daytime peak of the hourly US AQI and the day's peak UV index. A problem
    # with the air data never costs the UV index of the same response.
    param([double]$Lat, [double]$Lon, [string]$TimeZoneId, [string]$Day, [TimeZoneInfo]$Zone)
    $url = [string]::Format($Inv, 'https://air-quality-api.open-meteo.com/v1/air-quality?latitude={0}&longitude={1}&hourly=us_aqi,uv_index', $Lat, $Lon) +
        "&timezone=$([uri]::EscapeDataString($TimeZoneId))&start_date=$Day&end_date=$Day"
    $r = Invoke-OpenMeteo -Kind 'air-quality' -Url $url -Lat $Lat -Lon $Lon
    $uv = @(@($r.hourly.uv_index) | ForEach-Object { ConvertTo-Reading $_ } | Where-Object { $null -ne $_ })
    $air = $null; $airMissing = $null; $airHours = 0; $airReadable = $true
    try {
        $hours = Get-HourlyByLocalHour $r.hourly.time $r.hourly.us_aqi $Day $Zone $r.utc_offset_seconds $AirFirstHour $AirLastHour
        $need = $AirLastHour - $AirFirstHour + 1
        $airHours = $hours.Count
        if ($hours.Count -ge $AirMinHours) {
            # Round once, half away from zero (EPA reports whole numbers); the category follows the shown number.
            $peak = [int][math]::Round(($hours.Values | Measure-Object -Maximum).Maximum, 0, [MidpointRounding]::AwayFromZero)
            $air = [ordered]@{ index = 'us_aqi'; window = ('{0:D2}:00-{1:D2}:00' -f $AirFirstHour, $AirLastHour); hours = $hours.Count; of = $need; max = $peak; grade = (Get-UsAqiGrade $peak) }
        }
        else { $airMissing = "insufficient data: us_aqi $($hours.Count)/$need daytime hours (need $AirMinHours)" }
    }
    catch { $airMissing = "unreadable air data: $($_.Exception.Message)"; $airReadable = $false }
    return [pscustomobject]@{ Air = $air; AirMissing = $airMissing; AirHours = $airHours; AirReadable = $airReadable; Uv = $(if ($uv.Count) { ($uv | Measure-Object -Maximum).Maximum } else { $null }) }
}

function Get-Humidity {
    # Daytime (06–21 h) relative humidity range from the Open-Meteo forecast, or $null.
    param([double]$Lat, [double]$Lon, [string]$TimeZoneId, [string]$Day, [TimeZoneInfo]$Zone)
    $url = [string]::Format($Inv, 'https://api.open-meteo.com/v1/forecast?latitude={0}&longitude={1}&hourly=relative_humidity_2m', $Lat, $Lon) +
        "&timezone=$([uri]::EscapeDataString($TimeZoneId))&start_date=$Day&end_date=$Day"
    $r = Invoke-OpenMeteo -Kind 'forecast' -Url $url -Lat $Lat -Lon $Lon
    $values = @((Get-HourlyByLocalHour $r.hourly.time $r.hourly.relative_humidity_2m $Day $Zone $r.utc_offset_seconds 6 21).Values)
    if ($values.Count -eq 0) { return $null }
    $stats = $values | Measure-Object -Minimum -Maximum
    return "$([math]::Round($stats.Minimum))–$([math]::Round($stats.Maximum))%"
}

function New-LocationEntry {
    # One location's lines for the day. An item that cannot be fetched keeps
    # the value already in the brief ($Existing), if any; otherwise it gets a
    # status line.
    param($Loc, [hashtable]$Existing, [datetime]$Day, [TimeZoneInfo]$Zone, [string]$TimeZoneId)
    $lat = [double]$Loc.latitude; $lon = [double]$Loc.longitude
    $lines = [ordered]@{}; $missing = [ordered]@{}; $kept = @(); $detail = [ordered]@{}
    $sun = Get-SunTimes -Day $Day -Lat $lat -Lon $lon -Zone $Zone
    if ($sun) { $lines['日出日落'] = "$($sun.Rise) / $($sun.Set)" } else { $missing['日出日落'] = 'polar day or night' }
    $lines['月相'] = Get-MoonPhase -Day $Day -Zone $Zone
    $fetched = @{}; $status = @{}
    if ($Offline) { foreach ($k in $OpenMeteoItems) { $missing[$k] = 'offline'; $status[$k] = $Unavailable } }
    else {
        try {
            $au = Get-AirAndUv -Lat $lat -Lon $lon -TimeZoneId $TimeZoneId -Day $Date -Zone $Zone
            if ($au.Air) {
                $note = if ($au.Air.hours -lt $au.Air.of) { "预测仅覆盖白天 $($au.Air.hours)/$($au.Air.of) 小时，为已覆盖时段最高值" } else { '白天预测最高' }
                $fetched['空气质量'] = "$($au.Air.grade) · 美标 AQI $($au.Air.max)（$note）"; $detail['air'] = $au.Air
            }
            else {
                $missing['空气质量'] = $au.AirMissing
                $status['空气质量'] = if (-not $au.AirReadable) { $Unavailable } elseif ($au.AirHours -gt 0) { "数据不足（白天仅 $($au.AirHours)/$($AirLastHour - $AirFirstHour + 1) 小时有预测）" } else { $NoData }
            }
            if ($null -ne $au.Uv) { $fetched['紫外线'] = Get-UvText $au.Uv; $detail['uv_max'] = $au.Uv } else { $missing['紫外线'] = 'no data'; $status['紫外线'] = $NoData }
        }
        catch {
            $missing['空气质量'] = "network: $($_.Exception.Message)"; $missing['紫外线'] = $missing['空气质量']
            $status['空气质量'] = $Unavailable; $status['紫外线'] = $Unavailable
        }
        try {
            $h = Get-Humidity -Lat $lat -Lon $lon -TimeZoneId $TimeZoneId -Day $Date -Zone $Zone
            if ($h) { $fetched['湿度'] = $h } else { $missing['湿度'] = 'no data'; $status['湿度'] = $NoData }
        }
        catch { $missing['湿度'] = "network: $($_.Exception.Message)"; $status['湿度'] = $Unavailable }
    }
    foreach ($k in $OpenMeteoItems) {
        if ($fetched.ContainsKey($k)) { $lines[$k] = $fetched[$k]; continue }
        if ($Existing.ContainsKey($k) -and (Test-HasValue $Existing[$k])) {
            # An air line from an older calculation (an older snapshot schema,
            # or any wording other than the current 美标 AQI) is not carried over.
            if ($k -eq '空气质量' -and ($script:OldSchema -or $Existing[$k] -notmatch '美标 AQI')) { $missing[$k] = "$($missing[$k]); older air line in the brief not kept" }
            else { $lines[$k] = $Existing[$k]; $kept += $k; $missing.Remove($k); continue }
        }
        $lines[$k] = $status[$k]
    }
    $entry = [ordered]@{
        display_area = [string]$Loc.display_area; latitude = $lat; longitude = $lon
        mode = $(if ($Offline) { 'offline' } else { 'online' })
        lines = $lines; missing = $missing; kept_from_brief = $kept; detail = $detail
    }
    return ($entry | ConvertTo-Json -Depth 6 | ConvertFrom-Json)
}

function Get-EntryLines($Entry) {
    $out = @()
    foreach ($k in $LineOrder) {
        $v = $Entry.lines.$k
        if ($v) { $out += "- ${k}：$v" }
    }
    $om = @($OpenMeteoItems | Where-Object { Test-HasValue $Entry.lines.$_ })
    if ($om.Count) {
        $note = if (Test-HasValue $Entry.lines.'空气质量') { '；空气质量为 Copernicus CAMS 模型预报的美标 AQI，非监测站实测' } else { '' }
        $out += "- ${SourceLabel}：Open-Meteo 模型预报（$($om -join '、')）$note"
    }
    return , $out
}

function Write-FileAtomic([string]$Path, [string]$Content) {
    $tmp = "$Path.tmp-$PID"
    [IO.File]::WriteAllText($tmp, $Content, $Utf8NoBom)
    [IO.File]::Move($tmp, $Path, $true)
}

function Read-Snapshot([string]$Path, [string]$TimeZoneId) {
    # Returns @{ Snapshot; Note; OldSchema }. A snapshot of another schema,
    # date or time zone is not used.
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @{ Snapshot = $null; Note = 'new snapshot'; OldSchema = $false } }
    try { $s = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { return @{ Snapshot = $null; Note = 'snapshot unreadable, rebuilt'; OldSchema = $false } }
    if ($s.schema_version -ne $SnapshotVersion) {
        return @{ Snapshot = $null; Note = "snapshot schema $($s.schema_version) superseded by $SnapshotVersion, rebuilt"; OldSchema = $true }
    }
    if ([string]$s.date -ne $Date -or [string]$s.timezone -ne $TimeZoneId) {
        return @{ Snapshot = $null; Note = 'snapshot stale (date or time zone), rebuilt'; OldSchema = $false }
    }
    return @{ Snapshot = $s; Note = 'from snapshot'; OldSchema = $false }
}

if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') { Write-Output "WEATHER_EXTRAS: invalid -Date '$Date'"; exit 2 }
if (-not (Test-Path -LiteralPath $BriefPath -PathType Leaf)) { Write-Output "WEATHER_EXTRAS: SKIPPED (brief not found)"; exit 0 }

try {
    $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $timeZoneId = [string]$config.timezone
    $zone = [TimeZoneInfo]::FindSystemTimeZoneById($timeZoneId)
    $day = [datetime]::ParseExact($Date, 'yyyy-MM-dd', $null)
    $locations = @($config.weather.locations | Where-Object { $null -ne $_.latitude -and $null -ne $_.longitude })

    $text = [IO.File]::ReadAllText($BriefPath)
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [System.Collections.Generic.List[string]]::new([string[]]($text -split "`r?`n"))

    $weatherStart = -1; $weatherEnd = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($weatherStart -lt 0 -and $lines[$i] -match '^##\s.*今日天气') { $weatherStart = $i; continue }
        if ($weatherStart -ge 0 -and $lines[$i] -match '^##\s') { $weatherEnd = $i; break }
    }
    if ($weatherStart -lt 0) { Write-Output 'WEATHER_EXTRAS: SKIPPED (no weather section)'; exit 0 }
    if ($locations.Count -eq 0) { Write-Output 'WEATHER_EXTRAS: SKIPPED (no location has latitude/longitude)'; exit 0 }

    # Region blocks: "### <display_area>", or the whole section for a single-location brief.
    $blocks = @()
    for ($i = $weatherStart + 1; $i -lt $weatherEnd; $i++) {
        if ($lines[$i] -match '^###\s+(.+?)\s*$') { $blocks += [pscustomobject]@{ Name = $Matches[1]; Start = $i } }
    }
    if ($blocks.Count -eq 0) { Write-Output 'WEATHER_EXTRAS: SKIPPED (no ### region block in the weather section)'; exit 0 }

    $read = Read-Snapshot $SnapshotPath $timeZoneId
    $snapshot = $read.Snapshot
    $script:OldSchema = $read.OldSchema
    if ($Frozen -and $null -eq $snapshot) {
        # Approve never computes: the brief stays exactly as it was reviewed.
        Write-Output "WEATHER_EXTRAS: frozen, no current snapshot ($($read.Note -replace ', rebuilt$', '')); brief left as reviewed"
        exit 0
    }
    $entries = [System.Collections.Generic.List[object]]::new()
    $snapshotChanged = ($null -eq $snapshot)

    # Work bottom-up so earlier indexes stay valid.
    $report = @()
    for ($b = $blocks.Count - 1; $b -ge 0; $b--) {
        $start = $blocks[$b].Start
        $end = if ($b + 1 -lt $blocks.Count) { $blocks[$b + 1].Start } else { $weatherEnd }
        $loc = $locations | Where-Object { [string]$_.display_area -eq $blocks[$b].Name } | Select-Object -First 1
        if ($null -eq $loc -and $blocks.Count -eq 1 -and $locations.Count -eq 1) { $loc = $locations[0] }
        if ($null -eq $loc) { $report += "WEATHER_EXTRAS: $($blocks[$b].Name) skipped (no coordinates)"; continue }

        $entry = $null; $origin = $read.Note
        if ($snapshot) {
            $entry = @($snapshot.locations) | Where-Object {
                [string]$_.display_area -eq [string]$loc.display_area -and [double]$_.latitude -eq [double]$loc.latitude -and [double]$_.longitude -eq [double]$loc.longitude
            } | Select-Object -First 1
            if ($null -eq $entry -and $Frozen) { $report += "WEATHER_EXTRAS: $($blocks[$b].Name) frozen, not in snapshot; left as reviewed"; continue }
            if ($null -eq $entry) { $origin = 'location changed, computed'; $snapshotChanged = $true }
        }

        $existing = @{}
        for ($i = $end - 1; $i -gt $start; $i--) {
            if ($lines[$i] -match $ExtraLinePattern) {
                if ($Matches[1] -ne $SourceLabel -and -not $existing.ContainsKey($Matches[1])) { $existing[$Matches[1]] = $Matches[2].Trim() }
                $lines.RemoveAt($i); $end--
            }
        }
        if ($null -eq $entry) { $entry = New-LocationEntry -Loc $loc -Existing $existing -Day $day -Zone $zone -TimeZoneId $timeZoneId }
        $entries.Insert(0, $entry)

        $extra = Get-EntryLines $entry
        $insertAt = $start + 1
        for ($i = $start + 1; $i -lt $end; $i++) { if ($lines[$i] -match '^\s*[-*+]\s+\S') { $insertAt = $i + 1 } }
        $lines.InsertRange($insertAt, [string[]]$extra)

        $parts = 'sun+moon'
        foreach ($pair in @(@('空气质量', 'air'), @('紫外线', 'uv'), @('湿度', 'humidity'))) { if (Test-HasValue $entry.lines.($pair[0])) { $parts += "+$($pair[1])" } }
        $miss = @($entry.missing.PSObject.Properties | ForEach-Object { "$($_.Name)=$($_.Value)" })
        $tail = "($origin)" + $(if ($miss.Count) { "; missing: $($miss -join '; ')" } else { '' }) + $(if (@($entry.kept_from_brief).Count) { "; kept from brief: $(@($entry.kept_from_brief) -join ',')" } else { '' })
        $report += "WEATHER_EXTRAS: $($blocks[$b].Name) $parts $tail"
    }

    if ($SnapshotPath -and -not $Frozen -and $entries.Count -gt 0) {
        if (-not $snapshotChanged -and @($snapshot.locations).Count -ne $entries.Count) { $snapshotChanged = $true }
        if ($snapshotChanged) {
            $now = [DateTimeOffset]::Now.ToString('o')
            $doc = [ordered]@{
                schema_version = $SnapshotVersion
                date = $Date
                timezone = $timeZoneId
                created_at = $(if ($snapshot -and $snapshot.created_at) { [string]$snapshot.created_at } else { $now })
                updated_at = $now
                sources = [ordered]@{
                    '日出日落' = 'local sunrise equation from the configured coordinates'
                    '月相' = 'local mean synodic month calculation'
                    '空气质量' = 'Open-Meteo Air Quality API (CAMS model forecast): highest hourly us_aqi (US EPA AQI as computed by Open-Meteo, from Copernicus CAMS forecasts) from 06:00 to 21:00 local time, at least 12 of 16 hours, rounded half away from zero; EPA category; not a station measurement'
                    '紫外线' = 'Open-Meteo Air Quality API: highest hourly UV index forecast'
                    '湿度' = 'Open-Meteo Forecast API: 06-21 h relative humidity range'
                }
                locations = @($entries)
            }
            $dir = Split-Path -Parent $SnapshotPath
            if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            Write-FileAtomic $SnapshotPath ($doc | ConvertTo-Json -Depth 8)
        }
    }

    $newText = $lines -join $nl
    if ($newText -ne $text) { Write-FileAtomic $BriefPath $newText }
    [array]::Reverse($report)
    $report | ForEach-Object { Write-Output $_ }
}
catch {
    Write-Output "WEATHER_EXTRAS: SKIPPED ($($_.Exception.Message))"
}
exit 0

#Requires -Version 7.0
<#
.SYNOPSIS
  Adds deterministic weather extras to each region of the brief's weather
  section: sunrise/sunset, moon phase, particulate estimate, UV index and
  humidity, fixed for the day by a snapshot.

.DESCRIPTION
  Sunrise/sunset and moon phase are computed locally from the date and the
  location's latitude/longitude (config weather.locations[]). The air line,
  UV index and humidity come from the free Open-Meteo APIs, which serve model
  forecasts (CAMS for air quality), not station measurements:
    - air: the larger of the PM2.5 and PM10 individual indexes (IAQI) of
      China HJ 633—2026 (in force since 2026-03-01), from the forecast
      daily means: each mean needs at least 20 valid hours of the day
      (GB 3095—2026 table 4, applied by analogy), is rounded to an integer
      (GB/T 8170, half to even), and the IAQI is rounded up. The other four
      pollutants of a full AQI (SO2, NO2, O3, CO) are not included, so the
      line says 颗粒物估算指数, never AQI. Too few valid hours: no air line,
      the reason goes to the snapshot.
    - UV: the day's highest hourly UV index; humidity: the 06–21 h range.

  The lines are written by this script, never by the writing agent:
    - 日出日落：06:17 / 17:12
    - 月相：🌔 盈凸月 · 78%
    - 空气质量：良 · 颗粒物估算指数 84
    - 紫外线：中等 · 3
    - 湿度：45–78%
    - 环境数据来源：Open-Meteo 模型预报（空气质量、紫外线、湿度）
  The source line names only the Open-Meteo items present; the region's own
  "- 来源：" line stays the source of the rest of the block.

  Snapshot (-SnapshotPath, finalize passes <evidence root>/<date>/weather-extras.json):
  the first run records, per location (display_area + coordinates) and for
  the date and time zone, every line it wrote and why any item is missing.
  Later runs rebuild the lines from the snapshot without any request, so
  Check and Approve write the same bytes whatever the network does. A
  location whose name or coordinates changed, or a changed time zone, is
  computed afresh; matching locations are reused. A failed or offline first
  run is final for the day as well; an item that fails but is already in the
  brief is kept and recorded (an air line is kept only from a brief whose
  snapshot was not of an older schema). Without -SnapshotPath nothing is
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

# 2: HJ 633—2026 breakpoints and the 20-valid-hour rule (1 used HJ 633—2012).
$SnapshotVersion = 2
$AirStandard = 'HJ 633—2026'
$Pm25Breakpoints = @(0, 35, 60, 115, 150, 250, 350, 500)   # 24-hour mean, μg/m³ (HJ 633—2026 table 3)
$Pm10Breakpoints = @(0, 50, 120, 250, 350, 420, 500, 600)  # 24-hour mean, μg/m³
$MinValidHours = 20                                        # GB 3095—2026 table 4, daily mean
$LineOrder = @('日出日落', '月相', '空气质量', '紫外线', '湿度')
$OpenMeteoItems = @('空气质量', '紫外线', '湿度')
$SourceLabel = '环境数据来源'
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

function Get-Iaqi {
    # HJ 633—2026 formula (1) for an integer daily mean (μg/m³), rounded up
    # (4.2.6) and kept within the 1–500 range of the index (4.1.1).
    param([int]$Value, [double[]]$Breakpoints)
    $index = @(0, 50, 100, 150, 200, 300, 400, 500)
    $raw = 500
    for ($i = 1; $i -lt $Breakpoints.Count; $i++) {
        if ($Value -le $Breakpoints[$i]) {
            $raw = ($index[$i] - $index[$i - 1]) / ($Breakpoints[$i] - $Breakpoints[$i - 1]) * ($Value - $Breakpoints[$i - 1]) + $index[$i - 1]
            break
        }
    }
    # Round to 9 places first so a value like 50.0000000001 from binary floating point is not pushed to 51.
    return [int][math]::Min(500, [math]::Max(1, [math]::Ceiling([math]::Round($raw, 9))))
}

function Get-DailyMean {
    # Mean of the valid hours of $Day for one pollutant: finite, not negative,
    # one value per hour of that date. Returns @{ Mean (GB/T 8170 integer); Hours }
    # or @{ Mean = $null; Hours; Reason } when fewer than $MinValidHours remain.
    param($Times, $Values, [string]$Day, [string]$Name)
    $seen = @{}
    $times = @($Times); $values = @($Values)
    for ($i = 0; $i -lt [math]::Min($times.Count, $values.Count); $i++) {
        $t = [string]$times[$i]; $v = $values[$i]
        if (-not $t.StartsWith("${Day}T") -or $null -eq $v) { continue }
        $d = 0.0
        if (-not [double]::TryParse([string]$v, [Globalization.NumberStyles]::Float, $Inv, [ref]$d) -or [double]::IsNaN($d) -or [double]::IsInfinity($d) -or $d -lt 0) { continue }
        $hour = $t.Substring(11, 2)
        if (-not $seen.ContainsKey($hour)) { $seen[$hour] = $d }
    }
    if ($seen.Count -lt $MinValidHours) {
        return @{ Mean = $null; Hours = $seen.Count; Reason = "$Name $($seen.Count)/24 valid hours (need $MinValidHours)" }
    }
    $mean = ($seen.Values | Measure-Object -Average).Average
    return @{ Mean = [int][math]::Round($mean, 0, [MidpointRounding]::ToEven); Hours = $seen.Count; Raw = [math]::Round($mean, 2) }
}

function Get-IaqiGrade([double]$value) {
    # HJ 633 grade names; here they describe the particulate index only.
    if ($value -le 50) { return '优' } elseif ($value -le 100) { return '良' } elseif ($value -le 150) { return '轻度污染' }
    elseif ($value -le 200) { return '中度污染' } elseif ($value -le 300) { return '重度污染' } else { return '严重污染' }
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

function Get-AirAndUv {
    # Particulate estimate (HJ 633—2026 IAQI of the forecast daily mean PM2.5
    # and PM10, the larger of the two) and the day's peak UV index. Both
    # pollutants must pass the valid-hour rule, or there is no estimate.
    param([double]$Lat, [double]$Lon, [string]$TimeZoneId, [string]$Day)
    $url = [string]::Format($Inv, 'https://air-quality-api.open-meteo.com/v1/air-quality?latitude={0}&longitude={1}&hourly=pm2_5,pm10,uv_index', $Lat, $Lon) +
        "&timezone=$([uri]::EscapeDataString($TimeZoneId))&start_date=$Day&end_date=$Day"
    $r = Invoke-OpenMeteo -Kind 'air-quality' -Url $url -Lat $Lat -Lon $Lon
    $p25 = Get-DailyMean $r.hourly.time $r.hourly.pm2_5 $Day 'PM2.5'
    $p10 = Get-DailyMean $r.hourly.time $r.hourly.pm10 $Day 'PM10'
    $uv = @($r.hourly.uv_index | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ } | Where-Object { $_ -ge 0 })
    $air = $null; $airMissing = $null
    if ($null -ne $p25.Mean -and $null -ne $p10.Mean) {
        $i25 = Get-Iaqi $p25.Mean $Pm25Breakpoints
        $i10 = Get-Iaqi $p10.Mean $Pm10Breakpoints
        $index = [math]::Max($i25, $i10)
        $air = [ordered]@{
            standard = $AirStandard
            pm2_5_mean = $p25.Mean; pm10_mean = $p10.Mean
            pm2_5_mean_unrounded = $p25.Raw; pm10_mean_unrounded = $p10.Raw
            pm2_5_hours = $p25.Hours; pm10_hours = $p10.Hours
            iaqi_pm2_5 = $i25; iaqi_pm10 = $i10
            index = $index; grade = (Get-IaqiGrade $index)
        }
    }
    else { $airMissing = 'insufficient data: ' + ((@($p25.Reason, $p10.Reason) | Where-Object { $_ }) -join '; ') }
    return [pscustomobject]@{ Air = $air; AirMissing = $airMissing; Uv = $(if ($uv.Count) { ($uv | Measure-Object -Maximum).Maximum } else { $null }) }
}

function Get-Humidity {
    # Daytime (06–21 h) relative humidity range from the Open-Meteo forecast, or $null.
    param([double]$Lat, [double]$Lon, [string]$TimeZoneId, [string]$Day)
    $url = [string]::Format($Inv, 'https://api.open-meteo.com/v1/forecast?latitude={0}&longitude={1}&hourly=relative_humidity_2m', $Lat, $Lon) +
        "&timezone=$([uri]::EscapeDataString($TimeZoneId))&start_date=$Day&end_date=$Day"
    $r = Invoke-OpenMeteo -Kind 'forecast' -Url $url -Lat $Lat -Lon $Lon
    $values = @()
    for ($i = 0; $i -lt @($r.hourly.time).Count; $i++) {
        $hour = [int]([string]$r.hourly.time[$i]).Substring(11, 2)
        if ($null -ne $r.hourly.relative_humidity_2m[$i] -and $hour -ge 6 -and $hour -le 21) { $values += [double]$r.hourly.relative_humidity_2m[$i] }
    }
    if ($values.Count -eq 0) { return $null }
    $stats = $values | Measure-Object -Minimum -Maximum
    return "$([math]::Round($stats.Minimum))–$([math]::Round($stats.Maximum))%"
}

function New-LocationEntry {
    # One location's lines for the day. Items that cannot be fetched keep the
    # value already in the brief ($Existing), if any.
    param($Loc, [hashtable]$Existing, [datetime]$Day, [TimeZoneInfo]$Zone, [string]$TimeZoneId)
    $lat = [double]$Loc.latitude; $lon = [double]$Loc.longitude
    $lines = [ordered]@{}; $missing = [ordered]@{}; $kept = @(); $detail = [ordered]@{}
    $sun = Get-SunTimes -Day $Day -Lat $lat -Lon $lon -Zone $Zone
    if ($sun) { $lines['日出日落'] = "$($sun.Rise) / $($sun.Set)" } else { $missing['日出日落'] = 'polar day or night' }
    $lines['月相'] = Get-MoonPhase -Day $Day -Zone $Zone
    $fetched = @{}
    if ($Offline) { foreach ($k in $OpenMeteoItems) { $missing[$k] = 'offline' } }
    else {
        try {
            $au = Get-AirAndUv -Lat $lat -Lon $lon -TimeZoneId $TimeZoneId -Day $Date
            if ($au.Air) { $fetched['空气质量'] = "$($au.Air.grade) · 颗粒物估算指数 $($au.Air.index)"; $detail['air'] = $au.Air } else { $missing['空气质量'] = $au.AirMissing }
            if ($null -ne $au.Uv) { $fetched['紫外线'] = Get-UvText $au.Uv; $detail['uv_max'] = $au.Uv } else { $missing['紫外线'] = 'no data' }
        }
        catch { $missing['空气质量'] = "network: $($_.Exception.Message)"; $missing['紫外线'] = $missing['空气质量'] }
        try {
            $h = Get-Humidity -Lat $lat -Lon $lon -TimeZoneId $TimeZoneId -Day $Date
            if ($h) { $fetched['湿度'] = $h } else { $missing['湿度'] = 'no data' }
        }
        catch { $missing['湿度'] = "network: $($_.Exception.Message)" }
    }
    foreach ($k in $OpenMeteoItems) {
        if ($fetched.ContainsKey($k)) { $lines[$k] = $fetched[$k] }
        elseif ($Existing.ContainsKey($k)) {
            # An air line from an older calculation (an older snapshot schema,
            # or the former "AQI" wording) is not carried over as current.
            if ($k -eq '空气质量' -and ($script:OldSchema -or $Existing[$k] -match 'AQI')) { $missing[$k] = "$($missing[$k]); older air line in the brief not kept"; continue }
            $lines[$k] = $Existing[$k]; $kept += $k
        }
    }
    foreach ($k in @($missing.Keys)) { if ($lines.Contains($k)) { $missing.Remove($k) } }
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
    $om = @($OpenMeteoItems | Where-Object { $Entry.lines.$_ })
    if ($om.Count) { $out += "- ${SourceLabel}：Open-Meteo 模型预报（$($om -join '、')）" }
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
    if ($blocks.Count -eq 0) { $blocks = @([pscustomobject]@{ Name = [string]$locations[0].display_area; Start = $weatherStart }) }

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
        foreach ($pair in @(@('空气质量', 'air'), @('紫外线', 'uv'), @('湿度', 'humidity'))) { if ($entry.lines.($pair[0])) { $parts += "+$($pair[1])" } }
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
                    '空气质量' = 'Open-Meteo Air Quality API (CAMS model forecast): larger of the HJ 633—2026 IAQI of the daily mean PM2.5 and PM10 (each from at least 20 valid hours of the day, GB 3095—2026 table 4 by analogy; mean rounded per GB/T 8170, IAQI rounded up); not a full AQI, not a station measurement'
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

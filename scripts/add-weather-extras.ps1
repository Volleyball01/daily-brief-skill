#Requires -Version 7.0
<#
.SYNOPSIS
  Adds deterministic weather extras to each region of the brief's weather
  section: sunrise/sunset, moon phase, US AQI, UV index and humidity, fixed
  for the day by a snapshot. It also writes the section heading,
  "## <season icon> 今日户外环境" (🌷 Mar-May, 🌻 Jun-Aug, 🍁 Sep-Nov,
  ☃️ Dec-Feb; shifted half a year south of the equator); a brief with the
  older "今日天气" heading is found and renamed. The section has one icon:
  the first location's hemisphere decides it.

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
    - air, when the location has air_station { code, name }: today's 24-hour
      mean PM2.5 (the US EPA daily AQI basis) estimated from that soramame
      station's measurements instead of
      CAMS — the mean of the last 6 hourly values up to 09:00 of the day at
      the latest (at least 4, newest at most 3 h old) plus 0.9 µg/m³, or
      else the mean of the last 24 (at least 18,
      newest at most 6 h old); US EPA AQI of the estimate, and 良好～中等
      between 8.0 and 10.0 µg/m³. No usable data gives a status line; the
      model is never used in its place.
    - UV: the day's highest hourly UV index and the hours at UV 3 or more;
      humidity: the 06–21 h range.
    - 黄砂 (only with yellow_sand_url): tenki.jp's prefecture forecast (the
      first row of the page: the prefecture's representative city, e.g.
      大阪府(大阪) for Yao); a line only when today is 少ない or more, or
      tomorrow やや多 or more.
    - 彩虹: copied from the morning's weather-fetch.json (-WeatherFetchPath,
      default next to the snapshot), the same hint the writer was given; a
      line only when a rainbow is possible (lib/rainbow.ps1).
  An Open-Meteo item without a value still gets a line, so the email can show
  why: 暂不可用 (request failed or offline), 今日暂无数据 (no value at all),
  or for air 数据不足（白天仅 N/16 小时有预测） (1-11 hours). The reason is
  also recorded in the snapshot.

  The lines are written by this script, never by the writing agent:
    - 日出日落：06:17 / 17:12
    - 月相：🌔 盈凸月 · 78%
    - 空气质量：良好 · 美标 AQI 42（白天预测最高）
      (12-15 hours: 良好 · 美标 AQI 42（预测仅覆盖白天 13/16 小时，为已覆盖时段最高值）)
      (station: 良好 · 今日日均 PM2.5 预计约 6 µg/m³（美标 AQI 33）· 八尾站截至 6 时近 6 小时实测)
    - 紫外线：中等 · 最高 4（11–14 时需防晒）
    - 湿度：45–78%
    - 黄砂：今天少量，明天较多（tenki.jp 黄砂预报）
    - 彩虹：16–17 时阵雨间有阳光，东北方天空可能见到彩虹
    - 环境数据来源：Open-Meteo 模型预报（空气质量、紫外线、湿度、彩虹）；空气质量为 Copernicus CAMS 模型预报的美标 AQI，非监测站实测
  The source line names only the Open-Meteo items that have a value (none: no
  source line); the region's own "- 来源：" line stays the source of the rest
  of the block. Each "### <display_area>" block of the weather section is one
  region; a section without such blocks is left alone.

  Snapshot (-SnapshotPath, finalize passes <evidence root>/<date>/weather-extras.json):
  the first run records, per location (display_area + coordinates + air
  station + yellow-sand page) and for
  the date and time zone, every line it wrote and why any item is missing.
  Later runs rebuild the lines from the snapshot without any request, so
  Check and Approve write the same bytes whatever the network does. A
  location whose name or coordinates changed, or a changed time zone, is
  computed afresh; matching locations are reused. A failed or offline first
  run is final for the day as well; an item that fails but already has a
  value in the brief keeps it and is recorded (an air line is kept only in
  the current 美标 AQI wording, never from a brief whose snapshot is of
  an older schema, and a station line only when it names the current
  station and today's snapshot recorded no other; a 黄砂 line only when
  today's snapshot recorded no other page). Without -SnapshotPath nothing is
  cached. With -Frozen (finalize Approve) nothing is ever computed: a region
  without a matching current snapshot entry is left exactly as reviewed.

  Requests run one after another, each with one retry (20 + 3 + 20 s at
  most): with a station and a yellow-sand page and every host timing out,
  a first run can take about 3.5 minutes per location. Later runs use the
  snapshot and make no request.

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
.PARAMETER WeatherFetchPath
  Optional. The morning's weather-fetch.json (rainbow hints); default: next
  to -SnapshotPath. Missing or of another date: no 彩虹 line.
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
    [string]$WeatherFetchPath,
    [switch]$Offline,
    [switch]$Frozen
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$Inv = [cultureinfo]::InvariantCulture

# Station PM2.5 (soramame) and the tenki.jp yellow-sand page go through the
# shared fetcher: fixed host per type, timeout, size cap, test seam
# $env:DAILY_BRIEF_TEST_WEATHER_SOURCES (<type>.body).
. (Join-Path $PSScriptRoot 'lib/weather-sources.ps1')
$script:WsHosts['soramame'] = 'soramame.env.go.jp'
$script:WsHosts['soramame_api'] = 'soramame.env.go.jp'
$script:WsHosts['tenki_yellow_sand'] = 'tenki.jp'

# 8: 彩虹 line from the morning's weather-fetch.json; 7: station air worded as today's whole-day mean (今日日均); 6: station air is a daytime estimate (last 6 h + offset, 良好～中等 band); 5: station air line, UV peak with its strong hours, 黄砂 line; 4: status lines; 1-2 held China HJ 633 estimates.
$SnapshotVersion = 8
# The section heading: "## <season icon> 今日户外环境" (今日天气 is the older name, still found).
$SectionTitle = '今日户外环境'
$SectionPattern = '^##\s.*(今日户外环境|今日天气)'
# Seasons by month as the JMA counts them (spring 3-5, summer 6-8, autumn 9-11,
# winter 12-2), shifted half a year south of the equator.
$SeasonIcons = @("`u{1F337}", "`u{1F33B}", "`u{1F341}", "`u{2603}`u{FE0F}")   # 🌷 🌻 🍁 ☃️ (☃ needs FE0F to show in colour)
$AirFirstHour = 6; $AirLastHour = 21   # daytime window, local time, both included
$AirMinHours = 12                      # 75% of the window
$StationRecentHours = 6                # station estimate: mean of the last 6 hourly values ...
$StationRecentMinHours = 4             # ... at least 4 of them ...
$StationRecentMaxAgeHours = 3          # ... newest at most 3 h old (the site runs about 2 h behind) ...
$StationOffset = 0.9                   # ... plus 0.9 (2025-11..2026-11: the mean gap to the 07-21 h mean; scored on the whole day's 24-hour mean it does as well as the best fit, 0.6)
$StationMinHours = 18                  # fallback: mean of the last 24 hourly values, at least 18 (75%) ...
$StationMaxAgeHours = 6                # ... newest at most 6 h old
$StationBand = @(8.0, 10.0)            # estimate in this range (µg/m³, truncated to 0.1): grade 良好～中等
$StationCutoffHour = 9                 # station values up to 09:00 of the brief day at the latest
$UvStrong = 3                          # WHO: protection needed from UV index 3
$LineOrder = @('日出日落', '月相', '空气质量', '紫外线', '湿度', '黄砂', '彩虹')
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

function Get-UvText([double]$uv, [hashtable]$Hours) {
    # '中等 · 最高 4（11–14 时需防晒）': the day's peak and the hours at UV 3 or
    # more (first strong hour to the end of the last one). Below 3 there is no window.
    # The UV index is reported as a whole number and the WHO bands are on that
    # number, so grade, peak and window all use the rounded value (2.6 is 3, 中等).
    $peak = [int][math]::Round($uv, 0, [MidpointRounding]::AwayFromZero)
    $label = if ($peak -lt 3) { '低' } elseif ($peak -lt 6) { '中等' } elseif ($peak -lt 8) { '高' } elseif ($peak -lt 11) { '很高' } else { '极高' }
    $text = "$label · 最高 $peak"
    $strong = @($Hours.Keys | Where-Object { [math]::Round([double]$Hours[$_], 0, [MidpointRounding]::AwayFromZero) -ge $UvStrong } | Sort-Object)
    if ($strong.Count) { $text += "（$($strong[0])–$($strong[-1] + 1) 时需防晒）" }
    return $text
}

function Get-Now {
    # Run time; tests pin it with $env:DAILY_BRIEF_TEST_NOW (ISO 8601 with offset).
    if ($env:DAILY_BRIEF_TEST_NOW) { return [DateTimeOffset]::Parse($env:DAILY_BRIEF_TEST_NOW, $Inv) }
    return [DateTimeOffset]::Now
}

function Get-Pm25UsAqi([double]$Conc) {
    # US EPA AQI for a 24-hour PM2.5 mean (2024 breakpoints), concentration truncated to 0.1 µg/m³.
    $c = [math]::Floor($Conc * 10 + 1e-9) / 10   # epsilon: 8.1 + 0.9 must stay 9.0
    $bp = @(@(0.0, 9.0, 0, 50), @(9.1, 35.4, 51, 100), @(35.5, 55.4, 101, 150), @(55.5, 125.4, 151, 200), @(125.5, 225.4, 201, 300), @(225.5, 325.4, 301, 500))
    foreach ($b in $bp) {
        if ($c -le $b[1]) { return [int][math]::Round(($b[3] - $b[2]) / ($b[1] - $b[0]) * ($c - $b[0]) + $b[2], 0, [MidpointRounding]::AwayFromZero) }
    }
    return 500
}

function Invoke-FetchRetry([string]$Type, [string]$Url) {
    # One retry after 3 s, as for Open-Meteo; the seam answers at once.
    $r = Invoke-WsFetch -Type $Type -Url $Url -TimeoutSec 20
    if (-not $r.ok -and -not $env:DAILY_BRIEF_TEST_WEATHER_SOURCES) { Start-Sleep -Seconds 3; $r = Invoke-WsFetch -Type $Type -Url $Url -TimeoutSec 20 }
    return $r
}

function Get-StationEstimate {
    # The morning estimate of today's daytime PM2.5 from hourly station values
    # ($Values: hour-end datetime -> µg/m³) up to $Cutoff. Main method: mean of
    # the 6 hours ending at the newest value (at least 4, newest at most 3 h
    # old) plus the morning-to-daytime offset. Fallback: mean of the 24 hours
    # ending at the newest value (at least 18, newest at most 6 h old), no
    # offset. Year backtest 2025-11..2026-11 at 07:00 against the 07–21 h mean:
    # MAE 2.42 vs 2.90 for the plain 24-hour mean, missed moderate days 43 vs 55.
    # Returns @{ Estimate } or @{ Missing; Status }.
    param([hashtable]$Values, [datetime]$Cutoff)
    if ($Values.Count -eq 0) { return @{ Missing = 'no PM2.5 values'; Status = $NoData } }
    $latest = ($Values.Keys | Measure-Object -Maximum).Maximum
    $age = ($Cutoff - $latest).TotalHours
    $pick = { param([int]$n) @(0..($n - 1) | ForEach-Object { $latest.AddHours(-$_) } | Where-Object { $Values.ContainsKey($_) } | ForEach-Object { $Values[$_] }) }
    $recent = & $pick $StationRecentHours
    $day = & $pick 24
    if ($age -le $StationRecentMaxAgeHours -and $recent.Count -ge $StationRecentMinHours) {
        $method = 'recent'; $used = $recent; $of = $StationRecentHours; $offset = $StationOffset
    }
    elseif ($age -le $StationMaxAgeHours -and $day.Count -ge $StationMinHours) {
        $method = 'mean24'; $used = $day; $of = 24; $offset = 0.0
    }
    elseif ($age -gt $StationMaxAgeHours) {
        return @{ Missing = "newest value $($latest.ToString('yyyy-MM-dd HH:00', $Inv)) is too old"; Status = $NoData }
    }
    else {
        return @{ Missing = "$($day.Count)/24 hours"; Status = "数据不足（近 24 小时仅 $($day.Count) 小时有实测）" }
    }
    $mean = ($used | Measure-Object -Average).Average
    return @{ Estimate = [ordered]@{ method = $method; hours = $used.Count; of = $of; latest = $latest; mean = $mean; offset = $offset; estimate = $mean + $offset } }
}

function Get-StationAir {
    # Today's daytime PM2.5 estimated from a soramame station's hourly values
    # (Get-StationEstimate), with its US AQI and grade; between 8.0 and 10.0
    # µg/m³ the grade is 良好～中等, since about half of those days end on the
    # other side of the 9.0 boundary. Soramame hours are JST and hour-ending
    # ("01" = 00:00-01:00). Returns @{ Line; Detail } or @{ Missing; Status }.
    param($Station, [string]$Day)
    $code = [string]$Station.code
    $name = if ($Station.name) { [string]$Station.name } else { $code }
    # Station hours are always JST, whatever the brief's time zone. Values up
    # to 09:00 at the latest: the offset was fitted on morning values, and an
    # afternoon first run (a manual rerun) would otherwise take the day's peak
    # hours for the whole day's mean.
    $jst = [TimeZoneInfo]::FindSystemTimeZoneById('Asia/Tokyo')
    $cutoff = [TimeZoneInfo]::ConvertTime((Get-Now), $jst).DateTime
    $cap = [datetime]::ParseExact($Day, 'yyyy-MM-dd', $Inv).AddHours($StationCutoffHour)
    if ($cutoff -gt $cap) { $cutoff = $cap }
    $read = {
        # Valid values only: hour 1-24, a finite concentration from 0 to 1000.
        param([hashtable]$Into, [datetime]$D, [string]$Hour, [string]$Text)
        $h = 0
        if (-not [int]::TryParse($Hour.Trim(), [ref]$h) -or $h -lt 1 -or $h -gt 24) { return }
        $v = ConvertTo-Reading $Text.Trim()
        if ($null -eq $v -or $v -gt 1000) { return }
        $end = $D.AddHours($h)
        if ($end -le $cutoff -and -not $Into.ContainsKey($end)) { $Into[$end] = $v }
    }
    # 1) The site's own near-real-time file (last 7 days, updated hourly, about
    #    2 h behind; not part of the documented API).
    $values = @{}; $errors = @()
    $r = Invoke-FetchRetry 'soramame' "https://soramame.env.go.jp/data/sokutei/NoudoTime/$code/7day.csv"
    if ($r.ok) {
        $csv = @($r.text -split "`r?`n" | Where-Object { $_.Trim() })
        $col = if ($csv.Count) { [array]::IndexOf(@($csv[0].Split(',') | ForEach-Object { $_.Trim() }), 'PM2.5') } else { -1 }
        if ($col -ge 4) {
            foreach ($row in $csv | Select-Object -Skip 1) {
                $f = $row.Split(',')
                if ($f.Count -le $col) { continue }
                $d = [datetime]::MinValue
                if ([datetime]::TryParseExact(('{0}-{1}-{2}' -f $f[0].Trim(), $f[1].Trim().PadLeft(2, '0'), $f[2].Trim().PadLeft(2, '0')), 'yyyy-MM-dd', $Inv, 0, [ref]$d)) { & $read $values $d $f[3] $f[$col] }
            }
        }
        else { $errors += '7day.csv: no PM2.5 column' }
    }
    else { $errors += "7day.csv: $($r.error)" }
    $est = Get-StationEstimate $values $cutoff
    # 2) The documented data_search API (lags by about half a day) fills hours
    #    the file lacks, whenever the file alone gives no estimate.
    if (-not $est.Estimate) {
        $from = $cutoff.AddDays(-2)
        $url = 'https://soramame.env.go.jp/soramame/api/data_search?Start_YM={0}&End_YM={1}&TDFKN_CD={2}&SKT_CD={3}&REQUEST_DATA=PM2_5' -f $from.ToString('yyyyMM', $Inv), $cutoff.ToString('yyyyMM', $Inv), $code.Substring(0, 2), $code
        $r = Invoke-FetchRetry 'soramame_api' $url
        if ($r.ok) {
            try {
                foreach ($row in @($r.text | ConvertFrom-Json)) {
                    $d = [datetime]::MinValue
                    if ([string]$row.SKT_CD -eq $code -and [datetime]::TryParseExact([string]$row.SKT_DATE, 'yyyy/MM/dd', $Inv, 0, [ref]$d)) { & $read $values $d ([string]$row.SKT_TIME) ([string]$row.PM2_5) }
                }
                $est = Get-StationEstimate $values $cutoff
            }
            catch { $errors += 'data_search: unreadable response' }
        }
        else { $errors += "data_search: $($r.error)" }
    }
    if (-not $est.Estimate) {
        if ($values.Count -eq 0 -and $errors.Count -ge 2) { return @{ Missing = "soramame: $($errors -join '; ')"; Status = $Unavailable } }
        return @{ Missing = "soramame: $($est.Missing)"; Status = $est.Status }
    }
    $e = $est.Estimate
    $conc = [math]::Floor($e.estimate * 10 + 1e-9) / 10
    $aqi = Get-Pm25UsAqi $e.estimate
    $band = $conc -ge $StationBand[0] -and $conc -le $StationBand[1]
    $grade = if ($band) { '良好～中等' } else { Get-UsAqiGrade $aqi }
    $shown = [int][math]::Round($e.estimate, 0, [MidpointRounding]::AwayFromZero)
    $aqiText = if ($band) { '接近美标 AQI 50' } else { "美标 AQI $aqi" }
    # Hour-ending 24 is midnight: "截至 24 时" of the day before. A day other
    # than the run day is named.
    $endDay = $e.latest.AddHours(-1).Date
    $until = if ($e.latest.Hour -eq 0) { 24 } else { $e.latest.Hour }
    $when = if ($endDay -ne $cutoff.AddHours(-1).Date) { "$($endDay.ToString('MM-dd', $Inv)) $until 时" } else { "$until 时" }
    $span = if ($e.method -eq 'recent') { "近 $($e.of) 小时" } else { '近 24 小时' }
    $count = if ($e.hours -lt $e.of) { "（$($e.hours) 小时有值）" } else { '' }
    $line = "$grade · 今日日均 PM2.5 预计约 $shown µg/m³（$aqiText）· ${name}截至 $when${span}实测$count"
    $detail = [ordered]@{
        source = 'soramame'; station = $code; name = $name; method = $e.method
        until = $e.latest.ToString('yyyy-MM-ddTHH:00', $Inv); hours = $e.hours; of = $e.of
        mean = [math]::Round($e.mean, 2); offset = $e.offset; estimate = [math]::Round($e.estimate, 2)
        graded_concentration = $conc; aqi = $aqi; grade = $grade
    }
    return @{ Line = $line; Detail = $detail }
}

function Get-YellowSand {
    # tenki.jp prefecture yellow-sand page: one level per day (icon-1 ほぼ無 to
    # icon-5 非常に多). A line only when today is 少ない or more, or tomorrow
    # is やや多 or more. Returns @{ Line; Detail } (Line may be $null) or @{ Missing }.
    param([string]$Url, [string]$Day)
    if ($Url -cnotmatch '^https://tenki\.jp/yellow-sand/[0-9]+(/[0-9]+)*/$') { return @{ Missing = 'yellow sand: url should look like https://tenki.jp/yellow-sand/6/30/' } }
    $r = Invoke-FetchRetry 'tenki_yellow_sand' $Url
    if (-not $r.ok) { return @{ Missing = "yellow sand: $($r.error)" } }
    $table = [regex]::Match($r.text, '(?s)<table class="[^"]*yellow-sand-info-table[^"]*">(.*?)</table>')
    if (-not $table.Success) { return @{ Missing = 'yellow sand: table not found' } }
    $dates = @([regex]::Matches($table.Groups[1].Value, '(\d{1,2})月(\d{1,2})日') | ForEach-Object { '{0:D2}-{1:D2}' -f [int]$_.Groups[1].Value, [int]$_.Groups[2].Value })
    # First row with icons = the prefecture's own row; each cell has the icon twice (webp source, img).
    $row = [regex]::Match($table.Groups[1].Value, '(?s)<tr[^>]*>(?:(?!</tr>).)*?<img\b.*?</tr>')
    $levels = @([regex]::Matches($row.Value, '<img\s[^>]*src="[^"]*yellow-sand/icon-(\d)\.png"') | ForEach-Object { [int]$_.Groups[1].Value })
    $d = [datetime]::ParseExact($Day, 'yyyy-MM-dd', $Inv)
    $i = [array]::IndexOf($dates, $d.ToString('MM-dd', $Inv))
    if ($i -lt 0 -or $i -ge $levels.Count) { return @{ Missing = "yellow sand: no forecast for $Day" } }
    $today = $levels[$i]; $tomorrow = if ($i + 1 -lt $levels.Count) { $levels[$i + 1] } else { 0 }
    $names = @{ 1 = '几乎没有'; 2 = '少量'; 3 = '较多'; 4 = '多'; 5 = '非常多' }
    $parts = @()
    if ($today -ge 2) { $parts += "今天$($names[$today])" }
    if ($tomorrow -ge 3) { $parts += "明天$($names[$tomorrow])" }
    $line = if ($parts.Count) { (($parts -join '，') + '（tenki.jp 黄砂预报）') } else { $null }
    return @{ Line = $line; Detail = [ordered]@{ today = $today; tomorrow = $tomorrow; url = $Url } }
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
    # One retry: on 2026-11-13..17 the forecast host sometimes did not answer
    # within 10 s around 08:30 JST, while a second request seconds later is
    # usually fast. Worst case about 20 + 3 + 20 s per request.
    try { return Invoke-RestMethod -Uri $Url -TimeoutSec 20 }
    catch {
        Start-Sleep -Seconds 3
        return Invoke-RestMethod -Uri $Url -TimeoutSec 20
    }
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
    $uvHours = @{}
    try { $uvHours = Get-HourlyByLocalHour $r.hourly.time $r.hourly.uv_index $Day $Zone $r.utc_offset_seconds 0 23 } catch { $uvHours = @{} }
    $uv = @($uvHours.Values)
    if ($uv.Count -eq 0) {
        # Unreadable times: the peak of the day's values still stands (the request
        # covers this one day); only the strong-hours window is lost.
        $uv = @(@($r.hourly.uv_index) | ForEach-Object { ConvertTo-Reading $_ } | Where-Object { $null -ne $_ })
    }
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
    return [pscustomobject]@{ Air = $air; AirMissing = $airMissing; AirHours = $airHours; AirReadable = $airReadable; UvHours = $uvHours; Uv = $(if ($uv.Count) { ($uv | Measure-Object -Maximum).Maximum } else { $null }) }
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
    # $Prev: today's snapshot entry for the same region when it no longer
    # matches (another station or yellow-sand page): lines in the brief that
    # came from the old source are then never kept.
    param($Loc, [hashtable]$Existing, [datetime]$Day, [TimeZoneInfo]$Zone, [string]$TimeZoneId, $Rainbow, $Prev)
    $lat = [double]$Loc.latitude; $lon = [double]$Loc.longitude
    $stationCode = if ($Loc.air_station -and $Loc.air_station.code) { [string]$Loc.air_station.code } else { '' }
    $airChanged = [bool]($Prev -and $Prev.PSObject.Properties['air_station'] -and [string]$Prev.air_station -ne $stationCode)
    $sandChanged = [bool]($Prev -and $Prev.PSObject.Properties['yellow_sand_url'] -and [string]$Prev.yellow_sand_url -ne [string]$Loc.yellow_sand_url)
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
            if ($null -ne $au.Uv) { $fetched['紫外线'] = Get-UvText $au.Uv $au.UvHours; $detail['uv_max'] = $au.Uv } else { $missing['紫外线'] = 'no data'; $status['紫外线'] = $NoData }
        }
        catch {
            $missing['空气质量'] = "network: $($_.Exception.Message)"; $missing['紫外线'] = $missing['空气质量']
            $status['空气质量'] = $Unavailable; $status['紫外线'] = $Unavailable
        }
        if ($Loc.air_station -and $Loc.air_station.code) {
            # A configured measuring station replaces the CAMS forecast for the air
            # line; when the station has no usable data the line says so, it never
            # falls back to the model.
            $fetched.Remove('空气质量'); $detail.Remove('air'); $missing.Remove('空气质量')
            try { $st = Get-StationAir -Station $Loc.air_station -Day $Date }
            catch { $st = @{ Missing = "soramame: $($_.Exception.Message)"; Status = $Unavailable } }
            if ($st.Line) { $fetched['空气质量'] = $st.Line; $detail['air'] = $st.Detail }
            else { $missing['空气质量'] = $st.Missing; $status['空气质量'] = $st.Status }
        }
        if ($Loc.yellow_sand_url) {
            try { $ys = Get-YellowSand -Url ([string]$Loc.yellow_sand_url) -Day $Date }
            catch { $ys = @{ Missing = "yellow sand: $($_.Exception.Message)" } }
            if ($ys.Missing) { $missing['黄砂'] = $ys.Missing }
            else { $detail['yellow_sand'] = $ys.Detail; if ($ys.Line) { $lines['黄砂'] = $ys.Line } }
        }
        try {
            $h = Get-Humidity -Lat $lat -Lon $lon -TimeZoneId $TimeZoneId -Day $Date -Zone $Zone
            if ($h) { $fetched['湿度'] = $h } else { $missing['湿度'] = 'no data'; $status['湿度'] = $NoData }
        }
        catch { $missing['湿度'] = "network: $($_.Exception.Message)"; $status['湿度'] = $Unavailable }
    }
    # Rainbow: computed in the morning by fetch-weather.ps1 (what the writer was
    # told); a line only when possible, never a status line.
    if ($Rainbow -and $Rainbow.status -eq 'possible' -and $Rainbow.text) { $lines['彩虹'] = [string]$Rainbow.text; $detail['rainbow'] = $Rainbow.windows }
    # Yellow sand that could not be fetched (offline, network, page change)
    # keeps the line already in the brief, unless the page itself changed.
    if ($Loc.yellow_sand_url) {
        if ($Offline) { $missing['黄砂'] = 'offline' }
        if ($missing.Contains('黄砂') -and $Existing.ContainsKey('黄砂') -and $Existing['黄砂'] -and -not $sandChanged) {
            $lines['黄砂'] = $Existing['黄砂']; $kept += '黄砂'; $missing.Remove('黄砂')
        }
    }
    foreach ($k in $OpenMeteoItems) {
        if ($fetched.ContainsKey($k)) { $lines[$k] = $fetched[$k]; continue }
        if ($Existing.ContainsKey($k) -and (Test-HasValue $Existing[$k])) {
            # An air line from an older calculation (an older snapshot schema,
            # or any wording other than the current 美标 AQI) is not carried over.
            # A kept line must also come from the same kind of source (station
            # or model), and a kept station line keeps its source credit.
            # A kept station line must name this location's current station, and
            # today's snapshot must not record another station for it.
            $stationLoc = [bool]$stationCode
            $stName = if ($stationLoc) { if ($Loc.air_station.name) { [string]$Loc.air_station.name } else { $stationCode } }
            if ($k -eq '空气质量' -and ($script:OldSchema -or $airChanged -or $Existing[$k] -notmatch '美标 AQI' -or ($Existing[$k] -match '实测') -ne $stationLoc -or ($stationLoc -and -not $Existing[$k].Contains("${stName}截至")))) { $missing[$k] = "$($missing[$k]); older air line in the brief not kept" }
            else {
                $lines[$k] = $Existing[$k]; $kept += $k; $missing.Remove($k)
                if ($k -eq '空气质量' -and $stationLoc) { $detail['air'] = [ordered]@{ source = 'soramame'; station = [string]$Loc.air_station.code; name = $(if ($Loc.air_station.name) { [string]$Loc.air_station.name } else { [string]$Loc.air_station.code }); kept_from_brief = $true } }
                continue
            }
        }
        $lines[$k] = $status[$k]
    }
    $entry = [ordered]@{
        display_area = [string]$Loc.display_area; latitude = $lat; longitude = $lon
        air_station = $(if ($stationCode) { $stationCode } else { $null })
        yellow_sand_url = $(if ($Loc.yellow_sand_url) { [string]$Loc.yellow_sand_url } else { $null })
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
    $airLine = $Entry.lines.'空气质量'
    $station = (Test-HasValue $airLine) -and $Entry.detail.air -and [string]$Entry.detail.air.source -eq 'soramame'
    $om = @($OpenMeteoItems | Where-Object { (Test-HasValue $Entry.lines.$_) -and -not ($station -and $_ -eq '空气质量') })
    if ($Entry.lines.'彩虹') { $om += '彩虹' }
    $parts = @()
    if ($station) { $parts += "空气质量按环境省そらまめ君 $($Entry.detail.air.name) PM2.5 实测推算" }
    if ($om.Count) {
        $note = if ((Test-HasValue $airLine) -and -not $station) { '；空气质量为 Copernicus CAMS 模型预报的美标 AQI，非监测站实测' } else { '' }
        $parts += "Open-Meteo 模型预报（$($om -join '、')）$note"
    }
    if ($parts.Count) { $out += "- ${SourceLabel}：$($parts -join '；')" }
    return , $out
}

function Get-SeasonIcon([datetime]$Day, [double]$Latitude) {
    $m = $Day.Month
    if ($Latitude -lt 0) { $m = ($m + 5) % 12 + 1 }
    return $SeasonIcons[[int][math]::Floor(($m + 9) % 12 / 3)]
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
        if ($weatherStart -lt 0 -and $lines[$i] -match $SectionPattern) { $weatherStart = $i; continue }
        if ($weatherStart -ge 0 -and $lines[$i] -match '^##\s') { $weatherEnd = $i; break }
    }
    if ($weatherStart -lt 0) { Write-Output 'WEATHER_EXTRAS: SKIPPED (no weather section)'; exit 0 }
    # The section heading is the script's too: fixed name, icon by season
    # (written with the extras; a skipped run leaves the brief untouched).
    $lat = if ($locations.Count) { [double]$locations[0].latitude } else { 0 }
    $lines[$weatherStart] = "## $(Get-SeasonIcon $day $lat) $SectionTitle"
    if ($locations.Count -eq 0) { Write-Output 'WEATHER_EXTRAS: SKIPPED (no location has latitude/longitude)'; exit 0 }

    # Region blocks: "### <display_area>", or the whole section for a single-location brief.
    $blocks = @()
    for ($i = $weatherStart + 1; $i -lt $weatherEnd; $i++) {
        if ($lines[$i] -match '^###\s+(.+?)\s*$') { $blocks += [pscustomobject]@{ Name = $Matches[1]; Start = $i } }
    }
    if ($blocks.Count -eq 0) { Write-Output 'WEATHER_EXTRAS: SKIPPED (no ### region block in the weather section)'; exit 0 }

    # The morning's rainbow hints (weather-fetch.json next to the snapshot unless given).
    $rainbows = @{}
    if (-not $WeatherFetchPath -and $SnapshotPath) { $WeatherFetchPath = Join-Path (Split-Path -Parent $SnapshotPath) 'weather-fetch.json' }
    if ($WeatherFetchPath -and (Test-Path -LiteralPath $WeatherFetchPath -PathType Leaf)) {
        try {
            $wf = Get-Content -LiteralPath $WeatherFetchPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ([string]$wf.date -eq $Date) { foreach ($l in @($wf.locations)) { if ($l.rainbow) { $rainbows[[string]$l.display_area] = $l.rainbow } } }
        }
        catch { }
    }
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

        $entry = $null; $origin = $read.Note; $prev = $null
        if ($snapshot) {
            # A snapshot entry is reused only for the same place and the same
            # sources (station, yellow-sand page).
            $entry = @($snapshot.locations) | Where-Object {
                [string]$_.display_area -eq [string]$loc.display_area -and [double]$_.latitude -eq [double]$loc.latitude -and [double]$_.longitude -eq [double]$loc.longitude -and
                [string]$_.air_station -eq $(if ($loc.air_station) { [string]$loc.air_station.code } else { '' }) -and
                [string]$_.yellow_sand_url -eq [string]$loc.yellow_sand_url
            } | Select-Object -First 1
            if ($null -eq $entry) { $prev = @($snapshot.locations) | Where-Object { [string]$_.display_area -eq [string]$loc.display_area } | Select-Object -First 1 }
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
        if ($null -eq $entry) { $entry = New-LocationEntry -Loc $loc -Existing $existing -Day $day -Zone $zone -TimeZoneId $timeZoneId -Rainbow $rainbows[[string]$loc.display_area] -Prev $prev }
        $entries.Insert(0, $entry)

        $extra = Get-EntryLines $entry
        $insertAt = $start + 1
        for ($i = $start + 1; $i -lt $end; $i++) { if ($lines[$i] -match '^\s*[-*+]\s+\S') { $insertAt = $i + 1 } }
        $lines.InsertRange($insertAt, [string[]]$extra)

        $parts = 'sun+moon'
        foreach ($pair in @(@('空气质量', 'air'), @('紫外线', 'uv'), @('湿度', 'humidity'), @('黄砂', 'sand'), @('彩虹', 'rainbow'))) { if (Test-HasValue $entry.lines.($pair[0])) { $parts += "+$($pair[1])" } }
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
                    '空气质量' = 'with weather.locations[].air_station: soramame (MOE AEROS) hourly PM2.5 of that station, today''s 24-hour mean estimate from values up to 09:00 of the day = mean of the 6 hours ending at the newest value (at least 4, newest at most 3 h old) + 0.9, else the mean of the last 24 hours (at least 18, newest at most 6 h old); US EPA AQI (2024 breakpoints) of the estimate, grade 良好～中等 from 8.0 to 10.0 µg/m³; otherwise Open-Meteo Air Quality API (CAMS model forecast): highest hourly us_aqi from 06:00 to 21:00 local time, at least 12 of 16 hours; not a station measurement'
                    '紫外线' = 'Open-Meteo Air Quality API: highest hourly UV index forecast and the hours at UV 3 or more'
                    '黄砂' = 'tenki.jp prefecture yellow-sand forecast, the page''s first row (the prefecture''s representative city; weather.locations[].yellow_sand_url); a line only when today is 少ない or more or tomorrow やや多 or more'
                    '湿度' = 'Open-Meteo Forecast API: 06-21 h relative humidity range'
                    '彩虹' = 'the morning''s weather-fetch.json (scripts/lib/rainbow.ps1, Open-Meteo hourly rain, showers and sunshine): a line only when rain and sunshine meet while the sun is 2-42 degrees high; the direction is opposite the sun'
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

#Requires -Version 7.0
<#
  Air-quality station (soramame) and yellow-sand (tenki.jp) sources of a
  weather location: weather.locations[].air_sources and .dust_sources.

  Used by scripts/add-weather-extras.ps1 (the brief's 空气质量 / 黄砂 lines)
  and by the settings window (测试 button, 立即检查). The estimate and parse
  code is the one add-weather-extras has always used; Test-AirDustSource only
  wraps it in the four judgements of lib/weather-sources.ps1.

  Source shapes:
    { "type": "soramame", "station": "<8-digit code>", "name": "<display name>" }
    { "type": "tenki_yellow_sand", "url": "https://tenki.jp/yellow-sand/<region>/<pref>/" }
#>

if (-not (Get-Command Invoke-WsFetch -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'weather-sources.ps1') }
if (-not $Inv) { $Inv = [cultureinfo]::InvariantCulture }

# Fixed hosts per type for the shared fetcher (timeout, size cap, test seam
# $env:DAILY_BRIEF_TEST_WEATHER_SOURCES with <type>.body).
$script:WsHosts['soramame'] = 'soramame.env.go.jp'
$script:WsHosts['soramame_api'] = 'soramame.env.go.jp'
$script:WsHosts['tenki_yellow_sand'] = 'tenki.jp'

$AirSourceTypes = @('soramame')
$DustSourceTypes = @('tenki_yellow_sand')
$StationRecentHours = 6                # station estimate: mean of the last 6 hourly values ...
$StationRecentMinHours = 4             # ... at least 4 of them ...
$StationRecentMaxAgeHours = 3          # ... newest at most 3 h old (the site runs about 2 h behind) ...
$StationOffset = 0.9                   # ... plus 0.9 (2025-11..2026-11: the mean gap to the 07-21 h mean; scored on the whole day's 24-hour mean it does as well as the best fit, 0.6)
$StationMinHours = 18                  # fallback: mean of the last 24 hourly values, at least 18 (75%) ...
$StationMaxAgeHours = 6                # ... newest at most 6 h old
$StationBand = @(8.0, 10.0)            # estimate in this range (µg/m³, truncated to 0.1): grade 良好～中等
$StationCutoffHour = 9                 # station values up to 09:00 of the brief day at the latest
$Unavailable = '暂不可用'; $NoData = '今日暂无数据'

function Get-UsAqiGrade([int]$value) {
    # US EPA AQI category names in Chinese.
    if ($value -le 50) { return '良好' } elseif ($value -le 100) { return '中等' } elseif ($value -le 150) { return '对敏感人群不健康' }
    elseif ($value -le 200) { return '不健康' } elseif ($value -le 300) { return '非常不健康' } else { return '危险' }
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

function ConvertTo-Reading($v) {
    # A finite, non-negative number, or $null.
    $d = 0.0
    if ($null -eq $v -or -not [double]::TryParse([string]$v, [Globalization.NumberStyles]::Float, $Inv, [ref]$d) -or [double]::IsNaN($d) -or [double]::IsInfinity($d) -or $d -lt 0) { return $null }
    return $d
}

# ---------------------------------------------------------------------------
# Location source lists
# ---------------------------------------------------------------------------

# The usable entries of a location's lists, in order.
function Get-LocationAirSources($Loc) { return @(@($Loc.air_sources) | Where-Object { $_ -and [string]$_.type -eq 'soramame' -and [string]$_.station }) }
function Get-LocationDustSources($Loc) { return @(@($Loc.dust_sources) | Where-Object { $_ -and [string]$_.type -eq 'tenki_yellow_sand' -and [string]$_.url }) }

# A list as compact JSON with each entry's fields sorted: equal only when every
# field and the order of the entries are equal (the snapshot reuse key).
function Get-SourcesKey($List) {
    $norm = @(@($List) | Where-Object { $null -ne $_ } | ForEach-Object {
            $o = [ordered]@{}
            foreach ($p in @($_.PSObject.Properties | Sort-Object Name)) { $o[$p.Name] = [string]$p.Value }
            $o
        })
    return (ConvertTo-Json -InputObject $norm -Compress -Depth 3)
}

# Which station / page a result is about, for lists with several of them.
function Get-AirDustSourceLabel($Src) {
    switch ([string]$Src.type) {
        'soramame' { return (@([string]$Src.name, [string]$Src.station) | Where-Object { $_ }) -join ' ' }
        default { return ([string]$Src.url) -replace '^https://tenki\.jp/', '' }
    }
}

function Get-AirDustSourceKey($Src) {
    switch ([string]$Src.type) {
        'soramame' { return "soramame:$($Src.station)" }
        default { return "$($Src.type):$($Src.url)" }
    }
}

# Fetch one source with the brief's own code and judge it like
# Invoke-WsSource: { source, type, url, request, parse, valid, timely, state,
# detail, data_time, data = { line, detail } }. Nothing is cached or written.
# A yellow-sand page read with low levels is ok (data.line is then $null).
function Test-AirDustSource {
    param($Src, [string]$Date)
    $type = [string]$Src.type
    $attempt = [ordered]@{ source = (Get-AirDustSourceKey $Src); type = $type; url = $null }
    $r = New-WsResult
    switch ($type) {
        'soramame' {
            $code = [string]$Src.station
            if ($code -cnotmatch '^[0-9]{8}$') { $r.request = 'skip'; $r.state = 'failed'; $r.detail = '来源配置不完整：测站编号应为 8 位数字。'; break }
            $attempt.url = "https://soramame.env.go.jp/data/sokutei/NoudoTime/$code/7day.csv"
            $stn = [pscustomobject]@{ code = $code; name = $(if ($Src.name) { [string]$Src.name } else { $code }) }
            try { $st = Get-StationAir -Station $stn -Day $Date }
            catch { $st = @{ Missing = "soramame: $($_.Exception.Message)"; Status = $Unavailable } }
            if ($st.Line) {
                $r.parse = 'ok'; $r.valid = 'ok'; $r.timely = 'ok'
                $r.data_time = $st.Detail.until; $r.data = [ordered]@{ line = $st.Line; detail = $st.Detail }
            }
            elseif ($st.Status -eq $Unavailable) { $r.request = 'fail'; $r.state = 'unconfirmed'; $r.detail = "请求失败：$($st.Missing)" }
            elseif ($st.Missing -match 'too old') { $r.parse = 'ok'; $r.valid = 'ok'; $r.timely = 'stale'; $r.detail = "数据过旧：$($st.Missing)" }
            else { $r.parse = 'ok'; $r.valid = 'fail'; $r.detail = "数据不足：$($st.Missing)" }
        }
        'tenki_yellow_sand' {
            $attempt.url = [string]$Src.url
            try { $ys = Get-YellowSand -Url ([string]$Src.url) -Day $Date }
            catch { $ys = @{ Missing = "yellow sand: $($_.Exception.Message)" } }
            if (-not $ys.Missing) { $r.parse = 'ok'; $r.valid = 'ok'; $r.timely = 'ok'; $r.data = [ordered]@{ line = $ys.Line; detail = $ys.Detail } }
            elseif ($ys.Missing -match 'url should look') { $r.request = 'skip'; $r.state = 'failed'; $r.detail = '来源配置不完整：黄砂页地址应形如 https://tenki.jp/yellow-sand/6/30/。' }
            elseif ($ys.Missing -match 'table not found') { $r.parse = 'fail'; $r.detail = '页面结构变了：找不到黄砂预报表。' }
            elseif ($ys.Missing -match 'no forecast for') { $r.parse = 'ok'; $r.valid = 'ok'; $r.timely = 'stale'; $r.detail = "页面没有 $Date 的预报。" }
            else { $r.request = 'fail'; $r.state = 'unconfirmed'; $r.detail = "请求失败：$($ys.Missing)" }
        }
        default { $r.request = 'skip'; $r.state = 'failed'; $r.detail = "不支持的来源类型：$type。" }
    }
    $r = Complete-WsResult $r
    # Read but unusable today (station data too old or too few hours, no
    # forecast for the date): the brief gets no value from it, so it is not
    # shown as usable. Not 'failed' either: the source itself may recover.
    if ($r.state -eq 'attention' -and -not $r.data) { $r.state = 'unconfirmed' }
    foreach ($k in 'request', 'parse', 'valid', 'timely', 'state', 'detail', 'data_time') { $attempt[$k] = $r[$k] }
    $attempt.data = $r.data
    return $attempt
}

# One-line summary of a usable attempt (settings 测试 / 立即检查).
function Get-AirDustSummary($Attempt) {
    $d = $Attempt.data
    if (-not $d) { return '' }
    if ($Attempt.type -eq 'soramame') { return "空气质量：$($d.line)" }
    if ($d.line) { return "黄砂：$($d.line)" }
    $names = @{ 1 = '几乎没有'; 2 = '少量'; 3 = '较多'; 4 = '多'; 5 = '非常多' }
    return "黄砂：今天$($names[[int]$d.detail.today])，明天$(if ($d.detail.tomorrow) { $names[[int]$d.detail.tomorrow] } else { '—' })（未到提示线，简报不写）"
}

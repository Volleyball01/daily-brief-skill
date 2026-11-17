#Requires -Version 7.0
<#
  Weather sources for scripts/fetch-weather.ps1 and the settings window's
  测试 button: fixed request addresses, fetching and adapters.

  Each adapter turns the raw text of one source into a result with four
  separate judgements (never one blanket "healthy"):

    request   ok | fail          network / HTTP status
    parse     ok | fail | skip   structure as expected
    valid     ok | fail | skip   fields present and sensible
    timely    ok | stale | n/a | skip
                                 per source type: tenki pages must be today's;
                                 Open-Meteo must cover today; JMA r8 keeps one
                                 latest report per kind, so an old report is
                                 NOT stale (n/a).

  and one overall state:
    ok           usable
    attention    usable with a caveat (stale, unknown warning code, ...)
    failed       definitely broken: 404/410, structure changed, area missing
    unconfirmed  could not tell: timeout, 403, 5xx, network error

  Adapters are pure functions of (text, date). Invoke-WsSource builds the
  fixed address, fetches and adapts one source; ordering and the per-source
  health memory live in fetch-weather.ps1.
#>

$script:WsInv = [cultureinfo]::InvariantCulture

# ---------------------------------------------------------------------------
# JMA warning codes (2026 system). Copied from the code table in the JMA
# warning page's own script (Warning.Common.code2WarningInfo):
#   level 20 注意報 / 30 警報 / 40 危険警報 / 50 特別警報.
# Rain, landslide and tide carry the レベル number in their official name.
# ---------------------------------------------------------------------------
$script:JmaWarningCodes = @{
    '33' = @('rain', 50); '43' = @('rain', 40); '03' = @('rain', 30); '10' = @('rain', 20)
    '39' = @('landslide', 50); '49' = @('landslide', 40); '09' = @('landslide', 30); '29' = @('landslide', 20)
    '38' = @('tide', 50); '48' = @('tide', 40); '08' = @('tide', 30); '19' = @('tide', 20)
    '35' = @('wind', 50); '05' = @('wind', 30); '15' = @('wind', 20)
    '32' = @('wind_snow', 50); '02' = @('wind_snow', 30); '13' = @('wind_snow', 20)
    '36' = @('snow', 50); '06' = @('snow', 30); '12' = @('snow', 20)
    '37' = @('wave', 50); '07' = @('wave', 30); '16' = @('wave', 20)
    '14' = @('thunder', 20); '17' = @('snow_melting', 20); '20' = @('fog', 20); '21' = @('dry', 20)
    '22' = @('avalanche', 20); '23' = @('cold', 20); '24' = @('frost', 20); '25' = @('ice_accretion', 20); '26' = @('snow_accretion', 20)
}
$script:JmaElemNames = @{
    rain = '大雨'; landslide = '土砂災害'; tide = '高潮'; snow = '大雪'; wave = '波浪'
    thunder = '雷'; snow_melting = '融雪'; fog = '濃霧'; dry = '乾燥'; avalanche = 'なだれ'
    cold = '低温'; frost = '霜'; ice_accretion = '着氷'; snow_accretion = '着雪'
}
$script:JmaLevelSuffix = @{ 20 = '注意報'; 30 = '警報'; 40 = '危険警報'; 50 = '特別警報' }
$script:JmaLevelNumber = @{ 20 = 2; 30 = 3; 40 = 4; 50 = 5 }

function Get-JmaWarningName {
    param([string]$Code)
    $entry = $script:JmaWarningCodes[$Code]
    if (-not $entry) { return $null }
    $elem = $entry[0]; $level = [int]$entry[1]
    $base = switch ($elem) {
        'wind' { if ($level -eq 20) { '強風' } else { '暴風' } }
        'wind_snow' { if ($level -eq 20) { '風雪' } else { '暴風雪' } }
        default { $script:JmaElemNames[$elem] }
    }
    $name = $base + $script:JmaLevelSuffix[$level]
    if ($elem -in 'rain', 'landslide', 'tide') { $name += "（レベル$($script:JmaLevelNumber[$level])）" }
    return [pscustomobject]@{ name = $name; elem = $elem; level = $script:JmaLevelSuffix[$level] }
}

# Name without the （レベルN） tail, for comparing JMA with tenki.
function Get-WarningBaseName { param([string]$Name) return ($Name -replace '（レベル[0-9０-９]）$', '').Trim() }

# Precipitation slots as the brief writes them: "06-12时 60%／12-18时 40%".
# The email renderer reads this exact form, so the writer can copy it as is.
function Format-WsRainText { param($Slots) return ((@($Slots) | ForEach-Object { "$($_.period)时 $($_.pop)%" }) -join '／') }

function New-WsResult {
    return [ordered]@{ request = 'ok'; parse = 'skip'; valid = 'skip'; timely = 'skip'; state = 'unconfirmed'; detail = ''; data_time = $null; data = $null }
}

function Complete-WsResult {
    # Derive the overall state from the four judgements.
    param($R)
    if ($R.request -ne 'ok') { return $R }   # caller set state from the HTTP outcome
    if ($R.parse -eq 'fail') { $R.state = 'failed' }
    elseif ($R.valid -eq 'fail') { $R.state = if ($R.state -eq 'failed') { 'failed' } else { 'attention' } }
    elseif ($R.timely -eq 'stale') { $R.state = 'attention' }
    elseif ($R.state -ne 'attention') { $R.state = 'ok' }
    return $R
}

function Get-WsDateParts {
    param([string]$Date)
    $d = [datetime]::ParseExact($Date, 'yyyy-MM-dd', $script:WsInv)
    return [pscustomobject]@{ Date = $d; Month = $d.Month; Day = $d.Day }
}

# ---------------------------------------------------------------------------
# tenki.jp municipal forecast page (today block)
# ---------------------------------------------------------------------------
function ConvertFrom-TenkiForecast {
    param([string]$Html, [string]$Date)
    $r = New-WsResult
    $dp = Get-WsDateParts $Date
    $s = $Html.IndexOf('<section class="today-weather">')
    $e = if ($s -ge 0) { $Html.IndexOf('</section>', $s) } else { -1 }
    if ($s -lt 0 -or $e -lt 0) { $r.parse = 'fail'; $r.detail = '找不到今日天气区块（today-weather），页面结构可能已改变。'; return (Complete-WsResult $r) }
    $block = $Html.Substring($s, $e - $s)
    $r.parse = 'ok'

    $dateM = [regex]::Match($block, '(\d{1,2})月(\d{1,2})日')
    $telop = [regex]::Match($block, '<p class="weather-telop">\s*([^<]+?)\s*</p>')
    $high = [regex]::Match($block, 'high-temp temp">\s*<span class="value">\s*(-?\d+)\s*</span>')
    $low = [regex]::Match($block, 'low-temp temp">\s*<span class="value">\s*(-?\d+)\s*</span>')
    $periods = @([regex]::Matches($block, '<th>(\d{2}-\d{2})</th>') | ForEach-Object { $_.Groups[1].Value })
    $rowM = [regex]::Match($block, '<tr class="rain-probability">([\s\S]*?)</tr>')
    $pops = @()
    if ($rowM.Success) {
        $pops = @([regex]::Matches($rowM.Groups[1].Value, '<td>([\s\S]*?)</td>') | ForEach-Object {
                $m = [regex]::Match($_.Groups[1].Value, '(\d+)\s*<span class="unit">%')
                if ($m.Success) { [int]$m.Groups[1].Value } else { $null }
            })
    }
    $announce = [regex]::Match($Html, '(\d{1,2})日(\d{1,2}):(\d{2})発表')

    $slots = @()
    for ($i = 0; $i -lt [Math]::Min($periods.Count, $pops.Count); $i++) { $slots += [ordered]@{ period = $periods[$i]; pop = $pops[$i] } }
    $known = @($slots | Where-Object { $null -ne $_.pop })
    $data = [ordered]@{
        weather       = if ($telop.Success) { $telop.Groups[1].Value.Trim() } else { $null }
        high_temp     = if ($high.Success) { [double]$high.Groups[1].Value } else { $null }
        low_temp      = if ($low.Success) { [double]$low.Groups[1].Value } else { $null }
        precipitation = if ($known.Count) { [ordered]@{ slots = $slots; text = (Format-WsRainText $known) } } else { $null }
        language      = 'ja'
    }
    $r.data = $data
    $missing = @($data.Keys | Where-Object { $_ -ne 'language' -and $null -eq $data[$_] })
    $r.valid = if ($missing.Count -eq 0) { 'ok' } elseif ($missing.Count -lt 4) { 'fail' } else { 'fail' }
    if ($missing.Count) { $r.detail = "缺少字段：$($missing -join ', ')。" }
    if ($missing.Count -eq 4) { $r.parse = 'fail'; $r.detail = '今日天气区块里没有可识别的字段，页面结构可能已改变。' }

    # Timeliness: the block must be today's, the announcement no older than yesterday.
    $todayOk = $dateM.Success -and [int]$dateM.Groups[1].Value -eq $dp.Month -and [int]$dateM.Groups[2].Value -eq $dp.Day
    if ($announce.Success) {
        $aDay = [int]$announce.Groups[1].Value
        $prev = $dp.Date.AddDays(-1).Day
        $r.data_time = "$($announce.Groups[1].Value)日$($announce.Groups[2].Value):$($announce.Groups[3].Value)発表"
        $announceOk = $aDay -eq $dp.Day -or $aDay -eq $prev
    }
    else { $announceOk = $false }
    $r.timely = if ($todayOk -and $announceOk) { 'ok' } else { 'stale' }
    if ($r.timely -eq 'stale') { $r.detail = ($r.detail + " 页面不是 $Date 的预报（今日区块 $($dateM.Value)，$($r.data_time)）。").Trim() }
    return (Complete-WsResult $r)
}

# ---------------------------------------------------------------------------
# Open-Meteo forecast (fallback; model forecast)
# ---------------------------------------------------------------------------
$script:WmoText = @{
    0 = '晴'; 1 = '晴间多云'; 2 = '多云'; 3 = '阴'; 45 = '雾'; 48 = '雾凇'
    51 = '小毛毛雨'; 53 = '毛毛雨'; 55 = '大毛毛雨'; 56 = '冻毛毛雨'; 57 = '强冻毛毛雨'
    61 = '小雨'; 63 = '中雨'; 65 = '大雨'; 66 = '冻雨'; 67 = '强冻雨'
    71 = '小雪'; 73 = '中雪'; 75 = '大雪'; 77 = '米雪'
    80 = '阵雨'; 81 = '中等阵雨'; 82 = '强阵雨'; 85 = '阵雪'; 86 = '强阵雪'
    95 = '雷雨'; 96 = '雷雨伴小冰雹'; 99 = '雷雨伴冰雹'
}

function Get-OpenMeteoForecastUrl {
    param([double]$Lat, [double]$Lon, [string]$TimeZone)
    return [string]::Format($script:WsInv, 'https://api.open-meteo.com/v1/forecast?latitude={0}&longitude={1}&daily=weather_code,temperature_2m_max,temperature_2m_min&hourly=precipitation_probability&timezone={2}&forecast_days=2', $Lat, $Lon, [uri]::EscapeDataString($TimeZone))
}

function ConvertFrom-OpenMeteoForecast {
    param([string]$Json, [string]$Date)
    $r = New-WsResult
    try { $o = $Json | ConvertFrom-Json } catch { $r.parse = 'fail'; $r.detail = 'Open-Meteo 返回的不是合法 JSON。'; return (Complete-WsResult $r) }
    if (-not $o.daily -or -not $o.daily.time -or -not $o.hourly -or -not $o.hourly.time) { $r.parse = 'fail'; $r.detail = 'Open-Meteo 返回缺少 daily/hourly。'; return (Complete-WsResult $r) }
    $r.parse = 'ok'
    $di = [array]::IndexOf(@($o.daily.time), $Date)
    if ($di -lt 0) { $r.timely = 'stale'; $r.valid = 'fail'; $r.detail = "Open-Meteo 预报不包含 $Date。"; return (Complete-WsResult $r) }
    $r.timely = 'ok'; $r.data_time = "$Date（模型预报）"
    $code = $o.daily.weather_code[$di]
    $slots = @()
    foreach ($p in @(@(0, 6, '00-06'), @(6, 12, '06-12'), @(12, 18, '12-18'), @(18, 24, '18-24'))) {
        $vals = @()
        for ($h = $p[0]; $h -lt $p[1]; $h++) {
            $idx = [array]::IndexOf(@($o.hourly.time), ('{0}T{1:00}:00' -f $Date, $h))
            if ($idx -ge 0 -and $null -ne $o.hourly.precipitation_probability[$idx]) { $vals += [int]$o.hourly.precipitation_probability[$idx] }
        }
        $slots += [ordered]@{ period = $p[2]; pop = if ($vals.Count) { [int]($vals | Measure-Object -Maximum).Maximum } else { $null } }
    }
    $known = @($slots | Where-Object { $null -ne $_.pop })
    $r.data = [ordered]@{
        weather       = if ($null -ne $code -and $script:WmoText.ContainsKey([int]$code)) { $script:WmoText[[int]$code] } else { $null }
        high_temp     = if ($null -ne $o.daily.temperature_2m_max[$di]) { [Math]::Round([double]$o.daily.temperature_2m_max[$di], 1) } else { $null }
        low_temp      = if ($null -ne $o.daily.temperature_2m_min[$di]) { [Math]::Round([double]$o.daily.temperature_2m_min[$di], 1) } else { $null }
        precipitation = if ($known.Count) { [ordered]@{ slots = $slots; text = (Format-WsRainText $known) } } else { $null }
        language      = 'zh'
    }
    $missing = @($r.data.Keys | Where-Object { $_ -ne 'language' -and $null -eq $r.data[$_] })
    $r.valid = if ($missing.Count) { 'fail' } else { 'ok' }
    if ($missing.Count) { $r.detail = "缺少字段：$($missing -join ', ')。" }
    return (Complete-WsResult $r)
}

# ---------------------------------------------------------------------------
# JMA warnings, r8 data: bosai/warning/data/r8/{office}.json
# ---------------------------------------------------------------------------
function ConvertFrom-JmaWarningR8 {
    param([string]$Json, [string]$Area, [string]$Date)
    $r = New-WsResult
    try { $reports = @($Json | ConvertFrom-Json) } catch { $r.parse = 'fail'; $r.detail = 'JMA r8 返回的不是合法 JSON。'; return (Complete-WsResult $r) }
    $okDate = { param($x) $d = [DateTimeOffset]::MinValue; return [DateTimeOffset]::TryParse([string]$x, $script:WsInv, [Globalization.DateTimeStyles]::None, [ref]$d) }
    $bad = @($reports | Where-Object { -not $_.reportDatetime -or -not (& $okDate $_.reportDatetime) -or -not $_.warning -or $null -eq $_.warning.class20Items })
    if ($reports.Count -eq 0 -or $bad.Count -eq $reports.Count) { $r.parse = 'fail'; $r.detail = 'JMA r8 数据结构不符合预期（缺少 reportDatetime 或 warning.class20Items）。'; return (Complete-WsResult $r) }
    $r.parse = 'ok'
    $r.timely = 'n/a'   # one latest report per kind: an old report only means that kind had nothing new

    $active = [System.Collections.Generic.List[object]]::new()
    $liftedToday = [System.Collections.Generic.List[object]]::new()
    $unknown = [System.Collections.Generic.List[string]]::new()
    $seen = $false; $latest = $null
    foreach ($rep in $reports) {
        if ($bad -contains $rep) { continue }
        $item = @($rep.warning.class20Items | Where-Object { [string]$_.areaCode -eq $Area }) | Select-Object -First 1
        if (-not $item) { continue }
        $seen = $true
        $t = [DateTimeOffset]::Parse([string]$rep.reportDatetime, $script:WsInv)
        if ($null -eq $latest -or $t -gt $latest) { $latest = $t }
        foreach ($k in @($item.kinds)) {
            if (-not $k.code) { continue }   # "発表警報・注意報はなし"
            $info = Get-JmaWarningName ([string]$k.code)
            if (-not $info) { $unknown.Add([string]$k.code); $info = [pscustomobject]@{ name = "未知代码 $($k.code)"; elem = 'unknown'; level = '未知' } }
            $entry = [ordered]@{ name = $info.name; level = $info.level; status = [string]$k.status; code = [string]$k.code; verified = ($info.elem -ne 'unknown'); report_datetime = $t.ToString('yyyy-MM-ddTHH:mm:sszzz') }
            if ($k.status -in '発表', '継続') { $active.Add($entry) }
            elseif ($k.status -eq '解除' -and $t.ToString('yyyy-MM-dd') -eq $Date) { $liftedToday.Add($entry) }
        }
    }
    if (-not $seen) { $r.valid = 'fail'; $r.state = 'failed'; $r.detail = "JMA r8 数据里找不到市町村代码 $Area（代码或府県コード可能配错）。"; return (Complete-WsResult $r) }
    $r.valid = 'ok'
    $notes = @()
    if ($unknown.Count) { $r.state = 'attention'; $notes += "出现代码表里没有的警报代码：$($unknown -join ', ')，名称未核实，需要 tenki 或人工确认。" }
    # Some reports unreadable: an active warning found is still real, but "nothing
    # found" cannot be trusted as "none".
    $coverage = if ($bad.Count) { 'partial' } else { 'complete' }
    if ($bad.Count) { $r.valid = 'fail'; $notes += "$($bad.Count) 份报告结构不完整，覆盖不全。" }
    $r.detail = $notes -join ' '
    $r.data_time = if ($latest) { $latest.ToString('yyyy-MM-ddTHH:mm:sszzz') } else { $null }
    $status = if ($active.Count) { 'active' } elseif ($coverage -eq 'partial') { 'unconfirmed' } else { 'none' }
    $r.data = [ordered]@{ status = $status; items = @($active); lifted_today = @($liftedToday); unverified_codes = @($unknown | Sort-Object -Unique); coverage = $coverage }
    return (Complete-WsResult $r)
}

# ---------------------------------------------------------------------------
# tenki.jp municipal warning page
# ---------------------------------------------------------------------------
function ConvertFrom-TenkiWarning {
    param([string]$Html, [string]$Date)
    $r = New-WsResult
    $timeM = [regex]::Match($Html, '発表状況<time datetime="([^"]+)"')
    $none = $Html.Contains('class="warn-not-announced')
    $tableM = [regex]::Match($Html, '<!-- 現在の警報・注意報 -->\s*<table class="warn-list-table">([\s\S]*?)</table>')
    if (-not $timeM.Success -or (-not $none -and -not $tableM.Success)) { $r.parse = 'fail'; $r.detail = '找不到「発表状況」的时刻或警报列表，页面结构可能已改变。'; return (Complete-WsResult $r) }
    $r.parse = 'ok'
    $r.data_time = $timeM.Groups[1].Value
    $r.timely = 'n/a'   # the page shows the state as of the last issuance for the area
    $items = @()
    if (-not $none) {
        $items = @([regex]::Matches($tableM.Groups[1].Value, '<span class="warn-lv(\d)">([^<]+)</span>') | ForEach-Object {
                $lv = [int]$_.Groups[1].Value
                [ordered]@{ name = $_.Groups[2].Value.Trim(); verified = $true; level = switch ($lv) { 2 { '注意報' } 3 { '警報' } 4 { '危険警報' } 5 { '特別警報' } default { "lv$lv" } }; status = '発表中' }
            })
        if ($items.Count -eq 0) { $r.valid = 'fail'; $r.detail = '警报列表存在但没有可识别的条目。'; return (Complete-WsResult $r) }
    }
    $r.valid = 'ok'
    $r.data = [ordered]@{ status = if ($items.Count) { 'active' } else { 'none' }; items = $items; lifted_today = @(); unverified_codes = @(); coverage = 'complete' }
    return (Complete-WsResult $r)
}

# Compare two warning results by base names; returns { agree, detail }.
function Compare-WarningResults {
    param($Primary, $Other)
    $a = @($Primary.items | ForEach-Object { Get-WarningBaseName $_.name } | Sort-Object -Unique)
    $b = @($Other.items | ForEach-Object { Get-WarningBaseName $_.name } | Sort-Object -Unique)
    $agree = ($a -join '|') -ceq ($b -join '|')
    $detail = if ($agree) { '一致' } else { "不一致：JMA [$($a -join '、')]，tenki [$($b -join '、')]" }
    return [ordered]@{ agree = $agree; detail = $detail }
}

# ---------------------------------------------------------------------------
# Fetching one source (shared by scripts/fetch-weather.ps1 and the settings
# window's 测试 button). The request address is always built from the source
# type: tenki pages must match the type's fixed path pattern, JMA and
# Open-Meteo addresses are generated from codes / coordinates. No free-form
# URL is requested, and a response must come from the type's fixed host.
# ---------------------------------------------------------------------------
$script:WsHosts = @{ tenki_forecast = 'tenki.jp'; tenki_warning = 'tenki.jp'; jma_warning = 'www.jma.go.jp'; open_meteo = 'api.open-meteo.com' }
$script:WsMaxBytes = 5MB
$script:WsScheme = 'https'   # tests point WsHosts / WsScheme at a local server

# { url, error } for one configured source; error = why it cannot be requested.
function Get-WsSourceUrl {
    param($Src, $Loc, [string]$TimeZone)
    $type = [string]$Src.type
    switch ($type) {
        'tenki_forecast' {
            if ([string]$Src.url -cmatch '^https://tenki\.jp/forecast/[0-9]+(/[0-9]+)+/$') { return @{ url = [string]$Src.url } }
            return @{ error = 'tenki 预报页地址应形如 https://tenki.jp/forecast/6/30/6200/27212/。' }
        }
        'tenki_warning' {
            if ([string]$Src.url -cmatch '^https://tenki\.jp/bousai/warn/[0-9]+(/[0-9]+)+/$') { return @{ url = [string]$Src.url } }
            return @{ error = 'tenki 警报页地址应形如 https://tenki.jp/bousai/warn/6/30/2721200/。' }
        }
        'jma_warning' {
            if ([string]$Src.office -cmatch '^[0-9]{6}$' -and [string]$Src.area -cmatch '^[0-9]{7}$') { return @{ url = "https://www.jma.go.jp/bosai/warning/data/r8/$($Src.office).json" } }
            return @{ error = 'JMA 需要 6 位府県コード和 7 位市町村代码。' }
        }
        'open_meteo' {
            $lat = $Loc.latitude; $lon = $Loc.longitude
            if (($lat -is [ValueType]) -and ($lon -is [ValueType]) -and [double]$lat -ge -90 -and [double]$lat -le 90 -and [double]$lon -ge -180 -and [double]$lon -le 180) {
                return @{ url = (Get-OpenMeteoForecastUrl ([double]$lat) ([double]$lon) $TimeZone) }
            }
            return @{ error = 'Open-Meteo 需要地点的经纬度。' }
        }
        default { return @{ error = "不支持的来源类型：$type。" } }
    }
}

function Get-WsSourceKey {
    param($Src, $Loc)
    switch ([string]$Src.type) {
        'jma_warning' { return "jma_warning:$($Src.office)/$($Src.area)" }
        'open_meteo' { return [string]::Format($script:WsInv, 'open_meteo:{0},{1}', $Loc.latitude, $Loc.longitude) }
        default { return "$($Src.type):$($Src.url)" }
    }
}

# HTTP GET with the type's fixed host. Test seam: $env:DAILY_BRIEF_TEST_WEATHER_SOURCES
# names a directory standing in for the network (<type>.body, optional
# <type>.status; no body file = network failure; requests go to requests.log).
function Invoke-WsFetch {
    param([string]$Type, [string]$Url, [int]$TimeoutSec = 15)
    $seam = $env:DAILY_BRIEF_TEST_WEATHER_SOURCES
    if ($seam) {
        [IO.File]::AppendAllText((Join-Path $seam 'requests.log'), "$Type $Url`n")
        # One address can be answered on its own: <type>@<url path, non-alphanumerics
        # as _>.body (e.g. tenki_yellow_sand@yellow_sand_3_16.body) before <type>.body.
        $name = $Type
        $tag = try { ([uri]$Url).AbsolutePath -replace '[^0-9A-Za-z]+', '_' } catch { '' }
        if ($tag.Trim('_') -and (Test-Path -LiteralPath (Join-Path $seam "$Type@$($tag.Trim('_')).body") -PathType Leaf)) { $name = "$Type@$($tag.Trim('_'))" }
        $body = Join-Path $seam "$name.body"
        if (-not (Test-Path -LiteralPath $body -PathType Leaf)) { return @{ ok = $false; status = 0; error = 'simulated network failure' } }
        $statusFile = Join-Path $seam "$name.status"
        $status = if (Test-Path -LiteralPath $statusFile) { [int](Get-Content -LiteralPath $statusFile -Raw).Trim() } else { 200 }
        return @{ ok = ($status -eq 200); status = $status; text = [IO.File]::ReadAllText($body, [Text.UTF8Encoding]::new($false)); error = "HTTP $status" }
    }
    $hostName = $script:WsHosts[$Type]
    $uri = [uri]$Url
    if (-not $hostName -or $uri.Scheme -ne $script:WsScheme -or $uri.Host -ne $hostName) { return @{ ok = $false; status = 0; error = "地址不在 $Type 的固定域名 $($script:WsScheme)://$hostName 下。" } }
    # No automatic redirects: a redirect is followed only when it stays on the
    # same fixed host, so nothing is ever requested from another host. The
    # body is read with a running byte count and abandoned past the limit.
    # One deadline covers the whole request, headers and body: with
    # ResponseHeadersRead, HttpClient.Timeout alone stops at the headers.
    $handler = [System.Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $handler.AutomaticDecompression = [System.Net.DecompressionMethods]::All
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [System.Threading.Timeout]::InfiniteTimeSpan
    $cts = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds($TimeoutSec))
    $client.DefaultRequestHeaders.UserAgent.ParseAdd('daily-brief-skill/1 (weather fetch)')
    try {
        for ($hop = 0; ; $hop++) {
            $resp = $client.SendAsync([System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $uri), [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead, $cts.Token).GetAwaiter().GetResult()
            $status = [int]$resp.StatusCode
            if ($status -lt 300 -or $status -ge 400) { break }
            $next = $resp.Headers.Location
            $resp.Dispose()
            if (-not $next) { return @{ ok = $false; status = $status; error = "HTTP $status 没有跳转地址" } }
            if (-not $next.IsAbsoluteUri) { $next = [uri]::new($uri, $next) }
            if ($next.Scheme -ne $script:WsScheme -or $next.Host -ne $hostName) { return @{ ok = $false; status = 0; error = "拒绝跳转到其他域名 $($next.Host)。" } }
            if ($hop -ge 3) { return @{ ok = $false; status = 0; error = '跳转次数过多。' } }
            $uri = $next
        }
        try {
            if ($resp.Content.Headers.ContentLength -gt $script:WsMaxBytes) { return @{ ok = $false; status = 0; error = "响应过大（$($resp.Content.Headers.ContentLength) 字节）。" } }
            $stream = $resp.Content.ReadAsStreamAsync($cts.Token).GetAwaiter().GetResult()
            $ms = [IO.MemoryStream]::new()
            $buf = [byte[]]::new(65536)
            while (($n = $stream.ReadAsync($buf, 0, $buf.Length, $cts.Token).GetAwaiter().GetResult()) -gt 0) {
                if ($ms.Length + $n -gt $script:WsMaxBytes) { return @{ ok = $false; status = 0; error = "响应超过 $($script:WsMaxBytes / 1MB) MB，已停止读取。" } }
                $ms.Write($buf, 0, $n)
            }
            $charset = $resp.Content.Headers.ContentType.CharSet
            $enc = try { if ($charset) { [Text.Encoding]::GetEncoding($charset.Trim('"')) } else { [Text.UTF8Encoding]::new($false) } } catch { [Text.UTF8Encoding]::new($false) }
            return @{ ok = ($status -eq 200); status = $status; text = $enc.GetString($ms.ToArray()); error = "HTTP $status" }
        }
        finally { $resp.Dispose() }
    }
    catch {
        if ($cts.IsCancellationRequested) { return @{ ok = $false; status = 0; error = "请求超时（$TimeoutSec 秒内没有完成）。" } }
        $m = $_.Exception; while ($m.InnerException) { $m = $m.InnerException }; return @{ ok = $false; status = 0; error = $m.Message }
    }
    finally { $client.Dispose(); $cts.Dispose() }
}

# Fetch + adapt one source: { source, type, url, request, parse, valid, timely,
# state, detail, data_time, data }.
function Invoke-WsSource {
    param($Src, $Loc, [string]$Date, [string]$TimeZone, [int]$TimeoutSec = 15)
    $type = [string]$Src.type
    $attempt = [ordered]@{ source = (Get-WsSourceKey $Src $Loc); type = $type; url = $null }
    $target = Get-WsSourceUrl $Src $Loc $TimeZone
    $attempt.url = $target.url
    if (-not $target.url) {
        $r = New-WsResult; $r.request = 'skip'; $r.state = 'failed'; $r.detail = "来源配置不完整：$($target.error)"
    }
    else {
        $resp = Invoke-WsFetch $type $target.url $TimeoutSec
        if (-not $resp.ok) {
            $r = New-WsResult; $r.request = 'fail'; $r.detail = "请求失败：$($resp.error)"
            $r.state = if ($resp.status -in 404, 410) { 'failed' } else { 'unconfirmed' }
        }
        else {
            $r = switch ($type) {
                'tenki_forecast' { ConvertFrom-TenkiForecast $resp.text $Date }
                'open_meteo' { ConvertFrom-OpenMeteoForecast $resp.text $Date }
                'jma_warning' { ConvertFrom-JmaWarningR8 $resp.text ([string]$Src.area) $Date }
                'tenki_warning' { ConvertFrom-TenkiWarning $resp.text $Date }
            }
        }
    }
    foreach ($k in 'request', 'parse', 'valid', 'timely', 'state', 'detail', 'data_time') { $attempt[$k] = $r[$k] }
    $attempt.data = $r.data
    return $attempt
}
# One-line summary of a usable attempt (evidence supporting_fact, settings 测试).
function Get-FactValue($Value, [string]$Unit = '') { if ($null -eq $Value) { return '—' }; return "$Value$Unit" }

# What one warning source says, without turning doubt into "none".
function Get-WarningFact($Data) {
    $names = @($Data.items | ForEach-Object { if ($_.verified -eq $false) { "$($_.name)（代码未核实）" } else { $_.name } })
    $partial = if ($Data.coverage -eq 'partial') { '；部分报告读取失败，可能不完整' } else { '' }
    switch ($Data.status) {
        'active' { return ($names -join '、') + $partial }
        'none' { return 'なし' }
        default {
            if ($names.Count) { return "未能确认（读到：$($names -join '、')$partial）" }
            return "未能确认$(if ($partial) { "（$($partial.TrimStart('；'))）" })"
        }
    }
}

function Get-WsSummary($Attempt) {
    $d = $Attempt.data
    if (-not $d) { return '' }
    if ($Attempt.type -in 'jma_warning', 'tenki_warning') { return "警報・注意報：$(Get-WarningFact $d)" }
    return "天気 $(Get-FactValue $d.weather)，最高 $(Get-FactValue $d.high_temp '℃') / 最低 $(Get-FactValue $d.low_temp '℃')，降水 $(if ($d.precipitation) { $d.precipitation.text } else { '—' })"
}
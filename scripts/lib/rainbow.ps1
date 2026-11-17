# Rainbow hint: hours today when a shower and sunshine come together while the
# sun is low enough (below 42 degrees) for a rainbow to be seen. Dot-sourced
# by scripts/fetch-weather.ps1 (after lib/weather-sources.ps1, whose
# Invoke-WsFetch does the request). Computed once in the morning; the Collector
# passes it to the writer through weather.json, and finalize
# (add-weather-extras.ps1) writes the "- 彩虹：" line from the same result.
#
# Rule: an hour with at least 0.1 mm of liquid rain (rain + showers; snow
# does not count) where the same hour, the one before or the one after has at
# least 10 minutes of sunshine, with the sun 2-42 degrees high at the middle
# of the rain hour, starting between 06 and 19 h. The direction is opposite
# the sun, in eight compass names (in winter at noon: north).
# Backtest, the example city 2025-11-10..2026-11-10: fires on 23 days. On 83% of them
# the ERA5 reanalysis meets the same rule too; ERA5 meets it on 104 days,
# of which the forecast caught 18%. Both compare two weather datasets on one rule,
# not real rainbow sightings: a hint, never a promise.

$script:WsHosts['open_meteo_rainbow'] = 'api.open-meteo.com'
$RainbowRainMm = 0.1
$RainbowSunSeconds = 600
$RainbowMaxElevation = 42
$RainbowMinElevation = 2
$RainbowFirstHour = 6
$RainbowLastHour = 19

# Sun elevation and azimuth (degrees) at a UTC instant (NOAA approximation).
function Get-SunPosition([datetime]$Utc, [double]$Lat, [double]$Lon) {
    $doy = $Utc.DayOfYear
    $hour = $Utc.Hour + $Utc.Minute / 60.0
    $g = 2 * [math]::PI / 365 * ($doy - 1 + ($hour - 12) / 24)
    $decl = 0.006918 - 0.399912 * [math]::Cos($g) + 0.070257 * [math]::Sin($g) - 0.006758 * [math]::Cos(2 * $g) +
        0.000907 * [math]::Sin(2 * $g) - 0.002697 * [math]::Cos(3 * $g) + 0.00148 * [math]::Sin(3 * $g)
    $eqt = 229.18 * (0.000075 + 0.001868 * [math]::Cos($g) - 0.032077 * [math]::Sin($g) -
        0.014615 * [math]::Cos(2 * $g) - 0.040849 * [math]::Sin(2 * $g))
    $tst = $hour * 60 + $eqt + 4 * $Lon
    $ha = ($tst / 4 - 180) * [math]::PI / 180
    $phi = $Lat * [math]::PI / 180
    $cosZ = [math]::Sin($phi) * [math]::Sin($decl) + [math]::Cos($phi) * [math]::Cos($decl) * [math]::Cos($ha)
    $zen = [math]::Acos([math]::Max(-1.0, [math]::Min(1.0, [double]$cosZ)))
    $az = [math]::Atan2([math]::Sin($ha), [math]::Cos($ha) * [math]::Sin($phi) - [math]::Tan($decl) * [math]::Cos($phi))
    return @{ Elevation = 90 - $zen * 180 / [math]::PI; Azimuth = (($az * 180 / [math]::PI) + 180 + 360) % 360 }
}

function Get-OpenMeteoRainbowUrl([double]$Lat, [double]$Lon, [string]$TimeZone) {
    return [string]::Format([cultureinfo]::InvariantCulture,
        'https://api.open-meteo.com/v1/forecast?latitude={0}&longitude={1}&hourly=rain,showers,sunshine_duration&timezone={2}&forecast_days=2',
        $Lat, $Lon, [uri]::EscapeDataString($TimeZone))
}

# Where to look: the rainbow stands around the antisolar point, so the
# direction is the sun's azimuth plus 180 degrees, in eight compass names.
function Get-RainbowDirection([double]$SunAzimuth) {
    $names = @('北', '东北', '东', '东南', '南', '西南', '西', '西北')
    $anti = ($SunAzimuth + 180) % 360
    return $names[[int][math]::Floor((($anti + 22.5) % 360) / 45)]
}

# Liquid rain in an hour (rain + showers; snow does not make a rainbow).
function Get-RainbowRainMm($Hourly, [int]$I) {
    $vals = @(@($Hourly.rain)[$I], @($Hourly.showers)[$I]) | Where-Object { $null -ne $_ }
    if (-not $vals) { return $null }
    return ($vals | Measure-Object -Sum).Sum
}

# { status = possible | none | unavailable; windows = @({ from; to; side }); text; detail }
function ConvertFrom-OpenMeteoRainbow([string]$Json, [string]$Date, [double]$Lat, [double]$Lon) {
    try { $o = $Json | ConvertFrom-Json } catch { return [ordered]@{ status = 'unavailable'; detail = 'Open-Meteo 返回的不是合法 JSON。' } }
    $h = $o.hourly
    if (-not $h -or -not $h.time -or ($null -eq $h.rain -and $null -eq $h.showers) -or $null -eq $h.sunshine_duration) { return [ordered]@{ status = 'unavailable'; detail = 'Open-Meteo 返回缺少逐小时降雨或日照。' } }
    if ($null -eq $o.utc_offset_seconds) { return [ordered]@{ status = 'unavailable'; detail = 'Open-Meteo 返回缺少 utc_offset_seconds，无法换算太阳位置。' } }
    $offset = [TimeSpan]::FromSeconds([double]$o.utc_offset_seconds)
    $rows = @{}
    for ($i = 0; $i -lt @($h.time).Count; $i++) {
        # Each value is the sum over the hour ending at time.
        $end = [datetime]::ParseExact([string]$h.time[$i], 'yyyy-MM-ddTHH:mm', [cultureinfo]::InvariantCulture)
        $rows[$end] = @{ rain = (Get-RainbowRainMm $h $i); sun = $h.sunshine_duration[$i] }
    }
    $day = [datetime]::ParseExact($Date, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture)
    if (-not $rows.ContainsKey($day.AddHours(12))) { return [ordered]@{ status = 'unavailable'; detail = "Open-Meteo 预报不包含 $Date。" } }
    $starts = @(); $dirs = @{}
    for ($start = $RainbowFirstHour; $start -le $RainbowLastHour; $start++) {
        $end = $day.AddHours($start + 1)
        $r = $rows[$end]
        if (-not $r -or $null -eq $r.rain -or [double]$r.rain -lt $RainbowRainMm) { continue }
        $sunny = $false
        foreach ($d in 0, -1, 1) {
            $s = $rows[$end.AddHours($d)]
            if ($s -and $null -ne $s.sun -and [double]$s.sun -ge $RainbowSunSeconds) { $sunny = $true; break }
        }
        if (-not $sunny) { continue }
        # The sun is taken in the middle of the rain hour: the hour that is shown.
        $pos = Get-SunPosition ($end.AddMinutes(-30) - $offset) $Lat $Lon
        if ($pos.Elevation -gt $RainbowMinElevation -and $pos.Elevation -lt $RainbowMaxElevation) { $starts += $start; $dirs[$start] = Get-RainbowDirection $pos.Azimuth }
    }
    if ($starts.Count -eq 0) { return [ordered]@{ status = 'none'; windows = @(); text = $null; detail = '' } }
    # Merge consecutive hours that look the same way.
    $windows = @(); $from = $starts[0]; $prev = $starts[0]
    foreach ($s in @($starts | Select-Object -Skip 1) + @(-1)) {
        if ($s -eq $prev + 1 -and $dirs[$s] -eq $dirs[$from]) { $prev = $s; continue }
        $windows += [ordered]@{ from = $from; to = $prev + 1; side = $dirs[$from] }
        $from = $s; $prev = $s
    }
    $parts = @($windows | ForEach-Object { "$($_.from)–$($_.to) 时" })
    $sides = @($windows | ForEach-Object { $_.side } | Select-Object -Unique)
    $text = if ($windows.Count -eq 1) { "$($parts[0])阵雨间有阳光，$($windows[0].side)方天空可能见到彩虹" }
    elseif ($sides.Count -eq 1) { "$($parts -join '、')阵雨间有阳光，$($sides[0])方天空可能见到彩虹" }
    else {
        # Name the direction once per run of windows looking the same way: "7–10 时西方、11–12 时、13–14 时北方".
        $named = for ($i = 0; $i -lt $windows.Count; $i++) {
            $last = ($i -eq $windows.Count - 1) -or ($windows[$i + 1].side -ne $windows[$i].side)
            "$($parts[$i])$(if ($last) { "$($windows[$i].side)方" })"
        }
        ($named -join '、') + '天空可能见到彩虹（阵雨间有阳光）'
    }
    return [ordered]@{ status = 'possible'; windows = $windows; text = $text; detail = '' }
}

# One location: fetch and compute. A location without coordinates gets nothing.
function Get-RainbowHint($Loc, [string]$Date, [string]$TimeZone) {
    if (-not (($Loc.latitude -is [ValueType]) -and ($Loc.longitude -is [ValueType]))) { return $null }
    $lat = [double]$Loc.latitude; $lon = [double]$Loc.longitude
    $url = Get-OpenMeteoRainbowUrl $lat $lon $TimeZone
    $resp = Invoke-WsFetch 'open_meteo_rainbow' $url 20
    if (-not $resp.ok) { return [ordered]@{ status = 'unavailable'; windows = @(); text = $null; detail = "请求失败：$($resp.error)" } }
    $r = ConvertFrom-OpenMeteoRainbow $resp.text $Date $lat $lon
    $r.source = 'Open-Meteo（模型预报推算）'
    return $r
}

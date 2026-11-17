param()

# Weather fetch (scripts/fetch-weather.ps1, scripts/lib/weather-sources.ps1):
# adapters with their four separate judgements, field-by-field forecast
# filling, warning cross-check, "unconfirmed" never reported as "none", and
# the 24-hour demotion memory. No network: fixtures under
# tests/fixtures/weather-sources and the DAILY_BRIEF_TEST_WEATHER_SOURCES seam.

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$fx = Join-Path $PSScriptRoot "fixtures/weather-sources"
$script = Join-Path $repoRoot "scripts/fetch-weather.ps1"
$u8 = [System.Text.UTF8Encoding]::new($false)
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-weather-fetch-" + [guid]::NewGuid().ToString("N"))
. (Join-Path $repoRoot "scripts/lib/weather-sources.ps1")

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}
function Read-Fixture([string]$Name) { return [IO.File]::ReadAllText((Join-Path $fx $Name), $u8) }
# ConvertFrom-Json turns ISO strings into DateTime.
function Get-Utc($v) { if ($null -eq $v) { return $null }; if ($v -is [datetime]) { return $v.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ") }; return [string]$v }

$date = "2026-11-09"
try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    # ------------------------------------------------------------ tenki forecast
    $html = Read-Fixture "tenki_forecast.html"
    $r = ConvertFrom-TenkiForecast $html $date
    Assert-True ($r.state -eq "ok" -and $r.data.weather -eq "曇時々雨" -and $r.data.high_temp -eq 16 -and $r.data.low_temp -eq 11) "tenki forecast parses weather and temperatures. $($r | ConvertTo-Json -Compress -Depth 5)"
    Assert-True ($r.data.precipitation.text -eq "06-12时 60%／12-18时 60%／18-24时 40%" -and $null -eq $r.data.precipitation.slots[0].pop) "past periods ('---') stay empty, the rest are read."
    $r = ConvertFrom-TenkiForecast $html "2026-11-10"
    Assert-True ($r.timely -eq "stale" -and $r.state -eq "attention") "yesterday's page is stale for today."
    $r = ConvertFrom-TenkiForecast ($html -replace 'rain-probability', 'renamed-row') $date
    Assert-True ($r.valid -eq "fail" -and $r.state -eq "attention" -and $null -eq $r.data.precipitation -and $r.data.high_temp -eq 16) "a missing field keeps the others and is reported."
    $r = ConvertFrom-TenkiForecast "<html>redesigned</html>" $date
    Assert-True ($r.parse -eq "fail" -and $r.state -eq "failed") "a changed page structure is 'failed'."
    Write-Output "PASS: tenki forecast adapter"

    # ------------------------------------------------------------ JMA r8
    $jma = Read-Fixture "jma_r8_270000.json"
    $r = ConvertFrom-JmaWarningR8 $jma "2721200" $date
    Assert-True ($r.state -eq "ok" -and $r.timely -eq "n/a" -and $r.data.status -eq "none") "r8: nothing active for Yao; old reports are not stale."
    Assert-True (@($r.data.lifted_today).Count -eq 1 -and $r.data.lifted_today[0].name -eq "乾燥注意報") "r8: today's lift is reported."
    $reports = $jma | ConvertFrom-Json
    foreach ($rep in $reports) { foreach ($it in $rep.warning.class20Items) { if ($it.areaCode -eq "2721200" -and $rep.dataTypeCode -eq "VPWW61") { $it.kinds = @([pscustomobject]@{ code = "21"; status = "継続" }, [pscustomobject]@{ code = "43"; status = "発表" }) } } }
    $r = ConvertFrom-JmaWarningR8 (ConvertTo-Json $reports -Depth 20) "2721200" $date
    $names = @($r.data.items | ForEach-Object { $_.name })
    Assert-True ($r.data.status -eq "active" -and $names -contains "乾燥注意報" -and $names -contains "大雨危険警報（レベル4）") "r8: active kinds get their official names and levels. got: $($names -join ', ')"
    foreach ($rep in $reports) { foreach ($it in $rep.warning.class20Items) { if ($it.areaCode -eq "2721200" -and $rep.dataTypeCode -eq "VPWW61") { $it.kinds = @([pscustomobject]@{ code = "99"; status = "発表" }) } } }
    $r = ConvertFrom-JmaWarningR8 (ConvertTo-Json $reports -Depth 20) "2721200" $date
    Assert-True ($r.state -eq "attention" -and $r.data.items[0].name -eq "未知代码 99" -and $r.data.items[0].verified -eq $false -and @($r.data.unverified_codes) -contains "99") "r8: an unknown code is kept but marked unverified, not dropped."
    $broken = $jma | ConvertFrom-Json
    $broken[0].PSObject.Properties.Remove("warning")
    $r = ConvertFrom-JmaWarningR8 (ConvertTo-Json $broken -Depth 20) "2721200" $date
    Assert-True ($r.state -eq "attention" -and $r.data.coverage -eq "partial" -and $r.data.status -eq "unconfirmed") "r8: with some reports unreadable, nothing found is 'unconfirmed', not 'none'."
    foreach ($rep in $broken) { foreach ($it in @($rep.warning.class20Items)) { if ($it.areaCode -eq "2721200" -and $rep.dataTypeCode -eq "VPWW61") { $it.kinds = @([pscustomobject]@{ code = "21"; status = "発表" }) } } }
    $r = ConvertFrom-JmaWarningR8 (ConvertTo-Json $broken -Depth 20) "2721200" $date
    Assert-True ($r.data.coverage -eq "partial" -and $r.data.status -eq "active") "r8: a warning found in the readable reports is still reported."
    $r = ConvertFrom-JmaWarningR8 $jma "2799999" $date
    Assert-True ($r.state -eq "failed" -and $r.valid -eq "fail") "r8: an area code that is not in the data is 'failed' (config error)."
    $r = ConvertFrom-JmaWarningR8 '{"not":"r8"}' "2721200" $date
    Assert-True ($r.state -eq "failed" -and $r.parse -eq "fail") "r8: an unexpected structure is 'failed'."
    Write-Output "PASS: JMA r8 adapter (names, levels, lifts, unknown codes, wrong area)"

    # ------------------------------------------------------------ tenki warnings + cross-check
    $none = ConvertFrom-TenkiWarning (Read-Fixture "tenki_warning_none.html") $date
    $active = ConvertFrom-TenkiWarning (Read-Fixture "tenki_warning_active.html") $date
    Assert-True ($none.state -eq "ok" -and $none.data.status -eq "none") "tenki: 'not announced' is none."
    Assert-True ($active.data.status -eq "active" -and $active.data.items[0].name -eq "乾燥注意報" -and $active.data.items[0].level -eq "注意報") "tenki: active warnings keep name and level."
    $r = ConvertFrom-TenkiWarning "<html></html>" $date
    Assert-True ($r.state -eq "failed") "tenki: a page without the status block is 'failed'."
    $jmaDry = [ordered]@{ items = @([ordered]@{ name = "乾燥注意報" }) }
    Assert-True ((Compare-WarningResults $jmaDry $active.data).agree) "cross-check: same warnings agree."
    $c = Compare-WarningResults $jmaDry $none.data
    Assert-True (-not $c.agree -and $c.detail -match "不一致") "cross-check: different warnings are reported."
    $lv = [ordered]@{ items = @([ordered]@{ name = "大雨注意報（レベル2）" }) }
    Assert-True ((Compare-WarningResults $lv ([ordered]@{ items = @([ordered]@{ name = "大雨注意報" }) })).agree) "cross-check ignores the （レベルN） tail."
    Write-Output "PASS: tenki warning adapter and cross-check"

    # ------------------------------------------------------------ Open-Meteo
    $r = ConvertFrom-OpenMeteoForecast (Read-Fixture "open_meteo.json") $date
    Assert-True ($r.state -eq "ok" -and $r.data.language -eq "zh" -and $null -ne $r.data.high_temp -and $r.data.precipitation.slots.Count -eq 4) "Open-Meteo parses today."
    $r = ConvertFrom-OpenMeteoForecast (Read-Fixture "open_meteo.json") "2026-12-01"
    Assert-True ($r.timely -eq "stale") "Open-Meteo without today is stale."
    Write-Output "PASS: Open-Meteo adapter"

    # ------------------------------------------------------------ script end to end (seam)
    $cfgPath = Join-Path $tempRoot "config.json"
    $cfg = [ordered]@{
        timezone = "Asia/Tokyo"
        weather  = [ordered]@{
            locations  = @(
                [ordered]@{ id = "yao"; display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61
                    forecast_sources = @([ordered]@{ type = "tenki_forecast"; url = "https://tenki.jp/forecast/6/30/6200/27212/" }, [ordered]@{ type = "open_meteo" })
                    warning_sources  = @([ordered]@{ type = "jma_warning"; office = "270000"; area = "2721200" }, [ordered]@{ type = "tenki_warning"; url = "https://tenki.jp/bousai/warn/6/30/2721200/" })
                },
                [ordered]@{ id = "home"; display_area = "上海·浦东" }
            )
        }
    }
    [IO.File]::WriteAllText($cfgPath, (ConvertTo-Json $cfg -Depth 10), $u8)
    $seam = Join-Path $tempRoot "net"; New-Item -ItemType Directory -Path $seam | Out-Null
    $health = Join-Path $tempRoot "source-health.json"
    function Set-Net([hashtable]$Bodies, [hashtable]$Statuses = @{}) {
        Get-ChildItem -LiteralPath $seam -File | Remove-Item -Force
        foreach ($k in $Bodies.Keys) { [IO.File]::WriteAllText((Join-Path $seam "$k.body"), $Bodies[$k], $u8) }
        foreach ($k in $Statuses.Keys) { [IO.File]::WriteAllText((Join-Path $seam "$k.status"), [string]$Statuses[$k], $u8) }
    }
    function Invoke-Fetch([string]$Now) {
        $out = Join-Path $tempRoot ([guid]::NewGuid().ToString("N") + ".json")
        $env:DAILY_BRIEF_TEST_WEATHER_SOURCES = $seam
        Remove-Item -LiteralPath (Join-Path $seam "requests.log") -ErrorAction SilentlyContinue
        try { $log = & pwsh -NoProfile -File $script -Date $date -ConfigPath $cfgPath -OutFile $out -HealthPath $health -Now $Now 2>&1 }
        finally { Remove-Item Env:DAILY_BRIEF_TEST_WEATHER_SOURCES }
        Assert-True ($LASTEXITCODE -eq 0) "fetch-weather must exit 0: $log"
        return [pscustomobject]@{ Result = ([IO.File]::ReadAllText($out, $u8) | ConvertFrom-Json); Requests = @(Get-Content -LiteralPath (Join-Path $seam "requests.log")) }
    }
    $all = @{ tenki_forecast = (Read-Fixture "tenki_forecast.html"); open_meteo = (Read-Fixture "open_meteo.json"); jma_warning = $jma; tenki_warning = (Read-Fixture "tenki_warning_none.html") }

    # 1. everything works: tenki fills all fields, Open-Meteo is not requested
    Set-Net $all
    $x = Invoke-Fetch "2026-11-09T00:00:00Z"
    $ib = $x.Result.locations[0]
    Assert-True ($ib.scripted -and $ib.forecast.complete -and $ib.forecast.weather.value -eq "曇時々雨") "all sources fine: forecast complete from tenki."
    Assert-True (-not ($x.Requests -match '^open_meteo ')) "Open-Meteo is not requested when tenki is complete."
    Assert-True ($ib.warning.status -eq "none" -and $ib.warning.source -like "jma_warning:*" -and $ib.warning.cross_check.agree) "warnings from JMA, cross-checked with tenki."
    Assert-True (-not $x.Result.locations[1].scripted) "a location without fixed sources stays with the search flow."
    Assert-True (@($ib.sources).Count -eq 3 -and $ib.sources[0].url -like "https://tenki.jp/forecast/*") "evidence-shaped sources are listed."

    # 2. tenki forecast 404: Open-Meteo fills in, tenki demoted for 24 h
    Set-Net $all @{ tenki_forecast = 404 }
    $null = Invoke-Fetch "2026-11-09T00:05:00Z"
    $h = Get-Content -LiteralPath $health -Raw | ConvertFrom-Json -AsHashtable
    Assert-True ($null -eq $h["tenki_forecast:https://tenki.jp/forecast/6/30/6200/27212/"].degraded_until -and $h["tenki_forecast:https://tenki.jp/forecast/6/30/6200/27212/"].failed_count -eq 1) "one failure alone does not demote a source."
    $x = Invoke-Fetch "2026-11-09T00:10:00Z"
    $ib = $x.Result.locations[0]
    Assert-True ($ib.forecast.complete -and $ib.forecast.weather.source -like "open_meteo:*") "tenki 404: Open-Meteo fills the forecast."
    $tk = @($ib.attempts | Where-Object { $_.type -eq "tenki_forecast" })[0]
    Assert-True ($tk.request -eq "fail" -and $tk.state -eq "failed") "404 is 'failed'."
    $h = Get-Content -LiteralPath $health -Raw | ConvertFrom-Json -AsHashtable
    Assert-True ((Get-Utc $h["tenki_forecast:https://tenki.jp/forecast/6/30/6200/27212/"].degraded_until) -eq "2026-11-10T00:10:00Z") "a source failing twice in a row is demoted for 24 hours."

    # 3. within 24 h the demoted source goes last (not requested when Open-Meteo is complete)
    Set-Net $all
    $x = Invoke-Fetch "2026-11-09T06:00:00Z"
    Assert-True (-not ($x.Requests -match '^tenki_forecast') -and $x.Result.locations[0].forecast.weather.source -like "open_meteo:*") "a demoted source is tried after the others."

    # 4. after 24 h it is tried first again; one success clears the demotion
    $x = Invoke-Fetch "2026-11-10T01:00:00Z"
    Assert-True ($x.Requests[0] -match '^tenki_forecast' -and $x.Result.locations[0].forecast.weather.source -like "tenki_forecast:*") "after 24 hours the source is first again."
    $h = Get-Content -LiteralPath $health -Raw | ConvertFrom-Json -AsHashtable
    Assert-True ($null -eq $h["tenki_forecast:https://tenki.jp/forecast/6/30/6200/27212/"].degraded_until) "one success clears the demotion."

    # 5. timeouts are 'unconfirmed' and never demote; JMA down -> tenki answers
    $noJma = $all.Clone(); $noJma.Remove("jma_warning")
    Set-Net $noJma
    $x = Invoke-Fetch "2026-11-09T00:20:00Z"
    $ib = $x.Result.locations[0]
    $ja = @($ib.attempts | Where-Object { $_.type -eq "jma_warning" })[0]
    Assert-True ($ja.state -eq "unconfirmed" -and $ib.warning.status -eq "none" -and $ib.warning.source -like "tenki_warning:*") "JMA unreachable: tenki answers, JMA is 'unconfirmed'."
    $h = Get-Content -LiteralPath $health -Raw | ConvertFrom-Json -AsHashtable
    Assert-True ($null -eq $h["jma_warning:270000/2721200"].degraded_until) "'unconfirmed' never demotes a source."

    # 6. no warning source usable -> unconfirmed, never none
    $noWarn = $all.Clone(); $noWarn.Remove("jma_warning"); $noWarn.Remove("tenki_warning")
    Set-Net $noWarn
    $x = Invoke-Fetch "2026-11-09T00:30:00Z"
    Assert-True ($x.Result.locations[0].warning.status -eq "unconfirmed" -and $x.Result.locations[0].warning.text -match "未能确认") "no usable warning source: 'unconfirmed', never 'none'."

    # 7. a demoted warning source is still tried
    Set-Net $all @{ jma_warning = 410 }
    $null = Invoke-Fetch "2026-11-09T00:40:00Z"
    $null = Invoke-Fetch "2026-11-09T00:45:00Z"
    Set-Net $all
    $x = Invoke-Fetch "2026-11-09T01:00:00Z"
    Assert-True ($x.Requests -match '^jma_warning' -and $x.Result.locations[0].warning.source -like "jma_warning:*") "a demoted warning source is still tried and, when it works, answers."

    # 8. disagreement between JMA and tenki is reported
    $dis = $all.Clone(); $dis.tenki_warning = Read-Fixture "tenki_warning_active.html"
    Set-Net $dis
    $x = Invoke-Fetch "2026-11-09T01:10:00Z"
    Assert-True (-not $x.Result.locations[0].warning.cross_check.agree -and $x.Result.locations[0].warning.status -eq "none") "a JMA/tenki disagreement is recorded; JMA stays the answer."

    # 9. JMA with an unknown code: tenki answers; without tenki the state is unconfirmed
    $unk = $jma | ConvertFrom-Json
    foreach ($rep in $unk) { foreach ($it in $rep.warning.class20Items) { if ($it.areaCode -eq "2721200" -and $rep.dataTypeCode -eq "VPWW61") { $it.kinds = @([pscustomobject]@{ code = "99"; status = "発表" }) } } }
    $withUnknown = $all.Clone(); $withUnknown.jma_warning = (ConvertTo-Json $unk -Depth 20); $withUnknown.tenki_warning = Read-Fixture "tenki_warning_active.html"
    Set-Net $withUnknown
    $w = (Invoke-Fetch "2026-11-09T01:20:00Z").Result.locations[0].warning
    Assert-True ($w.status -eq "active" -and $w.source -like "tenki_warning:*" -and $w.items[0].name -eq "乾燥注意報" -and $w.note -match "99") "an unverified JMA code never answers: tenki does, and the note says why."
    $withUnknown.Remove("tenki_warning"); Set-Net $withUnknown
    $w = (Invoke-Fetch "2026-11-09T01:30:00Z").Result.locations[0].warning
    Assert-True ($w.status -eq "unconfirmed" -and $w.items[0].verified -eq $false -and $w.text -match "未能确认") "an unverified JMA code alone is 'unconfirmed' (left to the Collector), items kept."
    # 10. JMA with some reports unreadable never answers as complete
    $part = $jma | ConvertFrom-Json
    $part[0].PSObject.Properties.Remove("warning")
    foreach ($rep in $part) { foreach ($it in @($rep.warning.class20Items)) { if ($it.areaCode -eq "2721200" -and $rep.dataTypeCode -eq "VPWW61") { $it.kinds = @([pscustomobject]@{ code = "21"; status = "発表" }) } } }
    $partial = $all.Clone(); $partial.jma_warning = (ConvertTo-Json $part -Depth 20); $partial.tenki_warning = Read-Fixture "tenki_warning_active.html"
    Set-Net $partial
    $ib = (Invoke-Fetch "2026-11-09T01:40:00Z").Result.locations[0]
    Assert-True ($ib.warning.status -eq "active" -and $ib.warning.source -like "tenki_warning:*" -and $ib.warning.note -match "覆盖不全") "partial JMA + tenki: tenki answers, the note says JMA was incomplete."
    $jf = @($ib.sources | Where-Object { $_.name -like "気象庁*" })[0].supporting_fact
    Assert-True ($jf -match "乾燥注意報" -and $jf -match "可能不完整" -and $jf -notmatch "なし") "partial JMA evidence says what it found and that it may be incomplete. got: $jf"
    $partial.Remove("tenki_warning"); Set-Net $partial
    $ib = (Invoke-Fetch "2026-11-09T01:50:00Z").Result.locations[0]
    Assert-True ($ib.warning.status -eq "unconfirmed" -and $ib.warning.items[0].name -eq "乾燥注意報" -and $ib.warning.text -match "未能确认") "partial JMA alone is 'unconfirmed'; the warning it found is kept for the Collector."
    $empty = $jma | ConvertFrom-Json
    $empty[0].PSObject.Properties.Remove("warning")
    $noneFound = $all.Clone(); $noneFound.Remove("tenki_warning"); $noneFound.jma_warning = (ConvertTo-Json $empty -Depth 20)
    Set-Net $noneFound
    $ib = (Invoke-Fetch "2026-11-09T02:00:00Z").Result.locations[0]
    $jf = @($ib.sources | Where-Object { $_.name -like "気象庁*" })[0].supporting_fact
    Assert-True ($ib.warning.status -eq "unconfirmed" -and $jf -match "未能确认" -and $jf -notmatch "なし") "an 'unconfirmed' source is never cited as 'なし'. got: $jf"

    Write-Output "PASS: fetch-weather end to end (fill order, demotion and recovery, unconfirmed, cross-check, unknown codes)"

    # ------------------------------------------------------------ rainbow hint
    . (Join-Path $repoRoot "scripts/lib/rainbow.ps1")
    # Open-Meteo hourly answer for 2 days; $Rain / $Sun: hour-ending "yyyy-MM-ddTHH" -> mm / seconds.
    # $Showers / $Snow (optional): the same for showers and snowfall; snow is never rain.
    function New-RainbowJson([string]$Day, [hashtable]$Rain, [hashtable]$Sun, [hashtable]$Showers = @{}, [hashtable]$Snow = @{}) {
        $start = [datetime]::ParseExact($Day, "yyyy-MM-dd", $null)
        $time = @(); $p = @(); $sh = @(); $sn = @(); $s = @()
        $at = { param($h, $k) if ($h.ContainsKey($k)) { $h[$k] } else { 0.0 } }
        for ($i = 0; $i -lt 48; $i++) {
            $k = $start.AddHours($i).ToString("yyyy-MM-ddTHH")
            $time += "$($k):00"; $p += (& $at $Rain $k); $sh += (& $at $Showers $k); $sn += (& $at $Snow $k); $s += (& $at $Sun $k)
        }
        return ([ordered]@{ utc_offset_seconds = 32400; hourly = [ordered]@{ time = $time; rain = $p; showers = $sh; snowfall = $sn; sunshine_duration = $s } } | ConvertTo-Json -Depth 4)
    }
    $p = Get-SunPosition ([datetime]"2026-11-17T03:00:00") 34.63 135.61   # 12:00 JST
    Assert-True ([math]::Abs($p.Elevation - 36.3) -lt 1 -and [math]::Abs($p.Azimuth - 180) -lt 8) "sun position at Osaka noon in November: $($p.Elevation) / $($p.Azimuth)"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson $date @{ "$($date)T17" = 0.5 } @{ "$($date)T17" = 1800 }) $date 34.63 135.61
    Assert-True ($r.status -eq "possible" -and $r.text -eq "16–17 时阵雨间有阳光，东北方天空可能见到彩虹") "afternoon shower in sunshine (November): north-east, opposite the sun. got: $($r.text)"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson $date @{ "$($date)T08" = 0.3 } @{ "$($date)T09" = 900 }) $date 34.63 135.61
    Assert-True ($r.status -eq "possible" -and $r.text -eq "7–8 时阵雨间有阳光，西北方天空可能见到彩虹") "morning rain, sun the hour after: north-west. got: $($r.text)"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson $date @{ "$($date)T08" = 0.3; "$($date)T17" = 0.3 } @{ "$($date)T08" = 900; "$($date)T17" = 900 }) $date 34.63 135.61
    Assert-True ($r.text -eq "7–8 时西北方、16–17 时东北方天空可能见到彩虹（阵雨间有阳光）" -and @($r.windows).Count -eq 2) "two windows on both sides. got: $($r.text)"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson $date @{ "$($date)T13" = 0.5 } @{ "$($date)T13" = 1800 }) $date 34.63 135.61
    Assert-True ($r.text -eq "12–13 时阵雨间有阳光，北方天空可能见到彩虹") "winter noon: the sun is low in the south, the rainbow is in the north. got: $($r.text)"
    $h = @{}; $sun = @{}; foreach ($i in 11..15) { $h["$($date)T$i"] = 0.5; $sun["$($date)T$i"] = 1800 }
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson $date $h $sun) $date 34.63 135.61
    Assert-True ($r.text -eq "10–13 时北方、13–15 时东北方天空可能见到彩虹（阵雨间有阳光）" -and @($r.windows).Count -eq 2) "a run across noon is split where the direction turns. got: $($r.text)"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson "2026-11-17" @{ "2026-11-17T18" = 0.5 } @{ "2026-11-17T17" = 1800 }) "2026-11-17" 34.63 135.61
    Assert-True ($r.status -eq "none") "rain after sunset with sun the hour before: the shown hour needs the sun up"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson $date @{} @{ "$($date)T17" = 1800 } @{} @{ "$($date)T17" = 1.0 }) $date 34.63 135.61
    Assert-True ($r.status -eq "none") "snow in sunshine is not a rainbow"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson $date @{} @{ "$($date)T17" = 1800 } @{ "$($date)T17" = 0.4 }) $date 34.63 135.61
    Assert-True ($r.status -eq "possible") "showers count as rain"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson $date @{ "$($date)T17" = 0.5 } @{ "$($date)T15" = 1800 }) $date 34.63 135.61
    Assert-True ($r.status -eq "none") "sunshine two hours away does not count"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson $date @{ "$($date)T17" = 0.05 } @{ "$($date)T17" = 1800 }) $date 34.63 135.61
    Assert-True ($r.status -eq "none") "a trace of rain (< 0.1 mm) does not count"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson "2026-06-21" @{ "2026-06-21T13" = 1.0 } @{ "2026-06-21T13" = 1800 }) "2026-06-21" 34.63 135.61
    Assert-True ($r.status -eq "none") "midsummer noon: the sun is too high for a rainbow"
    $r = ConvertFrom-OpenMeteoRainbow (New-RainbowJson $date @{} @{}) "2026-12-01" 34.63 135.61
    Assert-True ($r.status -eq "unavailable") "a forecast without the day is 'unavailable'"
    $noOffset = (New-RainbowJson $date @{ "$($date)T17" = 0.5 } @{ "$($date)T17" = 1800 }) -replace '"utc_offset_seconds":\s*32400,?', ''
    $r = ConvertFrom-OpenMeteoRainbow $noOffset $date 34.63 135.61
    Assert-True ($r.status -eq "unavailable") "a response without utc_offset_seconds is 'unavailable', not a guess at UTC"
    $rb = $all.Clone(); $rb.open_meteo_rainbow = (New-RainbowJson $date @{ "$($date)T17" = 0.5 } @{ "$($date)T17" = 1800 }); Set-Net $rb
    $x = Invoke-Fetch "2026-11-09T03:00:00Z"
    Assert-True ($x.Result.locations[0].rainbow.status -eq "possible" -and $x.Result.locations[0].rainbow.windows[0].side -eq "东北" -and $null -eq $x.Result.locations[1].rainbow) "fetch-weather: rainbow for a location with coordinates only"
    Set-Net $all
    $x = Invoke-Fetch "2026-11-09T03:10:00Z"
    Assert-True ($x.Result.locations[0].rainbow.status -eq "unavailable" -and $x.Result.locations[0].forecast.complete) "rainbow request failing changes nothing else"
    Write-Output "PASS: rainbow hint"

    # ------------------------------------------------------------ HTTP limits
    # Invoke-WsFetch against a local server standing in for the fixed host
    # (127.0.0.1; "localhost" plays another host): a redirect to another host
    # is refused before it is requested, a same-host redirect is followed, and
    # an oversized body is abandoned while reading, with or without a declared
    # length.
    $l = [System.Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0); $l.Start(); $port = $l.LocalEndpoint.Port; $l.Stop()
    $hits = Join-Path $tempRoot "hits.log"
    $serverScript = Join-Path $tempRoot "server.ps1"
    [IO.File]::WriteAllText($serverScript, @'
param([int]$Port, [string]$Hits)
$h = [System.Net.HttpListener]::new()
$h.Prefixes.Add("http://127.0.0.1:$Port/"); $h.Prefixes.Add("http://localhost:$Port/")
$h.Start()
while ($h.IsListening) {
    $c = $h.GetContext(); $p = $c.Request.Url.AbsolutePath
    [IO.File]::AppendAllText($Hits, "$($c.Request.Url.Host)$p`n")
    $r = $c.Response
    try {
        switch ($p) {
            '/other' { $r.StatusCode = 302; $r.RedirectLocation = "http://localhost:$Port/elsewhere" }
            '/same' { $r.StatusCode = 302; $r.RedirectLocation = "/ok" }
            '/ok' { $b = [Text.Encoding]::UTF8.GetBytes('hello 八尾'); $r.ContentType = 'text/html; charset=utf-8'; $r.OutputStream.Write($b, 0, $b.Length) }
            '/big' { $r.SendChunked = $true; $chunk = [byte[]]::new(1MB); try { for ($i = 0; $i -lt 8; $i++) { $r.OutputStream.Write($chunk, 0, $chunk.Length) } } catch { } }
            '/big-declared' { $r.ContentLength64 = 8MB; try { $r.OutputStream.Write([byte[]]::new(1024), 0, 1024) } catch { } }
            '/stall' { $r.ContentLength64 = 1000; $b = [byte[]]::new(10); $r.OutputStream.Write($b, 0, 10); $r.OutputStream.Flush(); Start-Sleep -Seconds 30 }
            '/stop' { $h.Stop() }
            default { $r.StatusCode = 404 }
        }
    }
    finally { try { $r.Close() } catch { } }
}
'@, $u8)
    $srv = Start-Process pwsh -ArgumentList @("-NoProfile", "-File", $serverScript, "-Port", $port, "-Hits", $hits) -PassThru -WindowStyle Hidden
    try {
        for ($i = 0; $i -lt 100; $i++) { try { $t = [System.Net.Sockets.TcpClient]::new("127.0.0.1", $port); $t.Close(); break } catch { Start-Sleep -Milliseconds 100 } }
        $savedHosts = $script:WsHosts.Clone(); $savedScheme = $script:WsScheme
        $script:WsHosts["tenki_forecast"] = "127.0.0.1"; $script:WsScheme = "http"
        $base = "http://127.0.0.1:$port"
        $r = Invoke-WsFetch "tenki_forecast" "$base/other"
        Assert-True (-not $r.ok -and $r.error -match "其他域名") "a redirect to another host must be refused. got: $($r.error)"
        $r = Invoke-WsFetch "tenki_forecast" "$base/same"
        Assert-True ($r.ok -and $r.text -eq "hello 八尾") "a same-host redirect is followed and the body decoded. got: $($r | ConvertTo-Json -Compress)"
        $r = Invoke-WsFetch "tenki_forecast" "$base/big"
        Assert-True (-not $r.ok -and $r.error -match "已停止读取") "an oversized body without a length is abandoned while reading. got: $($r.error)"
        $r = Invoke-WsFetch "tenki_forecast" "$base/big-declared"
        Assert-True (-not $r.ok -and $r.error -match "响应过大") "a declared oversized body is refused before reading. got: $($r.error)"
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $r = Invoke-WsFetch "tenki_forecast" "$base/stall" 2
        $sw.Stop()
        Assert-True (-not $r.ok -and $r.error -match "超时" -and $sw.Elapsed.TotalSeconds -lt 6) "headers then a stalled body must time out within the deadline. took $([int]$sw.Elapsed.TotalSeconds)s: $($r.error)"
        $r = Invoke-WsFetch "tenki_forecast" "http://localhost:$port/ok"
        Assert-True (-not $r.ok -and $r.error -match "固定域名") "another host is never requested directly."
        $log = @(Get-Content -LiteralPath $hits)
        Assert-True (-not ($log -match "elsewhere") -and -not ($log -match "^localhost")) "nothing may be requested from another host. log: $($log -join ', ')"
        $script:WsHosts = $savedHosts; $script:WsScheme = $savedScheme
        try { $null = Invoke-WebRequest "$base/stop" -TimeoutSec 2 } catch { }
    }
    finally { Stop-Process -Id $srv.Id -Force -ErrorAction SilentlyContinue }
    Write-Output "PASS: HTTP limits (cross-host redirect refused before requesting, same-host redirect followed, size cap while reading, one deadline for headers and body)"

    Write-Output ""
    Write-Output "All weather-fetch tests PASS."
}
finally {
    if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force }
}

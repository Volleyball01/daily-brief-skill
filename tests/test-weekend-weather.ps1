param([switch]$KeepTemp)

# scripts/add-weekend-weather.ps1: Thursday 连休 / 周末天气 lines and each
# event's weather in 本周末活动, from tenki.jp pages (offline: the
# weather-sources seam answers), with a snapshot so reruns write the same
# bytes. Never fatal.
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$script = Join-Path $repoRoot "scripts/add-weekend-weather.ps1"
$fixtures = Join-Path $PSScriptRoot "fixtures/weekend-weather"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$failures = New-Object System.Collections.Generic.List[string]
. (Join-Path $PSScriptRoot "lib/invoke-inproc.ps1")
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { $failures.Add($Message); Write-Output "  FAIL: $Message" } }

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) "daily-brief-weekend-weather-$PID"
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

$ww = [ordered]@{
    places   = "jp-kansai"
    overview = [ordered]@{ name = "tenki.jp 近畿 2周天气"; url = "https://tenki.jp/week/6/" }
    cities   = @([ordered]@{ place = "八尾市"; label = "八尾" }, [ordered]@{ place = "大阪市"; label = "大阪" }, [ordered]@{ place = "不存在市"; label = "无" })
}
function New-Config([bool]$WithWeather = $true) {
    $loc = [ordered]@{ id = "yao"; display_area = "大阪·八尾"; local_columns = [ordered]@{ market = "JP" } }
    if ($WithWeather) { $loc.local_columns.weekend_weather = $ww }
    $p = Join-Path $tempRoot ("config-" + [guid]::NewGuid().ToString("N") + ".json")
    [IO.File]::WriteAllText($p, ([ordered]@{ weather = [ordered]@{ locations = @([ordered]@{ id = "x"; display_area = "杭州" }, $loc) } } | ConvertTo-Json -Depth 8), $utf8NoBom)
    return $p
}
$brief = @"
# 2026年11月19日（星期四）早间简报

## 🎡 本周末活动

11/21–11/23 · 提前看好，需要预约的早点订。

1. **御堂筋ランウェイ**（御堂筋大道秀）— 11/22（日）11:00–16:00 · 大阪府大阪市中央区 · 御堂筋。花车巡游。[活动页](https://www.walkerplus.com/event/a/)
2. **箕面の滝 ライトアップ**（箕面瀑布点灯）— 11/21（六）–11/23（一）17:00–21:00 · 箕面市 · 箕面公园。红叶点灯。需预约：网上预约。[活动页](https://www.walkerplus.com/event/b/)
3. **東福寺 特別公開**（东福寺特别公开）— 11/14（六）–12/6（日）· 京都市东山区 · 东福寺。方丈庭园。[活动页](https://www.walkerplus.com/event/c/)
4. **どこかの祭**（某处祭典）— 11/22（日）10:00 · 大阪・京都の各所 · 多处。说明。[活动页](https://www.walkerplus.com/event/d/)
5. **金曜の夜市**（周五夜市）— 11/20（五）18:00 · 吹田市 · 某公园。说明。[活动页](https://www.walkerplus.com/event/e/)
6. **太子の秋**（太子町秋祭）— 11/22（日）10:00 · 兵库县太子町 · 斑鸠寺。说明。[活动页](https://www.walkerplus.com/event/f/)
7. **もう一つの太子**（另一个太子町）— 11/22（日）10:00 · 太子町 · 某处。说明。[活动页](https://www.walkerplus.com/event/g/)

更多：[Walkerplus 大阪府本周末](https://www.walkerplus.com/event_list/weekend/ar0727/)

## 💬 今日寄语

> 早安。
"@
function New-Brief { $p = Join-Path $tempRoot ("brief-" + [guid]::NewGuid().ToString("N") + ".md"); [IO.File]::WriteAllText($p, $brief, $utf8NoBom); return $p }
function New-Seam([switch]$Empty) {
    $d = Join-Path $tempRoot ("seam-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $d | Out-Null
    if (-not $Empty) { Get-ChildItem -LiteralPath $fixtures -Filter '*.body' | Copy-Item -Destination $d }
    return $d
}
function Invoke-WW([string]$Brief, [string]$Date, [string]$Config, [string]$Seam, [string]$Snapshot = '', [string[]]$Extra = @()) {
    $a = @('-BriefPath', $Brief, '-Date', $Date, '-ConfigPath', $Config)
    if ($Snapshot) { $a += @('-SnapshotPath', $Snapshot) }
    $a += $Extra
    $env:DAILY_BRIEF_TEST_WEATHER_SOURCES = $Seam
    try { $r = Invoke-ScriptInProcess -Path $script -Arguments $a }
    finally { $env:DAILY_BRIEF_TEST_WEATHER_SOURCES = $null }
    $log = Join-Path $Seam 'requests.log'
    return [pscustomobject]@{ Code = $r.ExitCode; Text = ($r.Lines -join "`n"); Md = [IO.File]::ReadAllText($Brief); Requests = @(if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log }) }
}

try {
    $cfg = New-Config
    $snap = Join-Path $tempRoot "ev/weekend-weather.json"
    $b = New-Brief
    $r = Invoke-WW $b "2026-11-19" $cfg (New-Seam) $snap
    Assert-True ($r.Code -eq 0) "exit 0: $($r.Text)"
    $md = $r.Md
    Assert-True ($md.Contains("- 连休：11/21（六）–11/23（一）共 3 天 · 11/23 勤劳感谢日")) "连休 line: $md"
    Assert-True ($md.Contains("- 周末天气：tenki.jp 预报｜[tenki.jp 近畿 2周天气](https://tenki.jp/week/6/)")) "heading line"
    Assert-True ($md.Contains("- 天气·八尾：11/21（六）🌤️ 晴时有云 4–13℃ 降水 40%｜11/22（日）☀️ 晴 3–14℃ 降水 10%")) "city row, Saturday and Sunday only"
    Assert-True ($md.Contains("- 天气·大阪：")) "second city row"
    Assert-True (-not $md.Contains("天气·无")) "unknown city has no row"
    Assert-True ($r.Text -match 'city 不存在市 not in jp-kansai') "unknown city reported: $($r.Text)"
    Assert-True ($md.Contains("   - 天气：大阪市中央区｜11/22（日）☀️ 晴 3–14℃ 降水 10%｜[tenki.jp 大阪市中央区](https://tenki.jp/forecast/6/30/6200/27128/10days.html)")) "prefecture dropped, ward matched, one day"
    Assert-True ($md -match '   - 天气：箕面市｜11/21（六）🌧️ 阴短时雨 2–11℃ 降水 60%｜11/22（日）🌤️ 晴时有云 1–12℃ 降水 20%｜\[tenki\.jp 箕面市\]') "箕面 line: $(($md -split "`n") -match '箕面市｜')"
    Assert-True ($md.Contains("   - 天气：京都市东山区｜11/21（六）")) "simplified 东 matches 東山区; long event gets the weekend days"
    Assert-True (-not ($md -match '各所[^\n]*\n   - 天气')) "unknown place: no line"
    Assert-True (-not ($md -match '吹田市 · 某公园[^\n]*\n   - 天气')) "Friday-only event: no line"
    Assert-True ($md -match '早点订。\n\n- 连休' -and $md -match '降水 10%\n\n1\. \*\*御堂筋') "blank lines around the head block"
    Assert-True ($md -match '   - 天气：太子町｜11/22（日）[^
]*\[tenki\.jp 太子町\]\(https://tenki\.jp/forecast/6/31/6310/28464/10days\.html\)') "兵库县太子町 is the 兵庫県 one: $(($md -split "`n") -match '太子町｜')"
    Assert-True (-not ($md -match '太子町 · 某处[^
]*
   - 天气')) "太子町 without a prefecture is ambiguous: no line"
    Assert-True ($r.Text -match 'item 7 without weather: ambiguous place \(太子町') "ambiguity reported: $($r.Text)"
    Assert-True ($r.Text -match 'item 4 without weather: place not in the table' -and $r.Text -match 'item 5 without weather: not on this Saturday or Sunday') "items without a line are reported: $($r.Text)"
    Assert-True ($r.Requests.Count -eq 6) "one request per place (2 cities + 4 events): $($r.Requests.Count)"
    Assert-True (Test-Path -LiteralPath $snap) "snapshot written"

    # Rerun with the snapshot: no request, same bytes; Frozen too.
    $before = $md
    $r = Invoke-WW $b "2026-11-19" $cfg (New-Seam -Empty) $snap
    Assert-True ($r.Md -eq $before) "rerun from snapshot writes the same bytes"
    Assert-True ($r.Requests.Count -eq 0) "rerun makes no request"
    $r = Invoke-WW $b "2026-11-19" $cfg (New-Seam) $snap @('-Frozen')
    Assert-True ($r.Md -eq $before -and $r.Requests.Count -eq 0) "Frozen: same bytes, no request"

    # Frozen without today's snapshot leaves the reviewed lines as they are.
    $reviewed = $r.Md
    Remove-Item -LiteralPath $snap
    $r = Invoke-WW $b "2026-11-19" $cfg (New-Seam) $snap @('-Frozen')
    Assert-True ($r.Md -eq $reviewed -and $r.Requests.Count -eq 0 -and $r.Text -match 'left as reviewed') "Frozen without snapshot keeps the lines: $($r.Text)"

    # Time budget: nothing fetched once it is used up, still exit 0.
    $r = Invoke-WW (New-Brief) "2026-11-19" $cfg (New-Seam) '' @('-BudgetSec', '1')
    Assert-True ($r.Code -eq 0 -and $r.Requests.Count -eq 0 -and $r.Text -match 'time budget \(1 s\) used up') "budget: $($r.Text)"

    # Not Thursday: earlier lines removed, nothing else touched.
    $r = Invoke-WW $b "2026-11-20" $cfg (New-Seam)
    Assert-True ($r.Md -eq $brief) "Friday removes every line it wrote: $($r.Md)"

    # Network failure: no weather lines, 连休 still, exit 0.
    $b2 = New-Brief
    $r = Invoke-WW $b2 "2026-11-19" $cfg (New-Seam -Empty)
    Assert-True ($r.Code -eq 0 -and $r.Md.Contains("- 连休：") -and -not $r.Md.Contains("周末天气") -and -not $r.Md.Contains("   - 天气")) "failure: only 连休: $($r.Text)"

    # Frozen without snapshot: no request, no weather.
    $b3 = New-Brief
    $r = Invoke-WW $b3 "2026-11-19" $cfg (New-Seam) (Join-Path $tempRoot "none/w.json") @('-Frozen')
    Assert-True ($r.Requests.Count -eq 0 -and -not $r.Md.Contains("周末天气")) "Frozen without snapshot fetches nothing"

    # Plain weekend: no 连休 line.
    $b4 = New-Brief
    $r = Invoke-WW $b4 "2026-11-12" $cfg (New-Seam -Empty)
    Assert-True (-not $r.Md.Contains("连休")) "plain weekend has no 连休 line"

    # Not configured: nothing written, no request.
    $b5 = New-Brief
    $r = Invoke-WW $b5 "2026-11-19" (New-Config $false) (New-Seam)
    Assert-True ($r.Md -eq $brief -and $r.Requests.Count -eq 0 -and $r.Text -match 'not configured') "not configured: $($r.Text)"

    # Invalid date.
    $r = Invoke-WW (New-Brief) "2026/11/19" $cfg (New-Seam)
    Assert-True ($r.Code -eq 2) "invalid -Date exits 2"
}
finally {
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) { Write-Output "$($failures.Count) weekend-weather assertion(s) failed."; Write-Output "FAIL"; exit 1 }
Write-Output "All weekend-weather tests PASS."
Write-Output "PASS"

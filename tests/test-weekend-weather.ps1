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
2. **箕面の滝 ライトアップ**（箕面瀑布点灯）— 11/22（日）–11/24（二）17:00–21:00 · 箕面市 · 箕面公园。红叶点灯。需预约：网上预约。[活动页](https://www.walkerplus.com/event/b/)
3. **東福寺 特別公開**（东福寺特别公开）— 11/14（六）–12/6（日）· 京都市东山区 · 东福寺。方丈庭园。[活动页](https://www.walkerplus.com/event/c/)
4. **どこかの祭**（某处祭典）— 11/22（日）10:00 · 大阪・京都の各所 · 多处。说明。[活动页](https://www.walkerplus.com/event/d/)
5. **金曜の夜市**（周五夜市）— 11/20（五）18:00 · 吹田市 · 某公园。说明。[活动页](https://www.walkerplus.com/event/e/)
6. **太子の秋**（太子町秋祭）— 11/22（日）10:00 · 兵库县太子町 · 斑鸠寺。说明。[活动页](https://www.walkerplus.com/event/f/)
7. **もう一つの太子**（另一个太子町）— 11/22（日）10:00 · 太子町 · 某处。说明。[活动页](https://www.walkerplus.com/event/g/)
8. **まちかどミュージアム**（街区博物馆）— ～11/23（周一・祝，各设施时间不同）· 京都市上京区 · 京都府庁旧本館ほか約40施設。说明。[活动页](https://www.walkerplus.com/event/h/)
9. **スワップミート**（跳蚤市场）— 11/23（周一・祝）10:00–15:00 · 大阪市鶴見区 · 花博記念公園。说明。[活动页](https://www.walkerplus.com/event/i/)
10. **万灯祭**（万灯祭）— 11/21（六）・22（日）17:00–20:00 · 高砂市 · 高砂駅南側一帯。说明。[活动页](https://www.walkerplus.com/event/j/)
11. **秋のマルシェ**（秋季市集）— 11/22（日）～ · 吹田市 · 万博公园。说明。[活动页](https://www.walkerplus.com/event/k/)
12. **二日間の市**（隔天市集）— 11/21（六）・11/23（周一・祝）· 豊中市 · 某处。说明。[活动页](https://www.walkerplus.com/event/l/)
13. **最終日**（最后一天）— ～11/21（六）· 京都市 · 某馆。说明。[活动页](https://www.walkerplus.com/event/m/)
14. **朝市**（早市）— 11/21（六）11:00–16:00、11/23（周一・祝）10:00–15:00 · 高槻市 · 某处。说明。[活动页](https://www.walkerplus.com/event/n/)
15. **朝の部**（上午场）— 11/22（日）～午前11時 · 枚方市 · 某处。说明。[活动页](https://www.walkerplus.com/event/o/)

更多：[Walkerplus 大阪府本周末](https://www.walkerplus.com/event_list/weekend/ar0727/)

## 💬 今日寄语

> 早安。
"@
$brief = $brief -replace "`r`n", "`n"   # the same text whatever line endings this file was checked out with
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
    return [pscustomobject]@{ Code = $r.ExitCode; Text = ($r.Lines -join "`n"); Md = [IO.File]::ReadAllText($Brief); Hash = (Get-FileHash -LiteralPath $Brief).Hash; Requests = @(if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log }) }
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
    Assert-True ($md.Contains("- 天气·八尾：11/21（六）🌤️ 晴时有云 4–13℃ 降水 40%｜11/22（日）☀️ 晴 3–14℃ 降水 10%`n")) "city row: two days even in a 连休: $(($md -split "`n") -match '天气·八尾')"
    Assert-True ($md.Contains("- 天气·大阪：")) "second city row"
    Assert-True (-not $md.Contains("天气·无")) "unknown city has no row"
    Assert-True ($r.Text -match 'city 不存在市 not in jp-kansai') "unknown city reported: $($r.Text)"
    Assert-True ($md.Contains("   - 天气：大阪市中央区｜11/22（日）☀️ 晴 3–14℃ 降水 10%｜[tenki.jp 大阪市中央区](https://tenki.jp/forecast/6/30/6200/27128/10days.html)")) "prefecture dropped, ward matched, one day"
    Assert-True ($md -match '   - 天气：箕面市｜11/22（日）🌤️ 晴时有云 1–12℃ 降水 20%｜\[tenki\.jp 箕面市\]') "箕面 page without 11/23: line keeps the day it has: $(($md -split "`n") -match '箕面市｜')"
    Assert-True ($r.Text -match 'item 2: no values for 11/23') "gap reported: $($r.Text)"
    Assert-True ($md -match '   - 天气：京都市东山区｜11/21（六）[^｜]+｜11/22（日）[^｜]+｜\[') "simplified 东 matches 東山区; long event gets its first two days"
    Assert-True ($md -match '   - 天气：京都市上京区｜11/21（六）[^｜]+｜11/22（日）[^｜]+｜\[') "「～11/23（周一・祝…）」: on until the holiday Monday, first two days: $(($md -split "`n") -match '上京区｜')"
    Assert-True ($md.Contains("   - 天气：大阪市鶴見区｜11/23（一）🌧️ 阴短时雨 6–12℃ 降水 50%｜[")) "Monday-holiday-only event gets the Monday: $(($md -split "`n") -match '鶴見区｜')"
    Assert-True ($md -match '   - 天气：高砂市｜11/21（六）[^｜]+｜11/22（日）[^｜]+｜\[') "listed days 「11/21（六）・22（日）」: both days: $(($md -split "`n") -match '高砂市｜')"
    Assert-True ($md -match '   - 天气：吹田市｜11/22（日）[^｜]+｜11/23（一）[^｜]+｜\[') "open end 「11/22（日）～」: from Sunday on: $(($md -split "`n") -match '吹田市｜')"
    Assert-True ($md -match '   - 天气：豊中市｜11/21（六）[^｜]+｜11/23（一）[^｜]+｜\[') "listed 「11/21・11/23」 skips Sunday: $(($md -split "`n") -match '豊中市｜')"
    Assert-True ($md -match '   - 天气：京都市｜11/21（六）[^｜]+｜\[') "「～11/21」 ends on Saturday: $(($md -split "`n") -match '京都市｜')"
    Assert-True ($md -match '   - 天气：高槻市｜11/21（六）[^｜]+｜11/23（一）[^｜]+｜\[') "listed days with hours: $(($md -split "`n") -match '高槻市｜')"
    Assert-True ($md -match '   - 天气：枚方市｜11/22（日）[^｜]+｜\[') "「11/22（日）～午前11時」 is hours, not an open end: $(($md -split "`n") -match '枚方市｜')"
    Assert-True (-not ($md -match '各所[^\n]*\n   - 天气')) "unknown place: no line"
    Assert-True (-not ($md -match '吹田市 · 某公园[^\n]*\n   - 天气')) "Friday-only event: no line"
    Assert-True ($md -match '早点订。\n\n- 连休' -and $md -match '降水 10%\n\n1\. \*\*御堂筋') "blank lines around the head block"
    Assert-True ($md -match '   - 天气：太子町｜11/22（日）[^
]*\[tenki\.jp 太子町\]\(https://tenki\.jp/forecast/6/31/6310/28464/10days\.html\)') "兵库县太子町 is the 兵庫県 one: $(($md -split "`n") -match '太子町｜')"
    Assert-True (-not ($md -match '太子町 · 某处[^
]*
   - 天气')) "太子町 without a prefecture is ambiguous: no line"
    Assert-True ($r.Text -match 'item 7 without weather: ambiguous place \(太子町') "ambiguity reported: $($r.Text)"
    Assert-True ($r.Text -match 'item 4 without weather: place not in the table' -and $r.Text -match 'item 5 without weather: not on 11/21（六）–11/23（一）') "items without a line are reported: $($r.Text)"
    Assert-True ($r.Requests.Count -eq 14) "one request per place (2 cities + 12 events): $($r.Requests.Count)"
    Assert-True (Test-Path -LiteralPath $snap) "snapshot written"

    # Rerun with the snapshot: no request, same bytes; Frozen too.
    $before = $r.Hash
    $r = Invoke-WW $b "2026-11-19" $cfg (New-Seam -Empty) $snap
    Assert-True ($r.Hash -eq $before) "rerun from snapshot writes the same bytes"
    Assert-True ($r.Requests.Count -eq 0) "rerun makes no request"
    $r = Invoke-WW $b "2026-11-19" $cfg (New-Seam) $snap @('-Frozen')
    Assert-True ($r.Hash -eq $before -and $r.Requests.Count -eq 0) "Frozen: same bytes, no request"

    # Frozen with a snapshot that lacks a place an event needs: still no request, that line is left out.
    $part = Join-Path $tempRoot "part/weekend-weather.json"
    New-Item -ItemType Directory -Path (Split-Path -Parent $part) -Force | Out-Null
    $j = Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json -AsHashtable
    $j.points.Remove('/forecast/6/31/6310/28216/')   # 高砂市
    [IO.File]::WriteAllText($part, ($j | ConvertTo-Json -Depth 6), $utf8NoBom)
    $r = Invoke-WW (New-Brief) "2026-11-19" $cfg (New-Seam) $part @('-Frozen')
    Assert-True ($r.Requests.Count -eq 0 -and -not $r.Md.Contains("天气：高砂市") -and $r.Md.Contains("天气：豊中市")) "Frozen never fetches a missing place: $($r.Text)"

    # Frozen with a snapshot of the older format (@1, written by the script before this rule):
    # the reviewed lines stay as they are.
    $old = Join-Path $tempRoot "old/weekend-weather.json"
    New-Item -ItemType Directory -Path (Split-Path -Parent $old) -Force | Out-Null
    $j = Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json -AsHashtable
    $j.schema = 'daily-brief/weekend-weather@1'
    [IO.File]::WriteAllText($old, ($j | ConvertTo-Json -Depth 6), $utf8NoBom)
    $r = Invoke-WW (New-Brief) "2026-11-19" $cfg (New-Seam) $old @('-Frozen')
    Assert-True ($r.Md -eq $brief -and $r.Requests.Count -eq 0 -and $r.Text -match 'left as reviewed') "Frozen with an @1 snapshot keeps the reviewed text: $($r.Text)"

    # A city whose page lacks one of the two days gets no row (the grid keeps equal columns).
    $gap = New-Seam
    $body = (Get-Content -LiteralPath (Join-Path $fixtures 'tenki_forecast@forecast_6_30_6200_27220_10days_html.body') -Raw) -replace '11月22日', '11月25日'
    [IO.File]::WriteAllText((Join-Path $gap 'tenki_forecast@forecast_6_30_6200_27100_10days_html.body'), $body, $utf8NoBom)   # 大阪市
    $r = Invoke-WW (New-Brief) "2026-11-19" $cfg $gap
    Assert-True ($r.Md.Contains("- 天气·八尾：") -and -not $r.Md.Contains("- 天气·大阪：") -and $r.Text -match 'city 大阪 without a row') "city with a missing day: no row: $($r.Text)"

    # Frozen without today's snapshot leaves the reviewed lines as they are.
    $r = Invoke-WW $b "2026-11-19" $cfg (New-Seam) $snap @('-Frozen')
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

    # Golden Week 2026: 5/2（六）–5/6（三）, five days; the city table and an event on all of
    # them show the first two, an event only on 5/5 gets 5/5. Fixture page with its days moved to May.
    $gw = New-Seam -Empty
    $body = Get-Content -LiteralPath (Join-Path $fixtures 'tenki_forecast.body') -Raw
    $body = $body -replace '11月20日', '5月2日' -replace '11月21日', '5月3日' -replace '11月22日', '5月4日' -replace '11月23日', '5月5日'
    $last = [regex]::Matches($body, '(?s)    <dd class="forecast10days-actab">.*?</dd>\r?\n') | Select-Object -Last 1
    $body = $body.Insert($last.Index + $last.Length, ($last.Value -replace '5月5日', '5月6日'))
    [IO.File]::WriteAllText((Join-Path $gw 'tenki_forecast.body'), $body, $utf8NoBom)
    $b6 = Join-Path $tempRoot "brief-gw.md"
    [IO.File]::WriteAllText($b6, ($brief -replace '(?s)\n1\. .*?(?=\n\n更多)', "`n1. **春祭**（春祭）— 5/2（六）–5/6（周三・休）· 八尾市 · 某处。说明。[活动页](https://www.walkerplus.com/event/x/)`n2. **子どもの日**（儿童节活动）— 5/5（周二・祝）10:00 · 吹田市 · 某处。说明。[活动页](https://www.walkerplus.com/event/y/)"), $utf8NoBom)
    $r = Invoke-WW $b6 "2026-04-30" $cfg $gw
    Assert-True ($r.Md.Contains("- 连休：5/2（六）–5/6（三）共 5 天")) "Golden Week 连休 line: $($r.Text)"
    $row = (($r.Md -split "`n") -match '^- 天气·八尾：') -join ''
    Assert-True ($row -match '^- 天气·八尾：5/2（六）[^｜]+｜5/3（日）[^｜]+$') "city table: first two days: $row"
    Assert-True ($r.Md -match '   - 天气：八尾市｜5/2（六）[^｜]+｜5/3（日）[^｜]+｜\[') "event on all five days: first two: $(($r.Md -split "`n") -match '八尾市｜')"
    Assert-True ($r.Md -match '   - 天气：吹田市｜5/5（二）[^｜]+｜\[') "event only on 5/5 gets 5/5: $(($r.Md -split "`n") -match '吹田市｜')"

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

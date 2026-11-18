param([switch]$KeepTemp)

# scripts/add-seasonal-line.ps1: the Monday 时令 line from config/seasonal,
# per weather region with seasonal_region; idempotent; other weekdays remove
# it; validator still passes; never fails the run.
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$script = Join-Path $repoRoot "scripts/add-seasonal-line.ps1"
$validator = Join-Path $repoRoot "scripts/validate-daily-brief.ps1"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$failures = New-Object System.Collections.Generic.List[string]
. (Join-Path $PSScriptRoot "lib/invoke-inproc.ps1")
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { $failures.Add($Message); Write-Output "  FAIL: $Message" } }

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) "daily-brief-seasonal-$PID"
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

function New-Config([object[]]$Locations) {
    $p = Join-Path $tempRoot ("config-" + [guid]::NewGuid().ToString("N") + ".json")
    [IO.File]::WriteAllText($p, ([ordered]@{ timezone = "Asia/Tokyo"; weather = [ordered]@{ locations = $Locations } } | ConvertTo-Json -Depth 8), $utf8NoBom)
    return $p
}
function New-Brief([string]$Date, [string[]]$Areas) {
    $d = [datetime]::ParseExact($Date, 'yyyy-MM-dd', $null)
    $wd = '日一二三四五六'[[int]$d.DayOfWeek]
    $blocks = foreach ($a in $Areas) {
        "### $a`n`n- 天气：晴`n- 气温：最高 18℃ / 最低 8℃`n- 降水概率：上午 0%／午后 10%／夜间 0%`n- 带伞建议：不用带伞。`n- 预警/注意报：无。`n- 来源：[tenki.jp](https://tenki.jp/forecast/6/30/6200/27212/)`n- 日出日落：06:30 / 16:50`n"
    }
    $md = "# $($d.ToString('yyyy年MM月dd日'))（星期$wd）早间简报`n`n## 🍁 今日户外环境`n`n$($blocks -join "`n")`n## 📰 今日要闻`n`n1. **大阪府发布冬季防灾提醒** — 府政府提醒居民检查暖气设备。[来源](https://example.com/a)`n`n## 📖 今日值得读`n`n今日暂无合适的深度阅读推荐。`n`n## 💬 今日寄语`n`n今天也要好好吃饭。`n"
    $dir = Join-Path $tempRoot $d.ToString('yyyy-MM')
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $p = Join-Path $dir "$Date-早间简报.md"
    [IO.File]::WriteAllText($p, $md, $utf8NoBom)
    return $p
}
function Invoke-Seasonal([string]$Brief, [string]$Date, [string]$Config) {
    $r = Invoke-ScriptInProcess -Path $script -Arguments @('-BriefPath', $Brief, '-Date', $Date, '-ConfigPath', $Config)
    return [pscustomobject]@{ Code = $r.ExitCode; Text = ($r.Lines -join "`n") }
}
function Get-Seasonal([string]$Brief) { @([IO.File]::ReadAllLines($Brief) | Where-Object { $_ -match '^- 时令：' }) }

try {
    $osaka = New-Config @([ordered]@{ id = "yao"; role = "self"; display_area = "大阪·八尾"; seasonal_region = "jp-kansai" },
                          [ordered]@{ id = "hangzhou"; role = "other"; display_area = "杭州·西兴" })

    # Monday: one line in the region with seasonal_region, after the other list lines
    $b = New-Brief "2026-11-16" @("大阪·八尾", "杭州·西兴")
    $r = Invoke-Seasonal $b "2026-11-16" $osaka
    Assert-True ($r.Code -eq 0) "exit 0: $($r.Text)"
    $l = @(Get-Seasonal $b)
    Assert-True ($l.Count -eq 1) "one 时令 line: $($l.Count)"
    Assert-True ($l[0] -match '^- 时令：立冬 → 小雪 11/22 · 11/16–11/22｜蔬菜：[^｜]+｜水果：[^｜]+｜海鲜：[^｜]+｜观赏：[^｜]+｜风物：薄酒莱新酒解禁、[^｜]+$') "line shape (风物 since 薄酒莱 and the winter dishes were added): $($l[0])"
    Assert-True ($l[0] -match '红叶') "红叶 in season in mid November: $($l[0])"
    Assert-True ($l[0] -notmatch '（[ぁ-んァ-ヶ]') "no Japanese parentheses in names: $($l[0])"
    $text = [IO.File]::ReadAllText($b)
    Assert-True ($text -match "(?m)^- 日出日落：06:30 / 16:50\r?\n- 时令：") "after the last list line of the block"
    Assert-True ($text.IndexOf('- 时令：') -lt $text.IndexOf('### 杭州·西兴')) "in the Osaka block, not the other one"
    Assert-True ($r.Text -match 'SEASONAL: 杭州·西兴 skipped \(no seasonal_region\)') "other region reported skipped: $($r.Text)"
    $items = ($l[0] -split '｜' | Select-Object -Skip 1 | ForEach-Object { ($_ -split '：', 2)[1] -split '、' }).Count
    Assert-True ($items -le 10) "at most 10 items: $items"

    # rerun: same bytes
    $before = [IO.File]::ReadAllText($b)
    $null = Invoke-Seasonal $b "2026-11-16" $osaka
    Assert-True ([IO.File]::ReadAllText($b) -eq $before) "rerun writes the same bytes"

    # validator still passes with the line
    $v = Invoke-ScriptInProcess -Path $validator -Arguments @('-FilePath', $b, '-ExpectedDate', '2026-11-16', '-TimeZone', 'Tokyo Standard Time')
    Assert-True ($v.ExitCode -eq 0) "validator passes with the 时令 line: $($v.Lines -join ' | ')"

    # another weekday removes it
    $r = Invoke-Seasonal $b "2026-11-17" $osaka
    Assert-True ((Get-Seasonal $b).Count -eq 0) "Tuesday: no 时令 line"
    Assert-True ($r.Text -match 'not Monday') "reported: $($r.Text)"

    # anchors on computed terms: 冬至 2026-12-22 → 柚子汤 in that week; 2028 has terms too
    $b = New-Brief "2026-12-21" @("大阪·八尾")
    $null = Invoke-Seasonal $b "2026-12-21" $osaka
    $l = @(Get-Seasonal $b)
    Assert-True ($l[0] -match '^- 时令：大雪 → 冬至 12/22 · 12/21–12/27｜' -and $l[0] -match '冬至柚子汤') "冬至 anchor: $($l[0])"
    $b = New-Brief "2028-01-03" @("大阪·八尾")
    $null = Invoke-Seasonal $b "2028-01-03" $osaka
    $l = @(Get-Seasonal $b)
    Assert-True ($l[0] -match '^- 时令：冬至 → 小寒 1/6 · 1/3–1/9｜') "2028 is computed (小寒 2028-01-06): $($l[0])"
    # cross-year window: 草莓 (12-01..05-31) in early January; merged 蜜柑 window reaches January
    Assert-True ($l[0] -match '草莓' -and $l[0] -match '蜜柑' -and $l[0] -notmatch '大阪蜜柑') "cross-year windows and the merged 蜜柑 (Kansai window 10/1–12/15 + national 11/1–1/31): $($l[0])"

    # never fails: unknown region file is reported, brief untouched
    $bad = New-Config @([ordered]@{ id = "x"; role = "self"; display_area = "大阪·八尾"; seasonal_region = "jp-nowhere" })
    $b = New-Brief "2026-11-16" @("大阪·八尾")
    $before = [IO.File]::ReadAllText($b)
    $r = Invoke-Seasonal $b "2026-11-16" $bad
    Assert-True ($r.Code -eq 0 -and $r.Text -match 'skipped \(seasonal data not found: jp-nowhere\.json\)') "missing data reported: $($r.Text)"
    Assert-True ([IO.File]::ReadAllText($b) -eq $before) "brief untouched on missing data"

    # nth-weekday window: 薄酒莱新酒 on the third Thursday of November (2026-11-19,
    # 2027-11-18), shown that week only and ahead of the long winter customs
    foreach ($case in @(@('2026-11-16', $true), @('2026-11-23', $false), @('2027-11-15', $true), @('2027-11-22', $false))) {
        $b = New-Brief $case[0] @("大阪·八尾")
        $null = Invoke-Seasonal $b $case[0] $osaka
        $l = @(Get-Seasonal $b)
        Assert-True (($l[0] -match '风物：薄酒莱新酒解禁') -eq $case[1]) "薄酒莱 in the week of $($case[0]): $($l[0])"
    }
    $b = New-Brief "2027-01-11" @("大阪·八尾")
    $null = Invoke-Seasonal $b "2027-01-11" $osaka
    $l = @(Get-Seasonal $b)
    Assert-True ($l[0] -match '丹波篠山牡丹锅|鸭锅') "winter game dishes: $($l[0])"

    # computed terms = the 国立天文台 暦要項 days (2026, 2027), and instants
    # within minutes of midnight JST still land on the published day.
    . (Join-Path $repoRoot "scripts/lib/solar-terms.ps1")
    $naoj = @{
        2026 = '01-05 01-20 02-04 02-19 03-05 03-20 04-05 04-20 05-05 05-21 06-06 06-21 07-07 07-23 08-07 08-23 09-07 09-23 10-08 10-23 11-07 11-22 12-07 12-22'
        2027 = '01-05 01-20 02-04 02-19 03-06 03-21 04-05 04-20 05-06 05-21 06-06 06-21 07-07 07-23 08-08 08-23 09-08 09-23 10-08 10-24 11-08 11-22 12-07 12-22'
    }
    foreach ($y in $naoj.Keys) {
        $got = (@(Get-SolarTermDays $y) | ForEach-Object { $_.Day.ToString('MM-dd') }) -join ' '
        Assert-True ($got -eq $naoj[$y]) "$y terms: $got"
    }
    $term = { param($y, $n) (@(Get-SolarTermDays $y) | Where-Object { $_.Name -eq $n }).Day.ToString('yyyy-MM-dd') }
    Assert-True ((& $term 2025 '冬至') -eq '2025-12-22') "2025 冬至 at 00:03 JST is 12/22"
    Assert-True ((& $term 2021 '立春') -eq '2021-02-03') "2021 立春 at 23:59 JST is 2/3"
    Assert-True ((& $term 2025 '立春') -eq '2025-02-03') "2025 立春 is 2/3"
    # the equinox days agree with the 祝日 rules (春分の日 / 秋分の日) 2022-2050
    . (Join-Path $repoRoot "scripts/lib/jp-holidays.ps1")
    $off = @()
    foreach ($y in 2022..2050) {
        $h = Get-JpHolidays $y
        foreach ($n in '春分', '秋分') { $d = & $term $y $n; if (-not $h.Contains($d)) { $off += "$y $n $d" } }
    }
    Assert-True ($off.Count -eq 0) "equinoxes vs holiday rules: $($off -join ', ')"

    # every Monday of 2026 and 2027 gets a line with the three food categories
    $mon = [datetime]'2026-01-05'; $missing = @()
    $b = New-Brief "2026-01-05" @("大阪·八尾")
    while ($mon.Year -lt 2028) {
        $null = Invoke-Seasonal $b $mon.ToString('yyyy-MM-dd') $osaka
        $l = @(Get-Seasonal $b)
        if ($l.Count -ne 1 -or $l[0] -notmatch '蔬菜：' -or $l[0] -notmatch '水果：' -or $l[0] -notmatch '海鲜：') { $missing += $mon.ToString('MM-dd') }
        $mon = $mon.AddDays(7)
    }
    Assert-True ($missing.Count -eq 0) "Mondays without the three food categories: $($missing -join ', ')"
}
finally {
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) { Write-Output "$($failures.Count) seasonal-line assertion(s) failed."; Write-Output "FAIL"; exit 1 }
Write-Output "All seasonal-line tests PASS."
Write-Output "PASS"

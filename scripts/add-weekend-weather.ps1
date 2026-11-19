#Requires -Version 7.0
<#
.SYNOPSIS
  Writes the Thursday weekend weather into the brief's 本周末活动 section:
  a 连休 line, a small table of cities for the days off, and under each
  event the weather of its city on the days off it is on.

.DESCRIPTION
  Only on Thursdays (the -Date weekday); Saturday and Sunday are -Date + 2 and
  + 3 days. The days covered are Saturday and Sunday, or, when the days off
  around the weekend are more than two (连休), every day of the 连休 after
  -Date. Each line shows at most two days: the city table its first two
  covered days, an event the first two covered days it is on (an event only
  on the holiday Monday gets the Monday). Other weekdays,
  and a brief without a 本周末活动 section, only remove lines an earlier run
  wrote. The writing agent never writes these lines.

  Configuration: the first weather.locations[] entry with
  local_columns.weekend_weather:
    { "places": "jp-kansai",                       config/places/<places>.json
      "overview": { "name": "tenki.jp 近畿 2周天气", "url": "https://tenki.jp/week/6/" },
      "cities": [ { "place": "八尾市", "label": "八尾" }, … ] }

  Lines (after the section's intro, before the first item):
    - 连休：11/21（六）–11/23（一）共 3 天 · 11/23 勤劳感谢日     only when the days off around the weekend are more than two
    - 周末天气：tenki.jp 预报｜[tenki.jp 近畿 2周天气](https://tenki.jp/week/6/)
    - 天气·八尾：11/21（六）🌤️ 晴时有云 3–13℃ 降水 40%｜11/22（日）…
  and indented under an event item:
       - 天气：箕面市｜11/21（六）…｜11/22（日）…｜[tenki.jp 箕面市](https://tenki.jp/forecast/…/10days.html)

  连休: lib/jp-holidays.ps1 computes Japanese holidays from the rules of the
  law (no yearly data); 年末年始 12/29–1/3 counts as days off.

  An event's days are its dates (from 「— <时间> · <地点>」 of the item) that
  are among the days covered: one day, a range 「11/21（六）–11/23（一）」,
  listed days 「11/21（六）・11/22（日）」, 「～11/23（一）」 (on until) or
  「11/21（六）～」 (on from); the weekday part may be longer, 「（周一・祝）」.
  Its city is the longest place name of the
  places file that the 地点 starts with (prefecture names dropped, simplified
  characters such as 东/户/丰 read as 東/戸/豊). No date, no covered day or no
  known place: no weather line for that event. A day without a value is left
  out of the event line (and reported); a city row needs all its days.

  Weather: tenki.jp's 10-day forecast page of each place (the page the email
  links to, so the numbers match): weather, highest and lowest temperature and
  rain probability of the day; the Japanese weather text is put in Chinese
  (晴時々曇 -> 晴时有云) and given an icon. One request per place, one after
  another. Snapshot (-SnapshotPath, finalize passes
  <evidence>/<date>/weekend-weather.json): the first run records the values;
  later runs reuse them, so Check and Approve write the
  same bytes. Points not in the snapshot are fetched (not with -Frozen or
  -Offline: those get no line). A failed request gives no weather lines, never
  a failed run: always exits 0 and reports WEEKEND_WEATHER lines, except for
  invalid arguments (exit 2).

.PARAMETER BriefPath
  The formal brief Markdown file.
.PARAMETER Date
  yyyy-MM-dd, the brief date.
.PARAMETER ConfigPath
  The brief config.
.PARAMETER SnapshotPath
  Optional. Where the fetched values are kept for the day.
.PARAMETER Offline
  No request (tests, or no network).
.PARAMETER Frozen
  No request (finalize Approve): only snapshot values are used.
.PARAMETER PlacesDir
  Optional. Default: the skill's config/places.
.PARAMETER BudgetSec
  Time for all tenki.jp requests together (default 60 s, each at most 20 s);
  places not reached in time get no line, so finalize is never held up long.
#>

param(
    [Parameter(Mandatory = $true)][string]$BriefPath,
    [Parameter(Mandatory = $true)][string]$Date,
    [Parameter(Mandatory = $true)][string]$ConfigPath,
    [string]$SnapshotPath,
    [switch]$Offline,
    [switch]$Frozen,
    [string]$PlacesDir,
    [int]$BudgetSec = 60
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
. (Join-Path $PSScriptRoot 'lib/weather-sources.ps1')   # Invoke-WsFetch (fixed host tenki.jp)
. (Join-Path $PSScriptRoot 'lib/jp-holidays.ps1')

# @2: 连休 days and the two-day rule. A Frozen run that finds an @1 snapshot (Check by
# the older script) leaves the reviewed lines as they are instead of redoing them by new rules.
$SnapshotSchema = 'daily-brief/weekend-weather@2'
$SectionPattern = '^##\s.*本周末活动'
$OwnLinePattern = '^([-*]\s+(周末天气|连休|天气·[^：:]+)[：:]|\s+[-*]\s+天气[：:])'
$ItemPattern = '^\s*\d+[.、]\s+'
$WeekdayZh = @('日', '一', '二', '三', '四', '五', '六')
# Simplified characters a writer may use -> the forms in Japanese place names.
$KanjiMap = @{ '东' = '東'; '户' = '戸'; '丰' = '豊'; '宫' = '宮'; '姬' = '姫'; '长' = '長'; '冈' = '岡'; '龟' = '亀'; '泽' = '沢'; '滨' = '浜'
    '广' = '広'; '岛' = '島'; '阳' = '陽'; '关' = '関'; '边' = '辺'; '叶' = '葉'; '乡' = '郷'; '县' = '県'; '门' = '門'; '桥' = '橋'
    '泷' = '滝'; '驿' = '駅'; '荣' = '栄'; '贺' = '賀'; '纪' = '紀'; '轮' = '輪'; '鸟' = '鳥'; '马' = '馬'; '筱' = '篠'; '园' = '園'
    '盐' = '塩'; '摄' = '摂'; '库' = '庫'; '乐' = '楽'; '凉' = '涼'; '织' = '織'; '绫' = '綾'; '丹' = '丹'; '宝' = '宝'; '芦' = '芦'; '尼' = '尼' }
$MaxDays = 2   # days shown per line (city row or event): a 连休 adds days an event can be on, not columns
$PrefPrefix = '^(大阪府|京都府|兵庫県|兵库县|滋賀県|滋贺县|奈良県|奈良县|和歌山県|和歌山县)\s*'

function Get-WxIcon([string]$Telop) {
    # tenki.jp weather text (晴時々曇, 曇一時雨, 雨のち晴 …) -> one icon.
    if ($Telop -match '雷') { return '⛈️' }
    if ($Telop -match '雪') { return '🌨️' }
    if ($Telop -match '雨') { if ($Telop -match '^晴') { return '🌦️' } return '🌧️' }
    if ($Telop -match '^晴') { if ($Telop -match '曇') { return '🌤️' } return '☀️' }
    if ($Telop -match '^曇') { if ($Telop -match '晴') { return '⛅' } return '☁️' }
    return '🌡️'
}

function ConvertTo-ZhTelop([string]$Telop) {
    # 晴時々曇 -> 晴时有云, 曇一時雨 -> 阴短时雨, 曇のち晴 -> 阴转晴; 曇 alone or first -> 阴.
    $t = $Telop -replace '時々曇', '时有云' -replace '一時曇', '短时云' -replace 'のち曇', '转阴'
    $t = $t -replace '時々', '时有' -replace '一時', '短时' -replace 'のち', '转' -replace '曇', '阴'
    return ($t -replace '\s+', '')
}

function ConvertTo-JpChars([string]$Text) {
    return -join ($Text.ToCharArray() | ForEach-Object { $c = [string]$_; if ($KanjiMap.ContainsKey($c)) { $KanjiMap[$c] } else { $c } })
}
function ConvertTo-PlaceKey([string]$Text) { return ConvertTo-JpChars (($Text -replace '\s+', '') -replace $PrefPrefix, '') }

function Format-Md([datetime]$D) { return "$($D.Month)/$($D.Day)" }
function Format-Day([datetime]$D) { return "$(Format-Md $D)（$($WeekdayZh[[int]$D.DayOfWeek])）" }
function Get-PointKey($P) { return [string]$P.tenki }

function Find-Place([string]$Text, $Places) {
    # Longest place name the text starts with. Same-named towns (太子町 in 大阪府
    # and 兵庫県) are told apart by a prefecture written in front; without one
    # the place is ambiguous and not used. Returns @{ Place; Shown } or @{ Reason }.
    $flat = $Text -replace '\s+', ''
    $pref = if ($flat -match $PrefPrefix) { ConvertTo-JpChars ($Matches[1] -replace '县$', '県') } else { '' }
    $raw = $flat -replace $PrefPrefix, ''
    $key = ConvertTo-PlaceKey $raw
    $len = 0
    foreach ($p in $Places) { if ($key.StartsWith([string]$p.name) -and ([string]$p.name).Length -gt $len) { $len = ([string]$p.name).Length } }
    if (-not $len) { return @{ Reason = "place not in the table ($raw)" } }
    $hits = @($Places | Where-Object { ([string]$_.name).Length -eq $len -and $key.StartsWith([string]$_.name) })
    if ($hits.Count -gt 1) {
        $hits = @($hits | Where-Object { $pref -and $_.pref -eq $pref })
        if ($hits.Count -ne 1) { return @{ Reason = "ambiguous place ($($raw.Substring(0, $len)) in more than one prefecture)" } }
    }
    return @{ Place = $hits[0]; Shown = $raw.Substring(0, $len) }
}

function Resolve-EventDays([string]$When, [datetime[]]$Span) {
    # The days of $Span (the weekend, or the whole 连休) on which an event is on.
    # The weekday part may be one character 「（一）」 or longer 「（周一・祝）」.
    #   11/22（日）                    one day
    #   11/21（六）–11/23（一）         a range (– ~ ～ -; the end month may be left out)
    #   11/21（六）・11/22（日）         listed days (・ 、 , ，), each may carry hours:
    #   11/21（六）11:00–16:00、11/23（一）10:00
    #   ～11/23（一）                   open start: on until 11/23
    #   11/21（六）～                   open end: on from 11/21 (only when nothing follows the ～)
    $md = '(\d{1,2})/(\d{1,2})（[^）]*）'
    $hours = '(?:\s*\d{1,2}:\d{2}(?:\s*[–~～\-]\s*\d{1,2}:\d{2})?)?'
    $toDate = {
        param([int]$m, [int]$d)
        try { $x = [datetime]::new($Span[0].Year, $m, $d) } catch { return $null }
        if (($x - $Span[0]).TotalDays -gt 180) { $x = $x.AddYears(-1) } elseif (($Span[0] - $x).TotalDays -gt 180) { $x = $x.AddYears(1) }
        return $x
    }
    $w = $When.Trim()
    $start = $null; $end = $null
    if ($w -match "^[～~]\s*$md") {
        $start = [datetime]::MinValue; $end = & $toDate ([int]$Matches[1]) ([int]$Matches[2])
    }
    elseif ($w -match "^$md\s*[–~～\-]\s*(?:(\d{1,2})/)?(\d{1,2})（[^）]*）") {
        $start = & $toDate ([int]$Matches[1]) ([int]$Matches[2])
        $end = & $toDate ([int]$(if ($Matches[3]) { $Matches[3] } else { $Matches[1] })) ([int]$Matches[4])
    }
    elseif ($w -match "^$md\s*[～~]\s*$") {
        $start = & $toDate ([int]$Matches[1]) ([int]$Matches[2]); $end = [datetime]::MaxValue
    }
    elseif ($w -match "^$md$hours(?:\s*[・、,，]\s*(?:\d{1,2}/)?\d{1,2}（[^）]*）$hours)*") {
        # One day or listed days; a day without a month is in the month written before it.
        $dates = @(); $month = 0
        foreach ($x in [regex]::Matches($Matches[0], '(?:(\d{1,2})/)?(\d{1,2})（[^）]*）')) {
            if ($x.Groups[1].Success) { $month = [int]$x.Groups[1].Value }
            $dt = & $toDate $month ([int]$x.Groups[2].Value)
            if ($null -ne $dt) { $dates += $dt }
        }
        return @($Span | Where-Object { $dates -contains $_ })
    }
    else { return @() }
    if ($null -eq $start -or $null -eq $end) { return @() }
    return @($Span | Where-Object { $_ -ge $start -and $_ -le $end })
}

function Read-Tenki10Days([string]$Html) {
    # 'M/D' -> @{ telop; hi; lo; pop } for every day of a tenki.jp 10days page with all four values.
    $out = [ordered]@{}
    $blocks = [regex]::Matches($Html, '(?s)<dd class="forecast10days-actab">(.*?)(?=<dd class="forecast10days-actab">|</dl>\s*</div>\s*</section>|$)')
    foreach ($b in $blocks) {
        $x = $b.Groups[1].Value
        $d = [regex]::Match($x, '<div class="days">\s*(\d{1,2})月(\d{1,2})日')
        $w = [regex]::Match($x, '<span class="forecast-telop">\s*([^<]+?)\s*</span>')
        $hi = [regex]::Match($x, '<span class="high-temp">\s*(-?\d+)')
        $lo = [regex]::Match($x, '<span class="low-temp">\s*(-?\d+)')
        $pop = [regex]::Match($x, '<div class="prob-precip">\s*(\d{1,3})%')
        if (-not ($d.Success -and $w.Success -and $hi.Success -and $lo.Success -and $pop.Success)) { continue }
        $key = "$([int]$d.Groups[1].Value)/$([int]$d.Groups[2].Value)"
        if (-not $out.Contains($key)) { $out[$key] = [ordered]@{ telop = $w.Groups[1].Value; hi = [int]$hi.Groups[1].Value; lo = [int]$lo.Groups[1].Value; pop = [int]$pop.Groups[1].Value } }
    }
    return $out
}

function Format-WxDay([datetime]$D, $V) {
    return "$(Format-Day $D)$(Get-WxIcon $V.telop) $(ConvertTo-ZhTelop $V.telop) $($V.lo)–$($V.hi)℃ 降水 $($V.pop)%"
}

function Format-HolidayLine($Run) {
    $parts = @()
    $yearEnd = @($Run.Holidays | Where-Object { $_.Name -eq '年末年始' })
    foreach ($h in @($Run.Holidays | Where-Object { $_.Name -ne '年末年始' })) { $parts += "$(Format-Md $h.Date) $($h.Name)" }
    if ($yearEnd.Count) { $parts += '年末年始' }
    $tail = if ($parts.Count) { " · $($parts -join '、')" } else { '' }
    return "- 连休：$(Format-Day $Run.Start)–$(Format-Day $Run.End)共 $($Run.Days) 天$tail"
}

function Write-FileAtomic([string]$Path, [string]$Content) {
    $tmp = "$Path.tmp-$PID"
    [IO.File]::WriteAllText($tmp, $Content, $Utf8NoBom)
    [IO.File]::Move($tmp, $Path, $true)
}

if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') { Write-Output "WEEKEND_WEATHER: invalid -Date '$Date'"; exit 2 }
if (-not (Test-Path -LiteralPath $BriefPath -PathType Leaf)) { Write-Output 'WEEKEND_WEATHER: SKIPPED (brief not found)'; exit 0 }
if (-not $PlacesDir) { $PlacesDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'config/places' }

try {
    $day = [datetime]::ParseExact($Date, 'yyyy-MM-dd', $null)
    $text = [IO.File]::ReadAllText($BriefPath)
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [System.Collections.Generic.List[string]]::new([string[]]($text -split "`r?`n"))
    $start = -1; $end = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($start -lt 0 -and $lines[$i] -match $SectionPattern) { $start = $i; continue }
        if ($start -ge 0 -and $lines[$i] -match '^##\s') { $end = $i; break }
    }
    if ($start -lt 0) { Write-Output 'WEEKEND_WEATHER: SKIPPED (no 本周末活动 section)'; exit 0 }
    $snap = $null
    if ($SnapshotPath -and (Test-Path -LiteralPath $SnapshotPath -PathType Leaf)) {
        try { $snap = Get-Content -LiteralPath $SnapshotPath -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable } catch { $snap = $null }
        if ($snap -and ($snap.schema -ne $SnapshotSchema -or $snap.date -ne $Date)) { $snap = $null }
    }
    # Approve never fetches: without today's snapshot it leaves the reviewed lines exactly as they are.
    if ($Frozen -and $day.DayOfWeek -eq [DayOfWeek]::Thursday -and $null -eq $snap) { Write-Output 'WEEKEND_WEATHER: frozen, no snapshot; left as reviewed'; exit 0 }
    for ($i = $end - 1; $i -gt $start; $i--) { if ($lines[$i] -match $OwnLinePattern) { $lines.RemoveAt($i); $end-- } }

    $report = @()
    $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $loc = @($config.weather.locations) | Where-Object { $_.local_columns -and $_.local_columns.weekend_weather } | Select-Object -First 1
    if ($day.DayOfWeek -ne [DayOfWeek]::Thursday) { $report += "WEEKEND_WEATHER: not Thursday ($($day.DayOfWeek)), no lines" }
    elseif ($null -eq $loc) { $report += 'WEEKEND_WEATHER: not configured (local_columns.weekend_weather)' }
    else {
        $ww = $loc.local_columns.weekend_weather
        $sat = $day.AddDays(2)
        $placesFile = Join-Path $PlacesDir "$($ww.places).json"
        $places = @((Get-Content -LiteralPath $placesFile -Raw -Encoding UTF8 | ConvertFrom-Json).places)

        # The days covered: Saturday and Sunday, or every day of a longer 连休 after today.
        $run = $null
        $span = @($sat, $sat.AddDays(1))
        try {
            $run = Get-JpLongWeekend $sat
            if ($run.Days -gt 2) { $span = @(for ($x = $run.Start; $x -le $run.End; $x = $x.AddDays(1)) { if ($x -gt $day) { $x } }) }
        }
        catch { $report += "WEEKEND_WEATHER: 连休 skipped ($($_.Exception.Message))" }
        $tableDays = @($span | Select-Object -First $MaxDays)

        # Items and their days / places.
        $items = @()
        for ($i = $start + 1; $i -lt $end; $i++) {
            if ($lines[$i] -notmatch $ItemPattern) { continue }
            $item = @{ Index = $i; No = $items.Count + 1; Days = @(); Match = $null; Reason = $null }
            if ($lines[$i] -match '—\s*([^·]+?)\s*·\s+([^·。]+)') {   # 「（日）· 地点」 and 「（日） · 地点」 alike
                $item.Days = @(Resolve-EventDays $Matches[1] $span | Select-Object -First $MaxDays)
                $found = Find-Place $Matches[2] $places
                if ($found.Place) { $item.Match = $found } else { $item.Reason = $found.Reason }
                if (-not $item.Days.Count) { $item.Reason = "not on $(Format-Day $span[0])–$(Format-Day $span[-1]) (or no M/D（X） date)" }
            }
            else { $item.Reason = 'no 「— 时间 · 地点」 part' }
            $items += $item
        }
        $cities = @()
        foreach ($c in @($ww.cities)) {
            $p = $places | Where-Object { $_.name -eq [string]$c.place } | Select-Object -First 1
            if ($p) { $cities += @{ Label = [string]$c.label; Place = $p } } else { $report += "WEEKEND_WEATHER: city $($c.place) not in $($ww.places)" }
        }

        # Values: snapshot first, then one request for the missing points.
        $points = @{}
        foreach ($p in @($cities.Place) + @($items | Where-Object { $_.Match -and $_.Days.Count } | ForEach-Object { $_.Match.Place })) { $points[(Get-PointKey $p)] = $p }
        $values = @{}
        if ($snap) { foreach ($k in $snap.points.Keys) { $values[$k] = $snap.points[$k] } }
        $missing = @($points.Keys | Where-Object { -not $values.ContainsKey($_) } | Sort-Object)
        if ($missing.Count -and -not $Frozen -and -not $Offline) {
            $fetched = 0
            $clock = [Diagnostics.Stopwatch]::StartNew()
            foreach ($k in $missing) {
                $left = [int]($BudgetSec - $clock.Elapsed.TotalSeconds)
                if ($left -lt 3) { $report += "WEEKEND_WEATHER: time budget ($BudgetSec s) used up, $($points[$k].name) and later places skipped"; break }
                $resp = Invoke-WsFetch 'tenki_forecast' "https://tenki.jp$($k)10days.html" ([Math]::Min(20, $left))
                if (-not $resp.ok) { $report += "WEEKEND_WEATHER: $($points[$k].name) request failed ($($resp.error))"; continue }
                $days = Read-Tenki10Days $resp.text
                if (-not $days.Count) { $report += "WEEKEND_WEATHER: $($points[$k].name) page unreadable"; continue }
                $values[$k] = $days; $fetched++
            }
            $report += "WEEKEND_WEATHER: fetched $fetched of $($missing.Count) place(s)"
            if ($SnapshotPath -and $fetched) {
                $doc = [ordered]@{ schema = $SnapshotSchema; date = $Date; saturday = $sat.ToString('yyyy-MM-dd'); source = 'tenki.jp 10days'; points = $values }
                $dir = Split-Path -Parent $SnapshotPath
                if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                Write-FileAtomic $SnapshotPath ($doc | ConvertTo-Json -Depth 6)
            }
        }
        elseif ($missing.Count) { $report += "WEEKEND_WEATHER: $($missing.Count) point(s) without values ($(if ($Frozen) { 'frozen' } else { 'offline' }))" }

        $dayValue = { param($p, [datetime]$d) $v = $values[(Get-PointKey $p)]; if ($v) { $v["$($d.Month)/$($d.Day)"] } else { $null } }

        # Under each item (bottom-up so indexes stay valid).
        $wrote = 0
        foreach ($it in @($items | Sort-Object { $_.Index } -Descending)) {
            if (-not $it.Match -or -not $it.Days.Count) { $report += "WEEKEND_WEATHER: item $($it.No) without weather: $($it.Reason)"; continue }
            $segs = @(); $gaps = @()
            foreach ($d in $it.Days) { $v = & $dayValue $it.Match.Place $d; if ($v) { $segs += (Format-WxDay $d $v) } else { $gaps += (Format-Md $d) } }
            if (-not $segs.Count) { $report += "WEEKEND_WEATHER: item $($it.No) without weather: no values for $($it.Match.Place.name)"; continue }
            if ($gaps.Count) { $report += "WEEKEND_WEATHER: item $($it.No): no values for $($gaps -join ', ')" }
            $url = "https://tenki.jp$($it.Match.Place.tenki)10days.html"
            $lines.Insert($it.Index + 1, "   - 天气：$($it.Match.Shown)｜$($segs -join '｜')｜[tenki.jp $($it.Match.Place.name)]($url)")
            $wrote++
        }

        # Head lines before the first item.
        $head = @()
        if ($run -and $run.Days -gt 2) { $head += (Format-HolidayLine $run) }
        $rows = @()
        foreach ($c in $cities) {
            # A city row needs every table day: a gap would leave a hole in the email's grid.
            $segs = @(foreach ($d in $tableDays) { $v = & $dayValue $c.Place $d; if ($v) { Format-WxDay $d $v } })
            if ($segs.Count -eq $tableDays.Count) { $rows += "- 天气·$($c.Label)：$($segs -join '｜')" }
            else { $report += "WEEKEND_WEATHER: city $($c.Label) without a row: no values for some of the days" }
        }
        if ($rows.Count) { $head += "- 周末天气：tenki.jp 预报｜[$($ww.overview.name)]($($ww.overview.url))"; $head += $rows }
        if ($head.Count) {
            $first = if ($items.Count) { ($items | Sort-Object { $_.Index } | Select-Object -First 1).Index } else { $end }
            $at = $first
            # Keep a blank line between the head lines and the first item.
            $block = @($head) + @('')
            if ($at -gt 0 -and $lines[$at - 1].Trim()) { $block = @('') + $block }
            $lines.InsertRange($at, [string[]]$block)
        }
        $report += "WEEKEND_WEATHER: $($rows.Count) city row(s), $wrote event line(s)$(if ($head | Where-Object { $_ -like '- 连休*' }) { ', 连休' })"
    }

    # Inside the section, no two blank lines in a row (a removed block leaves its blank line behind).
    $s0 = -1; $s1 = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($s0 -lt 0 -and $lines[$i] -match $SectionPattern) { $s0 = $i; continue }
        if ($s0 -ge 0 -and $lines[$i] -match '^##\s') { $s1 = $i; break }
    }
    for ($i = $s1 - 1; $i -gt $s0; $i--) { if (-not $lines[$i].Trim() -and -not $lines[$i - 1].Trim()) { $lines.RemoveAt($i) } }
    $newText = $lines -join $nl
    if ($newText -ne $text) { Write-FileAtomic $BriefPath $newText }
    $report | ForEach-Object { Write-Output $_ }
}
catch {
    Write-Output "WEEKEND_WEATHER: SKIPPED ($($_.Exception.Message))"
}
exit 0

#Requires -Version 7.0
<#
.SYNOPSIS
  Writes the Monday "- 时令：" line into each weather region block of the brief.

.DESCRIPTION
  Data: config/seasonal/<region>.json, chosen per location by
  weather.locations[].seasonal_region; a region file may name a base file in
  "extends" (e.g. jp-kansai extends jp-common). Items of the base are read
  first; an item of the region with the same id takes the region's name and
  note, and its date windows are added to the base ones (both seasons count).

  Only on Mondays (the -Date weekday). The week is Monday to Sunday of -Date.
  An item is picked when one of its windows overlaps the week: a window is
  from/to (MM-DD, both included; from later than to crosses the new year) or
  an anchor on a solar term of that year (term day + offset, for days). The
  terms are computed for any year (lib/solar-terms.ps1, the Sun's apparent
  longitude; the local day at the region file's terms.utc_offset_hours); a
  region without "terms" has no anchor dates and no term in the heading. A
  window can also be nth (the n-th weekday of a month, e.g. { "month": 11,
  "weekday": 4, "n": 3, "days": 1 } = third Thursday of November; weekday
  0 = Sunday). Every item is shown whatever its checked/source notes say.

  Per category at most 3 items (vegetable, fruit, seafood) or 2 (view,
  custom), at most 10 in all (the largest category gives way first). Items
  whose window is a week or shorter (节分, 薄酒莱新酒) come first; among the
  rest the starting point rotates with the ISO week number, so long seasons
  do not take the same places every week. A category
  without items is left out; with none at all no line is written.

  Line:
    - 时令：<term>[ → <next term> M/D] · M/D–M/D｜蔬菜：a、b｜水果：…｜海鲜：…｜观赏：…｜风物：…
  The term is the one in force on Monday; a term starting later in the week is
  added after an arrow. Without "terms" the heading is the week only.

  Every run first removes the "- 时令：" lines of the weather section, so
  re-running never duplicates and other weekdays are left without the line.
  The line goes after the last list line of its block (after the weather
  extras). Deterministic from the date, config and data files: Check and
  Approve write the same bytes. Never fails the run: always exits 0 and
  reports SEASONAL lines, except for invalid arguments (exit 2).

.PARAMETER BriefPath
  The formal brief Markdown file.
.PARAMETER Date
  yyyy-MM-dd, the brief date.
.PARAMETER ConfigPath
  The brief config (weather.locations).
.PARAMETER DataDir
  Optional. Default: the skill's config/seasonal.
#>

param(
    [Parameter(Mandatory = $true)][string]$BriefPath,
    [Parameter(Mandatory = $true)][string]$Date,
    [Parameter(Mandatory = $true)][string]$ConfigPath,
    [string]$DataDir
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
. (Join-Path $PSScriptRoot 'lib/solar-terms.ps1')

$Label = '时令'
$SectionPattern = '^##\s.*(今日户外环境|今日天气)'
$LinePattern = '^\s*[-*+]\s+' + $Label + '：'
$Categories = @(
    @{ Key = 'vegetable'; Name = '蔬菜'; Max = 3 },
    @{ Key = 'fruit'; Name = '水果'; Max = 3 },
    @{ Key = 'seafood'; Name = '海鲜'; Max = 3 },
    @{ Key = 'view'; Name = '观赏'; Max = 2 },
    @{ Key = 'custom'; Name = '风物'; Max = 2 }
)
$MaxTotal = 10

function Read-Region([string]$Name, [int]$Depth = 0) {
    # Returns @{ Items = ordered id -> item (with _windows); Terms } merged along "extends".
    if ($Depth -gt 4) { throw "seasonal data: extends chain too deep at $Name" }
    $path = Join-Path $DataDir "$Name.json"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "seasonal data not found: $Name.json" }
    $doc = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $base = if ($doc.extends) { Read-Region ([string]$doc.extends) ($Depth + 1) } else { @{ Items = [ordered]@{}; Terms = $null } }
    $items = $base.Items
    foreach ($i in @($doc.items)) {
        $win = [pscustomobject]@{ from = $i.from; to = $i.to; anchor = $i.anchor; nth = $i.nth }
        if ($items.Contains([string]$i.id)) {
            $old = $items[[string]$i.id]
            $items[[string]$i.id] = [pscustomobject]@{ id = $i.id; category = $old.category; name = $i.name; _windows = @($old._windows) + $win }
        }
        else {
            $items[[string]$i.id] = [pscustomobject]@{ id = $i.id; category = $i.category; name = $i.name; _windows = @($win) }
        }
    }
    $terms = if ($doc.terms) { $doc.terms } else { $base.Terms }
    return @{ Items = $items; Terms = $terms }
}

$script:TermCache = @{}
function Get-TermDays($Terms, [int]$Year) {
    # Sorted list of @{ Day; Name } for the year, computed (cached per year and offset); empty without "terms".
    if (-not $Terms) { return @() }
    $offset = if ($null -ne $Terms.utc_offset_hours) { [double]$Terms.utc_offset_hours } else { 9 }
    $key = "$Year/$offset"
    if (-not $script:TermCache.ContainsKey($key)) {
        $script:TermCache[$key] = @(Get-SolarTermDays $Year $offset | ForEach-Object { [pscustomobject]@{ Day = $_.Day; Name = $_.Name } } | Sort-Object Day)
    }
    return $script:TermCache[$key]
}

function Get-Spans($Window, [int]$Year, $Terms) {
    if ($Window.nth) {
        # The n-th <weekday> of a month (e.g. 薄酒莱新酒: third Thursday of November), for days.
        $first = [datetime]::new($Year, [int]$Window.nth.month, 1)
        $s = $first.AddDays(((([int]$Window.nth.weekday) - [int]$first.DayOfWeek) + 7) % 7 + 7 * ([int]$Window.nth.n - 1))
        return , @($s, $s.AddDays([math]::Max(1, [int]$Window.nth.days) - 1))
    }
    if ($Window.anchor) {
        $hit = @(Get-TermDays $Terms $Year | Where-Object { $_.Name -eq [string]$Window.anchor.term })
        if (-not $hit.Count) { return @() }
        $s = $hit[0].Day.AddDays([int]$Window.anchor.offset)
        return , @($s, $s.AddDays([math]::Max(1, [int]$Window.anchor.days) - 1))
    }
    if (-not $Window.from -or -not $Window.to) { return @() }
    $f = [datetime]::ParseExact("$Year-$($Window.from)", 'yyyy-MM-dd', $null)
    $toYear = if ([string]$Window.to -lt [string]$Window.from) { $Year + 1 } else { $Year }
    $t = [datetime]::ParseExact("$toYear-$($Window.to)", 'yyyy-MM-dd', $null)
    return , @($f, $t)
}

function Get-WeekHit($Item, [datetime]$Mon, [datetime]$Sun, $Terms) {
    # Length in days of the shortest window overlapping the week, or 0 when none does.
    $best = 0
    foreach ($w in @($Item._windows)) {
        foreach ($y in @(($Mon.Year - 1), $Mon.Year, $Sun.Year) | Select-Object -Unique) {
            $span = Get-Spans $w $y $Terms
            if ($span.Count -eq 2 -and $span[0] -le $Sun -and $span[1] -ge $Mon) {
                $len = [int]($span[1] - $span[0]).TotalDays + 1
                if (-not $best -or $len -lt $best) { $best = $len }
            }
        }
    }
    return $best
}

function Get-TermHeading([datetime]$Mon, [datetime]$Sun, $Terms) {
    $days = @(foreach ($y in @(($Mon.Year - 1), $Mon.Year, $Sun.Year) | Select-Object -Unique) { Get-TermDays $Terms $y }) | Sort-Object Day
    if (-not @(Get-TermDays $Terms $Mon.Year).Count) { return '' }
    $current = @($days | Where-Object { $_.Day -le $Mon }) | Select-Object -Last 1
    $next = @($days | Where-Object { $_.Day -gt $Mon -and $_.Day -le $Sun }) | Select-Object -First 1
    $head = if ($current) { $current.Name } else { '' }
    if ($next) { $head = ($head + " → $($next.Name) $($next.Day.Month)/$($next.Day.Day)").Trim() }
    return $head
}

function Get-SeasonalLine([string]$Region, [datetime]$Day) {
    $data = Read-Region $Region
    $mon = $Day.Date; $sun = $mon.AddDays(6)
    $week = [System.Globalization.ISOWeek]::GetWeekOfYear($mon)
    $picked = [ordered]@{}
    foreach ($c in $Categories) {
        $hits = @($data.Items.Values | Where-Object { [string]$_.category -eq $c.Key } | ForEach-Object { [pscustomobject]@{ Name = [string]$_.name; Len = (Get-WeekHit $_ $mon $sun $data.Terms) } } | Where-Object { $_.Len })
        if (-not $hits.Count) { continue }
        # Items of a week or less (节分, 薄酒莱新酒, 七夕 …) come first: they are only this week.
        $short = @($hits | Where-Object { $_.Len -le 7 } | ForEach-Object { $_.Name })
        $cand = @($hits | Where-Object { $_.Len -gt 7 } | ForEach-Object { $_.Name })
        $rot = @()
        if ($cand.Count) {
            $r = $week % $cand.Count
            $rot = @($cand[$r..($cand.Count - 1)]) + $(if ($r) { @($cand[0..($r - 1)]) } else { @() })
        }
        $rot = @($short) + @($rot)
        $picked[$c.Name] = [System.Collections.Generic.List[string]]::new([string[]]@($rot | Select-Object -First $c.Max))
    }
    if (-not $picked.Count) { return $null }
    while ((@($picked.Values | ForEach-Object { $_.Count }) | Measure-Object -Sum).Sum -gt $MaxTotal) {
        $largest = @($picked.Keys | Sort-Object { - $picked[$_].Count }, { - [array]::IndexOf(@($picked.Keys), $_) })[0]
        $picked[$largest].RemoveAt($picked[$largest].Count - 1)
    }
    $term = Get-TermHeading $mon $sun $data.Terms
    $span = "$($mon.Month)/$($mon.Day)–$($sun.Month)/$($sun.Day)"
    $head = if ($term) { "$term · $span" } else { $span }
    $parts = @($picked.Keys | ForEach-Object { "${_}：$($picked[$_] -join '、')" })
    return "- ${Label}：$head｜$($parts -join '｜')"
}

function Write-FileAtomic([string]$Path, [string]$Content) {
    $tmp = "$Path.tmp-$PID"
    [IO.File]::WriteAllText($tmp, $Content, $Utf8NoBom)
    [IO.File]::Move($tmp, $Path, $true)
}

if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') { Write-Output "SEASONAL: invalid -Date '$Date'"; exit 2 }
if (-not (Test-Path -LiteralPath $BriefPath -PathType Leaf)) { Write-Output 'SEASONAL: SKIPPED (brief not found)'; exit 0 }
if (-not $DataDir) { $DataDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'config/seasonal' }

try {
    $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $day = [datetime]::ParseExact($Date, 'yyyy-MM-dd', $null)
    $monday = $day.DayOfWeek -eq [DayOfWeek]::Monday
    $text = [IO.File]::ReadAllText($BriefPath)
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [System.Collections.Generic.List[string]]::new([string[]]($text -split "`r?`n"))

    $start = -1; $end = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($start -lt 0 -and $lines[$i] -match $SectionPattern) { $start = $i; continue }
        if ($start -ge 0 -and $lines[$i] -match '^##\s') { $end = $i; break }
    }
    if ($start -lt 0) { Write-Output 'SEASONAL: SKIPPED (no weather section)'; exit 0 }

    # Remove every earlier line first (any weekday).
    for ($i = $end - 1; $i -gt $start; $i--) { if ($lines[$i] -match $LinePattern) { $lines.RemoveAt($i); $end-- } }

    $report = @()
    if (-not $monday) { $report += "SEASONAL: not Monday ($($day.DayOfWeek)), no line" }
    else {
        $blocks = @()
        for ($i = $start + 1; $i -lt $end; $i++) { if ($lines[$i] -match '^###\s+(.+?)\s*$') { $blocks += [pscustomobject]@{ Name = $Matches[1]; Start = $i } } }
        $locations = @($config.weather.locations)
        for ($b = $blocks.Count - 1; $b -ge 0; $b--) {
            $bStart = $blocks[$b].Start
            $bEnd = if ($b + 1 -lt $blocks.Count) { $blocks[$b + 1].Start } else { $end }
            $loc = $locations | Where-Object { [string]$_.display_area -eq $blocks[$b].Name } | Select-Object -First 1
            if ($null -eq $loc -and $blocks.Count -eq 1 -and $locations.Count -eq 1) { $loc = $locations[0] }
            if ($null -eq $loc -or -not $loc.seasonal_region) { $report += "SEASONAL: $($blocks[$b].Name) skipped (no seasonal_region)"; continue }
            try { $line = Get-SeasonalLine ([string]$loc.seasonal_region) $day }
            catch { $report += "SEASONAL: $($blocks[$b].Name) skipped ($($_.Exception.Message))"; continue }
            if (-not $line) { $report += "SEASONAL: $($blocks[$b].Name) nothing in season"; continue }
            $insertAt = $bStart + 1
            for ($i = $bStart + 1; $i -lt $bEnd; $i++) { if ($lines[$i] -match '^\s*[-*+]\s+\S') { $insertAt = $i + 1 } }
            $lines.Insert($insertAt, $line)
            $report += "SEASONAL: $($blocks[$b].Name) $($loc.seasonal_region) written"
        }
        [array]::Reverse($report)
    }

    $newText = $lines -join $nl
    if ($newText -ne $text) { Write-FileAtomic $BriefPath $newText }
    $report | ForEach-Object { Write-Output $_ }
}
catch {
    Write-Output "SEASONAL: SKIPPED ($($_.Exception.Message))"
}
exit 0

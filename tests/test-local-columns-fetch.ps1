param([switch]$KeepTemp)

# scripts/fetch-local-columns.ps1: weekday columns from the self location's
# local_columns; Thursday events (Walkerplus, paged, de-duplicated), Sunday
# music (Billboard JAPAN) and trends (Google Trends page data); failures are
# recorded, never fatal. Offline: the weather-sources seam answers requests.
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$script = Join-Path $repoRoot "scripts/fetch-local-columns.ps1"
$fixtures = Join-Path $PSScriptRoot "fixtures/local-columns"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$failures = New-Object System.Collections.Generic.List[string]
. (Join-Path $PSScriptRoot "lib/invoke-inproc.ps1")
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { $failures.Add($Message); Write-Output "  FAIL: $Message" } }

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) "daily-brief-local-columns-$PID"
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

function New-Config($LocalColumns) {
    $loc = [ordered]@{ id = "yao"; role = "self"; display_area = "大阪·八尾" }
    if ($LocalColumns) { $loc.local_columns = $LocalColumns }
    $p = Join-Path $tempRoot ("config-" + [guid]::NewGuid().ToString("N") + ".json")
    [IO.File]::WriteAllText($p, ([ordered]@{ timezone = "Asia/Tokyo"; weather = [ordered]@{ locations = @([ordered]@{ id = "x"; role = "other"; display_area = "杭州" }, $loc) } } | ConvertTo-Json -Depth 8), $utf8NoBom)
    return $p
}
function New-Seam([string[]]$Files, [hashtable]$Replace = @{}) {
    $d = Join-Path $tempRoot ("seam-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $d | Out-Null
    foreach ($f in $Files) { Copy-Item -LiteralPath (Join-Path $fixtures $f) -Destination $d }
    foreach ($k in $Replace.Keys) { [IO.File]::WriteAllText((Join-Path $d $k), $Replace[$k], $utf8NoBom) }
    return $d
}
function Invoke-Fetch([string]$Date, [string]$Config, [string]$Seam, [string]$Kind = '') {
    $out = Join-Path $tempRoot ("out-" + [guid]::NewGuid().ToString("N") + ".json")
    $a = @('-Date', $Date, '-ConfigPath', $Config, '-OutFile', $out)
    if ($Kind) { $a += @('-Kind', $Kind) }
    $env:DAILY_BRIEF_TEST_WEATHER_SOURCES = $Seam
    try { $r = Invoke-ScriptInProcess -Path $script -Arguments $a }
    finally { $env:DAILY_BRIEF_TEST_WEATHER_SOURCES = $null }
    $doc = if (Test-Path -LiteralPath $out) { Get-Content -LiteralPath $out -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
    return [pscustomobject]@{ Code = $r.ExitCode; Text = ($r.Lines -join "`n"); Doc = $doc; Seam = $Seam }
}

$lc = [ordered]@{ market = "JP"; event_sources = @(
    [ordered]@{ type = "walkerplus_weekend"; area = "ar0727"; name = "大阪府" },
    [ordered]@{ type = "walkerplus_weekend"; area = "ar0726"; name = "京都府" }) }
$cfg = New-Config $lc
$all = @("walkerplus_weekend@event_list_weekend_ar0727.body", "walkerplus_weekend@event_list_weekend_ar0727_2_html.body", "billboard_japan.body", "google_trends.body")

try {
    # Thursday: events only, from the self location (not the first one)
    $r = Invoke-Fetch "2026-11-19" $cfg (New-Seam $all)
    Assert-True ($r.Code -eq 0) "exit 0: $($r.Text)"
    $ev = $r.Doc.columns.events
    Assert-True (@($r.Doc.columns.PSObject.Properties.Name) -join ',' -eq 'events') "Thursday: events only: $(@($r.Doc.columns.PSObject.Properties.Name) -join ',')"
    Assert-True ($r.Doc.location -eq "大阪·八尾") "self location used: $($r.Doc.location)"
    Assert-True ($ev.status -eq 'ok') "events ok: $($ev | ConvertTo-Json -Depth 4 -Compress)"
    Assert-True ($ev.weekend.from -eq '2026-11-21' -and $ev.weekend.to -eq '2026-11-23') "weekend from the page title: $($ev.weekend | ConvertTo-Json -Compress)"
    Assert-True (@($ev.candidates).Count -eq 3) "two pages, the repeated item once: $(@($ev.candidates).Count)"
    $first = @($ev.candidates)[0]
    Assert-True ($first.title -eq 'テスト秋まつり & 市' -and $first.url -eq 'https://www.walkerplus.com/event/ar0727e000001/') "title decoded, absolute url: $($first | ConvertTo-Json -Compress)"
    Assert-True ($first.period -eq '2026年11月21日(土)～11月22日(日)' -and $null -eq $first.status) "period without status: $($first.period) / $($first.status)"
    Assert-True ((@($ev.candidates)[1]).status -eq '開催中') "開催中 kept as status"
    Assert-True ($first.area -eq '大阪府 大阪市北区' -and $first.place -eq 'テスト公園' -and @($first.tags)[0] -eq 'グルメ・フードフェス') "area, place, tags: $($first | ConvertTo-Json -Compress)"
    $kyoto = @($ev.sources) | Where-Object { $_.name -eq '京都府' }
    Assert-True ($kyoto.pages -eq 0 -and $kyoto.error) "a failing source is recorded: $($kyoto | ConvertTo-Json -Compress)"
    $osaka = @($ev.sources) | Where-Object { $_.name -eq '大阪府' }
    Assert-True ($osaka.pages -eq 2) "page 3 missing stops paging: $($osaka.pages)"
    $log = Get-Content -LiteralPath (Join-Path $r.Seam 'requests.log')
    Assert-True (@($log | Where-Object { $_ -match 'ar0727/3\.html' }).Count -eq 1 -and @($log | Where-Object { $_ -match 'ar0727/4\.html' }).Count -eq 0) "at most 3 pages, stops at the first failure"

    # Sunday: music + trends
    $r = Invoke-Fetch "2026-11-22" $cfg (New-Seam $all)
    Assert-True ((@($r.Doc.columns.PSObject.Properties.Name) -join ',') -eq 'music,trends') "Sunday: music, trends"
    $mu = $r.Doc.columns.music
    Assert-True ($mu.status -eq 'ok' -and $mu.published -eq '2026-11-11') "music ok, published: $($mu | ConvertTo-Json -Depth 3 -Compress)"
    Assert-True (@($mu.items).Count -eq 3 -and (@($mu.items)[1]).title -eq 'テスト曲B & C' -and (@($mu.items)[1]).artist -eq '歌手B' -and (@($mu.items)[1]).rank -eq 2) "music rows: $(@($mu.items) | ConvertTo-Json -Compress)"
    $tr = $r.Doc.columns.trends
    Assert-True ($tr.status -eq 'ok' -and $tr.total -eq 3) "trends ok: $($tr | ConvertTo-Json -Depth 3 -Compress)"
    Assert-True ((@($tr.items) | ForEach-Object { $_.topic }) -join ',' -eq '話題Y,話題X,話題Z') "sorted by volume: $((@($tr.items) | ForEach-Object { $_.topic }) -join ',')"
    $y = @($tr.items)[0]
    Assert-True ($y.volume -eq 1000000 -and $y.active -eq $false -and @($y.related)[1] -eq '話題Y 速報' -and $y.started_at -like '2026-11-*') "trend fields: $($y | ConvertTo-Json -Compress)"
    Assert-True ($r.Text -match 'LOCAL_COLUMNS: music ok \(3\)' -and $r.Text -match 'LOCAL_COLUMNS: trends ok \(3\)') "report: $($r.Text)"

    # a changed page format: failed with the reason, still exit 0
    $r = Invoke-Fetch "2026-11-22" $cfg (New-Seam @("billboard_japan.body") @{ 'google_trends.body' = '<html>no data</html>' })
    Assert-True ($r.Code -eq 0 -and $r.Doc.columns.trends.status -eq 'failed' -and $r.Doc.columns.trends.error -match 'ds:0') "trends parse failure recorded: $($r.Doc.columns.trends | ConvertTo-Json -Compress)"
    Assert-True ($r.Doc.columns.music.status -eq 'ok') "the other column unaffected"

    # one odd trend row (non-numeric time) is skipped; music is still written
    $fx = [IO.File]::ReadAllText((Join-Path $fixtures 'google_trends.body')).Replace('[1794798600]', '["x"]')
    $r = Invoke-Fetch "2026-11-22" $cfg (New-Seam @("billboard_japan.body") @{ 'google_trends.body' = $fx })
    Assert-True ($r.Code -eq 0 -and $r.Doc.columns.trends.status -eq 'ok' -and $r.Doc.columns.trends.total -eq 2) "odd trend row skipped: $($r.Doc.columns.trends | ConvertTo-Json -Depth 3 -Compress)"
    Assert-True ($r.Doc.columns.music.status -eq 'ok') "music kept beside an odd trend row"

    # a chart without date, or an old one, is not used
    $bb = [IO.File]::ReadAllText((Join-Path $fixtures 'billboard_japan.body'))
    $r = Invoke-Fetch "2026-11-22" $cfg (New-Seam @("google_trends.body") @{ 'billboard_japan.body' = $bb.Replace('2026/11/11 公開', '') })
    Assert-True ($r.Doc.columns.music.status -eq 'failed' -and $r.Doc.columns.music.error -match 'no publication date') "chart without date: $($r.Doc.columns.music.error)"
    $r = Invoke-Fetch "2026-12-20" $cfg (New-Seam @("google_trends.body", "billboard_japan.body"))
    Assert-True ($r.Doc.columns.music.status -eq 'failed' -and $r.Doc.columns.music.error -match 'not within 14 days') "old chart: $($r.Doc.columns.music.error)"

    # each source is checked on its own: an old 京都府 list does not ride on the 大阪府 one
    $osakaPage = [IO.File]::ReadAllText((Join-Path $fixtures 'walkerplus_weekend@event_list_weekend_ar0727.body'))
    $kyotoOld = $osakaPage.Replace('今週末2026年11月21日(土)～2026年11月23日(月)', '今週末2026年11月14日(土)～2026年11月16日(日)').Replace('/event/ar0727e', '/event/ar0726e')
    $r = Invoke-Fetch "2026-11-19" $cfg (New-Seam $all @{ 'walkerplus_weekend@event_list_weekend_ar0726.body' = $kyotoOld })
    $ev = $r.Doc.columns.events
    $kyoto = @($ev.sources | Where-Object { $_.name -eq '京都府' })[0]
    Assert-True ($ev.status -eq 'ok' -and $kyoto.error -match 'not the weekend of 2026-11-21') "old Kyoto list rejected: $($kyoto | ConvertTo-Json -Compress)"
    Assert-True (-not @($ev.candidates | Where-Object { $_.url -like '*ar0726e*' }).Count) "no candidate from the old list"

    # an events list for another weekend is not used
    $r = Invoke-Fetch "2026-11-26" $cfg (New-Seam $all)
    Assert-True ($r.Doc.columns.events.status -eq 'failed' -and $r.Doc.columns.events.error -match 'not the weekend of 2026-11-28') "stale weekend list: $($r.Doc.columns.events.error)"

    # Monday: nothing; -Kind forces
    $r = Invoke-Fetch "2026-11-16" $cfg (New-Seam $all)
    Assert-True ($r.Code -eq 0 -and @($r.Doc.columns.PSObject.Properties).Count -eq 0 -and $r.Text -match 'none on Monday') "Monday: no columns: $($r.Text)"
    $r = Invoke-Fetch "2026-11-16" $cfg (New-Seam $all) "music"
    Assert-True ($r.Doc.columns.music.status -eq 'ok') "-Kind music on a Monday"

    # no local_columns (e.g. test-shanghai): not_configured, no request
    $r = Invoke-Fetch "2026-11-22" (New-Config $null) (New-Seam $all)
    Assert-True ($r.Doc.columns.music.status -eq 'not_configured' -and $r.Doc.columns.trends.status -eq 'not_configured') "not configured: $($r.Text)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $r.Seam 'requests.log'))) "no request without local_columns"

    # invalid -Kind
    $r = Invoke-Fetch "2026-11-22" $cfg (New-Seam $all) "weather"
    Assert-True ($r.Code -eq 2) "invalid -Kind exits 2: $($r.Code)"
}
finally {
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) { Write-Output "$($failures.Count) local-columns assertion(s) failed."; Write-Output "FAIL"; exit 1 }
Write-Output "All local-columns tests PASS."
Write-Output "PASS"

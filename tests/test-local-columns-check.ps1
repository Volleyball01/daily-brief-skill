param([switch]$KeepTemp)

# scripts/check-local-columns.ps1: a weekday column that does not match the
# verified local_columns.json is removed; a matching one is left alone; a
# verified column the brief left out is only reported. Never fatal.
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$script = Join-Path $repoRoot "scripts/check-local-columns.ps1"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$failures = New-Object System.Collections.Generic.List[string]
. (Join-Path $PSScriptRoot "lib/invoke-inproc.ps1")
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { $failures.Add($Message); Write-Output "  FAIL: $Message" } }

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) "daily-brief-local-columns-check-$PID"
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

$evidence = [ordered]@{
    date   = "2026-11-22"
    events = [ordered]@{ weekend = "11/21–11/23"; list_url = "https://www.walkerplus.com/event_list/weekend/ar0727/"; list_name = "Walkerplus 大阪府本周末"
        items = @([ordered]@{ title = "テスト祭"; url = "https://www.walkerplus.com/event/a/" }) }
    music  = [ordered]@{ chart = "Billboard JAPAN Hot 100"; chart_url = "https://www.billboard-japan.com/charts/detail?a=hot100"; published = "2026-11-11"
        items = @([ordered]@{ rank = 1; title = "曲A"; artist = "歌手A"; mv_url = "https://www.youtube.com/watch?v=aaaa" },
                  [ordered]@{ rank = 2; title = "曲B"; artist = "歌手B"; mv_url = $null }) }
    trends = [ordered]@{ source_url = "https://trends.google.com/trending?geo=JP&hl=ja&hours=168"
        items = @([ordered]@{ topic = "话题甲"; summary = "甲"; url = "https://www3.nhk.or.jp/news/a"; source_name = "NHK" }) }
}
$events = @"
## 🎡 本周末活动

11/21–11/23 · 提前看好。

- 周末天气：tenki.jp 预报｜[tenki.jp 近畿 2周天气](https://tenki.jp/week/6/)

1. **テスト祭**（测试祭）— 11/22（日）· 大阪市北区 · 公园。说明。[活动页](https://www.walkerplus.com/event/a/)
   - 天气：大阪市北区｜11/22（日）☀️ 晴 5–13℃ 降水 10%｜[tenki.jp 大阪市北区](https://tenki.jp/forecast/6/30/6200/27127/10days.html)

更多：[Walkerplus 大阪府本周末](https://www.walkerplus.com/event_list/weekend/ar0727/)

"@
$music = @"
## 🎵 本周日本流行

[Billboard JAPAN Hot 100](https://www.billboard-japan.com/charts/detail?a=hot100) · 11/11 公布

1. **曲A** · 歌手A · [MV](https://www.youtube.com/watch?v=aaaa)
2. **曲B** · 歌手B

"@
$trends = @"
## 🔎 本周搜索热点

1. **话题甲** — 甲。[NHK](https://www3.nhk.or.jp/news/a)

数据：[Google Trends 日本 · 过去 7 天](https://trends.google.com/trending?geo=JP&hl=ja&hours=168)

"@
function New-Case([string]$Body, $Evidence) {
    $d = Join-Path $tempRoot ([guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $d | Out-Null
    $b = Join-Path $d "brief.md"
    [IO.File]::WriteAllText($b, "# 2026年11月22日（星期日）早间简报`n`n## 📖 今日值得读`n`n内容。`n`n$Body## 💬 今日寄语`n`n> 早安。`n", $utf8NoBom)
    if ($Evidence) { [IO.File]::WriteAllText((Join-Path $d "local_columns.json"), ($Evidence | ConvertTo-Json -Depth 8), $utf8NoBom) }
    return @{ Dir = $d; Brief = $b; Before = [IO.File]::ReadAllText($b) }
}
function Invoke-Check($Case) {
    $r = Invoke-ScriptInProcess -Path $script -Arguments @('-BriefPath', $Case.Brief, '-EvidenceDir', $Case.Dir)
    return [pscustomobject]@{ Code = $r.ExitCode; Text = ($r.Lines -join "`n"); Md = [IO.File]::ReadAllText($Case.Brief) }
}
function Copy-Evidence { return ($evidence | ConvertTo-Json -Depth 8 | ConvertFrom-Json) }

try {
    # all three match: untouched
    $c = New-Case ($events + $music + $trends) $evidence
    $r = Invoke-Check $c
    Assert-True ($r.Code -eq 0 -and $r.Md -eq $c.Before) "matching columns untouched: $($r.Text)"
    Assert-True ($r.Text -match 'events ok \(1\)' -and $r.Text -match 'music ok \(2\)' -and $r.Text -match 'trends ok \(1\)') "reported ok: $($r.Text)"

    # no evidence file: every column removed, rest of the brief kept
    $c = New-Case ($events + $music) $null
    $r = Invoke-Check $c
    Assert-True (-not $r.Md.Contains('本周末活动') -and -not $r.Md.Contains('本周日本流行') -and $r.Md.Contains('今日值得读') -and $r.Md.Contains('今日寄语')) "no evidence: columns removed: $($r.Md)"
    Assert-True ($r.Text -match 'events removed \(no verified evidence') "reason reported: $($r.Text)"

    # another song: music removed, the others stay
    $c = New-Case ($events + $music.Replace('**曲B**', '**曲C**') + $trends) $evidence
    $r = Invoke-Check $c
    Assert-True (-not $r.Md.Contains('本周日本流行') -and $r.Md.Contains('本周末活动') -and $r.Md.Contains('本周搜索热点')) "wrong song: only music removed"
    Assert-True ($r.Text -match 'music removed \(item 2: title not in evidence \(曲C\)\)') "reason: $($r.Text)"

    # another MV link
    $c = New-Case ($music.Replace('watch?v=aaaa', 'watch?v=zzzz')) $evidence
    $r = Invoke-Check $c
    Assert-True ($r.Text -match 'music removed \(item 1: link not in evidence') "wrong MV: $($r.Text)"

    # an event link not in evidence (the finalize weather lines are not items)
    $c = New-Case ($events.Replace('/event/a/', '/event/x/')) $evidence
    $r = Invoke-Check $c
    Assert-True ($r.Text -match 'events removed \(item 1: link not in evidence' -and -not $r.Md.Contains('周末天气')) "wrong event: $($r.Text)"

    # more items than evidence
    $c = New-Case ($trends.Replace("[NHK](https://www3.nhk.or.jp/news/a)`n", "[NHK](https://www3.nhk.or.jp/news/a)`n2. **话题甲** — 甲。[NHK](https://www3.nhk.or.jp/news/a)`n")) $evidence
    $r = Invoke-Check $c
    Assert-True ($r.Text -match 'trends removed \(2 items, evidence has 1\)') "extra item: $($r.Text)"

    # a column null in evidence but written
    $ev = Copy-Evidence; $ev.trends = $null
    $c = New-Case $trends $ev
    $r = Invoke-Check $c
    Assert-True ($r.Text -match 'trends removed \(no verified evidence') "null column written: $($r.Text)"

    # verified but left out: report only
    $c = New-Case $events $evidence
    $r = Invoke-Check $c
    Assert-True ($r.Md -eq $c.Before -and $r.Text -match 'music verified but not in the brief' -and $r.Text -match 'trends verified but not in the brief') "left out: $($r.Text)"

    # removal keeps the brief valid for the validator's structure
    $c = New-Case ($events + $music.Replace('**曲B**', '**曲C**')) $evidence
    $r = Invoke-Check $c
    Assert-True ($r.Md -match '内容。\n\n## 🎡 本周末活动' -and $r.Md -match 'ar0727/\)\n+## 💬 今日寄语' -and -not $r.Md.Contains('本周日本流行')) "sections still separated: $($r.Md)"
}
finally {
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) { Write-Output "$($failures.Count) local-columns-check assertion(s) failed."; Write-Output "FAIL"; exit 1 }
Write-Output "All local-columns-check tests PASS."
Write-Output "PASS"

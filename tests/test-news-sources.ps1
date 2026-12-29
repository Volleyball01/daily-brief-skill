param()

# Issue #62 — news source availability check (scripts/check-news-sources.ps1).
# No network: the DAILY_BRIEF_TEST_NEWS_SOURCES seam answers from a temp
# directory. Cases: fresh, stale, parse failure, timeout, 403, 404 twice,
# page without a date, a name missing from the catalog; the health file keeps
# the weather entries it shares with scripts/fetch-weather.ps1.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$script = Join-Path $repo 'scripts/check-news-sources.ps1'
$utf8 = [Text.UTF8Encoding]::new($false)
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-news-" + [guid]::NewGuid().ToString('N'))
function Require([bool]$Condition, [string]$Message) { if (-not $Condition) { throw "FAIL: $Message" } }
# ConvertFrom-Json turns ISO strings into DateTime; compare as UTC text.
function Utc($Value) { if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }; return [string]$Value }

try {
    $seam = Join-Path $tmp 'net'
    New-Item -ItemType Directory -Path $seam -Force | Out-Null
    $put = { param($Name, $Text) [IO.File]::WriteAllText((Join-Path $seam $Name), $Text, $utf8) }
    $rss = { param($Date) "<?xml version=`"1.0`"?><rss version=`"2.0`"><channel><title>x</title><item><title>a</title><pubDate>$Date</pubDate></item></channel></rss>" }
    $page = { param($Body) "<html><head><title>Front page</title></head><body>$Body$('x' * 1200)</body></html>" }

    & $put 'fresh.body' (& $rss 'Mon, 09 Nov 2026 03:00:00 GMT')
    & $put 'stale.body' (& $rss 'Sat, 08 Aug 2026 23:17:48 +0900')
    & $put 'broken.body' '<rss><channel><item>'
    & $put 'slow.status' 'timeout'
    & $put 'slow.body' 'x'
    & $put 'blocked.body' 'denied'
    & $put 'blocked.status' '403'
    & $put 'gone.body' 'not found'
    & $put 'gone.status' '404'
    & $put 'nodate.body' (& $page '<a href="/a/b">no dates here</a>')
    & $put 'dated.body' (& $page '<a href="/n1/2026/1108/c1.html">x</a><a href="/n1/2026/1109/c2.html">y</a>')
    & $put 'cn.body' (& $rss 'Mon, 09 Nov 2026 03:00:00 GMT')
    & $put 'jsonp.body' 'news({"data":{"list":[{"focus_date":"2026-11-09 11:35:50"}]}});'

    $catalog = @{ sources = @(
            @{ id = 'fresh'; name = 'Fresh'; kind = 'feed'; url = 'https://fresh.example/rss'; fresh_hours = 24 },
            @{ id = 'cn'; name = '新华社'; kind = 'feed'; url = 'https://cn.example/rss'; fresh_hours = 24 },
            @{ id = 'stale'; name = 'Stale'; kind = 'feed'; url = 'https://stale.example/rss'; fresh_hours = 24 },
            @{ id = 'broken'; name = 'Broken'; kind = 'feed'; url = 'https://broken.example/rss'; fresh_hours = 24 },
            @{ id = 'slow'; name = 'Slow'; kind = 'page'; url = 'https://slow.example/'; fresh_hours = $null },
            @{ id = 'blocked'; name = 'Blocked'; kind = 'page'; url = 'https://blocked.example/'; fresh_hours = $null },
            @{ id = 'gone'; name = 'Gone'; kind = 'feed'; url = 'https://gone.example/rss'; fresh_hours = 24 },
            @{ id = 'nodate'; name = 'NoDate'; kind = 'page'; url = 'https://nodate.example/'; date_pattern = '/n1/(?<y>20\d\d)/(?<m>\d\d)(?<d>\d\d)/'; fresh_hours = 72 },
            @{ id = 'dated'; name = 'Dated'; kind = 'page'; url = 'https://dated.example/'; date_pattern = '/n1/(?<y>20\d\d)/(?<m>\d\d)(?<d>\d\d)/'; fresh_hours = 72 },
            @{ id = 'refuses'; name = 'Refuses'; kind = 'page'; url = 'https://refuses.example/'; fresh_hours = $null; check = $false; check_note = 'refuses bots' },
            @{ id = 'jsonp'; name = 'Jsonp'; kind = 'json'; url = 'https://jsonp.example/x.jsonp'; date_pattern = '"focus_date":"(?<y>20\d\d)-(?<m>\d\d)-(?<d>\d\d) (?<H>\d\d):(?<M>\d\d)'; tz = '+08:00'; fresh_hours = 48 }
        )
    }
    $cfgDir = Join-Path $tmp 'config'
    New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $cfgDir 'news-source-catalog.json'), (ConvertTo-Json $catalog -Depth 5), $utf8)
    $names = @($catalog.sources | ForEach-Object { $_.name }) + @('Unlisted')
    [IO.File]::WriteAllText((Join-Path $cfgDir 'daily-brief.config.json'), (ConvertTo-Json @{ news = @{ preferred_sources = $names } } -Depth 5), $utf8)
    $healthPath = Join-Path $tmp 'status/source-health.json'
    New-Item -ItemType Directory -Path (Split-Path $healthPath) -Force | Out-Null
    $weatherEntry = @{ 'jma_warning:270000/2721200' = @{ state = 'ok'; failed_count = 0 } }
    [IO.File]::WriteAllText($healthPath, (ConvertTo-Json $weatherEntry -Depth 5), $utf8)

    $env:DAILY_BRIEF_TEST_NEWS_SOURCES = $seam
    $run = {
        $out = @(& pwsh -NoProfile -File $script -ConfigPath (Join-Path $cfgDir 'daily-brief.config.json') -CatalogPath (Join-Path $cfgDir 'news-source-catalog.json') -HealthPath $healthPath -Now '2026-11-09T04:00:00Z' -Json)
        Require ($LASTEXITCODE -eq 0) "checker must exit 0. $($out -join "`n")"
        $r = @{}
        foreach ($s in ($out -join "`n" | ConvertFrom-Json).sources) { $r[$s.name] = $s }
        return $r
    }
    $r1 = & $run
    Require ($r1.Fresh.state -eq 'ok' -and $r1.Fresh.timely -eq 'ok' -and (Utc $r1.Fresh.data_time) -eq '2026-11-09T03:00:00Z') "fresh feed must be ok. $($r1.Fresh | ConvertTo-Json -Compress)"
    Require ($r1.Stale.state -eq 'attention' -and $r1.Stale.timely -eq 'stale' -and (Utc $r1.Stale.data_time) -eq '2026-08-08T14:17:48Z') "a stale feed is a first failure (attention). $($r1.Stale | ConvertTo-Json -Compress)"
    Require ($r1.Broken.state -eq 'attention' -and $r1.Broken.parse -eq 'fail') "a parse failure is a first failure (attention)."
    Require ($r1.Slow.state -eq 'unconfirmed' -and $r1.Slow.request -eq 'fail') "a timeout is unconfirmed."
    Require ($r1.Blocked.state -eq 'unconfirmed') "HTTP 403 is unconfirmed."
    Require ($r1.Gone.state -eq 'attention' -and $r1.Gone.request -eq 'fail') "a first 404 is attention."
    Require ($r1.NoDate.state -eq 'attention' -and $r1.NoDate.timely -eq 'unknown') "a page without dates is attention (freshness unknown)."
    Require ($r1.Dated.state -eq 'ok' -and $r1.Dated.data_time -eq '2026-11-09') "the newest date on a page counts and stays a date. $($r1.Dated | ConvertTo-Json -Compress)"
    Require ($r1.Jsonp.state -eq 'ok' -and $r1.Jsonp.parse -eq 'ok' -and (Utc $r1.Jsonp.data_time) -eq '2026-11-09T03:35:00Z') "JSONP is unwrapped and its times read in the source zone. $($r1.Jsonp | ConvertTo-Json -Compress)"
    Require ($r1.Unlisted.state -eq 'unconfirmed' -and $r1.Unlisted.detail -match '来源目录') "a name missing from the catalog cannot be checked."
    # check: false is never fetched (the seam has no refuses.body: a fetch would be a network failure, i.e. unconfirmed)
    Require ($r1.Refuses.state -eq 'not_checked' -and $r1.Refuses.request -eq 'skip' -and $r1.Refuses.detail -eq 'refuses bots') "check: false is not fetched and says why. $($r1.Refuses | ConvertTo-Json -Compress)"
    Write-Output 'PASS: four judgements and states (fresh, stale, parse failure, timeout, 403, 404, no date, JSONP, unlisted, not checked)'

    $r2 = & $run
    foreach ($n in 'Stale', 'Broken', 'Gone') { Require ($r2.$n.state -eq 'failed') "$n must be failed on the second check in a row." }
    Require ($r2.Slow.state -eq 'unconfirmed' -and $r2.Blocked.state -eq 'unconfirmed') "repeated timeouts / 403 stay unconfirmed."
    Require ($r2.Refuses.state -eq 'not_checked') "check: false stays not_checked."
    & $put 'gone.status' '200'
    & $put 'gone.body' (& $rss 'Mon, 09 Nov 2026 02:00:00 GMT')
    $r3 = & $run
    Require ($r3.Gone.state -eq 'ok') "one good check clears a failed source."
    $h = Get-Content -LiteralPath $healthPath -Raw | ConvertFrom-Json -AsHashtable
    Require ($h['news:gone'].failed_count -eq 0 -and $h['news:stale'].failed_count -eq 3) "failure counts are kept per source."
    Require ($h.ContainsKey('jma_warning:270000/2721200')) "weather entries in the shared health file are kept."
    Require ($h['news:refuses'].state -eq 'not_checked' -and $h['news:refuses'].failed_count -eq 0) "a not_checked source is recorded as such."
    Write-Output 'PASS: two failures in a row = failed; timeouts never fail a source; recovery; shared health file'

    $before = (Get-FileHash -LiteralPath $healthPath).Hash
    $null = & pwsh -NoProfile -File $script -ConfigPath (Join-Path $cfgDir 'daily-brief.config.json') -CatalogPath (Join-Path $cfgDir 'news-source-catalog.json') -HealthPath $healthPath -NoWrite -Json
    Require ((Get-FileHash -LiteralPath $healthPath).Hash -eq $before) "-NoWrite must not touch the health file."
    $line = @(& pwsh -NoProfile -File $script -ConfigPath (Join-Path $cfgDir 'daily-brief.config.json') -CatalogPath (Join-Path $cfgDir 'news-source-catalog.json') -HealthPath $healthPath -Now '2026-11-09T04:00:00Z')[-1]
    Require ($line -match '^NEWS_SOURCES: ok=\d+ attention=\d+ failed=\d+ unconfirmed=\d+ not_checked=1; try last: ' -and $line -match 'Stale') "summary line names the sources to try last. $line"
    # -OutFile: UTF-8 file, never through a console code page (the settings
    # server reads it; a GBK console used to garble the JSON on stdout).
    $outFile = Join-Path $tmp 'check.json'
    $saved = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [Text.Encoding]::GetEncoding(936)
        $printed = @(& pwsh -NoProfile -File $script -ConfigPath (Join-Path $cfgDir 'daily-brief.config.json') -CatalogPath (Join-Path $cfgDir 'news-source-catalog.json') -HealthPath $healthPath -NoWrite -Json -OutFile $outFile)
    }
    finally { [Console]::OutputEncoding = $saved }
    Require ($printed.Count -eq 0) "-OutFile must not print the JSON."
    $fromFile = [IO.File]::ReadAllText($outFile, $utf8) | ConvertFrom-Json
    Require (@($fromFile.sources).Count -eq $names.Count) "-OutFile JSON must parse even when the caller's console is GBK."
    Write-Output 'PASS: -NoWrite, -OutFile (UTF-8 under a GBK console) and summary line'

    # The real catalog covers every preferred source of every environment.
    $real = Get-Content -LiteralPath (Join-Path $repo 'config/news-source-catalog.json') -Raw | ConvertFrom-Json
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $repo 'examples/config') -Recurse -Filter 'daily-brief.config.json')) {
        foreach ($n in (Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json).news.preferred_sources) {
            # A name added in the settings window may not be catalogued yet: the
            # checker reports it as unconfirmed, so this is a note, not a failure.
            if (@($real.sources | Where-Object { $_.name -eq $n }).Count -eq 0) { Write-Output "NOTE: no catalog entry for '$n' ($($f.Directory.Name))" }
        }
    }
    Require (@($real.sources.id | Sort-Object -Unique).Count -eq @($real.sources).Count -and @($real.sources.name | Sort-Object -Unique).Count -eq @($real.sources).Count) "catalog ids and names are unique."
    foreach ($s in $real.sources) {
        Require ($s.id -cmatch '^[a-z0-9-]+$' -and $s.kind -in 'feed', 'page', 'json' -and $s.url -match '^https?://') "catalog entry $($s.name) is well-formed."
        if ($s.date_pattern) { $null = [regex]::new($s.date_pattern) }
    }
    Write-Output 'PASS: real catalog entries are well-formed'
    Write-Output ''
    Write-Output 'All news-source tests PASS.'
}
finally {
    Remove-Item Env:DAILY_BRIEF_TEST_NEWS_SOURCES -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

param(
    [switch]$KeepTemp
)

# Issue #52 — deterministic stage context and finalize behavior.
#
# resolve-stage-context.ps1 replaces what the daily agents used to derive by
# reading full contracts (date, weekday, paths, config subset, time budget,
# Deep Reading dedupe window) and the Writer's former LLM evidence "health
# check". finalize-daily-brief.ps1 replaces the hand-written SENDABLE patch.
# Observable behavior only: JSON fields, status files, exit codes, sent mail.

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "lib/test-config.ps1")
$repoRoot = Split-Path -Parent $PSScriptRoot
$contextScript = Join-Path $repoRoot 'scripts/resolve-stage-context.ps1'
$finalizeScript = Join-Path $repoRoot 'scripts/finalize-daily-brief.ps1'
$pwsh = (Get-Process -Id $PID).Path
$previousRuntimeEnv = $env:DAILY_BRIEF_RUNTIME_CONFIG
$previousTemp = $env:TEMP
$utf8 = [System.Text.UTF8Encoding]::new($false)

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-stage-context-" + [guid]::NewGuid().ToString('N'))
$canonicalConfig = Join-Path (New-TestConfigRoot (Join-Path $tmp 'personal-config')) 'daily-brief.config.json'
$dataRoot = Join-Path $tmp 'data'
$date = '2026-10-06'
$evidenceDir = Join-Path (Join-Path $dataRoot 'evidence') $date
$briefFile = Join-Path (Join-Path $dataRoot '2026-10') "$date-早间简报.md"
$mailMarker = Join-Path $tmp 'mail.txt'

$failures = New-Object System.Collections.Generic.List[string]
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { $script:failures.Add($Message); Write-Output "  FAIL: $Message" }
}
function Write-Text { param([string]$Path, [string]$Text)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, $utf8)
}
function Write-JsonFile { param([string]$Path, $Object) Write-Text $Path ($Object | ConvertTo-Json -Depth 8) }
. (Join-Path $PSScriptRoot 'lib/invoke-inproc.ps1')
# In this process by default; -Child runs the real `pwsh -File` command line.
function Invoke-Script {
    param([string]$Script, [string[]]$Arguments, [switch]$Child)
    if (-not $Child) {
        $r = Invoke-ScriptInProcess -Path $Script -Arguments $Arguments
        return [pscustomobject]@{ ExitCode = $r.ExitCode; Text = ($r.Lines -join "`n") }
    }
    $out = & $pwsh -NoProfile -File $Script @Arguments 2>&1
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = (@($out | ForEach-Object { [string]$_ }) -join "`n") }
}
function Get-Context {
    param([string]$Stage, [string]$ConfigPath = $canonicalConfig)
    $r = Invoke-Script $contextScript @('-Stage', $Stage, '-Date', $date, '-ConfigPath', $ConfigPath)
    if ($r.ExitCode -ne 0) { throw "resolve-stage-context failed ($($r.ExitCode)): $($r.Text)" }
    return $r.Text | ConvertFrom-Json
}

function New-NewsItem {
    param([string]$Url, [string]$Title = '新闻')
    return [ordered]@{
        title = $Title; summary = '摘要'; source_name = 'NHK'; url = $Url
        published_at = '2026-10-06T06:00:00+09:00'; region = '日本'
        supporting_fact = '正文事实'; verified = 'YES'; why_it_matters = '影响面大'
    }
}
function Write-Evidence {
    param([object[]]$News, $DeepReading = $null, [string]$EvidenceDate = $date, [string]$CollectorStatus = 'DONE')
    if (Test-Path -LiteralPath $evidenceDir) { Remove-Item -LiteralPath $evidenceDir -Recurse -Force }
    Write-JsonFile (Join-Path $evidenceDir 'weather.json') ([ordered]@{
        date = $EvidenceDate
        locations = @([ordered]@{
            location = '大阪府八尾市'; display_area = '大阪·八尾'; role = 'self'; weather = '晴'
            high_temp = 25; low_temp = 17; precipitation = '上午 10% → 下午 20%'; warning = '无'
            umbrella_advice = '无需带伞'
            sources = @([ordered]@{ name = 'tenki.jp'; url = 'https://tenki.jp/forecast/6/30/6200/27212/'; supporting_fact = '最高25℃' })
        })
    })
    Write-JsonFile (Join-Path $evidenceDir 'news.json') ([ordered]@{ date = $EvidenceDate; items = @($News) })
    Write-JsonFile (Join-Path $evidenceDir 'deep_reading.json') ([ordered]@{ date = $EvidenceDate; item = $DeepReading })
    Write-JsonFile (Join-Path $evidenceDir 'sources.json') ([ordered]@{ weather_sources = @(); news_sources = @(); deep_reading_sources = @() })
    Write-JsonFile (Join-Path $evidenceDir 'collector-status.json') ([ordered]@{ collector_status = $CollectorStatus })
}
function Write-Brief {
    param([string[]]$NewsUrls, [string]$DeepReadingBlock = '今日暂无合适的深度阅读推荐。')
    $lines = @()
    $n = 1
    foreach ($u in $NewsUrls) { $lines += "$n. **测试新闻$n** — 发生了什么，关键事实是什么；它值得今天关注，因为影响面大。[NHK]($u)"; $n++ }
    Write-Text $briefFile (@"
# 2026年10月06日（星期二）早间简报

## ☀️ 今日天气

### 大阪·八尾

- 天气：晴
- 气温：最高 25℃ / 最低 17℃
- 降水概率：上午 10%，下午 20%
- 带伞建议：全天不用带伞
- 预警/注意报：无
- 来源：[tenki.jp 八尾市](https://tenki.jp/forecast/6/30/6200/27212/)

## 📰 今日要闻

$($lines -join "`n")

## 📖 今日值得读

$DeepReadingBlock

## 💬 今日寄语

早晚有点凉，出门时顺手带一件薄外套。
"@)
}

try {
    New-Item -ItemType Directory -Path $dataRoot -Force | Out-Null
    $fakeMail = Join-Path $tmp 'fake-mail.ps1'
    Write-Text $fakeMail "[System.IO.File]::WriteAllText('$mailMarker', (`$args -join '|'), [System.Text.UTF8Encoding]::new(`$false)); exit 0"
    $runtimeConfig = Join-Path $tmp 'runtime.local.json'
    Write-JsonFile $runtimeConfig ([ordered]@{ schema_version = 1; machine_id = 'test-stage-context'; data_root = $dataRoot; config_root = (Join-Path $tmp 'personal-config'); tools = [ordered]@{ email_command = $fakeMail } })
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $runtimeConfig
    $config = Get-Content -LiteralPath $canonicalConfig -Raw -Encoding UTF8 | ConvertFrom-Json

    # ------------------------------------------------------------------
    Write-Output '=== Case 1: collector context — date, reader, config projection, time budget ==='
    $c = Get-Context 'collector'
    Assert-True ($c.schema -eq 'daily-brief/stage-context@1') 'schema id'
    Assert-True ($c.date -eq $date -and $c.weekday -eq '星期二') "date/weekday must be deterministic (got $($c.date) $($c.weekday))"
    Assert-True ($c.paths.evidence_dir -eq $evidenceDir) 'evidence_dir must be <evidence root>/<date>'
    Assert-True ($c.paths.brief_file -eq $briefFile) 'brief_file must follow the recovery layout'
    Assert-True ($c.reader.home_area -eq $config.weather.locations[0].display_area) 'reader.home_area from the self location'
    Assert-True ((@($c.reader.interests) -join '|') -eq (@($config.deep_reading.selection_priority) -join '|')) 'reader.interests from deep_reading.selection_priority'
    Assert-True ($c.config.news.count_target -eq $config.news.count_target) 'collector config keeps canonical news keys and values'
    Assert-True ($c.config.deep_reading.dedupe_days -eq $config.deep_reading.dedupe_days) 'collector config keeps deep_reading keys'
    Assert-True ($null -ne $c.config.throttle) 'collector config includes throttle'
    foreach ($absent in @('status', 'reviewer', 'cleanup', 'recap', 'send_if_ready', 'self_check', 'schedule', 'writer_pipeline')) {
        Assert-True (-not $c.config.PSObject.Properties[$absent]) "collector config must not project '$absent'"
    }
    Assert-True ($c.time_budget.active_profile -eq 'relaxed' -and $null -eq $c.time_budget.cutoffs) 'relaxed profile resolves to no cutoffs'
    Assert-True ($null -eq $c.PSObject.Properties['evidence']) 'collector context has no writer evidence check'

    $strictConfig = Join-Path $tmp 'strict.json'
    $sc = Get-Content -LiteralPath $canonicalConfig -Raw -Encoding UTF8 | ConvertFrom-Json
    $sc.time_budget.active_profile = 'strict'
    Write-JsonFile $strictConfig $sc
    $c2 = Get-Context 'collector' $strictConfig
    Assert-True ($c2.time_budget.cutoffs.skip_deep_reading_after_seconds -eq $sc.time_budget.profiles.strict.after_weather_news.skip_deep_reading_after_seconds) 'strict profile resolves to its concrete cutoffs'

    # ------------------------------------------------------------------
    Write-Output '=== Case 2: Deep Reading dedupe window = knowledge index ∪ recent briefs ∪ archive ==='
    $knowledge = Join-Path $dataRoot 'knowledge'
    New-Item -ItemType Directory -Path $knowledge -Force | Out-Null
    $idx = @(
        '{"date":"2026-09-30","title":"Indexed","url":"https://ourworldindata.org/in-window","source":"OWID","topic":"x","article_type":"a","why_it_matters":"w","learning_direction":"l","source_file":"f","created_from":"weekly-recap"}',
        '{"date":"2026-09-01","title":"Old","url":"https://ourworldindata.org/too-old","source":"OWID","topic":"x","article_type":"a","why_it_matters":"w","learning_direction":"l","source_file":"f","created_from":"weekly-recap"}',
        'not json'
    ) -join "`n"
    Write-Text (Join-Path $knowledge 'deep_reading.jsonl') $idx
    Write-Text (Join-Path (Join-Path $dataRoot '2026-10') '2026-10-04-早间简报.md') "## 📖 今日值得读`n`n- **本周文章**`n  - 来源：[Pew](https://www.pewresearch.org/short-reads/2026/10/02/recent/)`n`n## 💬 今日寄语`n"
    Write-Text (Join-Path (Join-Path (Join-Path $dataRoot 'archive') '2026-09') '2026-09-30-早间简报.md') "## 📖 今日值得读`n`n- **已归档**`n  - 来源：[EAF](https://eastasiaforum.org/2026/09/29/archived/)`n"
    $c3 = Get-Context 'collector'
    $urls = @($c3.deep_reading_recent.items | ForEach-Object { $_.url })
    Assert-True ($urls -contains 'https://ourworldindata.org/in-window') 'index entry inside the window is included'
    Assert-True ($urls -contains 'https://www.pewresearch.org/short-reads/2026/10/02/recent/') 'a brief newer than the last weekly index run is included'
    Assert-True ($urls -contains 'https://eastasiaforum.org/2026/09/29/archived/') 'an archived brief inside the window is included'
    Assert-True (-not ($urls -contains 'https://ourworldindata.org/too-old')) 'entries older than dedupe_days are excluded'

    # ------------------------------------------------------------------
    Write-Output '=== Case 3: writer evidence check — trusted evidence is OK (NHK is not suspicious) ==='
    $nhk = 'https://news.web.nhk/newsweb/na/na-k10014937271000'
    $reuters = 'https://www.reuters.com/world/japan/example-2026-10-06/'
    Write-Evidence -News @((New-NewsItem $nhk), (New-NewsItem $reuters))
    $w = Get-Context 'writer'
    Assert-True ($w.evidence.status -eq 'OK') "valid evidence must be OK (got $($w.evidence.status): $($w.evidence.issues | ConvertTo-Json -Compress))"
    Assert-True ($w.evidence.counts.news -eq 2) 'news count reported'
    Assert-True ((@($w.evidence.notes) -join ' ') -match 'below count_target') 'fewer than count_target is a note, not an issue'
    Assert-True ($w.config.writer_pipeline.mode -eq $config.writer_pipeline.mode) 'writer config carries writer_pipeline.mode'
    Assert-True (-not $w.config.PSObject.Properties['throttle'] -and -not $w.config.news.PSObject.Properties['discovery_queries']) 'writer config excludes research settings'
    Assert-True ($w.paths.finalize -like '*finalize-daily-brief.ps1') 'writer context names the finalize script'

    Write-Output '=== Case 4: writer evidence check — item-level problems are ANOMALY ==='
    $bad = New-NewsItem 'https://www.reuters.com/'
    $unverified = New-NewsItem $reuters; $unverified.verified = 'NO'
    $noSource = New-NewsItem 'https://www.bbc.com/news/articles/x1'; $noSource.source_name = ''
    Write-Evidence -News @((New-NewsItem $nhk), $bad, $unverified, (New-NewsItem $nhk), $noSource)
    $w = Get-Context 'writer'
    $codes = @($w.evidence.issues | ForEach-Object { $_.code })
    Assert-True ($w.evidence.status -eq 'ANOMALY') "item problems must be ANOMALY (got $($w.evidence.status))"
    foreach ($code in @('NEWS_SITE_ROOT_URL', 'NEWS_NOT_VERIFIED', 'NEWS_DUPLICATE_URL', 'NEWS_FIELD_MISSING')) {
        Assert-True ($codes -contains $code) "expected issue $code (got $($codes -join ','))"
    }
    Write-Evidence -News @((New-NewsItem 'https://www.google.com/search?q=japan'))
    Assert-True (@((Get-Context 'writer').evidence.issues | ForEach-Object { $_.code }) -contains 'NEWS_SEARCH_PAGE_URL') 'search result pages are flagged'

    Write-Output '=== Case 5: writer evidence check — whole-section problems are UNUSABLE / MISSING ==='
    Write-Evidence -News @()
    $w = Get-Context 'writer'
    Assert-True ($w.evidence.status -eq 'UNUSABLE' -and (@($w.evidence.issues | ForEach-Object { $_.code }) -contains 'NEWS_BELOW_MIN')) 'zero news is below the config floor: UNUSABLE (pipeline failure is not a short brief)'
    Write-Evidence -News @((New-NewsItem $nhk)) -EvidenceDate '2026-10-05'
    Assert-True ((Get-Context 'writer').evidence.status -eq 'UNUSABLE') 'date mismatch is UNUSABLE'
    Write-Evidence -News @((New-NewsItem $nhk)) -CollectorStatus 'FAIL'
    Assert-True ((Get-Context 'writer').evidence.status -eq 'UNUSABLE') 'collector_status=FAIL is UNUSABLE'
    Remove-Item -LiteralPath (Join-Path $evidenceDir 'news.json') -Force
    $w = Get-Context 'writer'
    Assert-True ($w.evidence.status -eq 'MISSING' -and $w.evidence.collector_status -eq 'FAIL') 'missing core file is MISSING and reports collector_status'

    # ------------------------------------------------------------------
    Write-Output '=== Case 5b: news floor comes from config (count_min / allow_fewer_if_unverified), not from code ==='
    $floor = [int]$config.news.count_min
    Assert-True ($floor -ge 1 -and $floor -lt [int]$config.news.count_target) "canonical config must define a non-zero floor below the target (count_min=$floor)"
    $urls = @(1..([int]$config.news.count_target) | ForEach-Object { "https://www.reuters.com/world/item-$_-2026-10-06/" })
    Write-Evidence -News @($urls | Select-Object -First ($floor - 1) | ForEach-Object { New-NewsItem $_ })
    $w = Get-Context 'writer'
    Assert-True ($w.evidence.status -eq 'UNUSABLE' -and (@($w.evidence.issues | ForEach-Object { $_.code }) -contains 'NEWS_BELOW_MIN')) "floor-1 items must be NEWS_BELOW_MIN/UNUSABLE (got $($w.evidence.status))"
    Assert-True ($w.evidence.counts.news_floor -eq $floor -and $w.evidence.counts.news_target -eq [int]$config.news.count_target) 'counts report the config floor and target'
    Write-Evidence -News @($urls | Select-Object -First $floor | ForEach-Object { New-NewsItem $_ })
    $w = Get-Context 'writer'
    Assert-True ($w.evidence.status -eq 'OK' -and (@($w.evidence.notes) -join ' ') -match 'degraded') "exactly the floor is a legitimate degraded brief: OK + note (got $($w.evidence.status))"
    Write-Evidence -News @($urls | ForEach-Object { New-NewsItem $_ })
    $w = Get-Context 'writer'
    Assert-True ($w.evidence.status -eq 'OK' -and -not ((@($w.evidence.notes) -join ' ') -match 'degraded')) 'count_target items: OK without a degraded note'
    $strictCount = Join-Path $tmp 'no-fewer.json'
    $nf = Get-Content -LiteralPath $canonicalConfig -Raw -Encoding UTF8 | ConvertFrom-Json
    $nf.news.allow_fewer_if_unverified = $false
    Write-JsonFile $strictCount $nf
    Write-Evidence -News @($urls | Select-Object -First $floor | ForEach-Object { New-NewsItem $_ })
    $r = Invoke-Script $contextScript @('-Stage', 'writer', '-Date', $date, '-ConfigPath', $strictCount)
    Assert-True (($r.Text | ConvertFrom-Json).evidence.status -eq 'UNUSABLE') 'allow_fewer_if_unverified=false makes count_target the floor'
    $zeroMin = Join-Path $tmp 'zero-min.json'
    $zm = Get-Content -LiteralPath $canonicalConfig -Raw -Encoding UTF8 | ConvertFrom-Json
    $zm.news.count_min = 0
    Write-JsonFile $zeroMin $zm
    $r = Invoke-Script (Join-Path $repoRoot 'scripts/validate-config.ps1') @('-ConfigPath', $zeroMin, '-Kind', 'daily-brief.config.json')
    Assert-True ($r.ExitCode -ne 0 -and $r.Text -match 'news-count-min') "config rules must reject news.count_min=0: $($r.Text)"

    Write-Output '=== Case 5c: every required field the Writer relies on is checked (missing => not OK) ==='
    $drFull = [ordered]@{ title = '推荐'; source_name = 'Pew'; url = 'https://www.pewresearch.org/short-reads/2026/10/05/today/'; published_at = '2026-10-05'; article_type = '调查'; reason = '理由'; use_case = '学习'; verified = 'YES' }
    Write-Evidence -News @($urls | ForEach-Object { New-NewsItem $_ }) -DeepReading $drFull
    Assert-True ((Get-Context 'writer').evidence.status -eq 'OK') 'complete weather + news + Deep Reading evidence is OK'
    foreach ($field in @('weather', 'high_temp', 'low_temp', 'precipitation', 'warning', 'umbrella_advice')) {
        Write-Evidence -News @($urls | ForEach-Object { New-NewsItem $_ }) -DeepReading $drFull
        $wf = Join-Path $evidenceDir 'weather.json'
        $wj = Get-Content -LiteralPath $wf -Raw -Encoding UTF8 | ConvertFrom-Json
        $wj.locations[0].PSObject.Properties.Remove($field)
        Write-JsonFile $wf $wj
        $w = Get-Context 'writer'
        Assert-True ($w.evidence.status -ne 'OK' -and (@($w.evidence.issues | Where-Object { $_.code -eq 'WEATHER_FIELD_MISSING' -and $_.detail -eq $field }).Count -eq 1)) "weather without '$field' must not be OK (got $($w.evidence.status))"
    }
    foreach ($field in @('name', 'url', 'supporting_fact')) {
        Write-Evidence -News @($urls | ForEach-Object { New-NewsItem $_ }) -DeepReading $drFull
        $wf = Join-Path $evidenceDir 'weather.json'
        $wj = Get-Content -LiteralPath $wf -Raw -Encoding UTF8 | ConvertFrom-Json
        $wj.locations[0].sources[0].PSObject.Properties.Remove($field)
        Write-JsonFile $wf $wj
        $w = Get-Context 'writer'
        Assert-True ($w.evidence.status -ne 'OK' -and (@($w.evidence.issues | Where-Object { $_.code -eq 'WEATHER_SOURCE_FIELD_MISSING' -and $_.detail -eq $field }).Count -eq 1)) "weather source without '$field' must not be OK (got $($w.evidence.status))"
    }
    foreach ($field in @('title', 'source_name', 'url', 'published_at', 'article_type', 'reason', 'use_case')) {
        $dr = [ordered]@{}; foreach ($k in $drFull.Keys) { if ($k -ne $field) { $dr[$k] = $drFull[$k] } }
        Write-Evidence -News @($urls | ForEach-Object { New-NewsItem $_ }) -DeepReading $dr
        $w = Get-Context 'writer'
        Assert-True ($w.evidence.status -ne 'OK' -and (@($w.evidence.issues | Where-Object { $_.code -eq 'DEEP_READING_FIELD_MISSING' -and $_.detail -eq $field }).Count -eq 1)) "Deep Reading without '$field' must not be OK (got $($w.evidence.status))"
    }

    Write-Output '=== Case 6: finalize Check — brief must carry every evidence item ==='
    $drItem = $drFull
    Write-Evidence -News @((New-NewsItem $nhk), (New-NewsItem $reuters)) -DeepReading $drItem
    Write-Brief -NewsUrls @($nhk)
    $r = Invoke-Script $finalizeScript @('-Date', $date) -Child
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'BRIEF_VS_EVIDENCE: FAIL' -and $r.Text -match [regex]::Escape($reuters)) "a dropped news item must fail Check and be named: $($r.Text)"
    Assert-True ($r.Text -match 'deep_reading\.item not in brief') 'a dropped Deep Reading item must fail Check'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $dataRoot 'status') "$date.json"))) 'Check never writes status'

    $drBlock = "- **推荐**`n  - 类型：调查`n  - 推荐理由：理由`n  - 适合用途：学习`n  - 来源：[Pew]($($drItem.url))"
    Write-Brief -NewsUrls @($nhk, $reuters) -DeepReadingBlock $drBlock
    $r = Invoke-Script $finalizeScript @('-Date', $date)
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'POST_WRITE_CHECK: PASS' -and $r.Text -match 'VALIDATOR: PASS' -and $r.Text -match 'BRIEF_VS_EVIDENCE: PASS') "complete brief must pass Check: $($r.Text)"

    Write-Output '=== Case 7: finalize Approve on failed Check approves nothing ==='
    Write-Brief -NewsUrls @($nhk) -DeepReadingBlock $drBlock
    $r = Invoke-Script $finalizeScript @('-Date', $date, '-Mode', 'Approve')
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'NOT_APPROVED') "Approve must refuse a failing brief: $($r.Text)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $dataRoot 'status') "$date.json")) -and -not (Test-Path -LiteralPath $mailMarker)) 'no status and no mail after a refused Approve'

    Write-Output '=== Case 7b: finalize refuses evidence below the news floor (defense in depth) ==='
    $few = @($urls | Select-Object -First ($floor - 1))
    Write-Evidence -News @($few | ForEach-Object { New-NewsItem $_ })
    Write-Brief -NewsUrls $few
    $r = Invoke-Script $finalizeScript @('-Date', $date, '-Mode', 'Approve')
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'below the floor' -and $r.Text -match 'NOT_APPROVED') "below-floor evidence must not be approved: $($r.Text)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path (Join-Path $dataRoot 'status') "$date.json"))) 'nothing approved below the floor'
    Write-Evidence -News @((New-NewsItem $nhk), (New-NewsItem $reuters)) -DeepReading $drItem

    Write-Output '=== Case 8: finalize Approve persists complete SENDABLE (with brief_path) and sends ==='
    Write-Brief -NewsUrls @($nhk, $reuters) -DeepReadingBlock $drBlock
    $r = Invoke-Script $finalizeScript @('-Date', $date, '-Mode', 'Approve')
    $statusFile = Join-Path (Join-Path $dataRoot 'status') "$date.json"
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'Email sent successfully') "Approve must send: $($r.Text)"
    $s = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($s.gate_status -eq 'SENDABLE' -and $s.delivery_allowed -eq $true -and $s.self_check_status -eq 'PASS' -and $s.validator_status -eq 'PASS' -and $s.writer_status -eq 'PASS') 'complete approval fields persisted'
    Assert-True ($s.brief_path -eq (Resolve-Path -LiteralPath $briefFile).Path) 'brief_path is the formal brief'
    Assert-True ($s.email_sent -eq $true) 'email_sent=true after send'
    Assert-True ((Test-Path -LiteralPath $mailMarker) -and ([IO.File]::ReadAllText($mailMarker) -match [regex]::Escape("--body-file|$((Resolve-Path -LiteralPath $briefFile).Path)"))) 'the mail tool receives the formal brief'

    Write-Output '=== Case 8b: news source concentration is a report-only warning (Check and Approve unchanged) ==='
    $jtUrls = @(1..3 | ForEach-Object { "https://www.japantimes.co.jp/news/2026/10/06/japan/item-$_/" })
    Write-Evidence -News @(@($jtUrls + $nhk) | ForEach-Object { New-NewsItem $_ }) -DeepReading $drItem
    Write-Brief -NewsUrls @($jtUrls + $nhk) -DeepReadingBlock $drBlock
    $r = Invoke-Script $finalizeScript @('-Date', $date)
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'VALIDATOR: PASS' -and $r.Text -match 'FINALIZE_CHECK: PASS') "a concentrated brief must still pass Check: $($r.Text)"
    Assert-True ($r.Text -match 'VALIDATOR_WARNING: NEWS_SOURCE_CONCENTRATION: Japan Times 3/4; non-blocking') "Check must show the concentration warning: $($r.Text)"
    Write-Brief -NewsUrls @($nhk, $reuters) -DeepReadingBlock $drBlock
    Write-Evidence -News @((New-NewsItem $nhk), (New-NewsItem $reuters)) -DeepReading $drItem
    Assert-True ((Invoke-Script $finalizeScript @('-Date', $date)).Text -notmatch 'VALIDATOR_WARNING') 'a varied brief has no concentration warning'
    Remove-Item -LiteralPath $statusFile, $mailMarker -Force
    Write-Evidence -News @(@($jtUrls + $nhk) | ForEach-Object { New-NewsItem $_ }) -DeepReading $drItem
    Write-Brief -NewsUrls @($jtUrls + $nhk) -DeepReadingBlock $drBlock
    $r = Invoke-Script $finalizeScript @('-Date', $date, '-Mode', 'Approve')
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'Email sent successfully') "the warning must not block approval or delivery: $($r.Text)"
    $s = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($s.gate_status -eq 'SENDABLE' -and $s.delivery_allowed -eq $true -and $s.email_sent -eq $true) 'the warning does not change the approval fields'
    Assert-True (-not ([IO.File]::ReadAllText($briefFile) -match 'NEWS_SOURCE_CONCENTRATION') -and -not ((@($s.PSObject.Properties | ForEach-Object { [string]$_.Value }) -join ' ') -match 'NEWS_SOURCE_CONCENTRATION')) 'the warning stays out of the brief (mail body) and the status'
    Write-Evidence -News @((New-NewsItem $nhk), (New-NewsItem $reuters)) -DeepReading $drItem
    Write-Brief -NewsUrls @($nhk, $reuters) -DeepReadingBlock $drBlock

    Write-Output '=== Case 9: delivery disabled by config is exit 3, approval kept ==='
    Remove-Item -LiteralPath $statusFile -Force
    Remove-Item -LiteralPath $mailMarker -Force
    $offConfig = Join-Path $tmp 'off.json'
    $oc = Get-Content -LiteralPath $canonicalConfig -Raw -Encoding UTF8 | ConvertFrom-Json
    $oc.send_if_ready.enabled = $false
    Write-JsonFile $offConfig $oc
    $r = Invoke-Script $finalizeScript @('-Date', $date, '-Mode', 'Approve', '-ConfigPath', $offConfig)
    Assert-True ($r.ExitCode -eq 3 -and $r.Text -match 'DELIVERY_DISABLED_BY_CONFIG') "disabled delivery must surface exit 3: $($r.Text)"
    $s = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($s.gate_status -eq 'SENDABLE' -and $s.email_sent -eq $false -and -not (Test-Path -LiteralPath $mailMarker)) 'approval kept, nothing sent'

    Write-Output '=== Case 10: runtime errors fail closed ==='
    $env:DAILY_BRIEF_RUNTIME_CONFIG = Join-Path $tmp 'missing-runtime.local.json'
    $r = Invoke-Script $contextScript @('-Stage', 'writer') -Child
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match '^RUNTIME_CONFIG_ERROR') "missing runtime must be RUNTIME_CONFIG_ERROR exit 2: $($r.Text)"
    $r = Invoke-Script $finalizeScript @('-Date', $date) -Child
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'RUNTIME_CONFIG_ERROR') "finalize must fail closed without runtime: $($r.Text)"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $runtimeConfig
    $r = Invoke-Script $contextScript @('-Stage', 'supervisor')
    Assert-True ($r.ExitCode -eq 2) 'unknown stage is rejected'

    Write-Output '=== Case 11: -RunId owns the temp directory and expires old runs ==='
    $env:TEMP = Join-Path $tmp 'temp'
    $runRoot = Join-Path $env:TEMP 'daily-brief'
    New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null
    $r = Invoke-Script $contextScript @('-Stage', 'collector', '-Date', $date)
    Assert-True ($r.ExitCode -eq 0 -and -not (Test-Path -LiteralPath $runRoot)) 'without -RunId nothing is created'
    Assert-True (-not ($r.Text | ConvertFrom-Json).paths.PSObject.Properties['tmp_dir']) 'without -RunId there is no tmp_dir'

    $old = [DateTime]::UtcNow.AddDays(-4)
    $outside = Join-Path $tmp 'outside'
    Write-Text (Join-Path $outside 'keep.txt') 'keep'
    foreach ($name in '20261001-collector-075000', '20261001-writer-080500', '20261002-writer-080500', 'my-notes') { Write-Text (Join-Path (Join-Path $runRoot $name) 'a.txt') 'x' }
    New-Item -ItemType Junction -Path (Join-Path $runRoot '20261001-collector-075000/link') -Target $outside | Out-Null
    New-Item -ItemType Junction -Path (Join-Path $runRoot '20261001-collector-075001') -Target $outside | Out-Null
    foreach ($name in '20261001-collector-075000', '20261001-writer-080500', 'my-notes') { [IO.Directory]::SetCreationTimeUtc((Join-Path $runRoot $name), $old) }
    [IO.Directory]::SetCreationTimeUtc($outside, $old)
    $locked = [IO.File]::Open((Join-Path $runRoot '20261001-writer-080500/a.txt'), 'Open', 'Read', 'None')
    try { $r = Invoke-Script $contextScript @('-Stage', 'collector', '-Date', $date, '-RunId', '20261006-collector-075000') -Child }
    finally { $locked.Dispose() }
    $runDir = Join-Path $runRoot '20261006-collector-075000'
    Assert-True ($r.ExitCode -eq 0) "a failed cleanup must not block the stage: $($r.Text)"
    $c = Get-Content -LiteralPath (Join-Path $runDir 'ctx.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($c.paths.tmp_dir -eq $runDir -and $c.date -eq $date) 'ctx.json is in the run directory and names it'
    Assert-True (@($c.warnings | Where-Object { $_ -match '^TEMP_CLEANUP: .*20261001-writer-080500' }).Count -eq 1) 'a failed cleanup is reported as a warning'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $runRoot '20261001-collector-075000'))) 'an expired run is removed'
    Assert-True (Test-Path -LiteralPath (Join-Path $runRoot '20261002-writer-080500')) 'age is the creation time, not the date in the name'
    Assert-True (Test-Path -LiteralPath (Join-Path $runRoot 'my-notes')) 'names that are not run ids are kept'
    Assert-True (Test-Path -LiteralPath (Join-Path $outside 'keep.txt')) 'links are never followed'
    Assert-True (Test-Path -LiteralPath (Join-Path $runRoot '20261001-collector-075001')) 'a linked run directory is skipped'

    # Expired links: reading or setting a junction's creation time follows it,
    # so expire everything instead (KeepDays 0) and call the function directly.
    . (Join-Path $repoRoot 'scripts/lib/stage-context.ps1')
    Start-Sleep -Milliseconds 50
    Clear-DailyBriefExpiredRuns -RunDir (New-DailyBriefRunTempDir -RunId '20261006-writer-080501' -Stage writer) -KeepDays 0 | Out-Null
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $runRoot '20261002-writer-080500'))) 'KeepDays 0 expires every ordinary run'
    Assert-True (Test-Path -LiteralPath (Join-Path $runRoot '20261001-collector-075001')) 'an expired linked run directory is still skipped'
    Assert-True (Test-Path -LiteralPath (Join-Path $runRoot '20261006-writer-080501')) 'the current run is never expired'
    Assert-True (Test-Path -LiteralPath (Join-Path $outside 'keep.txt')) 'expiring never reaches a link target'

    Write-Text (Join-Path $runDir 'ctx.json') '{"stale":true}'
    $r = Invoke-Script $contextScript @('-Stage', 'collector', '-Date', $date, '-RunId', '20261006-collector-075000')
    $c = Get-Content -LiteralPath (Join-Path $runDir 'ctx.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($r.ExitCode -eq 0 -and $c.date -eq $date -and -not $c.PSObject.Properties['stale']) 'a reused run id replaces the old ctx.json'
    Assert-True (@(Get-ChildItem -LiteralPath $runDir -Filter '*.part').Count -eq 0) 'no partial file is left'
    $r = Invoke-Script $contextScript @('-Stage', 'collector', '-Date', 'bad', '-RunId', '20261006-collector-075000')
    Assert-True ($r.ExitCode -eq 2 -and -not (Test-Path -LiteralPath (Join-Path $runDir 'ctx.json'))) 'a failed call leaves no earlier ctx.json to misread'

    Write-Text (Join-Path $runDir 'ctx.json') '{"stale":true}'
    $env:DAILY_BRIEF_RUNTIME_CONFIG = Join-Path $tmp 'missing-runtime.local.json'
    $r = Invoke-Script $contextScript @('-Stage', 'collector', '-Date', $date, '-RunId', '20261006-collector-075000')
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $runtimeConfig
    Assert-True ($r.ExitCode -eq 2 -and -not (Test-Path -LiteralPath (Join-Path $runDir 'ctx.json'))) 'a broken runtime config leaves no earlier ctx.json either'

    # Overlaps are judged by real paths and stop before anything is removed.
    $overlapRun = New-DailyBriefRunTempDir -RunId '20261006-writer-080502' -Stage writer
    $victim = Join-Path $runRoot '20261003-writer-080500/data'
    Write-Text (Join-Path $victim 'keep.txt') 'keep'
    $alias = Join-Path $tmp 'data-alias'
    New-Item -ItemType Junction -Path $alias -Target $victim | Out-Null
    $tempAlias = Join-Path $tmp 'temp-alias'
    New-Item -ItemType Junction -Path $tempAlias -Target $env:TEMP | Out-Null
    $aliasRun = Join-Path $tempAlias 'daily-brief/20261006-writer-080502'
    foreach ($case in @(
            @{ Name = 'data below the run root'; Run = $overlapRun; Root = $victim },
            @{ Name = 'data reached through a link'; Run = $overlapRun; Root = $alias },
            @{ Name = 'data below a link, not created yet'; Run = $overlapRun; Root = (Join-Path $alias 'later/evidence') },
            @{ Name = 'TEMP reached through a link'; Run = $aliasRun; Root = $victim })) {
        $threw = $false
        try { Clear-DailyBriefExpiredRuns -RunDir $case.Run -ProtectedRoots @($case.Root) -KeepDays 0 | Out-Null } catch { $threw = $_.Exception.Message -match 'must not contain each other' }
        Assert-True ($threw -and (Test-Path -LiteralPath (Join-Path $victim 'keep.txt'))) "$($case.Name) is rejected before cleanup"
    }
    foreach ($bad in '..', '20261006-writer-075000', '20261006-collector-075000/../../x', 'x') {
        $r = Invoke-Script $contextScript @('-Stage', 'collector', '-Date', $date, '-RunId', $bad)
        Assert-True ($r.ExitCode -eq 2 -and $r.Text -match '^RUNTIME_CONFIG_ERROR: .*invalid -RunId|invalid -RunId') "run id '$bad' is rejected"
    }
    $r = Invoke-Script $contextScript @('-Stage', 'collector', '-RunId', '20261006-collector-075002', '-OutFile', (Join-Path $tmp 'both.json'))
    Assert-True ($r.ExitCode -eq 2) '-RunId and -OutFile together are rejected'
    foreach ($badTemp in 'relative', (Join-Path $tmp 'no-such-dir'), (Join-Path $dataRoot 'evidence')) {
        $env:TEMP = $badTemp
        $r = Invoke-Script $contextScript @('-Stage', 'writer', '-Date', $date, '-RunId', '20261006-writer-080500')
        Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'TEMP') "TEMP '$badTemp' is rejected"
    }
}
finally {
    $env:TEMP = $previousTemp
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $previousRuntimeEnv
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) { Write-Output "FAIL ($($failures.Count))"; exit 1 }
Write-Output 'PASS'
exit 0

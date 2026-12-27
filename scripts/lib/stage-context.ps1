#Requires -Version 7.0
<#
  Deterministic stage context for the daily Collector and Writer/Sender.

  The production agent should spend its attention on research and writing,
  not on deriving dates, paths, config subsets, dedupe windows or evidence
  structure. This library computes those once, from the canonical config and
  the machine-local runtime contract, so prompts only consume the result.

  Nothing here is a second source of truth: every value is read from
  <config_root>/daily-brief.config.json, runtime.local.json (via
  runtime-paths.ps1) or the day's evidence files at call time. Key names in the config
  projection are the canonical config key names.
#>

. (Join-Path $PSScriptRoot 'runtime-paths.ps1')

$script:DailyBriefStageContextStages = @('collector', 'writer')
$script:DailyBriefEvidenceCoreFiles = @('weather.json', 'news.json', 'deep_reading.json', 'sources.json')
$script:DailyBriefWeekdays = @('星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六')

function Get-DailyBriefTimeZone {
    param($Config)
    foreach ($id in @([string]$Config.timezone, [string]$Config.validator_timezone_id)) {
        if ([string]::IsNullOrWhiteSpace($id)) { continue }
        try { return [System.TimeZoneInfo]::FindSystemTimeZoneById($id) } catch { }
    }
    throw (New-DailyBriefRuntimeError "config timezone '$($Config.timezone)' / validator_timezone_id '$($Config.validator_timezone_id)' cannot be resolved on this machine.")
}

function Get-DailyBriefWeekday {
    param([datetime]$Date)
    return $script:DailyBriefWeekdays[[int]$Date.DayOfWeek]
}

function Get-DailyBriefBriefFilePath {
    <# Same layout as recover-daily-brief.ps1: <output root>/yyyy-MM/<date>-早间简报.md #>
    param([string]$OutputRoot, [string]$Date)
    return Join-Path (Join-Path $OutputRoot $Date.Substring(0, 7)) "$Date-早间简报.md"
}

function Get-DailyBriefReader {
    <#
      A short, non-sensitive reader brief derived from existing settings:
      who the brief is for (profile), where they are (self location), which
      regions and topics matter to them. Used by the agent only as context
      for selection tie-breaks and explanation angles, never as a filter.
    #>
    param($Config)
    $locations = @($Config.weather.locations)
    $self = @($locations | Where-Object { $_.role -eq 'self' }) | Select-Object -First 1
    if ($null -eq $self -and $locations.Count -gt 0) { $self = $locations[0] }
    $others = @($locations | Where-Object { $_ -ne $self } | ForEach-Object { [string]$_.display_area })
    $interests = @($Config.deep_reading.selection_priority | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    if ($interests.Count -eq 0) { $interests = @($Config.deep_reading.topic_queries | ForEach-Object { [string]$_.topic }) }
    return [ordered]@{
        profile         = [string]$Config.profile.display_name
        home_area       = if ($self) { [string]$self.display_area } else { '' }
        other_areas     = $others
        region_priority = @($Config.news.region_order)
        interests       = $interests
    }
}

function Get-DailyBriefTimeBudget {
    <#
      Resolve time_budget.active_profile to concrete cutoffs or null. null
      means no time limit: no stage may infer one from `enabled`, a late
      schedule or rescue.
    #>
    param($Config)
    $active = [string]$Config.time_budget.active_profile
    $profile = $null
    if ($active -and $Config.time_budget.profiles -and $Config.time_budget.profiles.PSObject.Properties[$active]) {
        $profile = $Config.time_budget.profiles.$active
    }
    $cutoffs = $null
    if ($profile -and $profile.enabled -ne $false -and $profile.after_weather_news) {
        $a = $profile.after_weather_news
        $noNew = $a.no_new_deep_reading_search_after_seconds
        $skip = $a.skip_deep_reading_after_seconds
        if (($noNew -is [ValueType]) -and ($skip -is [ValueType])) {
            $cutoffs = [ordered]@{
                no_new_deep_reading_search_after_seconds = $noNew
                skip_deep_reading_after_seconds          = $skip
            }
        }
    }
    return [ordered]@{ active_profile = $active; cutoffs = $cutoffs }
}

function Select-DailyBriefKeys {
    param($Object, [string[]]$Keys)
    $out = [ordered]@{}
    if ($null -eq $Object) { return $out }
    foreach ($k in $Keys) {
        if ($Object.PSObject.Properties[$k]) { $out[$k] = $Object.$k }
    }
    return $out
}

function Get-DailyBriefStageConfig {
    <# The config subset a stage needs. Key names equal canonical config keys. #>
    param($Config, [string]$Stage)
    switch ($Stage) {
        'collector' {
            return [ordered]@{
                weather      = Select-DailyBriefKeys $Config.weather @('locations', 'require_warning_check', 'required_fields')
                news         = $Config.news
                deep_reading = $Config.deep_reading
                throttle     = $Config.throttle
            }
        }
        'writer' {
            $pipeline = [ordered]@{ mode = [string]$Config.writer_pipeline.mode }
            if ($pipeline.mode -eq 'pipeline') { $pipeline = $Config.writer_pipeline }
            return [ordered]@{
                weather         = [ordered]@{
                    locations = @($Config.weather.locations | ForEach-Object { [ordered]@{ display_area = $_.display_area; role = $_.role } })
                }
                news            = Select-DailyBriefKeys $Config.news @('count_target', 'count_max')
                deep_reading    = Select-DailyBriefKeys $Config.deep_reading @('enabled')
                writer_pipeline = $pipeline
                send_if_ready   = Select-DailyBriefKeys $Config.send_if_ready @('enabled')
            }
        }
    }
}

function Get-DailyBriefRecentDeepReading {
    <#
      Deep Reading items recommended in [Date - dedupe_days, Date). Union of
      the knowledge index (appended weekly, so it lags) and the briefs
      themselves (output root, and archive root for months already
      archived), so the most recent days are never missed.
    #>
    param($Runtime, $Config, [string]$Date)
    $days = 0
    if ($Config.deep_reading.dedupe_days -is [ValueType]) { $days = [int]$Config.deep_reading.dedupe_days }
    $today = [datetime]::ParseExact($Date, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $from = $today.AddDays(-$days).ToString('yyyy-MM-dd')
    $items = [ordered]@{}
    $sources = New-Object System.Collections.Generic.List[string]

    $index = $Runtime.knowledge.deep_reading_index
    if ($days -gt 0 -and (Test-Path -LiteralPath $index -PathType Leaf)) {
        $sources.Add('knowledge_index')
        foreach ($line in [IO.File]::ReadAllLines($index)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try { $rec = $line | ConvertFrom-Json } catch { continue }
            $d = [string]$rec.date; $u = [string]$rec.url
            if (-not $u -or $d -lt $from -or $d -ge $Date) { continue }
            if (-not $items.Contains($u)) { $items[$u] = [ordered]@{ date = $d; title = [string]$rec.title; url = $u } }
        }
    }

    $scanned = $false
    for ($i = 1; $i -le $days; $i++) {
        $d = $today.AddDays(-$i).ToString('yyyy-MM-dd')
        foreach ($root in @($Runtime.output.root, $Runtime.output.archive_root)) {
            $brief = Get-DailyBriefBriefFilePath -OutputRoot $root -Date $d
            if (-not (Test-Path -LiteralPath $brief -PathType Leaf)) { continue }
            $scanned = $true
            $text = [IO.File]::ReadAllText($brief)
            $m = [regex]::Match($text, '(?ms)^## 📖 今日值得读\s*\n(?<body>.*?)(?=^##\s|\z)')
            if (-not $m.Success) { continue }
            $body = $m.Groups['body'].Value
            $title = ''
            $t = [regex]::Match($body, '\*\*(?<t>[^*\r\n]+)\*\*')
            if ($t.Success) { $title = $t.Groups['t'].Value.Trim() }
            foreach ($link in [regex]::Matches($body, '\]\((?<u>https?://[^)\s]+)\)')) {
                $u = $link.Groups['u'].Value
                if (-not $items.Contains($u)) { $items[$u] = [ordered]@{ date = $d; title = $title; url = $u } }
            }
            break
        }
    }
    if ($scanned) { $sources.Add('recent_briefs') }

    return [ordered]@{
        window_days = $days
        from        = $from
        sources     = @($sources)
        items       = @($items.Values | Sort-Object { $_.date } -Descending)
    }
}

function Get-DailyBriefNewsFloor {
    <#
      The fewest verified news items a sendable brief may carry, from config:
      news.count_min when news.allow_fewer_if_unverified is true, otherwise
      news.count_target. Between the floor and news.count_target the brief is
      a legitimate but degraded result; below the floor it is not sendable.
    #>
    param($Config)
    $n = $Config.news
    $target = $n.count_target
    $floor = if ($n.allow_fewer_if_unverified -eq $false) { $target } else { $n.count_min }
    if (-not ($floor -is [ValueType]) -or -not ($target -is [ValueType]) -or [int]$floor -lt 1) {
        throw (New-DailyBriefRuntimeError "config news.count_min / news.count_target / news.allow_fewer_if_unverified do not define a news floor of at least 1; run scripts/validate-config.ps1.")
    }
    return [pscustomobject]@{ Floor = [int]$floor; Target = [int]$target }
}

function Test-DailyBriefArticleUrl {
    <#
      Structural URL check only: absolute http(s), not a bare site root, not a
      search-results page. It never judges whether a domain is trustworthy;
      that judgement belongs to the Collector.
    #>
    param([string]$Url)
    $uri = $null
    if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri)) { return 'NOT_ABSOLUTE_URL' }
    if ($uri.Scheme -notin @('http', 'https')) { return 'NOT_HTTP_URL' }
    if ([string]::IsNullOrEmpty($uri.AbsolutePath.Trim('/')) -and [string]::IsNullOrEmpty($uri.Query)) { return 'SITE_ROOT_URL' }
    $searchHost = $uri.Host -match '(^|\.)(google|bing|baidu|duckduckgo|yahoo)\.[a-z.]+$' -and $uri.AbsolutePath -match '^/(search|s|web)?/?$'
    if ($searchHost -or $uri.AbsolutePath -match '(^|/)search/?$' -or $uri.Query -match '(^|[?&])(q|query|keyword|wd)=') { return 'SEARCH_PAGE_URL' }
    return $null
}

function Test-DailyBriefEvidence {
    <#
      Deterministic Stage 1 -> Stage 2 handoff check. Replaces the Writer's
      former LLM "health check": evidence that passes is trusted as verified.

      status:
        OK       - write from evidence as is
        ANOMALY  - item-level problems listed in issues[]; bounded repair
        UNUSABLE - a whole section is missing/invalid, or fewer news items
                   than the config floor; escalate (Stage 3)
        MISSING  - evidence not (yet) written; readiness wait / BLOCKED
      notes[] are informational and never trigger repair.
    #>
    param($Runtime, $Config, [string]$Date)
    $dir = Join-Path $Runtime.evidence.root $Date
    $issues = New-Object System.Collections.Generic.List[object]
    $notes = New-Object System.Collections.Generic.List[string]
    $unusable = $false
    function Add-Issue([string]$Code, [string]$Target, [string]$Detail, [switch]$Fatal) {
        $issues.Add([ordered]@{ code = $Code; target = $Target; detail = $Detail }) | Out-Null
        if ($Fatal) { Set-Variable -Name unusable -Value $true -Scope 1 }
    }

    $result = [ordered]@{ dir = $dir; status = 'OK'; counts = [ordered]@{ news = 0; news_floor = $null; news_target = $null; deep_reading = 0 }; collector_status = $null; issues = $issues; notes = $notes }

    $missing = @($script:DailyBriefEvidenceCoreFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $dir $_) -PathType Leaf) })
    if ($missing.Count -gt 0) {
        foreach ($f in $missing) { $issues.Add([ordered]@{ code = 'FILE_MISSING'; target = $f; detail = '' }) | Out-Null }
        $result.status = 'MISSING'
        $statusFile = Join-Path $dir 'collector-status.json'
        if (Test-Path -LiteralPath $statusFile -PathType Leaf) {
            try { $result.collector_status = [string]((Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json).collector_status) } catch { }
        }
        return $result
    }

    $data = @{}
    foreach ($f in $script:DailyBriefEvidenceCoreFiles) {
        try { $data[$f] = Get-Content -LiteralPath (Join-Path $dir $f) -Raw -Encoding UTF8 | ConvertFrom-Json }
        catch { Add-Issue 'PARSE_ERROR' $f $_.Exception.Message -Fatal; $data[$f] = $null }
    }
    $statusFile = Join-Path $dir 'collector-status.json'
    if (Test-Path -LiteralPath $statusFile -PathType Leaf) {
        try {
            $cs = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
            $result.collector_status = [string]$cs.collector_status
            if ($cs.collector_status -eq 'FAIL') { Add-Issue 'COLLECTOR_FAILED' 'collector-status.json' 'collector_status=FAIL' -Fatal }
            if ($cs.degraded_mode -eq $true) { $notes.Add('collector ran in degraded (rate-limited) mode') }
        }
        catch { $notes.Add('collector-status.json is not valid JSON') }
    }
    else { $notes.Add('collector-status.json not written (core evidence present)') }

    foreach ($f in @('weather.json', 'news.json', 'deep_reading.json')) {
        if ($null -ne $data[$f] -and [string]$data[$f].date -ne $Date) {
            Add-Issue 'DATE_MISMATCH' $f "date='$($data[$f].date)' expected '$Date'" -Fatal
        }
    }

    # Weather: one block per configured location, in order.
    $w = $data['weather.json']
    if ($null -ne $w) {
        $wl = @($w.locations)
        $expected = @($Config.weather.locations | ForEach-Object { [string]$_.display_area })
        if ($wl.Count -eq 0) { Add-Issue 'WEATHER_EMPTY' 'weather.json' 'no locations' -Fatal }
        else {
            $actual = @($wl | ForEach-Object { [string]$_.display_area })
            if (($actual -join '|') -ne ($expected -join '|')) {
                Add-Issue 'WEATHER_LOCATIONS_MISMATCH' 'weather.json' "got [$($actual -join ', ')] expected [$($expected -join ', ')]"
            }
            for ($i = 0; $i -lt $wl.Count; $i++) {
                $loc = $wl[$i]
                foreach ($k in @('weather', 'high_temp', 'low_temp', 'precipitation', 'warning', 'umbrella_advice')) {
                    if ($null -eq $loc.$k -or [string]::IsNullOrWhiteSpace([string]$loc.$k)) { Add-Issue 'WEATHER_FIELD_MISSING' "weather.locations[$i]" $k }
                }
                $src = @($loc.sources | Where-Object { $null -ne $_ })
                if ($src.Count -eq 0) { Add-Issue 'WEATHER_SOURCE_MISSING' "weather.locations[$i]" 'sources' }
                for ($j = 0; $j -lt $src.Count; $j++) {
                    foreach ($k in @('name', 'url', 'supporting_fact')) {
                        if ([string]::IsNullOrWhiteSpace([string]$src[$j].$k)) { Add-Issue 'WEATHER_SOURCE_FIELD_MISSING' "weather.locations[$i].sources[$j]" $k }
                    }
                }
            }
        }
    }

    # News: enough items (config floor), every item complete, verified, a
    # concrete article URL, no duplicate URL.
    $n = $data['news.json']
    $newsFloor = Get-DailyBriefNewsFloor $Config
    $result.counts.news_floor = $newsFloor.Floor
    $result.counts.news_target = $newsFloor.Target
    if ($null -ne $n) {
        $items = @($n.items | Where-Object { $null -ne $_ })
        $result.counts.news = $items.Count
        if ($items.Count -lt $newsFloor.Floor) {
            Add-Issue 'NEWS_BELOW_MIN' 'news.json' "$($items.Count) verified items, floor $($newsFloor.Floor) (news.count_min / news.allow_fewer_if_unverified)" -Fatal
        }
        $seen = @{}
        for ($i = 0; $i -lt $items.Count; $i++) {
            $it = $items[$i]
            foreach ($k in @('title', 'summary', 'source_name', 'url', 'published_at', 'region', 'supporting_fact')) {
                if ([string]::IsNullOrWhiteSpace([string]$it.$k)) { Add-Issue 'NEWS_FIELD_MISSING' "news.items[$i]" $k }
            }
            if ([string]$it.verified -ne 'YES') { Add-Issue 'NEWS_NOT_VERIFIED' "news.items[$i]" "verified='$($it.verified)'" }
            $u = [string]$it.url
            if ($u) {
                $bad = Test-DailyBriefArticleUrl $u
                if ($bad) { Add-Issue "NEWS_$bad" "news.items[$i]" $u }
                if ($seen.ContainsKey($u)) { Add-Issue 'NEWS_DUPLICATE_URL' "news.items[$i]" "same url as news.items[$($seen[$u])]" } else { $seen[$u] = $i }
            }
        }
        if ($items.Count -ge $newsFloor.Floor -and $items.Count -lt $newsFloor.Target) {
            $notes.Add("news below count_target (degraded, still sendable): $($items.Count) of $($newsFloor.Target)")
        }
    }

    # Deep Reading: null is a normal outcome; a present item must be complete.
    $dr = $data['deep_reading.json']
    if ($null -ne $dr -and $null -ne $dr.item) {
        $result.counts.deep_reading = 1
        if ($Config.deep_reading.enabled -eq $false) { $notes.Add('deep_reading.enabled=false but an item is present; it will not be rendered') }
        foreach ($k in @('title', 'source_name', 'url', 'published_at', 'article_type', 'reason', 'use_case')) {
            if ([string]::IsNullOrWhiteSpace([string]$dr.item.$k)) { Add-Issue 'DEEP_READING_FIELD_MISSING' 'deep_reading.item' $k }
        }
        if ([string]$dr.item.verified -ne 'YES') { Add-Issue 'DEEP_READING_NOT_VERIFIED' 'deep_reading.item' "verified='$($dr.item.verified)'" }
        if ($dr.item.url) {
            $bad = Test-DailyBriefArticleUrl ([string]$dr.item.url)
            if ($bad) { Add-Issue "DEEP_READING_$bad" 'deep_reading.item' ([string]$dr.item.url) }
        }
    }

    if ($unusable) { $result.status = 'UNUSABLE' }
    elseif ($issues.Count -gt 0) { $result.status = 'ANOMALY' }
    return $result
}

function Get-DailyBriefRealPath {
    # Full path with every directory link (junction or symlink) on the way
    # resolved. Parts that do not exist yet are kept as written.
    param([string]$Path, [int]$Depth = 0)
    if ($Depth -gt 16) { throw "too many nested links in '$Path'." }
    $full = [IO.Path]::GetFullPath($Path)
    $current = [IO.Path]::GetPathRoot($full)
    $parts = @($full.Substring($current.Length).Split([IO.Path]::DirectorySeparatorChar, [StringSplitOptions]::RemoveEmptyEntries))
    for ($i = 0; $i -lt $parts.Count; $i++) {
        $next = Join-Path $current $parts[$i]
        $item = Get-Item -LiteralPath $next -Force -ErrorAction Ignore
        if ($item -and $item.LinkType -in 'Junction', 'SymbolicLink') {
            $target = @($item.Target)[0]
            if ([string]::IsNullOrWhiteSpace($target)) { throw "cannot resolve the link '$next'." }
            if (-not [IO.Path]::IsPathFullyQualified($target)) { $target = Join-Path $current $target }
            $rest = @($parts | Select-Object -Skip ($i + 1))
            return Get-DailyBriefRealPath -Path (@($target) + $rest -join [IO.Path]::DirectorySeparatorChar) -Depth ($Depth + 1)
        }
        $current = $next
    }
    return [IO.Path]::TrimEndingDirectorySeparator($current)
}

function New-DailyBriefRunTempDir {
    <#
    .SYNOPSIS
      Create <TEMP>/daily-brief/<RunId>/ for one stage call, drop an earlier
      ctx.json in it, and return the path. Needs no runtime config, so an
      earlier result is gone even when the config turns out to be broken.
    #>
    param([string]$RunId, [string]$Stage)
    if ($Stage -notin $script:DailyBriefStageContextStages -or $RunId -cnotmatch "^\d{8}-$Stage-\d{6}\z") {
        throw (New-DailyBriefRuntimeError "invalid -RunId '$RunId' (expected <yyyyMMdd>-<stage>-<HHmmss> for stage '$Stage').")
    }
    $temp = $env:TEMP
    if ([string]::IsNullOrWhiteSpace($temp) -or -not [IO.Path]::IsPathFullyQualified($temp) -or -not (Test-Path -LiteralPath $temp -PathType Container)) {
        throw (New-DailyBriefRuntimeError "TEMP is not an existing absolute directory: '$temp'.")
    }
    $root = [IO.Path]::GetFullPath((Join-Path $temp 'daily-brief'))
    $path = Join-Path $root $RunId
    try {
        foreach ($d in $root, $path) {
            if ([IO.Directory]::CreateDirectory($d).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "'$d' is a link." }
        }
        # A reused run id must never leave an earlier ctx.json to be read as
        # this call's result: the agent may not see the exit code.
        $stale = Join-Path $path 'ctx.json'
        if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force -ErrorAction Stop }
    }
    catch { throw (New-DailyBriefRuntimeError "cannot create the run temp directory: $($_.Exception.Message)") }
    return $path
}

function Clear-DailyBriefExpiredRuns {
    <#
    .SYNOPSIS
      Remove run directories older than KeepDays next to RunDir. Returns
      cleanup warnings; throws RUNTIME_CONFIG_ERROR, before removing anything,
      when the run root and a protected root contain each other.
    .DESCRIPTION
      Real paths are compared, so a link in TEMP or in a data path cannot hide
      an overlap. Only direct children named like run ids are removed. Links
      are skipped, and a link inside a run directory is removed without
      touching its target (tests/test-stage-context.ps1).
    #>
    param([string]$RunDir, [string[]]$ProtectedRoots = @(), [int]$KeepDays = 3)
    $root = Split-Path -Parent $RunDir
    $sep = [IO.Path]::DirectorySeparatorChar
    foreach ($p in $ProtectedRoots | Where-Object { $_ }) {
        try { $a = (Get-DailyBriefRealPath $root) + $sep; $b = (Get-DailyBriefRealPath $p) + $sep }
        catch { throw (New-DailyBriefRuntimeError "cannot compare TEMP with '$p': $($_.Exception.Message)") }
        if ($a.StartsWith($b, [StringComparison]::OrdinalIgnoreCase) -or $b.StartsWith($a, [StringComparison]::OrdinalIgnoreCase)) {
            throw (New-DailyBriefRuntimeError "TEMP run directories and '$p' must not contain each other.")
        }
    }
    $warnings = [System.Collections.Generic.List[string]]::new()
    $cutoff = [DateTime]::UtcNow.AddDays(-$KeepDays)
    try {
        foreach ($dir in [IO.DirectoryInfo]::new($root).GetDirectories()) {
            if ($dir.FullName -eq $RunDir -or $dir.Name -cnotmatch '^\d{8}-(collector|writer)-\d{6}\z' -or
                ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $dir.CreationTimeUtc -ge $cutoff) { continue }
            try { Remove-Item -LiteralPath $dir.FullName -Recurse -Force -ErrorAction Stop }
            catch { $warnings.Add("TEMP_CLEANUP: could not remove '$($dir.Name)': $($_.Exception.Message)") }
        }
    }
    catch { $warnings.Add("TEMP_CLEANUP: $($_.Exception.Message)") }
    return $warnings.ToArray()
}

function Resolve-DailyBriefStageContext {
    <#
    .SYNOPSIS
      Everything a daily stage needs from this machine and today's settings,
      or throw RUNTIME_CONFIG_ERROR.
    #>
    param(
        [string]$Stage,
        [string]$Date,
        [string]$ConfigPath
    )
    if ($Stage -notin $script:DailyBriefStageContextStages) {
        throw (New-DailyBriefRuntimeError "unknown stage '$Stage' for stage context (allowed: $($script:DailyBriefStageContextStages -join ', ')).")
    }
    $runtime = Resolve-DailyBriefRuntime -Stage $Stage
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = $runtime.config.brief }
    try { $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { throw (New-DailyBriefRuntimeError "cannot read config '$ConfigPath': $($_.Exception.Message)") }

    $tz = Get-DailyBriefTimeZone $config
    $now = [System.TimeZoneInfo]::ConvertTimeFromUtc([DateTime]::UtcNow, $tz)
    if ([string]::IsNullOrWhiteSpace($Date)) { $Date = $now.ToString('yyyy-MM-dd') }
    elseif ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') { throw (New-DailyBriefRuntimeError "invalid -Date '$Date' (expected yyyy-MM-dd).") }
    $day = [datetime]::ParseExact($Date, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $offset = $tz.GetUtcOffset($now)

    $context = [ordered]@{
        schema         = 'daily-brief/stage-context@1'
        stage          = $Stage
        date           = $Date
        weekday        = Get-DailyBriefWeekday $day
        timezone       = [string]$config.timezone
        run_started_at = ([DateTimeOffset]::new($now, $offset)).ToString('yyyy-MM-ddTHH:mm:sszzz')
        reader         = Get-DailyBriefReader $config
        paths          = [ordered]@{
            evidence_dir  = Join-Path $runtime.evidence.root $Date
            brief_file    = Get-DailyBriefBriefFilePath -OutputRoot $runtime.output.root -Date $Date
            status_root   = $runtime.status.root
            status_update = $runtime.status.update_script
            skill_root    = $runtime.skill_root
        }
        config         = Get-DailyBriefStageConfig $config $Stage
    }
    switch ($Stage) {
        'collector' {
            $context.time_budget = Get-DailyBriefTimeBudget $config
            $context.deep_reading_recent = Get-DailyBriefRecentDeepReading -Runtime $runtime -Config $config -Date $Date
        }
        'writer' {
            $context.paths.finalize = Join-Path (Join-Path $runtime.skill_root 'scripts') 'finalize-daily-brief.ps1'
            $context.paths.email_command = $runtime.email.command
            $context.evidence = Test-DailyBriefEvidence -Runtime $runtime -Config $config -Date $Date
        }
    }
    $context.warnings = @($runtime.warnings)
    return $context
}

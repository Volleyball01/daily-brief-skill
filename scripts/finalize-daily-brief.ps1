#Requires -Version 7.0
<#
.SYNOPSIS
  Deterministic Writer/Sender finish: mechanical checks, approval status and
  the formal send, so the writing agent never assembles status patches.

.DESCRIPTION
  -Mode Check (default)
    Runs, in order, and reports each result:
      0. weather extras     scripts/add-weather-extras.ps1 writes sunrise/sunset,
                            moon phase, particulate estimate, UV and humidity
                            lines (never fails). The first Check of the day
                            fetches them and records the result in
                            <evidence>/<date>/weather-extras.json; every later
                            Check and Approve rebuilds the same lines from that
                            snapshot without network, so the brief does not
                            change after the self-check; Approve never
                            computes (no current snapshot: brief untouched).
                            This is the only write Check makes, and it is
                            not a Writer edit.
      0b. 时令 line         scripts/add-seasonal-line.ps1 writes the Monday
                            "- 时令：" line per region (never fails; other
                            weekdays remove it). Also not a Writer edit.
      0c. local columns    scripts/check-local-columns.ps1 removes a 本周末活动 /
                            本周日本流行 / 本周搜索热点 section that does not match
                            the verified local_columns.json (never fails).
      0d. weekend weather   scripts/add-weekend-weather.ps1 writes the Thursday
                            连休 / 周末天气 lines and each event's weather in
                            本周末活动 (snapshot weekend-weather.json; Approve
                            only reuses it; never fails). Not a Writer edit.
      1. post-write check   scripts/test-brief-written.ps1 (config post_write_check.min_bytes)
      2. validator          scripts/validate-daily-brief.ps1 (config validator_timezone_id)
      3. brief vs evidence  evidence carries at least the news floor
                            (news.count_min, or news.count_target when
                            news.allow_fewer_if_unverified=false); every news
                            URL in evidence news.json appears in the
                            brief; a Deep Reading item in evidence appears in
                            the brief; with item=null the brief says
                            "今日暂无合适的深度阅读推荐" (or, when
                            deep_reading.enabled=false, "今日未启用深度阅读推荐")
    A passing validator's NEWS_SOURCE_CONCENTRATION warning is echoed as
    VALIDATOR_WARNING (report only; never affects the result).
    Prints FINALIZE_CHECK: PASS (exit 0) or FINALIZE_CHECK: FAIL (exit 1).
    Never writes status. DAILY_BRIEF_WEATHER_EXTRAS=offline (no network;
    a first offline run is recorded and kept) or =off (step skipped).

  -Mode Approve
    Use only after the content gates the agent owns (Mandatory Chinese
    Polish Pass and P0/P1 self-check) passed. Re-runs Check; on FAIL nothing
    is approved (exit 1). On PASS it persists the complete SENDABLE status
    (including brief_path) through update-daily-brief-status.ps1, then calls
    send-if-ready.ps1 and returns its exit code:
      0 sent / already sent; 1 blocked or transport failure (approval kept);
      2 runtime / config error; 3 DELIVERY_DISABLED_BY_CONFIG (by choice).

  Exit 2 with RUNTIME_CONFIG_ERROR when the runtime contract cannot be
  resolved; nothing is checked or written.

.PARAMETER Date
  yyyy-MM-dd (the stage context `date`).

.PARAMETER BriefPath
  Optional. Default: the formal brief path for -Date
  (<output root>/yyyy-MM/<date>-早间简报.md).

.PARAMETER Mode
  Check | Approve. Default: Check.

.PARAMETER ConfigPath
  Optional. Default: <config_root>/daily-brief.config.json (runtime.local.json).

.EXAMPLE
  pwsh -NoProfile -File "<skill_root>/scripts/finalize-daily-brief.ps1" -Date 2026-10-06
.EXAMPLE
  pwsh -NoProfile -File "<skill_root>/scripts/finalize-daily-brief.ps1" -Date 2026-10-06 -Mode Approve
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Date,

    [Parameter(Mandatory = $false)]
    [string]$BriefPath,

    [Parameter(Mandatory = $false)]
    [ValidateSet('Check', 'Approve')]
    [string]$Mode = 'Check',

    [Parameter(Mandatory = $false)]
    [string]$ConfigPath
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$OutputEncoding = $Utf8NoBom

. (Join-Path (Join-Path $PSScriptRoot 'lib') 'stage-context.ps1')

if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') {
    Write-Output "RUNTIME_CONFIG_ERROR: invalid -Date '$Date' (expected yyyy-MM-dd)."
    exit 2
}

try {
    $runtime = Resolve-DailyBriefRuntime -Stage 'writer'
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = $runtime.config.brief }
    $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
}
catch {
    $message = $_.Exception.Message
    if ($message -notmatch '^RUNTIME_CONFIG_ERROR') { $message = "RUNTIME_CONFIG_ERROR: $message" }
    Write-Output $message
    exit 2
}

if ([string]::IsNullOrWhiteSpace($BriefPath)) {
    $BriefPath = Get-DailyBriefBriefFilePath -OutputRoot $runtime.output.root -Date $Date
}
$evidenceDir = Join-Path $runtime.evidence.root $Date
$pwsh = (Get-Process -Id $PID).Path

function Invoke-ChildScript {
    # Separate process: a child script's exit/throw cannot affect this one,
    # and $LASTEXITCODE is always fresh.
    param([string]$Script, [string[]]$Arguments)
    $out = & $pwsh -NoProfile -File $Script @Arguments 2>&1
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = @($out | ForEach-Object { [string]$_ }) }
}

function Test-BriefAgainstEvidence {
    $problems = New-Object System.Collections.Generic.List[string]
    $text = [IO.File]::ReadAllText($BriefPath)
    $newsFile = Join-Path $evidenceDir 'news.json'
    $drFile = Join-Path $evidenceDir 'deep_reading.json'
    if (-not (Test-Path -LiteralPath $newsFile -PathType Leaf)) { $problems.Add("evidence news.json missing: $newsFile") }
    else {
        try {
            $news = Get-Content -LiteralPath $newsFile -Raw -Encoding UTF8 | ConvertFrom-Json
            $floor = (Get-DailyBriefNewsFloor $config).Floor
            $count = @($news.items | Where-Object { $null -ne $_ }).Count
            if ($count -lt $floor) { $problems.Add("evidence has $count verified news items, below the floor $floor (news.count_min / news.allow_fewer_if_unverified): not sendable") }
            $i = 0
            foreach ($item in @($news.items | Where-Object { $null -ne $_ })) {
                $u = [string]$item.url
                if ($u -and -not $text.Contains("($u)")) { $problems.Add("news.items[$i] not in brief: $u") }
                $i++
            }
        }
        catch { $problems.Add("evidence news.json unreadable: $($_.Exception.Message)") }
    }
    if ($config.deep_reading.enabled -eq $false) {
        if (-not $text.Contains('今日未启用深度阅读推荐')) { $problems.Add('deep_reading.enabled=false: brief must say "今日未启用深度阅读推荐。"') }
    }
    elseif (Test-Path -LiteralPath $drFile -PathType Leaf) {
        try {
            $dr = Get-Content -LiteralPath $drFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $dr.item) {
                $u = [string]$dr.item.url
                if ($u -and -not $text.Contains("($u)")) { $problems.Add("deep_reading.item not in brief: $u") }
            }
            elseif (-not $text.Contains('今日暂无合适的深度阅读推荐')) {
                $problems.Add('deep_reading.item=null: brief must say "今日暂无合适的深度阅读推荐"')
            }
        }
        catch { $problems.Add("evidence deep_reading.json unreadable: $($_.Exception.Message)") }
    }
    return $problems
}

function Invoke-FinalizeCheck {
    # Report lines go to $script:report; only the boolean is returned.
    $ok = $true
    if (-not (Test-Path -LiteralPath $BriefPath -PathType Leaf)) {
        $script:report.Add('POST_WRITE_CHECK: FAIL')
        $script:report.Add("- brief file not found: $BriefPath")
        return $false
    }

    # Deterministic weather extras (sunrise/sunset, moon phase, particulate
    # estimate, UV, humidity) are written into the brief before any check sees
    # it. The first run fixes them in <evidence>/<date>/weather-extras.json;
    # later Checks and Approve rebuild the same lines from it, offline. Never
    # blocking: the script always exits 0 and only reports WEATHER_EXTRAS lines.
    # DAILY_BRIEF_WEATHER_EXTRAS=offline skips the network (a first offline run
    # is recorded like any other), =off skips the step: no brief or snapshot write.
    if ($env:DAILY_BRIEF_WEATHER_EXTRAS -ne 'off') {
        $extrasArgs = @('-BriefPath', $BriefPath, '-Date', $Date, '-ConfigPath', $ConfigPath, '-SnapshotPath', (Join-Path $evidenceDir 'weather-extras.json'))
        if ($env:DAILY_BRIEF_WEATHER_EXTRAS -eq 'offline') { $extrasArgs += '-Offline' }
        # Approve never computes extras: it rebuilds from the current snapshot
        # or leaves the reviewed brief alone (e.g. a snapshot of an older schema).
        if ($Mode -eq 'Approve') { $extrasArgs += '-Frozen' }
        $r = Invoke-ChildScript (Join-Path $PSScriptRoot 'add-weather-extras.ps1') $extrasArgs
        foreach ($line in @($r.Output | Where-Object { $_ -match '^WEATHER_EXTRAS' })) { $script:report.Add($line) }
    }

    # Monday 时令 line (config/seasonal data, weather.locations[].seasonal_region):
    # deterministic from date, config and data, so Check and Approve write the
    # same bytes; other weekdays remove a stray line. Never blocking.
    # DAILY_BRIEF_SEASONAL=off skips the step.
    if ($env:DAILY_BRIEF_SEASONAL -ne 'off') {
        $r = Invoke-ChildScript (Join-Path $PSScriptRoot 'add-seasonal-line.ps1') @('-BriefPath', $BriefPath, '-Date', $Date, '-ConfigPath', $ConfigPath)
        foreach ($line in @($r.Output | Where-Object { $_ -match '^SEASONAL' })) { $script:report.Add($line) }
    }

    # Weekday columns vs the verified local_columns.json: a column that does
    # not match is removed (never blocking; the rest of the brief is sent).
    # Before the weekend weather, so a removed 本周末活动 gets none.
    # DAILY_BRIEF_LOCAL_COLUMNS_CHECK=off skips the step.
    if ($env:DAILY_BRIEF_LOCAL_COLUMNS_CHECK -ne 'off') {
        $r = Invoke-ChildScript (Join-Path $PSScriptRoot 'check-local-columns.ps1') @('-BriefPath', $BriefPath, '-EvidenceDir', $evidenceDir)
        foreach ($line in @($r.Output | Where-Object { $_ -match '^LOCAL_COLUMNS_CHECK' })) { $script:report.Add($line) }
    }

    # Thursday weekend weather in 本周末活动 (lib/jp-holidays.ps1 for 连休,
    # tenki.jp 10-day pages for the values, config/places for event cities; at
    # most 60 s of requests in all): a snapshot
    # keeps Check and Approve identical; Approve never fetches. Never blocking.
    # DAILY_BRIEF_WEEKEND_WEATHER=off skips the step, =offline makes no request.
    if ($env:DAILY_BRIEF_WEEKEND_WEATHER -ne 'off') {
        $wwArgs = @('-BriefPath', $BriefPath, '-Date', $Date, '-ConfigPath', $ConfigPath, '-SnapshotPath', (Join-Path $evidenceDir 'weekend-weather.json'))
        if ($env:DAILY_BRIEF_WEEKEND_WEATHER -eq 'offline') { $wwArgs += '-Offline' }
        if ($Mode -eq 'Approve') { $wwArgs += '-Frozen' }
        $r = Invoke-ChildScript (Join-Path $PSScriptRoot 'add-weekend-weather.ps1') $wwArgs
        foreach ($line in @($r.Output | Where-Object { $_ -match '^WEEKEND_WEATHER' })) { $script:report.Add($line) }
    }

    $minBytes = 500
    if ($config.post_write_check.min_bytes -is [ValueType]) { $minBytes = [int]$config.post_write_check.min_bytes }
    $r = Invoke-ChildScript (Join-Path $PSScriptRoot 'test-brief-written.ps1') @('-FilePath', $BriefPath, '-ExpectedDate', $Date, '-MinBytes', [string]$minBytes)
    if ($r.ExitCode -eq 0) { $script:report.Add('POST_WRITE_CHECK: PASS') }
    else {
        $ok = $false
        $script:report.Add('POST_WRITE_CHECK: FAIL')
        foreach ($line in @($r.Output | Where-Object { $_ -match '^- ' })) { $script:report.Add($line) }
    }

    $r = Invoke-ChildScript $runtime.validator.path @('-FilePath', $BriefPath, '-ExpectedDate', $Date, '-TimeZone', [string]$config.validator_timezone_id)
    if ($r.ExitCode -eq 0) {
        $script:report.Add('VALIDATOR: PASS')
        # Non-blocking maintainer reminder: shown in the run report only; it
        # changes neither the Check result nor approval or delivery.
        foreach ($line in @($r.Output | Where-Object { $_ -match '^- NEWS_SOURCE_CONCENTRATION:' })) { $script:report.Add("VALIDATOR_WARNING: $($line.Substring(2))") }
    }
    else {
        $ok = $false
        $script:report.Add('VALIDATOR: FAIL')
        foreach ($line in @($r.Output | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 30)) { $script:report.Add($line) }
    }

    $problems = @(Test-BriefAgainstEvidence)
    if ($problems.Count -eq 0) { $script:report.Add('BRIEF_VS_EVIDENCE: PASS') }
    else {
        $ok = $false
        $script:report.Add('BRIEF_VS_EVIDENCE: FAIL')
        foreach ($p in $problems) { $script:report.Add("- $p") }
    }
    return $ok
}

$script:report = New-Object System.Collections.Generic.List[string]
$passed = [bool](Invoke-FinalizeCheck)
$script:report | ForEach-Object { Write-Output $_ }
Write-Output ("FINALIZE_CHECK: " + $(if ($passed) { 'PASS' } else { 'FAIL' }))
if (-not $passed) {
    if ($Mode -eq 'Approve') { Write-Output 'FINALIZE_APPROVE: NOT_APPROVED (check failed; status unchanged, nothing sent)' }
    exit 1
}
if ($Mode -eq 'Check') { exit 0 }

# --- Approve: persist the complete SENDABLE status, then the formal send ---
if (-not (Test-Path -LiteralPath $evidenceDir)) { New-Item -ItemType Directory -Path $evidenceDir -Force | Out-Null }
$patchFile = Join-Path $evidenceDir 'writer-patch.json'
$patch = [ordered]@{
    writer_status     = 'PASS'
    brief_written     = $true
    brief_path        = (Resolve-Path -LiteralPath $BriefPath).Path
    validator_status  = 'PASS'
    self_check_status = 'PASS'
    gate_status       = 'SENDABLE'
    delivery_allowed  = $true
    delivery_reason   = 'validator_pass_controller_self_check_pass'
    email_sent        = $false
    post_write_check  = 'PASS'
}
[IO.File]::WriteAllText($patchFile, ($patch | ConvertTo-Json), $Utf8NoBom)

$r = Invoke-ChildScript $runtime.status.update_script @('-Date', $Date, '-StatusRoot', $runtime.status.root, '-PatchJsonFile', $patchFile)
if ($r.ExitCode -ne 0 -or -not (($r.Output -join "`n") -match '\[OK\]')) {
    Write-Output 'FINALIZE_APPROVE: STATUS_WRITE_FAILED (nothing sent)'
    $r.Output | ForEach-Object { Write-Output $_ }
    exit 1
}
Write-Output 'FINALIZE_APPROVE: SENDABLE persisted'

$sendArgs = @('-Date', $Date)
if ($PSBoundParameters.ContainsKey('ConfigPath')) { $sendArgs += @('-ConfigPath', $ConfigPath) }
$r = Invoke-ChildScript $runtime.send_if_ready.command $sendArgs
$r.Output | ForEach-Object { Write-Output $_ }
Write-Output "FINALIZE_SEND_EXIT: $($r.ExitCode)"
exit $r.ExitCode

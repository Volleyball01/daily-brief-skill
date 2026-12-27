param()

# Issue #18 — config rules + settings window static contract.
#
# scripts/settings/config-rules.json is the single copy of the validation
# rules; scripts/validate-config.ps1 evaluates them from the command line and
# scripts/settings/engine.js in the settings window. These tests run the CLI
# validator against a temp copy of config/ with targeted mutations, and check
# the settings window's static contract. The write path (save / backup /
# rollback / profile switch) is covered by tests/test-settings-server.ps1,
# the browser engine by tests/test-settings-engine.ps1.

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "lib/test-config.ps1")

$repoRoot = Split-Path -Parent $PSScriptRoot
$validator = Join-Path $repoRoot "scripts/validate-config.ps1"
$settingsDir = Join-Path $repoRoot "scripts/settings"
$rulesFile = Join-Path $settingsDir "config-rules.json"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-config-panel-" + [guid]::NewGuid().ToString("N"))

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}

. (Join-Path $PSScriptRoot "lib/invoke-inproc.ps1")

# In this process by default; -Child runs the real `pwsh -File` command line.
function Invoke-Validator {
    param([string[]]$Arguments, [switch]$Child)
    if (-not $Child) {
        $r = Invoke-ScriptInProcess -Path $validator -Arguments $Arguments
        return [pscustomobject]@{ ExitCode = $r.ExitCode; Output = ($r.Lines -join "`n") }
    }
    $output = & pwsh -NoProfile -File $validator @Arguments 2>&1
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($output -join "`n") }
}

# Fresh copy of the real config/ tree for each case.
function New-Workspace {
    param([string]$Name)
    $dir = Join-Path $tempRoot $Name
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $null = New-TestConfigRoot $dir
    return $dir
}

function Get-ActiveProfile {
    param([string]$Workspace)
    $cfg = [IO.File]::ReadAllText((Join-Path $Workspace "daily-brief.config.json"), $utf8NoBom) | ConvertFrom-Json
    return [string]$cfg.profile.id
}

# Literal text replacement in one file; asserts the anchor exists.
function Edit-Text {
    param([string]$Path, [string]$Old, [string]$New)
    $text = [IO.File]::ReadAllText($Path, $utf8NoBom)
    Assert-True ($text.Contains($Old)) "test anchor not found in ${Path}: $Old"
    $idx = $text.IndexOf($Old)
    [IO.File]::WriteAllText($Path, $text.Substring(0, $idx) + $New + $text.Substring($idx + $Old.Length), $utf8NoBom)
}

# Same edit on the canonical and its active snapshot, so only the targeted
# rule fires (not the canonical/snapshot consistency checks).
function Edit-Canonical {
    param([string]$Workspace, [string]$FileName, [string]$Old, [string]$New)
    $active = Get-ActiveProfile $Workspace
    Edit-Text (Join-Path $Workspace $FileName) $Old $New
    Edit-Text (Join-Path $Workspace "profiles/$active/$FileName") $Old $New
}

function Assert-Fails {
    param([string]$Case, [string]$Workspace, [string]$RuleId)
    $r = Invoke-Validator @("-ConfigRoot", $Workspace)
    Assert-True ($r.ExitCode -eq 1) "$Case must exit 1, got $($r.ExitCode). Output:`n$($r.Output)"
    Assert-True ($r.Output -match [regex]::Escape("[$RuleId]")) "$Case must report rule [$RuleId]. Output:`n$($r.Output)"
    Assert-True ($r.Output -match "CONFIG_VALIDATION: FAIL") "$Case must print CONFIG_VALIDATION: FAIL."
    Write-Output "PASS: $Case"
}

$brief = "daily-brief.config.json"
$runtime = "daily-brief.config.json"

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    # ---------------------------------------------------------------
    # Static contract of the rules file and the settings window
    # ---------------------------------------------------------------
    $rules = [IO.File]::ReadAllText($rulesFile, $utf8NoBom) | ConvertFrom-Json -AsHashtable
    $allRules = @($rules.rule_sets.Values | ForEach-Object { $_ })
    $ids = @($allRules | ForEach-Object { $_.id })
    Assert-True ($ids.Count -eq @($ids | Sort-Object -Unique).Count) "rule ids must be unique."
    $knownKinds = @("type", "compare", "unique", "subsetOf", "keyOf", "ascendingTimes", "removed", "noMachinePaths", "noSecretKeys", "recapOrder", "requiredWhen")
    foreach ($r in $allRules) { Assert-True ($r.kind -in $knownKinds) "rule $($r.id) has unknown kind $($r.kind)." }
    foreach ($name in @($brief)) { Assert-True ($rules.files.Contains($name)) "rules must cover $name." }
    Assert-True (@($rules.profile_paths) -join "," -eq "profile,timezone,validator_timezone_id,weather.locations") "profile_paths must match SKILL.md Profile Switching (profile.*, timezone, validator_timezone_id, weather.locations[])."
    foreach ($f in @("index.html", "app.js", "app.css", "engine.js")) {
        $src = [IO.File]::ReadAllText((Join-Path $settingsDir $f), $utf8NoBom)
        # Address strings are allowed as config values (tenki.jp source prefixes);
        # anything that would make the page load from the network is not.
        Assert-True (-not ($src -match '(src|href|action)\s*=\s*["'']?https?://|(fetch|import)\s*\(\s*["''`]https?://|url\(\s*["'']?https?://|//cdn|@import|<script[^>]+https?://')) "scripts/settings/$f must not load anything from the network."
        if ($f -ne "app.js") { Assert-True (-not ($src -match 'https?://')) "scripts/settings/$f must not contain network addresses." }
    }
    $index = [IO.File]::ReadAllText((Join-Path $settingsDir "index.html"), $utf8NoBom)
    foreach ($ref in @([regex]::Matches($index, '(?:src|href)="([^"]+)"') | ForEach-Object { $_.Groups[1].Value })) {
        Assert-True (Test-Path -LiteralPath (Join-Path $settingsDir $ref) -PathType Leaf) "index.html references missing file $ref."
    }
    $serverSrc = [IO.File]::ReadAllText((Join-Path $settingsDir "settings-server.ps1"), $utf8NoBom)
    Assert-True ($serverSrc -match '\[Net\.IPAddress\]::Loopback') "settings server must listen on loopback only."
    Assert-True ($serverSrc -notmatch '\.backup' -and $serverSrc -match 'switch-profile\.ps1' -and $serverSrc -match 'validate-config\.ps1') "settings server keeps no config/.backup/ copies, switches through switch-profile.ps1 and validates with validate-config.ps1."
    $launcher = Join-Path $repoRoot "Daily Brief 设置.cmd"
    Assert-True (Test-Path -LiteralPath $launcher -PathType Leaf) "project-level launcher 'Daily Brief 设置.cmd' must exist."
    Assert-True ([IO.File]::ReadAllText($launcher, $utf8NoBom) -match 'scripts\\settings\\settings-server\.ps1') "launcher must start scripts/settings/settings-server.ps1."
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $repoRoot "scripts/config-panel.html"))) "the Phase 1 JSON field panel must stay removed (Issue #18: no raw JSON mode)."
    $appSrc = [IO.File]::ReadAllText((Join-Path $settingsDir "app.js"), $utf8NoBom)
    Assert-True ($appSrc -match 'function actionsBlocked\(\) \{ return gate\(\)\.blocked; \}' -and $appSrc -match 'window\.settingsGate\(S\)') "app.js must route save / switch through settingsGate (tested in tests/test-settings-engine.ps1)."
    Assert-True ($appSrc -match '\$\("#btn-save"\)\.disabled = actionsBlocked\(\)' -and $appSrc -match 'disabled: actionsBlocked\(\), onclick: \(\) => onSwitch') "save button and profile switch buttons must be disabled by actionsBlocked()."
    Write-Output "PASS: settings window static contract"


    # ---------------------------------------------------------------
    # The shipped example config passes
    # ---------------------------------------------------------------
    $r = Invoke-Validator @("-ConfigRoot", (Join-Path $repoRoot "examples/config")) -Child
    Assert-True ($r.ExitCode -eq 0 -and $r.Output -match "CONFIG_VALIDATION: PASS") "examples/config must pass. Output:`n$($r.Output)"
    foreach ($name in @($brief)) {
        $r = Invoke-Validator @("-ConfigPath", (Join-Path $repoRoot "examples/config/$name"))
        Assert-True ($r.ExitCode -eq 0) "single-file mode must pass for config/$name. Output:`n$($r.Output)"
    }
    Write-Output "PASS: repository config"

    # ---------------------------------------------------------------
    # Rule failures (each case = fresh workspace + one mutation)
    # ---------------------------------------------------------------
    $ws = New-Workspace "count-order"
    Edit-Canonical $ws $brief '"count_min": 2,' '"count_min": 5,'
    Assert-Fails "news.count_min > count_target" $ws "news-count-order-min"

    $ws = New-Workspace "type"
    Edit-Canonical $ws $brief '"count_target": 4,' '"count_target": "4",'
    Assert-Fails "string where integer expected" $ws "news-count-target"

    $ws = New-Workspace "budget"
    Edit-Canonical $ws $brief '"query_limit": 8,' '"query_limit": 6,'
    Assert-Fails "query budget safety line" $ws "news-query-budget-safety"

    $ws = New-Workspace "active-profile"
    Edit-Canonical $ws $brief '"active_profile": "relaxed",' '"active_profile": "turbo",'
    Assert-Fails "unknown time_budget.active_profile" $ws "time-budget-active-exists"

    $ws = New-Workspace "writer-mode"
    Edit-Canonical $ws $brief '"mode": "inline",' '"mode": "turbo",'
    Assert-Fails "writer_pipeline.mode enum" $ws "writer-mode"

    $ws = New-Workspace "priority"
    Edit-Canonical $ws $brief '"selection_priority": [' '"selection_priority": ["不存在的主题",'
    Assert-Fails "selection_priority not in topic_queries" $ws "deep-selection-priority-in-topics"

    $ws = New-Workspace "schedule-format"
    foreach ($name in @($brief)) { Edit-Canonical $ws $name '"recovery": "08:30"' '"recovery": "8:30am"' }
    Assert-Fails "schedule time format" $ws "schedule-recovery"

    $ws = New-Workspace "schedule-order"
    foreach ($name in @($brief)) { Edit-Canonical $ws $name '"supervisor": "08:20"' '"supervisor": "08:40"' }
    Assert-Fails "schedule stages out of order" $ws "schedule-order"

    $ws = New-Workspace "blank-location"
    Edit-Canonical $ws $brief '"display_area": "大阪·八尾",' '"display_area": "   ",'
    Assert-Fails "whitespace-only weather display_area" $ws "weather-location-display-area"

    $ws = New-Workspace "machine-path"
    $drivePath = "D:" + "\\briefs\\daily"
    Edit-Canonical $ws $brief '"八尾市 天気 tenki.jp",' ('"' + $drivePath + '",')
    Assert-Fails "machine path in shared config" $ws "no-machine-paths"

    $ws = New-Workspace "secret"
    Edit-Canonical $ws $brief '"send_markdown": true,' '"send_markdown": true, "api_key": "x",'
    Assert-Fails "secret-like key" $ws "no-secret-keys"

    $ws = New-Workspace "windows-tz"
    foreach ($name in @($brief)) { Edit-Canonical $ws $name '"Tokyo Standard Time"' '"Mars Standard Time"' }
    Assert-Fails "unresolvable validator_timezone_id" $ws "validator-timezone"

    $ws = New-Workspace "iana-tz"
    foreach ($name in @($brief)) { Edit-Canonical $ws $name '"timezone": "Asia/Tokyo"' '"timezone": "Asia/Osakaa"' }
    Assert-Fails "invalid IANA timezone" $ws "timezone"

    $ws = New-Workspace "invalid-json"
    Edit-Canonical $ws $brief '"count_target": 4,' '"count_target": 4,,'
    Assert-Fails "invalid JSON" $ws "json-parse"

    # Issue #58: the active snapshot is byte-identical to the canonical, so
    # the validator reuses the canonical's rule results; each must still be
    # reported under its own file.
    $ws = New-Workspace "snapshot-label"
    Edit-Canonical $ws $brief '"count_target": 4,' '"count_target": "4",'
    $r = Invoke-Validator @("-ConfigRoot", $ws)
    $act = Get-ActiveProfile $ws
    Assert-True ($r.Output -match [regex]::Escape("[news-count-target] config/${brief}:") -and $r.Output -match [regex]::Escape("[news-count-target] config/profiles/$act/${brief}:")) "a rule error must be reported for the canonical and for its byte-identical snapshot. Output:`n$($r.Output)"
    Write-Output "PASS: byte-identical snapshot reports under its own file"

    $ws = New-Workspace "secret-nested"
    Edit-Canonical $ws $brief '"send_markdown": true,' '"send_markdown": true, "extra": [{ "ok": 1 }, { "db_password": 1 }],'
    $r = Invoke-Validator @("-ConfigRoot", $ws)
    Assert-True ($r.ExitCode -eq 1 -and $r.Output -match '\[no-secret-keys\][^\n]*extra\[1\]\.db_password') "a secret-like key inside an array must be reported with its path. Output:`n$($r.Output)"
    Write-Output "PASS: nested secret-like key path"

    # Shared values are compared after JSON decoding: the same text written
    # with different escapes is equal, a different character is drift.
    $ws = New-Workspace "escapes"
    $files = @(Join-Path $ws $brief) + @(Get-ChildItem -LiteralPath (Join-Path $ws "profiles") -Directory | ForEach-Object { Join-Path $_.FullName $brief })
    # Built from [char]92 so this file holds the JSON escapes literally:
    # v1 = a\"b\n\t + u00e9 escape; v2 = the same text written with u0022 / u000a / u0009 escapes and a raw é.
    $bs = [string][char]92
    $v1 = '"x_note": "a' + $bs + '"b' + $bs + 'n' + $bs + 't' + $bs + 'u00e9",'
    $v2 = '"x_note": "a' + $bs + 'u0022b' + $bs + 'u000a' + $bs + 'u0009' + [char]0xE9 + '",'
    $v3 = $v2.Replace($bs + 'u000a', $bs + 'u000d')
    foreach ($f in $files) { Edit-Text $f '"send_markdown": true,' ('"send_markdown": true, ' + $v1) }
    $other = @(Get-ChildItem -LiteralPath (Join-Path $ws "profiles") -Directory | Where-Object { $_.Name -ne (Get-ActiveProfile $ws) })[0].Name
    Edit-Text (Join-Path $ws "profiles/$other/$brief") $v1 $v2
    $r = Invoke-Validator @("-ConfigRoot", $ws)
    Assert-True ($r.ExitCode -eq 0) "the same shared string with different JSON escapes must pass. Output:`n$($r.Output)"
    Edit-Text (Join-Path $ws "profiles/$other/$brief") $v2 $v3
    Assert-Fails "shared string differs only in a control character" $ws "profile-shared-drift"

    # ---------------------------------------------------------------
    # Workspace / profile consistency
    # ---------------------------------------------------------------
    $ws = New-Workspace "canonical-drift"
    Edit-Text (Join-Path $ws $brief) '"count_target": 4,' '"count_target": 3,'
    Assert-Fails "canonical edited without its snapshot" $ws "canonical-snapshot-drift"

    $ws = New-Workspace "shared-drift"
    $other = @(Get-ChildItem -LiteralPath (Join-Path $ws "profiles") -Directory | Where-Object { $_.Name -ne (Get-ActiveProfile $ws) })[0].Name
    Edit-Text (Join-Path $ws "profiles/$other/$brief") '"dedupe_days": 7,' '"dedupe_days": 9,'
    Assert-Fails "shared field differs in another profile" $ws "profile-shared-drift"

    $ws = New-Workspace "independent-runtime"
    [IO.File]::WriteAllText((Join-Path $ws 'daily-runtime.config.json'), '{}', $utf8NoBom)
    Assert-Fails "independent runtime authority forbidden" $ws "independent-runtime"

    $ws = New-Workspace "preference-missing"
    Edit-Text (Join-Path $ws $runtime) '"freshness_days": 30,' ''
    foreach ($d in Get-ChildItem -LiteralPath (Join-Path $ws "profiles") -Directory) { Edit-Text (Join-Path $d.FullName $runtime) '"freshness_days": 30,' '' }
    Assert-Fails "registered preference missing from a file the run reads" $ws "preference-missing"

    $ws = New-Workspace "extra-file"
    [IO.File]::WriteAllText((Join-Path $ws "profiles/$(Get-ActiveProfile $ws)/$brief.2026-10-01-120000.bak"), "{}", $utf8NoBom)
    Assert-Fails "backup left inside a profile directory" $ws "profile-dir-files"

    # A profile-only field changed in canonical + active snapshot (both files)
    # is a legitimate per-profile edit and must pass.
    $ws = New-Workspace "profile-edit"
    foreach ($name in @($brief)) { Edit-Canonical $ws $name '"八尾市 雨雲レーダー tenki.jp"' '"八尾市 雨雲レーダー"' }
    $r = Invoke-Validator @("-ConfigRoot", $ws)
    Assert-True ($r.ExitCode -eq 0) "profile-only edit applied to canonical + active snapshot must pass. Output:`n$($r.Output)"
    Write-Output "PASS: profile-only edit"

    # A shared edit propagated to canonical + every snapshot must pass; a
    # registered preference must also change in every file that carries it.
    $ws = New-Workspace "shared-edit"
    foreach ($name in @($brief)) {
        Edit-Text (Join-Path $ws $name) '"dedupe_days": 7,' '"dedupe_days": 9,'
        foreach ($d in Get-ChildItem -LiteralPath (Join-Path $ws "profiles") -Directory) { Edit-Text (Join-Path $d.FullName $name) '"dedupe_days": 7,' '"dedupe_days": 9,' }
    }
    $r = Invoke-Validator @("-ConfigRoot", $ws)
    Assert-True ($r.ExitCode -eq 0) "shared edit propagated to every snapshot and both canonicals must pass. Output:`n$($r.Output)"
    Write-Output "PASS: shared edit propagated"

    # ---------------------------------------------------------------
    # Usage errors
    # ---------------------------------------------------------------
    $r = Invoke-Validator @("-RulesPath", (Join-Path $tempRoot "missing.json")) -Child
    Assert-True ($r.ExitCode -eq 2 -and $r.Output -match "USAGE_ERROR") "missing rules file must exit 2."
    $r = Invoke-Validator @("-ConfigPath", (Join-Path $repoRoot "runtime.local.example.json"))
    Assert-True ($r.ExitCode -eq 2) "unknown file kind must exit 2 (no silent pass)."
    Write-Output "PASS: usage errors"

    Write-Output ""
    Write-Output "All config-panel tests PASS."
    Write-Output "PASS"
    exit 0
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

param()

# Issue #18 — config panel contract tests.
#
# scripts/config-panel.html carries the validation rules (JSON block
# id="config-rules"); scripts/validate-config.ps1 evaluates the same rules.
# These tests run the CLI validator against a temp copy of config/ with
# targeted mutations, and check the panel file's static contract.
# Browser-side behaviour (edit/save/backup) is covered by the manual
# checklist in README「配置面板」.

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$validator = Join-Path $repoRoot "scripts/validate-config.ps1"
$panel = Join-Path $repoRoot "scripts/config-panel.html"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-config-panel-" + [guid]::NewGuid().ToString("N"))

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}

function Invoke-Validator {
    param([string[]]$Arguments)
    $output = & pwsh -NoProfile -File $validator @Arguments 2>&1
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($output -join "`n") }
}

# Fresh copy of the real config/ tree for each case.
function New-Workspace {
    param([string]$Name)
    $dir = Join-Path $tempRoot $Name
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item -Path (Join-Path $repoRoot "config/*") -Destination $dir -Recurse -Force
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
$runtime = "daily-runtime.config.json"

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    # ---------------------------------------------------------------
    # Static contract of the panel file
    # ---------------------------------------------------------------
    $html = [IO.File]::ReadAllText($panel, $utf8NoBom)
    $m = [regex]::Match($html, '<script type="application/json" id="config-rules">(.*?)</script>', 'Singleline')
    Assert-True $m.Success "config-panel.html must embed the rules block."
    $rules = $m.Groups[1].Value | ConvertFrom-Json -AsHashtable
    $allRules = @($rules.rule_sets.Values | ForEach-Object { $_ })
    $ids = @($allRules | ForEach-Object { $_.id })
    Assert-True ($ids.Count -eq @($ids | Sort-Object -Unique).Count) "rule ids must be unique."
    $knownKinds = @("type", "compare", "unique", "subsetOf", "keyOf", "noMachinePaths", "noSecretKeys")
    foreach ($r in $allRules) { Assert-True ($r.kind -in $knownKinds) "rule $($r.id) has unknown kind $($r.kind)." }
    foreach ($name in @($brief, $runtime)) { Assert-True ($rules.files.Contains($name)) "rules must cover $name." }
    Assert-True (@($rules.profile_paths) -join "," -eq "profile,timezone,validator_timezone_id,weather.locations") "profile_paths must match SKILL.md Profile Switching (profile.*, timezone, validator_timezone_id, weather.locations[])."
    Assert-True (-not ($html -match '<script[^>]+src=|<link[^>]+href=|@import|https?://')) "config-panel.html must be self-contained (no external scripts, styles or URLs)."
    Assert-True ($html -match 'config/\.backup/') "panel must back up into config/.backup/."
    Assert-True ($html -match 'createWritable') "panel must write through the File System Access API."
    Write-Output "PASS: panel static contract"

    $ignored = & git -C $repoRoot check-ignore "config/.backup/2026-10-01-120000/daily-brief.config.json.2026-10-01-120000.bak" 2>$null
    Assert-True ($LASTEXITCODE -eq 0 -and $ignored) "config/.backup/ must be gitignored."
    Write-Output "PASS: backups are gitignored"

    # ---------------------------------------------------------------
    # Real repository config passes
    # ---------------------------------------------------------------
    $r = Invoke-Validator @()
    Assert-True ($r.ExitCode -eq 0 -and $r.Output -match "CONFIG_VALIDATION: PASS") "repository config/ must pass. Output:`n$($r.Output)"
    foreach ($name in @($brief, $runtime)) {
        $r = Invoke-Validator @("-ConfigPath", (Join-Path $repoRoot "config/$name"))
        Assert-True ($r.ExitCode -eq 0) "single-file mode must pass for config/$name. Output:`n$($r.Output)"
    }
    Write-Output "PASS: repository config"

    # ---------------------------------------------------------------
    # Rule failures (each case = fresh workspace + one mutation)
    # ---------------------------------------------------------------
    $ws = New-Workspace "count-order"
    Edit-Canonical $ws $brief '"count_min": 0,' '"count_min": 5,'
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

    $ws = New-Workspace "recovery-time"
    Edit-Canonical $ws $brief '"time": "08:30",' '"time": "8:30am",'
    Assert-Fails "recovery.time format" $ws "recovery-time"

    $ws = New-Workspace "blank-location"
    Edit-Canonical $ws $runtime '"display_area": "大阪·八尾",' '"display_area": "   ",'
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
    foreach ($name in @($brief, $runtime)) { Edit-Canonical $ws $name '"Tokyo Standard Time"' '"Mars Standard Time"' }
    Assert-Fails "unresolvable validator_timezone_id" $ws "validator-timezone"

    $ws = New-Workspace "iana-tz"
    foreach ($name in @($brief, $runtime)) { Edit-Canonical $ws $name '"timezone": "Asia/Tokyo"' '"timezone": "Asia/Osakaa"' }
    Assert-Fails "invalid IANA timezone" $ws "timezone"

    $ws = New-Workspace "invalid-json"
    Edit-Canonical $ws $brief '"count_target": 4,' '"count_target": 4,,'
    Assert-Fails "invalid JSON" $ws "json-parse"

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

    $ws = New-Workspace "cross-file"
    Edit-Canonical $ws $brief '"display_name": "日本·大阪"' '"display_name": "日本·大阪（改）"'
    Assert-Fails "brief/runtime profile mismatch" $ws "cross-file"

    $ws = New-Workspace "extra-file"
    [IO.File]::WriteAllText((Join-Path $ws "profiles/$(Get-ActiveProfile $ws)/$brief.2026-10-01-120000.bak"), "{}", $utf8NoBom)
    Assert-Fails "backup left inside a profile directory" $ws "profile-dir-files"

    # A profile-only field changed in canonical + active snapshot (both files)
    # is a legitimate per-profile edit and must pass.
    $ws = New-Workspace "profile-edit"
    foreach ($name in @($brief, $runtime)) { Edit-Canonical $ws $name '"八尾市 雨雲レーダー tenki.jp"' '"八尾市 雨雲レーダー"' }
    $r = Invoke-Validator @("-ConfigRoot", $ws)
    Assert-True ($r.ExitCode -eq 0) "profile-only edit applied to canonical + active snapshot must pass. Output:`n$($r.Output)"
    Write-Output "PASS: profile-only edit"

    # A shared edit propagated to canonical + every snapshot must pass.
    $ws = New-Workspace "shared-edit"
    Edit-Text (Join-Path $ws $brief) '"dedupe_days": 7,' '"dedupe_days": 9,'
    foreach ($d in Get-ChildItem -LiteralPath (Join-Path $ws "profiles") -Directory) { Edit-Text (Join-Path $d.FullName $brief) '"dedupe_days": 7,' '"dedupe_days": 9,' }
    $r = Invoke-Validator @("-ConfigRoot", $ws)
    Assert-True ($r.ExitCode -eq 0) "shared edit propagated to every snapshot must pass. Output:`n$($r.Output)"
    Write-Output "PASS: shared edit propagated"

    # ---------------------------------------------------------------
    # Usage errors
    # ---------------------------------------------------------------
    $r = Invoke-Validator @("-RulesPath", (Join-Path $tempRoot "missing.html"))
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

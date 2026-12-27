<#
.SYNOPSIS
  Switch the daily-brief canonical configs to a target profile.

.DESCRIPTION
  Validates the target profile directory, backs up the current canonical
  configs to a temporary transaction backup, replaces the canonical file,
  verifies profile.id and byte equality against the profile snapshot, and
  rolls back on any failure. The transaction backup is removed on success;
  git owns permanent history (config/profiles/.backup/ is gitignored).

  Switch only outside the daily run window (config schedule.collector
  through schedule.recovery, in the config timezone). This script does not modify any Agent platform's scheduled tasks or cron
  job; it only swaps the single canonical JSON file in the repo.

.PARAMETER Profile
  Profile id. Must match a directory under <ProfileRoot> containing exactly
  daily-brief.config.json.

.PARAMETER ProfileRoot
  Directory that holds profile subdirectories.
  Default: <ConfigRoot>\profiles.

.PARAMETER ConfigRoot
  Directory holding the single canonical config.
  Default: <repo>\config.

.EXAMPLE
  pwsh -NoProfile -File scripts/switch-profile.ps1 -Profile japan-osaka
  pwsh -NoProfile -File scripts/switch-profile.ps1 -Profile china-home -ProfileRoot <dir> -ConfigRoot <dir>

Exit codes:
  0 - success (canonicals updated, transaction backup removed)
  1 - validation failure (no changes made)
  2 - replacement/verification failed and rollback succeeded
  3 - rollback also failed (backup path printed, manual restore required)
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Profile,

    [Parameter(Mandatory = $false)]
    [string]$ProfileRoot = "",

    [Parameter(Mandatory = $false)]
    [string]$ConfigRoot = ""
)

$ErrorActionPreference = "Stop"

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptDir
if ([string]::IsNullOrWhiteSpace($ConfigRoot)) {
    . (Join-Path $scriptDir "lib/runtime-paths.ps1")
    try { $ConfigRoot = Get-DailyBriefConfigRoot } catch { Write-Output $_.Exception.Message; exit 2 }
}
if ([string]::IsNullOrWhiteSpace($ProfileRoot)) { $ProfileRoot = Join-Path $ConfigRoot "profiles" }

$canonicalNames = @("daily-brief.config.json")
$profileDir = Join-Path $ProfileRoot $Profile

function Test-JsonFile {
    param([string]$Path)
    try {
        $null = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        return $true
    }
    catch {
        return $false
    }
}

function Remove-BackupDir {
    param([string]$BackupDir)
    Remove-Item -LiteralPath $BackupDir -Recurse -Force -ErrorAction SilentlyContinue
    $parent = Split-Path -Parent $BackupDir
    if ((Test-Path -LiteralPath $parent) -and @(Get-ChildItem -LiteralPath $parent -Force -ErrorAction SilentlyContinue).Count -eq 0) {
        Remove-Item -LiteralPath $parent -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-Rollback {
    param([string]$BackupDir, [string[]]$BackedUp)
    $rollbackOk = $true
    foreach ($name in $BackedUp) {
        try {
            $canonicalPath = Join-Path $ConfigRoot $name
            Remove-Item -LiteralPath $canonicalPath -Force -Recurse -ErrorAction SilentlyContinue
            Move-Item -LiteralPath (Join-Path $BackupDir $name) -Destination $canonicalPath -Force
        }
        catch {
            $rollbackOk = $false
            Write-Output "ROLLBACK_FAIL: failed to restore $name : $($_.Exception.Message)"
        }
    }
    if ($rollbackOk) {
        Remove-BackupDir -BackupDir $BackupDir
        return $true
    }
    return $false
}

# ---------------------------------------------------------------
# 1. Validate target profile (exit 1, no changes made)
# ---------------------------------------------------------------
if (-not (Test-Path -LiteralPath $profileDir)) {
    Write-Output "VALIDATION_FAIL: profile directory does not exist: $profileDir"
    exit 1
}

$present = @(Get-ChildItem -LiteralPath $profileDir -File | Select-Object -ExpandProperty Name)
$missing = $canonicalNames | Where-Object { $_ -notin $present }
$extra = $present | Where-Object { $_ -notin $canonicalNames }
if ($missing.Count -gt 0 -or $extra.Count -gt 0) {
    Write-Output "VALIDATION_FAIL: profile '$Profile' must contain exactly $($canonicalNames -join ', '). Missing: $($missing -join ', ') Extra: $($extra -join ', ')"
    exit 1
}

$profileConfigs = @{}
foreach ($name in $canonicalNames) {
    $path = Join-Path $profileDir $name
    if (-not (Test-JsonFile -Path $path)) {
        Write-Output "VALIDATION_FAIL: profile file is not valid JSON: $path"
        exit 1
    }
    $profileConfigs[$name] = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
}

foreach ($name in $canonicalNames) {
    $cfg = $profileConfigs[$name]
    if ($null -eq $cfg.profile -or $cfg.profile.id -ne $Profile) {
        Write-Output "VALIDATION_FAIL: $name profile.id must equal '$Profile'."
        exit 1
    }
    if ([string]::IsNullOrWhiteSpace([string]$cfg.timezone)) {
        Write-Output "VALIDATION_FAIL: $name timezone must be non-empty."
        exit 1
    }
    if ($null -eq $cfg.weather -or $null -eq $cfg.weather.locations -or @($cfg.weather.locations).Count -eq 0) {
        Write-Output "VALIDATION_FAIL: $name weather.locations[] must be a non-empty array."
        exit 1
    }
}

# ---------------------------------------------------------------
# 2. Transaction backup (temporary; removed on success)
# ---------------------------------------------------------------
$backupDir = Join-Path $ProfileRoot (".backup\" + (Get-Date).ToUniversalTime().ToString("yyyyMMdd-HHmmss-fff"))
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null

$backedUp = @()
foreach ($name in $canonicalNames) {
    $canonicalPath = Join-Path $ConfigRoot $name
    if (Test-Path -LiteralPath $canonicalPath) {
        Copy-Item -LiteralPath $canonicalPath -Destination (Join-Path $backupDir $name) -Force
        $backedUp += $name
    }
}

# ---------------------------------------------------------------
# 3. Replace canonical (deterministic temp name, then Move-Item)
# ---------------------------------------------------------------
try {
    foreach ($name in $canonicalNames) {
        $canonicalPath = Join-Path $ConfigRoot $name
        $tempPath = Join-Path $ConfigRoot ($name + ".switch-tmp")
        $content = [IO.File]::ReadAllText((Join-Path $profileDir $name), $utf8NoBom)
        [IO.File]::WriteAllText($tempPath, $content, $utf8NoBom)
        if (-not (Test-JsonFile -Path $tempPath)) {
            throw "temp file is not valid JSON: $tempPath"
        }
        Move-Item -LiteralPath $tempPath -Destination $canonicalPath -Force
    }
}
catch {
    Write-Output "REPLACE_FAIL: $($_.Exception.Message)"
    if (Invoke-Rollback -BackupDir $backupDir -BackedUp $backedUp) {
        Write-Output "ROLLED_BACK: both canonical configs restored; no changes kept."
        exit 2
    }
    else {
        Write-Output "ROLLBACK_FAILED_KEEP_BACKUP: manual restore required from: $backupDir"
        exit 3
    }
}

# ---------------------------------------------------------------
# 4. Verify profile.id consistency + byte equality with snapshot
# ---------------------------------------------------------------
$verifyOk = $true
foreach ($name in $canonicalNames) {
    $canonicalPath = Join-Path $ConfigRoot $name
    try {
        $cfg = Get-Content -LiteralPath $canonicalPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cfg.profile.id -ne $Profile) {
            Write-Output "VERIFY_FAIL: $name profile.id mismatch after replacement."
            $verifyOk = $false
        }
    }
    catch {
        Write-Output "VERIFY_FAIL: cannot parse $name after replacement: $($_.Exception.Message)"
        $verifyOk = $false
    }
    $snapshotContent = [IO.File]::ReadAllText((Join-Path $profileDir $name), $utf8NoBom)
    $canonicalContent = [IO.File]::ReadAllText($canonicalPath, $utf8NoBom)
    if ($canonicalContent -cne $snapshotContent) {
        Write-Output "VERIFY_FAIL: $name content differs from profile snapshot."
        $verifyOk = $false
    }
}

if (-not $verifyOk) {
    if (Invoke-Rollback -BackupDir $backupDir -BackedUp $backedUp) {
        Write-Output "ROLLED_BACK: verification failed; both canonical configs restored."
        exit 2
    }
    else {
        Write-Output "ROLLBACK_FAILED_KEEP_BACKUP: manual restore required from: $backupDir"
        exit 3
    }
}

# ---------------------------------------------------------------
# 5. Success: clean up transaction backup
# ---------------------------------------------------------------
Remove-BackupDir -BackupDir $backupDir

Write-Output "SWITCH_OK: profile='$Profile' both canonical configs updated."
Write-Output "NOTE: switch outside the daily run window (config schedule.collector through schedule.recovery, config timezone); git owns permanent history."
exit 0
param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$switchScript = Join-Path $repoRoot "scripts\switch-profile.ps1"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-profile-switch-" + [guid]::NewGuid().ToString("N"))

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw "FAIL: $Message"
    }
}

function Write-JsonFile {
    param([string]$Path, [object]$Object)
    [IO.File]::WriteAllText($Path, ($Object | ConvertTo-Json -Depth 20), $utf8NoBom)
}

function Invoke-Switch {
    param([string]$Profile, [string]$ProfileRoot, [string]$ConfigRoot)
    $output = & pwsh -NoProfile -File $switchScript -Profile $Profile -ProfileRoot $ProfileRoot -ConfigRoot $ConfigRoot 2>&1
    return [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output = ($output -join "`n")
    }
}

function Get-SameBytes {
    param([string]$PathA, [string]$PathB)
    $a = [IO.File]::ReadAllBytes($PathA)
    $b = [IO.File]::ReadAllBytes($PathB)
    if ($a.Length -ne $b.Length) { return $false }
    for ($i = 0; $i -lt $a.Length; $i++) {
        if ($a[$i] -ne $b[$i]) { return $false }
    }
    return $true
}

function New-TestConfig {
    param([string]$Id, [string]$DisplayName)
    return [pscustomobject]@{
        profile = [pscustomobject]@{ id = $Id; display_name = $DisplayName }
        timezone = "Asia/Shanghai"
        validator_timezone_id = "China Standard Time"
        weather = [pscustomobject]@{
            locations = @(
                [pscustomobject]@{
                    id = "loc1"
                    role = "self"
                    location = "测试地点"
                    display_area = "测试·地点"
                    nearby_reference = @("参考点A")
                }
            )
        }
    }
}

function New-ProfileDir {
    param([string]$ProfileRoot, [string]$Id)
    $dir = Join-Path $ProfileRoot $Id
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Write-JsonFile (Join-Path $dir "daily-brief.config.json") (New-TestConfig $Id "Test $Id")
    Write-JsonFile (Join-Path $dir "daily-runtime.config.json") (New-TestConfig $Id "Test $Id")
}

try {
    # ============================================================
    # Setup: ProfileRoot with alpha/beta/gamma/badjson; ConfigRoot starts as alpha
    # ============================================================
    $profileRoot = Join-Path $tempRoot "profiles"
    $configRoot = Join-Path $tempRoot "config"
    New-Item -ItemType Directory -Path $profileRoot -Force | Out-Null
    New-Item -ItemType Directory -Path $configRoot -Force | Out-Null

    foreach ($id in @("alpha", "beta", "gamma", "badjson")) {
        New-ProfileDir $profileRoot $id
    }
    # badjson: overwrite one file with invalid JSON
    [IO.File]::WriteAllText((Join-Path $profileRoot "badjson\daily-runtime.config.json"), '{"profile": {', $utf8NoBom)
    # gamma: profile.id intentionally mismatched (delta)
    Write-JsonFile (Join-Path $profileRoot "gamma\daily-brief.config.json") (New-TestConfig "delta" "Mismatch")
    Write-JsonFile (Join-Path $profileRoot "gamma\daily-runtime.config.json") (New-TestConfig "delta" "Mismatch")

    $canonicalBrief = Join-Path $configRoot "daily-brief.config.json"
    $canonicalRuntime = Join-Path $configRoot "daily-runtime.config.json"
    $snapshotBrief = Join-Path $profileRoot "alpha\daily-brief.config.json"
    $snapshotRuntime = Join-Path $profileRoot "alpha\daily-runtime.config.json"
    [IO.File]::Copy($snapshotBrief, $canonicalBrief, $true)
    [IO.File]::Copy($snapshotRuntime, $canonicalRuntime, $true)

    $backupParent = Join-Path $profileRoot ".backup"

    # ============================================================
    # Case 1: Normal switch alpha -> beta
    # ============================================================
    Write-Output "[Case 1] Normal switch alpha -> beta..."
    $r1 = Invoke-Switch -Profile "beta" -ProfileRoot $profileRoot -ConfigRoot $configRoot
    Assert-True ($r1.ExitCode -eq 0) "Case 1 must exit 0. stdout=$($r1.Output)"
    Assert-True ($r1.Output -match "SWITCH_OK") "Case 1 must print SWITCH_OK."
    Assert-True (Get-SameBytes $canonicalBrief (Join-Path $profileRoot "beta\daily-brief.config.json")) "Case 1 canonical brief must byte-equal beta snapshot."
    Assert-True (Get-SameBytes $canonicalRuntime (Join-Path $profileRoot "beta\daily-runtime.config.json")) "Case 1 canonical runtime must byte-equal beta snapshot."
    $parsedBrief = Get-Content -LiteralPath $canonicalBrief -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($parsedBrief.profile.id -eq "beta") "Case 1 canonical profile.id must be beta."
    Assert-True (-not (Test-Path -LiteralPath $backupParent)) "Case 1 transaction backup must be removed on success."

    # ============================================================
    # Case 2: Invalid profile name
    # ============================================================
    Write-Output "[Case 2] Invalid profile name..."
    $before2 = [IO.File]::ReadAllBytes($canonicalBrief)
    $r2 = Invoke-Switch -Profile "nonexistent" -ProfileRoot $profileRoot -ConfigRoot $configRoot
    Assert-True ($r2.ExitCode -eq 1) "Case 2 must exit 1. stdout=$($r2.Output)"
    Assert-True ($r2.Output -match "VALIDATION_FAIL") "Case 2 must print VALIDATION_FAIL."
    Assert-True ((Get-SameBytes $canonicalBrief $snapshotBrief) -eq $false) "Case 2 canonical must NOT revert to alpha (still beta)."
    $after2 = [IO.File]::ReadAllBytes($canonicalBrief)
    Assert-True (($after2 -join ",") -eq ($before2 -join ",")) "Case 2 canonical must be untouched."

    # ============================================================
    # Case 3: Bad JSON profile file
    # ============================================================
    Write-Output "[Case 3] Bad JSON profile file..."
    $r3 = Invoke-Switch -Profile "badjson" -ProfileRoot $profileRoot -ConfigRoot $configRoot
    Assert-True ($r3.ExitCode -eq 1) "Case 3 must exit 1. stdout=$($r3.Output)"
    Assert-True ($r3.Output -match "VALIDATION_FAIL") "Case 3 must print VALIDATION_FAIL."

    # ============================================================
    # Case 4: profile.id mismatch with directory name
    # ============================================================
    Write-Output "[Case 4] profile.id mismatch..."
    $r4 = Invoke-Switch -Profile "gamma" -ProfileRoot $profileRoot -ConfigRoot $configRoot
    Assert-True ($r4.ExitCode -eq 1) "Case 4 must exit 1. stdout=$($r4.Output)"
    Assert-True ($r4.Output -match "VALIDATION_FAIL") "Case 4 must print VALIDATION_FAIL."

    # ============================================================
    # Case 5: Rollback on replacement failure (temp path blocked by a directory)
    # ============================================================
    Write-Output "[Case 5] Rollback on replacement failure..."
    New-Item -ItemType Directory -Path (Join-Path $configRoot "daily-runtime.config.json.switch-tmp") -Force | Out-Null
    $r5 = Invoke-Switch -Profile "beta" -ProfileRoot $profileRoot -ConfigRoot $configRoot
    Assert-True ($r5.ExitCode -eq 2) "Case 5 must exit 2. stdout=$($r5.Output)"
    Assert-True ($r5.Output -match "ROLLED_BACK") "Case 5 must print ROLLED_BACK."
    $parsed5 = Get-Content -LiteralPath $canonicalBrief -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($parsed5.profile.id -eq "beta") "Case 5 rollback must restore the pre-switch canonical (beta)."
    Assert-True (Get-SameBytes $canonicalBrief (Join-Path $profileRoot "beta\daily-brief.config.json")) "Case 5 canonical must byte-equal the pre-switch snapshot."
    Assert-True (Get-SameBytes $canonicalRuntime (Join-Path $profileRoot "beta\daily-runtime.config.json")) "Case 5 runtime canonical must byte-equal the pre-switch snapshot."
    Assert-True (-not (Test-Path -LiteralPath $backupParent)) "Case 5 transaction backup must be removed after successful rollback."
    Remove-Item -LiteralPath (Join-Path $configRoot "daily-runtime.config.json.switch-tmp") -Force

    # ============================================================
    # Case 6: Dual-config consistency after switch
    # ============================================================
    Write-Output "[Case 6] Dual-config consistency..."
    $r6 = Invoke-Switch -Profile "alpha" -ProfileRoot $profileRoot -ConfigRoot $configRoot
    Assert-True ($r6.ExitCode -eq 0) "Case 6 must exit 0. stdout=$($r6.Output)"
    $parsed6a = Get-Content -LiteralPath $canonicalBrief -Raw -Encoding UTF8 | ConvertFrom-Json
    $parsed6b = Get-Content -LiteralPath $canonicalRuntime -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($parsed6a.profile.id -eq "alpha" -and $parsed6b.profile.id -eq "alpha") "Case 6 both canonicals must carry the same profile.id."
    Assert-True (Get-SameBytes $canonicalBrief $snapshotBrief) "Case 6 canonical brief must byte-equal alpha snapshot."
    Assert-True (Get-SameBytes $canonicalRuntime $snapshotRuntime) "Case 6 canonical runtime must byte-equal alpha snapshot."
    Assert-True (-not (Test-Path -LiteralPath $backupParent)) "Case 6 no transaction backup must remain."

    Write-Output ""
    Write-Output "All 6 profile-switch tests PASS."
    Write-Output "PASS"
    exit 0
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
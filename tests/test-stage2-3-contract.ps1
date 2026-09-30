param(
    [switch]$KeepTemp
)

# Stage 2/3 rescue-authority behavior contract tests.
# Covers observable behavior only (status transitions, send gates, updater
# guards). Prompt-string checks live in test-prompts-contract.ps1 (auxiliary).
#
# Reliability notes:
# - Success paths are judged by [OK] output + final status values, never by
#   $LASTEXITCODE (which can carry stale values for & script calls).
# - The email_sent=true -> false rejection surfaces as a terminating error
#   (update-daily-brief-status.ps1 uses Write-Error under
#   $ErrorActionPreference=Stop); we assert it via try/catch plus the final
#   status value staying true.
# - Any uncaught terminating error aborts the test with a non-zero exit, so a
#   real failure cannot pass silently.

$repoRoot = Split-Path -Parent $PSScriptRoot
$previousRuntimeEnv = $env:DAILY_BRIEF_RUNTIME_CONFIG
$tmpDataRoot = $null
$updateScript = Join-Path $repoRoot "scripts\update-daily-brief-status.ps1"
$sendIfReady = Join-Path $repoRoot "scripts\send-if-ready.ps1"
$validatorPath = Join-Path $repoRoot "scripts\validate-daily-brief.ps1"

$tempRoot = Join-Path $PSScriptRoot ".tmp-stage2-3-contract"
if (Test-Path -LiteralPath $tempRoot) {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
$statusRoot = Join-Path $tempRoot "status"
New-Item -ItemType Directory -Path $statusRoot -Force | Out-Null

$allPassed = $true

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        Write-Output "FAIL: $Message"
        $script:allPassed = $false
    }
}

function Write-PatchFile {
    param([string]$Path, [string]$Json)
    [System.IO.File]::WriteAllText($Path, $Json, [System.Text.UTF8Encoding]::new($false))
}

function Get-StatusObject {
    param([string]$File)
    Get-Content -LiteralPath $File -Raw -Encoding UTF8 | ConvertFrom-Json
}

try {

# ================================================================
# Case 1: updater initial object carries the new status fields
# ================================================================
Write-Output "=== Case 1: new status fields in initial object ==="
$output1 = & $updateScript -Date "2026-08-04" -StatusRoot $statusRoot -PatchJson '{"writer_status":"PENDING"}' 2>&1
Assert-True (($output1 -join "`n") -match '\[OK\]') "Case 1: must output [OK]"
$statusFile = Join-Path $statusRoot "2026-08-04.json"
$status1 = Get-StatusObject $statusFile
Assert-True ($status1.blocked_at -eq "") "Case 1: blocked_at default must be empty"
Assert-True ($status1.blocked_reason -eq "") "Case 1: blocked_reason default must be empty"
Assert-True ($status1.post_write_check -eq "NONE") "Case 1: post_write_check default must be NONE"
Assert-True ($status1.manual_review_required -eq $false) "Case 1: manual_review_required default must be false"

# ================================================================
# Case 2: email_sent guard matrix
#   false -> false : allowed
#   false -> true  : allowed
#   true  -> true  : allowed (idempotent)
#   true  -> false : rejected, status stays true
# ================================================================
Write-Output "=== Case 2: email_sent guard matrix ==="
$matrixFile = Join-Path $statusRoot "2026-08-05.json"
$patchM = Join-Path $tempRoot "patch-matrix.json"

# 2a: false -> false is legal
Write-PatchFile $patchM '{"email_sent": false}'
$out2a = & $updateScript -Date "2026-08-05" -StatusRoot $statusRoot -PatchJsonFile $patchM 2>&1
Assert-True (($out2a -join "`n") -match '\[OK\]') "Case 2a: false->false patch must succeed ([OK])"
Assert-True ((Get-StatusObject $matrixFile).email_sent -eq $false) "Case 2a: email_sent must be false"

# 2b: false -> true is legal
Write-PatchFile $patchM '{"email_sent": true}'
$out2b = & $updateScript -Date "2026-08-05" -StatusRoot $statusRoot -PatchJsonFile $patchM 2>&1
Assert-True (($out2b -join "`n") -match '\[OK\]') "Case 2b: false->true patch must succeed ([OK])"
Assert-True ((Get-StatusObject $matrixFile).email_sent -eq $true) "Case 2b: email_sent must be true"

# 2c: true -> true is idempotent and legal
Write-PatchFile $patchM '{"email_sent": true}'
$out2c = & $updateScript -Date "2026-08-05" -StatusRoot $statusRoot -PatchJsonFile $patchM 2>&1
Assert-True (($out2c -join "`n") -match '\[OK\]') "Case 2c: true->true patch must succeed ([OK])"
Assert-True ((Get-StatusObject $matrixFile).email_sent -eq $true) "Case 2c: email_sent must stay true"

# 2d: true -> false must be rejected (terminating error) and status stays true
Write-PatchFile $patchM '{"email_sent": false}'
$rejected2d = $false
try {
    & $updateScript -Date "2026-08-05" -StatusRoot $statusRoot -PatchJsonFile $patchM 2>$null | Out-Null
}
catch {
    $rejected2d = $true
}
Assert-True ($rejected2d) "Case 2d: true->false patch must be rejected (terminating error)"
Assert-True ((Get-StatusObject $matrixFile).email_sent -eq $true) "Case 2d: email_sent must remain true after rejected patch"

# ================================================================
# Case 3: successful Stage 2 style SENDABLE persistence still works
# ================================================================
Write-Output "=== Case 3: SENDABLE persistence via updater ==="
$patch3 = Join-Path $tempRoot "patch3.json"
$patch3Json = @'
{
  "writer_status": "PASS",
  "brief_written": true,
  "validator_status": "PASS",
  "self_check_status": "PASS",
  "reviewer_status": "SKIPPED",
  "gate_status": "SENDABLE",
  "delivery_allowed": true,
  "delivery_reason": "validator_pass_controller_self_check_pass",
  "email_sent": false,
  "post_write_check": "PASS"
}
'@
Write-PatchFile $patch3 $patch3Json
$out3 = & $updateScript -Date "2026-08-04" -StatusRoot $statusRoot -PatchJsonFile $patch3 2>&1
Assert-True (($out3 -join "`n") -match '\[OK\]') "Case 3: SENDABLE patch must succeed ([OK])"
$status3 = Get-StatusObject $statusFile
Assert-True ($status3.gate_status -eq "SENDABLE") "Case 3: gate_status must be SENDABLE"
Assert-True ($status3.delivery_allowed -eq $true) "Case 3: delivery_allowed must be true"
Assert-True ($status3.email_sent -eq $false) "Case 3: email_sent must be false"

# ================================================================
# Case 4: send-if-ready refuses when manual_review_required=true
#         (defense-in-depth: even if all other gate fields say SENDABLE)
# ================================================================
Write-Output "=== Case 4: send-if-ready refuses manual_review_required=true ==="
$tmpConfig = Join-Path $tempRoot "config.json"
# Paths come from the machine-local runtime contract; data_root must live
# outside the skill directory, so use the system temp dir.
$tmpDataRoot = Join-Path ([System.IO.Path]::GetTempPath()) "daily-brief-stage2-3-$PID"
$tmpStatusRoot2 = Join-Path $tmpDataRoot "status"
New-Item -ItemType Directory -Path $tmpStatusRoot2 -Force | Out-Null
$tmpRuntimeConfig = Join-Path $tmpDataRoot "runtime.local.json"
[PSCustomObject]@{
    schema_version = 1
    machine_id     = "test-stage2-3"
    data_root      = $tmpDataRoot
    tools          = [PSCustomObject]@{ email_command = Join-Path $repoRoot "scripts\notify-desktop.ps1" }
} | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $tmpRuntimeConfig -Encoding UTF8
$env:DAILY_BRIEF_RUNTIME_CONFIG = $tmpRuntimeConfig
$cfgObj = [PSCustomObject]@{
    validator_timezone_id = "Tokyo Standard Time"
    email = [PSCustomObject]@{
        subject_format = "yyyy年MM月dd日 早间简报"
    }
}
$cfgObj | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $tmpConfig -Encoding UTF8

# Build a fully-SENDABLE-looking state (wrongly approved) plus manual review flag
$reviewDate = "2026-08-04"
$status4 = [PSCustomObject]@{
    date                   = $reviewDate
    brief_written          = $true
    brief_path             = Join-Path $tempRoot "dummy-brief.md"
    validator_status       = "PASS"
    self_check_status      = "PASS"
    reviewer_status        = "SKIPPED"
    gate_status            = "SENDABLE"
    delivery_allowed       = $true
    delivery_reason        = "validator_pass_controller_self_check_pass"
    email_sent             = $false
    manual_review_required = $true
}
$status4 | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $tmpStatusRoot2 "$reviewDate.json") -Encoding UTF8

$output4 = & $sendIfReady -Date $reviewDate -ConfigPath $tmpConfig 2>&1
Assert-True (($output4 -join "`n") -match 'manual_review_required') "Case 4: send-if-ready must refuse with manual_review_required reason"
Assert-True (-not (($output4 -join "`n") -match 'EMAIL_COMMAND|Email sent')) "Case 4: must NOT reach the email command"

# ================================================================
# Case 5: send-if-ready does NOT block when manual_review_required absent/false
#         (should proceed past the manual-review check to the next gate)
# ================================================================
Write-Output "=== Case 5: no manual-review flag -> not blocked by Case 4 check ==="
$status5 = Get-StatusObject (Join-Path $tmpStatusRoot2 "$reviewDate.json")
$status5.PSObject.Properties.Remove("manual_review_required")
$status5 | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $tmpStatusRoot2 "$reviewDate.json") -Encoding UTF8
$output5 = & $sendIfReady -Date $reviewDate -ConfigPath $tmpConfig 2>&1
Assert-True (-not (($output5 -join "`n") -match 'manual_review_required')) "Case 5: must not hit the manual-review refusal"
Assert-True (($output5 -join "`n") -match 'BRIEF_FILE_MISSING|VALIDATOR_REFAILED|BLOCKED') "Case 5: must be blocked by a later gate, not the manual-review check"
Assert-True (-not (($output5 -join "`n") -match 'EMAIL_COMMAND|Email sent')) "Case 5: must NOT reach the email command"

# ================================================================
# Case 6: successful Stage 3 rescue clears the manual-review flag
#   initial: manual_review_required=true, gate_status=BLOCKED,
#            delivery_allowed=false, email_sent=false, supervisor_status=FAIL
#   rescue patch -> manual_review_required=false, supervisor_status=PASS,
#            gate_status=SENDABLE, delivery_allowed=true, email_sent=false
#   send-if-ready must NOT refuse on manual-review anymore (later gate only)
# ================================================================
Write-Output "=== Case 6: successful rescue restores SENDABLE and clears manual-review ==="
$rescueDate = "2026-08-06"
$status6 = [PSCustomObject]@{
    date                   = $rescueDate
    brief_written          = $true
    brief_path             = Join-Path $tempRoot "dummy-brief.md"
    validator_status       = "FAIL"
    self_check_status      = "FAIL"
    reviewer_status        = "SKIPPED"
    gate_status            = "BLOCKED"
    delivery_allowed       = $false
    delivery_reason        = "p1_missing_specific_source_links"
    email_sent             = $false
    manual_review_required = $true
    supervisor_status      = "FAIL"
    supervisor_action      = "blocked: P1 missing specific source links"
    blocked_at             = "2026-08-04T08:23:14+09:00"
    blocked_reason         = "p1_missing_specific_source_links"
    error                  = "P1: 3 BBC URLs point to homepage"
    updated_at             = "2026-08-04T08:23:14+09:00"
}
$status6 | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $tmpStatusRoot2 "$rescueDate.json") -Encoding UTF8

# Stage 3 successful rescue patch (the §7 SENDABLE patch with status recovery)
$patch6 = Join-Path $tempRoot "patch6.json"
$patch6Json = @'
{
  "writer_status": "PASS",
  "validator_status": "PASS",
  "self_check_status": "PASS",
  "reviewer_status": "SKIPPED",
  "gate_status": "SENDABLE",
  "delivery_allowed": true,
  "delivery_reason": "validator_pass_controller_self_check_pass",
  "email_sent": false,
  "supervisor_status": "PASS",
  "manual_review_required": false,
  "supervisor_action": "rescued: re-verified BBC items, replaced homepage URLs",
  "blocked_reason": "",
  "error": null
}
'@
Write-PatchFile $patch6 $patch6Json
$out6 = & $updateScript -Date $rescueDate -StatusRoot $tmpStatusRoot2 -PatchJsonFile $patch6 2>&1
Assert-True (($out6 -join "`n") -match '\[OK\]') "Case 6: rescue patch must succeed ([OK])"
$rescueStatus = Get-StatusObject (Join-Path $tmpStatusRoot2 "$rescueDate.json")
Assert-True ($rescueStatus.manual_review_required -eq $false) "Case 6: manual_review_required must be false after successful rescue"
Assert-True ($rescueStatus.supervisor_status -eq "PASS") "Case 6: supervisor_status must be PASS after successful rescue"
Assert-True ($rescueStatus.gate_status -eq "SENDABLE") "Case 6: gate_status must be SENDABLE"
Assert-True ($rescueStatus.delivery_allowed -eq $true) "Case 6: delivery_allowed must be true"
Assert-True ($rescueStatus.email_sent -eq $false) "Case 6: email_sent must stay false"
Assert-True ($rescueStatus.blocked_reason -eq "") "Case 6: blocked_reason must be cleared (BLOCKED resolved)"
Assert-True ($null -eq $rescueStatus.error) "Case 6: error must be cleared (null) after successful rescue"
Assert-True ($rescueStatus.supervisor_action -match 'rescued') "Case 6: supervisor_action must be updated"
Assert-True ($rescueStatus.blocked_at -eq "2026-08-04T08:23:14+09:00") "Case 6: blocked_at must be kept as history"

# send-if-ready must now pass the manual-review check and be stopped only by a later gate
$output6 = & $sendIfReady -Date $rescueDate -ConfigPath $tmpConfig 2>&1
Assert-True (-not (($output6 -join "`n") -match 'manual_review_required')) "Case 6: send-if-ready must not refuse on manual-review flag after rescue"
Assert-True (($output6 -join "`n") -match 'BRIEF_FILE_MISSING|VALIDATOR_REFAILED|BLOCKED') "Case 6: must be blocked by a later gate (no real send)"
Assert-True (-not (($output6 -join "`n") -match 'EMAIL_COMMAND|Email sent')) "Case 6: must NOT reach the email command"

}
finally {
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $previousRuntimeEnv
    if (-not $KeepTemp) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        if ($tmpDataRoot) { Remove-Item -LiteralPath $tmpDataRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

if ($allPassed) {
    Write-Output "PASS"
    exit 0
}
else {
    Write-Output "FAIL"
    exit 1
}

param(
    [switch]$KeepTemp
)

# Stage 2/3 rescue-authority behavior contract tests.
# Covers observable behavior only (status transitions, send gates, updater
# guards). Prompt-string checks live in test-prompts-contract.ps1 (auxiliary).

$repoRoot = Split-Path -Parent $PSScriptRoot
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

try {

# ================================================================
# Case 1: updater initial object carries the new status fields
# ================================================================
Write-Output "=== Case 1: new status fields in initial object ==="
$output1 = & $updateScript -Date "2026-08-04" -StatusRoot $statusRoot -PatchJson '{"writer_status":"PENDING"}' 2>&1
Assert-True (($output1 -join "`n") -match '\[OK\]') "Case 1: must output [OK]"
$statusFile = Join-Path $statusRoot "2026-08-04.json"
$status1 = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-True ($status1.blocked_at -eq "") "Case 1: blocked_at default must be empty"
Assert-True ($status1.blocked_reason -eq "") "Case 1: blocked_reason default must be empty"
Assert-True ($status1.post_write_check -eq "NONE") "Case 1: post_write_check default must be NONE"
Assert-True ($status1.manual_review_required -eq $false) "Case 1: manual_review_required default must be false"

# ================================================================
# Case 2: email_sent=true must reject patch that resets to false
# ================================================================
Write-Output "=== Case 2: email_sent=true cannot be patched back to false ==="
$patch2 = Join-Path $tempRoot "patch2.json"
Write-PatchFile $patch2 '{"email_sent": false}'
$before = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
$exit2 = 0
try { & $updateScript -Date "2026-08-04" -StatusRoot $statusRoot -PatchJsonFile $patch2 2>$null | Out-Null; $exit2 = $LASTEXITCODE } catch { $exit2 = 1 }
$after = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-True ($exit2 -ne 0) "Case 2: updater must reject email_sent=false patch (exit=$exit2)"
Assert-True ($before.email_sent -eq $false -and $after.email_sent -eq $false) "Case 2: status unchanged when rejected"

# First set email_sent=true, then try to reset it
Write-PatchFile $patch2 '{"email_sent": true}'
& $updateScript -Date "2026-08-04" -StatusRoot $statusRoot -PatchJsonFile $patch2 2>&1 | Out-Null
$sent = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-True ($sent.email_sent -eq $true) "Case 2 setup: email_sent must be true now"
Write-PatchFile $patch2 '{"email_sent": false}'
$exit2b = 0
try { & $updateScript -Date "2026-08-04" -StatusRoot $statusRoot -PatchJsonFile $patch2 2>$null | Out-Null; $exit2b = $LASTEXITCODE } catch { $exit2b = 1 }
$after2b = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-True ($exit2b -ne 0) "Case 2: updater must reject resetting email_sent=true to false (exit=$exit2b)"
Assert-True ($after2b.email_sent -eq $true) "Case 2: email_sent must remain true after rejected patch"

# ================================================================
# Case 3: email_sent=true -> true is idempotent and allowed
# ================================================================
Write-Output "=== Case 3: email_sent=true -> true idempotent ==="
Write-PatchFile $patch2 '{"email_sent": true}'
$output3 = & $updateScript -Date "2026-08-04" -StatusRoot $statusRoot -PatchJsonFile $patch2 2>&1
$after3 = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-True (($output3 -join "`n") -match '\[OK\]') "Case 3: true->true patch must succeed ([OK])"
Assert-True ($after3.email_sent -eq $true) "Case 3: email_sent must stay true"

# ================================================================
# Case 4: send-if-ready refuses when manual_review_required=true
#         (defense-in-depth: even if all other gate fields say SENDABLE)
# ================================================================
Write-Output "=== Case 4: send-if-ready refuses manual_review_required=true ==="
$tmpConfig = Join-Path $tempRoot "config.json"
$tmpStatusRoot2 = Join-Path $tempRoot "status2"
New-Item -ItemType Directory -Path $tmpStatusRoot2 -Force | Out-Null
$cfgObj = [PSCustomObject]@{
    validator_timezone_id = "Tokyo Standard Time"
    status = [PSCustomObject]@{ root = $tmpStatusRoot2 }
    validator = [PSCustomObject]@{ path = $validatorPath }
    email = [PSCustomObject]@{
        command = Join-Path $repoRoot "scripts\notify-desktop.ps1"
        subject_format = "yyyy年MM月dd日 早间简报"
    }
}
$cfgObj | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $tmpConfig -Encoding UTF8

# Build a fully-SENDABLE-looking state (wrongly approved) plus manual review flag
$reviewDate = "2026-08-04"
$status4 = [PSCustomObject]@{
    date                = $reviewDate
    brief_written       = $true
    brief_path          = Join-Path $tempRoot "dummy-brief.md"
    validator_status    = "PASS"
    self_check_status   = "PASS"
    reviewer_status     = "SKIPPED"
    gate_status         = "SENDABLE"
    delivery_allowed    = $true
    delivery_reason     = "validator_pass_controller_self_check_pass"
    email_sent          = $false
    manual_review_required = $true
}
$status4 | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $tmpStatusRoot2 "$reviewDate.json") -Encoding UTF8

$output4 = & $sendIfReady -Date $reviewDate -ConfigPath $tmpConfig 2>&1
$exit4 = $LASTEXITCODE
Assert-True (($output4 -join "`n") -match 'manual_review_required') "Case 4: send-if-ready must refuse with manual_review_required reason"
Assert-True ($exit4 -eq 1) "Case 4: send-if-ready must exit 1 (exit=$exit4)"

# ================================================================
# Case 5: send-if-ready does NOT block when manual_review_required absent/false
#         (should proceed past the manual-review check to the next gate)
# ================================================================
Write-Output "=== Case 5: no manual-review flag -> not blocked by Case 4 check ==="
$status5 = Get-Content -LiteralPath (Join-Path $tmpStatusRoot2 "$reviewDate.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$status5.PSObject.Properties.Remove("manual_review_required")
$status5 | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $tmpStatusRoot2 "$reviewDate.json") -Encoding UTF8
$output5 = & $sendIfReady -Date $reviewDate -ConfigPath $tmpConfig 2>&1
$exit5 = $LASTEXITCODE
Assert-True (-not (($output5 -join "`n") -match 'manual_review_required')) "Case 5: must not hit the manual-review refusal"
Assert-True (($output5 -join "`n") -match 'BRIEF_FILE_MISSING|VALIDATOR_REFAILED|BLOCKED') "Case 5: must be blocked by a later gate, not the manual-review check"

}
finally {
    if (-not $KeepTemp) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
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

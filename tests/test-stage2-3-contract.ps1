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
. (Join-Path $PSScriptRoot "lib/test-config.ps1")
$previousRuntimeEnv = $env:DAILY_BRIEF_RUNTIME_CONFIG
$tmpDataRoot = $null
$updateScript = Join-Path $repoRoot "scripts\update-daily-brief-status.ps1"
$sendIfReady = Join-Path $repoRoot "scripts\send-if-ready.ps1"
$validatorPath = Join-Path $repoRoot "scripts\validate-daily-brief.ps1"

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-stage2-3-contract-" + [guid]::NewGuid().ToString("N"))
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

# Mirrors the writer-patch.json written by scripts/finalize-daily-brief.ps1
# -Mode Approve (ordered hashtable -> ConvertTo-Json). -OmitBriefPath reproduces the old
# template that left brief_path out.
function Write-Stage2Patch {
    param([string]$Path, [string]$BriefPath, [switch]$OmitBriefPath)
    $patch = [ordered]@{
        writer_status     = "PASS"
        brief_written     = $true
        brief_path        = $BriefPath
        validator_status  = "PASS"
        self_check_status = "PASS"
        gate_status       = "SENDABLE"
        delivery_allowed  = $true
        delivery_reason   = "validator_pass_controller_self_check_pass"
        email_sent        = $false
        post_write_check  = "PASS"
    }
    if ($OmitBriefPath) { $patch.Remove("brief_path") }
    Write-PatchFile $Path ($patch | ConvertTo-Json)
}

try {

# ================================================================
# Case 1: updater initial object carries the new status fields
# ================================================================
Write-Output "=== Case 1: new status fields in initial object ==="
$patch1 = Join-Path $statusRoot "patch-case1.json"
Write-PatchFile $patch1 '{"writer_status":"PENDING"}'
$output1 = & $updateScript -Date "2026-08-04" -StatusRoot $statusRoot -PatchJsonFile $patch1 2>&1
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
$brief3Dir = Join-Path $tempRoot "2026-08"
New-Item -ItemType Directory -Path $brief3Dir -Force | Out-Null
$brief3 = Join-Path $brief3Dir "2026-08-04-早间简报.md"
Write-PatchFile $brief3 "# 2026年08月04日 早间简报`n"
$patch3 = Join-Path $tempRoot "patch3.json"
Write-Stage2Patch $patch3 -BriefPath $brief3
$out3 = & $updateScript -Date "2026-08-04" -StatusRoot $statusRoot -PatchJsonFile $patch3 2>&1
Assert-True (($out3 -join "`n") -match '\[OK\]') "Case 3: SENDABLE patch must succeed ([OK])"
$status3 = Get-StatusObject $statusFile
Assert-True ($status3.gate_status -eq "SENDABLE") "Case 3: gate_status must be SENDABLE"
Assert-True ($status3.delivery_allowed -eq $true) "Case 3: delivery_allowed must be true"
Assert-True ($status3.email_sent -eq $false) "Case 3: email_sent must be false"
Assert-True ($status3.brief_path -eq $brief3) "Case 3: brief_path must be persisted with the Windows path intact"
Assert-True (Test-Path -LiteralPath $status3.brief_path -PathType Leaf) "Case 3: persisted brief_path must name the existing brief"

# ================================================================
# Case 3b/3c: a SENDABLE patch without a usable brief_path is rejected
#   3b: old template (no brief_path) on a fresh status
#   3c: brief_path naming a file that does not exist
#   Both: terminating error, no SENDABLE status written.
# ================================================================
Write-Output "=== Case 3b/3c: SENDABLE without usable brief_path is rejected ==="
$patch3b = Join-Path $tempRoot "patch3b.json"
Write-Stage2Patch $patch3b -OmitBriefPath
$rejected3b = $false
try {
    & $updateScript -Date "2026-08-07" -StatusRoot $statusRoot -PatchJsonFile $patch3b 2>$null | Out-Null
}
catch {
    $rejected3b = ($_.Exception.Message -match 'brief_path')
}
Assert-True ($rejected3b) "Case 3b: SENDABLE patch without brief_path must be rejected with a brief_path error"
Assert-True (-not (Test-Path -LiteralPath (Join-Path $statusRoot "2026-08-07.json"))) "Case 3b: rejected patch must not write a status file"

$patch3c = Join-Path $tempRoot "patch3c.json"
Write-Stage2Patch $patch3c -BriefPath (Join-Path $brief3Dir "missing-早间简报.md")
$rejected3c = $false
try {
    & $updateScript -Date "2026-08-08" -StatusRoot $statusRoot -PatchJsonFile $patch3c 2>$null | Out-Null
}
catch {
    $rejected3c = ($_.Exception.Message -match 'brief_path')
}
Assert-True ($rejected3c) "Case 3c: SENDABLE patch with a missing brief file must be rejected"
Assert-True (-not (Test-Path -LiteralPath (Join-Path $statusRoot "2026-08-08.json"))) "Case 3c: rejected patch must not write a status file"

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
# Fake email tool: records its arguments, sends nothing.
$mailMarker = Join-Path $tempRoot "mail-sent.txt"
$fakeMail = Join-Path $tempRoot "fake-mail.ps1"
Write-PatchFile $fakeMail "[System.IO.File]::WriteAllText('$mailMarker', (`$args -join '|'), [System.Text.UTF8Encoding]::new(`$false)); exit 0"
[PSCustomObject]@{
    schema_version = 1
    machine_id     = "test-stage2-3"
    data_root      = $tmpDataRoot
    config_root    = (New-TestConfigRoot (Join-Path $tmpDataRoot "personal-config"))
    tools          = [PSCustomObject]@{ email_command = $fakeMail }
} | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $tmpRuntimeConfig -Encoding UTF8
# Non-empty placeholder brief for Cases 4-6: it exists but fails the validator,
# so send-if-ready stops at the validator re-check, never at the email tool.
$dummyBrief = Join-Path $tempRoot "dummy-brief.md"
Write-PatchFile $dummyBrief "placeholder, not a valid brief`n"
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
    gate_status            = "SENDABLE"
    delivery_allowed       = $true
    delivery_reason        = "validator_pass_controller_self_check_pass"
    email_sent             = $false
    error                  = $null
    updated_at             = ""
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
Assert-True (($output5 -join "`n") -match 'VALIDATOR_REFAILED') "Case 5: must be blocked by the validator re-check, not the manual-review check"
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
Assert-True (($output6 -join "`n") -match 'VALIDATOR_REFAILED') "Case 6: must be blocked by the validator re-check (no real send)"
Assert-True (-not (($output6 -join "`n") -match 'EMAIL_COMMAND|Email sent')) "Case 6: must NOT reach the email command"
Assert-True (-not (Test-Path -LiteralPath $mailMarker)) "Cases 4-6: the email tool must never be called"

# ================================================================
# Case 7: Stage 2 end to end - a validator-passing brief at the formal
#   output path, the writer-patch.json persisted through the updater,
#   then send-if-ready. It must send (no BRIEF_FILE_MISSING) and set
#   email_sent=true.
# ================================================================
Write-Output "=== Case 7: Stage 2 SENDABLE persistence reaches send-if-ready ==="
$sendDate = "2026-06-05"
$sendMonth = Join-Path $tmpDataRoot "2026-06"
New-Item -ItemType Directory -Path $sendMonth -Force | Out-Null
$formalBrief = Join-Path $sendMonth "$sendDate-早间简报.md"
$formalBriefContent = @"
# 2026年06月05日（星期五）早间简报

## 🌤 今日天气

### 大阪·八尾

- 天气：晴
- 气温：最高 25℃ / 最低 18℃
- 降水概率：上午 10%，下午 20%
- 带伞建议：无需带伞
- 预警/注意报：无
- 来源：[测试天气来源](https://example.com/weather)

## 📰 今日要闻

1. **测试新闻** — 已由来源正文支持。[来源](https://example.com/news)

## 📖 今日值得读

今日未启用深度阅读推荐。

## 💬 今日寄语

把注意力留给今天真正重要的一件事。
"@
Write-PatchFile $formalBrief $formalBriefContent
$null = & $validatorPath -FilePath $formalBrief -ExpectedDate $sendDate -TimeZone "Tokyo Standard Time" 2>&1
Assert-True ($LASTEXITCODE -eq 0) "Case 7: fixture brief must pass the validator"

$patch7 = Join-Path $tempRoot "writer-patch.json"
Write-Stage2Patch $patch7 -BriefPath $formalBrief
$out7 = & $updateScript -Date $sendDate -StatusRoot $tmpStatusRoot2 -PatchJsonFile $patch7 2>&1
Assert-True (($out7 -join "`n") -match '\[OK\]') "Case 7: Stage 2 SENDABLE patch must succeed ([OK])"
$sendStatusFile = Join-Path $tmpStatusRoot2 "$sendDate.json"
Assert-True ((Get-StatusObject $sendStatusFile).brief_path -eq $formalBrief) "Case 7: persisted brief_path must be the formal brief path"

$output7 = & $sendIfReady -Date $sendDate -ConfigPath $tmpConfig 2>&1
$output7Text = $output7 -join "`n"
Assert-True (-not ($output7Text -match 'BRIEF_FILE_MISSING')) "Case 7: send-if-ready must not report BRIEF_FILE_MISSING: $output7Text"
Assert-True ($output7Text -match 'Email sent successfully') "Case 7: send-if-ready must send: $output7Text"
Assert-True ((Get-StatusObject $sendStatusFile).email_sent -eq $true) "Case 7: email_sent must be true after send"
Assert-True ((Test-Path -LiteralPath $mailMarker) -and ([System.IO.File]::ReadAllText($mailMarker) -match [regex]::Escape("--body-file|$formalBrief"))) "Case 7: the email tool must receive the formal brief as --body-file"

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

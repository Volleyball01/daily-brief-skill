<#
.SYNOPSIS
  Independent recovery job for daily-brief (config schedule.recovery).

.DESCRIPTION
  Called by the scheduler at config schedule.recovery. Does NOT depend on
  the main task session. Does nothing when config recovery.enabled=false;
  does not send when send_if_ready.enabled=false (AUTO_SEND_DISABLED).
  Checks today's status, recovers if possible, cleans up on success,
  notifies desktop on failure.

.PARAMETER Date
  Date in yyyy-MM-dd format. Defaults to today in the config timezone.

  Paths (output / status roots, validator) come from the machine-local
  runtime contract (scripts/lib/runtime-paths.ps1). If runtime.local.json is
  missing or invalid, recovery notifies the desktop and exits 2 with
  RUNTIME_CONFIG_ERROR; it never guesses paths.

.PARAMETER ConfigPath
  Path to daily-brief.config.json (settings only, no paths). Default: the
  skill's own config/daily-brief.config.json.

.PARAMETER DryRun
  Simulate recovery without making changes.

.EXAMPLE
  .\recover-daily-brief.ps1 -Date "2026-06-18" -DryRun

.EXAMPLE
  .\recover-daily-brief.ps1
#>

param(
    [Parameter(Mandatory = $false)]
    [string]$Date,

    [Parameter(Mandatory = $false)]
    [string]$ConfigPath,

    [Parameter(Mandatory = $false)]
    [switch]$DryRun,

    # Defensive compatibility for pwsh -File argument binding edge cases.
    # In some Hana cron/tool invocations, named args after -File are delivered
    # as positional tokens, e.g. -Date 2026-07-06 becomes Date='-Date',
    # ConfigPath='2026-07-06'. Keep accepting the normal PowerShell contract,
    # then normalize malformed positional tokens before any side effect.
    [Parameter(ValueFromRemainingArguments = $true)]
    [object[]]$RemainingArgs
)

$ErrorActionPreference = "Stop"

function ConvertTo-RecoveryArgs {
    param(
        [string]$BoundDate,
        [string]$BoundConfigPath,
        [bool]$BoundDryRun,
        [object[]]$Rest
    )

    $tokens = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($BoundDate)) { $tokens.Add($BoundDate) }
    if (-not [string]::IsNullOrWhiteSpace($BoundConfigPath)) { $tokens.Add($BoundConfigPath) }
    if ($null -ne $Rest) {
        foreach ($item in $Rest) {
            if ($null -ne $item) { $tokens.Add([string]$item) }
        }
    }

    $result = [pscustomobject]@{
        Date = $BoundDate
        ConfigPath = $BoundConfigPath
        DryRun = $BoundDryRun
    }

    $looksMalformed =
        ($tokens.Count -gt 0 -and $tokens[0] -match '^-') -or
        ($tokens -contains '-Date') -or
        ($tokens -contains '-RunDate') -or
        ($tokens -contains '-ConfigPath') -or
        ($tokens -contains '-DryRun')

    if (-not $looksMalformed) {
        return $result
    }

    $result.Date = $null
    $result.ConfigPath = $null
    $result.DryRun = $BoundDryRun

    for ($i = 0; $i -lt $tokens.Count; $i++) {
        $token = $tokens[$i]

        if ($token -match '^-Date:(.+)$' -or $token -match '^-RunDate:(.+)$') {
            $result.Date = $Matches[1]
            continue
        }
        if ($token -match '^-ConfigPath:(.+)$') {
            $result.ConfigPath = $Matches[1]
            continue
        }

        switch -Regex ($token) {
            '^-Date$|^-RunDate$' {
                if ($i + 1 -lt $tokens.Count) {
                    $i++
                    $result.Date = $tokens[$i]
                }
                continue
            }
            '^-ConfigPath$' {
                if ($i + 1 -lt $tokens.Count) {
                    $i++
                    $result.ConfigPath = $tokens[$i]
                }
                continue
            }
            '^-DryRun$' {
                $result.DryRun = $true
                continue
            }
            default {
                if ($token -match '^\d{4}-\d{2}-\d{2}$' -and [string]::IsNullOrWhiteSpace($result.Date)) {
                    $result.Date = $token
                }
                elseif (-not ($token -match '^-') -and [string]::IsNullOrWhiteSpace($result.ConfigPath)) {
                    $result.ConfigPath = $token
                }
            }
        }
    }

    return $result
}

$normalizedArgs = ConvertTo-RecoveryArgs -BoundDate $Date -BoundConfigPath $ConfigPath -BoundDryRun $DryRun.IsPresent -Rest $RemainingArgs
$Date = $normalizedArgs.Date
$ConfigPath = $normalizedArgs.ConfigPath
$DryRun = [switch]$normalizedArgs.DryRun

$notifyScript = Join-Path $PSScriptRoot "notify-desktop.ps1"
. (Join-Path (Join-Path $PSScriptRoot "lib") "runtime-paths.ps1")

# Settings first (skill-internal, self-discovered): whether recovery runs at
# all is a user preference (config recovery.enabled, Issue #37 config
# authority), so a disabled recovery stays silent even on a machine whose
# runtime is not set up.
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path (Join-Path (Get-DailyBriefSkillRoot) "config") "daily-brief.config.json"
}

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    throw "ConfigPath 文件不存在: '$ConfigPath'。请传入 daily-brief.config.json 的绝对路径，或省略 -ConfigPath 使用默认配置。"
}

$config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json

if ($config.recovery.enabled -eq $false) {
    Write-Output "RECOVERY_DISABLED_BY_CONFIG: recovery.enabled=false in '$ConfigPath'. No check, no send, no notification."
    exit 0
}

# Resolve machine-local runtime paths (fail closed; never guess paths).
# Recovery is the last safety net, so a broken runtime config is surfaced as
# a desktop notification as well.
try {
    $runtime = Resolve-DailyBriefRuntime -Stage "recovery"
}
catch {
    $runtimeError = $_.Exception.Message
    if (-not $DryRun -and (Test-Path -LiteralPath $notifyScript)) {
        try { & $notifyScript -Title "Daily Brief 运行配置错误" -Message $runtimeError -Level "error" 2>&1 | Out-Null } catch { }
    }
    Write-Output $runtimeError
    exit 2
}

# Automatic delivery is a user preference (send_if_ready.enabled). When it is
# off, an approved brief stays approved and unsent: that is the user's choice,
# not a failure to notify about.
$autoSend = -not ($config.send_if_ready.enabled -eq $false)
$collectorAt = [string]$config.schedule.collector
$recoveryAt = [string]$config.schedule.recovery

# Resolve date
if ([string]::IsNullOrWhiteSpace($Date)) {
    try {
        $tz = [System.TimeZoneInfo]::FindSystemTimeZoneById($config.validator_timezone_id)
        $jstNow = [System.TimeZoneInfo]::ConvertTimeFromUtc([DateTime]::UtcNow, $tz)
        $Date = $jstNow.ToString("yyyy-MM-dd")
    }
    catch {
        $Date = (Get-Date).ToString("yyyy-MM-dd")
    }
}

# Validate resolved date before any string operations
if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') {
    throw "日期格式无效: '$Date'，期望格式 yyyy-MM-dd。请检查 config.validator_timezone_id 或手动指定 -Date 参数。"
}

if ($DryRun) {
    Write-Output "=== DRY RUN: recover-daily-brief for $Date ==="
}

$sendIfReadyScript = $runtime.send_if_ready.command
$validatorPath = $runtime.validator.path
$statusDir = $runtime.status.root
$statusFile = Join-Path $statusDir "$Date.json"
$outputRoot = $runtime.output.root
$monthFolder = $Date.Substring(0, 7)  # yyyy-MM
$briefFile = Join-Path $outputRoot $monthFolder "$Date-早间简报.md"
$faultReportFile = Join-Path $outputRoot $monthFolder "$Date-早间简报-故障报告.md"

function Write-Notify {
    param([string]$Title, [string]$Message, [string]$Level = "warn")

    if ($DryRun) {
        Write-Output "[DRY-RUN] Would notify: $Title — $Message"
        return
    }
    if (Test-Path -LiteralPath $notifyScript) {
        & $notifyScript -Title $Title -Message $Message -Level $Level 2>&1 | Out-Null
    }
    else {
        Write-Output "[$Level] $Title — $Message"
    }
}

function Invoke-UpdateStatus {
    param(
        [string]$Field,
        $Value
    )
    if ($DryRun) {
        Write-Output "[DRY-RUN] Would update status: $Field = $Value"
        return
    }
    $updateScript = Join-Path $PSScriptRoot "update-status.ps1"
    if (Test-Path -LiteralPath $updateScript) {
        & $updateScript -Date $Date -StatusRoot $statusDir -Error $null 2>&1 | Out-Null
        # Re-read and update specific field
        $tmpStatusFile = Join-Path $statusDir "$Date.json"
        if (Test-Path -LiteralPath $tmpStatusFile) {
            $tmpStatus = Get-Content -LiteralPath $tmpStatusFile -Raw -Encoding UTF8 | ConvertFrom-Json
            $tmpStatus.$Field = $Value
            $tmpStatus.updated_at = (Get-Date -Format "o")
            $json = $tmpStatus | ConvertTo-Json -Depth 3
            [System.IO.File]::WriteAllText($tmpStatusFile, $json, [System.Text.UTF8Encoding]::new($false))
        }
    }
}

# ============================================================
# A. Status file does not exist
# ============================================================
if (-not (Test-Path -LiteralPath $statusFile)) {
    if (Test-Path -LiteralPath $briefFile) {
        # Brief exists but no status file
        Write-Output "BRIEF_EXISTS_NO_STATUS: $briefFile"
        Write-Output "Cannot confirm whether email was sent. Not auto-sending."
        Write-Notify -Title "早间简报状态缺失" -Message "简报文件存在但缺少状态文件，无法确认是否已发送。请手动检查。" -Level warn
        exit 1
    }
    else {
        # No brief, no status
        Write-Output "NO_BRIEF_NO_STATUS: $briefFile does not exist"
        Write-Notify -Title "早间简报主任务可能未启动" -Message "$collectorAt 主任务可能未启动或过早失败。请检查 cron 日志。" -Level error
        exit 1
    }
}

# Read status
$status = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json

# ============================================================
# B. email_sent=true → success cleanup
# ============================================================
if ($status.email_sent -eq $true) {
    Write-Output "EMAIL_ALREADY_SENT: $Date. Cleaning up status file."
    if (-not $DryRun) {
        Remove-Item -LiteralPath $statusFile -Force
        Write-Output "Status file deleted: $statusFile"
    }
    else {
        Write-Output "[DRY-RUN] Would delete status file: $statusFile"
    }
    exit 0
}

# ============================================================
# C. delivery_allowed=true + gate_status=SENDABLE → send
# ============================================================
if ($status.delivery_allowed -eq $true -and $status.gate_status -eq "SENDABLE" -and $status.validator_status -eq "PASS") {
    Write-Output "CONDITIONS_MET: delivery_allowed=true, gate_status=SENDABLE, validator=PASS"

    if (-not $autoSend) {
        Write-Output "AUTO_SEND_DISABLED: send_if_ready.enabled=false in config. The approved brief is kept unsent and the status is kept; no notification."
        exit 0
    }

    if ($DryRun) {
        Write-Output "[DRY-RUN] Would call send-if-ready.ps1 for $Date"
        Write-Output "[DRY-RUN] On success: would delete $statusFile"
        exit 0
    }

    & $sendIfReadyScript -Date $Date -ConfigPath $ConfigPath 2>&1
    $sendResult = $LASTEXITCODE

    if ($sendResult -eq 0) {
        # Success: delete status
        Remove-Item -LiteralPath $statusFile -Force
        Write-Output "STATUS_CLEANUP: status file deleted after successful send."
        exit 0
    }
    else {
        # Send failed
        Write-Output "SEND_FAILED: send-if-ready exited with code $sendResult"
        Write-Notify -Title "早间简报补发失败" -Message "send-if-ready 发送失败，请检查状态文件。" -Level error
        exit 1
    }
}

# ============================================================
# D. validator PASS but gate_status=PENDING or reviewer_status=PENDING
# ============================================================
if ($status.validator_status -eq "PASS" -and ($status.gate_status -eq "PENDING" -or $status.reviewer_status -eq "PENDING")) {
    Write-Output "RECOVERY_MECHANICAL_CHECK: validator PASS, but gate/reviewer still PENDING."
    Write-Output "Re-running validator only. Recovery does not perform content P0/P1 review."

    # Mechanical check only: verify brief exists and re-run validator.
    if (-not (Test-Path -LiteralPath $briefFile)) {
        Write-Output "MECHANICAL_CHECK_FAIL: brief file missing at $briefFile"
        if (-not $DryRun) {
            Invoke-UpdateStatus -Field "self_check_status" -Value "FAIL"
            Invoke-UpdateStatus -Field "gate_status" -Value "BLOCKED"
            Invoke-UpdateStatus -Field "delivery_allowed" -Value $false
            Invoke-UpdateStatus -Field "delivery_reason" -Value "blocked_recovery_brief_missing"
            Invoke-UpdateStatus -Field "error" -Value "Recovery self-check: brief file missing"
        }
        Write-Notify -Title "早间简报自检失败" -Message "简报文件缺失，无法补发。" -Level error
        exit 1
    }

    # Re-run validator
    $vOutput = & $validatorPath -FilePath $briefFile -ExpectedDate $Date -TimeZone $config.validator_timezone_id 2>&1
    $vPassed = ($LASTEXITCODE -eq 0)

    if (-not $vPassed) {
        Write-Output "MECHANICAL_CHECK_FAIL: validator re-run FAILED"
        if (-not $DryRun) {
            Invoke-UpdateStatus -Field "self_check_status" -Value "FAIL"
            Invoke-UpdateStatus -Field "gate_status" -Value "BLOCKED"
            Invoke-UpdateStatus -Field "delivery_allowed" -Value $false
            Invoke-UpdateStatus -Field "delivery_reason" -Value "blocked_recovery_validator_fail"
            Invoke-UpdateStatus -Field "error" -Value "Recovery self-check: validator re-run failed"
        }
        Write-Notify -Title "早间简报自检失败" -Message "validator 重新检查未通过，请查看状态文件。" -Level error
        exit 1
    }

    # Mechanical check passed, but this does not prove content has no P0/P1 issue.
    if (-not $DryRun) {
        Invoke-UpdateStatus -Field "self_check_status" -Value "SKIPPED"
        Invoke-UpdateStatus -Field "gate_status" -Value "PENDING"
        Invoke-UpdateStatus -Field "delivery_allowed" -Value $false
        Invoke-UpdateStatus -Field "delivery_reason" -Value "manual_review_required_after_mechanical_check"
        Invoke-UpdateStatus -Field "error" -Value "Recovery mechanical check passed, but reviewer/gate is still pending"
    }

    Write-Output "MECHANICAL_CHECK_PASS: validator passed; manual content review is still required."
    Write-Notify -Title "早间简报待人工确认" -Message "validator 已通过，但内容审查/发送门禁仍未完成，未自动补发。" -Level warn

    if ($DryRun) {
        Write-Output "[DRY-RUN] Would keep status as PENDING and skip send-if-ready."
    }
    exit 1
}

# ============================================================
# E. validator FAIL → attempt mechanical fix once
# ============================================================
if ($status.validator_status -eq "FAIL" -or $status.validator_status -eq "PENDING") {
    if (-not (Test-Path -LiteralPath $briefFile)) {
        Write-Output "VALIDATOR_FAIL_NO_FILE: $briefFile does not exist"
        Write-Notify -Title "早间简报未生成" -Message "$recoveryAt 仍未生成简报文件，主任务可能失败。" -Level error
        exit 1
    }

    Write-Output "VALIDATOR_FAIL: attempting mechanical fix once..."

    # Read the brief
    $content = Get-Content -LiteralPath $briefFile -Raw -Encoding UTF8
    $originalContent = $content
    $fixed = $false

    # Re-run validator to get current errors
    $vOutput = & $validatorPath -FilePath $briefFile -ExpectedDate $Date -TimeZone $config.validator_timezone_id 2>&1
    $vPassed = ($LASTEXITCODE -eq 0)

    if ($vPassed) {
        Write-Output "STALE_VALIDATOR_STATUS: validator passes now, but status was $($status.validator_status)."

        if (-not $DryRun) {
            Invoke-UpdateStatus -Field "brief_written" -Value $true
            Invoke-UpdateStatus -Field "validator_status" -Value "PASS"
            Invoke-UpdateStatus -Field "self_check_status" -Value "SKIPPED"
            Invoke-UpdateStatus -Field "gate_status" -Value "PENDING"
            Invoke-UpdateStatus -Field "delivery_allowed" -Value $false
            Invoke-UpdateStatus -Field "delivery_reason" -Value "manual_review_required_after_stale_validator_status"
            Invoke-UpdateStatus -Field "error" -Value "Recovery found validator status was stale; manual content gate still required"
        }

        Write-Notify -Title "早间简报待人工确认" -Message "validator 已恢复通过，但内容审查/发送门禁仍未完成，未自动补发。" -Level warn

        if ($DryRun) {
            Write-Output "[DRY-RUN] Would update stale validator status to PASS, keep gate PENDING, and skip send-if-ready."
        }
        exit 1
    }
    else {
        # Attempt fixes for common mechanical issues
        # Fix 1: Template placeholders
        if ($content -match "最高 X℃") { $content = $content -replace "最高 X℃", "最高 --℃"; $fixed = $true }
        if ($content -match "最低 X℃") { $content = $content -replace "最低 X℃", "最低 --℃"; $fixed = $true }
        if ($content -match "星期X") { $content = $content -replace "星期X", "  "; $fixed = $true }
        if ($content -match "\{\{weather_icon\}\}") { $content = $content -replace "\{\{weather_icon\}\}", "🌤"; $fixed = $true }
        if ($content -match "https://example\.com/article") { $content = $content -replace "https://example\.com/article", ""; $fixed = $true }
        if ($content -match "<!--") { $content = $content -replace "<!--.*?-->", ""; $fixed = $true }

        # Fix 2: Empty links in deep reading
        if ($content -match "- 链接：\s*$") {
            $content = $content -replace "(?m)^(\s*-\s+链接：)\s*$", '${1}（暂无链接）'
            $fixed = $true
        }

        # Fix 3: Missing section placeholders
        if ($content -notmatch "## 📰 今日要闻") { $fixed = $false; Write-Output "CANNOT_FIX: missing 今日要闻 section" }
        if ($content -notmatch "## 📖 今日值得读") { $fixed = $false; Write-Output "CANNOT_FIX: missing 今日值得读 section" }
        if ($content -notmatch "## 💬 今日寄语") { $fixed = $false; Write-Output "CANNOT_FIX: missing 今日寄语 section" }

        if ($fixed) {
            if (-not $DryRun) {
                [System.IO.File]::WriteAllText($briefFile, $content, [System.Text.UTF8Encoding]::new($false))
            }
            Write-Output "Mechanical fixes applied."

            # Re-run validator
            $vOutput2 = & $validatorPath -FilePath $briefFile -ExpectedDate $Date -TimeZone $config.validator_timezone_id -StatusRoot $statusDir 2>&1
            $vPassed2 = ($LASTEXITCODE -eq 0)

            if ($vPassed2) {
                Write-Output "VALIDATOR_PASS_AFTER_FIX: mechanical fix worked."

                $hadContentApproval = ($status.reviewer_status -eq "PASS" -or ($status.delivery_allowed -eq $true -and $status.gate_status -eq "SENDABLE"))

                if (-not $hadContentApproval) {
                    if (-not $DryRun) {
                        Invoke-UpdateStatus -Field "brief_written" -Value $true
                        Invoke-UpdateStatus -Field "validator_status" -Value "PASS"
                        Invoke-UpdateStatus -Field "self_check_status" -Value "SKIPPED"
                        Invoke-UpdateStatus -Field "gate_status" -Value "PENDING"
                        Invoke-UpdateStatus -Field "delivery_allowed" -Value $false
                        Invoke-UpdateStatus -Field "delivery_reason" -Value "manual_review_required_after_recovery_fix"
                        Invoke-UpdateStatus -Field "error" -Value "Recovery fixed validator mechanical issues; manual content review required"
                    }

                    Write-Output "MANUAL_REVIEW_REQUIRED_AFTER_FIX: validator passes after mechanical fix, but content gate was not previously approved."
                    Write-Notify -Title "早间简报待人工确认" -Message "机械修复后 validator 已通过，但内容审查/发送门禁仍未完成，未自动补发。" -Level warn

                    if ($DryRun) {
                        Write-Output "[DRY-RUN] Would keep status as PENDING and skip send-if-ready."
                    }
                    exit 1
                }

                if ($DryRun) {
                    Write-Output "[DRY-RUN] Prior content gate was approved; send-if-ready would follow$(if (-not $autoSend) { ' (skipped: automatic delivery is off)' })."
                    exit 0
                }

                if (-not $DryRun) {
                    Invoke-UpdateStatus -Field "brief_written" -Value $true
                    Invoke-UpdateStatus -Field "validator_status" -Value "PASS"
                    Invoke-UpdateStatus -Field "self_check_status" -Value "SKIPPED"
                    Invoke-UpdateStatus -Field "gate_status" -Value "SENDABLE"
                    Invoke-UpdateStatus -Field "delivery_allowed" -Value $true
                    Invoke-UpdateStatus -Field "delivery_reason" -Value "validator_pass_after_recovery_fix_with_prior_content_approval"
                }

                if (-not $autoSend) {
                    Write-Output "AUTO_SEND_DISABLED: mechanical fix restored the approved brief; automatic delivery is off in config, so it is kept unsent."
                    exit 0
                }

                & $sendIfReadyScript -Date $Date -ConfigPath $ConfigPath 2>&1
                $sendResult = $LASTEXITCODE

                if ($sendResult -eq 0) {
                    Remove-Item -LiteralPath $statusFile -Force
                    Write-Output "STATUS_CLEANUP: status file deleted after fix+send."
                    exit 0
                }
                else {
                    Write-Notify -Title "早间简报修复后发送失败" -Message "机械修复通过 validator 但发送失败。" -Level error
                    exit 1
                }
            }
            else {
                Write-Output "STILL_FAILS: validator still fails after mechanical fix."
                if (-not $DryRun) {
                    [System.IO.File]::WriteAllText($briefFile, $originalContent, [System.Text.UTF8Encoding]::new($false))
                    Invoke-UpdateStatus -Field "self_check_status" -Value "FAIL"
                    Invoke-UpdateStatus -Field "gate_status" -Value "BLOCKED"
                    Invoke-UpdateStatus -Field "delivery_allowed" -Value $false
                    Invoke-UpdateStatus -Field "delivery_reason" -Value "blocked_recovery_fix_still_fails"
                    Invoke-UpdateStatus -Field "error" -Value "Recovery: mechanical fix attempted but validator still fails"
                }
                Write-Output "RESTORED_ORIGINAL: mechanical fix failed; original brief content restored."
                Write-Notify -Title "早间简报修复失败" -Message "尝试机械修复后 validator 仍未通过，请手动排查。" -Level error
                exit 1
            }
        }
        else {
            Write-Output "CANNOT_FIX: mechanical repair not possible for this failure"
            if (-not $DryRun) {
                Invoke-UpdateStatus -Field "error" -Value "Recovery: cannot mechanically fix validator failures"
            }
            Write-Notify -Title "早间简报无法自动修复" -Message "validator 失败无法通过机械修复解决，请手动排查。" -Level error
            exit 1
        }
    }
}

# ============================================================
# F. reviewer FAIL with P0/P1 → attempt fix once
# ============================================================
if ($status.reviewer_status -eq "FAIL") {
    Write-Output "REVIEWER_FAIL: reviewer reported FAIL for $Date"
    Write-Output "Recovery does NOT bypass reviewer FAIL. Attempting one mechanical fix..."

    # Only attempt fix if there's a brief file to work with
    if (-not (Test-Path -LiteralPath $briefFile)) {
        Write-Notify -Title "早间简报 reviewer 失败" -Message "reviewer 报告 FAIL 且无简报文件可修复。" -Level error
        exit 1
    }

    # Re-run validator to isolate if it's currently passing
    $vOutput = & $validatorPath -FilePath $briefFile -ExpectedDate $Date -TimeZone $config.validator_timezone_id 2>&1
    $vPassed = ($LASTEXITCODE -eq 0)

    if (-not $vPassed) {
        Write-Notify -Title "早间简报 reviewer+validator 均失败" -Message "reviewer FAIL 且 validator 也未通过，无法自动恢复。" -Level error
        exit 1
    }

    # If validator passes but reviewer failed, we can't automatically fix content issues
    # Only allow send if the failure was purely mechanical (e.g., placeholder, missing link)
    $content = Get-Content -LiteralPath $briefFile -Raw -Encoding UTF8
    $mechanicalFailures = @(
        ($content -match "最高 X℃"),
        ($content -match "最低 X℃"),
        ($content -match "\{\{weather_icon\}\}"),
        ($content -match "<!--"),
        ($content -match "https://example\.com/article")
    )
    $hasOnlyMechanicalIssues = ($mechanicalFailures -contains $true) -and
                                ($status.reviewer_detail -notmatch "P0") -and
                                ($status.reviewer_detail -notmatch "日期.*错误") -and
                                ($status.reviewer_detail -notmatch "事实幻觉") -and
                                ($status.reviewer_detail -notmatch "无法.*核验")

    if ($hasOnlyMechanicalIssues) {
        Write-Output "Reviewer FAIL appears mechanical. Attempting fix..."
        $originalContent = $content
        $content = $content -replace "最高 X℃", "最高 --℃"
        $content = $content -replace "最低 X℃", "最低 --℃"
        $content = $content -replace "\{\{weather_icon\}\}", "🌤"
        $content = $content -replace "<!--.*?-->", ""

        if (-not $DryRun) {
            [System.IO.File]::WriteAllText($briefFile, $content, [System.Text.UTF8Encoding]::new($false))

            # Re-validate
            & $validatorPath -FilePath $briefFile -ExpectedDate $Date -TimeZone $config.validator_timezone_id -StatusRoot $statusDir 2>&1 | Out-Null
            if ($LASTEXITCODE -eq 0) {
                Invoke-UpdateStatus -Field "self_check_status" -Value "SKIPPED"
                Invoke-UpdateStatus -Field "gate_status" -Value "PENDING"
                Invoke-UpdateStatus -Field "delivery_allowed" -Value $false
                Invoke-UpdateStatus -Field "delivery_reason" -Value "manual_review_required_after_recovery_fix"
                Invoke-UpdateStatus -Field "error" -Value "Recovery fixed mechanical reviewer issues; manual content review required"
            }
            else {
                [System.IO.File]::WriteAllText($briefFile, $originalContent, [System.Text.UTF8Encoding]::new($false))
                Invoke-UpdateStatus -Field "self_check_status" -Value "FAIL"
                Invoke-UpdateStatus -Field "gate_status" -Value "BLOCKED"
                Invoke-UpdateStatus -Field "delivery_allowed" -Value $false
                Invoke-UpdateStatus -Field "delivery_reason" -Value "blocked_reviewer_mechanical_fix_failed"
                Invoke-UpdateStatus -Field "error" -Value "Recovery: reviewer mechanical fix failed validator; original restored"
            }
        }

        Write-Output "Mechanical reviewer issues fixed. Would need manual content review."
        Write-Notify -Title "早间简报 reviewer 机械问题已修复" -Message "placeholder/模板问题已修复，但内容仍需确认。请手动检查后决定是否发送。" -Level warn
        exit 0
    }

    # Cannot safely fix
    Write-Notify -Title "早间简报 reviewer 阻断" -Message "reviewer 报告 P0/P1 问题，无法自动恢复。请查看状态文件和故障报告。" -Level error
    exit 1
}

# ============================================================
# G. Fallback: unknown status
# ============================================================
Write-Output "UNKNOWN_STATE: cannot determine recovery action for status:"
Write-Output "  validator_status=$($status.validator_status)"
Write-Output "  reviewer_status=$($status.reviewer_status)"
Write-Output "  gate_status=$($status.gate_status)"
Write-Output "  delivery_allowed=$($status.delivery_allowed)"
Write-Output "  email_sent=$($status.email_sent)"
Write-Notify -Title "早间简报状态异常" -Message "无法判断恢复动作，请手动排查状态文件。" -Level error
exit 1

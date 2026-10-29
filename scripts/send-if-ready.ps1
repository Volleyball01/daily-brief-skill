<#
.SYNOPSIS
  Send brief if delivery is fully confirmed ready.

.DESCRIPTION
  Single formal email delivery entry shared by Stages 2/3/4 (Writer/Sender,
  Supervisor, and Recovery). Checks status file for today (or specified
  date). Only sends when ALL conditions are met:
    brief_written=true
    validator_status=PASS
    delivery_allowed=true
    gate_status=SENDABLE
    email_sent=false
    manual_review_required != true (defense-in-depth: refuse even if other
      gate fields were wrongly set to SENDABLE)
    brief file exists and non-empty
  Re-runs validator before send. If validator fails, does NOT send.
    self_check_status / delivery_reason whitelist:
      - approvedMain:  self_check_status=PASS AND delivery_reason=validator_pass_controller_self_check_pass
      - approvedRecovery: delivery_reason=validator_pass_after_recovery_fix_with_prior_content_approval
    If neither approvedMain nor approvedRecovery, BLOCK and do NOT send.

  delivery_allowed semantics (do NOT change): delivery_allowed=true means
  content gates passed and sending is allowed. It never guarantees that
  SMTP/shell/tool execution will succeed. On transport failure this script
  keeps delivery_allowed=true, gate_status=SENDABLE, email_sent=false and
  records error, so a later stage (Recovery) can resend. Only a content-gate
  failure (validator re-fail, whitelist fail) transitions to BLOCKED.

  Stages 2 and 3 must persist the full SENDABLE status BEFORE calling this
  script; this script performs the final gate re-verification and send.

  Automatic delivery is a user preference (config send_if_ready.enabled,
  Issue #37 config authority). When it is false the script sends nothing,
  leaves the status untouched (content approval stays valid) and exits 3
  with DELIVERY_DISABLED_BY_CONFIG. Callers treat that as "by choice", not as
  a failure: no retry, no status change.

  Exit codes: 0 sent / already sent; 1 blocked or transport failure;
  2 runtime / config error; 3 delivery disabled by config.

.PARAMETER Date
  Date in yyyy-MM-dd format. Defaults to today in the config timezone.

  Paths (status root, validator, email tool) come from the machine-local
  runtime contract (scripts/lib/runtime-paths.ps1). If runtime.local.json is
  missing or invalid the script exits 2 with RUNTIME_CONFIG_ERROR and does
  not touch status; the email tool is only required at the moment of sending.

.PARAMETER ConfigPath
  Path to daily-brief.config.json (settings only, no paths). Default: the
  skill's own config/daily-brief.config.json.

.PARAMETER Force
  Re-send even if email_sent=true (for testing).

.EXAMPLE
  .\send-if-ready.ps1 -Date "2026-06-18"

.EXAMPLE
  .\send-if-ready.ps1
#>

param(
    [Parameter(Mandatory = $false)]
    [string]$Date,

    [Parameter(Mandatory = $false)]
    [string]$ConfigPath,

    [Parameter(Mandatory = $false)]
    [switch]$Force
)

$ErrorActionPreference = "Stop"

. (Join-Path (Join-Path $PSScriptRoot "lib") "runtime-paths.ps1")

# Resolve machine-local runtime paths (fail closed; never guess paths)
try {
    $runtime = Resolve-DailyBriefRuntime -Stage "core"
}
catch {
    Write-Output $_.Exception.Message
    exit 2
}

# Resolve config path
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = $runtime.config.brief
}

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    Write-Error "Config not found: $ConfigPath"
    exit 2
}

$config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json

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

# Build paths
$statusDir = $runtime.status.root
if (-not (Test-Path -LiteralPath $statusDir)) {
    New-Item -ItemType Directory -Path $statusDir -Force | Out-Null
}

$statusFile = Join-Path $statusDir "$Date.json"

# Check status file
if (-not (Test-Path -LiteralPath $statusFile)) {
    Write-Output "STATUS_FILE_NOT_FOUND: $statusFile"
    exit 1
}

$status = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json

# --- Gate condition checks ---
if ($status.email_sent -eq $true -and -not $Force.IsPresent) {
    Write-Output "EMAIL_ALREADY_SENT: email_sent=true for $Date."
    exit 0
}

# Config authority: the user turned automatic delivery off. Not a failure;
# the status keeps its content approval and nothing is sent.
if ($config.send_if_ready.enabled -eq $false) {
    Write-Output "DELIVERY_DISABLED_BY_CONFIG: send_if_ready.enabled=false in '$ConfigPath'. Nothing was sent; the brief and the status are kept unchanged."
    exit 3
}

# Defense-in-depth: manual review flag blocks sending even if other gate
# fields were wrongly set to SENDABLE (e.g. by a bug). Do not modify status
# here; the contradictory state is left for human inspection.
if ($status.manual_review_required -eq $true) {
    Write-Output "BLOCKED: manual_review_required=true, refusing to send"
    exit 1
}

if ($status.brief_written -ne $true) {
    Write-Output "BLOCKED: brief_written != true"
    exit 1
}

if ($status.validator_status -ne "PASS") {
    Write-Output "BLOCKED: validator_status=$($status.validator_status)"
    exit 1
}

if ($status.delivery_allowed -ne $true) {
    Write-Output "BLOCKED: delivery_allowed != true"
    exit 1
}

if ($status.gate_status -ne "SENDABLE") {
    Write-Output "BLOCKED: gate_status=$($status.gate_status), expected SENDABLE"
    exit 1
}

# Check brief file exists and non-empty
$briefPath = $status.brief_path
if ([string]::IsNullOrWhiteSpace($briefPath) -or -not (Test-Path -LiteralPath $briefPath)) {
    Write-Output "BRIEF_FILE_MISSING: $briefPath"
    exit 1
}

$briefItem = Get-Item -LiteralPath $briefPath
if ($briefItem.Length -eq 0) {
    Write-Output "BRIEF_FILE_EMPTY: $briefPath"
    exit 1
}

# --- Re-run validator before send ---
$validatorPath = $runtime.validator.path
if (-not (Test-Path -LiteralPath $validatorPath)) {
    Write-Error "Validator not found: $validatorPath"
    exit 2
}

Write-Output "Re-running validator before send..."
$validatorOutput = & $validatorPath -FilePath $briefPath -ExpectedDate $Date -TimeZone $config.validator_timezone_id 2>&1
$validatorPassed = ($LASTEXITCODE -eq 0)

if (-not $validatorPassed) {
    Write-Output "VALIDATOR_REFAILED: validator no longer passes for $briefPath"

    # Update status to BLOCKED
    $status.gate_status = "BLOCKED"
    $status.delivery_allowed = $false
    $status.delivery_reason = "blocked_validator_refail_before_send"
    $status.error = "send-if-ready: validator re-failed before send"
    $status.updated_at = (Get-Date -Format "o")
    $json = $status | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))

    exit 1
}

Write-Output "Validator re-check PASS."

# --- Self-check status and delivery_reason whitelist ---
$approvedMain = (
    $status.self_check_status -eq "PASS" -and
    $status.delivery_reason -eq "validator_pass_controller_self_check_pass"
)

$approvedRecovery = (
    $status.delivery_reason -eq "validator_pass_after_recovery_fix_with_prior_content_approval"
)

if (-not ($approvedMain -or $approvedRecovery)) {
    Write-Output "BLOCKED: self_check_status=$($status.self_check_status) delivery_reason=$($status.delivery_reason) not in approved whitelist"
    $status.gate_status = "BLOCKED"
    $status.delivery_allowed = $false
    $status.delivery_reason = "blocked_self_check_or_delivery_reason_not_approved"
    $status.error = "send-if-ready: self_check_status/delivery_reason not in approved whitelist"
    $status.updated_at = (Get-Date -Format "o")
    $json = $status | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))
    exit 1
}

# --- Conditions met: send email ---
Write-Output "All conditions met. Sending email for $Date..."

$dateObj = [datetime]::ParseExact($Date, "yyyy-MM-dd", $null)
$subject = $dateObj.ToString($config.email.subject_format)

# The email tool is the only sender-specific dependency; check it here so
# gate results above stay accurate on machines without email.
try {
    $senderRuntime = Resolve-DailyBriefRuntime -Stage "sender"
}
catch {
    Write-Output $_.Exception.Message
    exit 2
}
$emailCommand = $senderRuntime.email.command

# Look of the email (settings panel): colour palette and cover picture.
# email.cover: bing = today's Bing picture, local = a picture from
# <data_root>/covers (one per day, rotating), none = no cover.
$palette = [string]$config.email.palette
if ($palette -notin @('amber', 'teal', 'indigo')) { $palette = 'amber' }
$layoutArgs = @('--palette', $palette)
switch ([string]$config.email.cover) {
    'none' { $layoutArgs += '--no-cover' }
    'local' {
        $coverDir = Join-Path $senderRuntime.data_root 'covers'
        $pictures = @(Get-ChildItem -LiteralPath $coverDir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -match '^\.(jpe?g|png)$' } | Sort-Object Name)
        if ($pictures.Count -gt 0) { $layoutArgs += @('--cover-file', $pictures[$dateObj.DayOfYear % $pictures.Count].FullName) }
        else {
            Write-Output "COVER_LOCAL_EMPTY: no .jpg/.png in $coverDir; sending without a cover."
            $layoutArgs += '--no-cover'
        }
    }
    default {}  # bing (the email tool's default)
}

try {
    # Exactly one send attempt, with the dedicated "daily-brief" HTML layout.
    # No automatic retry: an exit code alone cannot prove that nothing was sent,
    # so any failure is recorded and left to Recovery (never sent twice here).
    $sendOutput = @(& $emailCommand --subject $subject --body-file $briefPath --markdown --theme daily-brief @layoutArgs 2>&1)
    $sendExitCode = $LASTEXITCODE
    $sendOutput | ForEach-Object { Write-Output $_ }
    if ($sendExitCode -eq 0) {
        Write-Output "Email sent successfully."

        # Update status
        $status.email_sent = $true
        $status.sent_at = (Get-Date -Format "o")
        $status.error = $null
        $status.updated_at = (Get-Date -Format "o")
        $json = $status | ConvertTo-Json -Depth 3
        [System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))
        Write-Output "Status updated: email_sent=true, sent_at=$(Get-Date -Format 'o')"
        exit 0
    }
    else {
        # Transport failure: persist status BEFORE reporting the failure.
        # $ErrorActionPreference=Stop would turn Write-Error into a terminating
        # error and skip the status write; keep delivery_allowed=true,
        # gate_status=SENDABLE. delivery_allowed only expresses content
        # approval; it must not be reset on send-layer failure so a later
        # stage (Recovery) can resend.
        $incompatible = ($sendOutput -join "`n") -match 'unrecognized arguments: .*--(theme|palette|cover-file|no-cover)|invalid choice: .(daily-brief|amber|teal|indigo).'
        $status.email_sent = $false
        $status.error = if ($incompatible) {
            "EMAIL_TOOL_INCOMPATIBLE: email-notify 不支持日报版式参数（--theme daily-brief / --palette / --cover-file）。不要手动重发或修改发送参数；升级 email-notify 后由 Recovery 补发。"
        }
        else {
            "Email send failed with exit code $sendExitCode"
        }
        $status.updated_at = (Get-Date -Format "o")
        $json = $status | ConvertTo-Json -Depth 3
        [System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))
        if ($incompatible) { Write-Output $status.error }
        Write-Output "EMAIL_COMMAND_FAILED: exit code $sendExitCode"
        exit 1
    }
}
catch {
    # Same as above: persist status before reporting, keep content gate intact.
    $status.email_sent = $false
    $status.error = "Email send exception: $($_.Exception.Message)"
    $status.updated_at = (Get-Date -Format "o")
    $json = $status | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))
    Write-Output "EMAIL_SEND_EXCEPTION: $($_.Exception.Message)"
    exit 1
}

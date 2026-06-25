<#
.SYNOPSIS
  Write or update a daily-brief status JSON file.

.DESCRIPTION
  Creates or updates the status JSON for a given date. Uses $PSBoundParameters
  so that explicit empty-string parameters can clear fields.

.PARAMETER Date
  Date in yyyy-MM-dd format.

.PARAMETER StatusRoot
  Root directory for status files.

.PARAMETER BriefPath
  Path to the brief Markdown file.

.PARAMETER BriefWritten
  Whether the brief was written. True = file exists and non-empty.

.PARAMETER ValidatorStatus
  Validator result: PASS, FAIL, PENDING, or "".

.PARAMETER ReviewerStatus
  Reviewer result: PASS, FIX, FAIL, UNAVAILABLE, SKIPPED, or PENDING.

.PARAMETER ReviewerDetail
  Reviewer detail text.

.PARAMETER SelfCheckStatus
  Self-check result: PASS, FAIL, SKIPPED.

.PARAMETER GateStatus
  Overall gate status: PENDING, SENDABLE, BLOCKED.

.PARAMETER DeliveryAllowed
  Whether delivery is allowed by all gates.

.PARAMETER DeliveryReason
  Human-readable reason for delivery_allowed status.

.PARAMETER EmailSent
  Whether the email was sent.

.PARAMETER SentAt
  ISO timestamp when email was sent, or null.

.PARAMETER Error
  Error description.

.PARAMETER ShowSummary
  Print status summary.

.EXAMPLE
  .\update-status.ps1 -Date "2026-06-18" -StatusRoot "D:\...\status" -ValidatorStatus "PASS" -GateStatus "SENDABLE" -DeliveryAllowed $true
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Date,

    [Parameter(Mandatory = $true)]
    [string]$StatusRoot,

    [Parameter(Mandatory = $false)]
    [string]$BriefPath,

    [Parameter(Mandatory = $false)]
    [Nullable[bool]]$BriefWritten,

    [Parameter(Mandatory = $false)]
    [string]$ValidatorStatus,

    [Parameter(Mandatory = $false)]
    [string]$ReviewerStatus,

    [Parameter(Mandatory = $false)]
    [string]$ReviewerDetail,

    [Parameter(Mandatory = $false)]
    [string]$SelfCheckStatus,

    [Parameter(Mandatory = $false)]
    [string]$GateStatus,

    [Parameter(Mandatory = $false)]
    [Nullable[bool]]$DeliveryAllowed,

    [Parameter(Mandatory = $false)]
    [string]$DeliveryReason,

    [Parameter(Mandatory = $false)]
    [Nullable[bool]]$EmailSent,

    [Parameter(Mandatory = $false)]
    [string]$SentAt,

    [Parameter(Mandatory = $false)]
    [string]$Error,

    [Parameter(Mandatory = $false)]
    [switch]$ShowSummary
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $StatusRoot)) {
    New-Item -ItemType Directory -Path $StatusRoot -Force | Out-Null
}

$statusFile = Join-Path $StatusRoot "$Date.json"

if (Test-Path -LiteralPath $statusFile) {
    $status = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
}
else {
    $status = [PSCustomObject]@{
        date = $Date
        run_started = $true
        brief_written = $false
        brief_path = ""
        validator_status = "PENDING"
        reviewer_status = "PENDING"
        reviewer_detail = ""
        self_check_status = "SKIPPED"
        gate_status = "PENDING"
        delivery_allowed = $false
        delivery_reason = ""
        email_sent = $false
        sent_at = $null
        error = $null
        updated_at = ""
        throttle_triggered = $false
        degraded_mode = $false
        rate_limit_events = 0
        sources_attempted = 0
        sources_verified = 0
        run_type = "main"
    }
}

# Update fields using $PSBoundParameters.ContainsKey to allow clearing via ""
$paramMap = @{
    "BriefPath"         = "brief_path"
    "ValidatorStatus"   = "validator_status"
    "ReviewerStatus"    = "reviewer_status"
    "ReviewerDetail"    = "reviewer_detail"
    "SelfCheckStatus"   = "self_check_status"
    "GateStatus"        = "gate_status"
    "DeliveryReason"    = "delivery_reason"
    "SentAt"            = "sent_at"
    "Error"             = "error"
}

foreach ($param in $paramMap.Keys) {
    if ($PSBoundParameters.ContainsKey($param)) {
        $status.$($paramMap[$param]) = $PSBoundParameters[$param]
    }
}

if ($PSBoundParameters.ContainsKey("BriefWritten")) {
    $status.brief_written = $BriefWritten
}

if ($PSBoundParameters.ContainsKey("DeliveryAllowed")) {
    $status.delivery_allowed = $DeliveryAllowed
}

if ($PSBoundParameters.ContainsKey("EmailSent")) {
    $status.email_sent = $EmailSent
}

$status.updated_at = (Get-Date -Format "o")

$json = $status | ConvertTo-Json -Depth 3
[System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))

if ($ShowSummary) {
    Write-Output "Status written: $statusFile"
}

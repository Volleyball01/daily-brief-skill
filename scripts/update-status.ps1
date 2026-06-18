<#
.SYNOPSIS
  Write or update a daily-brief status JSON file.

.DESCRIPTION
  Creates or updates the status JSON for a given date. Used by the main
  controller at each stage and by send-if-ready after email.

.PARAMETER Date
  Date in yyyy-MM-dd format.

.PARAMETER StatusRoot
  Root directory for status files.

.PARAMETER BriefPath
  Path to the brief Markdown file.

.PARAMETER BriefWritten
  Whether the brief was written successfully.

.PARAMETER ValidatorStatus
  Validator result: PASS, FAIL, or "".

.PARAMETER ReviewerStatus
  Reviewer result: PASS, FIX, FAIL, UNAVAILABLE, SKIPPED, or PENDING.

.PARAMETER ReviewerDetail
  Reviewer detail text (FIX suggestions, etc.).

.PARAMETER EmailSent
  Whether the email was sent.

.PARAMETER Error
  Error description, if any.

.PARAMETER Verbose
  Print status summary.

.EXAMPLE
  .\update-status.ps1 -Date "2026-06-18" -StatusRoot "D:\...\status" -ValidatorStatus "PASS"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Date,

    [Parameter(Mandatory = $true)]
    [string]$StatusRoot,

    [Parameter(Mandatory = $false)]
    [string]$BriefPath = "",

    [Parameter(Mandatory = $false)]
    [Nullable[bool]]$BriefWritten = $null,

    [Parameter(Mandatory = $false)]
    [string]$ValidatorStatus = "",

    [Parameter(Mandatory = $false)]
    [string]$ReviewerStatus = "",

    [Parameter(Mandatory = $false)]
    [string]$ReviewerDetail = "",

    [Parameter(Mandatory = $false)]
    [Nullable[bool]]$EmailSent = $null,

    [Parameter(Mandatory = $false)]
    [string]$Error = ""
)

$ErrorActionPreference = "Stop"

# Ensure status directory exists
if (-not (Test-Path -LiteralPath $StatusRoot)) {
    New-Item -ItemType Directory -Path $StatusRoot -Force | Out-Null
}

$statusFile = Join-Path $StatusRoot "$Date.json"

# Load existing status or create new
if (Test-Path -LiteralPath $statusFile) {
    $status = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
}
else {
    $status = [PSCustomObject]@{
        date = $Date
        brief_written = $false
        brief_path = ""
        validator_status = ""
        reviewer_status = ""
        reviewer_detail = ""
        email_sent = $false
        error = $null
        updated_at = ""
    }
}

# Update fields
if ($BriefPath -ne "") { $status.brief_path = $BriefPath }
if ($BriefWritten -ne $null) { $status.brief_written = $BriefWritten }
if ($ValidatorStatus -ne "") { $status.validator_status = $ValidatorStatus }
if ($ReviewerStatus -ne "") { $status.reviewer_status = $ReviewerStatus }
if ($ReviewerDetail -ne "") { $status.reviewer_detail = $ReviewerDetail }
if ($EmailSent -ne $null) { $status.email_sent = $EmailSent }
if ($Error -ne "") { $status.error = $Error }

$status.updated_at = (Get-Date -Format "o")

$json = $status | ConvertTo-Json -Depth 3
[System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))

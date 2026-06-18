<#
.SYNOPSIS
  Send brief if ready — recovery script for interrupted cron runs.

.DESCRIPTION
  Checks status file for today (or specified date). If brief exists,
  validator PASS, and email_sent=false, sends the email and updates status.

.PARAMETER Date
  Date in yyyy-MM-dd format. Defaults to today in JST.

.PARAMETER ConfigPath
  Path to daily-brief.config.json. Default: skill's config.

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

# Resolve config path
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $scriptRoot = Split-Path -Parent $PSCommandPath
    $skillRoot = Split-Path -Parent $scriptRoot
    $ConfigPath = Join-Path $skillRoot "config\daily-brief.config.json"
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
$statusDir = $config.status.root
if (-not (Test-Path -LiteralPath $statusDir)) {
    New-Item -ItemType Directory -Path $statusDir -Force | Out-Null
}

$statusFile = Join-Path $statusDir "$Date.json"

# Check status file
if (-not (Test-Path -LiteralPath $statusFile)) {
    Write-Output "STATUS_FILE_NOT_FOUND: $statusFile"
    Write-Output "No status file for $Date. Nothing to send."
    exit 1
}

$status = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json

# Check conditions
if ($status.email_sent -eq $true -and -not $Force.IsPresent) {
    Write-Output "EMAIL_ALREADY_SENT: email_sent=true for $Date."
    exit 0
}

if ($status.brief_written -ne $true) {
    Write-Output "BRIEF_NOT_WRITTEN: brief_written != true for $Date."
    exit 1
}

if ($status.validator_status -ne "PASS") {
    Write-Output "VALIDATOR_NOT_PASS: validator_status=$($status.validator_status) for $Date."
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

# Conditions met: send email
Write-Output "Conditions met for $Date: brief exists, validator PASS, email_sent=false"
Write-Output "Sending email..."

# Build subject
$dateObj = [datetime]::ParseExact($Date, "yyyy-MM-dd", $null)
$subject = $dateObj.ToString($config.email.subject_format)

$emailCommand = $config.email.command
if (-not (Test-Path -LiteralPath $emailCommand)) {
    Write-Error "Email command not found: $emailCommand"
    exit 2
}

try {
    & $emailCommand --subject $subject --body-file $briefPath --markdown 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Output "Email sent successfully."

        # Update status
        $status.email_sent = $true
        $status.updated_at = (Get-Date -Format "o")
        $status.error = $null
        $json = $status | ConvertTo-Json -Depth 3
        [System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))
        Write-Output "Status updated: email_sent=true"
        exit 0
    }
    else {
        Write-Error "Email command failed with exit code $LASTEXITCODE"
        $status.email_sent = $false
        $status.error = "Email send failed with exit code $LASTEXITCODE"
        $status.updated_at = (Get-Date -Format "o")
        $json = $status | ConvertTo-Json -Depth 3
        [System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))
        exit 1
    }
}
catch {
    Write-Error "Email send exception: $($_.Exception.Message)"
    $status.email_sent = $false
    $status.error = "Email send exception: $($_.Exception.Message)"
    $status.updated_at = (Get-Date -Format "o")
    $json = $status | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($statusFile, $json, [System.Text.UTF8Encoding]::new($false))
    exit 1
}

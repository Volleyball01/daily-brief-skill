<#
.SYNOPSIS
  Update a daily-brief status JSON file by merging a JSON patch.

.DESCRIPTION
  Creates or updates the status JSON for a given date. Accepts a JSON string
  patch and merges it into the existing (or newly created) status object.
  This is the only approved method for status writes during routine runs.

.PARAMETER Date
  Date in yyyy-MM-dd format.

.PARAMETER StatusRoot
  Root directory for status files.

.PARAMETER PatchJson
  JSON string containing fields to merge into the status object.

.PARAMETER DryRun
  If set, output the resulting JSON to stdout without writing to disk.

.EXAMPLE
  .\update-daily-brief-status.ps1 -Date "2026-07-06" -StatusRoot "D:\...\status" -PatchJson '{"brief_written":true,"validator_status":"PASS"}'
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Date,

    [Parameter(Mandatory = $true)]
    [string]$StatusRoot,

    [Parameter(Mandatory = $true)]
    [string]$PatchJson,

    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

# Force UTF-8 output
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$OutputEncoding = $Utf8NoBom

# Validate Date format (yyyy-MM-dd)
if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$') {
    Write-Error "Invalid date format. Expected yyyy-MM-dd, got: $Date"
    exit 1
}

# Ensure status directory exists (only in non-dry-run mode)
if (-not $DryRun) {
    if (-not (Test-Path -LiteralPath $StatusRoot)) {
        New-Item -ItemType Directory -Path $StatusRoot -Force | Out-Null
    }
}

$statusFile = Join-Path $StatusRoot "$Date.json"

# Load existing status or create initial object
if (Test-Path -LiteralPath $statusFile) {
    try {
        $status = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch {
        Write-Error "Failed to parse existing status file: $statusFile - $($_.Exception.Message)"
        exit 1
    }
}
else {
    $status = [PSCustomObject]@{
        date                = $Date
        run_started         = $true
        brief_written       = $false
        brief_path          = ""
        validator_status    = "PENDING"
        reviewer_status     = "PENDING"
        reviewer_detail     = ""
        self_check_status   = "SKIPPED"
        gate_status         = "PENDING"
        delivery_allowed    = $false
        delivery_reason     = ""
        email_sent          = $false
        sent_at             = $null
        error               = $null
        updated_at          = ""
        throttle_triggered  = $false
        degraded_mode       = $false
        rate_limit_events   = 0
        sources_attempted   = 0
        sources_verified    = 0
        run_type            = "main"
    }
}

# Parse patch JSON
try {
    $patch = $PatchJson | ConvertFrom-Json
}
catch {
    Write-Error "Failed to parse PatchJson: $($_.Exception.Message)"
    exit 1
}

# Merge patch into status
foreach ($prop in $patch.PSObject.Properties) {
    if ($status.PSObject.Properties[$prop.Name]) {
        $status.$($prop.Name) = $prop.Value
    }
    else {
        $status | Add-Member -NotePropertyName $prop.Name -NotePropertyValue $prop.Value
    }
}

# Always update timestamp
$status.updated_at = (Get-Date -Format "o")

# Serialize
$json = $status | ConvertTo-Json -Depth 3

if ($DryRun) {
    Write-Output $json
}
else {
    # Write atomically via temp file
    $tempFile = "$statusFile.tmp"
    try {
        [System.IO.File]::WriteAllText($tempFile, $json, $Utf8NoBom)
        Move-Item -LiteralPath $tempFile -Destination $statusFile -Force
        Write-Output "[OK] Status updated: $statusFile"
    }
    catch {
        if (Test-Path -LiteralPath $tempFile) {
            Remove-Item -LiteralPath $tempFile -Force
        }
        Write-Error "Failed to write status file: $($_.Exception.Message)"
        exit 1
    }
}

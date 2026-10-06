<#
.SYNOPSIS
  Update a daily-brief status JSON file by merging a JSON patch.

.DESCRIPTION
  Creates or updates the status JSON for a given date. Accepts a JSON string
  patch or a JSON file path and merges it into the existing (or newly created)
  status object.

  Production contract: use -PatchJsonFile to pass JSON via file, avoiding
  fragile command-line quoting in nested shell contexts.

  email_sent guard: once a status file has email_sent=true, a normal patch
  that sets email_sent to anything other than true is rejected (exit 1).
  send-if-ready.ps1 writes email_sent=true directly, not through this updater,
  so the guard never blocks the formal send path.

  brief_path guard: a patch that sets gate_status=SENDABLE is rejected (exit 1,
  status untouched) unless the merged status has brief_path pointing to an
  existing non-empty file. send-if-ready.ps1 sends the file named by
  status.brief_path, so an approval without it can never be delivered.

.PARAMETER Date
  Date in yyyy-MM-dd format.

.PARAMETER StatusRoot
  Root directory for status files.

.PARAMETER PatchJson
  JSON string containing fields to merge into the status object.
  Legacy compatible path; prefer -PatchJsonFile in production.

.PARAMETER PatchJsonFile
  Path to a UTF-8 JSON file containing fields to merge into the status object.
  Production contract: always use this instead of -PatchJson for complex JSON.

.PARAMETER DryRun
  If set, output the resulting JSON to stdout without writing to disk.

.EXAMPLE
  .\update-daily-brief-status.ps1 -Date "2026-07-06" -StatusRoot "D:\...\status" -PatchJson '{"brief_written":true,"validator_status":"PASS"}'

.EXAMPLE
  .\update-daily-brief-status.ps1 -Date "2026-07-06" -StatusRoot "D:\...\status" -PatchJsonFile "D:\...\status\.patch-2026-07-06.json"
#>

param(
    [Parameter(Mandatory = $false)]
    [string]$Date,

    [Parameter(Mandatory = $false)]
    [string]$StatusRoot,

    [Parameter(Mandatory = $false)]
    [string]$PatchJson,

    [Parameter(Mandatory = $false)]
    [string]$PatchJsonFile,

    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

# Force UTF-8 output
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$OutputEncoding = $Utf8NoBom

# --- Parameter contract: exactly one of -PatchJson or -PatchJsonFile ---
$hasPatchJson = -not [string]::IsNullOrWhiteSpace($PatchJson)
$hasPatchJsonFile = -not [string]::IsNullOrWhiteSpace($PatchJsonFile)

if ($hasPatchJson -and $hasPatchJsonFile) {
    Write-Error "Both -PatchJson and -PatchJsonFile provided. Specify exactly one."
    exit 1
}
if (-not $hasPatchJson -and -not $hasPatchJsonFile) {
    Write-Error "Neither -PatchJson nor -PatchJsonFile provided. Specify exactly one."
    exit 1
}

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
        collector_status    = "PENDING"
        evidence_written    = $false
        writer_status       = "PENDING"
        supervisor_status   = "PENDING"
        supervisor_action   = ""
        blocked_at          = ""
        blocked_reason      = ""
        post_write_check    = "NONE"
        manual_review_required = $false
    }
}

# Read patch JSON from file or string
if ($hasPatchJsonFile) {
    if (-not (Test-Path -LiteralPath $PatchJsonFile)) {
        Write-Error "PatchJsonFile not found: $PatchJsonFile"
        exit 1
    }
    try {
        $patchText = Get-Content -LiteralPath $PatchJsonFile -Raw -Encoding UTF8
    }
    catch {
        Write-Error "Failed to read PatchJsonFile: $($_.Exception.Message)"
        exit 1
    }
}
else {
    $patchText = $PatchJson
}

# Parse patch JSON
try {
    $patch = $patchText | ConvertFrom-Json
}
catch {
    Write-Error "Failed to parse patch JSON: $($_.Exception.Message)"
    exit 1
}

# email_sent guard: once true, a normal status patch must not reset it to false.
# send-if-ready.ps1 writes email_sent=true directly to the status file (not through
# this updater), so this guard does not affect the normal send path.
if ($patch.PSObject.Properties['email_sent'] -and $status.email_sent -eq $true -and $patch.email_sent -ne $true) {
    Write-Error "email_sent is true and cannot be reset to false via status patch (current=true, patch=$($patch.email_sent))"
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

# brief_path guard: entering SENDABLE requires the brief file send-if-ready
# will send. Checked on the merged status, before anything is written.
if ($patch.PSObject.Properties['gate_status'] -and $patch.gate_status -eq "SENDABLE") {
    $sendablePath = [string]$status.brief_path
    if ([string]::IsNullOrWhiteSpace($sendablePath) -or
        -not (Test-Path -LiteralPath $sendablePath -PathType Leaf) -or
        (Get-Item -LiteralPath $sendablePath).Length -eq 0) {
        Write-Error "gate_status=SENDABLE requires brief_path to name the existing non-empty brief file (brief_path='$sendablePath'). Include brief_path in the patch."
        exit 1
    }
}

# Always update timestamp (safe for state files missing the property)
if ($status.PSObject.Properties['updated_at']) {
    $status.updated_at = (Get-Date -Format "o")
}
else {
    $status | Add-Member -NotePropertyName "updated_at" -NotePropertyValue (Get-Date -Format "o")
}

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

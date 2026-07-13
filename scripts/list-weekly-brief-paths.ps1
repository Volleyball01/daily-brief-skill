<#
.SYNOPSIS
  List daily brief file paths for a given week, handling archive fallback.

.DESCRIPTION
  Iterates from StartDate to EndDate and for each date generates two candidate
  paths (current month folder and archive month folder). Outputs a JSON array
  with date, path, exists, and source fields. This is the primary method for
  weekly recap path resolution - agents must not explore directories themselves.

.PARAMETER StartDate
  Start date in yyyy-MM-dd format.

.PARAMETER EndDate
  End date in yyyy-MM-dd format.

.PARAMETER OutputRoot
  Root output directory for daily briefs (real absolute path).

.PARAMETER ArchiveRoot
  Archive directory (real absolute path). If omitted, falls back to <OutputRoot>/archive.

.EXAMPLE
  .\list-weekly-brief-paths.ps1 -StartDate "2026-06-29" -EndDate "2026-07-05" -OutputRoot "<data_root>"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$StartDate,

    [Parameter(Mandatory = $true)]
    [string]$EndDate,

    [Parameter(Mandatory = $true)]
    [string]$OutputRoot,

    [Parameter(Mandatory = $false)]
    [string]$ArchiveRoot
)

# This script relies on PowerShell 7's UTF-8 handling for the Chinese filename literal below.
if ($PSVersionTable.PSEdition -ne "Core" -or $PSVersionTable.PSVersion.Major -lt 7) {
    [Console]::Error.WriteLine("POWERSHELL_7_REQUIRED: Run this script with pwsh, not powershell.exe.")
    exit 1
}

$ErrorActionPreference = "Stop"

# Force UTF-8 output
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$OutputEncoding = $Utf8NoBom

# Fallback ArchiveRoot
if ([string]::IsNullOrWhiteSpace($ArchiveRoot)) {
    $ArchiveRoot = Join-Path $OutputRoot "archive"
}

# Parse dates
try {
    $start = [datetime]::ParseExact($StartDate, "yyyy-MM-dd", $null)
    $end = [datetime]::ParseExact($EndDate, "yyyy-MM-dd", $null)
}
catch {
    Write-Error "Invalid date format. Use yyyy-MM-dd. StartDate=$StartDate EndDate=$EndDate"
    exit 1
}

if ($start -gt $end) {
    Write-Error "StartDate ($StartDate) must not be after EndDate ($EndDate)."
    exit 1
}

$results = New-Object System.Collections.Generic.List[object]
$current = $start

while ($current -le $end) {
    $dateStr = $current.ToString("yyyy-MM-dd")
    $monthFolder = $current.ToString("yyyy-MM")
    $fileName = "$dateStr-早间简报.md"

    # Candidate 1: current month folder
    $currentPath = Join-Path $OutputRoot (Join-Path $monthFolder $fileName)
    # Candidate 2: archive month folder
    $archivePath = Join-Path $ArchiveRoot (Join-Path $monthFolder $fileName)

    if (Test-Path -LiteralPath $currentPath) {
        $results.Add([PSCustomObject]@{
            date   = $dateStr
            path   = $currentPath.Replace("\", "/")
            exists = $true
            source = "current"
        })
    }
    elseif (Test-Path -LiteralPath $archivePath) {
        $results.Add([PSCustomObject]@{
            date   = $dateStr
            path   = $archivePath.Replace("\", "/")
            exists = $true
            source = "archive"
        })
    }
    else {
        $results.Add([PSCustomObject]@{
            date   = $dateStr
            path   = $null
            exists = $false
            source = "missing"
        })
    }

    $current = $current.AddDays(1)
}

# Output as JSON array
$json = $results | ConvertTo-Json -Depth 3
Write-Output $json

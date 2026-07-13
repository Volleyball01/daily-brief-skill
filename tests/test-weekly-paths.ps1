param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$resolverPath = Join-Path $repoRoot "scripts\list-weekly-brief-paths.ps1"
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-weekly-paths-" + [guid]::NewGuid().ToString("N"))
$outputRoot = Join-Path $tempRoot "output"
$archiveRoot = Join-Path $tempRoot "archive"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Invoke-Resolver {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Interpreter,

        [Parameter(Mandatory = $true)]
        [string]$StartDate,

        [Parameter(Mandatory = $true)]
        [string]$EndDate
    )

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $Interpreter
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    foreach ($argument in @(
            "-NoProfile",
            "-File",
            $resolverPath,
            "-StartDate",
            $StartDate,
            "-EndDate",
            $EndDate,
            "-OutputRoot",
            $outputRoot,
            "-ArchiveRoot",
            $archiveRoot
        )) {
        $startInfo.ArgumentList.Add($argument)
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    [void]$process.Start()
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()

    [PSCustomObject]@{
        ExitCode = $process.ExitCode
        StdOut   = $stdout
        StdErr   = $stderr
    }
}

function Get-JsonResults {
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$Invocation
    )

    Assert-True ($Invocation.ExitCode -eq 0) "Resolver must succeed. stderr=$($Invocation.StdErr)"
    return @($Invocation.StdOut | ConvertFrom-Json)
}

try {
    New-Item -ItemType Directory -Path (Join-Path $outputRoot "2026-06"), (Join-Path $outputRoot "2026-07"), (Join-Path $archiveRoot "2026-07") -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $outputRoot "2026-07\2026-07-06-早间简报.md"), "fixture", $utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $archiveRoot "2026-07\2026-07-07-早间简报.md"), "fixture", $utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $outputRoot "2026-06\2026-06-30-早间简报.md"), "fixture", $utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $archiveRoot "2026-07\2026-07-01-早间简报.md"), "fixture", $utf8NoBom)

    $pwsh = (Get-Command pwsh.exe -ErrorAction Stop).Source

    Write-Output "[Case 1] Current-month Chinese filename is detected by external pwsh..."
    $results = Get-JsonResults (Invoke-Resolver -Interpreter $pwsh -StartDate "2026-07-06" -EndDate "2026-07-06")
    Assert-True ($results.Count -eq 1) "Case 1 must return one result."
    Assert-True ($results[0].exists -eq $true) "Case 1 must return exists=true."
    Assert-True ($results[0].source -eq "current") "Case 1 must return source=current."
    Assert-True ($results[0].path -eq ((Join-Path $outputRoot "2026-07\2026-07-06-早间简报.md") -replace "\\", "/")) "Case 1 must return the current Chinese filename path."

    Write-Output "[Case 2] Archive fallback is detected..."
    $results = Get-JsonResults (Invoke-Resolver -Interpreter $pwsh -StartDate "2026-07-07" -EndDate "2026-07-07")
    Assert-True ($results[0].exists -eq $true) "Case 2 must return exists=true."
    Assert-True ($results[0].source -eq "archive") "Case 2 must return source=archive."

    Write-Output "[Case 3] Missing date keeps the JSON contract..."
    $results = Get-JsonResults (Invoke-Resolver -Interpreter $pwsh -StartDate "2026-07-08" -EndDate "2026-07-08")
    Assert-True ($results[0].exists -eq $false) "Case 3 must return exists=false."
    Assert-True ($results[0].source -eq "missing") "Case 3 must return source=missing."

    Write-Output "[Case 4] Cross-month dates use each date's YYYY-MM folder..."
    $results = Get-JsonResults (Invoke-Resolver -Interpreter $pwsh -StartDate "2026-06-30" -EndDate "2026-07-01")
    Assert-True ($results.Count -eq 2) "Case 4 must return two results."
    Assert-True ($results[0].path -eq ((Join-Path $outputRoot "2026-06\2026-06-30-早间简报.md") -replace "\\", "/")) "Case 4 June path must use 2026-06."
    Assert-True ($results[1].path -eq ((Join-Path $archiveRoot "2026-07\2026-07-01-早间简报.md") -replace "\\", "/")) "Case 4 July path must use 2026-07."

    Write-Output "[Case 5] Wrong interpreter fails before returning missing JSON..."
    $windowsPowerShell = Get-Command powershell.exe -ErrorAction SilentlyContinue
    if ($null -ne $windowsPowerShell) {
        $wrongInterpreter = Invoke-Resolver -Interpreter $windowsPowerShell.Source -StartDate "2026-07-06" -EndDate "2026-07-06"
        $wrongOutput = $wrongInterpreter.StdOut + $wrongInterpreter.StdErr
        Assert-True ($wrongInterpreter.ExitCode -ne 0) "Case 5 must return a non-zero exit code."
        Assert-True ($wrongOutput -match "POWERSHELL_7_REQUIRED") "Case 5 must identify POWERSHELL_7_REQUIRED. Output=$wrongOutput"
        Assert-True ($wrongOutput -match "Run this script with pwsh, not powershell\.exe\.") "Case 5 must explain the required interpreter. Output=$wrongOutput"
        Assert-True ($wrongInterpreter.StdOut -notmatch '"source"\s*:\s*"missing"') "Case 5 must not return missing JSON."
    }
    else {
        Write-Output "  SKIP: powershell.exe is not available in this environment."
    }

    Write-Output "PASS"
    exit 0
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

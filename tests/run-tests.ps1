param(
    [ValidateSet("Fast", "Integration", "Full")]
    [string]$Mode = "Fast",
    [string[]]$For = @(),
    [string[]]$Name = @(),
    [switch]$List,
    [switch]$Parallel,
    [int]$ThrottleLimit = 4,
    [int]$TimeoutSeconds = 600,
    [string]$ReportPath = "",
    [string]$TestRoot = "",
    [string]$Manifest = ""
)

<#
.SYNOPSIS
  One entry point for the test suite: picks tests by tier, by changed file or
  by name, runs each in its own pwsh process, and reports status and time.

.DESCRIPTION
  Tiers (tests/test-groups.psd1):
    -Mode Fast         Fast tier only. Seconds; static contracts and docs.
    -Mode Integration  Fast + Integration tiers.
    -Mode Full         Every test. Run before release or after wide changes.
  -For <path...>  Only tests related to these repo files: tests whose source
                  names the file, tests of scripts that use it, and tests whose
                  Covers globs match, plus the Always (whole-repository)
                  checks. Falls back to Integration when nothing matches;
                  Always tests alone do not count as a match.
  -Name <test...> Only these tests (with or without the "test-" prefix).

  Fast, Integration and -For are for iterating; they do not replace Full.

  A test passes when it exits 0. A test that exits 0 and prints only "SKIP:"
  lines is reported as SKIP with that reason. Any FAIL, timeout, or test file
  missing from the manifest makes this script exit 1.

.PARAMETER Parallel
  Run tests concurrently (-ThrottleLimit, default 4). Tests marked Serial in
  the manifest still run one at a time after the others. Default is serial.

.PARAMETER ReportPath
  Also write the results as JSON to this path and as a Markdown table next
  to it (same name, .md). Inside the repository use test-reports/ (gitignored).

.PARAMETER TestRoot
  Tests only: directory holding the test-*.ps1 files (default: this folder).

.PARAMETER Manifest
  Tests only: manifest path (default: test-groups.psd1 in TestRoot).
#>

$ErrorActionPreference = "Stop"
# `pwsh -File` passes "a,b" as one string; accept both forms.
$For = @($For | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
$Name = @($Name | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
$here = $PSScriptRoot
$repoRoot = Split-Path -Parent $here
if (-not $TestRoot) { $TestRoot = $here }
$TestRoot = (Resolve-Path -LiteralPath $TestRoot).Path
if (-not $Manifest) { $Manifest = Join-Path $TestRoot "test-groups.psd1" }
$pwshPath = (Get-Process -Id $PID).Path
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$tierOrder = @{ Fast = 0; Integration = 1; Slow = 2 }

# ---------------------------------------------------------------------------
# Manifest: every test-*.ps1 exactly once, every entry backed by a file.
# ---------------------------------------------------------------------------
$entries = @((Import-PowerShellDataFile -LiteralPath $Manifest).Tests)
$problems = [System.Collections.Generic.List[string]]::new()
$byName = [ordered]@{}
foreach ($e in $entries) {
    if ($byName.Contains($e.Name)) { $problems.Add("manifest lists $($e.Name) twice"); continue }
    if (-not $tierOrder.ContainsKey([string]$e.Tier)) { $problems.Add("$($e.Name): unknown tier '$($e.Tier)'") }
    if (-not (Test-Path -LiteralPath (Join-Path $TestRoot "$($e.Name).ps1") -PathType Leaf)) { $problems.Add("$($e.Name): listed in the manifest but no such test file") }
    $byName[$e.Name] = $e
}
foreach ($f in Get-ChildItem -LiteralPath $TestRoot -Filter "test-*.ps1" -File) {
    if (-not $byName.Contains($f.BaseName)) { $problems.Add("$($f.BaseName): test file not listed in $(Split-Path -Leaf $Manifest)") }
}

# ---------------------------------------------------------------------------
# Selection
# ---------------------------------------------------------------------------
function Get-RelatedTests {
    param([string[]]$Paths)
    $hits = [System.Collections.Generic.HashSet[string]]::new()
    $sources = @{}
    foreach ($n in $byName.Keys) {
        $p = Join-Path $TestRoot "$n.ps1"
        if (Test-Path -LiteralPath $p) { $sources[$n] = [IO.File]::ReadAllText($p) }
    }
    $scriptFiles = @()
    $scriptsDir = Join-Path $repoRoot "scripts"
    if (Test-Path -LiteralPath $scriptsDir) { $scriptFiles = @(Get-ChildItem -LiteralPath $scriptsDir -Recurse -File -Include *.ps1, *.js) }
    foreach ($raw in $Paths) {
        $full = [IO.Path]::GetFullPath($raw, (Get-Location).Path)
        $rel = [IO.Path]::GetRelativePath($repoRoot, $full).Replace('\', '/')
        $leaf = Split-Path -Leaf $rel
        # Names to look for in test sources: the file itself, and (for a
        # shared script) every script that refers to it, one level up.
        $needles = @($leaf)
        if ($rel -like "scripts/*") {
            foreach ($s in $scriptFiles) {
                if ($s.FullName -eq $full) { continue }
                if ([IO.File]::ReadAllText($s.FullName).Contains($leaf)) { $needles += $s.Name }
            }
        }
        foreach ($n in $byName.Keys) {
            if ($rel -eq "tests/$n.ps1" -or $leaf -eq "$n.ps1") { [void]$hits.Add($n); continue }
            if ($byName[$n].Always) { continue }
            foreach ($glob in @($byName[$n].Covers)) { if ($glob -and $rel -like $glob) { [void]$hits.Add($n) } }
            foreach ($needle in $needles) {
                $stem = [IO.Path]::GetFileNameWithoutExtension($needle)
                if ($sources[$n] -and ($sources[$n].Contains($needle) -or $sources[$n].Contains("$stem.ps1") -or $sources[$n] -match "[/\\""']$([regex]::Escape($stem))[.""']")) { [void]$hits.Add($n) }
            }
        }
    }
    return @($byName.Keys | Where-Object { $hits.Contains($_) })
}

$note = ""
if ($Name.Count -gt 0) {
    $selected = foreach ($n in $Name) {
        $key = if ($n -like "test-*") { $n -replace '\.ps1$', '' } else { "test-$n" -replace '\.ps1$', '' }
        if (-not $byName.Contains($key)) { $problems.Add("-Name ${n}: no such test in the manifest"); continue }
        $key
    }
    $selected = @($selected)
}
elseif ($For.Count -gt 0) {
    $selected = @(Get-RelatedTests $For)
    if ($selected.Count -gt 0) {
        # Whole-repository checks (Always) ride along but never count as a match.
        $selected = @($byName.Keys | Where-Object { $selected -contains $_ -or $byName[$_].Always })
    }
    else {
        $Mode = "Integration"
        $note = "No test matched -For; running Integration instead."
        $selected = @($byName.Keys | Where-Object { $tierOrder[$byName[$_].Tier] -le 1 })
    }
}
else {
    $max = @{ Fast = 0; Integration = 1; Full = 2 }[$Mode]
    $selected = @($byName.Keys | Where-Object { $tierOrder[[string]$byName[$_].Tier] -le $max })
}

if ($problems.Count -gt 0) {
    foreach ($p in $problems) { Write-Output "ERROR: $p" }
    exit 1
}

if ($note) { Write-Output $note }

if ($List) {
    foreach ($n in $selected) { Write-Output ("{0,-36} {1}" -f $n, $byName[$n].Tier) }
    Write-Output "$($selected.Count) test(s)."
    exit 0
}
# ---------------------------------------------------------------------------
# Run: one pwsh process per test; output to a log file.
# ---------------------------------------------------------------------------
$logDir = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-run-tests-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $logDir -Force | Out-Null

function Start-Test {
    param([string]$TestName)
    $out = Join-Path $logDir "$TestName.out.log"
    $err = Join-Path $logDir "$TestName.err.log"
    # One quoted string: Start-Process does not quote array elements with spaces.
    $p = Start-Process -FilePath $pwshPath -PassThru -NoNewWindow `
        -RedirectStandardOutput $out -RedirectStandardError $err `
        -ArgumentList ('-NoProfile -File "{0}"' -f (Join-Path $TestRoot "$TestName.ps1"))
    return [pscustomobject]@{ Name = $TestName; Proc = $p; Out = $out; Err = $err; Clock = [Diagnostics.Stopwatch]::StartNew(); TimedOut = $false }
}

function Complete-Test {
    param($Run)
    $Run.Clock.Stop()
    $lines = @()
    foreach ($f in @($Run.Out, $Run.Err)) {
        if (Test-Path -LiteralPath $f) { $lines += @([IO.File]::ReadAllLines($f) | ForEach-Object { $_ -replace '\x1b\[[0-9;]*m', '' }) }
    }
    $code = if ($Run.TimedOut) { -1 } else { $Run.Proc.ExitCode }
    $skips = @($lines | Where-Object { $_ -match '^\s*SKIP:' } | ForEach-Object { $_.Trim() })
    $passes = @($lines | Where-Object { $_ -match '^\s*PASS\b' })
    $status = if ($Run.TimedOut) { "FAIL" }
    elseif ($code -ne 0) { "FAIL" }
    elseif ($skips.Count -gt 0 -and $passes.Count -eq 0) { "SKIP" }
    else { "PASS" }
    $reason = if ($Run.TimedOut) { "timed out after $TimeoutSeconds s" } elseif ($code -ne 0) { "exit $code" } elseif ($skips.Count -gt 0) { $skips -join "; " } else { "" }
    return [pscustomobject]@{
        Name = $Run.Name; Tier = [string]$byName[$Run.Name].Tier; Status = $status
        Seconds = [math]::Round($Run.Clock.Elapsed.TotalSeconds, 1); ExitCode = $code; Note = $reason; Lines = $lines
    }
}

function Write-Result {
    param($R)
    Write-Output ("{0,-4} {1,-36} {2,6:N1}s  {3}" -f $R.Status, $R.Name, $R.Seconds, $R.Note)
    if ($R.Status -eq "FAIL") {
        foreach ($l in @($R.Lines | Select-Object -Last 30)) { Write-Output "     | $l" }
    }
}

$results = [System.Collections.Generic.List[object]]::new()
$suiteClock = [Diagnostics.Stopwatch]::StartNew()
$limit = if ($Parallel) { [math]::Max(1, $ThrottleLimit) } else { 1 }
$queue = [System.Collections.Generic.Queue[string]]::new()
foreach ($n in $selected) { if (-not ($Parallel -and $byName[$n].Serial)) { $queue.Enqueue($n) } }
$serialQueue = @($selected | Where-Object { $Parallel -and $byName[$_].Serial })
$running = [System.Collections.Generic.List[object]]::new()

try {
    foreach ($batch in @(@{ Queue = $queue; Limit = $limit }, @{ Queue = [System.Collections.Generic.Queue[string]]::new([string[]]$serialQueue); Limit = 1 })) {
        while ($batch.Queue.Count -gt 0 -or $running.Count -gt 0) {
            while ($batch.Queue.Count -gt 0 -and $running.Count -lt $batch.Limit) { $running.Add((Start-Test $batch.Queue.Dequeue())) }
            Start-Sleep -Milliseconds 50
            foreach ($r in @($running)) {
                if (-not $r.Proc.HasExited -and $r.Clock.Elapsed.TotalSeconds -gt $TimeoutSeconds) {
                    $r.TimedOut = $true
                    try { $r.Proc.Kill($true) } catch { }
                    [void]$r.Proc.WaitForExit(5000)
                }
                if ($r.Proc.HasExited) {
                    $r.Proc.WaitForExit()
                    $res = Complete-Test $r
                    $results.Add($res)
                    Write-Result $res
                    [void]$running.Remove($r)
                }
            }
        }
    }
}
finally {
    foreach ($r in $running) { if (-not $r.Proc.HasExited) { try { $r.Proc.Kill($true) } catch { } } }
    Remove-Item -LiteralPath $logDir -Recurse -Force -ErrorAction SilentlyContinue
}
$suiteClock.Stop()

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
$failed = @($results | Where-Object Status -eq "FAIL")
$skipped = @($results | Where-Object Status -eq "SKIP")
$passed = @($results | Where-Object Status -eq "PASS")
$scope = if ($Name.Count -gt 0) { "-Name" } elseif ($For.Count -gt 0 -and -not $note) { "-For" } else { $Mode }
$runKind = if ($Parallel) { "parallel x$limit" } else { "serial" }
$total = [math]::Round($suiteClock.Elapsed.TotalSeconds, 1)

Write-Output ""
Write-Output "Slowest:"
foreach ($r in @($results | Sort-Object Seconds -Descending | Select-Object -First 5)) { Write-Output ("  {0,6:N1}s  {1}" -f $r.Seconds, $r.Name) }
Write-Output ""
Write-Output ("{0} ({1}): {2} passed, {3} failed, {4} skipped, {5} total in {6:N1}s" -f $scope, $runKind, $passed.Count, $failed.Count, $skipped.Count, $results.Count, $total)
foreach ($r in $failed) { Write-Output "  FAIL: $($r.Name) ($($r.Note))" }
foreach ($r in $skipped) { Write-Output "  SKIP: $($r.Name) ($($r.Note))" }
if ($scope -ne "Full") { Write-Output "Note: $scope is for iterating; run -Mode Full before release or after wide changes." }

if ($ReportPath) {
    $reportDir = Split-Path -Parent ([IO.Path]::GetFullPath($ReportPath))
    if ($reportDir -and -not (Test-Path -LiteralPath $reportDir)) { New-Item -ItemType Directory -Path $reportDir -Force | Out-Null }
    $report = [ordered]@{
        scope = $scope; mode = $runKind; total_seconds = $total
        os = [Runtime.InteropServices.RuntimeInformation]::OSDescription
        pwsh = $PSVersionTable.PSVersion.ToString(); started = (Get-Date).AddSeconds(-$total).ToString("s")
        results = @($results | ForEach-Object {
            $row = [ordered]@{ name = $_.Name; tier = $_.Tier; status = $_.Status; seconds = $_.Seconds; exit_code = $_.ExitCode; note = $_.Note }
            # Keep the evidence of a failure that may not reproduce.
            if ($_.Status -eq "FAIL") { $row.output_tail = @($_.Lines | Select-Object -Last 30) }
            $row
        })
    }
    [IO.File]::WriteAllText($ReportPath, ($report | ConvertTo-Json -Depth 4), $utf8NoBom)
    $md = @("| test | tier | status | seconds | note |", "|---|---|---|---:|---|")
    $md += @($results | ForEach-Object { "| $($_.Name) | $($_.Tier) | $($_.Status) | $($_.Seconds) | $($_.Note) |" })
    $md += "| **total** ($scope, $runKind) | | | **$total** | |"
    [IO.File]::WriteAllText([IO.Path]::ChangeExtension($ReportPath, ".md"), (($md -join "`n") + "`n"), $utf8NoBom)
    Write-Output "Report: $ReportPath"
    # A report left in the working tree is scanned by test-no-machine-paths on
    # the next run (and could be committed). test-reports/ is gitignored.
    $reportFull = [IO.Path]::GetFullPath($ReportPath)
    if ($reportFull.StartsWith($repoRoot + [IO.Path]::DirectorySeparatorChar) -and (Get-Command git -ErrorAction SilentlyContinue)) {
        $null = & git -C $repoRoot check-ignore -q -- $reportFull 2>$null
        if ($LASTEXITCODE -ne 0) { Write-Output "Warning: the report is inside the repository and not gitignored; write it under test-reports/ or outside the repository." }
    }
}

if ($failed.Count -gt 0) { exit 1 }
exit 0

param()

# Issue #57 — tests/run-tests.ps1 (the one test entry point) and its manifest.
#
# 1. The real manifest lists every tests/test-*.ps1 exactly once, with a
#    known tier, and its Covers patterns are not stale.
# 2. The runner, pointed at a scratch folder of fake tests (-TestRoot), picks
#    tests by tier / -Name / -For, reports PASS / FAIL / SKIP, exits non-zero
#    on a failure or an unlisted test, and handles a path with spaces.
# 3. tests/lib/invoke-inproc.ps1 gives the same exit code and output as a
#    child pwsh for exit N, throw, switches and warnings.

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$runner = Join-Path $PSScriptRoot "run-tests.ps1"
$pwshPath = (Get-Process -Id $PID).Path
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-run-tests " + [guid]::NewGuid().ToString("N"))

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}

function Write-Text {
    param([string]$Path, [string]$Text)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, $utf8NoBom)
}

. (Join-Path $PSScriptRoot "lib/invoke-inproc.ps1")

# In this process by default; -Child runs the real `pwsh -File` command line.
function Invoke-Runner {
    param([string]$Root, [string[]]$Arguments, [switch]$Child)
    if (-not $Child) {
        $r = Invoke-ScriptInProcess -Path $runner -Arguments (@("-TestRoot", $Root) + $Arguments)
        return [pscustomobject]@{ ExitCode = $r.ExitCode; Text = ($r.Lines -join "`n") }
    }
    $out = & $pwshPath -NoProfile -File $runner -TestRoot $Root @Arguments 2>&1
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = (@($out | ForEach-Object { [string]$_ }) -join "`n") }
}

try {
    # ---------------------------------------------------------------
    # Real manifest
    # ---------------------------------------------------------------
    $manifest = (Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot "test-groups.psd1")).Tests
    $names = @($manifest | ForEach-Object { $_.Name })
    $files = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter "test-*.ps1" -File | ForEach-Object { $_.BaseName })
    Assert-True (@($names | Select-Object -Unique).Count -eq $names.Count) "manifest must not list a test twice."
    foreach ($f in $files) { Assert-True ($names -contains $f) "manifest must list $f." }
    foreach ($n in $names) { Assert-True ($files -contains $n) "manifest lists $n but tests/$n.ps1 does not exist." }
    $repoFiles = @(Get-ChildItem -LiteralPath $repoRoot -Recurse -File | ForEach-Object { [IO.Path]::GetRelativePath($repoRoot, $_.FullName).Replace('\', '/') })
    foreach ($e in $manifest) {
        Assert-True (@("Fast", "Integration", "Slow") -contains $e.Tier) "$($e.Name): unknown tier '$($e.Tier)'."
        foreach ($glob in @($e.Covers)) {
            if (-not $glob -or $glob -eq "*") { continue }
            Assert-True (@($repoFiles -like $glob).Count -gt 0) "$($e.Name): Covers '$glob' matches no file."
        }
    }
    $r = Invoke-Runner $PSScriptRoot @("-List", "-Mode", "Full") -Child
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match "$($files.Count) test\(s\)") "-List -Mode Full must list all $($files.Count) tests. $($r.Text)"
    # File names are built from parts so -For does not pick this test for them.
    $r = Invoke-Runner $PSScriptRoot @("-List", "-For", (Join-Path $repoRoot ("scripts/add-weather" + "-extras.ps1")))
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match "test-weather-extras" -and $r.Text -notmatch "test-settings-server") "-For on the weather extras script must pick test-weather-extras, not unrelated slow tests. $($r.Text)"
    $r = Invoke-Runner $PSScriptRoot @("-List", "-For", (Join-Path $repoRoot ("scripts/lib/runtime" + "-paths.ps1")))
    Assert-True ($r.Text -match "test-runtime-paths" -and $r.Text -match "test-stage-context") "-For on a shared lib must pick tests of the scripts that use it. $($r.Text)"
    $r = Invoke-Runner $PSScriptRoot @("-List", "-For", (Join-Path $repoRoot ("zz-unmapped/nothing" + "-here.txt")))
    Assert-True ($r.Text -match "running Integration instead" -and $r.Text -match "test-config-authority") "-For on a file no test covers must fall back to Integration even with Always tests in the manifest. $($r.Text)"
    $r = Invoke-Runner $PSScriptRoot @("-List", "-For", (Join-Path $repoRoot ("scripts/add-weather" + "-extras.ps1")))
    Assert-True ($r.Text -match "test-no-machine-paths" -and $r.Text -notmatch "running Integration instead") "Always tests must ride along with a real -For match. $($r.Text)"
    Write-Output "PASS: manifest lists every test once; -For picks related tests; unmapped files fall back to Integration"

    # ---------------------------------------------------------------
    # Runner against fake tests in a folder whose path has spaces
    # ---------------------------------------------------------------
    $root = Join-Path $tempRoot "fake tests"
    Write-Text (Join-Path $root "test-ok.ps1") "Write-Output 'PASS: ok'; exit 0"
    Write-Text (Join-Path $root "test-bad.ps1") "Write-Output 'checking'; Write-Output 'boom-detail'; exit 1"
    Write-Text (Join-Path $root "test-throws.ps1") "`$ErrorActionPreference = 'Stop'; throw 'thrown-detail'"
    Write-Text (Join-Path $root "test-skip.ps1") "Write-Output 'SKIP: needs a tool that is not installed'; exit 0"
    # The real whole-test skip (test-settings-engine without Node) must not
    # also print PASS, or the runner counts it as passed.
    $engineTest = [IO.File]::ReadAllText((Join-Path $PSScriptRoot "test-settings-engine.ps1"))
    $skipBlock = $engineTest.Substring($engineTest.IndexOf("SKIP: Node.js not found"))
    $skipBlock = $skipBlock.Substring(0, $skipBlock.IndexOf("exit 0"))
    Assert-True ($skipBlock -notmatch "PASS") "test-settings-engine must print only SKIP when Node.js is missing."
    Write-Text (Join-Path $root "test-partial.ps1") "Write-Output 'SKIP: one optional part'; Write-Output 'PASS'; exit 0"
    Write-Text (Join-Path $root "test-slow.ps1") "Start-Sleep -Seconds 30; exit 0"
    Write-Text (Join-Path $root "test-always.ps1") "Write-Output 'PASS'; exit 0"
    Write-Text (Join-Path $root "test-groups.psd1") @"
@{ Tests = @(
    @{ Name = "test-ok"; Tier = "Fast"; Covers = @("tests/fake-covered/*") }
    @{ Name = "test-always"; Tier = "Fast"; Always = `$true }
    @{ Name = "test-skip"; Tier = "Fast" }
    @{ Name = "test-partial"; Tier = "Fast" }
    @{ Name = "test-bad"; Tier = "Integration" }
    @{ Name = "test-throws"; Tier = "Slow" }
    @{ Name = "test-slow"; Tier = "Slow"; Serial = `$true }
) }
"@

    $r = Invoke-Runner $root @("-Mode", "Fast")
    Assert-True ($r.ExitCode -eq 0) "Fast with pass + skip must exit 0. $($r.Text)"
    Assert-True ($r.Text -match "(?m)^PASS\s+test-ok" -and $r.Text -match "(?m)^SKIP\s+test-skip.*needs a tool" -and $r.Text -match "(?m)^PASS\s+test-partial.*one optional part") "PASS / SKIP (with reason) / partial skip must be reported. $($r.Text)"
    Assert-True ($r.Text -notmatch "test-bad|test-throws") "Fast must not run other tiers. $($r.Text)"
    Assert-True ($r.Text -match "Note: Fast is for iterating") "non-Full runs must say they do not replace Full. $($r.Text)"

    $r = Invoke-Runner $root @("-Name", "bad,test-throws") -Child
    Assert-True ($r.ExitCode -eq 1) "a failing test must make the run exit 1. $($r.Text)"
    Assert-True ($r.Text -match "(?m)^FAIL\s+test-bad.*exit 1" -and $r.Text -match "boom-detail") "FAIL must name the test, its exit code and the end of its output. $($r.Text)"
    Assert-True ($r.Text -match "(?m)^FAIL\s+test-throws" -and $r.Text -match "thrown-detail") "an uncaught throw must be FAIL with its message. $($r.Text)"

    $r = Invoke-Runner $root @("-Name", "slow", "-TimeoutSeconds", "2")
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match "(?m)^FAIL\s+test-slow.*timed out") "a test past -TimeoutSeconds must be killed and FAIL. $($r.Text)"

    $r = Invoke-Runner $root @("-Mode", "Integration", "-Parallel", "-ThrottleLimit", "3")
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match "parallel x3" -and $r.Text -match "5 total") "-Parallel must run the same tests and still fail on a failure. $($r.Text)"

    $r = Invoke-Runner $root @("-List", "-For", (Join-Path $repoRoot "tests/fake-covered/a.txt"))
    Assert-True ($r.Text -match "test-ok" -and $r.Text -match "test-always" -and $r.Text -match "2 test\(s\)") "-For must use Covers patterns and add Always tests. $($r.Text)"
    $r = Invoke-Runner $root @("-List", "-For", (Join-Path $repoRoot "nothing/matches/this.txt"))
    Assert-True ($r.Text -match "running Integration instead" -and $r.Text -match "test-bad") "-For with no match must fall back to Integration. $($r.Text)"

    $report = Join-Path $root "out dir/report.json"
    $r = Invoke-Runner $root @("-Mode", "Fast", "-ReportPath", $report)
    $json = [IO.File]::ReadAllText($report) | ConvertFrom-Json
    Assert-True ($json.results.Count -eq 4 -and (Test-Path -LiteralPath ([IO.Path]::ChangeExtension($report, ".md")))) "-ReportPath must write JSON and Markdown. $($r.Text)"
    Assert-True ($null -eq $json.PSObject.Properties["machine"]) "the report must not carry the machine name (test-no-machine-paths scans files left in the repository)."
    $r = Invoke-Runner $root @("-Name", "bad", "-ReportPath", $report)
    $json = [IO.File]::ReadAllText($report) | ConvertFrom-Json
    Assert-True (($json.results[0].output_tail -join "`n") -match "boom-detail") "the report must keep the end of a failed test's output. $($r.Text)"

    Write-Text (Join-Path $root "test-unlisted.ps1") "exit 0"
    $r = Invoke-Runner $root @("-Mode", "Fast")
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match "test-unlisted: test file not listed") "a test missing from the manifest must fail the run. $($r.Text)"
    Write-Output "PASS: runner tiers, -Name, -For, PASS/FAIL/SKIP, timeout, parallel, report, unlisted test, spaces in path"

    # ---------------------------------------------------------------
    # In-process invocation matches a child pwsh
    # ---------------------------------------------------------------
    $probe = Join-Path $tempRoot "probe dir/probe.ps1"
    Write-Text $probe @'
param([string]$Text = "", [switch]$Flag, [int]$Code = 0)
$ErrorActionPreference = "Stop"
$env:DAILY_BRIEF_INPROC_PROBE = "leaked"
Set-Location -LiteralPath ([IO.Path]::GetTempPath())
Write-Output "text=$Text flag=$Flag"
Write-Host "host-line"
Write-Warning "warn-line"
Write-Error "error-line" -ErrorAction Continue
if ($Code -eq 99) { throw "probe-thrown" }
if ($Code -ne 0) { exit $Code }
'@
    $here = (Get-Location).Path
    $encodingBefore = [Console]::OutputEncoding.CodePage
    foreach ($case in @(@("-Text", "a b", "-Flag"), @("-Code", "3"), @("-Code", "99"), @("-Text:x"))) {
        $child = & $pwshPath -NoProfile -File $probe @case 2>&1
        $childCode = $LASTEXITCODE
        $childText = (@($child | ForEach-Object { [string]$_ }) -join "`n")
        $in = Invoke-ScriptInProcess -Path $probe -Arguments $case
        $inText = $in.Lines -join "`n"
        Assert-True ($in.ExitCode -eq $childCode -and $LASTEXITCODE -eq $childCode) "in-process exit code must match child ($childCode) for $($case -join ' '); got $($in.ExitCode)."
        foreach ($needle in @("text=", "host-line", "WARNING: warn-line", "error-line")) {
            Assert-True ($inText.Contains($needle) -eq $childText.Contains($needle)) "in-process output must match child for '$needle' ($($case -join ' '))."
        }
        # stdout / stderr split the way a child process makes it.
        $childErr = (& $pwshPath -NoProfile -File $probe @case 2>&1 | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { [string]$_ }) -join "`n"
        Assert-True (($in.Errors -join "`n").Contains("error-line") -and $childErr.Contains("error-line") -and -not ($in.Output -join "`n").Contains("error-line")) "errors must be in Errors (stderr), not Output, for $($case -join ' ')."
        Assert-True (($in.Output -join "`n").Contains("text=") -and -not ($in.Errors -join "`n").Contains("text=")) "normal output must be in Output (stdout) for $($case -join ' ')."
        if ($childCode -eq 1) { Assert-True ($inText -match "probe-thrown") "an uncaught throw must be in the output." }
        Assert-True ($inText -match [regex]::Escape(($childText -split "`n")[0])) "first line must match: $inText"
    }
    Assert-True ($null -eq $env:DAILY_BRIEF_INPROC_PROBE) "environment changes must not leak out of the script."
    Assert-True ((Get-Location).Path -eq $here) "location changes must not leak out of the script."
    # Encoding is checked in-process only: a child with UTF-16 output would garble the comparison.
    $encProbe = Join-Path $tempRoot "probe dir/encoding.ps1"
    Write-Text $encProbe '[Console]::OutputEncoding = [System.Text.Encoding]::Unicode; exit 0'
    $null = Invoke-ScriptInProcess -Path $encProbe
    Assert-True ([Console]::OutputEncoding.CodePage -eq $encodingBefore) "console output encoding changes must not leak out of the script."
    Write-Output "PASS: in-process invocation matches a child pwsh (exit N, throw, switches, warnings, stdout/stderr, env, location)"

    Write-Output ""
    Write-Output "All run-tests tests PASS."
    Write-Output "PASS"
    exit 0
}
finally {
    if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

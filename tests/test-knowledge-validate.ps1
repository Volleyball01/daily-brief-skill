param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$validateScript = Join-Path $repoRoot "scripts\validate-knowledge.ps1"
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-knowledge-validate-" + [guid]::NewGuid().ToString("N"))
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

function Invoke-Validate {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir
    )

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = "pwsh"
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = $utf8NoBom
    $startInfo.StandardErrorEncoding = $utf8NoBom
    foreach ($argument in @("-NoProfile", "-File", $validateScript, "-Dir", $Dir)) {
        $startInfo.ArgumentList.Add($argument)
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    [void]$process.Start()
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    return [pscustomobject]@{ ExitCode = $process.ExitCode; StdOut = $stdout; StdErr = $stderr }
}

try {
    $dir1 = Join-Path $tempRoot "all-valid"
    $dir2 = Join-Path $tempRoot "one-bad"
    $dir3 = Join-Path $tempRoot "two-bad"
    $dir4 = Join-Path $tempRoot "missing-files"
    $dir5 = Join-Path $tempRoot "empty"
    New-Item -ItemType Directory -Path $dir1, $dir2, $dir3, $dir4, $dir5 -Force | Out-Null

    $validWeather = '{"date":"2026-07-06","location":"\u6771\u4eac","weather":"\u6674","temp_high":32}'
    $validReading = '{"date":"2026-07-06","url":"https://example.com/a","title":"T1"}'
    $validEvent = '{"period":"2026-W28","source_file":"2026-W28-本周回顾.md","topic":"T1","tags":["a"]}'

    # Case 1: all files valid
    Write-Output "[Case 1] All-valid directory exits 0..."
    [IO.File]::WriteAllLines((Join-Path $dir1 "weather.jsonl"), @($validWeather, $validWeather), $utf8NoBom)
    [IO.File]::WriteAllLines((Join-Path $dir1 "deep_reading.jsonl"), @($validReading), $utf8NoBom)
    [IO.File]::WriteAllLines((Join-Path $dir1 "events.jsonl"), @($validEvent), $utf8NoBom)
    $r1 = Invoke-Validate $dir1
    Assert-True ($r1.ExitCode -eq 0) "Case 1 must exit 0. stdout=$($r1.StdOut) stderr=$($r1.StdErr)"

    # Case 2: one bad line reports filename:lineno
    Write-Output "[Case 2] Single bad line reports file and line number..."
    [IO.File]::WriteAllLines((Join-Path $dir2 "weather.jsonl"), @($validWeather, '{"date":"2026-07-07","weather":"broken"', $validWeather), $utf8NoBom)
    [IO.File]::WriteAllLines((Join-Path $dir2 "deep_reading.jsonl"), @($validReading), $utf8NoBom)
    $r2 = Invoke-Validate $dir2
    Assert-True ($r2.ExitCode -eq 1) "Case 2 must exit 1."
    Assert-True ($r2.StdOut -match "weather\.jsonl:2") "Case 2 must report weather.jsonl:2. stdout=$($r2.StdOut)"
    Assert-True ($r2.StdOut -match "Invalid") "Case 2 must report an error reason. stdout=$($r2.StdOut)"

    # Case 3: bad lines in multiple files all reported
    Write-Output "[Case 3] Bad lines in multiple files all reported..."
    [IO.File]::WriteAllLines((Join-Path $dir3 "weather.jsonl"), @('{"broken"', $validWeather), $utf8NoBom)
    [IO.File]::WriteAllLines((Join-Path $dir3 "deep_reading.jsonl"), @($validReading, 'not-json', $validReading), $utf8NoBom)
    [IO.File]::WriteAllLines((Join-Path $dir3 "events.jsonl"), @($validEvent), $utf8NoBom)
    $r3 = Invoke-Validate $dir3
    Assert-True ($r3.ExitCode -eq 1) "Case 3 must exit 1."
    Assert-True ($r3.StdOut -match "weather\.jsonl:1") "Case 3 must report weather.jsonl:1. stdout=$($r3.StdOut)"
    Assert-True ($r3.StdOut -match "deep_reading\.jsonl:2") "Case 3 must report deep_reading.jsonl:2. stdout=$($r3.StdOut)"

    # Case 4: missing files are skipped, still exits 0
    Write-Output "[Case 4] Missing files are skipped..."
    [IO.File]::WriteAllLines((Join-Path $dir4 "weather.jsonl"), @($validWeather), $utf8NoBom)
    $r4 = Invoke-Validate $dir4
    Assert-True ($r4.ExitCode -eq 0) "Case 4 must exit 0. stdout=$($r4.StdOut)"

    # Case 5: empty files are valid
    Write-Output "[Case 5] Empty file is valid..."
    [IO.File]::WriteAllText((Join-Path $dir5 "events.jsonl"), "", $utf8NoBom)
    $r5 = Invoke-Validate $dir5
    Assert-True ($r5.ExitCode -eq 0) "Case 5 must exit 0. stdout=$($r5.StdOut)"

    # Case 6: missing quote line is caught with a reason
    Write-Output "[Case 6] Missing-quote line caught with reason..."
    [IO.File]::WriteAllLines((Join-Path $dir1 "events.jsonl"), @('{"period":"2026-W28","topic":"broken"'), $utf8NoBom)
    $r6 = Invoke-Validate $dir1
    Assert-True ($r6.ExitCode -eq 1) "Case 6 must exit 1."
    Assert-True ($r6.StdOut -match "events\.jsonl:1") "Case 6 must report events.jsonl:1. stdout=$($r6.StdOut)"

    # Case 7: missing directory fails
    Write-Output "[Case 7] Missing directory exits 1..."
    $r7 = Invoke-Validate (Join-Path $tempRoot "does-not-exist")
    Assert-True ($r7.ExitCode -eq 1) "Case 7 must exit 1."

    Write-Output "PASS"
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force
    }
}

param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$validateScript = Join-Path $repoRoot "scripts\validate-knowledge.ps1"
$legacyFixture = Join-Path $repoRoot "tests\fixtures\knowledge-legacy"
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

function Copy-Examples {
    # examples/<name>.example.jsonl are the canonical fixtures.
    param([string]$Dir)
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    foreach ($name in @("weather", "deep_reading", "events", "monthly_knowledge")) {
        Copy-Item -LiteralPath (Join-Path $repoRoot "examples\$name.example.jsonl") -Destination (Join-Path $Dir "$name.jsonl")
    }
}

try {
    $dir1 = Join-Path $tempRoot "all-valid"
    $dir2 = Join-Path $tempRoot "one-bad"
    $dir3 = Join-Path $tempRoot "two-bad"
    $dir4 = Join-Path $tempRoot "missing-files"
    $dir5 = Join-Path $tempRoot "empty"
    New-Item -ItemType Directory -Path $dir2, $dir3, $dir4, $dir5 -Force | Out-Null
    Copy-Examples $dir1

    $validWeather = [IO.File]::ReadAllLines((Join-Path $dir1 "weather.jsonl"), $utf8NoBom)[0]
    $validReading = [IO.File]::ReadAllLines((Join-Path $dir1 "deep_reading.jsonl"), $utf8NoBom)[0]
    $validEvent = [IO.File]::ReadAllLines((Join-Path $dir1 "events.jsonl"), $utf8NoBom)[0]
    $validMonthly = [IO.File]::ReadAllLines((Join-Path $dir1 "monthly_knowledge.jsonl"), $utf8NoBom)[0]

    # Case 1: the canonical examples for all four kinds have 0 schema violations
    Write-Output "[Case 1] Canonical examples (four kinds) exit 0 with 0 violations..."
    $r1 = Invoke-Validate $dir1
    Assert-True ($r1.ExitCode -eq 0) "Case 1 must exit 0. stdout=$($r1.StdOut) stderr=$($r1.StdErr)"
    Assert-True ($r1.StdOut -match "violations=0\b") "Case 1 must report violations=0. stdout=$($r1.StdOut)"
    foreach ($name in @("weather", "deep_reading", "events", "monthly_knowledge")) {
        Assert-True ($r1.StdOut -match "$name\.jsonl: lines=\d+ invalid=0") "Case 1 must check $name.jsonl. stdout=$($r1.StdOut)"
    }

    # Case 2: one bad JSON line reports filename:lineno
    Write-Output "[Case 2] Single bad JSON line reports file and line number..."
    [IO.File]::WriteAllLines((Join-Path $dir2 "weather.jsonl"), @($validWeather, '{"date":"2026-07-07","condition":"broken"', $validWeather.Replace("2026-06-28", "2026-06-29")), $utf8NoBom)
    [IO.File]::WriteAllLines((Join-Path $dir2 "deep_reading.jsonl"), @($validReading), $utf8NoBom)
    $r2 = Invoke-Validate $dir2
    Assert-True ($r2.ExitCode -eq 1) "Case 2 must exit 1."
    Assert-True ($r2.StdOut -match "weather\.jsonl:2: \[weather\] Invalid JSON line") "Case 2 must report weather.jsonl:2. stdout=$($r2.StdOut)"
    Assert-True ($r2.StdOut -notmatch "weather\.jsonl:[13]:") "Case 2 must not report valid lines. stdout=$($r2.StdOut)"

    # Case 3: bad lines in multiple files all reported
    Write-Output "[Case 3] Bad lines in multiple files all reported..."
    [IO.File]::WriteAllLines((Join-Path $dir3 "weather.jsonl"), @('{"broken"', $validWeather), $utf8NoBom)
    [IO.File]::WriteAllLines((Join-Path $dir3 "deep_reading.jsonl"), @($validReading, 'not-json', $validReading.Replace("article", "article-2")), $utf8NoBom)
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
    [IO.File]::WriteAllText((Join-Path $dir5 "monthly_knowledge.jsonl"), "", $utf8NoBom)
    $r5 = Invoke-Validate $dir5
    Assert-True ($r5.ExitCode -eq 0) "Case 5 must exit 0. stdout=$($r5.StdOut)"

    # Case 6: missing quote line and blank line are caught with a reason
    Write-Output "[Case 6] Malformed and blank lines caught with reason..."
    $dir6 = Join-Path $tempRoot "malformed"
    Copy-Examples $dir6
    [IO.File]::WriteAllLines((Join-Path $dir6 "events.jsonl"), @('{"period":"2026-W28","topic":"broken"', '', $validEvent), $utf8NoBom)
    $r6 = Invoke-Validate $dir6
    Assert-True ($r6.ExitCode -eq 1) "Case 6 must exit 1."
    Assert-True ($r6.StdOut -match "events\.jsonl:1: \[events\] Invalid JSON line") "Case 6 must report events.jsonl:1. stdout=$($r6.StdOut)"
    Assert-True ($r6.StdOut -match "events\.jsonl:2: \[events\] Invalid JSON line: blank line") "Case 6 must report the blank line. stdout=$($r6.StdOut)"

    # Case 7: missing directory fails
    Write-Output "[Case 7] Missing directory exits 1..."
    $r7 = Invoke-Validate (Join-Path $tempRoot "does-not-exist")
    Assert-True ($r7.ExitCode -eq 1) "Case 7 must exit 1."

    # Case 8: non-canonical lines are reported with kind, line, and violation category
    Write-Output "[Case 8] Non-canonical lines are reported line by line..."
    $r8 = Invoke-Validate $legacyFixture
    Assert-True ($r8.ExitCode -eq 1) "Case 8 must exit 1."
    Assert-True ($r8.StdOut -match "weather\.jsonl:1: \[weather\] unknown_field temp_high") "Case 8 must report the unknown field temp_high. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -match "weather\.jsonl:1: \[weather\] missing_field condition") "Case 8 must report missing condition. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -match "weather\.jsonl:2: \[weather\] unknown_field high_temp_c") "Case 8 must report the unknown field high_temp_c. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -match "weather\.jsonl:7: \[weather\] type low_c: must not be null") "Case 8 must report null optional values. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -match "weather\.jsonl:3: \[weather\] provenance") "Case 8 must report missing provenance. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -match "weather\.jsonl:5: \[weather\] type warnings") "Case 8 must report warnings type. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -notmatch "weather\.jsonl:4:") "Case 8 must not report the canonical line 4. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -match "deep_reading\.jsonl:1: \[deep_reading\] unknown_field reason") "Case 8 must report deep_reading unknown fields. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -match "events\.jsonl:2: \[events\] Invalid JSON line: blank line") "Case 8 must report blank line. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -match "monthly_knowledge\.jsonl:2: \[monthly\] type span_days") "Case 8 must cover monthly_knowledge.jsonl. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -match "monthly_knowledge\.jsonl:3: \[monthly\] value type") "Case 8 must report monthly enum violation. stdout=$($r8.StdOut)"

    # Case 9: duplicate dedup keys inside a file are reported
    Write-Output "[Case 9] Duplicate keys are reported..."
    $dir9 = Join-Path $tempRoot "dup"
    Copy-Examples $dir9
    [IO.File]::WriteAllLines((Join-Path $dir9 "monthly_knowledge.jsonl"), @($validMonthly, $validMonthly), $utf8NoBom)
    $r9 = Invoke-Validate $dir9
    Assert-True ($r9.ExitCode -eq 1) "Case 9 must exit 1."
    Assert-True ($r9.StdOut -match "monthly_knowledge\.jsonl:2: \[monthly\] duplicate_key period\+topic: same key as line 1") "Case 9 must report duplicate key. stdout=$($r9.StdOut)"
    Assert-True ($r9.StdOut -notmatch "duplicate_key_conflict") "Case 9 identical duplicates are not a conflict. stdout=$($r9.StdOut)"

    # Case 10: same key with different content is a duplicate_key_conflict
    Write-Output "[Case 10] Same key with different content reports duplicate_key_conflict..."
    $dir10 = Join-Path $tempRoot "conflict"
    Copy-Examples $dir10
    $revised = $validMonthly.Replace('"confidence":"high"', '"confidence":"medium"')
    [IO.File]::WriteAllLines((Join-Path $dir10 "monthly_knowledge.jsonl"), @($validMonthly, $revised), $utf8NoBom)
    $r10 = Invoke-Validate $dir10
    Assert-True ($r10.ExitCode -eq 1) "Case 10 must exit 1."
    Assert-True ($r10.StdOut -match "monthly_knowledge\.jsonl:2: \[monthly\] duplicate_key_conflict period\+topic: same key as line 1 with different content") "Case 10 must report the conflict. stdout=$($r10.StdOut)"

    # Case 11: precipitation_summary is optional
    Write-Output "[Case 11] Weather without precipitation_summary is canonical..."
    $dir11 = Join-Path $tempRoot "no-precip"
    New-Item -ItemType Directory -Path $dir11 -Force | Out-Null
    $noPrecip = ($validWeather | ConvertFrom-Json)
    $noPrecip.PSObject.Properties.Remove("precipitation_summary")
    [IO.File]::WriteAllLines((Join-Path $dir11 "weather.jsonl"), @(($noPrecip | ConvertTo-Json -Compress)), $utf8NoBom)
    $r11 = Invoke-Validate $dir11
    Assert-True ($r11.ExitCode -eq 0) "Case 11 must exit 0. stdout=$($r11.StdOut)"

    Write-Output "PASS"
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force
    }
}

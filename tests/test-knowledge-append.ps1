param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$appendScript = Join-Path $repoRoot "scripts\append-knowledge.ps1"
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-knowledge-append-" + [guid]::NewGuid().ToString("N"))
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

function Invoke-Append {
    param(
        [Parameter(Mandatory = $true)]
        [string]$File,

        [Parameter(Mandatory = $true)]
        [string]$Kind,

        [Parameter(Mandatory = $true)]
        [string]$RecordsJsonFile
    )

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = "pwsh"
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = $utf8NoBom
    $startInfo.StandardErrorEncoding = $utf8NoBom
    foreach ($argument in @(
            "-NoProfile",
            "-File",
            $appendScript,
            "-File",
            $File,
            "-Kind",
            $Kind,
            "-RecordsJsonFile",
            $RecordsJsonFile
        )) {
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

function Write-RecordsFile {
    param(
        [string]$Path,
        [object[]]$Records
    )

    $json = $Records | ConvertTo-Json -Depth 6 -AsArray
    [IO.File]::WriteAllText($Path, $json, $utf8NoBom)
}

function Get-JsonLines {
    param([string]$Path)

    [IO.File]::ReadAllLines($Path, $utf8NoBom) | ForEach-Object { $_ | ConvertFrom-Json }
}

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    # Case 1: normal append to a new file
    Write-Output "[Case 1] Normal append to a new file..."
    $file1 = Join-Path $tempRoot "weather.jsonl"
    $rec1 = Join-Path $tempRoot "rec1.json"
    Write-RecordsFile $rec1 @(
        @{ date = "2026-07-06"; location = "东京"; weather = "晴"; temp_high = 32; temp_low = 24; week = 28; recap_date = "2026-07-12" },
        @{ date = "2026-07-07"; location = "东京"; weather = "雨"; temp_high = 28; temp_low = 22; week = 28; recap_date = "2026-07-12" }
    )
    $r1 = Invoke-Append $file1 "weather" $rec1
    Assert-True ($r1.ExitCode -eq 0) "Case 1 must exit 0. stderr=$($r1.StdErr)"
    $lines1 = [IO.File]::ReadAllLines($file1, $utf8NoBom)
    Assert-True ($lines1.Count -eq 2) "Case 1 must append 2 lines."
    foreach ($l in $lines1) { $null = $l | ConvertFrom-Json }
    Assert-True ($r1.StdOut -match "new=2\b") "Case 1 summary must report new=2. stdout=$($r1.StdOut)"
    Assert-True ($r1.StdOut -match "skipped=0\b") "Case 1 summary must report skipped=0. stdout=$($r1.StdOut)"

    # Case 2: existing history preserved byte-for-byte
    Write-Output "[Case 2] Existing history preserved byte-for-byte..."
    $file2 = Join-Path $tempRoot "deep_reading.jsonl"
    $rec2 = Join-Path $tempRoot "rec2.json"
    [IO.File]::WriteAllText($file2, '{"date":"2026-07-05","url":"https://example.com/old","title":"OLD"}' + "`n", $utf8NoBom)
    $before2 = [IO.File]::ReadAllBytes($file2)
    Write-RecordsFile $rec2 @(
        @{ date = "2026-07-06"; url = "https://example.com/new"; title = "NEW" }
    )
    $r2 = Invoke-Append $file2 "deep_reading" $rec2
    Assert-True ($r2.ExitCode -eq 0) "Case 2 must exit 0. stderr=$($r2.StdErr)"
    $lines2 = [IO.File]::ReadAllLines($file2, $utf8NoBom)
    Assert-True ($lines2.Count -eq 2) "Case 2 must have 2 lines after append."
    Assert-True (([IO.File]::ReadAllBytes($file2)[0..($before2.Length - 1)] -join ",") -eq ($before2 -join ",")) "Case 2 must not modify the existing first line."
    $parsed2 = Get-JsonLines $file2
    Assert-True ($parsed2[0].title -eq "OLD") "Case 2 first record must be untouched."

    # Case 3: weather dedup by date + location (same location, same date)
    Write-Output "[Case 3] Weather dedup by date+location (same location)..."
    $file3 = Join-Path $tempRoot "w3.jsonl"
    $rec3 = Join-Path $tempRoot "rec3.json"
    [IO.File]::WriteAllText($file3, '{"date":"2026-07-06","location":"东京","weather":"existing"}' + "`n", $utf8NoBom)
    Write-RecordsFile $rec3 @(
        @{ date = "2026-07-06"; location = "东京"; weather = "dup" },
        @{ date = "2026-07-07"; location = "东京"; weather = "new" }
    )
    $r3 = Invoke-Append $file3 "weather" $rec3
    Assert-True ($r3.ExitCode -eq 0) "Case 3 must exit 0. stderr=$($r3.StdErr)"
    Assert-True ($r3.StdOut -match "new=1\b") "Case 3 must append 1. stdout=$($r3.StdOut)"
    Assert-True ($r3.StdOut -match "skipped=1\b") "Case 3 must skip 1. stdout=$($r3.StdOut)"
    $lines3 = [IO.File]::ReadAllLines($file3, $utf8NoBom)
    Assert-True ($lines3.Count -eq 2) "Case 3 must keep 2 lines total."

    # Case 3b: weather dedup by date + location (multi-location)
    Write-Output "[Case 3b] Weather dedup by date+location..."
    $file3b = Join-Path $tempRoot "w3b.jsonl"
    $rec3b = Join-Path $tempRoot "rec3b.json"
    [IO.File]::WriteAllText($file3b, '{"date":"2026-07-06","location":"大阪府八尾市","weather":"existing"}' + "`n", $utf8NoBom)
    Write-RecordsFile $rec3b @(
        @{ date = "2026-07-06"; location = "大阪府八尾市"; weather = "dup" },
        @{ date = "2026-07-06"; location = "上海市浦东新区"; weather = "second" },
        @{ date = "2026-07-07"; location = "大阪府八尾市"; weather = "nextday" }
    )
    $r3b = Invoke-Append $file3b "weather" $rec3b
    Assert-True ($r3b.ExitCode -eq 0) "Case 3b must exit 0. stderr=$($r3b.StdErr)"
    Assert-True ($r3b.StdOut -match "new=2\b") "Case 3b must append 2 (different location / different date). stdout=$($r3b.StdOut)"
    Assert-True ($r3b.StdOut -match "skipped=1\b") "Case 3b must skip 1 (same date+location). stdout=$($r3b.StdOut)"
    $lines3b = [IO.File]::ReadAllLines($file3b, $utf8NoBom)
    Assert-True ($lines3b.Count -eq 3) "Case 3b must keep 3 lines total."

    # Case 4: deep_reading dedup by date+url (same date, different url appends)
    Write-Output "[Case 4] Deep reading dedup by date+url..."
    $file4 = Join-Path $tempRoot "d4.jsonl"
    $rec4 = Join-Path $tempRoot "rec4.json"
    [IO.File]::WriteAllText($file4, '{"date":"2026-07-06","url":"https://example.com/a","title":"A"}' + "`n", $utf8NoBom)
    Write-RecordsFile $rec4 @(
        @{ date = "2026-07-06"; url = "https://example.com/a"; title = "DUP" },
        @{ date = "2026-07-06"; url = "https://example.com/b"; title = "B" },
        @{ date = "2026-07-07"; url = "https://example.com/a"; title = "C" }
    )
    $r4 = Invoke-Append $file4 "deep_reading" $rec4
    Assert-True ($r4.ExitCode -eq 0) "Case 4 must exit 0. stderr=$($r4.StdErr)"
    Assert-True ($r4.StdOut -match "new=2\b") "Case 4 must append 2. stdout=$($r4.StdOut)"
    Assert-True ($r4.StdOut -match "skipped=1\b") "Case 4 must skip 1. stdout=$($r4.StdOut)"

    # Case 5: events dedup by period+source_file+topic
    Write-Output "[Case 5] Events dedup by period+source_file+topic..."
    $file5 = Join-Path $tempRoot "e5.jsonl"
    $rec5 = Join-Path $tempRoot "rec5.json"
    [IO.File]::WriteAllText($file5, '{"period":"2026-W28","source_file":"2026-W28-本周回顾.md","topic":"T1"}' + "`n", $utf8NoBom)
    Write-RecordsFile $rec5 @(
        @{ period = "2026-W28"; source_file = "2026-W28-本周回顾.md"; topic = "T1"; tags = @("a") },
        @{ period = "2026-W28"; source_file = "2026-W28-本周回顾.md"; topic = "T2"; tags = @("b") },
        @{ period = "2026-W29"; source_file = "2026-W28-本周回顾.md"; topic = "T1"; tags = @("c") }
    )
    $r5 = Invoke-Append $file5 "events" $rec5
    Assert-True ($r5.ExitCode -eq 0) "Case 5 must exit 0. stderr=$($r5.StdErr)"
    Assert-True ($r5.StdOut -match "new=2\b") "Case 5 must append 2. stdout=$($r5.StdOut)"
    Assert-True ($r5.StdOut -match "skipped=1\b") "Case 5 must skip 1. stdout=$($r5.StdOut)"

    # Case 6: Chinese + embedded quotes survive round trip via serializer
    Write-Output "[Case 6] Chinese and embedded quotes survive round trip..."
    $file6 = Join-Path $tempRoot "w6.jsonl"
    $rec6 = Join-Path $tempRoot "rec6.json"
    Write-RecordsFile $rec6 @(
        @{ date = "2026-07-08"; location = "东京"; weather = "晴"; summary = '从"今年能否结束"被重新定义' },
        @{ date = "2026-07-09"; location = "大阪"; weather = "雨"; summary = '条款被批评为"事实上男系男子维持"' }
    )
    $r6 = Invoke-Append $file6 "weather" $rec6
    Assert-True ($r6.ExitCode -eq 0) "Case 6 must exit 0. stderr=$($r6.StdErr)"
    $parsed6 = Get-JsonLines $file6
    Assert-True ($parsed6.Count -eq 2) "Case 6 must have 2 parsed lines."
    Assert-True ($parsed6[0].location -eq "东京") "Case 6 Chinese must round trip."
    Assert-True ($parsed6[0].summary -eq '从"今年能否结束"被重新定义') "Case 6 embedded quotes must round trip via serializer."

    # Case 7: malformed history fails closed without touching the file
    Write-Output "[Case 7] Malformed history fails closed without touching the file..."
    $file7 = Join-Path $tempRoot "w7.jsonl"
    $rec7 = Join-Path $tempRoot "rec7.json"
    [IO.File]::WriteAllText($file7, '{"date":"2026-07-06","weather":"ok"}' + "`n" + '{"date":"2026-07-07","weather":"broken"' + "`n", $utf8NoBom)
    $before7 = [IO.File]::ReadAllBytes($file7)
    Write-RecordsFile $rec7 @(
        @{ date = "2026-07-10"; location = "东京"; weather = "new" }
    )
    $r7 = Invoke-Append $file7 "weather" $rec7
    Assert-True ($r7.ExitCode -ne 0) "Case 7 must exit non-zero."
    Assert-True (($r7.StdOut + $r7.StdErr) -match "w7\.jsonl:2") "Case 7 must report file and line number 2."
    Assert-True ((($r7.StdOut + $r7.StdErr) -match "w7\.jsonl:1") -eq $false) "Case 7 must not report the valid line 1 as bad."
    Assert-True (([IO.File]::ReadAllBytes($file7) -join ",") -eq ($before7 -join ",")) "Case 7 must not modify the file."

    # Case 8: appended file stays UTF-8 no BOM
    Write-Output "[Case 8] Appended file stays UTF-8 no BOM..."
    $bytes8 = [IO.File]::ReadAllBytes($file1)
    Assert-True (-not ($bytes8.Length -ge 3 -and $bytes8[0] -eq 0xEF -and $bytes8[1] -eq 0xBB -and $bytes8[2] -eq 0xBF)) "Case 8 must have no BOM."

    # Case 9: malformed RecordsJsonFile fails closed, target untouched
    Write-Output "[Case 9] Malformed RecordsJsonFile fails closed..."
    $file9 = Join-Path $tempRoot "w9.jsonl"
    $rec9 = Join-Path $tempRoot "rec9.json"
    [IO.File]::WriteAllText($rec9, '{"date":"2026-07-06","weather":"unterminated', $utf8NoBom)
    $r9 = Invoke-Append $file9 "weather" $rec9
    Assert-True ($r9.ExitCode -ne 0) "Case 9 must exit non-zero."
    Assert-True (-not (Test-Path -LiteralPath $file9)) "Case 9 must not create the target file."

    # Case 10: unsupported kind fails closed
    Write-Output "[Case 10] Unsupported kind fails closed..."
    $file10 = Join-Path $tempRoot "x10.jsonl"
    $rec10 = Join-Path $tempRoot "rec10.json"
    Write-RecordsFile $rec10 @(
        @{ date = "2026-07-06" }
    )
    $r10 = Invoke-Append $file10 "monthly" $rec10
    Assert-True ($r10.ExitCode -ne 0) "Case 10 must exit non-zero."
    Assert-True (-not (Test-Path -LiteralPath $file10)) "Case 10 must not create the target file."

    # Case 11: duplicates inside the input are written once
    Write-Output "[Case 11] Duplicates inside the input are written once..."
    $file11 = Join-Path $tempRoot "w11.jsonl"
    $rec11 = Join-Path $tempRoot "rec11.json"
    Write-RecordsFile $rec11 @(
        @{ date = "2026-07-11"; location = "东京"; weather = "a" },
        @{ date = "2026-07-11"; location = "东京"; weather = "b" },
        @{ date = "2026-07-12"; location = "东京"; weather = "c" }
    )
    $r11 = Invoke-Append $file11 "weather" $rec11
    Assert-True ($r11.ExitCode -eq 0) "Case 11 must exit 0. stderr=$($r11.StdErr)"
    Assert-True ($r11.StdOut -match "new=2\b") "Case 11 must append 2. stdout=$($r11.StdOut)"
    Assert-True ($r11.StdOut -match "skipped=1\b") "Case 11 must skip 1. stdout=$($r11.StdOut)"
    $lines11 = [IO.File]::ReadAllLines($file11, $utf8NoBom)
    Assert-True ($lines11.Count -eq 2) "Case 11 must have 2 lines total."

    # Case 12: file without trailing newline still appends cleanly
    Write-Output "[Case 12] File without trailing newline appends cleanly..."
    $file12 = Join-Path $tempRoot "w12.jsonl"
    $rec12 = Join-Path $tempRoot "rec12.json"
    [IO.File]::WriteAllText($file12, '{"date":"2026-07-06","location":"东京","weather":"ok"}', $utf8NoBom)
    Write-RecordsFile $rec12 @(
        @{ date = "2026-07-07"; location = "东京"; weather = "new" }
    )
    $r12 = Invoke-Append $file12 "weather" $rec12
    Assert-True ($r12.ExitCode -eq 0) "Case 12 must exit 0. stderr=$($r12.StdErr)"
    $parsed12 = Get-JsonLines $file12
    Assert-True ($parsed12.Count -eq 2) "Case 12 must have 2 valid lines."

    # Case 13: missing parent directory is created silently
    Write-Output "[Case 13] Missing parent directory is created silently..."
    $nestedDir13 = Join-Path $tempRoot "nested13\deep\dir"
    $file13 = Join-Path $nestedDir13 "weather.jsonl"
    $rec13 = Join-Path $tempRoot "rec13.json"
    Write-RecordsFile $rec13 @(
        @{ date = "2026-07-13"; location = "东京"; weather = "sunny" }
    )
    $r13 = Invoke-Append $file13 "weather" $rec13
    Assert-True ($r13.ExitCode -eq 0) "Case 13 must exit 0. stderr=$($r13.StdErr)"
    Assert-True (Test-Path -LiteralPath $nestedDir13) "Case 13 must create the parent directory."
    Assert-True (Test-Path -LiteralPath $file13) "Case 13 must create the target file."
    $parsed13 = Get-JsonLines $file13
    Assert-True ($parsed13.Count -eq 1) "Case 13 must have 1 valid line."
    Assert-True ($parsed13[0].weather -eq "sunny") "Case 13 record must round trip."

    # Case 14: fail-closed does not create the parent directory
    Write-Output "[Case 14] Fail-closed does not create the parent directory..."
    $nestedDir14 = Join-Path $tempRoot "nested14\dir"
    $file14 = Join-Path $nestedDir14 "weather.jsonl"
    $rec14 = Join-Path $tempRoot "rec14.json"
    [IO.File]::WriteAllText($rec14, '{"broken', $utf8NoBom)
    $r14 = Invoke-Append $file14 "weather" $rec14
    Assert-True ($r14.ExitCode -ne 0) "Case 14 must exit non-zero."
    Assert-True (-not (Test-Path -LiteralPath $nestedDir14)) "Case 14 must not create the parent directory."

    # Case 15: weather record missing location fails closed
    Write-Output "[Case 15] Weather record missing location fails closed..."
    $file15 = Join-Path $tempRoot "w15.jsonl"
    $rec15 = Join-Path $tempRoot "rec15.json"
    Write-RecordsFile $rec15 @(
        @{ date = "2026-07-14"; weather = "no location" },
        @{ date = "2026-07-15"; location = "东京"; weather = "ok" }
    )
    $r15 = Invoke-Append $file15 "weather" $rec15
    Assert-True ($r15.ExitCode -ne 0) "Case 15 must exit non-zero on missing location."
    Assert-True (($r15.StdOut + $r15.StdErr) -match "location") "Case 15 must name the missing location field. stderr=$($r15.StdErr)"
    Assert-True (-not (Test-Path -LiteralPath $file15)) "Case 15 must not create the target file."

    # Case 16: weather record with whitespace-only location fails closed
    Write-Output "[Case 16] Whitespace-only location fails closed..."
    $file16 = Join-Path $tempRoot "w16.jsonl"
    $rec16 = Join-Path $tempRoot "rec16.json"
    Write-RecordsFile $rec16 @(
        @{ date = "2026-07-14"; location = "   "; weather = "blank" }
    )
    $r16 = Invoke-Append $file16 "weather" $rec16
    Assert-True ($r16.ExitCode -ne 0) "Case 16 must exit non-zero on whitespace-only location."
    Assert-True (-not (Test-Path -LiteralPath $file16)) "Case 16 must not create the target file."

    # Case 17: location identity is exact (Ordinal) - case differences are distinct records
    Write-Output "[Case 17] Location identity is exact: case differences are distinct..."
    $file17 = Join-Path $tempRoot "w17.jsonl"
    $rec17 = Join-Path $tempRoot "rec17.json"
    Write-RecordsFile $rec17 @(
        @{ date = "2026-07-14"; location = "Osaka"; weather = "a" },
        @{ date = "2026-07-14"; location = "osaka"; weather = "b" }
    )
    $r17 = Invoke-Append $file17 "weather" $rec17
    Assert-True ($r17.ExitCode -eq 0) "Case 17 must exit 0. stderr=$($r17.StdErr)"
    Assert-True ($r17.StdOut -match "new=2\b") "Case 17 must append both case-different locations (exact identity). stdout=$($r17.StdOut)"
    Assert-True ($r17.StdOut -match "skipped=0\b") "Case 17 must not dedup case-different locations. stdout=$($r17.StdOut)"

    Write-Output "PASS"
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force
    }
}

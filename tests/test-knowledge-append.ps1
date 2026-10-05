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

    $json = ConvertTo-Json -InputObject $Records -Depth 6
    [IO.File]::WriteAllText($Path, $json, $utf8NoBom)
}

function Get-JsonLines {
    param([string]$Path)

    [IO.File]::ReadAllLines($Path, $utf8NoBom) | ForEach-Object { $_ | ConvertFrom-Json }
}

function Set-RecordFields {
    param($Record, [hashtable]$Set, [string[]]$Remove)
    if ($Set) { foreach ($k in $Set.Keys) { $Record[$k] = $Set[$k] } }
    if ($Remove) { foreach ($k in $Remove) { $Record.Remove($k) } }
    return $Record
}

# Canonical record builders (schema authority: scripts/lib/knowledge-schema.ps1).
function New-Weather {
    param([string]$Date, [string]$Location = "大阪府八尾市", [hashtable]$Set, [string[]]$Remove)
    $r = [ordered]@{
        date = $Date; location = $Location; condition = "晴"; high_c = 30; low_c = 22
        precipitation_summary = "无降水"; source_file = "$Date-早间简报.md"; created_from = "weekly-recap"
    }
    return (Set-RecordFields $r $Set $Remove)
}

function New-Reading {
    param([string]$Date, [string]$Url, [hashtable]$Set, [string[]]$Remove)
    $r = [ordered]@{
        date = $Date; title = "Example"; url = $Url; source = "Pew Research Center"; topic = "公共政策"
        article_type = "research report"; why_it_matters = "理解社会态度变化。"; learning_direction = "公共政策 / 社会调查"
        source_file = "$Date-早间简报.md"; created_from = "weekly-recap"
    }
    return (Set-RecordFields $r $Set $Remove)
}

function New-Event {
    param([string]$Period, [string]$Topic, [hashtable]$Set, [string[]]$Remove)
    $r = [ordered]@{
        period = $Period; topic = $Topic; what_changed = "本周出现相关变化。"; why_it_matters = "值得持续关注。"
        source_file = "$Period-本周回顾.md"; tags = @("日本", "经济")
    }
    return (Set-RecordFields $r $Set $Remove)
}

function New-Monthly {
    param([string]$Period, [string]$Topic, [hashtable]$Set, [string[]]$Remove)
    $r = [ordered]@{
        period = $Period; granularity = "month"; type = "insight"; topic = $Topic; thesis = "跨周主线判断。"
        shifts = @("方向从 A 转向 B"); source_periods = @("2026-W23", "2026-W25")
        structural_gain = "把分散事件连成弧线。"; span_days = 28; confidence = "high"
    }
    return (Set-RecordFields $r $Set $Remove)
}

function Assert-Rejected {
    param([string]$Case, [string]$Kind, [object[]]$Records, [string]$ExpectPattern)
    $file = Join-Path $tempRoot ("{0}-target.jsonl" -f $Case)
    $rec = Join-Path $tempRoot ("{0}-rec.json" -f $Case)
    Write-RecordsFile $rec $Records
    $r = Invoke-Append $file $Kind $rec
    Assert-True ($r.ExitCode -ne 0) "$Case must exit non-zero. stdout=$($r.StdOut)"
    Assert-True (-not (Test-Path -LiteralPath $file)) "$Case must not create the target file."
    if ($ExpectPattern) {
        Assert-True (($r.StdOut + $r.StdErr) -match $ExpectPattern) "$Case must report /$ExpectPattern/. stderr=$($r.StdErr)"
    }
}

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    # Case 1: normal append to a new file, canonical key order
    Write-Output "[Case 1] Normal append to a new file..."
    $file1 = Join-Path $tempRoot "weather.jsonl"
    $rec1 = Join-Path $tempRoot "rec1.json"
    Write-RecordsFile $rec1 @(
        (New-Weather "2026-07-06" -Set @{ umbrella_advice = "建议带伞"; warnings = @("雷注意報") }),
        (New-Weather "2026-07-07" -Set @{ condition = "雨"; high_c = 28.5; low_c = 22 })
    )
    $r1 = Invoke-Append $file1 "weather" $rec1
    Assert-True ($r1.ExitCode -eq 0) "Case 1 must exit 0. stderr=$($r1.StdErr)"
    $lines1 = [IO.File]::ReadAllLines($file1, $utf8NoBom)
    Assert-True ($lines1.Count -eq 2) "Case 1 must append 2 lines."
    Assert-True ($lines1[0] -ceq '{"date":"2026-07-06","location":"大阪府八尾市","condition":"晴","high_c":30,"low_c":22,"precipitation_summary":"无降水","warnings":["雷注意報"],"umbrella_advice":"建议带伞","source_file":"2026-07-06-早间简报.md","created_from":"weekly-recap"}') "Case 1 must serialize in canonical key order. got=$($lines1[0])"
    Assert-True (($lines1[1] | ConvertFrom-Json).high_c -eq 28.5) "Case 1 decimal temperature must round trip."
    Assert-True ($r1.StdOut -match "new=2\b") "Case 1 summary must report new=2. stdout=$($r1.StdOut)"
    Assert-True ($r1.StdOut -match "skipped=0\b") "Case 1 summary must report skipped=0. stdout=$($r1.StdOut)"

    # Case 2: existing history preserved byte-for-byte
    Write-Output "[Case 2] Existing history preserved byte-for-byte..."
    $file2 = Join-Path $tempRoot "deep_reading.jsonl"
    $rec2 = Join-Path $tempRoot "rec2.json"
    $old2 = (New-Reading "2026-07-05" "https://example.com/old" -Set @{ title = "OLD" }) | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($file2, $old2 + "`n", $utf8NoBom)
    $before2 = [IO.File]::ReadAllBytes($file2)
    Write-RecordsFile $rec2 @((New-Reading "2026-07-06" "https://example.com/new" -Set @{ title = "NEW" }))
    $r2 = Invoke-Append $file2 "deep_reading" $rec2
    Assert-True ($r2.ExitCode -eq 0) "Case 2 must exit 0. stderr=$($r2.StdErr)"
    $lines2 = [IO.File]::ReadAllLines($file2, $utf8NoBom)
    Assert-True ($lines2.Count -eq 2) "Case 2 must have 2 lines after append."
    Assert-True (([IO.File]::ReadAllBytes($file2)[0..($before2.Length - 1)] -join ",") -eq ($before2 -join ",")) "Case 2 must not modify the existing first line."
    Assert-True ((Get-JsonLines $file2)[0].title -eq "OLD") "Case 2 first record must be untouched."

    # Case 3: weather dedup by date + location (same location, same date)
    Write-Output "[Case 3] Weather dedup by date+location (same location)..."
    $file3 = Join-Path $tempRoot "w3.jsonl"
    $rec3 = Join-Path $tempRoot "rec3.json"
    [IO.File]::WriteAllText($file3, ((New-Weather "2026-07-06" "东京") | ConvertTo-Json -Compress) + "`n", $utf8NoBom)
    Write-RecordsFile $rec3 @(
        (New-Weather "2026-07-06" "东京"),
        (New-Weather "2026-07-07" "东京")
    )
    $r3 = Invoke-Append $file3 "weather" $rec3
    Assert-True ($r3.ExitCode -eq 0) "Case 3 must exit 0. stderr=$($r3.StdErr)"
    Assert-True ($r3.StdOut -match "new=1\b") "Case 3 must append 1. stdout=$($r3.StdOut)"
    Assert-True ($r3.StdOut -match "skipped=1\b") "Case 3 must skip 1. stdout=$($r3.StdOut)"
    Assert-True ([IO.File]::ReadAllLines($file3, $utf8NoBom).Count -eq 2) "Case 3 must keep 2 lines total."

    # Case 3b: weather dedup by date + location (multi-location)
    Write-Output "[Case 3b] Weather dedup by date+location..."
    $file3b = Join-Path $tempRoot "w3b.jsonl"
    $rec3b = Join-Path $tempRoot "rec3b.json"
    [IO.File]::WriteAllText($file3b, ((New-Weather "2026-07-06") | ConvertTo-Json -Compress) + "`n", $utf8NoBom)
    Write-RecordsFile $rec3b @(
        (New-Weather "2026-07-06"),
        (New-Weather "2026-07-06" "上海市浦东新区"),
        (New-Weather "2026-07-07")
    )
    $r3b = Invoke-Append $file3b "weather" $rec3b
    Assert-True ($r3b.ExitCode -eq 0) "Case 3b must exit 0. stderr=$($r3b.StdErr)"
    Assert-True ($r3b.StdOut -match "new=2\b") "Case 3b must append 2 (different location / different date). stdout=$($r3b.StdOut)"
    Assert-True ($r3b.StdOut -match "skipped=1\b") "Case 3b must skip 1 (same date+location). stdout=$($r3b.StdOut)"
    Assert-True ([IO.File]::ReadAllLines($file3b, $utf8NoBom).Count -eq 3) "Case 3b must keep 3 lines total."

    # Case 4: deep_reading dedup by date+url (same date, different url appends)
    Write-Output "[Case 4] Deep reading dedup by date+url..."
    $file4 = Join-Path $tempRoot "d4.jsonl"
    $rec4 = Join-Path $tempRoot "rec4.json"
    [IO.File]::WriteAllText($file4, ((New-Reading "2026-07-06" "https://example.com/a") | ConvertTo-Json -Compress) + "`n", $utf8NoBom)
    Write-RecordsFile $rec4 @(
        (New-Reading "2026-07-06" "https://example.com/a"),
        (New-Reading "2026-07-06" "https://example.com/b"),
        (New-Reading "2026-07-07" "https://example.com/a")
    )
    $r4 = Invoke-Append $file4 "deep_reading" $rec4
    Assert-True ($r4.ExitCode -eq 0) "Case 4 must exit 0. stderr=$($r4.StdErr)"
    Assert-True ($r4.StdOut -match "new=2\b") "Case 4 must append 2. stdout=$($r4.StdOut)"
    Assert-True ($r4.StdOut -match "skipped=1\b") "Case 4 must skip 1. stdout=$($r4.StdOut)"

    # Case 5: events dedup by period+source_file+topic
    Write-Output "[Case 5] Events dedup by period+source_file+topic..."
    $file5 = Join-Path $tempRoot "e5.jsonl"
    $rec5 = Join-Path $tempRoot "rec5.json"
    [IO.File]::WriteAllText($file5, ((New-Event "2026-W28" "T1") | ConvertTo-Json -Compress) + "`n", $utf8NoBom)
    Write-RecordsFile $rec5 @(
        (New-Event "2026-W28" "T1"),
        (New-Event "2026-W28" "T2"),
        (New-Event "2026-W29" "T1" -Set @{ source_file = "2026-W28-本周回顾.md" })
    )
    $r5 = Invoke-Append $file5 "events" $rec5
    Assert-True ($r5.ExitCode -eq 0) "Case 5 must exit 0. stderr=$($r5.StdErr)"
    Assert-True ($r5.StdOut -match "new=2\b") "Case 5 must append 2. stdout=$($r5.StdOut)"
    Assert-True ($r5.StdOut -match "skipped=1\b") "Case 5 must skip 1. stdout=$($r5.StdOut)"

    # Case 5b: monthly dedup by period+topic (identical re-run is skipped)
    Write-Output "[Case 5b] Monthly dedup by period+topic..."
    $file5b = Join-Path $tempRoot "monthly_knowledge.jsonl"
    $rec5b = Join-Path $tempRoot "rec5b.json"
    [IO.File]::WriteAllText($file5b, ((New-Monthly "2026-06" "波斯湾冲突弧线") | ConvertTo-Json -Compress) + "`n", $utf8NoBom)
    Write-RecordsFile $rec5b @(
        (New-Monthly "2026-06" "波斯湾冲突弧线"),
        (New-Monthly "2026-06" "日元走势" -Set @{ type = "forecast"; confidence = "low"; carry = @("上月判断部分验证"); open = @(); note = "把握较低"; source_files = @("2026-W23-本周回顾.md") }),
        (New-Monthly "2026-07" "波斯湾冲突弧线")
    )
    $r5b = Invoke-Append $file5b "monthly" $rec5b
    Assert-True ($r5b.ExitCode -eq 0) "Case 5b must exit 0. stderr=$($r5b.StdErr)"
    Assert-True ($r5b.StdOut -match "new=2\b") "Case 5b must append 2. stdout=$($r5b.StdOut)"
    Assert-True ($r5b.StdOut -match "skipped=1\b") "Case 5b must skip the identical period+topic record. stdout=$($r5b.StdOut)"
    $raw5b = [IO.File]::ReadAllLines($file5b, $utf8NoBom)
    Assert-True ($raw5b[1] -match '"open":\[\]') "Case 5b empty optional array must serialize as []. got=$($raw5b[1])"
    Assert-True ($raw5b[1] -match '"source_files":\["2026-W23-本周回顾\.md"\]') "Case 5b single-item array must stay an array. got=$($raw5b[1])"

    # Case 6: Chinese + embedded quotes survive round trip via serializer
    Write-Output "[Case 6] Chinese and embedded quotes survive round trip..."
    $file6 = Join-Path $tempRoot "w6.jsonl"
    $rec6 = Join-Path $tempRoot "rec6.json"
    Write-RecordsFile $rec6 @(
        (New-Weather "2026-07-08" "东京" -Set @{ precipitation_summary = '从"今年能否结束"被重新定义' }),
        (New-Weather "2026-07-09" "大阪" -Set @{ umbrella_advice = '条款被批评为"事实上男系男子维持"' })
    )
    $r6 = Invoke-Append $file6 "weather" $rec6
    Assert-True ($r6.ExitCode -eq 0) "Case 6 must exit 0. stderr=$($r6.StdErr)"
    $parsed6 = Get-JsonLines $file6
    Assert-True ($parsed6.Count -eq 2) "Case 6 must have 2 parsed lines."
    Assert-True ($parsed6[0].location -eq "东京") "Case 6 Chinese must round trip."
    Assert-True ($parsed6[0].precipitation_summary -eq '从"今年能否结束"被重新定义') "Case 6 embedded quotes must round trip via serializer."

    # Case 7: malformed history fails closed without touching the file
    Write-Output "[Case 7] Malformed history fails closed without touching the file..."
    $file7 = Join-Path $tempRoot "w7.jsonl"
    $rec7 = Join-Path $tempRoot "rec7.json"
    [IO.File]::WriteAllText($file7, ((New-Weather "2026-07-06") | ConvertTo-Json -Compress) + "`n" + '{"date":"2026-07-07","condition":"broken"' + "`n", $utf8NoBom)
    $before7 = [IO.File]::ReadAllBytes($file7)
    Write-RecordsFile $rec7 @((New-Weather "2026-07-10"))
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
    [IO.File]::WriteAllText($rec9, '{"date":"2026-07-06","condition":"unterminated', $utf8NoBom)
    $r9 = Invoke-Append $file9 "weather" $rec9
    Assert-True ($r9.ExitCode -ne 0) "Case 9 must exit non-zero."
    Assert-True (-not (Test-Path -LiteralPath $file9)) "Case 9 must not create the target file."

    # Case 10: unsupported kind fails closed
    Write-Output "[Case 10] Unsupported kind fails closed..."
    $file10 = Join-Path $tempRoot "x10.jsonl"
    $rec10 = Join-Path $tempRoot "rec10.json"
    Write-RecordsFile $rec10 @(@{ date = "2026-07-06" })
    $r10 = Invoke-Append $file10 "bogus" $rec10
    Assert-True ($r10.ExitCode -ne 0) "Case 10 must exit non-zero."
    Assert-True (-not (Test-Path -LiteralPath $file10)) "Case 10 must not create the target file."

    # Case 11: identical duplicates inside the input are written once
    Write-Output "[Case 11] Duplicates inside the input are written once..."
    $file11 = Join-Path $tempRoot "w11.jsonl"
    $rec11 = Join-Path $tempRoot "rec11.json"
    Write-RecordsFile $rec11 @(
        (New-Weather "2026-07-11" "东京"),
        (New-Weather "2026-07-11" "东京"),
        (New-Weather "2026-07-12" "东京")
    )
    $r11 = Invoke-Append $file11 "weather" $rec11
    Assert-True ($r11.ExitCode -eq 0) "Case 11 must exit 0. stderr=$($r11.StdErr)"
    Assert-True ($r11.StdOut -match "new=2\b") "Case 11 must append 2. stdout=$($r11.StdOut)"
    Assert-True ($r11.StdOut -match "skipped=1\b") "Case 11 must skip 1. stdout=$($r11.StdOut)"
    Assert-True ([IO.File]::ReadAllLines($file11, $utf8NoBom).Count -eq 2) "Case 11 must have 2 lines total."

    # Case 12: file without trailing newline still appends cleanly
    Write-Output "[Case 12] File without trailing newline appends cleanly..."
    $file12 = Join-Path $tempRoot "w12.jsonl"
    $rec12 = Join-Path $tempRoot "rec12.json"
    [IO.File]::WriteAllText($file12, ((New-Weather "2026-07-06" "东京") | ConvertTo-Json -Compress), $utf8NoBom)
    Write-RecordsFile $rec12 @((New-Weather "2026-07-07" "东京"))
    $r12 = Invoke-Append $file12 "weather" $rec12
    Assert-True ($r12.ExitCode -eq 0) "Case 12 must exit 0. stderr=$($r12.StdErr)"
    Assert-True ((Get-JsonLines $file12).Count -eq 2) "Case 12 must have 2 valid lines."

    # Case 12b: an existing empty file does not gain a leading blank line
    Write-Output "[Case 12b] Empty existing file appends without a blank first line..."
    $file12b = Join-Path $tempRoot "w12b.jsonl"
    $rec12b = Join-Path $tempRoot "rec12b.json"
    [IO.File]::WriteAllText($file12b, "", $utf8NoBom)
    Write-RecordsFile $rec12b @((New-Weather "2026-07-07"))
    $r12b = Invoke-Append $file12b "weather" $rec12b
    Assert-True ($r12b.ExitCode -eq 0) "Case 12b must exit 0. stderr=$($r12b.StdErr)"
    $lines12b = [IO.File]::ReadAllLines($file12b, $utf8NoBom)
    Assert-True ($lines12b.Count -eq 1 -and -not [string]::IsNullOrWhiteSpace($lines12b[0])) "Case 12b must not start with a blank line."

    # Case 13: missing parent directory is created silently
    Write-Output "[Case 13] Missing parent directory is created silently..."
    $nestedDir13 = Join-Path $tempRoot "nested13\deep\dir"
    $file13 = Join-Path $nestedDir13 "weather.jsonl"
    $rec13 = Join-Path $tempRoot "rec13.json"
    Write-RecordsFile $rec13 @((New-Weather "2026-07-13" "东京" -Set @{ condition = "sunny" }))
    $r13 = Invoke-Append $file13 "weather" $rec13
    Assert-True ($r13.ExitCode -eq 0) "Case 13 must exit 0. stderr=$($r13.StdErr)"
    Assert-True (Test-Path -LiteralPath $nestedDir13) "Case 13 must create the parent directory."
    $parsed13 = Get-JsonLines $file13
    Assert-True ($parsed13.Count -eq 1) "Case 13 must have 1 valid line."
    Assert-True ($parsed13[0].condition -eq "sunny") "Case 13 record must round trip."

    # Case 14: fail-closed does not create the parent directory
    Write-Output "[Case 14] Fail-closed does not create the parent directory..."
    $nestedDir14 = Join-Path $tempRoot "nested14\dir"
    $file14 = Join-Path $nestedDir14 "weather.jsonl"
    $rec14 = Join-Path $tempRoot "rec14.json"
    [IO.File]::WriteAllText($rec14, '{"broken', $utf8NoBom)
    $r14 = Invoke-Append $file14 "weather" $rec14
    Assert-True ($r14.ExitCode -ne 0) "Case 14 must exit non-zero."
    Assert-True (-not (Test-Path -LiteralPath $nestedDir14)) "Case 14 must not create the parent directory."

    # Case 15 / 16: weather location missing or whitespace-only fails closed
    Write-Output "[Case 15] Weather record missing location fails closed..."
    Assert-Rejected "c15" "weather" @((New-Weather "2026-07-14" -Remove @("location")), (New-Weather "2026-07-15" "东京")) "location"
    Write-Output "[Case 16] Whitespace-only location fails closed..."
    Assert-Rejected "c16" "weather" @((New-Weather "2026-07-14" "   ")) "location"

    # Case 17: location identity is exact (Ordinal) - case differences are distinct records
    Write-Output "[Case 17] Location identity is exact: case differences are distinct..."
    $file17 = Join-Path $tempRoot "w17.jsonl"
    $rec17 = Join-Path $tempRoot "rec17.json"
    Write-RecordsFile $rec17 @((New-Weather "2026-07-14" "Osaka"), (New-Weather "2026-07-14" "osaka"))
    $r17 = Invoke-Append $file17 "weather" $rec17
    Assert-True ($r17.ExitCode -eq 0) "Case 17 must exit 0. stderr=$($r17.StdErr)"
    Assert-True ($r17.StdOut -match "new=2\b") "Case 17 must append both case-different locations (exact identity). stdout=$($r17.StdOut)"
    Assert-True ($r17.StdOut -match "skipped=0\b") "Case 17 must not dedup case-different locations. stdout=$($r17.StdOut)"

    # Case 18: optional fields may be omitted; provenance via backfill source_name+source_url
    Write-Output "[Case 18] Optional fields (incl. precipitation_summary) omitted and backfill provenance accepted..."
    $file18 = Join-Path $tempRoot "w18.jsonl"
    $rec18 = Join-Path $tempRoot "rec18.json"
    Write-RecordsFile $rec18 @(
        (New-Weather "2026-07-15" -Remove @("high_c", "low_c", "precipitation_summary")),
        (New-Weather "2026-07-16" -Set @{ warnings = @(); source_name = "日本气象厅"; source_url = "https://www.jma.go.jp/" } -Remove @("source_file"))
    )
    $r18 = Invoke-Append $file18 "weather" $rec18
    Assert-True ($r18.ExitCode -eq 0) "Case 18 must exit 0. stderr=$($r18.StdErr)"
    Assert-True ($r18.StdOut -match "new=2\b") "Case 18 must append 2. stdout=$($r18.StdOut)"

    # Schema gate rejections: nothing is written, the violated field is named.
    Write-Output "[Case 19] Missing required field rejected..."
    Assert-Rejected "c19" "weather" @((New-Weather "2026-07-14" -Remove @("condition"))) "missing_field condition"
    Assert-Rejected "c19b" "deep_reading" @((New-Reading "2026-07-14" "https://example.com/a" -Remove @("why_it_matters"))) "missing_field why_it_matters"
    Assert-Rejected "c19c" "events" @((New-Event "2026-W28" "T1" -Remove @("tags"))) "missing_field tags"
    Assert-Rejected "c19d" "monthly" @((New-Monthly "2026-06" "T" -Remove @("structural_gain"))) "missing_field structural_gain"

    Write-Output "[Case 20] Unknown / legacy field rejected with canonical hint..."
    Assert-Rejected "c20" "weather" @((New-Weather "2026-07-14" -Set @{ temp_high = 32 } -Remove @("high_c"))) "unknown_field temp_high.*high_c"
    Assert-Rejected "c20b" "deep_reading" @((New-Reading "2026-07-14" "https://example.com/a" -Set @{ reason = "x" })) "unknown_field reason"
    Assert-Rejected "c20c" "weather" @((New-Weather "2026-07-14" -Set @{ week = 28 })) "unknown_field week"
    $upperDate = [pscustomobject](New-Weather "2026-07-14" -Remove @("date"))
    $upperDate | Add-Member -NotePropertyName "Date" -NotePropertyValue "2026-07-14"
    Assert-Rejected "c20d" "weather" @($upperDate) "unknown_field Date"

    Write-Output "[Case 21] Weather temperature type errors rejected..."
    Assert-Rejected "c21" "weather" @((New-Weather "2026-07-14" -Set @{ high_c = "32" })) "type high_c"
    Assert-Rejected "c21b" "weather" @((New-Weather "2026-07-14" -Set @{ low_c = $true })) "type low_c"
    Assert-Rejected "c21c" "weather" @((New-Weather "2026-07-14" -Set @{ high_c = 20; low_c = 25 })) "high_c"
    Assert-Rejected "c21d" "weather" @((New-Weather "2026-07-14" -Set @{ high_c = $null })) "high_c.*null"

    Write-Output "[Case 22] warnings type errors rejected..."
    Assert-Rejected "c22" "weather" @((New-Weather "2026-07-14" -Set @{ warnings = "雷注意報" })) "type warnings"
    Assert-Rejected "c22b" "weather" @((New-Weather "2026-07-14" -Set @{ warnings = @("ok", 3) })) "warnings"

    Write-Output "[Case 23] Monthly enum / type violations rejected..."
    Assert-Rejected "c23" "monthly" @((New-Monthly "2026-06" "T" -Set @{ type = "prediction" })) "value type"
    Assert-Rejected "c23b" "monthly" @((New-Monthly "2026-06" "T" -Set @{ confidence = "certain" })) "confidence"
    Assert-Rejected "c23c" "monthly" @((New-Monthly "2026-06" "T" -Set @{ granularity = "week" })) "granularity"
    Assert-Rejected "c23d" "monthly" @((New-Monthly "2026-06" "T" -Set @{ span_days = "28" })) "type span_days"
    Assert-Rejected "c23e" "monthly" @((New-Monthly "2026-06" "T" -Set @{ span_days = 10 })) "span_days"
    Assert-Rejected "c23f" "monthly" @((New-Monthly "2026-06" "T" -Set @{ source_periods = @("2026-W23", "2026-W23") })) "source_periods"
    Assert-Rejected "c23g" "monthly" @((New-Monthly "2026-W26" "T")) "period"
    Assert-Rejected "c23h" "monthly" @((New-Monthly "2026-06" "T" -Set @{ shifts = @() })) "shifts"

    Write-Output "[Case 24] Invalid provenance rejected..."
    Assert-Rejected "c24" "weather" @((New-Weather "2026-07-14" -Remove @("source_file"))) "provenance"
    Assert-Rejected "c24b" "weather" @((New-Weather "2026-07-14" -Set @{ source_name = "JMA" } -Remove @("source_file"))) "provenance"
    Assert-Rejected "c24c" "deep_reading" @((New-Reading "2026-07-14" "https://example.com/a" -Set @{ source_file = "D:\briefs\2026-07-14-早间简报.md" })) "source_file"
    Assert-Rejected "c24d" "deep_reading" @((New-Reading "2026-07-14" "ftp://example.com/a")) "value url"
    Assert-Rejected "c24e" "events" @((New-Event "2026-W28" "T" -Set @{ source_file = "notes.md" })) "source_file"
    Assert-Rejected "c24f" "weather" @((New-Weather "2026-07-14" -Set @{ created_from = " " })) "created_from"

    Write-Output "[Case 25] Other value errors rejected..."
    Assert-Rejected "c25" "weather" @((New-Weather "2026-02-30")) "date"
    Assert-Rejected "c25b" "events" @((New-Event "2026-W60" "T")) "period"
    Assert-Rejected "c25c" "weather" @(, @("not", "an", "object")) "JSON object"

    # Case 26: one bad record blocks the whole batch; existing file untouched
    Write-Output "[Case 26] One invalid record blocks the whole batch..."
    $file26 = Join-Path $tempRoot "w26.jsonl"
    $rec26 = Join-Path $tempRoot "rec26.json"
    [IO.File]::WriteAllText($file26, ((New-Weather "2026-07-01") | ConvertTo-Json -Compress) + "`n", $utf8NoBom)
    $before26 = [IO.File]::ReadAllBytes($file26)
    Write-RecordsFile $rec26 @((New-Weather "2026-07-02"), (New-Weather "2026-07-03" -Set @{ weather = "晴" }))
    $r26 = Invoke-Append $file26 "weather" $rec26
    Assert-True ($r26.ExitCode -ne 0) "Case 26 must exit non-zero."
    Assert-True ($r26.StdErr -match "record 1/2") "Case 26 must name the failing record index. stderr=$($r26.StdErr)"
    Assert-True (([IO.File]::ReadAllBytes($file26) -join ",") -eq ($before26 -join ",")) "Case 26 must not modify the file."

    # Case 27: kind must match a known knowledge file name
    Write-Output "[Case 27] Kind / file name mismatch fails closed..."
    $dir27 = Join-Path $tempRoot "k27"
    $rec27 = Join-Path $tempRoot "rec27.json"
    Write-RecordsFile $rec27 @((New-Weather "2026-07-01"))
    $r27 = Invoke-Append (Join-Path $dir27 "events.jsonl") "weather" $rec27
    Assert-True ($r27.ExitCode -ne 0) "Case 27 must exit non-zero."
    Assert-True (-not (Test-Path -LiteralPath $dir27)) "Case 27 must not create anything."

    # Case 28: legacy (pre-schema) history does not block a canonical append
    Write-Output "[Case 28] Legacy history lines do not block appends but are counted..."
    $file28 = Join-Path $tempRoot "w28.jsonl"
    $rec28 = Join-Path $tempRoot "rec28.json"
    $legacyLine = '{"date":"2026-07-06","location":"东京","weather":"晴","temp_high":32,"temp_low":24}'
    [IO.File]::WriteAllText($file28, $legacyLine + "`n", $utf8NoBom)
    Write-RecordsFile $rec28 @((New-Weather "2026-07-06" "东京"), (New-Weather "2026-07-07" "东京"))
    $r28 = Invoke-Append $file28 "weather" $rec28
    Assert-True ($r28.ExitCode -eq 0) "Case 28 must exit 0. stderr=$($r28.StdErr)"
    Assert-True ($r28.StdOut -match "new=1 skipped=0 legacy_key_skipped=1\b") "Case 28 must skip (not conflict on) the legacy key. stdout=$($r28.StdOut)"
    Assert-True ($r28.StdOut -match "legacy_key_skipped: record 0/2 \(date=2026-07-06, location=东京\) matches legacy existing line 1") "Case 28 must list the skipped legacy key. stdout=$($r28.StdOut)"
    Assert-True ($r28.StdOut -match "history_noncanonical=1\b") "Case 28 must count the legacy line. stdout=$($r28.StdOut)"
    Assert-True ([IO.File]::ReadAllLines($file28, $utf8NoBom)[0] -ceq $legacyLine) "Case 28 must keep the legacy line byte-for-byte."

    # Case 29: same key, different content against the file -> duplicate_key_conflict, nothing appended
    Write-Output "[Case 29] Conflicting record against existing line fails closed..."
    $file29 = Join-Path $tempRoot "w29.jsonl"
    $rec29 = Join-Path $tempRoot "rec29.json"
    [IO.File]::WriteAllText($file29, ((New-Weather "2026-07-06" "东京") | ConvertTo-Json -Compress) + "`n", $utf8NoBom)
    $before29 = [IO.File]::ReadAllBytes($file29)
    Write-RecordsFile $rec29 @((New-Weather "2026-07-07" "东京"), (New-Weather "2026-07-06" "东京" -Set @{ condition = "雨" }))
    $r29 = Invoke-Append $file29 "weather" $rec29
    Assert-True ($r29.ExitCode -ne 0) "Case 29 must exit non-zero."
    Assert-True ($r29.StdErr -match "duplicate_key_conflict \(date=2026-07-06, location=东京\): content differs from existing line 1") "Case 29 must report the conflicting key. stderr=$($r29.StdErr)"
    Assert-True (([IO.File]::ReadAllBytes($file29) -join ",") -eq ($before29 -join ",")) "Case 29 must not append the non-conflicting record either."

    # Case 30: monthly revision does not silently lose to the first (wrong) record
    Write-Output "[Case 30] Monthly revision with a changed thesis is a conflict, not a silent skip..."
    $file30 = Join-Path $tempRoot "monthly_knowledge.jsonl.c30"
    $rec30 = Join-Path $tempRoot "rec30.json"
    [IO.File]::WriteAllText($file30, ((New-Monthly "2026-06" "日元走势" -Set @{ thesis = "第一次的错误判断。" }) | ConvertTo-Json -Compress) + "`n", $utf8NoBom)
    $before30 = [IO.File]::ReadAllBytes($file30)
    Write-RecordsFile $rec30 @((New-Monthly "2026-06" "日元走势" -Set @{ thesis = "修订后的判断。" }))
    $r30 = Invoke-Append $file30 "monthly" $rec30
    Assert-True ($r30.ExitCode -ne 0) "Case 30 must exit non-zero."
    Assert-True ($r30.StdErr -match "duplicate_key_conflict \(period=2026-06, topic=日元走势\)") "Case 30 must name the monthly key. stderr=$($r30.StdErr)"
    Assert-True (([IO.File]::ReadAllBytes($file30) -join ",") -eq ($before30 -join ",")) "Case 30 must leave the file unchanged."

    # Case 31: conflicting duplicates inside one input batch fail closed
    Write-Output "[Case 31] Conflicting duplicates inside the input fail closed..."
    Assert-Rejected "c31" "deep_reading" @((New-Reading "2026-07-06" "https://example.com/a"), (New-Reading "2026-07-06" "https://example.com/a" -Set @{ title = "Other" })) "duplicate_key_conflict \(date=2026-07-06, url=https://example.com/a\): content differs from record 0"

    # Case 32: re-running an identical batch is idempotent
    Write-Output "[Case 32] Identical re-run is idempotent..."
    $before32 = [IO.File]::ReadAllBytes($file1)
    $r32 = Invoke-Append $file1 "weather" $rec1
    Assert-True ($r32.ExitCode -eq 0) "Case 32 must exit 0. stderr=$($r32.StdErr)"
    Assert-True ($r32.StdOut -match "new=0 skipped=2\b") "Case 32 must skip both identical records. stdout=$($r32.StdOut)"
    Assert-True (([IO.File]::ReadAllBytes($file1) -join ",") -eq ($before32 -join ",")) "Case 32 must not change the file."

    # Case 33: equal values written with different key order / JSON formatting are identical
    Write-Output "[Case 33] Identity compares canonical content, not raw formatting..."
    $file33 = Join-Path $tempRoot "w33.jsonl"
    $rec33 = Join-Path $tempRoot "rec33.json"
    [IO.File]::WriteAllText($file33, '{"created_from":"weekly-recap","source_file":"2026-07-06-早间简报.md","location":"东京","date":"2026-07-06","condition":"晴","high_c":30,"low_c":22,"precipitation_summary":"无降水"}' + "`n", $utf8NoBom)
    Write-RecordsFile $rec33 @((New-Weather "2026-07-06" "东京"))
    $r33 = Invoke-Append $file33 "weather" $rec33
    Assert-True ($r33.ExitCode -eq 0 -and $r33.StdOut -match "new=0 skipped=1\b") "Case 33 must treat reordered identical content as a duplicate. stdout=$($r33.StdOut) stderr=$($r33.StdErr)"
    Write-Output "PASS"
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force
    }
}

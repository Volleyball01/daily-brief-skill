param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$migrateScript = Join-Path $repoRoot "scripts\migrate-knowledge-schema.ps1"
$validateScript = Join-Path $repoRoot "scripts\validate-knowledge.ps1"
$appendScript = Join-Path $repoRoot "scripts\append-knowledge.ps1"
$legacyFixture = Join-Path $repoRoot "tests\fixtures\knowledge-legacy"
$resolvableFixture = Join-Path $repoRoot "tests\fixtures\knowledge-legacy-resolvable"
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-knowledge-migrate-" + [guid]::NewGuid().ToString("N"))
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$knowledgeFiles = @("weather.jsonl", "deep_reading.jsonl", "events.jsonl", "monthly_knowledge.jsonl")

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Invoke-Script {
    param([string]$Script, [string[]]$Arguments)

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = "pwsh"
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = $utf8NoBom
    $startInfo.StandardErrorEncoding = $utf8NoBom
    foreach ($argument in @("-NoProfile", "-File", $Script) + $Arguments) {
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

function Get-DirSnapshot {
    param([string]$Dir)
    $snap = [ordered]@{}
    foreach ($f in Get-ChildItem -LiteralPath $Dir -File | Sort-Object Name) {
        $snap[$f.Name] = [Convert]::ToBase64String([IO.File]::ReadAllBytes($f.FullName))
    }
    return (($snap.Keys | ForEach-Object { "$_=$($snap[$_])" }) -join "|")
}

function Get-Lines {
    param([string]$Path)
    return [IO.File]::ReadAllLines($Path, $utf8NoBom)
}

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
    $dir = Join-Path $tempRoot "legacy"
    Copy-Item -LiteralPath $legacyFixture -Destination $dir -Recurse
    $original = @{}
    foreach ($name in $knowledgeFiles) { $original[$name] = Get-Lines (Join-Path $dir $name) }

    # Case 1: default mode is preview and changes nothing
    Write-Output "[Case 1] Preview reports and changes nothing..."
    $before1 = Get-DirSnapshot $dir
    $r1 = Invoke-Script $migrateScript @("-Dir", $dir)
    Assert-True ($r1.ExitCode -eq 0) "Case 1 must exit 0. stderr=$($r1.StdErr)"
    Assert-True ((Get-DirSnapshot $dir) -eq $before1) "Case 1 preview must not change or add any file."
    Assert-True ($r1.StdOut -match "mode=preview") "Case 1 must state preview mode."
    Assert-True ($r1.StdOut -match "== weather\.jsonl \(kind=weather\) ==\s+lines=7 unchanged=1 convertible=3 unresolved=3") "Case 1 weather counts. stdout=$($r1.StdOut)"
    Assert-True ($r1.StdOut -match "== deep_reading\.jsonl \(kind=deep_reading\) ==\s+lines=4 unchanged=0 convertible=2 unresolved=2") "Case 1 deep_reading counts. stdout=$($r1.StdOut)"
    Assert-True ($r1.StdOut -match "== events\.jsonl \(kind=events\) ==\s+lines=3 unchanged=1 convertible=0 unresolved=1 blank_removed=1") "Case 1 events counts. stdout=$($r1.StdOut)"
    Assert-True ($r1.StdOut -match "== monthly_knowledge\.jsonl \(kind=monthly\) ==\s+lines=3 unchanged=1 convertible=1 unresolved=1") "Case 1 monthly counts. stdout=$($r1.StdOut)"
    Assert-True ($r1.StdOut -match "legacy\[recap_date,temp_high,temp_low,weather,week\]: 1") "Case 1 must report the detected variant. stdout=$($r1.StdOut)"
    foreach ($m in @("weather -> condition: 1", "temp_high -> high_c: 1", "high_temp_c -> high_c: 1", "high_c: numeric string -> number: 1", "drop derived week: 1", "drop derived recap_date: 1", "drop null optional low_c: 1", "reason -> why_it_matters: 1", "direction -> learning_direction: 1", "use_for -> learning_direction: 1", "span_days: numeric string -> integer: 1")) {
        Assert-True ($r1.StdOut.Contains($m)) "Case 1 must report mapping '$m'. stdout=$($r1.StdOut)"
    }
    Assert-True ($r1.StdOut -match "line 3: provenance source_file") "Case 1 must list missing weather provenance as unresolved."
    Assert-True ($r1.StdOut -match "line 5: type warnings") "Case 1 must list string warnings as unresolved."
    Assert-True ($r1.StdOut -match "line 6: derived field week='30'") "Case 1 must keep an inconsistent derived week unresolved."
    Assert-True ($r1.StdOut -match "line 3: reason conflicts with existing why_it_matters") "Case 1 must not pick between conflicting values."
    Assert-True ($r1.StdOut -match "line 4: missing_field source_file") "Case 1 must not guess deep_reading source_file."
    Assert-True ($r1.StdOut -match "total lines=17 unchanged=3 convertible=6 unresolved=7 mode=preview") "Case 1 totals. stdout=$($r1.StdOut)"

    # Case 2: JSON report file is written on request and never overwritten
    Write-Output "[Case 2] ReportFile written once, existing ReportFile refused..."
    $report = Join-Path $tempRoot "report.json"
    $r2 = Invoke-Script $migrateScript @("-Dir", $dir, "-ReportFile", $report)
    Assert-True ($r2.ExitCode -eq 0) "Case 2 must exit 0. stderr=$($r2.StdErr)"
    $json2 = [IO.File]::ReadAllText($report, $utf8NoBom) | ConvertFrom-Json
    Assert-True ($json2.mode -eq "preview" -and $json2.totals.unresolved -eq 7 -and $json2.refused -eq $false) "Case 2 report must carry mode, refused flag and totals."
    Assert-True (@($json2.files | Where-Object { $_.file -eq "weather.jsonl" })[0].unresolved_lines.Count -eq 3) "Case 2 report must list unresolved lines."
    $r2b = Invoke-Script $migrateScript @("-Dir", $dir, "-ReportFile", $report)
    Assert-True ($r2b.ExitCode -ne 0) "Case 2 must refuse an existing ReportFile."
    Assert-True ((Get-DirSnapshot $dir) -eq $before1) "Case 2 must not change the data files."

    # Case 3: default -Apply refuses while any unresolved line exists; nothing changes
    Write-Output "[Case 3] Apply with unresolved lines is refused and writes nothing..."
    $r3 = Invoke-Script $migrateScript @("-Dir", $dir, "-Apply")
    Assert-True ($r3.ExitCode -ne 0) "Case 3 must exit non-zero."
    Assert-True ($r3.StdOut -match "REFUSED: 7 unresolved line\(s\); no file was changed") "Case 3 must explain the refusal. stdout=$($r3.StdOut)"
    Assert-True ($r3.StdOut -notmatch "written:") "Case 3 must not write any file."
    Assert-True ((Get-DirSnapshot $dir) -eq $before1) "Case 3 must leave every file unchanged and create no backup."
    $r3b = Invoke-Script $migrateScript @("-Dir", $dir, "-AllowPartial")
    Assert-True ($r3b.ExitCode -ne 0) "Case 3 -AllowPartial without -Apply must be rejected."

    # Case 4: full flow on resolvable legacy data: unresolved=0 -> apply -> validate 0 violations
    Write-Output "[Case 4] Resolvable legacy data: preview -> apply -> strict validate..."
    $dir4 = Join-Path $tempRoot "resolvable"
    Copy-Item -LiteralPath $resolvableFixture -Destination $dir4 -Recurse
    $original4 = @{}
    foreach ($name in $knowledgeFiles) { $original4[$name] = Get-Lines (Join-Path $dir4 $name) }
    $r4p = Invoke-Script $migrateScript @("-Dir", $dir4)
    Assert-True ($r4p.StdOut -match "total lines=8 unchanged=2 convertible=4 unresolved=0 mode=preview") "Case 4 preview totals. stdout=$($r4p.StdOut)"
    Assert-True ($r4p.StdOut -match "lines=4 unchanged=0 convertible=2 unresolved=0 blank_removed=1 duplicate_removed=1") "Case 4 weather counts. stdout=$($r4p.StdOut)"
    Assert-True ($r4p.StdOut -match "line 4: identical to line 1") "Case 4 must report the exact duplicate. stdout=$($r4p.StdOut)"
    $r4 = Invoke-Script $migrateScript @("-Dir", $dir4, "-Apply")
    Assert-True ($r4.ExitCode -eq 0) "Case 4 apply must exit 0. stdout=$($r4.StdOut) stderr=$($r4.StdErr)"
    $weather4 = Get-Lines (Join-Path $dir4 "weather.jsonl")
    Assert-True ($weather4.Count -eq 2) "Case 4 must drop only the blank line and the exact duplicate."
    Assert-True ($weather4[0] -ceq '{"date":"2026-07-06","location":"大阪府八尾市","condition":"晴","high_c":32,"low_c":24,"precipitation_summary":"无降水","source_file":"2026-07-06-早间简报.md","created_from":"weekly-recap"}') "Case 4 weather line 1. got=$($weather4[0])"
    Assert-True ($weather4[1] -ceq '{"date":"2026-07-07","location":"大阪府八尾市","condition":"多云","high_c":29,"low_c":23,"source_file":"2026-07-07-早间简报.md","created_from":"weekly-recap"}') "Case 4 weather without precipitation stays without it. got=$($weather4[1])"
    $reading4 = Get-Lines (Join-Path $dir4 "deep_reading.jsonl")
    Assert-True ($reading4[0] -ceq '{"date":"2026-07-06","title":"Example A","url":"https://example.com/a","source":"Pew Research Center","topic":"公共政策","article_type":"research report","why_it_matters":"理解社会态度变化","learning_direction":"公共政策 / 社会调查","source_file":"2026-07-06-早间简报.md","created_from":"weekly-recap"}') "Case 4 reading line 1. got=$($reading4[0])"
    Assert-True ((@(Get-Lines (Join-Path $dir4 "monthly_knowledge.jsonl"))[0] | ConvertFrom-Json).span_days -is [long]) "Case 4 span_days must become an integer."
    Assert-True (@(Get-ChildItem -LiteralPath $dir4 -Filter "events.jsonl.*.pre-migration.bak").Count -eq 0) "Case 4 must not rewrite or back up an unchanged file."
    foreach ($name in @("weather.jsonl", "deep_reading.jsonl", "monthly_knowledge.jsonl")) {
        $backups = @(Get-ChildItem -LiteralPath $dir4 -Filter "$name.*.pre-migration.bak")
        Assert-True ($backups.Count -eq 1) "Case 4 must write one backup for $name."
        Assert-True (([IO.File]::ReadAllLines($backups[0].FullName, $utf8NoBom) -join "`n") -ceq ($original4[$name] -join "`n")) "Case 4 backup of $name must equal the original."
        $bytes = [IO.File]::ReadAllBytes((Join-Path $dir4 $name))
        Assert-True (-not ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) "Case 4 $name must stay UTF-8 no BOM."
    }
    Assert-True (@(Get-ChildItem -LiteralPath $dir4 -Filter "*.migrating.tmp").Count -eq 0) "Case 4 must not leave temp files."
    $r4v = Invoke-Script $validateScript @("-Dir", $dir4)
    Assert-True ($r4v.ExitCode -eq 0 -and $r4v.StdOut -match "violations=0\b") "Case 4 strict validate must report 0 violations. stdout=$($r4v.StdOut)"

    # Case 5: repeated migration is idempotent
    Write-Output "[Case 5] Repeated preview / apply changes nothing..."
    $before5 = Get-DirSnapshot $dir4
    $r5 = Invoke-Script $migrateScript @("-Dir", $dir4, "-Apply")
    Assert-True ($r5.ExitCode -eq 0) "Case 5 apply must exit 0."
    Assert-True ($r5.StdOut -match "convertible=0 unresolved=0 mode=apply" -and $r5.StdOut -notmatch "written:") "Case 5 must not rewrite any file. stdout=$($r5.StdOut)"
    Assert-True ((Get-DirSnapshot $dir4) -eq $before5) "Case 5 must leave files and backups unchanged."

    # Case 6: append-knowledge after migration: identical re-run skipped, revision conflicts
    Write-Output "[Case 6] Append after migration compares against converted records..."
    $rec6 = Join-Path $tempRoot "rec6.json"
    $first6 = @(Get-Lines (Join-Path $dir4 "weather.jsonl"))[0]
    [IO.File]::WriteAllText($rec6, "[" + $first6 + "]", $utf8NoBom)
    $r6 = Invoke-Script $appendScript @("-File", (Join-Path $dir4 "weather.jsonl"), "-Kind", "weather", "-RecordsJsonFile", $rec6)
    Assert-True ($r6.ExitCode -eq 0 -and $r6.StdOut -match "new=0 skipped=1 legacy_key_skipped=0 history_noncanonical=0") "Case 6 identical re-run must be skipped. stdout=$($r6.StdOut) stderr=$($r6.StdErr)"
    $rec6b = Join-Path $tempRoot "rec6b.json"
    [IO.File]::WriteAllText($rec6b, "[" + $first6.Replace('"晴"', '"多云"') + "]", $utf8NoBom)
    $r6b = Invoke-Script $appendScript @("-File", (Join-Path $dir4 "weather.jsonl"), "-Kind", "weather", "-RecordsJsonFile", $rec6b)
    Assert-True ($r6b.ExitCode -ne 0 -and $r6b.StdErr -match "duplicate_key_conflict") "Case 6 changed content must conflict. stderr=$($r6b.StdErr)"

    # Case 7: -AllowPartial converts what it can and leaves unresolved records untouched
    Write-Output "[Case 7] Explicit -AllowPartial writes convertible lines only..."
    $r7 = Invoke-Script $migrateScript @("-Dir", $dir, "-Apply", "-AllowPartial")
    Assert-True ($r7.ExitCode -eq 0) "Case 7 must exit 0. stderr=$($r7.StdErr)"
    Assert-True ($r7.StdOut -match "mode=apply-partial") "Case 7 must state partial mode."
    $weather = Get-Lines (Join-Path $dir "weather.jsonl")
    Assert-True ($weather.Count -eq 7) "Case 7 must not drop weather records."
    Assert-True ($weather[6] -ceq '{"date":"2026-07-12","location":"上海市浦东新区","condition":"晴","high_c":36,"precipitation_summary":"无降水","source_file":"2026-07-12-早间简报.md","created_from":"weekly-recap"}') "Case 7 weather line 7. got=$($weather[6])"
    foreach ($i in @(2, 4, 5)) {
        Assert-True ($weather[$i] -ceq $original["weather.jsonl"][$i]) "Case 7 unresolved weather line $($i + 1) must keep its record text unchanged."
    }
    $reading = Get-Lines (Join-Path $dir "deep_reading.jsonl")
    Assert-True ($reading[2] -ceq $original["deep_reading.jsonl"][2] -and $reading[3] -ceq $original["deep_reading.jsonl"][3]) "Case 7 unresolved reading lines must keep their record text."
    $monthly = Get-Lines (Join-Path $dir "monthly_knowledge.jsonl")
    Assert-True ($monthly[2] -ceq $original["monthly_knowledge.jsonl"][2]) "Case 7 must not guess a monthly enum."
    $r7v = Invoke-Script $validateScript @("-Dir", $dir)
    Assert-True ($r7v.ExitCode -eq 1 -and $r7v.StdOut -match "lines=16 invalid=7\b") "Case 7 validate must report exactly the 7 unresolved lines. stdout=$($r7v.StdOut)"

    # Case 8: same key with different content after conversion is unresolved, apply refused
    Write-Output "[Case 8] Duplicate key conflict is unresolved, never merged..."
    $dir8 = Join-Path $tempRoot "conflict"
    New-Item -ItemType Directory -Path $dir8 -Force | Out-Null
    $a8 = '{"date":"2026-07-06","location":"东京","weather":"晴","precipitation_summary":"无降水","source_file":"2026-07-06-早间简报.md","created_from":"weekly-recap"}'
    $b8 = '{"date":"2026-07-06","location":"东京","weather":"雨","precipitation_summary":"午后阵雨","source_file":"2026-07-06-早间简报.md","created_from":"weekly-recap"}'
    [IO.File]::WriteAllText((Join-Path $dir8 "weather.jsonl"), $a8 + "`n" + $b8 + "`n", $utf8NoBom)
    $before8 = Get-DirSnapshot $dir8
    $r8 = Invoke-Script $migrateScript @("-Dir", $dir8, "-Apply")
    Assert-True ($r8.ExitCode -ne 0) "Case 8 apply must be refused."
    Assert-True ($r8.StdOut -match "convertible=1 unresolved=1") "Case 8 must convert line 1 only. stdout=$($r8.StdOut)"
    Assert-True ($r8.StdOut -match "line 2: duplicate_key_conflict date\+location: same key as line 1 \(date=2026-07-06, location=东京\)") "Case 8 must report the conflict. stdout=$($r8.StdOut)"
    Assert-True ((Get-DirSnapshot $dir8) -eq $before8) "Case 8 must not change anything."

    # Case 9: canonical data needs no migration
    Write-Output "[Case 9] Canonical examples need no migration..."
    $dir9 = Join-Path $tempRoot "canonical"
    New-Item -ItemType Directory -Path $dir9 -Force | Out-Null
    foreach ($n in @("weather", "deep_reading", "events", "monthly_knowledge")) {
        Copy-Item -LiteralPath (Join-Path $repoRoot "examples\$n.example.jsonl") -Destination (Join-Path $dir9 "$n.jsonl")
    }
    $before9 = Get-DirSnapshot $dir9
    $r9 = Invoke-Script $migrateScript @("-Dir", $dir9, "-Apply")
    Assert-True ($r9.ExitCode -eq 0) "Case 9 must exit 0."
    Assert-True ($r9.StdOut -match "convertible=0 unresolved=0 mode=apply") "Case 9 must find nothing to do. stdout=$($r9.StdOut)"
    Assert-True ((Get-DirSnapshot $dir9) -eq $before9) "Case 9 must not write or back up anything."

    # Case 10: malformed JSON is unresolved: default apply refused, partial apply keeps the record text
    Write-Output "[Case 10] Malformed JSON stays in place..."
    $dir10 = Join-Path $tempRoot "malformed"
    New-Item -ItemType Directory -Path $dir10 -Force | Out-Null
    $broken = '{"date":"2026-07-06","weather":"broken"'
    [IO.File]::WriteAllText((Join-Path $dir10 "weather.jsonl"), $original["weather.jsonl"][0] + "`n" + $broken + "`n", $utf8NoBom)
    $before10 = Get-DirSnapshot $dir10
    $r10 = Invoke-Script $migrateScript @("-Dir", $dir10, "-Apply")
    Assert-True ($r10.ExitCode -ne 0 -and $r10.StdOut -match "line 2: malformed JSON") "Case 10 must report and refuse. stdout=$($r10.StdOut)"
    Assert-True ((Get-DirSnapshot $dir10) -eq $before10) "Case 10 default apply must not change anything."
    $r10b = Invoke-Script $migrateScript @("-Dir", $dir10, "-Apply", "-AllowPartial")
    Assert-True ($r10b.ExitCode -eq 0) "Case 10 partial apply must exit 0."
    $lines10 = Get-Lines (Join-Path $dir10 "weather.jsonl")
    Assert-True ($lines10.Count -eq 2 -and $lines10[1] -ceq $broken) "Case 10 must keep the malformed record text unchanged."

    # Case 11: missing directory fails
    Write-Output "[Case 11] Missing directory exits 1..."
    $r11 = Invoke-Script $migrateScript @("-Dir", (Join-Path $tempRoot "nope"))
    Assert-True ($r11.ExitCode -ne 0) "Case 11 must exit non-zero."

    # Case 12: a file changed after analysis refuses the whole apply before any write
    Write-Output "[Case 12] Concurrent change to a later file leaves every file untouched..."
    $dir12 = Join-Path $tempRoot "concurrent"
    Copy-Item -LiteralPath $resolvableFixture -Destination $dir12 -Recurse
    $hook12 = Join-Path $tempRoot "after-analysis.ps1"
    # monthly_knowledge.jsonl is the last file in write order; weather/deep_reading come first.
    [IO.File]::WriteAllText($hook12, 'param([string]$Dir) [IO.File]::AppendAllText((Join-Path $Dir "monthly_knowledge.jsonl"), "{""concurrent"":true}`n", [Text.UTF8Encoding]::new($false))', $utf8NoBom)
    $r12p = Invoke-Script $migrateScript @("-Dir", $dir12)
    Assert-True ($r12p.StdOut -match "== weather\.jsonl \(kind=weather\) ==\s+lines=4 unchanged=0 convertible=2" -and $r12p.StdOut -match "== deep_reading\.jsonl \(kind=deep_reading\) ==\s+lines=2 unchanged=1 convertible=1" -and $r12p.StdOut -match "unresolved=0 mode=preview") "Case 12 needs several files to migrate. stdout=$($r12p.StdOut)"
    $before12 = @{}
    foreach ($name in $knowledgeFiles) { $before12[$name] = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $dir12 $name))) }
    $env:DAILY_BRIEF_TEST_MIGRATE_AFTER_ANALYSIS = $hook12
    try {
        $r12 = Invoke-Script $migrateScript @("-Dir", $dir12, "-Apply")
    }
    finally {
        Remove-Item Env:\DAILY_BRIEF_TEST_MIGRATE_AFTER_ANALYSIS -ErrorAction SilentlyContinue
    }
    Assert-True ($r12.ExitCode -ne 0) "Case 12 apply must fail. stdout=$($r12.StdOut)"
    Assert-True ($r12.StdOut -match "REFUSED: monthly_knowledge\.jsonl changed after analysis; no file was changed") "Case 12 must name the changed file. stdout=$($r12.StdOut)"
    Assert-True ($r12.StdOut -notmatch "written:") "Case 12 must not write any file. stdout=$($r12.StdOut)"
    foreach ($name in @("weather.jsonl", "deep_reading.jsonl", "events.jsonl")) {
        Assert-True ([Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $dir12 $name))) -ceq $before12[$name]) "Case 12 $name must be untouched."
    }
    Assert-True (@(Get-Lines (Join-Path $dir12 "monthly_knowledge.jsonl"))[-1] -ceq '{"concurrent":true}') "Case 12 must leave the concurrent edit in place."
    Assert-True (@(Get-ChildItem -LiteralPath $dir12 -Filter "*.pre-migration.bak").Count -eq 0) "Case 12 must not create backups."
    Assert-True (@(Get-ChildItem -LiteralPath $dir12 -Filter "*.migrating.tmp").Count -eq 0) "Case 12 must not leave temp files."

    Write-Output "PASS"
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force
    }
}

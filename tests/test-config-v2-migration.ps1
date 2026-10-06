param()
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('config-v2-' + [guid]::NewGuid().ToString('N'))
$enc = [Text.UTF8Encoding]::new($false)
function Assert($ok, $message) { if (-not $ok) { throw $message } }
try {
    New-Item -ItemType Directory -Path $scratch | Out-Null
    # Historical input, not reconstructed from v2: proves the intentional 4 -> 6 convergence.
    $files = @(& git -C $repo ls-tree -r --name-only 5fe7c10 -- config | Where-Object { $_ -match '\.json$' })
    foreach ($file in $files) {
        $path = Join-Path $scratch ($file -replace '^config/', '')
        New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null
        $text = (& git -C $repo show "5fe7c10:$file") -join "`n"
        [IO.File]::WriteAllText($path, $text + "`n", $enc)
    }
    $before = (Get-FileHash (Join-Path $scratch 'daily-brief.config.json')).Hash
    $oldFull = Get-Content (Join-Path $scratch 'daily-brief.config.json') -Raw | ConvertFrom-Json
    $expectedTopics = $oldFull.deep_reading.topic_queries | ConvertTo-Json -Depth 100 -Compress
    $expectedPriority = $oldFull.deep_reading.selection_priority | ConvertTo-Json -Compress
    $preview = & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $scratch
    Assert ($LASTEXITCODE -eq 0) 'dry run failed'
    Assert ((($preview -join "`n") | ConvertFrom-Json)[0].old_runtime_topics -eq 4) 'runtime fixture must have 4 topics'
    Assert ((($preview -join "`n") | ConvertFrom-Json)[0].old_full_topics -eq 6 -and (($preview -join "`n") | ConvertFrom-Json)[0].new_canonical_topics -eq 6) 'report must explicitly show 4 runtime / 6 full -> 6 canonical'
    Assert ((Get-FileHash (Join-Path $scratch 'daily-brief.config.json')).Hash -eq $before) 'dry run wrote config'
    $legacyRuntime = Join-Path $scratch 'daily-runtime.config.json'
    $savedRuntime = [IO.File]::ReadAllText($legacyRuntime, $enc)
    # Refuse unknown nested state in both preview and apply, before any writes.
    $unknownCases = @(
        @{ path = 'news.some_unknown_runtime_only_field'; edit = { param($c) $c.news.some_unknown_runtime_only_field = 'custom-value' } },
        @{ path = 'news.discovery_queries.custom.query'; edit = { param($c) $c.news.discovery_queries.custom = @{ query = 'custom-value' } } },
        @{ path = 'deep_reading.topic_queries[0].custom'; edit = { param($c) $c.deep_reading.topic_queries[0].custom = 'custom-value' } },
        @{ path = 'post_write_check.custom'; edit = { param($c) $c.post_write_check.custom = 'custom-value' } }
    )
    foreach ($case in $unknownCases) {
        $custom = $savedRuntime | ConvertFrom-Json -AsHashtable
        & $case.edit $custom
        [IO.File]::WriteAllText($legacyRuntime, ($custom | ConvertTo-Json -Depth 100), $enc)
        $originalHashes = @{}
        Get-ChildItem $scratch -Recurse -File | ForEach-Object { $originalHashes[$_.FullName] = (Get-FileHash $_.FullName).Hash }
        foreach ($mode in @(@(), @('-Apply'))) {
            $refusal = & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $scratch @mode 2>&1
            Assert ($LASTEXITCODE -ne 0) 'unknown runtime-only state must refuse migration'
            Assert (($refusal -join "`n").Contains($case.path)) "refusal must report unresolved path $($case.path)"
            foreach ($path in $originalHashes.Keys) { Assert ((Get-FileHash $path).Hash -eq $originalHashes[$path]) 'refusal changed an original' }
            Assert (@(Get-ChildItem $scratch -Recurse -File).Count -eq $originalHashes.Count) 'refusal created files'
            Assert (-not (Test-Path (Join-Path $scratch '.backup'))) 'refusal must happen before staging/backup'
        }
    }
    [IO.File]::WriteAllText($legacyRuntime, $savedRuntime, $enc)
    $conflict = $savedRuntime | ConvertFrom-Json -AsHashtable
    $conflict.deep_reading.freshness_days += 1
    [IO.File]::WriteAllText($legacyRuntime, ($conflict | ConvertTo-Json -Depth 100), $enc)
    & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $scratch -Apply 2>&1 | Out-Null
    Assert ($LASTEXITCODE -ne 0) 'independently edited deep preference must not silently migrate'
    Assert ((Get-FileHash (Join-Path $scratch 'daily-brief.config.json')).Hash -eq $before) 'conflict changed full config'
    [IO.File]::WriteAllText($legacyRuntime, $savedRuntime, $enc)
    if ($IsWindows) {
        $hashes = @{}
        Get-ChildItem $scratch -Recurse -File -Filter '*.json' | ForEach-Object { $hashes[$_.FullName] = (Get-FileHash $_.FullName).Hash }
        $locked = Join-Path $scratch 'profiles/china-home/daily-brief.config.json'
        $handle = [IO.File]::Open($locked, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        try {
            & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $scratch -Apply 2>&1 | Out-Null
            Assert ($LASTEXITCODE -ne 0) 'locked migration must fail'
        } finally { $handle.Dispose() }
        foreach ($path in $hashes.Keys) { Assert ((Get-FileHash $path).Hash -eq $hashes[$path]) 'migration rollback must restore all originals' }
    }
    & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $scratch -Apply | Out-Null
    Assert ($LASTEXITCODE -eq 0) 'migration failed'
    $cfg = Get-Content (Join-Path $scratch 'daily-brief.config.json') -Raw | ConvertFrom-Json
    Assert ($cfg.deep_reading.topic_queries.Count -eq 6 -and $cfg.deep_reading.selection_priority.Count -eq 6) 'full 6 topics and priority must survive'
    Assert ($cfg.news.count_min -eq 1 -and $oldFull.news.count_min -eq 0) 'legacy news.count_min 0 must be raised to 1 (Issue #52: zero news is not sendable)'
    Assert (($cfg.deep_reading.topic_queries | ConvertTo-Json -Depth 100 -Compress) -ceq $expectedTopics) 'migration changed the full Topic Library content'
    Assert (($cfg.deep_reading.selection_priority | ConvertTo-Json -Compress) -ceq $expectedPriority) 'migration changed the full selection priority'
    $knownRuntime = $savedRuntime | ConvertFrom-Json
    foreach ($field in @('required','scope','reviewer_status_on_pass','delivery_reason_on_pass')) {
        Assert ($cfg.self_check.$field -ceq $knownRuntime.self_check.$field) "known self_check.$field must survive"
    }
    Assert ($cfg.send_if_ready.usage -ceq $knownRuntime.send_if_ready.usage) 'known send usage must survive'
    Assert ($cfg.deep_reading.failure_is_nonfatal -eq $knownRuntime.deep_reading.failure_is_nonfatal) 'known deep contract must survive'
    Assert ($cfg.post_write_check.min_bytes -eq $knownRuntime.post_write_check.min_bytes) 'known post-write contract must survive'
    Assert (-not (Test-Path (Join-Path $scratch 'daily-runtime.config.json'))) 'independent runtime file survived'
    Assert (@(Get-ChildItem (Join-Path $scratch '.backup') -Recurse -Filter daily-runtime.config.json).Count -ge 4) 'original runtime backups missing'
    & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $scratch -Apply | Out-Null
    Assert ($LASTEXITCODE -eq 0) 'v2 migration must be idempotent'
    Assert ($cfg.time_budget.active_profile -eq 'relaxed' -and -not $cfg.time_budget.profiles.relaxed.after_weather_news) 'migration must not activate a cutoff'
    foreach ($task in @('weekly', 'monthly', 'archive')) { Assert ($cfg.recap.$task.trigger -ceq 'scheduled') "legacy migration must write explicit recap.$task.trigger=scheduled" }
    Write-Output 'PASS: explicit 4 runtime / 6 full -> 6 canonical; preview, backup, idempotency, no cutoff'

    # Issue #45: a v2 layout without recap triggers (today's repository config)
    # gets an explicit "scheduled" -- one inserted line per task, nothing else.
    $v2 = Join-Path $scratch 'v2-trigger'
    New-Item -ItemType Directory -Path $v2 | Out-Null
    $v2Files = @(& git -C $repo ls-tree -r --name-only dae1252 -- config | Where-Object { $_ -match '\.json$' })
    Assert ($v2Files.Count -ge 4) 'v2 fixture must contain canonical + snapshots'
    foreach ($file in $v2Files) {
        $path = Join-Path $v2 ($file -replace '^config/', '')
        New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null
        $text = (& git -C $repo show "dae1252:$file") -join "`n"
        [IO.File]::WriteAllText($path, $text + "`n", $enc)
    }
    $v2Hashes = @{}
    Get-ChildItem $v2 -Recurse -File | ForEach-Object { $v2Hashes[$_.FullName] = (Get-FileHash $_.FullName).Hash }
    $preview = & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $v2
    Assert ($LASTEXITCODE -eq 0) 'v2 trigger preview failed'
    $rows = @(($preview -join "`n") | ConvertFrom-Json)
    Assert ($rows.Count -eq $v2Files.Count -and @($rows | Where-Object { $_.recap_trigger -notlike 'add explicit scheduled*weekly, monthly, archive' }).Count -eq 0) "preview must report the trigger step per file: $($preview -join ' ')"
    foreach ($path in $v2Hashes.Keys) { Assert ((Get-FileHash $path).Hash -eq $v2Hashes[$path]) 'trigger preview wrote config' }
    Assert (-not (Test-Path (Join-Path $v2 '.backup'))) 'trigger preview created a backup'

    # Fail closed before staging: an unknown trigger value is never rewritten,
    # and a recap task the text inserter cannot place is refused.
    $canon = Join-Path $v2 'daily-brief.config.json'
    $canonText = [IO.File]::ReadAllText($canon, $enc)
    foreach ($bad in @(
        @{ name = 'unknown-trigger'; text = $canonText.Replace('"weekly": {', '"weekly": {' + "`n" + '      "trigger": "manual",') },
        @{ name = 'no-enabled'; text = [regex]::Replace($canonText, '("monthly": \{\s*)"enabled": true,\s*', '$1') }
    )) {
        Assert ($bad.text -cne $canonText) "fixture edit did not apply: $($bad.name)"
        [IO.File]::WriteAllText($canon, $bad.text, $enc)
        $badHash = (Get-FileHash $canon).Hash
        & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $v2 -Apply 2>&1 | Out-Null
        Assert ($LASTEXITCODE -ne 0) "trigger migration must refuse: $($bad.name)"
        Assert ((Get-FileHash $canon).Hash -eq $badHash) "refused trigger migration changed the canonical: $($bad.name)"
        foreach ($path in $v2Hashes.Keys) { if ($path -ne $canon) { Assert ((Get-FileHash $path).Hash -eq $v2Hashes[$path]) "refused trigger migration changed a snapshot: $($bad.name)" } }
        Remove-Item -LiteralPath (Join-Path $v2 '.backup') -Recurse -Force -ErrorAction SilentlyContinue
    }
    [IO.File]::WriteAllText($canon, $canonText, $enc)

    & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $v2 -Apply | Out-Null
    Assert ($LASTEXITCODE -eq 0) 'v2 trigger migration failed'
    foreach ($file in $v2Files) {
        $path = Join-Path $v2 ($file -replace '^config/', '')
        $old = @((& git -C $repo show "dae1252:$file"))
        $new = @([IO.File]::ReadAllText($path, $enc).TrimEnd("`n") -split "`n")
        $added = @($new | Where-Object { $_ -match '^\s*"trigger": "scheduled",$' })
        Assert ($added.Count -eq 3) "$file must gain exactly three trigger lines"
        # Issue #52: the only other edit is news.count_min 0 -> 1 (zero news is
        # no longer a sendable brief); the first count_min in the file is news'.
        $kept = @($new | Where-Object { $_ -notmatch '^\s*"trigger": "scheduled",$' })
        $first = [array]::FindIndex([string[]]$old, [Predicate[string]]{ param($l) $l -match '^\s*"count_min": 0,$' })
        Assert ($first -ge 0 -and $kept[$first] -match '^\s*"count_min": 1,$') "$file must raise news.count_min 0 -> 1"
        $expected = @($old); $expected[$first] = $kept[$first]
        Assert (($kept -join "`n") -ceq ($expected -join "`n")) "$file changed beyond the inserted trigger lines and news.count_min"
        $c0 = ($kept -join "`n") | ConvertFrom-Json -AsHashtable
        Assert ($c0.news.count_min -eq 1 -and $c0.deep_reading.count_min -eq 0) "${file}: only news.count_min may change; deep_reading.count_min stays 0"
        $c = [IO.File]::ReadAllText($path, $enc) | ConvertFrom-Json -AsHashtable
        Assert (@($c.recap.weekly.Keys)[1] -eq 'trigger' -and @($c.recap.monthly.Keys)[1] -eq 'trigger' -and @($c.recap.archive.Keys)[1] -eq 'trigger') "$file trigger must follow enabled"
    }
    Assert (@(Get-ChildItem (Join-Path $v2 '.backup') -Recurse -Filter daily-brief.config.json | Where-Object { $_.FullName -match 'original' }).Count -eq $v2Files.Count) 'trigger migration must back up every original'
    $migrated = @{}
    Get-ChildItem $v2 -Recurse -File -Filter '*.json' | Where-Object { $_.FullName -notmatch '\.backup' } | ForEach-Object { $migrated[$_.FullName] = (Get-FileHash $_.FullName).Hash }
    $again = & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $v2
    Assert (@((($again -join "`n") | ConvertFrom-Json) | Where-Object { $_.recap_trigger -ne 'explicit' }).Count -eq 0) 'migrated layout must report explicit triggers'
    & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $v2 -Apply | Out-Null
    Assert ($LASTEXITCODE -eq 0) 'repeated trigger migration must validate'
    foreach ($path in $migrated.Keys) { Assert ((Get-FileHash $path).Hash -eq $migrated[$path]) 'repeated trigger migration rewrote a file' }
    Write-Output 'PASS: v2 recap trigger made explicit by minimal insertion; preview, fail-closed, backup, idempotency'
} finally {
    if ([IO.Path]::GetFullPath($scratch).StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()))) { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
}

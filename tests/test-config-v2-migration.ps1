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
    Write-Output 'PASS: explicit 4 runtime / 6 full -> 6 canonical; preview, backup, idempotency, no cutoff'
} finally {
    if ([IO.Path]::GetFullPath($scratch).StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()))) { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
}

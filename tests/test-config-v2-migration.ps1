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
    $preview = & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $scratch
    Assert ($LASTEXITCODE -eq 0) 'dry run failed'
    Assert ((($preview -join "`n") | ConvertFrom-Json)[0].old_runtime_topics -eq 4) 'runtime fixture must have 4 topics'
    Assert ((Get-FileHash (Join-Path $scratch 'daily-brief.config.json')).Hash -eq $before) 'dry run wrote config'
    & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $scratch -Apply | Out-Null
    Assert ($LASTEXITCODE -eq 0) 'migration failed'
    $cfg = Get-Content (Join-Path $scratch 'daily-brief.config.json') -Raw | ConvertFrom-Json
    Assert ($cfg.deep_reading.topic_queries.Count -eq 6 -and $cfg.deep_reading.selection_priority.Count -eq 6) 'full 6 topics and priority must survive'
    Assert (-not (Test-Path (Join-Path $scratch 'daily-runtime.config.json'))) 'independent runtime file survived'
    Assert (@(Get-ChildItem (Join-Path $scratch '.backup') -Recurse -Filter daily-runtime.config.json).Count -eq 4) 'original runtime backups missing'
    & pwsh -NoProfile -File "$repo/scripts/migrate-config.ps1" -ConfigRoot $scratch -Apply | Out-Null
    Assert ($LASTEXITCODE -eq 0) 'v2 migration must be idempotent'
    Assert ($cfg.time_budget.active_profile -eq 'relaxed' -and -not $cfg.time_budget.profiles.relaxed.after_weather_news) 'migration must not activate a cutoff'
    Write-Output 'PASS: explicit 4 runtime / 6 full -> 6 canonical; preview, backup, idempotency, no cutoff'
} finally {
    if ([IO.Path]::GetFullPath($scratch).StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()))) { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
}

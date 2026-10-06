# Issue #42: explicit config convergence; never called by runtime or Settings.
param([Parameter(Mandatory)][string]$ConfigRoot, [switch]$Apply)
$ErrorActionPreference = 'Stop'
$enc = [Text.UTF8Encoding]::new($false)
$root = [IO.Path]::GetFullPath($ConfigRoot)
$brief = 'daily-brief.config.json'
$runtime = 'daily-runtime.config.json'
$dirs = @($root)
if (Test-Path (Join-Path $root 'profiles')) {
    $dirs += @(Get-ChildItem (Join-Path $root 'profiles') -Directory | Where-Object { -not $_.Name.StartsWith('.') } | ForEach-Object FullName)
}
$writes = @{}
$oldPaths = @()
$report = @()
$hashes = @{}
# Only these historical runtime-only paths have explicit preservation rules.
# Check every nested object, including objects inside arrays, before convergence.
$preservedRuntimePaths = @(
    'self_check.required', 'self_check.scope', 'self_check.reviewer_status_on_pass',
    'self_check.delivery_reason_on_pass', 'send_if_ready.usage',
    'deep_reading.failure_is_nonfatal', 'post_write_check.min_bytes'
)
function Assert-KnownRuntimeFields($Full, $Legacy, [string]$Path = '') {
    if ($Legacy -is [System.Collections.IDictionary]) {
        foreach ($key in $Legacy.Keys) {
            $fieldPath = if ($Path) { "$Path.$key" } else { [string]$key }
            if ($Full -is [System.Collections.IDictionary] -and $Full.Contains($key)) {
                Assert-KnownRuntimeFields $Full[$key] $Legacy[$key] $fieldPath
            } elseif ($fieldPath -in $preservedRuntimePaths) {
                # The merge below copies this complete value; validation checks its type.
                continue
            } elseif ($Legacy[$key] -is [System.Collections.IDictionary] -and $Legacy[$key].Count -gt 0) {
                # A missing container (e.g. post_write_check) still needs leaf rules.
                Assert-KnownRuntimeFields $null $Legacy[$key] $fieldPath
            } else {
                throw "Unresolved runtime-only field: $fieldPath. Review before migration."
            }
        }
    } elseif ($Legacy -is [array]) {
        for ($i = 0; $i -lt $Legacy.Count; $i++) {
            $fullItem = if ($Full -is [array] -and $i -lt $Full.Count) { $Full[$i] } else { $null }
            Assert-KnownRuntimeFields $fullItem $Legacy[$i] "$Path[$i]"
        }
    }
}
# Issue #45: recap tasks gain an explicit trigger. Absent means "scheduled",
# so this step only makes the existing meaning explicit. It inserts one
# `"trigger": "scheduled"` member after each task's "enabled" member in the
# original text (formatting and every other byte unchanged) and proves the
# result by reparsing; anything unexpected fails closed.
$recapTasks = @('weekly', 'monthly', 'archive')
function Get-MissingTriggers($Config) {
    if ($Config['recap'] -isnot [System.Collections.IDictionary]) { return @() }
    return @($recapTasks | Where-Object { $Config.recap[$_] -is [System.Collections.IDictionary] -and -not $Config.recap[$_].Contains('trigger') })
}
function Add-RecapTriggerText([string]$Text, $Config, [string[]]$Tasks) {
    $recap = [regex]::Match($Text, '"recap"\s*:\s*\{')
    if (-not $recap.Success) { throw 'Cannot locate recap in config text; review before migration.' }
    foreach ($task in $Tasks) {
        $open = [regex]::new('"' + $task + '"\s*:\s*\{').Match($Text, $recap.Index)
        if (-not $open.Success) { throw "Cannot locate recap.$task in config text; review before migration." }
        $enabled = [regex]::new('"enabled"\s*:\s*(true|false)').Match($Text, $open.Index + $open.Length)
        if (-not $enabled.Success) { throw "Cannot locate recap.$task.enabled in config text; review before migration." }
        $gap = $Text.Substring($open.Index + $open.Length, $enabled.Index - $open.Index - $open.Length)
        $member = '"trigger": "scheduled"'
        if ($gap -match '\r?\n') {
            $eol = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
            $lineStart = $Text.LastIndexOf("`n", $enabled.Index) + 1
            $indent = [regex]::Match($Text.Substring($lineStart), '^[ \t]*').Value
            $insert = ',' + $eol + $indent + $member
        } else { $insert = ', ' + $member }
        $at = $enabled.Index + $enabled.Length
        $Text = $Text.Substring(0, $at) + $insert + $Text.Substring($at)
    }
    $after = $Text | ConvertFrom-Json -AsHashtable
    foreach ($task in $Tasks) {
        if ($after.recap[$task].trigger -cne 'scheduled') { throw "Inserted recap.$task.trigger did not parse back; review before migration." }
        $after.recap[$task].Remove('trigger')
    }
    if (($after | ConvertTo-Json -Depth 100 -Compress) -cne ($Config | ConvertTo-Json -Depth 100 -Compress)) {
        throw 'Trigger insertion changed other config content; review before migration.'
    }
    return $Text
}
function Set-NewsCountMinText([string]$Text) {
    # Issue #52: raise news.count_min 0 -> 1 by editing only that value in the
    # news object, then prove nothing else changed (same guard as triggers).
    $news = [regex]::new('"news"\s*:\s*\{').Match($Text)
    if (-not $news.Success) { throw 'Cannot locate news in config text; review before migration.' }
    $m = [regex]::new('"count_min"\s*:\s*(\d+)').Match($Text, $news.Index + $news.Length)
    if (-not $m.Success) { throw 'Cannot locate news.count_min in config text; review before migration.' }
    $value = $m.Groups[1]
    $new = $Text.Substring(0, $value.Index) + '1' + $Text.Substring($value.Index + $value.Length)
    $before = $Text | ConvertFrom-Json -AsHashtable
    $after = $new | ConvertFrom-Json -AsHashtable
    if ($after.news.count_min -ne 1) { throw 'news.count_min edit did not parse back; review before migration.' }
    $after.news.count_min = $before.news.count_min
    if (($after | ConvertTo-Json -Depth 100 -Compress) -cne ($before | ConvertTo-Json -Depth 100 -Compress)) {
        throw 'news.count_min edit changed other config content; review before migration.'
    }
    return $new
}
function Test-SharedEqual($a, $b) {
    if ($a -is [System.Collections.IDictionary] -and $b -is [System.Collections.IDictionary]) {
        foreach ($k in $b.Keys) { if ($a.Contains($k) -and -not (Test-SharedEqual $a[$k] $b[$k])) { return $false } }
        return $true
    }
    return (($a | ConvertTo-Json -Depth 100 -Compress) -ceq ($b | ConvertTo-Json -Depth 100 -Compress))
}
foreach ($dir in $dirs) {
    $bPath = Join-Path $dir $brief
    $rPath = Join-Path $dir $runtime
    $bText = [IO.File]::ReadAllText($bPath, $enc)
    $b = $bText | ConvertFrom-Json -AsHashtable
    $hashes[$bPath] = (Get-FileHash -LiteralPath $bPath).Hash
    if (-not (Test-Path -LiteralPath $rPath)) {
        if (-not $b.Contains('recap')) { throw 'Incomplete layout: neither old runtime nor v2 recap contract exists.' }
        $missing = @(Get-MissingTriggers $b)
        $raiseNewsMin = ($b.news -and ($b.news.count_min -is [ValueType]) -and [int]$b.news.count_min -lt 1)
        $row = [pscustomobject]@{
            profile = $b.profile.id; layout = 'canonical-v2'; topics = @($b.deep_reading.topic_queries).Count
            recap_trigger = if ($missing.Count) { 'add explicit scheduled (unchanged behavior): ' + ($missing -join ', ') } else { 'explicit' }
        }
        if ($raiseNewsMin) { $row | Add-Member -NotePropertyName news_count_min -NotePropertyValue 'raised 0 -> 1: zero news is no longer a sendable brief (Issue #52)' }
        $report += $row
        $text = $bText
        if ($missing.Count) { $text = Add-RecapTriggerText $text $b $missing }
        if ($raiseNewsMin) { $text = Set-NewsCountMinText $text }
        if ($text -cne $bText) { $writes[$bPath] = $text }
        continue
    }
    $r = [IO.File]::ReadAllText($rPath, $enc) | ConvertFrom-Json -AsHashtable
    $hashes[$rPath] = (Get-FileHash -LiteralPath $rPath).Hash
    Assert-KnownRuntimeFields $b $r
    # Do not silently choose a side for independently edited shared fields.
    foreach ($key in @('profile','timezone','validator_timezone_id','schedule','output','weather','news','evidence','throttle','cleanup')) {
        if (-not (Test-SharedEqual $b[$key] $r[$key])) { throw "Unresolved shared conflict: $key. Review before migration." }
    }
    foreach ($key in @('enabled','count_min','count_target','count_max','freshness_days','dedupe_days')) {
        if (-not (Test-SharedEqual $b.deep_reading[$key] $r.deep_reading[$key])) { throw "Unresolved shared conflict: deep_reading.$key." }
    }
    if (-not (Test-SharedEqual $b.email.subject_format $r.email.subject_format) -or -not (Test-SharedEqual $b.send_if_ready.enabled $r.send_if_ready.enabled)) { throw 'Unresolved delivery preference conflict.' }
    $report += [pscustomobject]@{
        profile = $b.profile.id; layout = 'legacy-pair'
        old_runtime_topics = @($r.deep_reading.topic_queries).Count
        old_full_topics = @($b.deep_reading.topic_queries).Count
        new_canonical_topics = @($b.deep_reading.topic_queries).Count
        selection_priority = @($b.deep_reading.selection_priority)
        convergence = 'Full Topic Library and priority win explicitly; runtime-only fields retained. Full config wins other known stage metadata differences.'
    }
    foreach ($key in $r.Keys) { if (-not $b.Contains($key)) { $b[$key] = $r[$key] } }
    foreach ($key in @('deep_reading','self_check','send_if_ready')) {
        foreach ($leaf in $r[$key].Keys) { if (-not $b[$key].Contains($leaf)) { $b[$key][$leaf] = $r[$key][$leaf] } }
    }
    # Issue #52: zero news is no longer a sendable brief (config rule
    # news-count-min >= 1). Legacy configs allowed 0; keep the user's intent
    # ("as few as reliable sources allow") with the smallest legal value.
    if ($b.news -and ($b.news.count_min -is [ValueType]) -and [int]$b.news.count_min -lt 1) {
        $b.news.count_min = 1
        $report[-1] | Add-Member -NotePropertyName news_count_min -NotePropertyValue 'raised 0 -> 1: zero news is no longer a sendable brief (Issue #52)'
    }
    $b['recap'] = [ordered]@{
        weekly = [ordered]@{ enabled = $true; trigger = 'scheduled'; schedule = [ordered]@{ weekday = 'Sunday'; time = '21:00' } }
        monthly = [ordered]@{ enabled = $true; trigger = 'scheduled'; schedule = [ordered]@{ day_of_month = 1; time = '00:05' } }
        archive = [ordered]@{ enabled = $true; trigger = 'scheduled'; schedule = [ordered]@{ day_of_month = 1; time = '01:00' } }
    }
    $writes[$bPath] = ($b | ConvertTo-Json -Depth 100) + "`n"
    $oldPaths += $rPath
}
$report | ConvertTo-Json -Depth 100
if (-not $Apply) { return }
if ($writes.Count -eq 0) {
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'validate-config.ps1') -ConfigRoot $root
    if ($LASTEXITCODE -ne 0) { throw 'Existing v2 layout failed validation.' }
    return
}
# Stage the complete tree and validate before touching originals.
$backup = Join-Path $root ('.backup/config-v2-' + [guid]::NewGuid().ToString('N'))
$stage = Join-Path $backup 'staged'
New-Item -ItemType Directory -Path $stage -Force | Out-Null
foreach ($dir in $dirs) {
    $relative = [IO.Path]::GetRelativePath($root, $dir)
    $dest = Join-Path $stage $relative
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    $path = Join-Path $dir $brief
    if ($writes.ContainsKey($path)) { [IO.File]::WriteAllText((Join-Path $dest $brief), $writes[$path], $enc) }
    else { Copy-Item -LiteralPath $path -Destination (Join-Path $dest $brief) }
}
& pwsh -NoProfile -File (Join-Path $PSScriptRoot 'validate-config.ps1') -ConfigRoot $stage
if ($LASTEXITCODE -ne 0) { throw 'Staged migration failed validation; originals unchanged.' }
$saved = @{}
foreach ($path in $hashes.Keys) {
    if ((Get-FileHash -LiteralPath $path).Hash -cne $hashes[$path]) { throw 'External config modification detected; originals unchanged.' }
}
foreach ($path in @($writes.Keys) + $oldPaths) {
    $rel = [IO.Path]::GetRelativePath($root, $path)
    $dest = Join-Path $backup ('original/' + $rel)
    New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null
    Copy-Item -LiteralPath $path -Destination $dest
    $saved[$path] = $dest
}
try {
    foreach ($path in $writes.Keys) {
        if ((Get-FileHash -LiteralPath $path).Hash -cne $hashes[$path]) { throw 'External modification during migration.' }
        [IO.File]::WriteAllText(($path + '.migration-tmp'), $writes[$path], $enc)
        Move-Item -LiteralPath ($path + '.migration-tmp') -Destination $path -Force
    }
    foreach ($path in $oldPaths) { Remove-Item -LiteralPath $path }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'validate-config.ps1') -ConfigRoot $root
    if ($LASTEXITCODE -ne 0) { throw 'Readback validation failed.' }
} catch {
    foreach ($path in $saved.Keys) {
        if (-not (Test-Path -LiteralPath $path) -or (Get-FileHash -LiteralPath $path).Hash -cne (Get-FileHash -LiteralPath $saved[$path]).Hash) {
            Copy-Item -LiteralPath $saved[$path] -Destination $path -Force
        }
    }
    throw
} finally {
    foreach ($path in $writes.Keys) { Remove-Item -LiteralPath ($path + '.migration-tmp') -Force -ErrorAction SilentlyContinue }
}
Write-Output "CONFIG_MIGRATION: PASS; originals retained under $backup. Roll back code and config together."

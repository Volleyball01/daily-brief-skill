param()

# Issue #18 Phase 2 — settings server contract tests.
#
# Starts scripts/settings/settings-server.ps1 against a temp copy of config/
# (never the real one) and drives its HTTP API the way the settings window
# does: load state, save with the external-change guard, staged validation,
# backup and rollback, and profile switching through switch-profile.ps1.

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$server = Join-Path $repoRoot "scripts/settings/settings-server.ps1"
$validator = Join-Path $repoRoot "scripts/validate-config.ps1"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-settings-server-" + [guid]::NewGuid().ToString("N"))
$ws = Join-Path $tempRoot "config"
$proc = $null

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}

function Get-Hashes {
    $map = [ordered]@{}
    foreach ($f in Get-ChildItem -LiteralPath $ws -Recurse -File -Filter *.json | Where-Object { $_.FullName -notmatch '[\\/]\.backup[\\/]' } | Sort-Object FullName) {
        $map[$f.FullName.Substring($ws.Length + 1).Replace('\', '/')] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    return $map
}

function Test-SameHashes {
    param($A, $B)
    if ($A.Count -ne $B.Count) { return $false }
    foreach ($k in $A.Keys) { if ($A[$k] -ne $B[$k]) { return $false } }
    return $true
}

function Invoke-Api {
    param([string]$Method, [string]$Path, $Body, [hashtable]$Headers)
    if ($null -eq $Headers) { $Headers = @{ "X-Settings-Token" = $script:token } }
    $req = @{ Uri = "$script:base$Path"; Method = $Method; Headers = $Headers; SkipHttpErrorCheck = $true }
    if ($null -ne $Body) {
        $req.Body = $utf8NoBom.GetBytes((ConvertTo-Json -InputObject $Body -Depth 10 -Compress))
        $req.ContentType = "application/json; charset=utf-8"
    }
    $r = Invoke-WebRequest @req
    $json = $null
    try { $json = $r.Content | ConvertFrom-Json -AsHashtable } catch { }
    return [pscustomobject]@{ Status = [int]$r.StatusCode; Json = $json; Content = $r.Content }
}

function Get-State {
    $r = Invoke-Api GET "/api/state"
    Assert-True ($r.Status -eq 200 -and $r.Json.ok) "state must load. $($r.Content)"
    return $r.Json
}

function Get-Base {
    param($State)
    $b = @{}
    foreach ($k in $State.files.Keys) { $b[$k] = $State.files[$k].sha }
    return $b
}

# All texts of the current state with one literal replacement applied to the given rels.
function New-Writes {
    param($State, [string[]]$Rels, [string]$Old, [string]$New)
    $w = @{}
    foreach ($rel in $Rels) {
        $t = [string]$State.files[$rel].text
        Assert-True ($t.Contains($Old)) "test anchor not found in ${rel}: $Old"
        $w[$rel] = $t.Replace($Old, $New)
    }
    return $w
}

function Get-BackupDirs {
    $b = Join-Path $ws ".backup"
    if (-not (Test-Path -LiteralPath $b)) { return @() }
    return @(Get-ChildItem -LiteralPath $b -Directory)
}

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
    Copy-Item -Path (Join-Path $repoRoot "config") -Destination $tempRoot -Recurse
    if (Test-Path -LiteralPath (Join-Path $ws ".backup")) { Remove-Item -LiteralPath (Join-Path $ws ".backup") -Recurse -Force }

    $ready = Join-Path $tempRoot "ready.json"
    $proc = Start-Process -FilePath "pwsh" -PassThru -NoNewWindow `
        -RedirectStandardOutput (Join-Path $tempRoot "server.out") -RedirectStandardError (Join-Path $tempRoot "server.err") `
        -ArgumentList @("-NoProfile", "-File", $server, "-ConfigRoot", $ws, "-NoBrowser", "-ReadyFile", $ready, "-IdleSeconds", "120", "-SkipRunWindowCheck")
    for ($i = 0; $i -lt 150 -and -not (Test-Path -LiteralPath $ready); $i++) { Start-Sleep -Milliseconds 100 }
    Assert-True (Test-Path -LiteralPath $ready) "server must start and write its ready file."
    $info = [IO.File]::ReadAllText($ready, $utf8NoBom) | ConvertFrom-Json
    $script:base = "http://127.0.0.1:$($info.port)"
    $script:token = [string]$info.token
    Assert-True ($info.url -match '^http://127\.0\.0\.1:\d+/#t=[0-9a-f]{48}$') "URL must be loopback with the token in the fragment."
    Write-Output "PASS: server starts on loopback"

    # ---------------------------------------------------------------
    # Static files and access control
    # ---------------------------------------------------------------
    $r = Invoke-WebRequest "$script:base/" -SkipHttpErrorCheck
    Assert-True ($r.StatusCode -eq 200 -and $r.Content -match "Daily Brief 设置") "GET / must serve the settings page."
    $r = Invoke-WebRequest "$script:base/settings-server.ps1" -SkipHttpErrorCheck
    Assert-True ($r.StatusCode -eq 404) "only whitelisted static files may be served."
    $r = Invoke-Api GET "/api/state" $null @{}
    Assert-True ($r.Status -eq 403) "API without token must be 403."
    $r = Invoke-Api GET "/api/state" $null @{ "X-Settings-Token" = "0" * 48 }
    Assert-True ($r.Status -eq 403) "API with a wrong token must be 403."
    $r = Invoke-Api GET "/api/state" $null @{ "X-Settings-Token" = $script:token; "Host" = "evil.example:$($info.port)" }
    Assert-True ($r.Status -eq 403) "API with a foreign Host header must be 403 (DNS rebinding guard)."
    Write-Output "PASS: access control"

    # ---------------------------------------------------------------
    # State
    # ---------------------------------------------------------------
    $state = Get-State
    $rels = @($state.files.Keys)
    Assert-True ($rels.Count -eq 8) "state must list 2 canonicals + 3 profiles x 2 snapshots, got $($rels.Count)."
    $disk = Get-Hashes
    foreach ($rel in $rels) { Assert-True ($state.files[$rel].sha -eq $disk[$rel]) "state sha for $rel must match disk." }
    Write-Output "PASS: state"

    $active = ([string]$state.files["daily-brief.config.json"].text | ConvertFrom-Json).profile.id
    $subjectOld = '"subject_format": "yyyy年MM月dd日 早间简报"'
    $subjectNew = '"subject_format": "早间简报 yyyy-MM-dd"'

    # ---------------------------------------------------------------
    # Shared edit: canonical + every snapshot, backed up, validated
    # ---------------------------------------------------------------
    $before = Get-Hashes
    $writes = New-Writes $state $rels $subjectOld $subjectNew
    $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $state); writes = $writes }
    Assert-True ($r.Status -eq 200 -and $r.Json.ok) "shared edit must save. $($r.Content)"
    $after = Get-Hashes
    foreach ($rel in $rels) { Assert-True ($after[$rel] -ne $before[$rel]) "$rel must be rewritten." }
    foreach ($rel in $rels) { Assert-True ([IO.File]::ReadAllText((Join-Path $ws $rel), $utf8NoBom) -ceq $writes[$rel]) "$rel must hold exactly the submitted text." }
    $dirs = Get-BackupDirs
    Assert-True ($dirs.Count -eq 1) "exactly one backup folder expected."
    $baks = @(Get-ChildItem -LiteralPath $dirs[0].FullName -Recurse -File)
    Assert-True ($baks.Count -eq 8 -and @($baks | Where-Object { $_.Name -notmatch '\.\d{4}-\d{2}-\d{2}-\d{6}\.bak$' }).Count -eq 0) "8 timestamped .bak files expected, got: $($baks.Name -join ', ')"
    foreach ($b in $baks) {
        $rel = $b.FullName.Substring($dirs[0].FullName.Length + 1).Replace('\', '/') -replace '\.\d{4}-\d{2}-\d{2}-\d{6}\.bak$', ''
        Assert-True ((Get-FileHash -LiteralPath $b.FullName -Algorithm SHA256).Hash.ToLowerInvariant() -eq $before[$rel]) "backup of $rel must equal the pre-save file."
    }
    Assert-True ($r.Json.backup -eq ".backup/$($dirs[0].Name)") "response must name the backup folder."
    $v = & pwsh -NoProfile -File $validator -ConfigRoot $ws 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "config must validate after a shared save. $($v -join "`n")"
    Write-Output "PASS: shared edit saved with backup"

    # Stale base: nothing written, no backup.
    $saved = Get-Hashes
    $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $state); writes = (New-Writes (Get-State) $rels $subjectNew $subjectOld) }
    Assert-True ($r.Status -eq 409 -and $r.Json.code -eq "changed") "stale base must be 409 changed. $($r.Content)"
    Assert-True (Test-SameHashes $saved (Get-Hashes)) "stale save must not change any file."
    Assert-True ((Get-BackupDirs).Count -eq 1) "stale save must not create a backup."
    Write-Output "PASS: external-change guard"

    # Rule violation: staged validation fails, nothing written.
    $state = Get-State
    $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $state); writes = (New-Writes $state @($rels | Where-Object { $_ -like "*daily-brief.config.json" }) '"count_target": 4,' '"count_target": -1,') }
    Assert-True ($r.Status -eq 422 -and $r.Json.code -eq "invalid" -and (@($r.Json.issues) -join "`n") -match 'news-count-target') "invalid value must be 422 with the rule id. $($r.Content)"
    Assert-True (Test-SameHashes $saved (Get-Hashes)) "invalid save must not change any file."
    Assert-True ((Get-BackupDirs).Count -eq 1) "invalid save must not create a backup."

    # Canonical-only shared edit would drift from the snapshots: refused.
    $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $state); writes = (New-Writes $state @("daily-brief.config.json") '"dedupe_days": 7,' '"dedupe_days": 9,') }
    Assert-True ($r.Status -eq 422 -and (@($r.Json.issues) -join "`n") -match 'canonical-snapshot-drift') "canonical-only edit must be refused as drift. $($r.Content)"
    Assert-True (Test-SameHashes $saved (Get-Hashes)) "drift save must not change any file."
    Write-Output "PASS: staged validation blocks bad writes"

    # Only known config files are writable.
    foreach ($bad in @("../evil.json", "profiles/../../evil.json", "profiles/$active/extra.json", ".backup/x.json")) {
        $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $state); writes = @{ $bad = "{}" } }
        Assert-True ($r.Status -eq 400) "write to '$bad' must be 400, got $($r.Status)."
    }
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $tempRoot "evil.json"))) "no file may be created outside config/."
    Write-Output "PASS: write whitelist"

    # Write failure mid-way: every file restored from the backup. On Windows an
    # open handle without FILE_SHARE_DELETE makes replacing that one file fail.
    if ($IsWindows) {
        $state = Get-State
        $locked = Join-Path $ws "profiles/$active/daily-runtime.config.json"
        $handle = [IO.File]::Open($locked, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        try {
            $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $state); writes = (New-Writes $state $rels $subjectNew $subjectOld) }
        }
        finally {
            $handle.Dispose()
        }
        Assert-True ($r.Status -eq 500 -and $r.Json.code -eq "rolled_back") "failed write must report rolled_back. $($r.Content)"
        Assert-True (Test-SameHashes $saved (Get-Hashes)) "rollback must restore every file byte-for-byte."
        Assert-True (@(Get-ChildItem -LiteralPath (Join-Path $ws ".backup") -Recurse -File -Filter "*.tmp").Count -eq 0) "rollback must leave no temp files."
        Write-Output "PASS: rollback after a failed write"
    }
    else {
        Write-Output "SKIP: rollback after a failed write (needs Windows file-sharing semantics)"
    }

    # ---------------------------------------------------------------
    # Profile switching (delegated to switch-profile.ps1)
    # ---------------------------------------------------------------
    $state = Get-State
    $r = Invoke-Api POST "/api/switch-profile" @{ profile = "no-such-place"; base = (Get-Base $state) }
    Assert-True ($r.Status -eq 400) "unknown profile must be 400."
    $r = Invoke-Api POST "/api/switch-profile" @{ profile = "..\$active"; base = (Get-Base $state) }
    Assert-True ($r.Status -eq 400) "profile id with path characters must be 400."

    $target = @(Get-ChildItem -LiteralPath (Join-Path $ws "profiles") -Directory | Where-Object { $_.Name -ne $active -and -not $_.Name.StartsWith(".") })[0].Name
    $r = Invoke-Api POST "/api/switch-profile" @{ profile = $target; base = (Get-Base $state) }
    Assert-True ($r.Status -eq 200 -and $r.Json.ok) "switch must succeed. $($r.Content)"
    foreach ($name in @("daily-brief.config.json", "daily-runtime.config.json")) {
        Assert-True ((Get-FileHash (Join-Path $ws $name)).Hash -eq (Get-FileHash (Join-Path $ws "profiles/$target/$name")).Hash) "$name must equal the $target snapshot after switching."
    }
    Assert-True ((Get-Content (Join-Path $ws "daily-runtime.config.json") -Raw | ConvertFrom-Json).profile.id -eq $target) "profile.id must be $target."
    Assert-True ((Get-Content (Join-Path $ws "daily-brief.config.json") -Raw).Contains($subjectNew)) "shared edits must survive the switch."
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $ws "profiles/.backup"))) "switch-profile transaction backup must be cleaned up."
    Write-Output "PASS: profile switch"

    # A drifted canonical must never be overwritten by a switch.
    $state = Get-State
    $drifted = (Get-Content (Join-Path $ws "daily-brief.config.json") -Raw).Replace('"dedupe_days": 7,', '"dedupe_days": 9,')
    [IO.File]::WriteAllText((Join-Path $ws "daily-brief.config.json"), $drifted, $utf8NoBom)
    $state = Get-State
    $driftHashes = Get-Hashes
    $r = Invoke-Api POST "/api/switch-profile" @{ profile = $active; base = (Get-Base $state) }
    Assert-True ($r.Status -eq 422 -and $r.Json.code -eq "unhealthy") "switch with drifted canonical must be refused. $($r.Content)"
    Assert-True (Test-SameHashes $driftHashes (Get-Hashes)) "refused switch must not change any file."
    Write-Output "PASS: switch refuses to drop unsaved canonical edits"

    # ---------------------------------------------------------------
    # Health + shutdown
    # ---------------------------------------------------------------
    $r = Invoke-Api GET "/api/health"
    Assert-True ($r.Status -eq 200 -and $r.Json.ok -and $r.Json.config.ok -eq $false -and $r.Json.backups.count -ge 1) "health must report the drift and the backups. $($r.Content)"
    Write-Output "PASS: health"

    $r = Invoke-Api POST "/api/bye"
    Assert-True ($r.Status -eq 200) "bye must be accepted."
    Assert-True ($proc.WaitForExit(20000)) "server must exit shortly after bye."
    Write-Output "PASS: server exits after the window closes"

    Write-Output ""
    Write-Output "All settings-server tests PASS."
    Write-Output "PASS"
    exit 0
}
finally {
    if ($proc -and -not $proc.HasExited) { $proc.Kill() }
    if (Test-Path -LiteralPath $tempRoot) {

        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

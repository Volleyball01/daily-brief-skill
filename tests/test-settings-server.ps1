param()

# Issue #18 Phase 2 — settings server contract tests.
#
# Starts scripts/settings/settings-server.ps1 against a temp copy of config/
# (never the real one) and drives its HTTP API the way the settings window
# does: load state, save with the external-change guard, staged validation,
# backup and rollback, profile switching through switch-profile.ps1, the
# 08:00-08:30 run window per profile timezone, health levels, and the
# multi-window service lifetime.

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$server = Join-Path $repoRoot "scripts/settings/settings-server.ps1"
$validator = Join-Path $repoRoot "scripts/validate-config.ps1"
$resolver = Join-Path $repoRoot "scripts/resolve-runtime.ps1"
$doctor = Join-Path $repoRoot "scripts/doctor.ps1"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-settings-server-" + [guid]::NewGuid().ToString("N"))
$ws = Join-Path $tempRoot "config"
$proc = $null
$procs = [System.Collections.Generic.List[System.Diagnostics.Process]]::new()
$script:client = "a1" * 8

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
    if ($null -eq $Headers) { $Headers = @{ "X-Settings-Token" = $script:token; "X-Settings-Client" = $script:client } }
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

# Short grace so lifetime checks need not sleep through the production 6 s.
$grace = 2

# Launches a server on $ConfigRoot without waiting for it; pass the result to
# Wait-TestServer. $EnvVars are set only for the server process. Starting
# several before waiting lets their pwsh start-ups overlap.
function Start-TestServerAsync {
    param([string]$ConfigRoot, [string[]]$Extra = @(), [hashtable]$EnvVars = @{})
    $name = [guid]::NewGuid().ToString("N")
    $readyFile = Join-Path $tempRoot "$name.ready.json"
    $saved = @{}
    foreach ($k in $EnvVars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $EnvVars[$k]) }
    try {
        $p = Start-Process -FilePath "pwsh" -PassThru -NoNewWindow `
            -RedirectStandardOutput (Join-Path $tempRoot "$name.out") -RedirectStandardError (Join-Path $tempRoot "$name.err") `
            -ArgumentList (@("-NoProfile", "-File", $server, "-ConfigRoot", $ConfigRoot, "-NoBrowser", "-ReadyFile", $readyFile, "-GraceSeconds", $grace) + $Extra)
    }
    finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
    $procs.Add($p)
    return [pscustomobject]@{ Proc = $p; ReadyFile = $readyFile }
}

# Waits for a launched server; returns {Proc, Base, Token, Url}.
function Wait-TestServer {
    param($Pending)
    $readyFile = $Pending.ReadyFile
    for ($i = 0; $i -lt 300 -and -not (Test-Path -LiteralPath $readyFile); $i++) { Start-Sleep -Milliseconds 50 }
    Assert-True (Test-Path -LiteralPath $readyFile) "server must start and write its ready file."
    $info = [IO.File]::ReadAllText($readyFile, $utf8NoBom) | ConvertFrom-Json
    return [pscustomobject]@{ Proc = $Pending.Proc; Base = "http://127.0.0.1:$($info.port)"; Token = [string]$info.token; Url = [string]$info.url }
}

function Start-TestServer {
    param([string]$ConfigRoot, [string[]]$Extra = @(), [hashtable]$EnvVars = @{})
    return Wait-TestServer (Start-TestServerAsync $ConfigRoot $Extra $EnvVars)
}

function Use-Server { param($S) $script:base = $S.Base; $script:token = $S.Token }

# The server resolves the runtime and runs the Doctor in its own process
# (Issue #58); under the same runtime override its answers must match
# resolve-runtime.ps1 / doctor.ps1 run from the command line.
function Assert-SameAsCli {
    param([string]$Case, $Health, $DoctorReport, [string]$RuntimeConfig, [string]$Root)
    $saved = $env:DAILY_BRIEF_RUNTIME_CONFIG
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $RuntimeConfig
    try {
        foreach ($stage in @("core", "sender")) {
            $out = @(& pwsh -NoProfile -File $resolver -Stage $stage 2>&1 | ForEach-Object { [string]$_ })
            $code = $LASTEXITCODE
            $expected = if ($code -eq 0) { "" } else { [string](@($out | Where-Object { $_ -match 'RUNTIME_CONFIG_ERROR' }) + $out + "")[0] }
            Assert-True ($Health.runtime.$stage.ok -eq ($code -eq 0) -and $Health.runtime.$stage.message -ceq $expected) "${Case}: health runtime.$stage must match resolve-runtime.ps1 (exit $code, '$expected'). $($Health.runtime.$stage | ConvertTo-Json -Compress)"
        }
        if ($DoctorReport) {
            $file = Join-Path $tempRoot ([guid]::NewGuid().ToString("N") + ".doctor.json")
            $null = & pwsh -NoProfile -File $doctor -OutFile $file -ConfigRoot $Root 2>&1
            $cli = [IO.File]::ReadAllText($file, $utf8NoBom) | ConvertFrom-Json -AsHashtable
            $shape = { param($rep) "$($rep.schema) $($rep.overall) " + (@($rep.checks | ForEach-Object { "$($_.id)=$($_.status)" }) -join ",") }
            Assert-True ((& $shape $DoctorReport) -ceq (& $shape $cli)) "${Case}: /api/doctor must match doctor.ps1.`nserver: $(& $shape $DoctorReport)`ncli:    $(& $shape $cli)"
        }
    }
    finally { $env:DAILY_BRIEF_RUNTIME_CONFIG = $saved }
}

function New-Workspace {
    param([string]$Name)
    $dst = Join-Path $tempRoot $Name
    New-Item -ItemType Directory -Path $dst -Force | Out-Null
    Copy-Item -Path (Join-Path $repoRoot "config/*") -Destination $dst -Recurse -Exclude ".backup"
    return $dst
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

    $winPrefs = Join-Path $tempRoot "window\settings-window.json"
    $main = Start-TestServer $ws @("-IdleSeconds", "120", "-SkipRunWindowCheck", "-WindowPrefsFile", $winPrefs)
    $proc = $main.Proc
    $info = [pscustomobject]@{ port = ([uri]$main.Base).Port }
    Use-Server $main
    Assert-True ($main.Url -match '^http://127\.0\.0\.1:\d+/#t=[0-9a-f]{48}$') "URL must be loopback with the token in the fragment."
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
    # Window preferences: machine-local, outside config/
    # ---------------------------------------------------------------
    $cfgBefore = Get-Hashes
    $r = Invoke-Api GET "/api/window"
    Assert-True ($r.Status -eq 200 -and $r.Json.prefs.browser -eq "chrome" -and $r.Json.prefs.open_mode -eq "centered" -and $r.Json.prefs.aspect -eq "16:10" -and $r.Json.prefs.scale -eq 80 -and $null -eq $r.Json.prefs.last) "window prefs default to Chrome, centered 16:10 at 80%. $($r.Content)"
    Assert-True (-not (Test-Path -LiteralPath $winPrefs)) "reading defaults must not create the prefs file."
    $r = Invoke-Api POST "/api/window" @{ browser = "edge"; open_mode = "remember"; aspect = "16:9"; scale = 90 }
    Assert-True ($r.Status -eq 200 -and $r.Json.prefs.browser -eq "edge" -and $r.Json.prefs.scale -eq 90) "a valid window update must save. $($r.Content)"
    $r = Invoke-Api POST "/api/window" @{ last = @{ x = 120; y = 80; w = 1400; h = 875; maximized = $false } }
    Assert-True ($r.Status -eq 200 -and $r.Json.prefs.last.w -eq 1400 -and $r.Json.prefs.open_mode -eq "remember") "last bounds must merge into the saved prefs. $($r.Content)"
    foreach ($bad in @(@{ browser = "safari" }, @{ scale = 30 }, @{ open_mode = "fullscreen" }, @{ last = @{ x = 0; y = 0; w = 100; h = 100 } }, @{ surprise = 1 })) {
        $r = Invoke-Api POST "/api/window" $bad
        Assert-True ($r.Status -eq 400) "invalid window update must be 400: $(ConvertTo-Json $bad -Compress) -> $($r.Status)"
    }
    $saved = [IO.File]::ReadAllText($winPrefs, $utf8NoBom) | ConvertFrom-Json -AsHashtable
    Assert-True ($saved.browser -eq "edge" -and $saved.aspect -eq "16:9" -and $saved.last.h -eq 875) "invalid updates must leave the saved prefs unchanged."
    Assert-True (Test-SameHashes $cfgBefore (Get-Hashes)) "window prefs must never touch config/."
    Write-Output "PASS: window preferences"

    # ---------------------------------------------------------------
    # State
    # ---------------------------------------------------------------
    $state = Get-State
    $rels = @($state.files.Keys)
    Assert-True ($rels.Count -eq 3) "state must list 1 canonical + 2 Profile snapshots, got $($rels.Count)."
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
    Assert-True ($baks.Count -eq 3 -and @($baks | Where-Object { $_.Name -notmatch '\.\d{4}-\d{2}-\d{2}-\d{6}\.bak$' }).Count -eq 0) "3 timestamped .bak files expected, got: $($baks.Name -join ', ')"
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
        $locked = Join-Path $ws "profiles/$active/daily-brief.config.json"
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
    foreach ($name in @("daily-brief.config.json")) {
        Assert-True ((Get-FileHash (Join-Path $ws $name)).Hash -eq (Get-FileHash (Join-Path $ws "profiles/$target/$name")).Hash) "$name must equal the $target snapshot after switching."
    }
    Assert-True ((Get-Content (Join-Path $ws "daily-brief.config.json") -Raw | ConvertFrom-Json).profile.id -eq $target) "profile.id must be $target."
    Assert-True ((Get-Content (Join-Path $ws "daily-brief.config.json") -Raw).Contains($subjectNew)) "shared edits must survive the switch."
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $ws "profiles/.backup"))) "switch-profile transaction backup must be cleaned up."
    Write-Output "PASS: profile switch"

    # Empty supplements are valid shared state and must persist as [], not null.
    $state = Get-State
    $emptySupplementWrites = @{}
    foreach ($rel in $state.files.Keys) {
        $cfg = [string]$state.files[$rel].text | ConvertFrom-Json -AsHashtable
        $cfg.news.supplement_queries.queries = @()
        $emptySupplementWrites[$rel] = $cfg | ConvertTo-Json -Depth 100
    }
    $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $state); writes = $emptySupplementWrites }
    Assert-True ($r.Status -eq 200 -and $r.Json.ok) "empty supplements must save through the real transaction. $($r.Content)"
    foreach ($rel in $emptySupplementWrites.Keys) {
        $readback = Get-Content -LiteralPath (Join-Path $ws $rel) -Raw | ConvertFrom-Json -AsHashtable
        Assert-True ($readback.news.supplement_queries.queries -is [array] -and $readback.news.supplement_queries.queries.Count -eq 0) "$rel must persist an empty array."
    }
    Write-Output "PASS: empty supplement query array saved and read back in canonical and all Profiles"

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
    # Health levels: config drift is "error" (the window owns config/);
    # runtime problems seen from this process are "unknown" / "attention".
    # ---------------------------------------------------------------
    $r = Invoke-Api GET "/api/health"
    Assert-True ($r.Status -eq 200 -and $r.Json.ok -and $r.Json.config.status -eq "error" -and $r.Json.backups.count -ge 1) "health must report the drift as error and list backups. $($r.Content)"

    $healthWs = New-Workspace "health-ws"
    $missingRuntime = Join-Path $tempRoot "nowhere/runtime.local.json"
    $missing = Start-TestServer $healthWs @("-IdleSeconds", "60") @{ DAILY_BRIEF_RUNTIME_CONFIG = $missingRuntime }
    Use-Server $missing
    $r = Invoke-Api GET "/api/health"
    $health = $r.Json
    Assert-True ($r.Json.config.status -eq "ok") "clean config must be ok. $($r.Content)"
    Assert-True ($r.Json.runtime.core.status -eq "unknown" -and $r.Json.runtime.sender.status -eq "unknown") "invisible runtime.local.json must be 'unknown' for core and sender, not an error. $($r.Content)"
    # The structured Doctor report is served for the Phase C environment page.
    $r = Invoke-Api GET "/api/doctor"
    $rtCheck = @($r.Json.report.checks | Where-Object { $_.id -eq "runtime" })[0]
    $cfgCheck = @($r.Json.report.checks | Where-Object { $_.id -eq "config" })[0]
    Assert-True ($r.Status -eq 200 -and $r.Json.report.schema -eq "daily-brief/doctor@1") "GET /api/doctor must return the doctor@1 report. $($r.Content)"
    Assert-True ($rtCheck.state -eq "override_missing" -and $cfgCheck.status -eq "ok" -and $cfgCheck.facts.config_root -eq $healthWs) "/api/doctor must check this window's config/ and the process' runtime override. $($r.Content)"
    Assert-SameAsCli "missing runtime" $health $r.Json.report $missingRuntime $healthWs
    $missing.Proc.Kill()

    $badRuntime = Join-Path $tempRoot "bad-runtime.local.json"
    [IO.File]::WriteAllText($badRuntime, "{ not json", $utf8NoBom)
    $invalid = Start-TestServer $healthWs @("-IdleSeconds", "60") @{ DAILY_BRIEF_RUNTIME_CONFIG = $badRuntime }
    Use-Server $invalid
    $r = Invoke-Api GET "/api/health"
    Assert-True ($r.Json.runtime.core.status -eq "attention" -and $r.Json.runtime.sender.status -eq "unknown") "unreadable runtime content must be 'attention' (core) / 'unknown' (sender). $($r.Content)"
    Assert-SameAsCli "unreadable runtime" $r.Json $null $badRuntime $healthWs
    $invalid.Proc.Kill()
    Use-Server $main
    Write-Output "PASS: health levels (error / unknown / attention)"

    # ---------------------------------------------------------------
    # Run window 08:00-08:30 in the active profile's timezone, the 08:30
    # minute included (the 08:30 recovery job reads config when it starts).
    # ---------------------------------------------------------------
    $jpWs = New-Workspace "window-jp"
    $cnWs = New-Workspace "window-cn"
    $sw = & pwsh -NoProfile -File (Join-Path $repoRoot "scripts/switch-profile.ps1") -Profile china-home -ConfigRoot $cnWs -ProfileRoot (Join-Path $cnWs "profiles") 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "test setup: switch scratch copy to china-home. $($sw -join ' ')"
    $cases = @(
        @{ ws = $jpWs; clock = "2026-10-01T22:59:59Z"; inWindow = $false; label = "Tokyo 07:59:59" },
        @{ ws = $jpWs; clock = "2026-10-01T23:00:00Z"; inWindow = $true;  label = "Tokyo 08:00" },
        @{ ws = $jpWs; clock = "2026-10-01T23:30:59Z"; inWindow = $true;  label = "Tokyo 08:30:59" },
        @{ ws = $jpWs; clock = "2026-10-01T23:31:00Z"; inWindow = $false; label = "Tokyo 08:31" },
        @{ ws = $cnWs; clock = "2026-10-01T23:15:00Z"; inWindow = $false; label = "Shanghai 07:15 (Tokyo 08:15)" },
        @{ ws = $cnWs; clock = "2026-10-02T00:15:00Z"; inWindow = $true;  label = "Shanghai 08:15 (Tokyo 09:15)" },
        @{ ws = $cnWs; clock = "2026-10-02T00:31:00Z"; inWindow = $false; label = "Shanghai 08:31" }
    )
    $pending = @($cases | ForEach-Object { Start-TestServerAsync $_.ws @("-IdleSeconds", "60", "-ClockUtc", $_.clock) })
    for ($ci = 0; $ci -lt $cases.Count; $ci++) {
        $c = $cases[$ci]
        $s = Wait-TestServer $pending[$ci]
        Use-Server $s
        $st = Get-State
        Assert-True ([bool]$st.runWindow.inWindow -eq $c.inWindow) "$($c.label): inWindow must be $($c.inWindow), got $($st.runWindow.inWindow)."
        if ($c.inWindow) {
            $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $st); writes = @{ "daily-brief.config.json" = [string]$st.files["daily-brief.config.json"].text } }
            Assert-True ($r.Status -eq 423 -and $r.Json.code -eq "run_window" -and $r.Json.message -match '08:31') "$($c.label): save must be 423 run_window and name 08:31. $($r.Content)"
            $r = Invoke-Api POST "/api/switch-profile" @{ profile = "japan-osaka"; base = (Get-Base $st) }
            Assert-True ($r.Status -eq 423) "$($c.label): switch must be 423. $($r.Content)"
        }
        $s.Proc.Kill()
    }
    Use-Server $main
    Write-Output "PASS: run window per profile timezone, 08:30 minute included ($($cases.Count) cases)"

    # The window follows config schedule.* (config authority), not fixed times:
    # move the whole schedule one hour later in every config file.
    $lateWs = New-Workspace "window-late"
    foreach ($f in Get-ChildItem -LiteralPath $lateWs -Recurse -File -Filter "*.config.json") {
        $t = [IO.File]::ReadAllText($f.FullName, $utf8NoBom)
        foreach ($p in @(@('"collector": "08:00"', '"collector": "09:00"'), @('"writer_sender": "08:15"', '"writer_sender": "09:15"'), @('"supervisor": "08:20"', '"supervisor": "09:20"'), @('"recovery": "08:30"', '"recovery": "09:30"'))) {
            Assert-True ($t.Contains($p[0])) "test setup: schedule anchor $($p[0]) in $($f.Name)"
            $t = $t.Replace($p[0], $p[1])
        }
        [IO.File]::WriteAllText($f.FullName, $t, $utf8NoBom)
    }
    $lateCases = @(
        @{ clock = "2026-10-01T23:15:00Z"; inWindow = $false; label = "Tokyo 08:15 with schedule 09:00-09:30" },
        @{ clock = "2026-10-02T00:30:30Z"; inWindow = $true; label = "Tokyo 09:30:30 with schedule 09:00-09:30" },
        @{ clock = "2026-10-02T00:31:00Z"; inWindow = $false; label = "Tokyo 09:31 with schedule 09:00-09:30" }
    )
    $pending = @($lateCases | ForEach-Object { Start-TestServerAsync $lateWs @("-IdleSeconds", "60", "-ClockUtc", $_.clock) })
    for ($ci = 0; $ci -lt $lateCases.Count; $ci++) {
        $c = $lateCases[$ci]
        $s = Wait-TestServer $pending[$ci]
        Use-Server $s
        $st = Get-State
        Assert-True ([bool]$st.runWindow.inWindow -eq $c.inWindow -and $st.runWindow.start -eq "09:00" -and $st.runWindow.end -eq "09:30") "$($c.label): window must follow config schedule, got $($st.runWindow | ConvertTo-Json -Compress)."
        if ($c.inWindow) {
            $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $st); writes = @{ "daily-brief.config.json" = [string]$st.files["daily-brief.config.json"].text } }
            Assert-True ($r.Status -eq 423 -and $r.Json.message -match '09:00–09:30' -and $r.Json.message -match '09:31') "$($c.label): message must name the configured window. $($r.Content)"
        }
        $s.Proc.Kill()
    }
    Use-Server $main
    Write-Output "PASS: run window follows config schedule ($($lateCases.Count) cases)"

    # ---------------------------------------------------------------
    # Lifetime: several windows share one service. Closing one must not stop
    # it; a reload must not stop it; closing the last one must.
    # ---------------------------------------------------------------
    $headersB = @{ "X-Settings-Token" = $script:token; "X-Settings-Client" = ("b2" * 8) }
    $r = Invoke-Api POST "/api/ping" $null $headersB
    Assert-True ($r.Status -eq 200) "second window must register."
    $r = Invoke-Api POST "/api/bye"
    Assert-True ($r.Status -eq 200 -and $r.Json.openWindows -eq 1) "closing window A must leave 1 open window. $($r.Content)"
    Start-Sleep -Seconds ($grace + 1)
    Assert-True (-not $proc.HasExited) "service must keep running while window B is open (closing A must not stop it)."
    $r = Invoke-Api GET "/api/state" $null $headersB
    Assert-True ($r.Status -eq 200) "window B must still reach the service after A closed."
    # A reload is bye + immediate reconnect with the same client id.
    $null = Invoke-Api POST "/api/bye" $null $headersB
    $r = Invoke-Api GET "/api/state" $null $headersB
    Start-Sleep -Seconds ($grace + 1)
    Assert-True (-not $proc.HasExited -and $r.Status -eq 200) "a reload (bye + reconnect) must not stop the service."
    $r = Invoke-Api POST "/api/bye" $null $headersB
    Assert-True ($r.Json.openWindows -eq 0) "closing the last window must leave 0 open windows."
    Assert-True ($proc.WaitForExit(20000)) "service must exit shortly after the last window closes."
    Write-Output "PASS: multi-window lifetime (closing one keeps the service, reload keeps it, closing the last stops it)"

    # A window that dies without saying goodbye times out.
    # Both run at once: one window that goes silent, one service nobody uses.
    $lonePending = Start-TestServerAsync (New-Workspace "timeout-ws") @("-IdleSeconds", "60", "-ClientTimeoutSeconds", "2")
    $unusedPending = Start-TestServerAsync (New-Workspace "unused-ws") @("-IdleSeconds", "2")
    $lone = Wait-TestServer $lonePending
    Use-Server $lone
    $null = Get-State
    $unused = Wait-TestServer $unusedPending
    Assert-True ($lone.Proc.WaitForExit(25000)) "service must exit after its only window stops pinging (no zombie)."
    # A service nobody ever connects to exits after IdleSeconds.
    Assert-True ($unused.Proc.WaitForExit(20000)) "service must exit when no window ever connects."
    Write-Output "PASS: no zombie service (silent window timeout, never-connected timeout)"

    Write-Output ""
    Write-Output "All settings-server tests PASS."
    Write-Output "PASS"
    exit 0
}
finally {
    foreach ($p in $procs) { if (-not $p.HasExited) { $p.Kill() } }
    if (Test-Path -LiteralPath $tempRoot) {

        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

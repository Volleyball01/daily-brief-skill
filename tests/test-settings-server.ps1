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
. (Join-Path $PSScriptRoot "lib/test-config.ps1")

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

# ConvertFrom-Json turns ISO strings into DateTime; compare as UTC text.
function Get-Iso($Value) { if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ") }; return [string]$Value }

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
    $null = New-TestConfigRoot $dst
    return $dst
}


try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
    $null = New-TestConfigRoot $ws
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
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $ws ".backup")) -and -not $r.Json.Contains("backup")) "a save keeps no backup copy."
    Assert-True (@(Get-ChildItem -LiteralPath $ws -Recurse -File -Force | Where-Object { $_.Name -notlike "*.json" }).Count -eq 0) "a save leaves no temp or backup files in config/."
    $v = & pwsh -NoProfile -File $validator -ConfigRoot $ws 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "config must validate after a shared save. $($v -join "`n")"
    Write-Output "PASS: shared edit saved (no backup copy kept)"

    # Stale base: nothing written, no backup.
    $saved = Get-Hashes
    $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $state); writes = (New-Writes (Get-State) $rels $subjectNew $subjectOld) }
    Assert-True ($r.Status -eq 409 -and $r.Json.code -eq "changed") "stale base must be 409 changed. $($r.Content)"
    Assert-True (Test-SameHashes $saved (Get-Hashes)) "stale save must not change any file."
    Write-Output "PASS: external-change guard"

    # Rule violation: staged validation fails, nothing written.
    $state = Get-State
    $r = Invoke-Api POST "/api/save" @{ base = (Get-Base $state); writes = (New-Writes $state @($rels | Where-Object { $_ -like "*daily-brief.config.json" }) '"count_target": 4,' '"count_target": -1,') }
    Assert-True ($r.Status -eq 422 -and $r.Json.code -eq "invalid" -and (@($r.Json.issues) -join "`n") -match 'news-count-target') "invalid value must be 422 with the rule id. $($r.Content)"
    Assert-True (Test-SameHashes $saved (Get-Hashes)) "invalid save must not change any file."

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

    # Write failure mid-way: every file put back from the original bytes. On Windows an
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
        Assert-True (@(Get-ChildItem -LiteralPath $ws -Recurse -File -Force | Where-Object { $_.Name -notlike "*.json" }).Count -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $ws ".backup"))) "rollback must leave no temp or backup files."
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
    # ---------------------------------------------------------------
    # Environments (Issue #62): timezone lookup, create, delete
    # ---------------------------------------------------------------
    $r = Invoke-Api POST "/api/timezone" @{ iana = "Asia/Seoul" }
    Assert-True ($r.Status -eq 200 -and $r.Json.windows -eq "Korea Standard Time") "IANA zone must map to its Windows id. $($r.Content)"
    $r = Invoke-Api POST "/api/timezone" @{ iana = "Mars/Olympus" }
    Assert-True ($r.Status -eq 400) "unknown zone must be 400."

    $state = Get-State
    $activeNow = [string](($state.files["daily-brief.config.json"].text | ConvertFrom-Json).profile.id)
    $srcText = [string]$state.files["profiles/$activeNow/daily-brief.config.json"].text
    $newText = ([regex]'"id": "[^"]*"').Replace($srcText, '"id": "test-env"', 1)
    $newText = ([regex]'"display_name": "[^"]*"').Replace($newText, '"display_name": "测试环境"', 1)
    $create = { param($Id, $Text, $Dirs) Invoke-Api POST "/api/profile/create" @{ id = $Id; files = @{ "daily-brief.config.json" = $Text }; base = (Get-Base (Get-State)); dirs = $Dirs } }
    $dirs = @($state.dirs)
    $before = Get-Hashes

    $r = & $create "../evil" $newText $dirs
    Assert-True ($r.Status -eq 400) "an id with path characters must be 400. $($r.Content)"
    $r = & $create "Test_Env" $newText $dirs
    Assert-True ($r.Status -eq 400) "an id outside [a-z0-9-] must be 400."
    $r = & $create "other-env" $newText $dirs
    Assert-True ($r.Status -eq 400) "profile.id inside the file must match the new id. $($r.Content)"
    $r = & $create "test-env" $newText @($dirs | Select-Object -Skip 1)
    Assert-True ($r.Status -eq 409 -and $r.Json.code -eq "changed") "a stale list of environment folders must be 409. $($r.Content)"
    $badTz = $newText.Replace('"timezone": "', '"timezone": "Nope/')
    $r = & $create "test-env" $badTz $dirs
    Assert-True ($r.Status -eq 422 -and $r.Json.code -eq "invalid") "an invalid new environment must fail staged validation. $($r.Content)"
    $r = & $create $activeNow $newText.Replace('"id": "test-env"', "`"id`": `"$activeNow`"") $dirs
    Assert-True ($r.Status -eq 409 -and $r.Json.code -eq "exists") "an existing id must be refused. $($r.Content)"
    Assert-True (Test-SameHashes $before (Get-Hashes)) "refused creates must not change any file."

    $r = & $create "test-env" $newText $dirs
    Assert-True ($r.Status -eq 200 -and $r.Json.ok) "create must succeed. $($r.Content)"
    $created = Join-Path $ws "profiles/test-env/daily-brief.config.json"
    Assert-True ([IO.File]::ReadAllText($created, $utf8NoBom) -ceq $newText) "the new snapshot must be written exactly as sent."
    Assert-True (@(& pwsh -NoProfile -File $validator -ConfigRoot $ws)[-1] -match 'PASS') "config/ must validate after create."
    $state = Get-State
    Assert-True (@($state.dirs) -contains "test-env" -and $state.files.Contains("profiles/test-env/daily-brief.config.json")) "state must list the new environment."

    $delete = { param($Id) Invoke-Api POST "/api/profile/delete" @{ id = $Id; base = (Get-Base (Get-State)); dirs = @((Get-State).dirs) } }
    $r = & $delete $activeNow
    Assert-True ($r.Status -eq 400 -and $r.Json.code -eq "active") "the active environment must not be deletable. $($r.Content)"
    $r = & $delete "no-such-env"
    Assert-True ($r.Status -eq 400) "deleting a missing environment must be 400."
    $r = & $delete "test-env"
    Assert-True ($r.Status -eq 200 -and $r.Json.ok) "delete must succeed. $($r.Content)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $ws "profiles/test-env"))) "the folder must be gone."
    Assert-True (@(Get-ChildItem -LiteralPath (Join-Path $ws "profiles") -Directory -Force | Where-Object { $_.Name.StartsWith(".removing") }).Count -eq 0) "no leftover folder after delete."
    Assert-True (Test-SameHashes $before (Get-Hashes)) "create + delete must leave config/ as before."

    # Last environment: a workspace with a single profile.
    $single = New-Workspace "single"
    foreach ($d in Get-ChildItem -LiteralPath (Join-Path $single "profiles") -Directory) {
        $id = (Get-Content -LiteralPath (Join-Path $single "daily-brief.config.json") -Raw | ConvertFrom-Json).profile.id
        if ($d.Name -ne $id) { Remove-Item -LiteralPath $d.FullName -Recurse -Force }
    }
    Write-Output "PASS: environments (timezone lookup, create, delete, guards)"

    # Failure after the change was applied: the change is undone.
    $undo = Start-TestServer $ws @("-IdleSeconds", "60", "-SkipRunWindowCheck") @{ DAILY_BRIEF_TEST_PROFILE_FAIL_AFTER_APPLY = "1" }
    Use-Server $undo
    $r = & $create "test-env" $newText @((Get-State).dirs)
    Assert-True ($r.Status -eq 500 -and $r.Json.code -eq "rolled_back") "a failed create must be undone. $($r.Content)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $ws "profiles/test-env"))) "an undone create leaves no folder."
    $other = @((Get-State).dirs | Where-Object { $_ -ne $activeNow })[0]
    $r = & $delete $other
    Assert-True ($r.Status -eq 500 -and $r.Json.code -eq "rolled_back") "a failed delete must be undone. $($r.Content)"
    Assert-True (Test-SameHashes $before (Get-Hashes)) "an undone delete restores the folder byte-for-byte."
    $null = Invoke-Api POST "/api/bye"
    Use-Server $main
    Write-Output "PASS: environment changes are undone when they fail after applying"

    # Single environment: the last one cannot be deleted (it is also active,
    # so the active guard answers first; both refuse).
    $s1 = Start-TestServer $single @("-IdleSeconds", "60", "-SkipRunWindowCheck")
    Use-Server $s1
    $only = @((Get-State).dirs)
    Assert-True ($only.Count -eq 1) "fixture: one environment."
    $r = & $delete $only[0]
    Assert-True ($r.Status -eq 400) "the last environment must not be deletable. $($r.Content)"
    $null = Invoke-Api POST "/api/bye"
    Use-Server $main

    # ---------------------------------------------------------------
    # Weather source test (Issue #62): fixed addresses only, read-only
    # ---------------------------------------------------------------
    $loc = @{ latitude = 34.63; longitude = 135.61 }
    $r = Invoke-Api POST "/api/weather-source-test" @{ location = $loc }
    Assert-True ($r.Status -eq 400) "a test without a source must be 400."
    foreach ($bad in @(
            @{ type = "tenki_forecast"; url = "https://evil.example/forecast/6/30/6200/27212/" },
            @{ type = "tenki_forecast"; url = "http://tenki.jp/forecast/6/30/6200/27212/" },
            @{ type = "tenki_warning"; url = "https://tenki.jp.evil.example/bousai/warn/6/30/2721200/" },
            @{ type = "tenki_forecast"; url = "https://tenki.jp/forecast/../../redirect?u=http://127.0.0.1/" },
            @{ type = "jma_warning"; office = "../x"; area = "2721200" },
            @{ type = "something_else"; url = "http://127.0.0.1:1/" })) {
        $r = Invoke-Api POST "/api/weather-source-test" @{ source = $bad; location = $loc }
        Assert-True ($r.Status -eq 200 -and $r.Json.result.request -eq "skip" -and $r.Json.result.state -eq "failed" -and -not $r.Json.result.url) "a source outside the fixed addresses must not be requested: $($bad | ConvertTo-Json -Compress). $($r.Content)"
    }
    $r = Invoke-Api POST "/api/weather-source-test" @{ source = @{ type = "open_meteo" }; location = @{} }
    Assert-True ($r.Json.result.request -eq "skip" -and $r.Json.result.detail -match '经纬度') "Open-Meteo without coordinates must not be requested."

    $seam = Join-Path $tempRoot "weather-seam"
    New-Item -ItemType Directory -Path $seam -Force | Out-Null
    $fx = Join-Path $PSScriptRoot "fixtures/weather-sources"
    Copy-Item -LiteralPath (Join-Path $fx "jma_r8_270000.json") -Destination (Join-Path $seam "jma_warning.body")
    Copy-Item -LiteralPath (Join-Path $fx "tenki_warning_active.html") -Destination (Join-Path $seam "tenki_warning.body")
    "503" | Set-Content -LiteralPath (Join-Path $seam "tenki_warning.status")
    $before = Get-Hashes
    $ws2 = Start-TestServer $ws @("-IdleSeconds", "60", "-SkipRunWindowCheck") @{ DAILY_BRIEF_TEST_WEATHER_SOURCES = $seam }
    Use-Server $ws2
    $r = Invoke-Api POST "/api/weather-source-test" @{ source = @{ type = "jma_warning"; office = "270000"; area = "2721200" }; location = $loc }
    Assert-True ($r.Status -eq 200 -and $r.Json.result.request -eq "ok" -and $r.Json.result.parse -eq "ok" -and $r.Json.result.summary -match '警報・注意報' -and $r.Json.result.data_time) "a JMA source must be fetched and summarized. $($r.Content)"
    Assert-True ($r.Json.result.url -eq "https://www.jma.go.jp/bosai/warning/data/r8/270000.json") "the JMA address is built from the office code."
    $r = Invoke-Api POST "/api/weather-source-test" @{ source = @{ type = "jma_warning"; office = "270000"; area = "2799999" }; location = $loc }
    Assert-True ($r.Json.result.state -eq "failed" -and $r.Json.result.detail -match '2799999') "a wrong area code must be reported as failed."
    $r = Invoke-Api POST "/api/weather-source-test" @{ source = @{ type = "tenki_warning"; url = "https://tenki.jp/bousai/warn/6/30/2721200/" }; location = $loc }
    Assert-True ($r.Json.result.state -eq "unconfirmed" -and $r.Json.result.request -eq "fail") "HTTP 503 must be unconfirmed, not failed."
    $r = Invoke-Api POST "/api/weather-source-test" @{ source = @{ type = "tenki_forecast"; url = "https://tenki.jp/forecast/6/30/6200/27212/" }; location = $loc }
    Assert-True ($r.Json.result.state -eq "unconfirmed" -and $r.Json.result.detail -match '请求失败') "a network failure must be unconfirmed."
    Assert-True (Test-SameHashes $before (Get-Hashes)) "testing sources must not change config/."
    Assert-True (@(Get-Content -LiteralPath (Join-Path $seam "requests.log")).Count -eq 4) "exactly the four valid sources were requested."
    $null = Invoke-Api POST "/api/bye"
    Use-Server $main
    Write-Output "PASS: weather source test (fixed addresses, no free-form URL, states, read-only)"

    # Issue #66: air-quality stations and yellow-sand pages through the same button.
    # The server's "today" is the validator time zone's (Tokyo); the station clock is pinned to 08:20 of it.
    $today = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::UtcNow, "Tokyo Standard Time").Date
    $adSeam = Join-Path $tempRoot "air-dust-seam"
    New-Item -ItemType Directory -Path $adSeam -Force | Out-Null
    $csv = @('年,月,日,時,PM2.5') + @(3..8 | ForEach-Object { "{0},{1},{2},{3:D2},10" -f $today.Year, $today.Month, $today.Day, $_ })
    [IO.File]::WriteAllText((Join-Path $adSeam "soramame.body"), ($csv -join "`r`n"), $utf8NoBom)
    $tomorrow = $today.AddDays(1)
    $cell = { param($n) "<td><img src=`"/images/icon/yellow-sand/icon-$n.png`" alt=`"x`"></td>" }
    [IO.File]::WriteAllText((Join-Path $adSeam "tenki_yellow_sand.body"), "<table class=`"yellow-sand-info-table`"><tr><th></th><th>$($today.Month)月$($today.Day)日</th><th>$($tomorrow.Month)月$($tomorrow.Day)日</th></tr><tr><th>大阪府(大阪)</th>$(& $cell 1)$(& $cell 3)</tr></table>", $utf8NoBom)
    $before = Get-Hashes
    $ws3 = Start-TestServer $ws @("-IdleSeconds", "60", "-SkipRunWindowCheck") @{ DAILY_BRIEF_TEST_WEATHER_SOURCES = $adSeam; DAILY_BRIEF_TEST_NOW = ($today.ToString("yyyy-MM-dd") + "T08:20:00+09:00") }
    Use-Server $ws3
    $r = Invoke-Api POST "/api/weather-source-test" @{ source = @{ type = "soramame"; station = "27212010"; name = "八尾站" }; location = $loc }
    Assert-True ($r.Status -eq 200 -and $r.Json.result.state -eq "ok" -and $r.Json.result.summary -match '八尾站截至 8 时' -and $r.Json.result.url -match 'NoudoTime/27212010/7day\.csv$') "a station must be fetched with the brief's own estimate. $($r.Content)"
    $r = Invoke-Api POST "/api/weather-source-test" @{ source = @{ type = "soramame"; station = "abc" }; location = $loc }
    Assert-True ($r.Json.result.state -eq "failed" -and $r.Json.result.request -eq "skip") "a malformed station code must not be requested. $($r.Content)"
    $r = Invoke-Api POST "/api/weather-source-test" @{ source = @{ type = "tenki_yellow_sand"; url = "https://tenki.jp/yellow-sand/6/30/" }; location = $loc }
    Assert-True ($r.Json.result.state -eq "ok" -and $r.Json.result.summary -match '明天较多') "a yellow-sand page must be read and summarized. $($r.Content)"
    $r = Invoke-Api POST "/api/weather-source-test" @{ source = @{ type = "tenki_yellow_sand"; url = "https://evil.example/yellow-sand/6/30/" }; location = $loc }
    Assert-True ($r.Json.result.state -eq "failed" -and $r.Json.result.request -eq "skip") "a yellow-sand page off tenki.jp must not be requested. $($r.Content)"
    Assert-True (@(Get-Content -LiteralPath (Join-Path $adSeam "requests.log")).Count -eq 2) "only the two valid air / dust sources were requested."
    Assert-True (Test-SameHashes $before (Get-Hashes)) "testing air / dust sources must not change config/."
    $null = Invoke-Api POST "/api/bye"
    Use-Server $main
    Write-Output "PASS: air-quality station and yellow-sand page test (same code as the brief, read-only)"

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
    Assert-True ($r.Status -eq 200 -and $r.Json.ok -and $r.Json.config.status -eq "error" -and -not $r.Json.Contains("backups")) "health must report the drift as error (no backup listing). $($r.Content)"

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
    # Source availability (Issue #62): stored results are read, never
    # written; "立即检查" stores nothing.
    # ---------------------------------------------------------------
    $dataRoot = Join-Path $tempRoot "data-root"
    New-Item -ItemType Directory -Path (Join-Path $dataRoot "status") -Force | Out-Null
    $rtFile = Join-Path $tempRoot "src-runtime.local.json"
    [IO.File]::WriteAllText($rtFile, (ConvertTo-Json @{ schema_version = 1; machine_id = "test"; data_root = $dataRoot; config_root = (New-TestConfigRoot "$dataRoot-config"); tools = @{ email_command = $null } }), $utf8NoBom)
    $newsSeam = Join-Path $tempRoot "news-seam"
    New-Item -ItemType Directory -Path $newsSeam -Force | Out-Null
    # The feed's newest item is 3 hours old at test time: fresh under the 24-hour rule
    # whenever the test runs (a fixed date turned this check stale a day later).
    $bbcPub = [DateTime]::UtcNow.AddHours(-3)
    $bbcPub = [DateTime]::new($bbcPub.Year, $bbcPub.Month, $bbcPub.Day, $bbcPub.Hour, $bbcPub.Minute, $bbcPub.Second, [DateTimeKind]::Utc)
    $bbcIso = $bbcPub.ToString("yyyy-MM-ddTHH:mm:ssZ", [cultureinfo]::InvariantCulture)
    [IO.File]::WriteAllText((Join-Path $newsSeam "bbc.body"), "<?xml version=`"1.0`"?><rss version=`"2.0`"><channel><item><title>a</title><pubDate>$($bbcPub.ToString('r', [cultureinfo]::InvariantCulture))</pubDate></item></channel></rss>", $utf8NoBom)
    $wxSeam = Join-Path $tempRoot "weather-seam-check"
    New-Item -ItemType Directory -Path $wxSeam -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot "fixtures/weather-sources/jma_r8_270000.json") -Destination (Join-Path $wxSeam "jma_warning.body")
    $srcSrv = Start-TestServer $healthWs @("-IdleSeconds", "60") @{ DAILY_BRIEF_RUNTIME_CONFIG = $rtFile; DAILY_BRIEF_TEST_NEWS_SOURCES = $newsSeam; DAILY_BRIEF_TEST_WEATHER_SOURCES = $wxSeam }
    Use-Server $srcSrv
    $r = Invoke-Api GET "/api/source-health"
    Assert-True ($r.Status -eq 200 -and $r.Json.available -eq $false -and $r.Json.message -match '还没有记录') "no stored results yet must say so. $($r.Content)"
    $healthFile = Join-Path $dataRoot "status/source-health.json"
    $stored = @{
        "news:bbc" = @{ kind = "news"; name = "BBC"; state = "ok"; last_checked = "2026-11-09T04:00:00Z"; data_time = "2026-11-09T03:00:00Z"; detail = "" }
        "jma_warning:270000/2721200" = @{ state = "failed"; last_checked = "2026-11-09T04:00:00Z"; detail = "请求失败：HTTP 404"; degraded_until = "2026-11-10T04:00:00Z" }
    }
    [IO.File]::WriteAllText($healthFile, (ConvertTo-Json $stored -Depth 5), $utf8NoBom)
    $storedHash = (Get-FileHash -LiteralPath $healthFile).Hash
    $r = Invoke-Api GET "/api/source-health"
    $news = @($r.Json.entries | Where-Object { $_.kind -eq "news" })
    $weather = @($r.Json.entries | Where-Object { $_.kind -eq "weather" })
    Assert-True ($r.Json.available -and $news.Count -eq 1 -and $news[0].name -eq "BBC" -and (Get-Iso $news[0].data_time) -eq "2026-11-09T03:00:00Z") "stored news results must be listed with their times. $($r.Content)"
    Assert-True ($weather.Count -eq 1 -and $weather[0].state -eq "failed" -and (Get-Iso $weather[0].degraded_until) -eq "2026-11-10T04:00:00Z") "stored weather results must be listed. $($r.Content)"
    $r = Invoke-Api POST "/api/source-health/check"
    $bbc = @($r.Json.sources | Where-Object { $_.name -eq "BBC" })[0]
    $reuters = @($r.Json.sources | Where-Object { $_.name -eq "Reuters" })[0]
    Assert-True ($r.Status -eq 200 -and $bbc.state -eq "ok" -and (Get-Iso $bbc.data_time) -eq $bbcIso -and $reuters.state -eq "not_checked") "check now must run the checker on this config/ (Reuters refuses bots and is not checked). $($r.Content)"
    Assert-True ((Get-FileHash -LiteralPath $healthFile).Hash -eq $storedHash) "check now must not write the stored results."
    Assert-True (@($r.Json.sources | Where-Object { $_.name -ceq "新华社" }).Count -eq 1) "Chinese source names must come back intact. $($r.Content)"
    $activeCfg = Get-Content -LiteralPath (Join-Path $healthWs "daily-brief.config.json") -Raw | ConvertFrom-Json
    $expectedWx = @($activeCfg.weather.locations | ForEach-Object { @($_.forecast_sources) + @($_.warning_sources) + @($_.air_sources) + @($_.dust_sources) } | Where-Object { $_ }).Count
    $wx = @($r.Json.sources | Where-Object { $_.kind -eq "weather" })
    $jma = @($wx | Where-Object { $_.name -match "JMA" })
    Assert-True ($expectedWx -gt 0 -and $wx.Count -eq $expectedWx) "check now must include every fixed weather source of the current environment ($expectedWx). $($r.Content)"
    # Issue #66: stations and yellow-sand pages are checked too (really requested, not just named).
    $nAir = @($activeCfg.weather.locations | ForEach-Object { @($_.air_sources) } | Where-Object { $_ }).Count
    $nDust = @($activeCfg.weather.locations | ForEach-Object { @($_.dust_sources) } | Where-Object { $_ }).Count
    $wxLog = @(Get-Content -LiteralPath (Join-Path $wxSeam "requests.log"))
    Assert-True ($nAir -ge 1 -and $nDust -ge 1 -and @($wx | Where-Object { $_.name -match "そらまめ" }).Count -eq $nAir -and @($wx | Where-Object { $_.name -match "黄砂" }).Count -eq $nDust) "check now must list every station and yellow-sand page. $($r.Content)"
    $firstAir = @($activeCfg.weather.locations | ForEach-Object { @($_.air_sources) } | Where-Object { $_ })[0]
    Assert-True (@($wx | Where-Object { $_.name -match "そらまめ" -and $_.name -match [regex]::Escape($firstAir.station) }).Count -eq 1 -and @($wx | Where-Object { $_.name -match "黄砂 yellow-sand/\d+/\d+/" }).Count -eq $nDust) "each station / page is named by its code / area. $($r.Content)"
    Assert-True (@($wxLog -match '^soramame ').Count -ge $nAir -and @($wxLog -match '^tenki_yellow_sand ').Count -eq $nDust) "check now must request every station and yellow-sand page: $($wxLog -join ' | ')"
    Assert-True ($jma.Count -ge 1 -and $jma[0].state -eq "ok" -and $jma[0].detail -match "警報・注意報") "a weather source answered by the seam must be ok with its summary. $($r.Content)"
    Assert-True (@($wx | Where-Object { $_.name -match "tenki" -and $_.state -eq "unconfirmed" }).Count -ge 1) "an unreachable weather source must be unconfirmed."
    Assert-True ([IO.File]::ReadAllText($server) -match "-OutFile") "the server must read the check result from a UTF-8 file, not console output."
    $srcSrv.Proc.Kill()
    Use-Server $main
    Write-Output "PASS: source availability (stored results read-only, check now stores nothing)"

    # ---------------------------------------------------------------
    # Run window 08:00-08:30 in the active profile's timezone, the 08:30
    # minute included (the 08:30 recovery job reads config when it starts).
    # ---------------------------------------------------------------
    $jpWs = New-Workspace "window-jp"
    $cnWs = New-Workspace "window-cn"
    $sw = & pwsh -NoProfile -File (Join-Path $repoRoot "scripts/switch-profile.ps1") -Profile test-shanghai -ConfigRoot $cnWs -ProfileRoot (Join-Path $cnWs "profiles") 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "test setup: switch scratch copy to test-shanghai. $($sw -join ' ')"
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
            $r = Invoke-Api POST "/api/switch-profile" @{ profile = "test-osaka"; base = (Get-Base $st) }
            Assert-True ($r.Status -eq 423) "$($c.label): switch must be 423. $($r.Content)"
            $r = Invoke-Api POST "/api/profile/delete" @{ id = "test-shanghai"; base = (Get-Base $st); dirs = @($st.dirs) }
            Assert-True ($r.Status -eq 423) "$($c.label): deleting an environment must be 423. $($r.Content)"
            $r = Invoke-Api POST "/api/profile/create" @{ id = "x-env"; files = @{ "daily-brief.config.json" = "{}" }; base = (Get-Base $st); dirs = @($st.dirs) }
            Assert-True ($r.Status -eq 423) "$($c.label): creating an environment must be 423. $($r.Content)"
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

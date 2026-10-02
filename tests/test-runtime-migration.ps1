param(
    [switch]$KeepTemp
)

# Machine runtime authority + migration tests (Issue #37 Phase A).
#
# Real failure modes covered:
#   - the authority must not depend on which process initialized it: a copy
#     that Windows kept private to a packaged (MSIX) app is detected, explained
#     and never read as the runtime config;
#   - resolution order: DAILY_BRIEF_RUNTIME_CONFIG > <home>/.daily-brief > fail
#     closed (no fallback to %APPDATA%, no guessing, no directory creation);
#   - migration copies only when the target is absent and all legacy copies
#     agree, never overwrites, never deletes, is idempotent, and fails closed
#     on conflicts / invalid copies / a target that appears mid-way;
#   - init refuses to write into redirected folders from a packaged process,
#     refuses to start fresh when a legacy copy exists, and prints the
#     authority path it verified.
#
# Every child process gets DAILY_BRIEF_TEST_ROOTS (simulated home / AppData /
# LocalAppData, optional simulated package identity) and no
# DAILY_BRIEF_RUNTIME_CONFIG unless a case sets it. Nothing outside the temp
# directory is read or written.

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$scriptsDir = Join-Path $repoRoot "scripts"
$resolveScript = Join-Path $scriptsDir "resolve-runtime.ps1"
$initScript = Join-Path $scriptsDir "init-runtime.ps1"
$migrateScript = Join-Path $scriptsDir "migrate-runtime.ps1"
$pwshPath = (Get-Process -Id $PID).Path
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) "daily-brief-migration-test-$PID"
if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force }
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
$previousEnv = $env:DAILY_BRIEF_RUNTIME_CONFIG
$previousRoots = $env:DAILY_BRIEF_TEST_ROOTS

$failures = New-Object System.Collections.Generic.List[string]
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { $script:failures.Add($Message); Write-Output "  FAIL: $Message" }
}

function Invoke-Child {
    param([string]$Script, [string[]]$Arguments = @())
    $output = & $pwshPath -NoProfile -NonInteractive -File $Script @Arguments 2>&1
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = (@($output) -join "`n") }
}

function Get-Sha { param([string]$Path) return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

# A fresh simulated machine per case.
function New-Machine {
    param([string]$Name, [string]$Package = $null)
    $root = Join-Path $tempRoot $Name
    $m = [pscustomobject]@{
        Root         = $root
        UserHome     = Join-Path $root "home"
        AppData      = Join-Path $root "appdata\Roaming"
        LocalAppData = Join-Path $root "appdata\Local"
        Data         = Join-Path $root "data"
        RootsFile    = Join-Path $root "roots.json"
    }
    foreach ($d in @($m.UserHome, $m.AppData, $m.LocalAppData, $m.Data)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    $roots = [ordered]@{ user_home = $m.UserHome; app_data = $m.AppData; local_app_data = $m.LocalAppData }
    if ($Package) { $roots.package_full_name = $Package }
    [System.IO.File]::WriteAllText($m.RootsFile, ($roots | ConvertTo-Json), $utf8NoBom)
    $m | Add-Member -NotePropertyName Authority -NotePropertyValue (Join-Path (Join-Path $m.UserHome ".daily-brief") "runtime.local.json")
    $m | Add-Member -NotePropertyName Legacy -NotePropertyValue (Join-Path (Join-Path $m.AppData "daily-brief") "runtime.local.json")
    $env:DAILY_BRIEF_TEST_ROOTS = $m.RootsFile
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $null
    return $m
}

function Get-PackagePrivatePath { param($Machine, [string]$Package) return [System.IO.Path]::Combine($Machine.LocalAppData, "Packages", $Package, "LocalCache", "Roaming", "daily-brief", "runtime.local.json") }

function Write-Runtime {
    param([string]$Path, [string]$DataRoot, [string]$MachineId = "box", [string]$UpdatedAt = "2026-09-30T10:00:00+09:00")
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $obj = [ordered]@{ schema_version = 1; machine_id = $MachineId; data_root = $DataRoot; tools = [ordered]@{ email_command = $null }; created_at = "2026-09-30T10:00:00+09:00"; updated_at = $UpdatedAt }
    [System.IO.File]::WriteAllText($Path, ($obj | ConvertTo-Json -Depth 5), $utf8NoBom)
}

try {
    Write-Output "[Case 1] no runtime config anywhere: fail closed, point to init, create nothing"
    $m = New-Machine "c1"
    $r = Invoke-Child $resolveScript @("-Stage", "writer")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match '^RUNTIME_CONFIG_ERROR' -and $r.Text -match 'init-runtime\.ps1') "Case 1: missing config must fail closed with the init hint. $($r.Text)"
    Assert-True ($r.Text -match [regex]::Escape($m.Authority)) "Case 1: the error must name the authority path under the user home"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $m.UserHome ".daily-brief"))) "Case 1: the resolver must not create the authority directory"
    $r = Invoke-Child $migrateScript
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'MIGRATION_STATE: nothing_to_migrate') "Case 1: migrate with nothing anywhere must report nothing_to_migrate"

    Write-Output "[Case 2] authority only: resolves from <home>/.daily-brief"
    $m = New-Machine "c2"
    Write-Runtime $m.Authority $m.Data
    $r = Invoke-Child $resolveScript
    $j = if ($r.ExitCode -eq 0) { $r.Text | ConvertFrom-Json } else { $null }
    Assert-True ($null -ne $j -and $j.local_config.path -eq $m.Authority -and $j.local_config.source -eq 'default:user-home') "Case 2: authority must resolve. $($r.Text)"
    $r = Invoke-Child $migrateScript
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'MIGRATION_STATE: no_legacy') "Case 2: migrate must report no_legacy"

    Write-Output "[Case 3] invalid authority fails closed (no fallback to a valid legacy copy)"
    $m = New-Machine "c3"
    New-Item -ItemType Directory -Path (Split-Path -Parent $m.Authority) -Force | Out-Null
    [System.IO.File]::WriteAllText($m.Authority, "{ not json", $utf8NoBom)
    Write-Runtime $m.Legacy $m.Data
    $r = Invoke-Child $resolveScript
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'not valid JSON') "Case 3: invalid authority must fail closed even with a valid legacy copy"
    $r = Invoke-Child $migrateScript @("-Apply")
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'MIGRATION_STATE: target_invalid') "Case 3: migrate must refuse to touch an unreadable target"
    Assert-True ((Get-Content -LiteralPath $m.Authority -Raw) -eq "{ not json") "Case 3: the unreadable target must not be overwritten"

    Write-Output "[Case 3b] authority parses but does not validate (data_root gone): target_invalid, never no_legacy / already_migrated"
    $m = New-Machine "c3b"
    $gone = Join-Path $m.Root "vanished"
    Write-Runtime $m.Authority $gone
    $authSha = Get-Sha $m.Authority
    $r = Invoke-Child $migrateScript @("-Apply")
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'MIGRATION_STATE: target_invalid' -and $r.Text -match 'data_root does not exist') "Case 3b: a semantically invalid authority without legacy must be target_invalid, not no_legacy. $($r.Text)"
    Write-Runtime $m.Legacy $gone
    $legacySha = Get-Sha $m.Legacy
    $j = (Invoke-Child $migrateScript @("-Apply", "-Json")).Text | ConvertFrom-Json
    Assert-True ($j.state -eq 'target_invalid' -and $j.target.state -eq 'present-invalid' -and $j.target.error -match 'data_root does not exist') "Case 3b: a legacy copy with the same settings must not turn an invalid authority into already_migrated. $($j | ConvertTo-Json -Depth 5 -Compress)"
    Assert-True ($j.legacy[0].matches_target -eq $true) "Case 3b: fixture must really have matching fingerprints"
    Assert-True ((Get-Sha $m.Authority) -eq $authSha -and (Get-Sha $m.Legacy) -eq $legacySha) "Case 3b: neither the authority nor the legacy copy may change"
    Assert-True (-not (Test-Path -LiteralPath $gone)) "Case 3b: no substitute data_root may be created"

    Write-Output "[Case 4] legacy %APPDATA% copy only: explained, not read; dry run; apply; idempotent"
    $m = New-Machine "c4"
    Write-Runtime $m.Legacy $m.Data -MachineId "legacy-box"
    $legacySha = Get-Sha $m.Legacy
    $r = Invoke-Child $resolveScript
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'location used before Issue #37' -and $r.Text -match 'migrate-runtime\.ps1' -and $r.Text -match [regex]::Escape($m.Legacy)) "Case 4: resolver must name the legacy file and the migration command, not read it. $($r.Text)"
    $r = Invoke-Child $migrateScript
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'MIGRATION_STATE: ready' -and $r.Text -match 'Dry run') "Case 4: default migrate must be a dry run reporting ready. $($r.Text)"
    Assert-True (-not (Test-Path -LiteralPath $m.Authority)) "Case 4: dry run must not write the authority"
    $r = Invoke-Child $migrateScript @("-Apply")
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'MIGRATION_STATE: migrated' -and $r.Text -match 'verify: resolver OK') "Case 4: apply must migrate and verify with the resolver. $($r.Text)"
    Assert-True ((Test-Path -LiteralPath $m.Authority) -and (Get-Sha $m.Authority) -eq $legacySha) "Case 4: the authority must be a byte-for-byte copy"
    Assert-True ((Test-Path -LiteralPath $m.Legacy) -and (Get-Sha $m.Legacy) -eq $legacySha) "Case 4: the legacy file must be kept unchanged"
    $r = Invoke-Child $resolveScript
    Assert-True ($r.ExitCode -eq 0 -and ($r.Text | ConvertFrom-Json).machine_id -eq 'legacy-box') "Case 4: after migration the resolver must succeed"
    $stamp = (Get-Item -LiteralPath $m.Authority).LastWriteTimeUtc
    $r = Invoke-Child $migrateScript @("-Apply")
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'MIGRATION_STATE: already_migrated') "Case 4: a second apply must report already_migrated. $($r.Text)"
    Assert-True ((Get-Sha $m.Authority) -eq $legacySha -and (Get-Item -LiteralPath $m.Authority).LastWriteTimeUtc -eq $stamp) "Case 4: a second apply must not rewrite the authority"
    $j = (Invoke-Child $migrateScript @("-Json")).Text | ConvertFrom-Json
    Assert-True ($j.schema -eq 'daily-brief/runtime-migration@1' -and $j.state -eq 'already_migrated' -and $j.legacy[0].matches_target -eq $true) "Case 4: -Json must expose the structured plan"

    Write-Output "[Case 5] packaged-app private copy only (the MSIX incident): detected and migrated"
    $m = New-Machine "c5"
    $pkg = "ExampleAgent_1.0.0.0_x64__abcdefghijk"
    $private = Get-PackagePrivatePath $m $pkg
    Write-Runtime $private $m.Data -MachineId "msix-box"
    $r = Invoke-Child $resolveScript
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'private to packaged app' -and $r.Text -match [regex]::Escape($pkg)) "Case 5: resolver must explain the private copy. $($r.Text)"
    $r = Invoke-Child $migrateScript @("-Apply")
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'MIGRATION_STATE: migrated' -and $r.Text -match 'private to packaged app') "Case 5: the private copy must migrate to the authority. $($r.Text)"
    Assert-True ((Get-Sha $m.Authority) -eq (Get-Sha $private)) "Case 5: the authority must equal the private copy"

    Write-Output "[Case 6] authority + legacy with the same settings (timestamps differ): already_migrated"
    $m = New-Machine "c6"
    Write-Runtime $m.Authority $m.Data -UpdatedAt "2026-10-01T09:00:00+09:00"
    Write-Runtime $m.Legacy $m.Data -UpdatedAt "2026-09-30T09:00:00+09:00"
    $r = Invoke-Child $migrateScript @("-Apply")
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'MIGRATION_STATE: already_migrated' -and $r.Text -match 'same settings as target') "Case 6: equal settings must be already_migrated. $($r.Text)"

    Write-Output "[Case 7] authority + legacy with different settings: conflict, fail closed, nothing changes"
    $m = New-Machine "c7"
    $otherData = Join-Path $m.Root "other-data"
    New-Item -ItemType Directory -Path $otherData -Force | Out-Null
    Write-Runtime $m.Authority $m.Data -MachineId "new"
    Write-Runtime $m.Legacy $otherData -MachineId "old"
    $a = Get-Sha $m.Authority; $l = Get-Sha $m.Legacy
    $r = Invoke-Child $migrateScript @("-Apply")
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'MIGRATION_STATE: conflict' -and $r.Text -match 'DIFFERENT settings') "Case 7: differing copies must be a conflict. $($r.Text)"
    Assert-True ((Get-Sha $m.Authority) -eq $a -and (Get-Sha $m.Legacy) -eq $l) "Case 7: a conflict must change neither file"
    $r = Invoke-Child $resolveScript
    Assert-True ($r.ExitCode -eq 0 -and ($r.Text | ConvertFrom-Json).machine_id -eq 'new') "Case 7: the authority stays authoritative while the conflict is unresolved"

    Write-Output "[Case 8] two legacy copies that disagree, no authority: conflict, nothing written"
    $m = New-Machine "c8"
    Write-Runtime $m.Legacy $m.Data -MachineId "roaming"
    Write-Runtime (Get-PackagePrivatePath $m "SomeApp_1.0.0.0_x64__zzzzzzzzzzzzz") $m.Data -MachineId "private"
    $r = Invoke-Child $migrateScript @("-Apply")
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'MIGRATION_STATE: conflict') "Case 8: disagreeing legacy copies must be a conflict. $($r.Text)"
    Assert-True (-not (Test-Path -LiteralPath $m.Authority)) "Case 8: no authority may be written on conflict"

    Write-Output "[Case 9] two legacy copies that agree (real machine pattern): migrated from the %APPDATA% copy"
    $m = New-Machine "c9"
    Write-Runtime $m.Legacy $m.Data
    Copy-Item -LiteralPath $m.Legacy -Destination (New-Item -ItemType Directory -Force -Path (Split-Path -Parent (Get-PackagePrivatePath $m "SomeApp_1.0.0.0_x64__zzzzzzzzzzzzz"))).FullName
    $j = (Invoke-Child $migrateScript @("-Apply", "-Json")).Text | ConvertFrom-Json
    Assert-True ($j.state -eq 'migrated' -and $j.source -eq $m.Legacy -and @($j.legacy).Count -eq 2) "Case 9: agreeing copies must migrate, preferring the %APPDATA% copy"

    Write-Output "[Case 10] invalid legacy copy (data_root gone): legacy_invalid, nothing written"
    $m = New-Machine "c10"
    Write-Runtime $m.Legacy (Join-Path $m.Root "vanished")
    $r = Invoke-Child $migrateScript @("-Apply")
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'MIGRATION_STATE: legacy_invalid' -and $r.Text -match 'data_root does not exist') "Case 10: an invalid legacy copy must not be migrated. $($r.Text)"
    Assert-True (-not (Test-Path -LiteralPath $m.Authority) -and -not (Test-Path -LiteralPath (Join-Path $m.Root "vanished"))) "Case 10: no authority and no substitute data_root may be created"

    Write-Output "[Case 11] target appears after the plan: not overwritten"
    $m = New-Machine "c11"
    Write-Runtime $m.Legacy $m.Data -MachineId "legacy"
    $probe = @"
`$ErrorActionPreference = 'Stop'
. '$(Join-Path $scriptsDir 'lib\runtime-paths.ps1')'
. '$(Join-Path $scriptsDir 'lib\machine-context.ps1')'
. '$(Join-Path $scriptsDir 'lib\runtime-migration.ps1')'
`$plan = Get-DailyBriefRuntimeMigrationPlan
New-Item -ItemType Directory -Force -Path (Split-Path -Parent `$plan.Target) | Out-Null
[System.IO.File]::WriteAllText(`$plan.Target, 'someone else', [System.Text.UTF8Encoding]::new(`$false))
`$res = Invoke-DailyBriefRuntimeMigration -Plan `$plan
"PLAN=`$(`$plan.State) RESULT=`$(`$res.State)"
"@
    $probeFile = Join-Path $m.Root "race.ps1"
    [System.IO.File]::WriteAllText($probeFile, $probe, $utf8NoBom)
    $r = Invoke-Child $probeFile
    Assert-True ($r.Text -match 'PLAN=ready RESULT=target_exists') "Case 11: a target created after planning must win. $($r.Text)"
    Assert-True ((Get-Content -LiteralPath $m.Authority -Raw) -eq 'someone else') "Case 11: the late target must not be overwritten"
    Assert-True (@(Get-ChildItem -LiteralPath (Split-Path -Parent $m.Authority) -Filter '*.tmp' -Force).Count -eq 0) "Case 11: no temp file may be left behind"

    Write-Output "[Case 12] simulated packaged process: refuses redirected targets, allows the home authority"
    $m = New-Machine "c12" -Package "ExampleAgent_1.0.0.0_x64__abcdefghijk"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = Join-Path (Join-Path $m.AppData "daily-brief") "runtime.local.json"
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", $m.Data, "-NoEmail")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'refusing to write' -and $r.Text -match 'packaged app') "Case 12: init in a packaged process must refuse an AppData target. $($r.Text)"
    Assert-True (-not (Test-Path -LiteralPath $env:DAILY_BRIEF_RUNTIME_CONFIG)) "Case 12: nothing may be written into the redirected folder"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $null
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", $m.Data, "-NoEmail")
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'runtime\.local\.json: CREATED' -and $r.Text -match 'execution context:\s+packaged') "Case 12: init in a packaged process may write the home authority. $($r.Text)"
    Assert-True ($r.Text -match '\[PASS\] authority visibility' -and $r.Text -match 'outside the folders Windows redirects') "Case 12: init must report verified visibility for the home authority"
    Assert-True ($r.Text -match ('AUTHORITY_PATH: ' + [regex]::Escape($m.Authority))) "Case 12: init must print the authority path"

    Write-Output "[Case 13] init with a legacy copy and no authority: stops and points to migration"
    $m = New-Machine "c13"
    Write-Runtime $m.Legacy $m.Data
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", $m.Data, "-NoEmail")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'LEGACY_RUNTIME_FOUND' -and $r.Text -match 'migrate-runtime\.ps1') "Case 13: init must not silently start a second, diverging config. $($r.Text)"
    Assert-True (-not (Test-Path -LiteralPath $m.Authority)) "Case 13: nothing may be written"
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", $m.Data, "-NoEmail", "-IgnoreLegacy")
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'runtime\.local\.json: CREATED') "Case 13: -IgnoreLegacy must create a fresh authority"
    Assert-True (Test-Path -LiteralPath $m.Legacy) "Case 13: the legacy file must be kept"

    Write-Output "[Case 14] env override wins over an existing authority"
    $m = New-Machine "c14"
    Write-Runtime $m.Authority $m.Data -MachineId "authority"
    $override = Join-Path $m.Root "elsewhere\runtime.local.json"
    Write-Runtime $override $m.Data -MachineId "override"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $override
    $r = Invoke-Child $resolveScript
    $j = if ($r.ExitCode -eq 0) { $r.Text | ConvertFrom-Json } else { $null }
    Assert-True ($null -ne $j -and $j.machine_id -eq 'override' -and $j.local_config.authority -eq $m.Authority) "Case 14: the override must win and the authority must still be reported"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $null

    Write-Output "[Case 16] redirected view (real-machine finding): %APPDATA% copy that is really a packaged app's private file counts once"
    # On the reference machine an unpackaged process started by a packaged
    # app saw that app's private copy at the plain %APPDATA% path (same file).
    $m = New-Machine "c16"
    $pkg = "ExampleAgent_1.0.0.0_x64__abcdefghijk"
    $private = Get-PackagePrivatePath $m $pkg
    Write-Runtime $private $m.Data -MachineId "private"
    New-Item -ItemType Directory -Path (Split-Path -Parent $m.Legacy) -Force | Out-Null
    Copy-Item -LiteralPath $private -Destination $m.Legacy
    $roots = Get-Content -LiteralPath $env:DAILY_BRIEF_TEST_ROOTS -Raw | ConvertFrom-Json
    $roots | Add-Member -NotePropertyName redirects -NotePropertyValue ([pscustomobject]@{ $m.Legacy = $private })
    [System.IO.File]::WriteAllText($env:DAILY_BRIEF_TEST_ROOTS, ($roots | ConvertTo-Json -Depth 4), $utf8NoBom)
    $j = (Invoke-Child $migrateScript @("-Json")).Text | ConvertFrom-Json
    Assert-True (@($j.legacy).Count -eq 1 -and $j.legacy[0].kind -eq 'package-private' -and $j.legacy[0].path -eq $private -and @($j.legacy[0].seen_as) -contains $m.Legacy) "Case 16: the view and the private file must be one legacy entry. $($j | ConvertTo-Json -Depth 5 -Compress)"
    $r = Invoke-Child $resolveScript
    Assert-True ($r.Text -match "that app's processes see it as" -and $r.Text -match [regex]::Escape($m.Legacy)) "Case 16: the resolver must explain the view. $($r.Text)"

    Write-Output "[Case 17] a write that the OS redirects into private storage is rolled back and fails"
    $m = New-Machine "c17"
    $roots = Get-Content -LiteralPath $env:DAILY_BRIEF_TEST_ROOTS -Raw | ConvertFrom-Json
    $fakeFinal = Get-PackagePrivatePath $m "ExampleAgent_1.0.0.0_x64__abcdefghijk"
    $roots | Add-Member -NotePropertyName redirects -NotePropertyValue ([pscustomobject]@{ $m.Authority = $fakeFinal })
    [System.IO.File]::WriteAllText($env:DAILY_BRIEF_TEST_ROOTS, ($roots | ConvertTo-Json -Depth 4), $utf8NoBom)
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", $m.Data, "-NoEmail")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'VIRTUALIZED_WRITE' -and $r.Text -match 'removed again') "Case 17: a redirected write must fail as VIRTUALIZED_WRITE. $($r.Text)"
    Assert-True (-not (Test-Path -LiteralPath $m.Authority)) "Case 17: the redirected file must be removed, not left looking like success"
    Write-Runtime $m.Legacy $m.Data
    $r = Invoke-Child $migrateScript @("-Apply")
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'MIGRATION_STATE: failed' -and $r.Text -match 'removed again' -and -not (Test-Path -LiteralPath $m.Authority)) "Case 17: a redirected migration copy must be removed and reported failed. $($r.Text)"

    Write-Output "[Case 15] a broken test seam fails closed"
    $env:DAILY_BRIEF_TEST_ROOTS = "relative\roots.json"
    $r = Invoke-Child $resolveScript
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'DAILY_BRIEF_TEST_ROOTS') "Case 15: a relative DAILY_BRIEF_TEST_ROOTS must fail closed"
}
finally {
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $previousEnv
    $env:DAILY_BRIEF_TEST_ROOTS = $previousRoots
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) {
    Write-Output "$($failures.Count) runtime-migration assertion(s) failed."
    Write-Output "FAIL"
    exit 1
}
Write-Output "All runtime-migration tests PASS."
Write-Output "PASS"
exit 0

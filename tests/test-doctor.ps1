param(
    [switch]$KeepTemp
)

# Environment Doctor foundation tests (Issue #37 Phase A).
#
# Real failure modes covered:
#   - a fresh machine / a machine still on a pre-#37 location / a broken
#     runtime file are told apart (not_initialized / needs_migration /
#     invalid) with the right next step;
#   - "this process cannot see it" (packaged process, Agent-only capability)
#     is unknown, never error, and does not fail the exit code;
#   - optional capabilities (git, browser, legacy copies, agent tools) never
#     change overall;
#   - config/ inconsistency is an error the Doctor reports from validate-config;
#   - a runtime conflict between authority and legacy is surfaced without
#     breaking a working authority;
#   - the report is a stable data contract (daily-brief/doctor@1) and the
#     Doctor writes nothing.
#
# Child processes get DAILY_BRIEF_TEST_ROOTS (simulated home / AppData) and,
# where a case needs it, a restricted PATH. Nothing outside the temp
# directory is read or written except the repository config (read-only).

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$doctor = Join-Path $repoRoot "scripts\doctor.ps1"
$pwshPath = (Get-Process -Id $PID).Path
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) "daily-brief-doctor-test-$PID"
if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force }
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
$saved = @{ cfg = $env:DAILY_BRIEF_RUNTIME_CONFIG; roots = $env:DAILY_BRIEF_TEST_ROOTS; path = $env:PATH }

$failures = New-Object System.Collections.Generic.List[string]
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { $script:failures.Add($Message); Write-Output "  FAIL: $Message" }
}

function New-Machine {
    param([string]$Name, [string]$Package = $null)
    $root = Join-Path $tempRoot $Name
    $m = [pscustomobject]@{ Root = $root; UserHome = (Join-Path $root "home"); AppData = (Join-Path $root "Roaming"); LocalAppData = (Join-Path $root "Local"); Data = (Join-Path $root "data"); Mail = (Join-Path $root "mail.ps1") }
    foreach ($d in @($m.UserHome, $m.AppData, $m.LocalAppData, $m.Data)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    [System.IO.File]::WriteAllText($m.Mail, "exit 0", $utf8NoBom)
    $roots = [ordered]@{ user_home = $m.UserHome; app_data = $m.AppData; local_app_data = $m.LocalAppData }
    if ($Package) { $roots.package_full_name = $Package }
    $rf = Join-Path $root "roots.json"
    [System.IO.File]::WriteAllText($rf, ($roots | ConvertTo-Json), $utf8NoBom)
    $m | Add-Member -NotePropertyName Authority -NotePropertyValue (Join-Path (Join-Path $m.UserHome ".daily-brief") "runtime.local.json")
    $m | Add-Member -NotePropertyName Legacy -NotePropertyValue (Join-Path (Join-Path $m.AppData "daily-brief") "runtime.local.json")
    $env:DAILY_BRIEF_TEST_ROOTS = $rf
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $null
    return $m
}

function Write-Runtime {
    param([string]$Path, [string]$DataRoot, $Email = $null, [string]$MachineId = "box")
    New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
    $obj = [ordered]@{ schema_version = 1; machine_id = $MachineId; data_root = $DataRoot; tools = [ordered]@{ email_command = $Email } }
    [System.IO.File]::WriteAllText($Path, ($obj | ConvertTo-Json -Depth 5), $utf8NoBom)
}

function Invoke-Doctor {
    param([string[]]$Arguments = @())
    $out = & $pwshPath -NoProfile -NonInteractive -File $doctor -Json @Arguments 2>&1
    $code = $LASTEXITCODE
    $text = @($out) -join "`n"
    $report = $null
    try { $report = $text | ConvertFrom-Json } catch { }
    return [pscustomobject]@{ ExitCode = $code; Text = $text; Report = $report }
}

function Get-Check { param($Report, [string]$Id) return @($Report.checks | Where-Object { $_.id -eq $Id })[0] }

try {
    $validStatus = @('ok', 'attention', 'unknown', 'error')

    Write-Output "[Case 1] healthy simulated machine: structured report, runtime / data / email ok"
    $m = New-Machine "healthy"
    Write-Runtime $m.Authority $m.Data $m.Mail
    $before = @(Get-ChildItem -LiteralPath $m.Root -Recurse -Force | ForEach-Object FullName)
    $r = Invoke-Doctor
    Assert-True ($null -ne $r.Report) "Case 1: -Json must emit a JSON report. $($r.Text)"
    if ($r.Report) {
        Assert-True ($r.Report.schema -eq 'daily-brief/doctor@1') "Case 1: schema must be daily-brief/doctor@1"
        Assert-True ($r.ExitCode -eq 0 -and $r.Report.overall -ne 'error') "Case 1: a healthy machine must not be error (exit $($r.ExitCode), overall $($r.Report.overall))"
        foreach ($c in $r.Report.checks) {
            Assert-True ($c.status -in $validStatus -and $c.label -eq $r.Report.labels.($c.status) -and $c.id -and $c.title -and $null -ne $c.required) "Case 1: check '$($c.id)' must carry id/title/required/status/label"
        }
        foreach ($id in @('platform', 'execution_context', 'shell', 'runtime', 'data_root', 'config', 'profile', 'email', 'git', 'browser', 'legacy_runtime', 'scheduler', 'notification', 'web_search', 'agent_tools', 'skill_repo')) {
            Assert-True ($null -ne (Get-Check $r.Report $id)) "Case 1: report must contain check '$id'"
        }
        Assert-True ((Get-Check $r.Report 'runtime').status -eq 'ok' -and (Get-Check $r.Report 'runtime').facts.path -eq $m.Authority) "Case 1: runtime must be ok at the authority"
        Assert-True ((Get-Check $r.Report 'data_root').status -eq 'ok') "Case 1: data_root must be ok"
        Assert-True ((Get-Check $r.Report 'email').state -eq 'detected' -and (Get-Check $r.Report 'email').required -eq $true) "Case 1: email must be detected and required while auto-send is on"
        Assert-True ((Get-Check $r.Report 'execution_context').state -eq 'simulated') "Case 1: simulated roots must be flagged"
        Assert-True ((Get-Check $r.Report 'web_search').status -eq 'unknown' -and (Get-Check $r.Report 'web_search').required -eq $false) "Case 1: web search is an Agent capability: unknown, optional"
        Assert-True ((Get-Check $r.Report 'config').status -eq 'ok') "Case 1: repository config must validate"
    }
    $after = @(Get-ChildItem -LiteralPath $m.Root -Recurse -Force | ForEach-Object FullName)
    Assert-True ((Compare-Object $before $after) -eq $null) "Case 1: the Doctor must not create or delete anything"

    Write-Output "[Case 2] fresh machine: not_initialized error with the init command"
    $m = New-Machine "fresh"
    $r = Invoke-Doctor
    $rt = Get-Check $r.Report 'runtime'
    Assert-True ($r.ExitCode -eq 1 -and $r.Report.overall -eq 'error') "Case 2: an uninitialized machine is error (exit 1)"
    Assert-True ($rt.state -eq 'not_initialized' -and $rt.next_step -match 'init-runtime\.ps1') "Case 2: runtime must be not_initialized with the init step"
    Assert-True ((Get-Check $r.Report 'data_root').status -eq 'unknown' -and (Get-Check $r.Report 'email').status -eq 'unknown') "Case 2: dependent checks must be unknown, not error"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $m.UserHome ".daily-brief"))) "Case 2: the Doctor must not create the authority directory"

    Write-Output "[Case 3] pre-#37 machine: needs_migration with the migration command"
    $m = New-Machine "legacy"
    Write-Runtime $m.Legacy $m.Data $m.Mail
    $r = Invoke-Doctor
    $rt = Get-Check $r.Report 'runtime'
    Assert-True ($rt.status -eq 'error' -and $rt.state -eq 'needs_migration' -and $rt.next_step -match 'migrate-runtime\.ps1') "Case 3: runtime must say needs_migration"
    Assert-True ((Get-Check $r.Report 'legacy_runtime').state -eq 'ready') "Case 3: legacy_runtime must report the migration plan state"

    Write-Output "[Case 4] invalid runtime file: invalid error"
    $m = New-Machine "invalid"
    New-Item -ItemType Directory -Path (Split-Path -Parent $m.Authority) -Force | Out-Null
    [System.IO.File]::WriteAllText($m.Authority, "{ broken", $utf8NoBom)
    $r = Invoke-Doctor
    Assert-True ((Get-Check $r.Report 'runtime').state -eq 'invalid' -and $r.ExitCode -eq 1) "Case 4: a broken runtime file must be invalid / error"
    $m = New-Machine "invalid-semantic"
    Write-Runtime $m.Authority (Join-Path $m.Root "vanished") $m.Mail
    Write-Runtime $m.Legacy (Join-Path $m.Root "vanished") $m.Mail
    $r = Invoke-Doctor
    Assert-True ((Get-Check $r.Report 'legacy_runtime').state -eq 'target_invalid') "Case 4: an authority that parses but does not validate must not look already_migrated to legacy_runtime"

    Write-Output "[Case 5] packaged process that cannot see the runtime: unknown, not error"
    $m = New-Machine "packaged" -Package "ExampleAgent_1.0.0.0_x64__abcdefghijk"
    $r = Invoke-Doctor
    $rt = Get-Check $r.Report 'runtime'
    Assert-True ($rt.status -eq 'unknown' -and $rt.state -eq 'not_visible') "Case 5: invisible-from-packaged-process must be unknown/not_visible"
    Assert-True ($r.Report.overall -eq 'unknown' -and $r.ExitCode -eq 0) "Case 5: overall unknown must not fail the exit code"
    Assert-True ($r.Report.context.packaged -eq 'packaged') "Case 5: the report context must say packaged"

    Write-Output "[Case 6] email not configured while auto-send is on: attention, not error"
    $m = New-Machine "noemail"
    Write-Runtime $m.Authority $m.Data $null
    $r = Invoke-Doctor
    $em = Get-Check $r.Report 'email'
    Assert-True ($em.status -eq 'attention' -and $em.state -eq 'not_configured' -and $r.Report.overall -ne 'error') "Case 6: missing email tool is attention"

    Write-Output "[Case 7] optional capabilities missing (no git on PATH) never change overall"
    $m = New-Machine "nogit"
    Write-Runtime $m.Authority $m.Data $m.Mail
    $baseline = (Invoke-Doctor).Report.overall
    $env:PATH = (Split-Path -Parent $pwshPath) + [IO.Path]::PathSeparator + [Environment]::SystemDirectory
    $r = Invoke-Doctor
    $env:PATH = $saved.path
    Assert-True ((Get-Check $r.Report 'git').state -eq 'not_detected' -and (Get-Check $r.Report 'git').status -eq 'attention') "Case 7: missing git must be attention / not_detected"
    Assert-True ((Get-Check $r.Report 'skill_repo').status -eq 'unknown') "Case 7: repository state is unknown without git"
    Assert-True ($r.Report.overall -eq $baseline -and $r.ExitCode -eq 0) "Case 7: optional gaps must not change overall ($baseline -> $($r.Report.overall))"

    Write-Output "[Case 8] agent tools are facts: detected from a home dir, not_detected otherwise"
    New-Item -ItemType Directory -Path (Join-Path $m.UserHome ".codex") -Force | Out-Null
    $env:PATH = (Split-Path -Parent $pwshPath) + [IO.Path]::PathSeparator + [Environment]::SystemDirectory
    $r = Invoke-Doctor
    $env:PATH = $saved.path
    $tools = (Get-Check $r.Report 'agent_tools').facts.tools
    Assert-True (@($tools | Where-Object { $_.id -eq 'codex' -and $_.state -eq 'detected' -and ($_.evidence -join ' ') -match '\.codex' }).Count -eq 1) "Case 8: codex must be detected from ~/.codex"
    Assert-True (@($tools | Where-Object { $_.id -eq 'workbuddy' -and $_.state -eq 'not_detected' }).Count -eq 1) "Case 8: a tool without evidence must be not_detected"
    Assert-True ((Get-Check $r.Report 'agent_tools').required -eq $false -and (Get-Check $r.Report 'agent_tools').status -eq 'ok') "Case 8: agent tools are optional facts"

    Write-Output "[Case 9] authority + conflicting legacy copy: surfaced as attention, runtime still ok"
    $m = New-Machine "conflict"
    Write-Runtime $m.Authority $m.Data $m.Mail -MachineId "new"
    Write-Runtime $m.Legacy $m.Data $m.Mail -MachineId "old"
    $r = Invoke-Doctor
    Assert-True ((Get-Check $r.Report 'legacy_runtime').state -eq 'conflict' -and (Get-Check $r.Report 'legacy_runtime').status -eq 'attention') "Case 9: the conflict must be attention"
    Assert-True ((Get-Check $r.Report 'runtime').status -eq 'ok' -and $r.Report.overall -ne 'error') "Case 9: a working authority stays ok"

    Write-Output "[Case 10] config/ inconsistency: config error from validate-config"
    $m = New-Machine "badconfig"
    Write-Runtime $m.Authority $m.Data $m.Mail
    $cfg = Join-Path $m.Root "config"
    Copy-Item -LiteralPath (Join-Path $repoRoot "config") -Destination $cfg -Recurse
    $brief = Join-Path $cfg "daily-brief.config.json"
    $text = [System.IO.File]::ReadAllText($brief)
    $mutated = [regex]::Replace($text, '"dedupe_days":\s*7', '"dedupe_days": 9', 1)
    Assert-True ($mutated -ne $text) "Case 10: fixture mutation must take effect"
    [System.IO.File]::WriteAllText($brief, $mutated, $utf8NoBom)
    $r = Invoke-Doctor @("-ConfigRoot", $cfg)
    Assert-True ((Get-Check $r.Report 'config').status -eq 'error' -and $r.ExitCode -eq 1) "Case 10: drifted config must be error"
    Assert-True (((Get-Check $r.Report 'config').facts.issues -join ' ') -match 'canonical-snapshot-drift') "Case 10: the validator rule id must be in the facts"

    Write-Output "[Case 12] redirected AppData view is reported from evidence, not package identity"
    $m = New-Machine "view"
    Write-Runtime $m.Authority $m.Data $m.Mail
    $private = [System.IO.Path]::Combine($m.LocalAppData, "Packages", "ExampleAgent_1.0.0.0_x64__abcdefghijk", "LocalCache", "Roaming", "daily-brief", "runtime.local.json")
    Write-Runtime $private $m.Data $m.Mail
    New-Item -ItemType Directory -Path (Split-Path -Parent $m.Legacy) -Force | Out-Null
    Copy-Item -LiteralPath $private -Destination $m.Legacy
    $roots = Get-Content -LiteralPath $env:DAILY_BRIEF_TEST_ROOTS -Raw | ConvertFrom-Json
    $roots | Add-Member -NotePropertyName redirects -NotePropertyValue ([pscustomobject]@{ $m.Legacy = $private })
    [System.IO.File]::WriteAllText($env:DAILY_BRIEF_TEST_ROOTS, ($roots | ConvertTo-Json -Depth 4), $utf8NoBom)
    $r = Invoke-Doctor
    $ec = Get-Check $r.Report 'execution_context'
    Assert-True ($ec.state -eq 'redirected_appdata_view' -and $ec.status -eq 'attention' -and $r.Report.context.packaged -eq 'unpackaged') "Case 12: an unpackaged process with a redirected AppData view must be flagged from evidence"
    Assert-True ((Get-Check $r.Report 'runtime').status -eq 'ok' -and $r.ExitCode -eq 0) "Case 12: the home authority stays ok"

    Write-Output "[Case 11] -OutFile writes the report and refuses to overwrite"
    $m = New-Machine "outfile"
    Write-Runtime $m.Authority $m.Data $m.Mail
    $of = Join-Path $m.Root "doctor.json"
    $null = & $pwshPath -NoProfile -File $doctor -OutFile $of 2>&1
    Assert-True ((Test-Path -LiteralPath $of) -and ((Get-Content -LiteralPath $of -Raw | ConvertFrom-Json).schema -eq 'daily-brief/doctor@1')) "Case 11: -OutFile must contain the report"
    $null = & $pwshPath -NoProfile -File $doctor -OutFile $of 2>&1
    Assert-True ($LASTEXITCODE -eq 2) "Case 11: an existing -OutFile must be refused"
}
finally {
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $saved.cfg
    $env:DAILY_BRIEF_TEST_ROOTS = $saved.roots
    $env:PATH = $saved.path
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) {
    Write-Output "$($failures.Count) doctor assertion(s) failed."
    Write-Output "FAIL"
    exit 1
}
Write-Output "All doctor tests PASS."
Write-Output "PASS"
exit 0

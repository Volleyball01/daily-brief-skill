param(
    [switch]$KeepTemp
)

# Local runtime contract tests (Issue #37):
#   - scripts/resolve-runtime.ps1 / scripts/lib/runtime-paths.ps1
#   - scripts/init-runtime.ps1 (idempotent machine initialization)
#   - send-if-ready / recover fail closed without a runtime config
#   - test-no-machine-paths.ps1 detects a planted violation
#
# Every case runs in a child pwsh with DAILY_BRIEF_RUNTIME_CONFIG pointing at
# a temp file and DAILY_BRIEF_TEST_ROOTS replacing the user home / AppData,
# so the real user-level runtime.local.json is never read or touched.

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "lib/test-config.ps1")

$repoRoot = Split-Path -Parent $PSScriptRoot
$scriptsDir = Join-Path $repoRoot "scripts"
$resolveScript = Join-Path $scriptsDir "resolve-runtime.ps1"
$initScript = Join-Path $scriptsDir "init-runtime.ps1"
$sendIfReady = Join-Path $scriptsDir "send-if-ready.ps1"
$recoverScript = Join-Path $scriptsDir "recover-daily-brief.ps1"
$pwshPath = (Get-Process -Id $PID).Path
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) "daily-brief-runtime-test-$PID"
if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force }
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
$previousEnv = $env:DAILY_BRIEF_RUNTIME_CONFIG
$previousRoots = $env:DAILY_BRIEF_TEST_ROOTS
$simHome = Join-Path $tempRoot "home"
$simRootsFile = Join-Path $tempRoot "roots.json"
New-Item -ItemType Directory -Path $simHome -Force | Out-Null
[System.IO.File]::WriteAllText($simRootsFile, ([ordered]@{ user_home = $simHome; app_data = (Join-Path $tempRoot "appdata"); local_app_data = (Join-Path $tempRoot "localappdata") } | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))
$env:DAILY_BRIEF_TEST_ROOTS = $simRootsFile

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

function Write-RuntimeFile {
    param([string]$Path, [object]$Object)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($Path, ($Object | ConvertTo-Json -Depth 5), $utf8NoBom)
}

function New-ValidRuntime {
    param([string]$DataRoot, $Email)
    return [ordered]@{ schema_version = 1; machine_id = "test-box"; data_root = $DataRoot; config_root = $personalConfig; tools = [ordered]@{ email_command = $Email } }
}

try {
    $dataRoot = Join-Path $tempRoot "data"
    $personalConfig = New-TestConfigRoot (Join-Path $tempRoot "personal-config")
    New-Item -ItemType Directory -Path $dataRoot -Force | Out-Null
    $mailTool = Join-Path $tempRoot "mail-tool.ps1"
    [System.IO.File]::WriteAllText($mailTool, "exit 0", $utf8NoBom)
    $rtPath = Join-Path $tempRoot "cfg\runtime.local.json"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $rtPath

    Write-Output "[Case 1] missing runtime.local.json fails closed with init hint"
    $r = Invoke-Child $resolveScript @("-Stage", "writer")
    Assert-True ($r.ExitCode -eq 2) "Case 1: exit code must be 2, got $($r.ExitCode)"
    Assert-True ($r.Text -match '^RUNTIME_CONFIG_ERROR') "Case 1: output must start with RUNTIME_CONFIG_ERROR"
    Assert-True ($r.Text -match 'init-runtime\.ps1') "Case 1: error must point to init-runtime.ps1"

    Write-Output "[Case 2] valid config resolves; data dirs derive from data_root; skill_root self-discovered"
    Write-RuntimeFile $rtPath (New-ValidRuntime $dataRoot $mailTool)
    $r = Invoke-Child $resolveScript @("-Stage", "sender")
    Assert-True ($r.ExitCode -eq 0) "Case 2: exit code must be 0, got $($r.ExitCode): $($r.Text)"
    $j = $r.Text | ConvertFrom-Json
    $normData = [System.IO.Path]::GetFullPath($dataRoot).TrimEnd('\', '/')
    Assert-True ($j.skill_root -eq [System.IO.Path]::GetFullPath($repoRoot).TrimEnd('\', '/')) "Case 2: skill_root must be the repository root"
    Assert-True ($j.output.root -eq $normData) "Case 2: output.root must equal data_root"
    Assert-True ($j.status.root -eq (Join-Path $normData "status")) "Case 2: status.root must be <data_root>/status"
    Assert-True ($j.evidence.root -eq (Join-Path $normData "evidence")) "Case 2: evidence.root must be <data_root>/evidence"
    Assert-True ($j.knowledge.root -eq (Join-Path $normData "knowledge")) "Case 2: knowledge.root must be <data_root>/knowledge"
    Assert-True ($j.output.archive_root -eq (Join-Path $normData "archive")) "Case 2: archive_root must be <data_root>/archive"
    Assert-True ($j.validator.path -eq (Join-Path $scriptsDir "validate-daily-brief.ps1")) "Case 2: validator.path must be the skill's own validator"
    Assert-True ($j.send_if_ready.command -eq $sendIfReady) "Case 2: send_if_ready.command must be the skill's own script"
    Assert-True (-not ($j.PSObject.Properties.Name -contains 'reviewer')) "Case 2: unused reviewer checklist runtime contract must be absent"
    Assert-True ($j.email.command -eq $mailTool -and $j.email.available -eq $true) "Case 2: email.command must come from tools.email_command"
    Assert-True ($j.local_config.source -match 'DAILY_BRIEF_RUNTIME_CONFIG') "Case 2: local_config.source must report the env override"

    Write-Output "[Case 2b] absolute bootstrap from an external Agent working directory"
    $agentWorkspace = Join-Path $tempRoot "agent-workspace"
    New-Item -ItemType Directory -Path $agentWorkspace -Force | Out-Null
    Push-Location $agentWorkspace
    try { $external = Invoke-Child $resolveScript @("-Stage", "collector") }
    finally { Pop-Location }
    Assert-True ($external.ExitCode -eq 0) "Case 2b: external workspace resolves: $($external.Text)"
    $fromWorkspace = $external.Text | ConvertFrom-Json
    Assert-True ($fromWorkspace.skill_root -eq $j.skill_root) "Case 2b: working directory must not replace skill_root"
    Assert-True ($fromWorkspace.config.brief -eq (Join-Path $personalConfig "daily-brief.config.json")) "Case 2b: config comes from config_root"
    Assert-True ($fromWorkspace.status.update_script -eq (Join-Path $scriptsDir "update-daily-brief-status.ps1")) "Case 2b: status script stays in the skill"
    Assert-True ($fromWorkspace.output.root -eq $normData -and $fromWorkspace.email.command -eq $mailTool) "Case 2b: data/tool paths stay runtime-owned"
    Assert-True (@(Get-ChildItem -LiteralPath $agentWorkspace -Force).Count -eq 0) "Case 2b: resolving paths must not initialize workspace data"

    Write-Output "[Case 2c] execute the generated reminder readiness command from another workspace"
    if (Get-Command node -ErrorAction SilentlyContinue) {
        $handoffJs = Join-Path $repoRoot "scripts/settings/handoff.js"
        $extractCommand = 'const H=require(process.argv[1]); const text=H.scheduleSyncRequest({schedule:{},profile:{timezone:"UTC"}}); const m=text.match(/pwsh -NoProfile -File "<skill_root>\/scripts\/resolve-runtime\.ps1" -Stage reminder/); if(!m) process.exit(1); console.log(m[0]);'
        $generatedCommand = & node -e $extractCommand $handoffJs
        Assert-True ($LASTEXITCODE -eq 0) "Case 2c: handoff must contain a quoted skill-root readiness command"
        Push-Location $agentWorkspace
        try {
            $commandOutput = & $pwshPath -NoProfile -NonInteractive -Command ($generatedCommand.Replace('<skill_root>', $repoRoot)) 2>&1
            $commandExit = $LASTEXITCODE
        } finally { Pop-Location }
        Assert-True ($commandExit -eq 0) "Case 2c: generated readiness command executes outside the skill"
        $resolvedCommand = ($commandOutput -join "`n") | ConvertFrom-Json
        Assert-True ($resolvedCommand.skill_root -eq $j.skill_root -and $resolvedCommand.stage -eq 'reminder') "Case 2c: generated command selects the skill's reminder resolver"
        Assert-True ($resolvedCommand.output.root -eq $normData -and $resolvedCommand.email.command -eq $mailTool) "Case 2c: generated bootstrap command retains runtime data/tool authority"
    } else { Write-Output 'SKIP: generated handoff command extraction requires Node.js' }

    Write-Output "[Case 3] forbidden / unknown keys are rejected"
    foreach ($bad in @(
            @{ key = "skill_root"; value = $repoRoot },
            @{ key = "status_root"; value = $dataRoot },
            @{ key = "evidence_root"; value = $dataRoot },
            @{ key = "smtp_password"; value = "x" })) {
        $obj = New-ValidRuntime $dataRoot $mailTool
        $obj[$bad.key] = $bad.value
        Write-RuntimeFile $rtPath $obj
        $r = Invoke-Child $resolveScript
        Assert-True ($r.ExitCode -eq 2 -and $r.Text -match [regex]::Escape($bad.key)) "Case 3: key '$($bad.key)' must be rejected by name"
    }
    $obj = New-ValidRuntime $dataRoot $mailTool
    $obj["_comment"] = "comments are allowed"
    Write-RuntimeFile $rtPath $obj
    $r = Invoke-Child $resolveScript
    Assert-True ($r.ExitCode -eq 0) "Case 3: '_'-prefixed comment keys must be allowed"

    Write-Output "[Case 4] invalid data_root fails closed (missing / relative / placeholder / inside skill)"
    foreach ($badRoot in @((Join-Path $tempRoot "does-not-exist"), "relative\data", "<data_root>", (Join-Path $repoRoot "tests"))) {
        Write-RuntimeFile $rtPath (New-ValidRuntime $badRoot $mailTool)
        $r = Invoke-Child $resolveScript
        Assert-True ($r.ExitCode -eq 2 -and $r.Text -match '^RUNTIME_CONFIG_ERROR') "Case 4: data_root '$badRoot' must fail closed"
    }
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $tempRoot "does-not-exist"))) "Case 4: resolver must not create a missing data_root"

    Write-Output "[Case 5] stage-scoped email requirement"
    Write-RuntimeFile $rtPath (New-ValidRuntime $dataRoot $null)
    $r = Invoke-Child $resolveScript @("-Stage", "writer")
    Assert-True ($r.ExitCode -eq 0) "Case 5: writer stage must resolve without email"
    $j = $r.Text | ConvertFrom-Json
    Assert-True ($j.email.available -eq $false -and @($j.warnings).Count -ge 1) "Case 5: missing email must surface as a warning for non-sender stages"
    $r = Invoke-Child $resolveScript @("-Stage", "sender")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'requires the email tool') "Case 5: sender stage must fail without email"
    $r = Invoke-Child $resolveScript @("-Stage", "reminder")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'requires the email tool') "Case 5: recap reminder stage must fail without email (its only output is an email)"
    foreach ($recapStage in @("weekly", "monthly", "archive")) {
        $r = Invoke-Child $resolveScript @("-Stage", $recapStage)
        Assert-True ($r.ExitCode -eq 0) "Case 5: $recapStage stage must resolve without email"
    }
    Write-RuntimeFile $rtPath (New-ValidRuntime $dataRoot (Join-Path $tempRoot "missing-mail.ps1"))
    $r = Invoke-Child $resolveScript @("-Stage", "collector")
    Assert-True ($r.ExitCode -eq 0) "Case 5: collector must still resolve when the configured email tool is missing"
    $r = Invoke-Child $resolveScript @("-Stage", "sender")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'does not exist') "Case 5: sender must fail when the email tool file is missing"
    $r = Invoke-Child $resolveScript @("-Stage", "reminder")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'does not exist') "Case 5: reminder must fail when the email tool file is missing"
    $r = Invoke-Child $resolveScript @("-Stage", "bogus")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'unknown stage') "Case 5: unknown stage must fail"

    Write-Output "[Case 6] -OutFile writes JSON and refuses to overwrite"
    Write-RuntimeFile $rtPath (New-ValidRuntime $dataRoot $mailTool)
    $outFile = Join-Path $tempRoot "resolved.json"
    $r = Invoke-Child $resolveScript @("-Stage", "weekly", "-OutFile", $outFile)
    Assert-True ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $outFile)) "Case 6: -OutFile must be written"
    Assert-True (((Get-Content -LiteralPath $outFile -Raw) | ConvertFrom-Json).stage -eq "weekly") "Case 6: -OutFile must contain the resolution JSON"
    $r = Invoke-Child $resolveScript @("-Stage", "weekly", "-OutFile", $outFile)
    Assert-True ($r.ExitCode -eq 2) "Case 6: existing -OutFile must fail closed"

    Write-Output "[Case 7] env override wins and never falls back; otherwise the user-home authority is used"
    $authority = Join-Path (Join-Path $simHome ".daily-brief") "runtime.local.json"
    Write-RuntimeFile $authority (New-ValidRuntime $dataRoot $mailTool)
    $env:DAILY_BRIEF_RUNTIME_CONFIG = Join-Path $tempRoot "nowhere\runtime.local.json"
    $r = Invoke-Child $resolveScript
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'nowhere') "Case 7: a set-but-missing env override must fail, not fall back to the authority"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $null
    $r = Invoke-Child $resolveScript
    $j = if ($r.ExitCode -eq 0) { $r.Text | ConvertFrom-Json } else { $null }
    Assert-True ($null -ne $j -and $j.local_config.source -eq 'default:user-home' -and $j.local_config.path -eq $authority) "Case 7: without override the authority <home>/.daily-brief/runtime.local.json is used. $($r.Text)"
    Assert-True ($null -ne $j -and $j.local_config.authority -eq $authority -and $j.local_config.simulated -eq $true) "Case 7: resolution must report the authority path and that the roots are simulated"
    Remove-Item -LiteralPath (Split-Path -Parent $authority) -Recurse -Force

    Write-Output "[Case 8] init-runtime creates, then is idempotent (UNCHANGED, no rewrite)"
    $initCfg = Join-Path $tempRoot "init\runtime.local.json"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $initCfg
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", $dataRoot, "-EmailCommand", $mailTool, "-MachineId", "box-a")
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'runtime\.local\.json: CREATED' -and $r.Text -match 'INIT_RESULT: OK') "Case 8: first init must CREATE and report OK. $($r.Text)"
    $created = Get-Content -LiteralPath $initCfg -Raw | ConvertFrom-Json
    Assert-True (-not ($created.PSObject.Properties.Name -contains 'skill_root')) "Case 8: init must never write skill_root"
    Assert-True ($created.data_root -eq $normData -and $created.tools.email_command -eq $mailTool -and $created.machine_id -eq 'box-a') "Case 8: init must store data_root / email / machine_id"
    $bytesBefore = [System.IO.File]::ReadAllBytes($initCfg)
    $r = Invoke-Child $initScript @("-NonInteractive")
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'runtime\.local\.json: UNCHANGED') "Case 8: second init must be UNCHANGED"
    Assert-True ([System.Linq.Enumerable]::SequenceEqual($bytesBefore, [System.IO.File]::ReadAllBytes($initCfg))) "Case 8: UNCHANGED init must not rewrite the file"
    Assert-True ($r.Text -match 'status\.root' -and $r.Text -match 'Checks') "Case 8: init must print resolved paths and checks"

    Write-Output "[Case 9] init updates only what changed; keeps comments; drops forbidden keys"
    $obj = Get-Content -LiteralPath $initCfg -Raw | ConvertFrom-Json
    $obj | Add-Member -NotePropertyName "_note" -NotePropertyValue "keep me"
    $obj | Add-Member -NotePropertyName "skill_root" -NotePropertyValue $repoRoot
    [System.IO.File]::WriteAllText($initCfg, ($obj | ConvertTo-Json -Depth 5), $utf8NoBom)
    $bytesBefore = [System.IO.File]::ReadAllBytes($initCfg)
    $r = Invoke-Child $initScript @("-NonInteractive", "-NoEmail")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'without -Update' -and $r.Text -match 'email_command') "Case 9: changing an existing file without -Update must fail and name the change. $($r.Text)"
    Assert-True ([System.Linq.Enumerable]::SequenceEqual($bytesBefore, [System.IO.File]::ReadAllBytes($initCfg))) "Case 9: refused update must leave the file byte-identical"
    $r = Invoke-Child $initScript @("-NonInteractive", "-NoEmail", "-Update")
    Assert-True ($r.ExitCode -eq 0 -and $r.Text -match 'runtime\.local\.json: UPDATED') "Case 9: changed init with -Update must report UPDATED"
    Assert-True (@(Get-ChildItem -LiteralPath (Split-Path -Parent $initCfg) -Filter "runtime.local.json.*.bak").Count -eq 1) "Case 9: -Update must keep one backup of the previous file"
    Assert-True ($r.Text -match 'AUTHORITY_PATH: ' + [regex]::Escape($initCfg)) "Case 9: init must print the final authority path"
    Assert-True ($r.Text -match '\[WARN\] resolve \(sender stage\)') "Case 9: -NoEmail must warn that formal delivery is disabled"
    $updated = Get-Content -LiteralPath $initCfg -Raw | ConvertFrom-Json
    Assert-True ($null -eq $updated.tools.email_command) "Case 9: -NoEmail must clear email_command"
    Assert-True ($updated._note -eq "keep me") "Case 9: '_' comment keys must be preserved"
    Assert-True (-not ($updated.PSObject.Properties.Name -contains 'skill_root')) "Case 9: init must drop a forbidden skill_root key"
    Assert-True ($updated.created_at -eq $created.created_at) "Case 9: created_at must be preserved"

    Write-Output "[Case 10] init fails closed on bad input and never overwrites unreadable files"
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", (Join-Path $tempRoot "absent"))
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'INIT_FAILED') "Case 10: missing data_root must fail"
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", (Join-Path $tempRoot "fresh"), "-CreateDataRoot", "-NoEmail")
    Assert-True ($r.ExitCode -eq 2 -and -not (Test-Path -LiteralPath (Join-Path $tempRoot "fresh"))) "Case 10: a refused init (existing file, no -Update) must not create data_root as a side effect"
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", (Join-Path $tempRoot "fresh"), "-CreateDataRoot", "-NoEmail", "-Update")
    Assert-True ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath (Join-Path $tempRoot "fresh"))) "Case 10: -CreateDataRoot must create a new data_root"
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", (Join-Path $repoRoot "tests"), "-NoEmail")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'inside the skill directory') "Case 10: data_root inside the skill must fail"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = Join-Path $tempRoot "fresh-cfg\runtime.local.json"
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", $dataRoot)
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'EmailCommand') "Case 10: non-interactive init without an email decision must fail"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $initCfg
    [System.IO.File]::WriteAllText($initCfg, "{ not json", $utf8NoBom)
    $r = Invoke-Child $initScript @("-NonInteractive", "-DataRoot", $dataRoot, "-NoEmail")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'not valid JSON') "Case 10: unreadable existing file must fail"
    Assert-True ((Get-Content -LiteralPath $initCfg -Raw) -eq "{ not json") "Case 10: unreadable existing file must not be overwritten"

    Write-Output "[Case 11] send-if-ready / recover fail closed without runtime config"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = Join-Path $tempRoot "missing\runtime.local.json"
    $r = Invoke-Child $sendIfReady @("-Date", "2026-06-05")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'RUNTIME_CONFIG_ERROR') "Case 11: send-if-ready must exit 2 with RUNTIME_CONFIG_ERROR"
    # Recovery must be on in the config it reads, whatever the user's switch says.
    $recoverCfg = Join-Path $tempRoot "recover-config.json"
    $rc = Get-Content -LiteralPath (Join-Path $personalConfig "daily-brief.config.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    $rc.recovery.enabled = $true
    [System.IO.File]::WriteAllText($recoverCfg, ($rc | ConvertTo-Json -Depth 20), $utf8NoBom)
    $r = Invoke-Child $recoverScript @("-Date", "2026-06-05", "-DryRun", "-ConfigPath", $recoverCfg)
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'RUNTIME_CONFIG_ERROR') "Case 11: recover must exit 2 with RUNTIME_CONFIG_ERROR"

    Write-Output "[Case 12] send-if-ready: gate checks run without email; send step requires it"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $rtPath
    Write-RuntimeFile $rtPath (New-ValidRuntime $dataRoot $null)
    $r = Invoke-Child $sendIfReady @("-Date", "2026-06-05")
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'STATUS_FILE_NOT_FOUND' -and $r.Text -match [regex]::Escape((Join-Path $normData "status"))) "Case 12: send-if-ready must look for status under <data_root>/status"

    Write-Output "[Case 13] hardcoded-path guard detects a planted violation"
    $guardRepo = Join-Path $tempRoot "guard-repo"
    $guardTests = Join-Path $guardRepo "tests"
    $guardScript = Join-Path $guardTests "test-no-machine-paths.ps1"
    New-Item -ItemType Directory -Path $guardTests -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot "test-no-machine-paths.ps1") -Destination $guardScript
    [System.IO.File]::WriteAllText((Join-Path $guardRepo "clean.md"), "path: <data_root>\status and C:\Users\<user>\x", $utf8NoBom)
    & git -C $guardRepo init -q 2>&1 | Out-Null
    $r = Invoke-Child $guardScript
    Assert-True ($r.ExitCode -eq 0) "Case 13: guard must pass on placeholder-only content. $($r.Text)"
    $planted = "root: D:\" + "HanaAgent\Workspaces`nhome: C:\Users\" + "someone\.hanako\skills"
    [System.IO.File]::WriteAllText((Join-Path $guardRepo "dirty.md"), $planted, $utf8NoBom)
    $r = Invoke-Child $guardScript
    Assert-True ($r.ExitCode -eq 1 -and $r.Text -match 'dirty\.md:1' -and $r.Text -match 'dirty\.md:2') "Case 13: guard must flag planted machine paths"
}
finally {
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $previousEnv
    $env:DAILY_BRIEF_TEST_ROOTS = $previousRoots
    if (-not $KeepTemp) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($failures.Count -gt 0) {
    Write-Output "$($failures.Count) runtime-path assertion(s) failed."
    Write-Output "FAIL"
    exit 1
}
Write-Output "All runtime-path tests PASS."
Write-Output "PASS"
exit 0

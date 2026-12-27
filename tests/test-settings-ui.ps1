param(
    [switch]$KeepTemp
)

# Issue #37 Phase C — settings window product layer.
#
# 1. tests/settings-ui.test.js (Node): the controls are exactly the
#    window-editable preferences of the registry; the edits they make reach
#    every copy (canonicals + all Profile snapshots, linked paths included);
#    the Doctor view keeps the doctor@1 four-level semantics; the Agent
#    handoff requests are specific, vendor-neutral and end with validation.
#    It writes the planned files into a scratch copy of config/.
# 2. That scratch config must pass scripts/validate-config.ps1 (the same
#    check the settings server runs before and after every write).
# 3. The real scripts follow what the window wrote: automatic delivery off,
#    recovery off, and the run window moved with schedule.* (the run window
#    itself is covered by tests/test-settings-server.ps1).
# Also: static wiring of the new tab / scripts, docs and entries.
# Nothing touches the real config/, runtime or data; nothing is sent.
# Skips the Node part (exit 0) when Node.js is not installed.

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "lib/test-config.ps1")

$repoRoot = Split-Path -Parent $PSScriptRoot
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$pwshPath = (Get-Process -Id $PID).Path
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-settings-ui-" + [guid]::NewGuid().ToString("N"))
$savedEnv = @{ cfg = $env:DAILY_BRIEF_RUNTIME_CONFIG; roots = $env:DAILY_BRIEF_TEST_ROOTS }

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    # ---------------------------------------------------------------
    # Static wiring
    # ---------------------------------------------------------------
    $settingsDir = Join-Path $repoRoot "scripts/settings"
    $index = [IO.File]::ReadAllText((Join-Path $settingsDir "index.html"), $utf8NoBom)
    foreach ($s in @("doctor-view.js", "handoff.js")) {
        Assert-True ($index -match [regex]::Escape("<script src=`"$s`"></script>")) "index.html must load $s"
        $src = [IO.File]::ReadAllText((Join-Path $settingsDir $s), $utf8NoBom)
        Assert-True (-not ($src -match 'https?://|//cdn|@import|fetch\(|XMLHttpRequest')) "$s must stay pure (no network)"
    }
    Assert-True ($index -match 'id="tab-deploy"' -and $index -match 'id="panel-deploy"') "index.html must have the 部署与 Agent tab"
    $server = [IO.File]::ReadAllText((Join-Path $settingsDir "settings-server.ps1"), $utf8NoBom)
    Assert-True ($server -match '"/doctor-view\.js"' -and $server -match '"/handoff\.js"') "settings server must serve doctor-view.js and handoff.js"
    $app = [IO.File]::ReadAllText((Join-Path $settingsDir "app.js"), $utf8NoBom)
    Assert-True ($app -match 'api\("GET", "/api/doctor"\)' -and $app -match 'D\.doctorView\(') "app.js must render /api/doctor through doctor-view.js"
    Assert-True ($app -notmatch '下一版') "no 'next version' placeholders for settings that are now editable"
    Assert-True (Test-Path -LiteralPath (Join-Path $repoRoot "prompt/full-run.md")) "prompt/full-run.md (one full run entry) must exist"
    Assert-True (Test-Path -LiteralPath (Join-Path $repoRoot "docs/deployment-modes.md")) "docs/deployment-modes.md must exist"
    $full = [IO.File]::ReadAllText((Join-Path $repoRoot "prompt/full-run.md"), $utf8NoBom)
    foreach ($ref in @("SKILL.md", "resolve-stage-context.ps1", "prompt/collector-runtime.md", "prompt/writer-sender-runtime.md", "send-if-ready.ps1", "DELIVERY_DISABLED_BY_CONFIG", "schedule.collector", "deep_reading.enabled")) {
        Assert-True ($full.Contains($ref)) "prompt/full-run.md must reference $ref (shared Core, not a copy)"
    }
    Write-Output "PASS: static wiring (tab, scripts, entries, docs)"

    # ---------------------------------------------------------------
    # Node: controls, plan, doctor view, handoff
    # ---------------------------------------------------------------
    $ws = Join-Path $tempRoot "config"
    $null = New-TestConfigRoot $ws
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
        Write-Output "SKIP: Node.js not found; UI model tests need node."
        Write-Output "PASS"
        exit 0
    }
    $out = & node (Join-Path $PSScriptRoot "settings-ui.test.js") $ws 2>&1
    $out | ForEach-Object { Write-Output $_ }
    if ($LASTEXITCODE -ne 0) { throw "FAIL: settings-ui.test.js exited $LASTEXITCODE" }

    # ---------------------------------------------------------------
    # The window's edits pass the server-side validator
    # ---------------------------------------------------------------
    $v = & $pwshPath -NoProfile -File (Join-Path $repoRoot "scripts/validate-config.ps1") -ConfigRoot $ws 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "config written by the new controls must pass validate-config.ps1: $($v -join ' ')"
    $brief = [IO.File]::ReadAllText((Join-Path $ws "daily-brief.config.json"), $utf8NoBom) | ConvertFrom-Json
    $real = [IO.File]::ReadAllText((Join-Path $repoRoot "examples/config/daily-brief.config.json"), $utf8NoBom) | ConvertFrom-Json
    Assert-True ($brief.send_if_ready.enabled -eq $false -and $brief.recovery.enabled -eq $false -and $brief.schedule.collector -ne $real.schedule.collector) "fixture: the scratch config must carry the UI edits"
    foreach ($rel in @("daily-brief.config.json") + @(Get-ChildItem (Join-Path $ws "profiles") -Directory | ForEach-Object { "profiles/$($_.Name)/daily-brief.config.json" })) {
        $c = [IO.File]::ReadAllText((Join-Path $ws $rel), $utf8NoBom) | ConvertFrom-Json
        Assert-True ($c.recap.weekly.trigger -ceq "reminder" -and $c.recap.monthly.trigger -ceq "reminder" -and $null -eq $c.recap.archive.PSObject.Properties["trigger"]) "fixture: $rel must carry the recap trigger edits (Issue #45)"
    }
    Write-Output "PASS: UI edits pass validate-config.ps1 (canonicals + every snapshot)"

    # 当前环境与天气 (Issue #62): source editor, new location, environment
    # name, on a fresh scratch copy; what it plans must pass validate-config.
    $ws2 = Join-Path $tempRoot "config-sources"
    $null = New-TestConfigRoot $ws2
    $out = & node (Join-Path $PSScriptRoot "settings-sources.test.js") $ws2 2>&1
    $out | ForEach-Object { Write-Output $_ }
    if ($LASTEXITCODE -ne 0) { throw "FAIL: settings-sources.test.js exited $LASTEXITCODE" }
    $v = & $pwshPath -NoProfile -File (Join-Path $repoRoot "scripts/validate-config.ps1") -ConfigRoot $ws2 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "config written by the environment and source editor must pass validate-config.ps1: $($v -join ' ')"
    $c2 = [IO.File]::ReadAllText((Join-Path $ws2 "daily-brief.config.json"), $utf8NoBom) | ConvertFrom-Json
    Assert-True ($c2.profile.display_name -ceq "环境测试名" -and @($c2.weather.locations).Count -ge 2 -and @($c2.weather.locations[0].warning_sources | Where-Object { $_.area -eq "2610000" }).Count -eq 1) "fixture: the scratch config must carry the editor's changes"
    Write-Output "PASS: environment and source editor output passes validate-config.ps1"

    # ---------------------------------------------------------------
    # Behavior follows what the window wrote
    # ---------------------------------------------------------------
    $data = Join-Path $tempRoot "data"
    $statusDir = Join-Path $data "status"
    $month = Join-Path $data "2026-06"
    New-Item -ItemType Directory -Path $statusDir, $month -Force | Out-Null
    $marker = Join-Path $tempRoot "mail-sent.txt"
    $mailTool = Join-Path $tempRoot "fake-mail.ps1"
    [IO.File]::WriteAllText($mailTool, "[System.IO.File]::WriteAllText('$marker', 'sent', [System.Text.UTF8Encoding]::new(`$false)); exit 0", $utf8NoBom)
    $runtimeFile = Join-Path $tempRoot "runtime.local.json"
    [IO.File]::WriteAllText($runtimeFile, ([ordered]@{ schema_version = 1; machine_id = "settings-ui-test"; data_root = $data; config_root = (New-TestConfigRoot "$data-config"); tools = [ordered]@{ email_command = $mailTool } } | ConvertTo-Json -Depth 4), $utf8NoBom)
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $runtimeFile
    $env:DAILY_BRIEF_TEST_ROOTS = $null

    $date = "2026-06-05"
    $briefPath = Join-Path $month "$date-早间简报.md"
    [IO.File]::WriteAllText($briefPath, "# placeholder", $utf8NoBom)
    $status = [ordered]@{ date = $date; run_started = $true; brief_written = $true; brief_path = $briefPath; validator_status = "PASS"; self_check_status = "PASS"; gate_status = "SENDABLE"; delivery_allowed = $true; delivery_reason = "validator_pass_controller_self_check_pass"; email_sent = $false; sent_at = $null; error = $null; manual_review_required = $false }
    $statusFile = Join-Path $statusDir "$date.json"
    [IO.File]::WriteAllText($statusFile, ($status | ConvertTo-Json), $utf8NoBom)
    $before = (Get-FileHash -LiteralPath $statusFile).Hash
    $cfg = Join-Path $ws "daily-brief.config.json"

    $o = & $pwshPath -NoProfile -File (Join-Path $repoRoot "scripts/send-if-ready.ps1") -Date $date -ConfigPath $cfg 2>&1
    Assert-True ($LASTEXITCODE -eq 3 -and ($o -join ' ') -match 'DELIVERY_DISABLED_BY_CONFIG') "automatic delivery switched off in the window must stop send-if-ready (exit 3): $($o -join ' ')"
    Assert-True (-not (Test-Path -LiteralPath $marker) -and (Get-FileHash -LiteralPath $statusFile).Hash -eq $before) "nothing sent, status untouched"

    $o = & $pwshPath -NoProfile -File (Join-Path $repoRoot "scripts/recover-daily-brief.ps1") -Date $date -ConfigPath $cfg 2>&1
    Assert-True ($LASTEXITCODE -eq 0 -and ($o -join ' ') -match 'RECOVERY_DISABLED_BY_CONFIG') "recovery switched off in the window must stop the recovery job: $($o -join ' ')"
    Assert-True (-not (Test-Path -LiteralPath $marker) -and (Get-FileHash -LiteralPath $statusFile).Hash -eq $before) "disabled recovery sends nothing and keeps the status"
    Write-Output "PASS: behavior follows the window (send-if-ready, recovery)"

    Write-Output ""
    Write-Output "All settings-ui tests PASS."
    Write-Output "PASS"
    exit 0
}
finally {
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $savedEnv.cfg
    $env:DAILY_BRIEF_TEST_ROOTS = $savedEnv.roots
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

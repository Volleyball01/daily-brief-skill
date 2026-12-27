param()

# A formal run never falls back to the shipped example config.
#
# Every abnormal personal config (missing, damaged, wrong path, invalid, still
# the example) must stop each formal entry with RUNTIME_CONFIG_ERROR and send
# no mail, even when today's status file says SENDABLE. Real child processes,
# a fake mail tool, simulated home folder; nothing outside the temp directory.

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "lib/test-config.ps1")

$repoRoot = Split-Path -Parent $PSScriptRoot
$scripts = Join-Path $repoRoot "scripts"
$pwshPath = (Get-Process -Id $PID).Path
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-config-gate-" + [guid]::NewGuid().ToString("N"))
$saved = @{ cfg = $env:DAILY_BRIEF_RUNTIME_CONFIG; roots = $env:DAILY_BRIEF_TEST_ROOTS; render = $env:DAILY_BRIEF_RENDER_EMAIL }
$failures = New-Object System.Collections.Generic.List[string]

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { $script:failures.Add($Message); Write-Output "  FAIL: $Message" }
}
function Invoke-Child {
    param([string]$Script, [string[]]$Arguments = @())
    $out = & $pwshPath -NoProfile -NonInteractive -File (Join-Path $scripts $Script) @Arguments 2>&1
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = (@($out) -join "`n") }
}
function Write-Runtime {
    param($ConfigRoot)
    $o = [ordered]@{ schema_version = 1; machine_id = "gate-test"; data_root = $data }
    if ($null -ne $ConfigRoot) { $o.config_root = $ConfigRoot }
    $o.tools = [ordered]@{ email_command = $mail }
    [IO.File]::WriteAllText($runtime, ($o | ConvertTo-Json), $utf8NoBom)
}

try {
    $simHome = Join-Path $tempRoot "home"
    $data = Join-Path $tempRoot "data"
    New-Item -ItemType Directory -Path $simHome, (Join-Path $data "status"), (Join-Path $data "2026-06") -Force | Out-Null
    $rootsFile = Join-Path $tempRoot "roots.json"
    [IO.File]::WriteAllText($rootsFile, ([ordered]@{ user_home = $simHome; app_data = (Join-Path $tempRoot "appdata"); local_app_data = (Join-Path $tempRoot "local") } | ConvertTo-Json), $utf8NoBom)
    $env:DAILY_BRIEF_TEST_ROOTS = $rootsFile
    $marker = Join-Path $tempRoot "mail-sent.txt"
    $mail = Join-Path $tempRoot "fake-mail.ps1"
    [IO.File]::WriteAllText($mail, "[IO.File]::AppendAllText('$marker', 'sent'); exit 0", $utf8NoBom)
    $runtime = Join-Path $tempRoot "runtime.local.json"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $runtime

    # A day that is approved and ready to send: only the config can stop it.
    $date = "2026-06-21"
    $brief = Join-Path $data "2026-06/$date-早间简报.md"
    [IO.File]::Copy((Join-Path $PSScriptRoot "email-theme/daily-brief-fixtures/2026-10-29-single-region.md"), $brief)
    $statusFile = Join-Path $data "status/$date.json"
    $status = [ordered]@{ date = $date; run_started = $true; brief_written = $true; brief_path = $brief; validator_status = "PASS"; self_check_status = "PASS"; gate_status = "SENDABLE"; delivery_allowed = $true; delivery_reason = "validator_pass_controller_self_check_pass"; email_sent = $false; manual_review_required = $false } | ConvertTo-Json
    [IO.File]::WriteAllText($statusFile, $status, $utf8NoBom)

    $good = New-TestConfigRoot (Join-Path $tempRoot "good")
    $missing = Join-Path $tempRoot "missing"; New-Item -ItemType Directory -Path $missing | Out-Null
    $damaged = New-TestConfigRoot (Join-Path $tempRoot "damaged")
    [IO.File]::WriteAllText((Join-Path $damaged "daily-brief.config.json"), '{ "timezone": ', $utf8NoBom)
    $invalid = New-TestConfigRoot (Join-Path $tempRoot "invalid")
    $f = Join-Path $invalid "daily-brief.config.json"
    [IO.File]::WriteAllText($f, [IO.File]::ReadAllText($f).Replace('"dedupe_days": 7', '"dedupe_days": 9'), $utf8NoBom)
    $example = Join-Path $tempRoot "example"
    Copy-Item -LiteralPath (Join-Path $repoRoot "examples/config") -Destination $example -Recurse

    # Control: the same day passes the config gate with a normal config.
    Write-Runtime $good
    $r = Invoke-Child "resolve-config.ps1"
    Assert-True ($r.ExitCode -eq 0 -and $r.Text.Trim() -eq (Join-Path $good "daily-brief.config.json")) "a normal config resolves: $($r.Text)"
    $r = Invoke-Child "send-if-ready.ps1" @("-Date", $date)
    Assert-True ($r.Text -match 'Re-running validator' -and $r.Text -notmatch 'RUNTIME_CONFIG_ERROR') "a normal config passes the gate: $($r.Text)"
    Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText($statusFile, $status, $utf8NoBom)

    $cases = @(
        @{ Name = "config missing"; Root = $missing; Match = 'config not found' },
        @{ Name = "config damaged"; Root = $damaged; Match = 'not valid JSON' },
        @{ Name = "config fails validation"; Root = $invalid; Match = 'config validation failed' },
        @{ Name = "config_root path wrong"; Root = (Join-Path $tempRoot "nowhere"); Match = 'config_root does not exist' },
        @{ Name = "config_root inside the skill"; Root = (Join-Path $repoRoot "examples/config"); Match = 'inside the skill directory' },
        @{ Name = "config_root not set (pre-split runtime)"; Root = $null; Match = 'has no config_root' },
        @{ Name = "still the shipped example"; Root = $example; Match = 'still the shipped example' }
    )
    # Collector, Writer, delivery, and the entries weekly / monthly / archive /
    # reminder start from (resolve-config, then resolve-runtime).
    $entries = @(
        @{ Script = "resolve-stage-context.ps1"; Args = @("-Stage", "collector", "-Date", $date) },
        @{ Script = "resolve-stage-context.ps1"; Args = @("-Stage", "writer", "-Date", $date) },
        @{ Script = "finalize-daily-brief.ps1"; Args = @("-Date", $date, "-Mode", "Approve") },
        @{ Script = "send-if-ready.ps1"; Args = @("-Date", $date) },
        @{ Script = "resolve-config.ps1"; Args = @() },
        @{ Script = "resolve-runtime.ps1"; Args = @("-Stage", "weekly") },
        @{ Script = "resolve-runtime.ps1"; Args = @("-Stage", "reminder") },
        @{ Script = "resolve-display-area-map.ps1"; Args = @() }
    )
    foreach ($c in $cases) {
        Write-Output "[$($c.Name)]"
        Write-Runtime $c.Root
        $results = $entries | ForEach-Object -ThrottleLimit 4 -Parallel {
            $a = @($_.Args)
            $out = & $using:pwshPath -NoProfile -NonInteractive -File (Join-Path $using:scripts $_.Script) @a 2>&1
            [pscustomobject]@{ Label = "$($_.Script) $($a -join ' ')"; ExitCode = $LASTEXITCODE; Text = (@($out) -join "`n") }
        }
        foreach ($r in $results) {
            Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'RUNTIME_CONFIG_ERROR' -and ($r.Text -replace '\s+', ' ') -match $c.Match) "$($c.Name): $($r.Label) must stop with exit 2 (got $($r.ExitCode)): $($r.Text)"
        }
        # Recovery stops too. DryRun: no desktop notification from tests. A
        # config that turns recovery off exits 0 before that; still no mail.
        $r = Invoke-Child "recover-daily-brief.ps1" @("-Date", $date, "-DryRun")
        Assert-True (($r.ExitCode -eq 2 -and $r.Text -match 'RUNTIME_CONFIG_ERROR') -or $r.Text -match 'RECOVERY_DISABLED_BY_CONFIG') "$($c.Name): recovery must not act: $($r.Text)"
        Assert-True (-not (Test-Path -LiteralPath $marker)) "$($c.Name): no mail may be sent"
        Assert-True ([IO.File]::ReadAllText($statusFile) -eq $status) "$($c.Name): the status file must stay unchanged"
        if ($c.Name -eq "config missing") { Assert-True (@(Get-ChildItem -LiteralPath $missing -Force).Count -eq 0) "a missing config must not be recreated" }
    }

    Write-Output "[second gate: example passed explicitly to the sender]"
    Write-Runtime $good
    $r = Invoke-Child "send-if-ready.ps1" @("-Date", $date, "-ConfigPath", (Join-Path $example "daily-brief.config.json"))
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'still the shipped example' -and -not (Test-Path -LiteralPath $marker)) "send-if-ready must refuse the example by itself: $($r.Text)"

    Write-Output "[init: new machine gets the example, an initialized one is never rebuilt]"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $null
    $r = Invoke-Child "init-runtime.ps1" @("-NonInteractive", "-DataRoot", $data, "-EmailCommand", $mail)
    $seeded = Join-Path $simHome ".daily-brief/config"
    Assert-True ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath (Join-Path $seeded "daily-brief.config.json")) -and $r.Text -match 'still the shipped example') "init on a new machine copies the example and says it is one: $($r.Text)"
    $r = Invoke-Child "send-if-ready.ps1" @("-Date", $date)
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'still the shipped example') "the freshly initialized machine must not send: $($r.Text)"
    Remove-Item -LiteralPath (Join-Path $seeded "daily-brief.config.json")
    $r = Invoke-Child "init-runtime.ps1" @("-NonInteractive", "-Update")
    Assert-True ($r.ExitCode -eq 2 -and $r.Text -match 'not recreated' -and -not (Test-Path -LiteralPath (Join-Path $seeded "daily-brief.config.json"))) "init must not recreate a lost config on an initialized machine: $($r.Text)"
    Assert-True (-not (Test-Path -LiteralPath $marker)) "no mail at any point"
}
finally {
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $saved.cfg
    $env:DAILY_BRIEF_TEST_ROOTS = $saved.roots
    $env:DAILY_BRIEF_RENDER_EMAIL = $saved.render
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) { Write-Output "$($failures.Count) config-gate assertion(s) failed."; Write-Output "FAIL"; exit 1 }
Write-Output "PASS"
exit 0

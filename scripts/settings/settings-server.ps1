#Requires -Version 7.0
<#
.SYNOPSIS
  Local server behind the Daily Brief settings window (Issue #18 Phase 2).

.DESCRIPTION
  Started by "Daily Brief 设置.cmd" in the skill root. Listens on 127.0.0.1
  only (random port), serves the settings UI from scripts/settings/ and opens
  it as a Chrome (or Edge) app window, bound to the personal config folder
  (config_root in runtime.local.json; "config/" below means that folder). Exits by itself shortly after the window is closed.

  Every write goes through the same safety chain:
    1. external-change guard: the SHA-256 of every config file must still
       match what the window loaded, otherwise nothing is written;
    2. the proposed files are staged in a temp copy of config/ and must pass
       scripts/validate-config.ps1 (rules + canonical/snapshot consistency);
    3. files are written, read back byte-for-byte and the real config/ is
       validated again; any failure puts every file back from the original
       bytes held in memory.
  Before each change the previous config is copied to
  <config_root>-backups/<time>/ (newest 10 kept): the folder is outside Git,
  so this is its only history.
  Profile switching is delegated to scripts/switch-profile.ps1 (its own
  validate / replace / verify / rollback; its temporary copy is removed
  after the switch), after a pre-check that
  the canonicals still match their snapshot so a switch cannot drop edits.
  Creating or deleting an environment (config/profiles/<id>/) uses the same
  guards, validates a staged copy of config/, applies the change, validates
  again and undoes it on failure.
  Two read-only helpers reach the network: the weather source 测试 button
  (fixed hosts only, lib/weather-sources.ps1) and the news source check
  (scripts/check-news-sources.ps1 -NoWrite). The stored source results in
  <status>/source-health.json are only read.

  Nothing else outside config/ is written, except the window's own machine-local
  preferences (browser, where it opens, last position) in
  <user home>/.daily-brief/settings-window.json (scripts/lib/settings-window.ps1);
  they never go through the config safety chain. output/, status/, evidence/,
  knowledge/ and runtime.local.json are never touched (the health check only
  resolves the runtime like scripts/resolve-runtime.ps1, which is read-only).
  Validation (scripts/validate-config.ps1), runtime resolution and the Doctor
  run inside this process; see scripts/lib/config-validation.ps1.

.PARAMETER ConfigRoot
  Config folder to manage. Default: <skill_root>/config.

.PARAMETER Port
  TCP port on 127.0.0.1. Default 0 = any free port.

.PARAMETER NoBrowser
  Do not open a window (tests).

.PARAMETER ReadyFile
  Write {port, token, url} as JSON to this file once listening (tests).

.PARAMETER IdleSeconds
  Exit if no settings window connects within this many seconds of starting.
  Default 180.

.PARAMETER ClientTimeoutSeconds
  A window that has not pinged for this long counts as gone (crashed or
  killed without saying goodbye). Windows ping every 15 s; browsers may slow
  timers in hidden windows to about once a minute. Default 180.

.PARAMETER WindowPrefsFile
  Window preferences file. Default: <user home>/.daily-brief/settings-window.json
  (tests point it into a temp folder).

.PARAMETER SkipRunWindowCheck
  Tests only: allow writes inside the daily run window
  (schedule.collector through schedule.recovery).

.PARAMETER ClockUtc
  Tests only: pretend the current UTC time is this ISO-8601 instant when
  evaluating the run window.

.PARAMETER GraceSeconds
  Tests only: how long the server waits after the last window closes before
  exiting, so a reloading window (goodbye, then reconnect) keeps it. Default 6.

Lifetime: every settings window sends its own client id. The server exits a
few seconds after the last open window closes (or times out), so closing one
of several windows never takes the service away from the others, and a
reload (goodbye + immediate reconnect) does not stop it.
#>

param(
    [string]$ConfigRoot = "",
    [int]$Port = 0,
    [switch]$NoBrowser,
    [string]$ReadyFile = "",
    [string]$WindowPrefsFile = "",
    [int]$IdleSeconds = 180,
    [int]$ClientTimeoutSeconds = 180,
    [switch]$SkipRunWindowCheck,
    [string]$ClockUtc = "",
    [int]$GraceSeconds = 6
)

$ErrorActionPreference = "Stop"
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$Utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)

$SettingsDir = $PSScriptRoot
$ScriptsDir = Split-Path -Parent $SettingsDir
$RepoRoot = Split-Path -Parent $ScriptsDir
$Switcher = Join-Path $ScriptsDir "switch-profile.ps1"
. (Join-Path (Join-Path $ScriptsDir "lib") "runtime-paths.ps1")
. (Join-Path (Join-Path $ScriptsDir "lib") "machine-context.ps1")
. (Join-Path (Join-Path $ScriptsDir "lib") "settings-window.ps1")
. (Join-Path (Join-Path $ScriptsDir "lib") "weather-sources.ps1")
. (Join-Path (Join-Path $ScriptsDir "lib") "air-dust-sources.ps1")
# Validation, runtime resolution and the Doctor run in this process
# (Issue #58): same scripts and contracts as their CLIs, without a pwsh start
# per call, and validation results are reused while config/ is unchanged
# (lib/config-validation.ps1).
. (Join-Path (Join-Path $ScriptsDir "lib") "doctor.ps1")

$StaticFiles = @{
    "/"                  = @("index.html", "text/html; charset=utf-8")
    "/index.html"        = @("index.html", "text/html; charset=utf-8")
    "/app.css"           = @("app.css", "text/css; charset=utf-8")
    "/app.js"            = @("app.js", "text/javascript; charset=utf-8")
    "/engine.js"         = @("engine.js", "text/javascript; charset=utf-8")
    "/doctor-view.js"    = @("doctor-view.js", "text/javascript; charset=utf-8")
    "/handoff.js"        = @("handoff.js", "text/javascript; charset=utf-8")
    "/config-rules.json" = @("config-rules.json", "application/json; charset=utf-8")
}

function Show-Fatal {
    param([string]$Message)
    Write-Host $Message
    if ($IsWindows -and -not $NoBrowser) {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [void][System.Windows.Forms.MessageBox]::Show($Message, "Daily Brief 设置", "OK", "Error")
        }
        catch { }
    }
}

try {
    if ([string]::IsNullOrWhiteSpace($ConfigRoot)) { $ConfigRoot = Get-DailyBriefConfigRoot }
    if (-not (Test-Path -LiteralPath $ConfigRoot -PathType Container)) { throw "找不到配置文件夹：$ConfigRoot" }
    $ConfigRoot = (Resolve-Path -LiteralPath $ConfigRoot).Path
    $Rules = [IO.File]::ReadAllText((Join-Path $SettingsDir "config-rules.json"), $Utf8NoBom) | ConvertFrom-Json -AsHashtable
}
catch {
    Show-Fatal "Daily Brief 设置无法启动：$($_.Exception.Message)"
    exit 1
}
$CanonicalNames = @($Rules.files.Keys | Sort-Object)
$ProfilesRoot = Join-Path $ConfigRoot "profiles"

# ---------------------------------------------------------------
# Config files
# ---------------------------------------------------------------

# Relative paths ("daily-brief.config.json", "profiles/<id>/<name>") of every
# config file the settings window may read or write. Nothing else is writable.
function Get-ConfigFileList {
    $list = [System.Collections.Generic.List[string]]::new()
    foreach ($name in $CanonicalNames) { $list.Add($name) }
    if (Test-Path -LiteralPath $ProfilesRoot -PathType Container) {
        foreach ($d in Get-ChildItem -LiteralPath $ProfilesRoot -Directory | Where-Object { -not $_.Name.StartsWith(".") } | Sort-Object Name) {
            foreach ($name in $CanonicalNames) {
                if (Test-Path -LiteralPath (Join-Path $d.FullName $name) -PathType Leaf) { $list.Add("profiles/$($d.Name)/$name") }
            }
        }
    }
    return $list.ToArray()
}

function Get-FullPath { param([string]$Root, [string]$Rel) return [IO.Path]::Combine($Root, $Rel.Replace("/", [IO.Path]::DirectorySeparatorChar)) }

function Get-Sha256 { param([byte[]]$Bytes) return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant() }

function Test-HasBom { param([byte[]]$Bytes) return ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) }

function Read-ConfigText {
    param([byte[]]$Bytes)
    $offset = if (Test-HasBom $Bytes) { 3 } else { 0 }
    return $Utf8Strict.GetString($Bytes, $offset, $Bytes.Length - $offset)
}

function Get-ShaMap {
    $map = [ordered]@{}
    foreach ($rel in Get-ConfigFileList) { $map[$rel] = Get-Sha256 ([IO.File]::ReadAllBytes((Get-FullPath $ConfigRoot $rel))) }
    return $map
}

function Get-ActiveSettings {
    $brief = [IO.File]::ReadAllText((Join-Path $ConfigRoot $CanonicalNames[0]), $Utf8NoBom) | ConvertFrom-Json -AsHashtable
    return $brief
}

# Daily run window in the active config timezone: from schedule.collector
# through schedule.recovery (config authority, Issue #37 Phase B). The window
# includes the whole recovery minute: the recovery job
# (scripts/recover-daily-brief.ps1) reads config when it starts, so writes are
# allowed again from the next minute.
function Get-UtcNow {
    if ($ClockUtc) { return [DateTimeOffset]::Parse($ClockUtc, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime }
    return [DateTime]::UtcNow
}

function ConvertTo-Minutes {
    param([string]$HHmm)
    if ($HHmm -notmatch '^([01][0-9]|2[0-3]):([0-5][0-9])$') { throw "not HH:mm: '$HHmm'" }
    return [int]$Matches[1] * 60 + [int]$Matches[2]
}

function Get-RunWindow {
    $zoneId = ""
    try {
        $cfg = Get-ActiveSettings
        $zoneId = [string]$cfg.validator_timezone_id
        if ([string]::IsNullOrWhiteSpace($zoneId)) { $zoneId = [string]$cfg.timezone }
        $start = ConvertTo-Minutes ([string]$cfg.schedule.collector)
        $end = ConvertTo-Minutes ([string]$cfg.schedule.recovery)
        if ($end -lt $start) { throw "schedule.recovery is before schedule.collector" }
        $tz = [TimeZoneInfo]::FindSystemTimeZoneById($zoneId)
        $now = [TimeZoneInfo]::ConvertTimeFromUtc((Get-UtcNow), $tz)
    }
    catch {
        # Unreadable schedule / zone: config validation fails too, and that
        # gate already blocks saving and switching.
        return [ordered]@{ known = $false; inWindow = $false; localTime = ""; zone = $zoneId; start = ""; end = ""; resume = "" }
    }
    $minutes = $now.Hour * 60 + $now.Minute
    $fmt = { param($m) "{0:D2}:{1:D2}" -f ([int][math]::Floor($m / 60) % 24), ($m % 60) }
    return [ordered]@{ known = $true; inWindow = ($minutes -ge $start -and $minutes -le $end); localTime = $now.ToString("HH:mm"); zone = $zoneId; start = (& $fmt $start); end = (& $fmt $end); resume = (& $fmt ($end + 1)) }
}

function Invoke-Validator {
    param([string]$Root)
    $v = Invoke-DailyBriefConfigValidation -ConfigRoot $Root
    $out = @($v.Lines)
    $code = $v.ExitCode
    $issues = @($out | Where-Object { $_ -match '^(ERROR|WARN) ' })
    $summary = @($out | Where-Object { $_ -match '^CONFIG_VALIDATION|^USAGE_ERROR' } | Select-Object -Last 1)
    return [ordered]@{ ok = ($code -eq 0); exitCode = $code; issues = $issues; summary = ($summary -join "") }
}

function New-Result { param([int]$Status, $Body) return @{ Status = $Status; Body = $Body } }

function Test-Base {
    param($Base)
    if ($null -eq $Base -or $Base -isnot [System.Collections.IDictionary]) { return @("(缺少载入时的文件指纹)") }
    $current = Get-ShaMap
    $changed = [System.Collections.Generic.List[string]]::new()
    foreach ($rel in $current.Keys) { if (-not $Base.Contains($rel) -or [string]$Base[$rel] -ne $current[$rel]) { $changed.Add($rel) } }
    foreach ($rel in $Base.Keys) { if (-not $current.Contains($rel)) { $changed.Add($rel) } }
    return , $changed
}

function Test-RunWindowBlocked {
    $w = Get-RunWindow
    if ($w.inWindow -and -not $SkipRunWindowCheck) {
        return (New-Result 423 ([ordered]@{ ok = $false; code = "run_window"; message = "现在是 $($w.localTime)（$($w.zone)），在 Daily Brief 每日运行时段 $($w.start)–$($w.end) 内（含 $($w.end) 兜底检查启动的这一分钟）。为了不影响今天的简报，请 $($w.resume) 之后再保存或切换。" }))
    }
    return $null
}

# ---------------------------------------------------------------
# API handlers
# ---------------------------------------------------------------

function Get-State {
    $files = [ordered]@{}
    foreach ($rel in Get-ConfigFileList) {
        $bytes = [IO.File]::ReadAllBytes((Get-FullPath $ConfigRoot $rel))
        $files[$rel] = [ordered]@{ text = (Read-ConfigText $bytes); sha = (Get-Sha256 $bytes) }
    }
    return (New-Result 200 ([ordered]@{
        ok        = $true
        workspace = (Split-Path -Leaf (Split-Path -Parent $ConfigRoot))
        canonical = $CanonicalNames
        dirs      = @(Get-ProfileDirs)
        files     = $files
        runWindow = (Get-RunWindow)
    }))
}

function Get-Health {
    $config = Invoke-Validator $ConfigRoot
    # This one the settings window is authoritative for: exit 1 = a real
    # inconsistency in config/; anything else = the check itself did not run.
    $config.status = if ($config.ok) { "ok" } elseif ($config.exitCode -eq 1) { "error" } else { "unknown" }

    # What this settings process can see of the machine-local runtime. It is
    # not authoritative for the Daily Brief jobs (they may run in another
    # process context), so problems are reported as "unknown" / "attention",
    # never as "Daily Brief is broken".
    #   ok        resolved
    #   unknown   runtime.local.json not visible from this process
    #   attention visible but rejected (invalid content, missing data_root, no
    #             email tool, only a pre-#37 copy that still needs migrating ...)
    $runtime = [ordered]@{}
    foreach ($stage in @("core", "sender")) {
        # What scripts/resolve-runtime.ps1 -Stage <stage> does, in this
        # process: exit 0, or exit 2 with a RUNTIME_CONFIG_ERROR line.
        $out = @(); $code = 0
        try { $null = Resolve-DailyBriefRuntime -Stage $stage -SkipConfigCheck }
        catch {
            $m = $_.Exception.Message
            if ($m -notmatch '^RUNTIME_CONFIG_ERROR') { $m = "RUNTIME_CONFIG_ERROR: $m" }
            $out = @($m); $code = 2
        }
        $message = if ($code -eq 0) { "" } else { [string](@($out | Where-Object { $_ -match 'RUNTIME_CONFIG_ERROR' }) + $out + "")[0] }
        $status = if ($code -eq 0) { "ok" }
            elseif ($stage -eq "sender" -and $runtime.core.status -ne "ok") { "unknown" }
            elseif ($message -match 'location used before Issue #37') { "attention" }
            elseif ($message -match 'runtime config not found|cannot determine the user home directory') { "unknown" }
            else { "attention" }
        $runtime[$stage] = [ordered]@{ ok = ($code -eq 0); status = $status; message = $message }
    }

    return (New-Result 200 ([ordered]@{ ok = $true; config = $config; runtime = $runtime }))
}

# Structured Environment Doctor report (scripts/doctor.ps1, schema
# daily-brief/doctor@1). Read-only; the 工程状态 page renders it through
# doctor-view.js. It never gates saving (that is Get-Health's config check).
function Get-Doctor {
    # Invoke-DailyBriefDoctor in this process (scripts/doctor.ps1 is its CLI);
    # its config check reuses this server's validation results. The JSON round
    # trip keeps the report exactly as scripts/doctor.ps1 -OutFile writes it.
    try {
        $report = Invoke-DailyBriefDoctor -ConfigRoot $ConfigRoot | ConvertTo-Json -Depth 8 | ConvertFrom-Json -AsHashtable
    }
    catch {
        # Same message as before: the CLI's last line was "DOCTOR_FAILED: <reason>".
        return (New-Result 500 ([ordered]@{ ok = $false; code = "doctor_failed"; message = "环境检查没有完成：DOCTOR_FAILED: $($_.Exception.Message)" }))
    }
    return (New-Result 200 ([ordered]@{ ok = $true; report = $report }))
}

# Copy of the config before a change, in <config_root>-backups/<time>/. Returns
# $null, or the refusal to send when the copy could not be made.
function Save-ConfigBackup {
    $root = "$ConfigRoot-backups"
    try {
        $dir = Join-Path $root ([DateTime]::Now.ToString("yyyyMMdd-HHmmss-fff"))
        foreach ($rel in Get-ConfigFileList) {
            $dst = Get-FullPath $dir $rel
            New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
            Copy-Item -LiteralPath (Get-FullPath $ConfigRoot $rel) -Destination $dst -ErrorAction Stop
        }
        Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.Name -match '^\d{8}-\d{6}-\d{3}$' } | Sort-Object Name -Descending |
            Select-Object -Skip 10 | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
    catch {
        return (New-Result 500 ([ordered]@{ ok = $false; code = "backup_failed"; message = "没有改动任何设置：改动前的备份没有写成功。原因：$($_.Exception.Message)" }))
    }
    return $null
}

function Invoke-Save {
    param($Req)
    $writes = $Req.writes
    if ($null -eq $writes -or $writes -isnot [System.Collections.IDictionary] -or $writes.Count -eq 0) {
        return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "没有要保存的内容。" }))
    }
    $allowed = @(Get-ConfigFileList)
    foreach ($rel in $writes.Keys) {
        if ($allowed -notcontains [string]$rel -or $writes[$rel] -isnot [string]) {
            return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "不允许写入：$rel" }))
        }
    }
    $blocked = Test-RunWindowBlocked; if ($blocked) { return $blocked }
    $changed = Test-Base $Req.base
    if ($changed.Count) {
        return (New-Result 409 ([ordered]@{ ok = $false; code = "changed"; message = "配置文件在别处被修改过（$($changed -join '、')）。已停止保存，请重新载入后再改。"; files = $changed }))
    }

    # Encode exactly what will land on disk (keep a BOM only if the file had one).
    $newBytes = @{}
    foreach ($rel in $writes.Keys) {
        $old = [IO.File]::ReadAllBytes((Get-FullPath $ConfigRoot $rel))
        $body = $Utf8NoBom.GetBytes([string]$writes[$rel])
        if (Test-HasBom $old) { $body = [byte[]](@(0xEF, 0xBB, 0xBF) + $body) }
        $newBytes[$rel] = $body
    }

    # 1. Stage + validate (nothing in config/ is touched yet).
    $stage = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-settings-" + [guid]::NewGuid().ToString("N"))
    try {
        foreach ($rel in $allowed) {
            $dst = Get-FullPath $stage $rel
            New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
            if ($newBytes.ContainsKey($rel)) { [IO.File]::WriteAllBytes($dst, $newBytes[$rel]) }
            else { Copy-Item -LiteralPath (Get-FullPath $ConfigRoot $rel) -Destination $dst }
        }
        $pre = Invoke-Validator $stage
    }
    finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
    if (-not $pre.ok) {
        return (New-Result 422 ([ordered]@{ ok = $false; code = "invalid"; message = "修改后的配置没有通过校验，已停止保存，磁盘上的文件没有任何变化。"; issues = $pre.issues }))
    }

    # 2. Write, read back, validate. The original bytes are kept in memory
    # too: on any failure every written file is put back from them.
    $oldBytes = @{}
    foreach ($rel in $writes.Keys) { $oldBytes[$rel] = [IO.File]::ReadAllBytes((Get-FullPath $ConfigRoot $rel)) }
    $written = [System.Collections.Generic.List[string]]::new()
    $backupProblem = Save-ConfigBackup; if ($backupProblem) { return $backupProblem }
    try {
        foreach ($rel in $writes.Keys) {
            $target = Get-FullPath $ConfigRoot $rel
            $tmp = "$target.saving-$PID.tmp"
            [IO.File]::WriteAllBytes($tmp, $newBytes[$rel])
            Move-Item -LiteralPath $tmp -Destination $target -Force
            $written.Add($rel)
            if ((Get-Sha256 ([IO.File]::ReadAllBytes($target))) -ne (Get-Sha256 $newBytes[$rel])) { throw "回读 $rel 与预期不一致。" }
        }
        $post = Invoke-Validator $ConfigRoot
        if (-not $post.ok) { throw "写入后校验未通过：$($post.issues -join ' | ')" }
    }
    catch {
        $reason = $_.Exception.Message
        $restored = $true
        foreach ($rel in $writes.Keys) {
            $target = Get-FullPath $ConfigRoot $rel
            Remove-Item -LiteralPath "$target.saving-$PID.tmp" -Force -ErrorAction SilentlyContinue
            if (-not $written.Contains($rel)) { continue }
            try {
                [IO.File]::WriteAllBytes($target, $oldBytes[$rel])
                if ((Get-Sha256 ([IO.File]::ReadAllBytes($target))) -ne (Get-Sha256 $oldBytes[$rel])) { $restored = $false }
            }
            catch { $restored = $false }
        }
        $msg = if ($restored) { "保存失败，已自动恢复到保存前的状态。原因：$reason" } else { "保存失败，且自动恢复不完整。请从备份恢复配置文件夹。原因：$reason" }
        return (New-Result 500 ([ordered]@{ ok = $false; code = $(if ($restored) { "rolled_back" } else { "rollback_failed" }); message = $msg }))
    }
    return (New-Result 200 ([ordered]@{ ok = $true; files = @($writes.Keys) }))
}

function Invoke-Switch {
    param($Req)
    $target = [string]$Req.profile
    if ($target -notmatch '^[a-z0-9][a-z0-9-]*$' -or -not (Test-Path -LiteralPath (Join-Path $ProfilesRoot $target) -PathType Container)) {
        return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "没有这个环境：$target" }))
    }
    $blocked = Test-RunWindowBlocked; if ($blocked) { return $blocked }
    $changed = Test-Base $Req.base
    if ($changed.Count) {
        return (New-Result 409 ([ordered]@{ ok = $false; code = "changed"; message = "配置文件在别处被修改过（$($changed -join '、')）。已停止切换，请重新载入。"; files = $changed }))
    }
    # switch-profile.ps1 overwrites the canonicals with the snapshot. Refuse
    # unless canonical == active snapshot and every snapshot is consistent,
    # so a switch can never silently drop an edit.
    $pre = Invoke-Validator $ConfigRoot
    if (-not $pre.ok) {
        return (New-Result 422 ([ordered]@{ ok = $false; code = "unhealthy"; message = "当前配置没有通过一致性检查，切换可能丢失修改，已停止。请先让 Agent 协助修复（见「工程状态」）。"; issues = $pre.issues }))
    }
    $active = [string](Get-ActiveSettings).profile.id
    if ($active -eq $target) { return (New-Result 200 ([ordered]@{ ok = $true; profile = $target; unchanged = $true })) }

    $backupProblem = Save-ConfigBackup; if ($backupProblem) { return $backupProblem }
    $out = @(& pwsh -NoProfile -File $Switcher -Profile $target -ConfigRoot $ConfigRoot -ProfileRoot $ProfilesRoot 2>&1 | ForEach-Object { [string]$_ })
    $code = $LASTEXITCODE
    $post = Invoke-Validator $ConfigRoot
    if ($code -ne 0 -or -not $post.ok) {
        $msg = switch ($code) {
            1 { "目标环境的配置没有通过检查，没有做任何改动。" }
            2 { "切换过程中出错，已自动恢复到原来的环境。" }
            3 { "切换失败且自动恢复失败，请立即让 Agent 协助处理。" }
            default { "切换后的一致性检查没有通过，请让 Agent 协助检查。" }
        }
        return (New-Result 500 ([ordered]@{ ok = $false; code = "switch_failed"; exitCode = $code; message = $msg; output = $out; issues = $post.issues }))
    }
    return (New-Result 200 ([ordered]@{ ok = $true; profile = $target; output = $out }))
}

# ---------------------------------------------------------------
# Environments: timezone lookup, create, delete
# ---------------------------------------------------------------

# POST /api/timezone {iana}: the Windows zone id validate-config needs
# (validator_timezone_id) for an IANA zone.
function Get-TimezoneMapping {
    param($Req)
    $iana = [string]$Req.iana
    $win = $null
    try { $null = [TimeZoneInfo]::FindSystemTimeZoneById($iana) } catch { return (New-Result 400 ([ordered]@{ ok = $false; message = "不认识这个时区：$iana。请填 IANA 时区名，如 Asia/Tokyo。" })) }
    if (-not [TimeZoneInfo]::TryConvertIanaIdToWindowsId($iana, [ref]$win)) { return (New-Result 400 ([ordered]@{ ok = $false; message = "时区 $iana 找不到对应的 Windows 时区。" })) }
    return (New-Result 200 ([ordered]@{ ok = $true; iana = $iana; windows = $win }))
}

function Get-ProfileDirs {
    if (-not (Test-Path -LiteralPath $ProfilesRoot -PathType Container)) { return @() }
    return @(Get-ChildItem -LiteralPath $ProfilesRoot -Directory | Where-Object { -not $_.Name.StartsWith(".") } | Sort-Object Name | ForEach-Object Name)
}

# Same guards as a save (run window, external changes: files and the list of
# environment folders), then: staged copy of config/ with the change must pass
# validate-config, the change is applied, config/ is validated again and the
# change is undone on any failure.
function Invoke-ProfileChange {
    param($Req, [string]$Op)
    $id = [string]$Req.id
    if ($id -cnotmatch '^[a-z0-9][a-z0-9-]*$') { return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "环境 ID 只能用小写字母、数字和连字符，并以字母或数字开头。" })) }
    $dir = Join-Path $ProfilesRoot $id
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($dir)) -ne [IO.Path]::GetFullPath($ProfilesRoot).TrimEnd('\', '/')) { return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "环境路径不合法。" })) }
    $blocked = Test-RunWindowBlocked; if ($blocked) { return $blocked }
    $changed = Test-Base $Req.base
    $dirsNow = Get-ProfileDirs
    if ($null -eq $Req.dirs -or ((@($Req.dirs) | Sort-Object) -join '|') -ne ($dirsNow -join '|')) { $changed.Add("profiles/") }
    if ($changed.Count) { return (New-Result 409 ([ordered]@{ ok = $false; code = "changed"; message = "配置文件在别处被修改过（$($changed -join '、')）。已停止，请重新载入。"; files = $changed })) }
    $pre = Invoke-Validator $ConfigRoot
    if (-not $pre.ok) { return (New-Result 422 ([ordered]@{ ok = $false; code = "unhealthy"; message = "当前配置没有通过一致性检查，已停止。请先修复（见「工程状态」）。"; issues = $pre.issues })) }
    $active = [string](Get-ActiveSettings).profile.id

    $newBytes = @{}
    if ($Op -eq "create") {
        if ($dirsNow -contains $id -or (Test-Path -LiteralPath $dir)) { return (New-Result 409 ([ordered]@{ ok = $false; code = "exists"; message = "已经有 ID 为 $id 的环境。" })) }
        if ($Req.files -isnot [System.Collections.IDictionary]) { return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "缺少新环境的配置。" })) }
        foreach ($name in $CanonicalNames) {
            $text = $Req.files[$name]
            if ($text -isnot [string]) { return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "缺少新环境的 $name。" })) }
            try { $v = $text | ConvertFrom-Json -AsHashtable } catch { return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "新环境的 $name 不是合法 JSON。" })) }
            if ($name -eq $CanonicalNames[0] -and [string]$v.profile.id -cne $id) { return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "新环境配置里的 profile.id 必须是 $id。" })) }
            $newBytes[$name] = $Utf8NoBom.GetBytes($text)
        }
    }
    else {
        if ($dirsNow -notcontains $id) { return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "没有这个环境：$id" })) }
        if ($id -eq $active) { return (New-Result 400 ([ordered]@{ ok = $false; code = "active"; message = "不能删除正在使用的环境。请先切换到其他环境。" })) }
        if ($dirsNow.Count -le 1) { return (New-Result 400 ([ordered]@{ ok = $false; code = "last"; message = "不能删除最后一个环境。" })) }
    }

    # 1. Stage + validate.
    $stage = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-settings-" + [guid]::NewGuid().ToString("N"))
    try {
        foreach ($rel in Get-ConfigFileList) {
            if ($Op -eq "delete" -and $rel.StartsWith("profiles/$id/")) { continue }
            $dst = Get-FullPath $stage $rel
            New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
            Copy-Item -LiteralPath (Get-FullPath $ConfigRoot $rel) -Destination $dst
        }
        if ($Op -eq "create") {
            New-Item -ItemType Directory -Path (Join-Path (Join-Path $stage "profiles") $id) -Force | Out-Null
            foreach ($name in $newBytes.Keys) { [IO.File]::WriteAllBytes((Get-FullPath $stage "profiles/$id/$name"), $newBytes[$name]) }
        }
        $staged = Invoke-Validator $stage
    }
    finally { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    if (-not $staged.ok) { return (New-Result 422 ([ordered]@{ ok = $false; code = "invalid"; message = "改动后的配置没有通过校验，已停止，磁盘上没有任何变化。"; issues = $staged.issues })) }

    # 2. Apply, validate, undo on failure.
    $backupProblem = Save-ConfigBackup; if ($backupProblem) { return $backupProblem }
    $hold = Join-Path $ProfilesRoot (".removing-$id-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    try {
        if ($Op -eq "create") {
            New-Item -ItemType Directory -Path $dir | Out-Null
            foreach ($name in $newBytes.Keys) {
                $target = Join-Path $dir $name
                [IO.File]::WriteAllBytes($target, $newBytes[$name])
                if ((Get-Sha256 ([IO.File]::ReadAllBytes($target))) -ne (Get-Sha256 $newBytes[$name])) { throw "回读 profiles/$id/$name 与预期不一致。" }
            }
        }
        else { Move-Item -LiteralPath $dir -Destination $hold }
        if ($env:DAILY_BRIEF_TEST_PROFILE_FAIL_AFTER_APPLY) { throw "test: simulated failure after apply" }
        $post = Invoke-Validator $ConfigRoot
        if (-not $post.ok) { throw "改动后校验未通过：$($post.issues -join ' | ')" }
        if ($Op -eq "delete") { Remove-Item -LiteralPath $hold -Recurse -Force }
    }
    catch {
        $reason = $_.Exception.Message
        $undone = $true
        try {
            if ($Op -eq "create") { if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force } }
            elseif (Test-Path -LiteralPath $hold) { Move-Item -LiteralPath $hold -Destination $dir }
        }
        catch { $undone = $false }
        if ($undone -and -not (Invoke-Validator $ConfigRoot).ok) { $undone = $false }
        $msg = if ($undone) { "没有完成，已撤销改动。原因：$reason" } else { "没有完成，且撤销不完整，请从备份恢复配置文件夹里的 profiles/。原因：$reason" }
        return (New-Result 500 ([ordered]@{ ok = $false; code = $(if ($undone) { "rolled_back" } else { "rollback_failed" }); message = $msg }))
    }
    return (New-Result 200 ([ordered]@{ ok = $true; op = $Op; id = $id }))
}
# ---------------------------------------------------------------
# Source availability (工程状态 → 来源可用性)
# ---------------------------------------------------------------

# ConvertFrom-Json turns ISO strings into DateTime; send them back as text.
function ConvertTo-IsoText($Value) { if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }; return $Value }

# GET /api/source-health: the last results the daily run stored in
# <status>/source-health.json (news and weather sources). Read-only.
function Get-SourceHealth {
    $path = $null
    try { $path = Join-Path (Resolve-DailyBriefRuntime -Stage collector -SkipConfigCheck).status.root 'source-health.json' }
    catch { return (New-Result 200 ([ordered]@{ ok = $true; available = $false; message = "看不到本机运行配置，读不到每天运行时记录的结果。可以点「立即检查」。" })) }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return (New-Result 200 ([ordered]@{ ok = $true; available = $false; message = "还没有记录：每天采集开始前会检查一次。" })) }
    try { $h = [IO.File]::ReadAllText($path, $Utf8NoBom) | ConvertFrom-Json -AsHashtable }
    catch { return (New-Result 200 ([ordered]@{ ok = $true; available = $false; message = "记录文件无法读取：$($_.Exception.Message)" })) }
    $entries = @(foreach ($k in ($h.Keys | Sort-Object)) {
            $e = $h[$k]
            $kind = if ($k.StartsWith('news:')) { 'news' } else { 'weather' }
            [ordered]@{ key = $k; kind = $kind; name = if ($e.name) { $e.name } else { $k }; state = $e.state; detail = $e.detail; data_time = (ConvertTo-IsoText $e.data_time); checked_at = (ConvertTo-IsoText $e.last_checked); degraded_until = (ConvertTo-IsoText $e.degraded_until) }
        })
    return (New-Result 200 ([ordered]@{ ok = $true; available = $true; entries = $entries }))
}

# POST /api/source-health/check: check the news sources
# (scripts/check-news-sources.ps1 -NoWrite) and every fixed weather source of
# the current environment (Invoke-WsSource, as the 测试 button) now. Nothing
# is stored.
function Invoke-SourceHealthCheck {
    $script = Join-Path $ScriptsDir "check-news-sources.ps1"
    # The result comes back through a UTF-8 file: console output would be
    # decoded with the console code page (GBK on a Chinese Windows console).
    $file = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-news-check-" + [guid]::NewGuid().ToString("N") + ".json")
    try {
        $out = @(& pwsh -NoProfile -File $script -ConfigPath (Join-Path $ConfigRoot $CanonicalNames[0]) -NoWrite -Json -OutFile $file 2>&1 | ForEach-Object { [string]$_ })
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $file)) { return (New-Result 500 ([ordered]@{ ok = $false; message = "检查没有完成：$($out -join ' ')" })) }
        try { $r = [IO.File]::ReadAllText($file, $Utf8NoBom) | ConvertFrom-Json -AsHashtable } catch { return (New-Result 500 ([ordered]@{ ok = $false; message = "检查结果无法读取：$($_.Exception.Message)" })) }
    }
    finally { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
    $sources = [System.Collections.Generic.List[object]]::new()
    foreach ($s in $r.sources) { $s.kind = "news"; $s.data_time = ConvertTo-IsoText $s.data_time; $s.checked_at = ConvertTo-IsoText $s.checked_at; $sources.Add($s) }

    $cfg = Get-ActiveSettings
    try { $today = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::UtcNow, [string]$cfg.validator_timezone_id).ToString("yyyy-MM-dd") }
    catch { $today = [DateTime]::UtcNow.ToString("yyyy-MM-dd") }
    $typeName = @{ tenki_forecast = "tenki.jp 预报"; open_meteo = "Open-Meteo 预报"; jma_warning = "气象厅 JMA 警报"; tenki_warning = "tenki.jp 警报"; soramame = "そらまめ 空气质量测站"; tenki_yellow_sand = "tenki.jp 黄砂" }
    foreach ($loc in @($cfg.weather.locations)) {
        foreach ($src in @(@($loc.forecast_sources) + @($loc.warning_sources) + @($loc.air_sources) + @($loc.dust_sources) | Where-Object { $_ })) {
            $a = Invoke-AnyWeatherSource $src $loc $today ([string]$cfg.timezone)
            $detail = @($a.summary, $a.detail | Where-Object { $_ }) -join " · "
            $label = if ($typeName[[string]$src.type]) { $typeName[[string]$src.type] } else { [string]$src.type }
            if ([string]$src.type -in @($AirSourceTypes + $DustSourceTypes)) { $label += " " + (Get-AirDustSourceLabel $src) }
            $sources.Add([ordered]@{ kind = "weather"; name = "$($loc.display_area) · $label"; state = $a.state; detail = $detail; data_time = $a.data_time; checked_at = (ConvertTo-IsoText $r.checked_at) })
        }
    }
    return (New-Result 200 ([ordered]@{ ok = $true; checked_at = (ConvertTo-IsoText $r.checked_at); sources = @($sources) }))
}
# POST /api/weather-source-test {source, location:{latitude, longitude}}:
# fetch one weather source once, the way scripts/fetch-weather.ps1 would today
# (same fixed addresses and adapters, lib/weather-sources.ps1). Read-only:
# nothing is saved, the health memory is not touched.
function Invoke-WeatherSourceTest {
    param($Req)
    $src = $Req.source
    if ($src -isnot [System.Collections.IDictionary] -or [string]::IsNullOrWhiteSpace([string]$src.type)) {
        return (New-Result 400 ([ordered]@{ ok = $false; code = "bad_request"; message = "缺少要测试的来源。" }))
    }
    $loc = if ($Req.location -is [System.Collections.IDictionary]) { $Req.location } else { @{} }
    $cfg = Get-ActiveSettings
    $zone = [string]$cfg.timezone
    try { $today = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::UtcNow, [string]$cfg.validator_timezone_id).ToString("yyyy-MM-dd") }
    catch { $today = [DateTime]::UtcNow.ToString("yyyy-MM-dd") }
    $a = Invoke-AnyWeatherSource $src $loc $today $zone
    $result = [ordered]@{ date = $today; url = $a.url }
    foreach ($k in 'state', 'request', 'parse', 'valid', 'timely', 'detail', 'data_time', 'summary') { $result[$k] = $a[$k] }
    return (New-Result 200 ([ordered]@{ ok = $true; result = $result }))
}
# One source of any list of a location, with its one-line summary: forecast and
# warning sources through Invoke-WsSource, air-quality stations and yellow-sand
# pages through the brief's own code (lib/air-dust-sources.ps1).
function Invoke-AnyWeatherSource {
    param($Src, $Loc, [string]$Today, [string]$Zone)
    if ([string]$Src.type -in @($AirSourceTypes + $DustSourceTypes)) {
        $a = Test-AirDustSource $Src $Today
        $a.summary = Get-AirDustSummary $a
    }
    else {
        $a = Invoke-WsSource $Src $Loc $Today $Zone 10
        $a.summary = Get-WsSummary $a
    }
    return $a
}
# ---------------------------------------------------------------
# Minimal HTTP/1.1 over TcpListener (loopback only, Connection: close)
# ---------------------------------------------------------------

$Reasons = @{ 200 = "OK"; 400 = "Bad Request"; 403 = "Forbidden"; 404 = "Not Found"; 405 = "Method Not Allowed"; 409 = "Conflict"; 413 = "Payload Too Large"; 422 = "Unprocessable Entity"; 423 = "Locked"; 500 = "Internal Server Error" }

function Read-Request {
    param([System.Net.Sockets.NetworkStream]$Stream)
    $buf = [byte[]]::new(65536)
    $ms = [IO.MemoryStream]::new()
    $latin1 = [Text.Encoding]::Latin1
    $headerEnd = -1
    while ($headerEnd -lt 0) {
        $n = $Stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { return $null }
        $ms.Write($buf, 0, $n)
        $headerEnd = $latin1.GetString($ms.GetBuffer(), 0, [int]$ms.Length).IndexOf("`r`n`r`n")
        if ($headerEnd -lt 0 -and $ms.Length -gt 65536) { return $null }
    }
    $all = $ms.ToArray()
    $lines = $latin1.GetString($all, 0, $headerEnd) -split "`r`n"
    $parts = $lines[0] -split ' '
    $headers = @{}
    foreach ($l in ($lines | Select-Object -Skip 1)) {
        $i = $l.IndexOf(':')
        if ($i -gt 0) { $headers[$l.Substring(0, $i).Trim().ToLowerInvariant()] = $l.Substring($i + 1).Trim() }
    }
    $len = 0
    if ($headers.ContainsKey("content-length")) { $len = [int]$headers["content-length"] }
    if ($len -gt 8MB) { return @{ TooLarge = $true } }
    $body = [IO.MemoryStream]::new()
    $body.Write($all, $headerEnd + 4, $all.Length - $headerEnd - 4)
    while ($body.Length -lt $len) {
        $n = $Stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { break }
        $body.Write($buf, 0, $n)
    }
    return @{ Method = $parts[0]; Path = ($parts[1] -split '\?')[0]; Headers = $headers; Body = $Utf8NoBom.GetString($body.ToArray()) }
}

function Send-Response {
    param([System.Net.Sockets.NetworkStream]$Stream, [int]$Status, [string]$ContentType, [byte[]]$Body)
    $head = "HTTP/1.1 $Status $($Reasons[$Status])`r`nContent-Type: $ContentType`r`nContent-Length: $($Body.Length)`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nReferrer-Policy: no-referrer`r`nConnection: close`r`n`r`n"
    $h = [Text.Encoding]::ASCII.GetBytes($head)
    $Stream.Write($h, 0, $h.Length)
    if ($Body.Length) { $Stream.Write($Body, 0, $Body.Length) }
    $Stream.Flush()
}

function Send-Json {
    param($Stream, [int]$Status, $Object)
    Send-Response $Stream $Status "application/json; charset=utf-8" ($Utf8NoBom.GetBytes((ConvertTo-Json -InputObject $Object -Depth 20 -Compress)))
}

# ---------------------------------------------------------------
# Single instance per config folder: reopen the running window instead.
# ---------------------------------------------------------------

$instanceKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Utf8NoBom.GetBytes($ConfigRoot.ToLowerInvariant()))).Substring(0, 16).ToLowerInvariant()
$InstanceFile = Join-Path ([IO.Path]::GetTempPath()) "daily-brief-settings-$instanceKey.json"

function Get-WindowPrefsPath {
    try { return (Get-SettingsWindowPrefsPath $WindowPrefsFile) } catch { return $null }
}

function Get-WindowPrefs {
    $path = Get-WindowPrefsPath
    if (-not $path) { return (Read-SettingsWindowPrefs '') }
    return (Read-SettingsWindowPrefs $path)
}

# POST /api/window: partial update of browser / open_mode / aspect / scale / last.
function Invoke-WindowPrefs {
    param($Body)
    if ($Body -isnot [System.Collections.IDictionary] -or $Body.Count -eq 0) { return (New-Result 400 @{ ok = $false; message = "请求缺少窗口设置。" }) }
    $check = Test-SettingsWindowUpdate $Body
    if (-not $check.ok) { return (New-Result 400 @{ ok = $false; message = $check.message }) }
    $path = Get-WindowPrefsPath
    if (-not $path) { return (New-Result 500 @{ ok = $false; message = "找不到用户目录，无法保存窗口设置。" }) }
    $prefs = Read-SettingsWindowPrefs $path
    foreach ($k in $check.prefs.Keys) { $prefs[$k] = $check.prefs[$k] }
    Write-SettingsWindowPrefs $path $prefs
    return (New-Result 200 ([ordered]@{ ok = $true; prefs = $prefs }))
}

function Open-AppWindow {
    param([string]$Url)
    # Browser discovery is OS glue shared with the Doctor
    # (scripts/lib/machine-context.ps1); fall back to the system default.
    $prefs = Get-WindowPrefs
    $browser = if ($prefs.browser -ne 'default') { Find-DailyBriefAppBrowser -Prefer $prefs.browser } else { $null }
    if ($browser -and $browser.Name -eq 'firefox') {
        # No app mode in Firefox: a normal window, placed by Firefox itself.
        Start-Process -FilePath $browser.Path -ArgumentList @('-new-window', $Url)
        return
    }
    if ($browser) {
        Start-Process -FilePath $browser.Path -ArgumentList (@("--app=$Url") + (Get-SettingsWindowLaunchArgs $prefs))
        return
    }
    Start-Process $Url
}

if (-not $NoBrowser -and (Test-Path -LiteralPath $InstanceFile)) {
    try {
        $prev = [IO.File]::ReadAllText($InstanceFile, $Utf8NoBom) | ConvertFrom-Json
        $alive = Get-Process -Id ([int]$prev.pid) -ErrorAction SilentlyContinue
        if ($alive) {
            $probe = [System.Net.Sockets.TcpClient]::new()
            $probe.Connect([Net.IPAddress]::Loopback, [int]$prev.port)
            $probe.Close()
            Open-AppWindow ([string]$prev.url)
            exit 0
        }
    }
    catch { }
}

# ---------------------------------------------------------------
# Serve
# ---------------------------------------------------------------

try {
    $listener = [System.Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $Port)
    $listener.Start()
}
catch {
    Show-Fatal "Daily Brief 设置无法启动本机服务：$($_.Exception.Message)"
    exit 1
}
$Port = $listener.LocalEndpoint.Port
$Token = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(24)).ToLowerInvariant()
# The token rides in the URL fragment: never sent in requests or logged.
$Url = "http://127.0.0.1:$Port/#t=$Token"
$AllowedHosts = @("127.0.0.1:$Port", "localhost:$Port")

$info = ConvertTo-Json -Compress -InputObject ([ordered]@{ pid = $PID; port = $Port; token = $Token; url = $Url })
if (-not $NoBrowser) { [IO.File]::WriteAllText($InstanceFile, $info, $Utf8NoBom) }
if ($ReadyFile) { [IO.File]::WriteAllText($ReadyFile, $info, $Utf8NoBom) }

Write-Host "Daily Brief 设置正在运行（仅本机 127.0.0.1:$Port）。关闭设置窗口后会自动退出。"
if (-not $NoBrowser) {
    Open-AppWindow $Url
    # While the window starts: run the validator once so it is compiled and
    # config/'s result is cached; the window's first health check is then
    # immediate. A failure here only means that first check runs the
    # validator itself.
    try { $null = Invoke-Validator $ConfigRoot } catch { }
}

# Open windows: client id -> last request time. A window registers with any
# API call carrying X-Settings-Client and leaves with /api/bye.
$Clients = @{}
$everConnected = $false
$startedAt = Get-Date
$lastSeen = Get-Date

function Test-ShouldExit {
    $now = Get-Date
    foreach ($id in @($Clients.Keys)) {
        if (($now - $Clients[$id]).TotalSeconds -gt $ClientTimeoutSeconds) { $Clients.Remove($id) }
    }
    if ($Clients.Count -gt 0) { return $false }
    if ($everConnected) { return (($now - $lastSeen).TotalSeconds -gt $GraceSeconds) }
    return (($now - $startedAt).TotalSeconds -gt $IdleSeconds)
}

try {
    while ($true) {
        if (-not $listener.Pending()) {
            Start-Sleep -Milliseconds 40
            if (Test-ShouldExit) { break }
            continue
        }
        $client = $listener.AcceptTcpClient()
        $lastSeen = Get-Date
        try {
            $client.ReceiveTimeout = 10000
            $client.SendTimeout = 10000
            $stream = $client.GetStream()
            $req = Read-Request $stream
            if ($null -eq $req) { continue }
            if ($req.TooLarge) { Send-Json $stream 413 @{ ok = $false; message = "请求过大。" }; continue }

            if ($AllowedHosts -notcontains [string]$req.Headers["host"]) {
                Send-Json $stream 403 @{ ok = $false; message = "forbidden host" }; continue
            }

            if ($req.Path.StartsWith("/api/")) {
                if ([string]$req.Headers["x-settings-token"] -cne $Token) { Send-Json $stream 403 @{ ok = $false; message = "forbidden" }; continue }
                $clientId = [string]$req.Headers["x-settings-client"]
                if ($clientId -notmatch '^[0-9a-f]{16,64}$') { $clientId = "" }
                if ($clientId) { $Clients[$clientId] = Get-Date; $everConnected = $true }
                $body = $null
                if ($req.Method -eq "POST" -and $req.Body) {
                    try { $body = $req.Body | ConvertFrom-Json -AsHashtable }
                    catch { Send-Json $stream 400 @{ ok = $false; message = "请求不是合法 JSON。" }; continue }
                }
                $result = $null
                try {
                    $result = switch ("$($req.Method) $($req.Path)") {
                        "GET /api/state" { Get-State }
                        "GET /api/health" { Get-Health }
                        "GET /api/doctor" { Get-Doctor }
                        "POST /api/save" { Invoke-Save $body }
                        "POST /api/switch-profile" { Invoke-Switch $body }
                        "POST /api/weather-source-test" { Invoke-WeatherSourceTest $body }
                        "POST /api/timezone" { Get-TimezoneMapping $body }
                        "GET /api/source-health" { Get-SourceHealth }
                        "POST /api/source-health/check" { Invoke-SourceHealthCheck }
                        "POST /api/profile/create" { Invoke-ProfileChange $body "create" }
                        "POST /api/profile/delete" { Invoke-ProfileChange $body "delete" }
                        "GET /api/window" { New-Result 200 ([ordered]@{ ok = $true; prefs = (Get-WindowPrefs) }) }
                        "POST /api/window" { Invoke-WindowPrefs $body }
                        "POST /api/ping" { New-Result 200 @{ ok = $true } }
                        "POST /api/bye" { if ($clientId) { $Clients.Remove($clientId) }; New-Result 200 ([ordered]@{ ok = $true; openWindows = $Clients.Count }) }
                        default { New-Result 404 @{ ok = $false; message = "not found" } }
                    }
                }
                catch {
                    $result = New-Result 500 ([ordered]@{ ok = $false; code = "server_error"; message = "设置服务内部错误：$($_.Exception.Message)" })
                }
                Send-Json $stream $result.Status $result.Body
                Write-Host ("{0:HH:mm:ss} {1} {2} -> {3} (open windows: {4})" -f (Get-Date), $req.Method, $req.Path, $result.Status, $Clients.Count)
                continue
            }

            if ($req.Method -ne "GET") { Send-Json $stream 405 @{ ok = $false }; continue }
            if (-not $StaticFiles.ContainsKey($req.Path)) { Send-Response $stream 404 "text/plain; charset=utf-8" ($Utf8NoBom.GetBytes("not found")); continue }
            $f = $StaticFiles[$req.Path]
            Send-Response $stream 200 $f[1] ([IO.File]::ReadAllBytes((Join-Path $SettingsDir $f[0])))
        }
        catch {
            Write-Host "request error: $($_.Exception.Message)"
        }
        finally {
            $client.Close()
        }
    }
}
finally {
    $listener.Stop()
    if (-not $NoBrowser) { Remove-Item -LiteralPath $InstanceFile -Force -ErrorAction SilentlyContinue }
}
exit 0

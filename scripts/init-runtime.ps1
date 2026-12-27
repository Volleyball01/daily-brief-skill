#Requires -Version 7.0
<#
.SYNOPSIS
  One-time (and safely repeatable) machine initialization for Daily Brief.

.DESCRIPTION
  Creates or updates this machine's runtime.local.json, then verifies the
  whole local runtime and prints the resolved paths and check results.

  - skill_root is self-discovered and never written to the file.
  - Only data_root, config_root and external tool paths are stored; status /
    evidence / knowledge / archive are derived from data_root at run time.
  - A machine that was never initialized gets a copy of examples/config as its
    personal config. It works in the settings window, but formal runs refuse
    it until you switch to an environment of your own. On an initialized
    machine a missing config is an error; it is never recreated here.
  - Idempotent: when the existing file is already valid and nothing changed,
    it is left untouched (reported as UNCHANGED). Valid existing values are
    kept; only missing/invalid values are asked for or taken from parameters.
  - An existing file is only rewritten with -Update (a backup
    runtime.local.json.<timestamp>.bak is kept next to it); a new file is
    created without ever overwriting one that appears meanwhile.
  - Never guesses paths and never falls back to other locations.
  - Result is verified, not assumed: the file is read back, its real location
    is checked (a packaged app must not have redirected it into private
    storage) and the full runtime is resolved. A packaged process is refused
    when the target lies in the folders Windows redirects for packaged apps.

  File location: $env:DAILY_BRIEF_RUNTIME_CONFIG when set, otherwise the
  machine authority <user home>/.daily-brief/runtime.local.json
  (Windows: %USERPROFILE%\.daily-brief\runtime.local.json).

.PARAMETER DataRoot
  Absolute path of the Daily Brief data directory (the folder that holds
  YYYY-MM/, status/, evidence/, knowledge/, archive/).

.PARAMETER ConfigRoot
  Absolute path of the personal config folder (daily-brief.config.json and
  profiles/), outside the skill. Default: existing value, else
  <user home>/.daily-brief/config on a machine without runtime.local.json.

.PARAMETER EmailCommand
  Absolute path of the email tool script (notify_email.ps1 or equivalent).

.PARAMETER NoEmail
  Configure this machine without an email tool. Briefs can still be
  generated; formal delivery (send-if-ready) will fail closed.

.PARAMETER MachineId
  Label for this machine. Default: existing value, else the computer name.

.PARAMETER CreateDataRoot
  Create DataRoot when it does not exist (new machine, empty data).

.PARAMETER NonInteractive
  Never prompt; a missing required value is an error.

.PARAMETER Update
  Allow rewriting an existing runtime.local.json (values changed by
  parameters or prompts, unknown keys dropped). Without it init refuses to
  change an existing file and lists what would change.

.EXAMPLE
  pwsh -File .\scripts\init-runtime.ps1
.EXAMPLE
  pwsh -File .\scripts\init-runtime.ps1 -DataRoot "D:\Data\daily-brief" -EmailCommand "D:\Tools\email-notify\notify_email.ps1"
#>

param(
    [string]$DataRoot,
    [string]$ConfigRoot,
    [string]$EmailCommand,
    [switch]$NoEmail,
    [string]$MachineId,
    [switch]$CreateDataRoot,
    [switch]$NonInteractive,
    [switch]$Update
)

$ErrorActionPreference = 'Stop'

$libDir = Join-Path $PSScriptRoot 'lib'
. (Join-Path $libDir 'runtime-paths.ps1')
. (Join-Path $libDir 'machine-context.ps1')

function Fail-Init {
    param([string]$Message)
    Write-Output "INIT_FAILED: $Message"
    exit 2
}

function Read-Value {
    param([string]$Prompt)
    if ($NonInteractive.IsPresent) { return $null }
    return (Read-Host -Prompt $Prompt)
}

function Get-NormalizedDir {
    param([string]$Path)
    return [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
}

if ($NoEmail.IsPresent -and -not [string]::IsNullOrWhiteSpace($EmailCommand)) {
    Fail-Init "-NoEmail and -EmailCommand cannot be used together."
}

try {
    $skillRoot = Get-DailyBriefSkillRoot
    $roots = Get-DailyBriefMachineRoots
    $location = Get-DailyBriefRuntimeConfigLocation -Roots $roots
    $context = Get-DailyBriefExecutionContext -Roots $roots
}
catch {
    Fail-Init $_.Exception.Message
}
$configPath = $location.Path

Write-Output "Daily Brief runtime init"
Write-Output "  skill_root (self-discovered): $skillRoot"
Write-Output "  runtime.local.json:           $configPath [$($location.Source)]"
Write-Output "  execution context:            $($context.Packaged)$(if ($context.PackageFullName) { " ($($context.PackageFullName))" })$(if ($roots.Simulated) { ' [SIMULATED roots]' })"

$guard = Test-DailyBriefWriteTarget -Path $configPath -Roots $roots -Context $context
if (-not $guard.Allowed) {
    Fail-Init "refusing to write: $($guard.Reason)"
}

# --- Load existing file (kept values must be valid) -------------------------
$existing = $null
$existingRaw = $null
if (Test-Path -LiteralPath $configPath -PathType Leaf) {
    $existingRaw = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8
    try {
        $existing = $existingRaw | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        Fail-Init "existing runtime.local.json is not valid JSON: '$configPath'. Fix or delete it, then re-run init. It is not overwritten automatically."
    }
    if ($existing -isnot [System.Management.Automation.PSCustomObject]) {
        Fail-Init "existing runtime.local.json is not a JSON object: '$configPath'. Fix or delete it, then re-run init."
    }
}

function Get-ExistingProperty {
    param([object]$Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $null }
    return $prop.Value
}

# --- data_root ----------------------------------------------------------------
$resolvedDataRoot = $null
if (-not [string]::IsNullOrWhiteSpace($DataRoot)) {
    $candidate = $DataRoot
    $candidateSource = 'parameter'
}
else {
    $candidate = [string](Get-ExistingProperty $existing 'data_root')
    $candidateSource = 'existing'
    if ([string]::IsNullOrWhiteSpace($candidate) -or -not (Test-DailyBriefAbsolutePath $candidate) -or -not (Test-Path -LiteralPath $candidate -PathType Container)) {
        if (-not [string]::IsNullOrWhiteSpace($candidate)) {
            Write-Output "  existing data_root is not usable: '$candidate'"
        }
        $candidate = Read-Value "Daily Brief data_root (absolute path of the folder holding YYYY-MM/, status/, evidence/, knowledge/)"
        $candidateSource = 'prompt'
    }
}
if ([string]::IsNullOrWhiteSpace($candidate)) {
    Fail-Init "data_root is required. Pass -DataRoot <absolute path>."
}
$candidate = $candidate.Trim().Trim('"')
if (-not (Test-DailyBriefAbsolutePath $candidate)) {
    Fail-Init "data_root must be an absolute path without placeholders, got '$candidate'."
}
$createDataRootPending = $false
if (-not (Test-Path -LiteralPath $candidate -PathType Container)) {
    if ($CreateDataRoot.IsPresent) {
        # Created only after every check below has passed, so a refused run
        # leaves no directory behind.
        $createDataRootPending = $true
    }
    else {
        Fail-Init "data_root does not exist: '$candidate'. Check the path, or pass -CreateDataRoot for a brand-new empty data directory."
    }
}
$resolvedDataRoot = Get-NormalizedDir $candidate
if (Test-DailyBriefPathInside -Child $resolvedDataRoot -Parent $skillRoot) {
    Fail-Init "data_root '$resolvedDataRoot' is inside the skill directory '$skillRoot'. Keep run data outside the Git working tree."
}
Write-Output "  data_root: $resolvedDataRoot [$candidateSource]"

# --- config_root ----------------------------------------------------------------
$existingConfigRoot = [string](Get-ExistingProperty $existing 'config_root')
if (-not [string]::IsNullOrWhiteSpace($ConfigRoot)) {
    $configCandidate = $ConfigRoot.Trim().Trim('"')
    $configSource = 'parameter'
}
elseif (-not [string]::IsNullOrWhiteSpace($existingConfigRoot)) {
    $configCandidate = $existingConfigRoot
    $configSource = 'existing'
}
elseif ($null -eq $existing) {
    $configCandidate = Join-Path (Split-Path -Parent $location.Authority) 'config'
    $configSource = 'default'
}
else {
    Fail-Init "existing runtime.local.json has no config_root. Move your daily-brief.config.json and profiles/ to a folder outside the skill, then pass -ConfigRoot <that folder> -Update. The example config is not used on an initialized machine."
}
if (-not (Test-DailyBriefAbsolutePath $configCandidate)) {
    Fail-Init "config_root must be an absolute path without placeholders, got '$configCandidate'."
}
$resolvedConfigRoot = Get-NormalizedDir $configCandidate
if (Test-DailyBriefPathInside -Child $resolvedConfigRoot -Parent $skillRoot) {
    Fail-Init "config_root '$resolvedConfigRoot' is inside the skill directory '$skillRoot'. Keep personal config outside the Git working tree."
}
$seedConfigPending = $false
if (-not (Test-Path -LiteralPath (Join-Path $resolvedConfigRoot 'daily-brief.config.json') -PathType Leaf)) {
    if ($null -ne $existing) {
        Fail-Init "no daily-brief.config.json in config_root '$resolvedConfigRoot'. This machine is already initialized, so the config is not recreated: restore it from a backup or pass the right -ConfigRoot."
    }
    if (@(Get-ChildItem -LiteralPath $resolvedConfigRoot -Force -ErrorAction SilentlyContinue).Count -gt 0) {
        Fail-Init "config_root '$resolvedConfigRoot' is not empty but has no daily-brief.config.json. Nothing was overwritten."
    }
    $configGuard = Test-DailyBriefWriteTarget -Path (Join-Path $resolvedConfigRoot 'daily-brief.config.json') -Roots $roots -Context $context
    if (-not $configGuard.Allowed) { Fail-Init "refusing to write: $($configGuard.Reason)" }
    $seedConfigPending = $true
}
Write-Output "  config_root: $resolvedConfigRoot [$configSource]"

# --- email tool -----------------------------------------------------------------
$existingTools = Get-ExistingProperty $existing 'tools'
$existingEmailDeclared = ($null -ne $existingTools -and $existingTools -is [System.Management.Automation.PSCustomObject] -and $null -ne $existingTools.PSObject.Properties['email_command'])
$existingEmail = if ($existingEmailDeclared) { $existingTools.email_command } else { $null }

$resolvedEmail = $null
$emailSource = $null
if ($NoEmail.IsPresent) {
    $resolvedEmail = $null
    $emailSource = 'parameter (-NoEmail)'
}
elseif (-not [string]::IsNullOrWhiteSpace($EmailCommand)) {
    $resolvedEmail = $EmailCommand.Trim().Trim('"')
    $emailSource = 'parameter'
}
elseif ($existingEmailDeclared -and [string]::IsNullOrWhiteSpace([string]$existingEmail)) {
    $resolvedEmail = $null
    $emailSource = 'existing (none)'
}
elseif ($existingEmailDeclared -and (Test-DailyBriefAbsolutePath ([string]$existingEmail)) -and (Test-Path -LiteralPath ([string]$existingEmail) -PathType Leaf)) {
    $resolvedEmail = [string]$existingEmail
    $emailSource = 'existing'
}
else {
    if ($existingEmailDeclared) {
        Write-Output "  existing tools.email_command is not usable: '$existingEmail'"
    }
    if ($NonInteractive.IsPresent) {
        Fail-Init "email tool is not configured. Pass -EmailCommand <absolute path> or -NoEmail."
    }
    $answer = Read-Value "Email tool script (absolute path to notify_email.ps1; leave empty for no email on this machine)"
    if ([string]::IsNullOrWhiteSpace($answer)) {
        $resolvedEmail = $null
        $emailSource = 'prompt (none)'
    }
    else {
        $resolvedEmail = $answer.Trim().Trim('"')
        $emailSource = 'prompt'
    }
}
if ($null -ne $resolvedEmail) {
    if (-not (Test-DailyBriefAbsolutePath $resolvedEmail)) {
        Fail-Init "email command must be an absolute path without placeholders, got '$resolvedEmail'."
    }
    if (-not (Test-Path -LiteralPath $resolvedEmail -PathType Leaf)) {
        Fail-Init "email command does not exist: '$resolvedEmail'."
    }
}
Write-Output "  tools.email_command: $(if ($null -eq $resolvedEmail) { '(none)' } else { $resolvedEmail }) [$emailSource]"

# --- machine_id ---------------------------------------------------------------
if (-not [string]::IsNullOrWhiteSpace($MachineId)) {
    $resolvedMachineId = $MachineId.Trim()
}
elseif (-not [string]::IsNullOrWhiteSpace([string](Get-ExistingProperty $existing 'machine_id'))) {
    $resolvedMachineId = [string]$existing.machine_id
}
else {
    $resolvedMachineId = [System.Environment]::MachineName
}
Write-Output "  machine_id: $resolvedMachineId"

# --- Write only when something changed -----------------------------------------
$now = (Get-Date).ToString('o')
$createdAt = [string](Get-ExistingProperty $existing 'created_at')
if ([string]::IsNullOrWhiteSpace($createdAt)) { $createdAt = $now }

$desired = [ordered]@{
    schema_version = $script:DailyBriefRuntimeSchemaVersion
    machine_id     = $resolvedMachineId
    data_root      = $resolvedDataRoot
    config_root    = $resolvedConfigRoot
    tools          = [ordered]@{ email_command = $resolvedEmail }
    created_at     = $createdAt
    updated_at     = $now
}

$needsWrite = $true
if ($null -ne $existing) {
    $existingKeys = @($existing.PSObject.Properties.Name | Where-Object { -not $_.StartsWith('_') })
    $allowedKeys = @('schema_version', 'machine_id', 'data_root', 'config_root', 'tools', 'created_at', 'updated_at')
    $hasForeignKeys = @($existingKeys | Where-Object { $allowedKeys -notcontains $_ }).Count -gt 0
    $existingToolKeys = if ($null -ne $existingTools -and $existingTools -is [System.Management.Automation.PSCustomObject]) { @($existingTools.PSObject.Properties.Name | Where-Object { -not $_.StartsWith('_') }) } else { @() }
    $hasForeignToolKeys = @($existingToolKeys | Where-Object { $_ -ne 'email_command' }).Count -gt 0
    $existingDataRoot = [string](Get-ExistingProperty $existing 'data_root')
    $sameDataRoot = (-not [string]::IsNullOrWhiteSpace($existingDataRoot)) -and (Test-DailyBriefAbsolutePath $existingDataRoot) -and ((Get-NormalizedDir $existingDataRoot) -eq $resolvedDataRoot)
    $sameConfigRoot = (Test-DailyBriefAbsolutePath $existingConfigRoot) -and ((Get-NormalizedDir $existingConfigRoot) -eq $resolvedConfigRoot)
    $sameEmail = $existingEmailDeclared -and ([string]$existingEmail -eq [string]$resolvedEmail)

    $needsWrite = -not (
        $existing.schema_version -eq $script:DailyBriefRuntimeSchemaVersion -and
        [string]$existing.machine_id -eq $resolvedMachineId -and
        $sameDataRoot -and $sameConfigRoot -and $sameEmail -and
        -not $hasForeignKeys -and -not $hasForeignToolKeys
    )

    # Keep human comments ("_..." keys) across rewrites.
    foreach ($prop in $existing.PSObject.Properties) {
        if ($prop.Name.StartsWith('_')) { $desired[$prop.Name] = $prop.Value }
    }
}

if ($needsWrite -and $null -ne $existing -and -not $Update.IsPresent) {
    $changes = New-Object System.Collections.Generic.List[string]
    if ($existing.schema_version -ne $script:DailyBriefRuntimeSchemaVersion) { $changes.Add("schema_version -> $($script:DailyBriefRuntimeSchemaVersion)") }
    if ([string]$existing.machine_id -ne $resolvedMachineId) { $changes.Add("machine_id '$($existing.machine_id)' -> '$resolvedMachineId'") }
    if (-not $sameDataRoot) { $changes.Add("data_root '$existingDataRoot' -> '$resolvedDataRoot'") }
    if (-not $sameConfigRoot) { $changes.Add("config_root '$existingConfigRoot' -> '$resolvedConfigRoot'") }
    if (-not $sameEmail) { $changes.Add("tools.email_command '$existingEmail' -> '$resolvedEmail'") }
    if ($hasForeignKeys -or $hasForeignToolKeys) { $changes.Add("drop keys that are not allowed") }
    Fail-Init "existing runtime.local.json would change ($($changes -join '; ')). It is not rewritten without -Update; re-run with -Update to apply (a backup is kept next to it)."
}

if ($createDataRootPending) {
    New-Item -ItemType Directory -Path $resolvedDataRoot -Force | Out-Null
    Write-Output "  created data_root: $resolvedDataRoot"
}

if ($seedConfigPending) {
    New-Item -ItemType Directory -Path $resolvedConfigRoot -Force | Out-Null
    Get-ChildItem -LiteralPath (Join-Path (Join-Path $skillRoot 'examples') 'config') | Copy-Item -Destination $resolvedConfigRoot -Recurse
    Write-Output "  created config_root from examples/config: $resolvedConfigRoot"
}

$writeState = 'UNCHANGED'
if ($needsWrite) {
    $dir = Split-Path -Parent $configPath
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $json = $desired | ConvertTo-Json -Depth 5
    $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($json + [Environment]::NewLine)
    $tmp = Join-Path $dir (".runtime.local.json.init-" + [guid]::NewGuid().ToString('N') + ".tmp")
    try {
        [System.IO.File]::WriteAllBytes($tmp, $bytes)
        if ($null -eq $existing) {
            try { [System.IO.File]::Move($tmp, $configPath) }
            catch [System.IO.IOException] { Fail-Init "'$configPath' appeared while init was running; it is not overwritten. Re-run init." }
            $writeState = 'CREATED'
        }
        else {
            $backup = "$configPath.$((Get-Date).ToString('yyyyMMdd-HHmmss')).bak"
            Copy-Item -LiteralPath $configPath -Destination $backup
            Write-Output "  backup of the previous file: $backup"
            Move-Item -LiteralPath $tmp -Destination $configPath -Force
            $writeState = 'UPDATED'
        }
    }
    finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
    $readBack = [System.IO.File]::ReadAllBytes($configPath)
    if (-not [System.Linq.Enumerable]::SequenceEqual([byte[]]$readBack, [byte[]]$bytes)) {
        Fail-Init "read-back of '$configPath' does not match what was written."
    }
}
Write-Output "runtime.local.json: $writeState ($configPath)"

# --- Full verification -----------------------------------------------------------
$checks = New-Object System.Collections.Generic.List[object]
function Add-Check {
    param([string]$Name, [string]$Result, [string]$Detail)
    $checks.Add([pscustomobject]@{ Check = $Name; Result = $Result; Detail = $Detail })
}

# Where did the file really land? (A packaged app must not have redirected it.)
$visibility = Test-DailyBriefRuntimeVisibility -Path $configPath -Roots $roots -Context $context
$visDetail = "$configPath$(if ($visibility.Notes.Count) { ' - ' + ($visibility.Notes -join '; ') })"
if ($visibility.Verdict -eq 'virtualized') {
    # The command must not "succeed" into one app's private storage (the
    # Issue #37 incident). A file created by this run is removed again.
    if ($writeState -eq 'CREATED') {
        Remove-Item -LiteralPath $configPath -Force -ErrorAction SilentlyContinue
        Fail-Init "VIRTUALIZED_WRITE: $visDetail. The file was removed again. Use the default location (user home) or run init from a normal terminal."
    }
    Fail-Init "VIRTUALIZED_WRITE: $visDetail. The previous file is kept as a .bak next to it; use the default location (user home) or run init from a normal terminal."
}
switch ($visibility.Verdict) {
    'shared' { Add-Check 'authority visibility' 'PASS' $visDetail }
    'virtualized' { Add-Check 'authority visibility' 'FAIL' $visDetail }
    default { Add-Check 'authority visibility' 'WARN' "$visDetail. Confirm from a normal terminal: pwsh -File `"$(Join-Path $PSScriptRoot 'doctor.ps1')`"" }
}
if ($location.Overridden) {
    Add-Check 'authority location' 'INFO' "$($script:DailyBriefRuntimeEnvVar) overrides the machine authority '$($location.Authority)' in this process; every Agent / scheduler that runs Daily Brief must set the same variable."
}

$runtime = $null
try {
    $runtime = Resolve-DailyBriefRuntime -Stage 'core' -SkipConfigCheck
    Add-Check 'resolve (core stages)' 'PASS' 'collector / writer / supervisor / recovery / weekly / monthly / archive'
}
catch {
    Add-Check 'resolve (core stages)' 'FAIL' $_.Exception.Message
}

try {
    $null = Resolve-DailyBriefRuntime -Stage 'sender' -SkipConfigCheck
    Add-Check 'resolve (sender stage)' 'PASS' 'email tool available'
    # send-if-ready renders the HTML with email-theme/render_email.py, using `python` and the markdown package.
    # No python at all also stops the email tool's own wrapper; a missing markdown package only loses the layout.
    if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
        Add-Check 'email layout renderer' 'WARN' 'python not found on PATH: neither the layout renderer nor the email tool (notify_email.ps1 runs python) can run.'
    }
    else {
        $mdVersion = $null
        try { $mdVersion = (& python -c "import markdown; print(markdown.__version__)" 2>$null | Select-Object -Last 1) } catch { $mdVersion = $null }
        if ($LASTEXITCODE -eq 0 -and $mdVersion) { Add-Check 'email layout renderer' 'PASS' "python markdown $mdVersion" }
        else { Add-Check 'email layout renderer' 'WARN' 'python cannot import markdown; briefs will be sent in the plain layout (the email tool brings its own copy). Install: python -m pip install --user markdown' }
    }
}
catch {
    Add-Check 'resolve (sender stage)' 'WARN' "formal delivery and recap reminder emails disabled on this machine: $($_.Exception.Message)"
}

if ($null -ne $runtime) {
    foreach ($sub in @(
            @{ Name = 'status'; Path = $runtime.status.root },
            @{ Name = 'evidence'; Path = $runtime.evidence.root },
            @{ Name = 'knowledge'; Path = $runtime.knowledge.root },
            @{ Name = 'archive'; Path = $runtime.output.archive_root })) {
        if (Test-Path -LiteralPath $sub.Path -PathType Container) {
            Add-Check "data dir: $($sub.Name)" 'PASS' $sub.Path
        }
        else {
            Add-Check "data dir: $($sub.Name)" 'INFO' "not present yet (created by the stage that first writes it): $($sub.Path)"
        }
    }

    foreach ($cfgFile in @($runtime.config.brief)) {
        try {
            $cfg = Get-Content -LiteralPath $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            if (Test-DailyBriefExampleConfig $cfg) {
                Add-Check "config: $(Split-Path -Leaf $cfgFile)" 'WARN' (Get-DailyBriefExampleConfigMessage $cfgFile)
            }
            else {
                Assert-DailyBriefFormalConfig -ConfigRoot $runtime.config.root
                Add-Check "config: $(Split-Path -Leaf $cfgFile)" 'PASS' "profile=$($cfg.profile.id) timezone=$($cfg.timezone)"
            }
            try {
                $null = [System.TimeZoneInfo]::FindSystemTimeZoneById([string]$cfg.validator_timezone_id)
                Add-Check "timezone id: $(Split-Path -Leaf $cfgFile)" 'PASS' $cfg.validator_timezone_id
            }
            catch {
                Add-Check "timezone id: $(Split-Path -Leaf $cfgFile)" 'FAIL' "validator_timezone_id '$($cfg.validator_timezone_id)' is not known on this machine"
            }
        }
        catch {
            Add-Check "config: $(Split-Path -Leaf $cfgFile)" 'FAIL' $_.Exception.Message
        }
    }
}

Add-Check 'pwsh version' 'PASS' $PSVersionTable.PSVersion.ToString()

if ($null -ne $runtime) {
    Write-Output ""
    Write-Output "Resolved paths (machine_id=$($runtime.machine_id))"
    $rows = [ordered]@{
        'skill_root'              = $runtime.skill_root
        'data_root / output.root' = $runtime.output.root
        'output.archive_root'     = $runtime.output.archive_root
        'config.root'             = $runtime.config.root
        'status.root'             = $runtime.status.root
        'evidence.root'           = $runtime.evidence.root
        'knowledge.root'          = $runtime.knowledge.root
        'template.path'           = $runtime.template.path
        'validator.path'          = $runtime.validator.path
        'send_if_ready.command'   = $runtime.send_if_ready.command
        'email.command'           = $(if ($null -eq $runtime.email.command) { '(none)' } else { $runtime.email.command })
    }
    foreach ($row in $rows.GetEnumerator()) {
        Write-Output ("  {0,-24} {1}" -f $row.Key, $row.Value)
    }
}

Write-Output ""
Write-Output "Checks"
foreach ($c in $checks) {
    Write-Output ("  [{0,-4}] {1}: {2}" -f $c.Result, $c.Check, $c.Detail)
}

$failed = @($checks | Where-Object { $_.Result -eq 'FAIL' }).Count
Write-Output ""
Write-Output "AUTHORITY_PATH: $configPath"
if ($failed -gt 0) {
    Write-Output "INIT_RESULT: FAIL ($failed failed check(s))"
    exit 1
}
Write-Output "INIT_RESULT: OK"
exit 0

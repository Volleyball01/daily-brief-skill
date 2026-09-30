#Requires -Version 7.0
<#
.SYNOPSIS
  One-time (and safely repeatable) machine initialization for Daily Brief.

.DESCRIPTION
  Creates or updates this machine's runtime.local.json, then verifies the
  whole local runtime and prints the resolved paths and check results.

  - skill_root is self-discovered and never written to the file.
  - Only data_root and external tool paths are stored; status / evidence /
    knowledge / archive are derived from data_root at run time.
  - Idempotent: when the existing file is already valid and nothing changed,
    it is left untouched (reported as UNCHANGED). Valid existing values are
    kept; only missing/invalid values are asked for or taken from parameters.
  - Never guesses paths and never falls back to historical locations.

  File location: $env:DAILY_BRIEF_RUNTIME_CONFIG when set, otherwise
  <ApplicationData>/daily-brief/runtime.local.json
  (Windows: %APPDATA%\daily-brief\runtime.local.json).

.PARAMETER DataRoot
  Absolute path of the Daily Brief data directory (the folder that holds
  YYYY-MM/, status/, evidence/, knowledge/, archive/).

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

.EXAMPLE
  pwsh -File .\scripts\init-runtime.ps1
.EXAMPLE
  pwsh -File .\scripts\init-runtime.ps1 -DataRoot "D:\Data\daily-brief" -EmailCommand "D:\Tools\email-notify\notify_email.ps1"
#>

param(
    [string]$DataRoot,
    [string]$EmailCommand,
    [switch]$NoEmail,
    [string]$MachineId,
    [switch]$CreateDataRoot,
    [switch]$NonInteractive
)

$ErrorActionPreference = 'Stop'

. (Join-Path (Join-Path $PSScriptRoot 'lib') 'runtime-paths.ps1')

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
    $location = Get-DailyBriefRuntimeConfigLocation
}
catch {
    Fail-Init $_.Exception.Message
}
$configPath = $location.Path

Write-Output "Daily Brief runtime init"
Write-Output "  skill_root (self-discovered): $skillRoot"
Write-Output "  runtime.local.json:           $configPath [$($location.Source)]"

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
if (-not (Test-Path -LiteralPath $candidate -PathType Container)) {
    if ($CreateDataRoot.IsPresent) {
        New-Item -ItemType Directory -Path $candidate -Force | Out-Null
        Write-Output "  created data_root: $candidate"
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
    tools          = [ordered]@{ email_command = $resolvedEmail }
    created_at     = $createdAt
    updated_at     = $now
}

$needsWrite = $true
if ($null -ne $existing) {
    $existingKeys = @($existing.PSObject.Properties.Name | Where-Object { -not $_.StartsWith('_') })
    $allowedKeys = @('schema_version', 'machine_id', 'data_root', 'tools', 'created_at', 'updated_at')
    $hasForeignKeys = @($existingKeys | Where-Object { $allowedKeys -notcontains $_ }).Count -gt 0
    $existingToolKeys = if ($null -ne $existingTools -and $existingTools -is [System.Management.Automation.PSCustomObject]) { @($existingTools.PSObject.Properties.Name | Where-Object { -not $_.StartsWith('_') }) } else { @() }
    $hasForeignToolKeys = @($existingToolKeys | Where-Object { $_ -ne 'email_command' }).Count -gt 0
    $existingDataRoot = [string](Get-ExistingProperty $existing 'data_root')
    $sameDataRoot = (-not [string]::IsNullOrWhiteSpace($existingDataRoot)) -and (Test-DailyBriefAbsolutePath $existingDataRoot) -and ((Get-NormalizedDir $existingDataRoot) -eq $resolvedDataRoot)
    $sameEmail = $existingEmailDeclared -and ([string]$existingEmail -eq [string]$resolvedEmail)

    $needsWrite = -not (
        $existing.schema_version -eq $script:DailyBriefRuntimeSchemaVersion -and
        [string]$existing.machine_id -eq $resolvedMachineId -and
        $sameDataRoot -and $sameEmail -and
        -not $hasForeignKeys -and -not $hasForeignToolKeys
    )

    # Keep human comments ("_..." keys) across rewrites.
    foreach ($prop in $existing.PSObject.Properties) {
        if ($prop.Name.StartsWith('_')) { $desired[$prop.Name] = $prop.Value }
    }
}

if ($needsWrite) {
    $dir = Split-Path -Parent $configPath
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $json = $desired | ConvertTo-Json -Depth 5
    $tmp = "$configPath.tmp-$PID"
    [System.IO.File]::WriteAllText($tmp, $json + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $tmp -Destination $configPath -Force
    $writeState = if ($null -eq $existing) { 'CREATED' } else { 'UPDATED' }
}
else {
    $writeState = 'UNCHANGED'
}
Write-Output "runtime.local.json: $writeState ($configPath)"

# --- Full verification -----------------------------------------------------------
$checks = New-Object System.Collections.Generic.List[object]
function Add-Check {
    param([string]$Name, [string]$Result, [string]$Detail)
    $checks.Add([pscustomobject]@{ Check = $Name; Result = $Result; Detail = $Detail })
}

$runtime = $null
try {
    $runtime = Resolve-DailyBriefRuntime -Stage 'core'
    Add-Check 'resolve (core stages)' 'PASS' 'collector / writer / supervisor / recovery / weekly / monthly / archive'
}
catch {
    Add-Check 'resolve (core stages)' 'FAIL' $_.Exception.Message
}

try {
    $null = Resolve-DailyBriefRuntime -Stage 'sender'
    Add-Check 'resolve (sender stage)' 'PASS' 'email tool available'
}
catch {
    Add-Check 'resolve (sender stage)' 'WARN' "formal delivery disabled on this machine: $($_.Exception.Message)"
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

    foreach ($cfgFile in @($runtime.config.brief, $runtime.config.runtime)) {
        try {
            $cfg = Get-Content -LiteralPath $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            Add-Check "config: $(Split-Path -Leaf $cfgFile)" 'PASS' "profile=$($cfg.profile.id) timezone=$($cfg.timezone)"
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
if ($failed -gt 0) {
    Write-Output "INIT_RESULT: FAIL ($failed failed check(s))"
    exit 1
}
Write-Output "INIT_RESULT: OK"
exit 0

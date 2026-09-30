<#
.SYNOPSIS
  Daily Brief local runtime contract: resolve every runtime path for this
  machine, or fail closed.

.DESCRIPTION
  Dot-source this file, then call Resolve-DailyBriefRuntime.

  Resolution order (see SKILL.md "Local Runtime Contract"):
    1. Skill-internal resources (scripts/, templates/, prompt/, config/)
       -> self-discovery from this file's location. Never configured.
    2. Daily Brief data (output / status / evidence / knowledge / archive)
       -> derived from the single `data_root` in runtime.local.json.
    3. External tools (email command)
       -> `tools.*` in runtime.local.json.
    4. Anything missing or invalid
       -> throw "RUNTIME_CONFIG_ERROR: ...". No fallback to historical
          paths, no guessing, no auto-creating replacement directories.

  runtime.local.json location:
    - $env:DAILY_BRIEF_RUNTIME_CONFIG, when set (absolute path to the file);
    - otherwise <ApplicationData>/daily-brief/runtime.local.json
      (Windows: %APPDATA%\daily-brief\runtime.local.json;
       Linux/macOS: ~/.config/daily-brief/runtime.local.json).
    When the env var is set but the file is missing, resolution fails; it
    never falls back to the default location.

  runtime.local.json holds machine-local paths only. It must not contain
  skill_root, derived data directories, or secrets.
#>

$script:DailyBriefRuntimeEnvVar = 'DAILY_BRIEF_RUNTIME_CONFIG'
$script:DailyBriefRuntimeSchemaVersion = 1
$script:DailyBriefLibRoot = $PSScriptRoot

# Stage -> capabilities that must be available. Only the formal sender needs
# the email tool; other stages degrade (brief generated but not sent) and
# send-if-ready fails closed on its own.
$script:DailyBriefStageRequirements = @{
    'core'       = @()
    'collector'  = @()
    'writer'     = @()
    'supervisor' = @()
    'sender'     = @('email')
    'recovery'   = @()
    'weekly'     = @()
    'monthly'    = @()
    'archive'    = @()
    'all'        = @('email')
}

function Get-DailyBriefRuntimeStages {
    return @($script:DailyBriefStageRequirements.Keys | Sort-Object)
}

function New-DailyBriefRuntimeError {
    param([string]$Message)
    return "RUNTIME_CONFIG_ERROR: $Message"
}

function Test-DailyBriefAbsolutePath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if ($Path -match '[<>]') { return $false }
    return [System.IO.Path]::IsPathFullyQualified($Path)
}

function Get-DailyBriefSkillRoot {
    # scripts/lib/runtime-paths.ps1 -> skill root is two levels up.
    $skillRoot = Split-Path -Parent (Split-Path -Parent $script:DailyBriefLibRoot)
    $skillRoot = [System.IO.Path]::GetFullPath($skillRoot)
    if (-not (Test-Path -LiteralPath (Join-Path $skillRoot 'SKILL.md') -PathType Leaf)) {
        throw (New-DailyBriefRuntimeError "skill root self-discovery failed: SKILL.md not found under '$skillRoot'. The scripts/ directory must stay inside the skill directory.")
    }
    return $skillRoot
}

function Get-DailyBriefRuntimeConfigLocation {
    $fromEnv = [System.Environment]::GetEnvironmentVariable($script:DailyBriefRuntimeEnvVar)
    if (-not [string]::IsNullOrWhiteSpace($fromEnv)) {
        if (-not (Test-DailyBriefAbsolutePath $fromEnv)) {
            throw (New-DailyBriefRuntimeError "$($script:DailyBriefRuntimeEnvVar) must be an absolute file path, got '$fromEnv'.")
        }
        return [pscustomobject]@{ Path = $fromEnv; Source = "env:$($script:DailyBriefRuntimeEnvVar)" }
    }

    $appData = [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::ApplicationData)
    if ([string]::IsNullOrWhiteSpace($appData)) {
        throw (New-DailyBriefRuntimeError "cannot determine the user config directory (ApplicationData is empty). Set $($script:DailyBriefRuntimeEnvVar) to the runtime.local.json path.")
    }
    return [pscustomobject]@{
        Path   = (Join-Path (Join-Path $appData 'daily-brief') 'runtime.local.json')
        Source = 'default:user-config-dir'
    }
}

function Test-DailyBriefPathInside {
    param([string]$Child, [string]$Parent)
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $c = [System.IO.Path]::GetFullPath($Child).TrimEnd('\', '/') + $sep
    $p = [System.IO.Path]::GetFullPath($Parent).TrimEnd('\', '/') + $sep
    $comparison = if ($IsWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
    return $c.StartsWith($p, $comparison)
}

function Read-DailyBriefLocalConfig {
    <#
      Parse and validate runtime.local.json. Returns a normalized object:
        machine_id, data_root, email_command (string or $null).
      Throws RUNTIME_CONFIG_ERROR on any problem. Filesystem existence of
      data_root is checked here; the email tool is checked per stage.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$SkillRoot
    )

    $initHint = "Run: pwsh -File `"$(Join-Path (Join-Path $SkillRoot 'scripts') 'init-runtime.ps1')`""

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw (New-DailyBriefRuntimeError "machine-local runtime config not found: '$Path'. This machine has not been initialized. $initHint")
    }

    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        $cfg = $raw | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw (New-DailyBriefRuntimeError "runtime.local.json is not valid JSON: '$Path' ($($_.Exception.Message)). Fix it or re-run init. $initHint")
    }
    if ($null -eq $cfg -or $cfg -isnot [System.Management.Automation.PSCustomObject]) {
        throw (New-DailyBriefRuntimeError "runtime.local.json must be a JSON object: '$Path'.")
    }

    $allowedTop = @('schema_version', 'machine_id', 'data_root', 'tools', 'created_at', 'updated_at')
    $derivedKeys = @('skill_root', 'output_root', 'archive_root', 'status_root', 'evidence_root', 'knowledge_root', 'output', 'status', 'evidence', 'knowledge', 'archive')
    foreach ($name in $cfg.PSObject.Properties.Name) {
        if ($name.StartsWith('_')) { continue }
        if ($derivedKeys -contains $name) {
            throw (New-DailyBriefRuntimeError "runtime.local.json must not contain '$name'. skill_root is self-discovered and data directories are derived from data_root. Remove the key: '$Path'.")
        }
        if ($allowedTop -notcontains $name) {
            throw (New-DailyBriefRuntimeError "runtime.local.json has unknown key '$name' (allowed: $($allowedTop -join ', '); keys starting with '_' are comments). Secrets never belong in this file: '$Path'.")
        }
    }

    if ($cfg.schema_version -ne $script:DailyBriefRuntimeSchemaVersion) {
        throw (New-DailyBriefRuntimeError "runtime.local.json schema_version must be $($script:DailyBriefRuntimeSchemaVersion), got '$($cfg.schema_version)': '$Path'.")
    }

    $machineId = [string]$cfg.machine_id
    if ([string]::IsNullOrWhiteSpace($machineId)) {
        throw (New-DailyBriefRuntimeError "runtime.local.json machine_id is empty: '$Path'. $initHint")
    }

    $dataRoot = [string]$cfg.data_root
    if (-not (Test-DailyBriefAbsolutePath $dataRoot)) {
        throw (New-DailyBriefRuntimeError "runtime.local.json data_root must be an absolute path without placeholders, got '$dataRoot': '$Path'. $initHint")
    }
    if (-not (Test-Path -LiteralPath $dataRoot -PathType Container)) {
        throw (New-DailyBriefRuntimeError "data_root does not exist or is not a directory: '$dataRoot'. Do not create a substitute directory; fix runtime.local.json or re-run init. $initHint")
    }
    $dataRoot = [System.IO.Path]::GetFullPath($dataRoot).TrimEnd('\', '/')
    if (Test-DailyBriefPathInside -Child $dataRoot -Parent $SkillRoot) {
        throw (New-DailyBriefRuntimeError "data_root '$dataRoot' is inside the skill directory '$SkillRoot'. Keep run data outside the Git working tree.")
    }

    $emailCommand = $null
    if ($null -ne $cfg.tools) {
        if ($cfg.tools -isnot [System.Management.Automation.PSCustomObject]) {
            throw (New-DailyBriefRuntimeError "runtime.local.json tools must be an object: '$Path'.")
        }
        foreach ($name in $cfg.tools.PSObject.Properties.Name) {
            if ($name.StartsWith('_')) { continue }
            if ($name -ne 'email_command') {
                throw (New-DailyBriefRuntimeError "runtime.local.json tools has unknown key '$name' (allowed: email_command): '$Path'.")
            }
        }
        $emailValue = $cfg.tools.email_command
        if ($null -ne $emailValue -and -not [string]::IsNullOrWhiteSpace([string]$emailValue)) {
            if (-not (Test-DailyBriefAbsolutePath ([string]$emailValue))) {
                throw (New-DailyBriefRuntimeError "tools.email_command must be an absolute path without placeholders, got '$emailValue': '$Path'.")
            }
            $emailCommand = [string]$emailValue
        }
    }

    return [pscustomobject]@{
        machine_id    = $machineId
        data_root     = $dataRoot
        email_command = $emailCommand
    }
}

function Resolve-DailyBriefRuntime {
    <#
    .SYNOPSIS
      Resolve all runtime paths for one stage, or throw RUNTIME_CONFIG_ERROR.
    .PARAMETER Stage
      core | collector | writer | supervisor | sender | recovery | weekly |
      monthly | archive | all. Only 'sender' and 'all' require the email tool.
    #>
    param(
        [string]$Stage = 'core'
    )

    if (-not $script:DailyBriefStageRequirements.ContainsKey($Stage)) {
        throw (New-DailyBriefRuntimeError "unknown stage '$Stage' (allowed: $((Get-DailyBriefRuntimeStages) -join ', ')).")
    }

    $skillRoot = Get-DailyBriefSkillRoot
    $location = Get-DailyBriefRuntimeConfigLocation
    $local = Read-DailyBriefLocalConfig -Path $location.Path -SkillRoot $skillRoot

    $scriptsDir = Join-Path $skillRoot 'scripts'
    $configDir = Join-Path $skillRoot 'config'
    $promptDir = Join-Path $skillRoot 'prompt'
    $dataRoot = $local.data_root
    $knowledgeRoot = Join-Path $dataRoot 'knowledge'

    $skillFiles = [ordered]@{
        brief_config            = Join-Path $configDir 'daily-brief.config.json'
        runtime_config          = Join-Path $configDir 'daily-runtime.config.json'
        template                = Join-Path (Join-Path $skillRoot 'templates') 'daily-brief.md'
        validator               = Join-Path $scriptsDir 'validate-daily-brief.ps1'
        status_update           = Join-Path $scriptsDir 'update-daily-brief-status.ps1'
        post_write_check        = Join-Path $scriptsDir 'test-brief-written.ps1'
        send_if_ready           = Join-Path $scriptsDir 'send-if-ready.ps1'
        recover                 = Join-Path $scriptsDir 'recover-daily-brief.ps1'
        reviewer_checklist      = Join-Path $promptDir 'reviewer-checklist.md'
        list_weekly_brief_paths = Join-Path $scriptsDir 'list-weekly-brief-paths.ps1'
        append_knowledge        = Join-Path $scriptsDir 'append-knowledge.ps1'
        validate_knowledge      = Join-Path $scriptsDir 'validate-knowledge.ps1'
        notify_desktop          = Join-Path $scriptsDir 'notify-desktop.ps1'
    }
    foreach ($entry in $skillFiles.GetEnumerator()) {
        if (-not (Test-Path -LiteralPath $entry.Value -PathType Leaf)) {
            throw (New-DailyBriefRuntimeError "skill file missing: '$($entry.Value)' ($($entry.Key)). The skill installation is incomplete; re-clone or re-sync the skill.")
        }
    }

    $warnings = New-Object System.Collections.Generic.List[string]
    $emailAvailable = $false
    if ($null -eq $local.email_command) {
        $emailProblem = "tools.email_command is not configured in '$($location.Path)'"
    }
    elseif (-not (Test-Path -LiteralPath $local.email_command -PathType Leaf)) {
        $emailProblem = "tools.email_command does not exist: '$($local.email_command)'"
    }
    else {
        $emailAvailable = $true
        $emailProblem = $null
    }

    if (-not $emailAvailable) {
        if ($script:DailyBriefStageRequirements[$Stage] -contains 'email') {
            throw (New-DailyBriefRuntimeError "stage '$Stage' requires the email tool, but $emailProblem. Do not call any other mail command; fix runtime.local.json or re-run init.")
        }
        $warnings.Add("email unavailable: $emailProblem. Formal delivery (send-if-ready) will fail closed; other stages can still run.")
    }

    return [pscustomobject][ordered]@{
        schema           = 'daily-brief/runtime-resolution@1'
        stage            = $Stage
        machine_id       = $local.machine_id
        local_config     = [pscustomobject][ordered]@{ path = $location.Path; source = $location.Source }
        skill_root       = $skillRoot
        data_root        = $dataRoot
        config           = [pscustomobject][ordered]@{ brief = $skillFiles.brief_config; runtime = $skillFiles.runtime_config }
        output           = [pscustomobject][ordered]@{ root = $dataRoot; archive_root = (Join-Path $dataRoot 'archive') }
        status           = [pscustomobject][ordered]@{ root = (Join-Path $dataRoot 'status'); update_script = $skillFiles.status_update }
        evidence         = [pscustomobject][ordered]@{ root = (Join-Path $dataRoot 'evidence') }
        knowledge        = [pscustomobject][ordered]@{
            root               = $knowledgeRoot
            events_index       = Join-Path $knowledgeRoot 'events.jsonl'
            weather_index      = Join-Path $knowledgeRoot 'weather.jsonl'
            deep_reading_index = Join-Path $knowledgeRoot 'deep_reading.jsonl'
            monthly_index      = Join-Path $knowledgeRoot 'monthly_knowledge.jsonl'
        }
        template         = [pscustomobject][ordered]@{ path = $skillFiles.template }
        validator        = [pscustomobject][ordered]@{ path = $skillFiles.validator }
        post_write_check = [pscustomobject][ordered]@{ script = $skillFiles.post_write_check }
        send_if_ready    = [pscustomobject][ordered]@{ command = $skillFiles.send_if_ready }
        recovery         = [pscustomobject][ordered]@{ command = $skillFiles.recover }
        reviewer         = [pscustomobject][ordered]@{ checklist_path = $skillFiles.reviewer_checklist }
        scripts          = [pscustomobject][ordered]@{
            list_weekly_brief_paths = $skillFiles.list_weekly_brief_paths
            append_knowledge        = $skillFiles.append_knowledge
            validate_knowledge      = $skillFiles.validate_knowledge
            notify_desktop          = $skillFiles.notify_desktop
        }
        email            = [pscustomobject][ordered]@{ command = $local.email_command; available = $emailAvailable }
        warnings         = @($warnings)
    }
}

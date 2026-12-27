<#
.SYNOPSIS
  Daily Brief local runtime contract: resolve every runtime path for this
  machine, or fail closed.

.DESCRIPTION
  Dot-source this file, then call Resolve-DailyBriefRuntime.

  Resolution order (see SKILL.md "Local Runtime Contract"):
    1. Skill-internal resources (scripts/, templates/, prompt/ and the public
       data in config/) -> self-discovery from this file's location. Never
       configured.
    1b. Personal config (daily-brief.config.json, profiles/)
       -> `config_root` in runtime.local.json, always outside the skill.
          Missing, damaged, invalid or still the shipped example: formal runs
          stop. examples/config is never used as a fallback.
    2. Daily Brief data (output / status / evidence / knowledge / archive)
       -> derived from the single `data_root` in runtime.local.json.
    3. External tools (email command)
       -> `tools.*` in runtime.local.json.
    4. Anything missing or invalid
       -> throw "RUNTIME_CONFIG_ERROR: ...". No fallback to historical
          paths, no guessing, no auto-creating replacement directories.

  runtime.local.json location (docs/portable-runtime-and-deployment.md):
    1. $env:DAILY_BRIEF_RUNTIME_CONFIG, when set (absolute path to the file).
       When it is set but the file is missing, resolution fails; it never
       falls back to the default location.
    2. otherwise the machine authority <user home>/.daily-brief/runtime.local.json
       (Windows: %USERPROFILE%\.daily-brief\runtime.local.json). The user home
       is outside the folders Windows redirects for packaged (MSIX) apps, so
       every process of this user - any Agent, Explorer, a plain terminal -
       sees the same file.
    3. nothing else.

  runtime.local.json holds machine-local paths only. It must not contain
  skill_root, derived data directories, or secrets.

  Test seam: $env:DAILY_BRIEF_TEST_ROOTS may name a JSON file that replaces
  the OS folders (user_home / app_data / local_app_data) and the packaged
  identity (package_full_name). Every result built from it is marked
  simulated, and the Doctor flags it; it exists so tests never touch the
  real home or AppData.
#>

$script:DailyBriefRuntimeEnvVar = 'DAILY_BRIEF_RUNTIME_CONFIG'
$script:DailyBriefTestRootsEnvVar = 'DAILY_BRIEF_TEST_ROOTS'
$script:DailyBriefStateDirName = '.daily-brief'
$script:DailyBriefRuntimeFileName = 'runtime.local.json'
$script:DailyBriefRuntimeSchemaVersion = 1
$script:DailyBriefLibRoot = $PSScriptRoot

# Stage -> capabilities that must be available. Only the formal sender and
# the recap reminder (prompt/recap-reminder.md, whose only output is an
# email) need the email tool; other stages degrade (brief generated but not
# sent) and send-if-ready fails closed on its own.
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
    'reminder'   = @('email')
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

function Get-DailyBriefMachineRoots {
    <#
      The OS folders this machine contract depends on. Real values come from
      the OS; $env:DAILY_BRIEF_TEST_ROOTS replaces them (tests only, marked
      Simulated). PackageFullName is filled lazily by
      Get-DailyBriefExecutionContext, not here, so the daily resolver stays
      cheap.
    #>
    $testRoots = [System.Environment]::GetEnvironmentVariable($script:DailyBriefTestRootsEnvVar)
    if (-not [string]::IsNullOrWhiteSpace($testRoots)) {
        if (-not (Test-DailyBriefAbsolutePath $testRoots) -or -not (Test-Path -LiteralPath $testRoots -PathType Leaf)) {
            throw (New-DailyBriefRuntimeError "$($script:DailyBriefTestRootsEnvVar) must be the absolute path of an existing JSON file, got '$testRoots'.")
        }
        try { $sim = Get-Content -LiteralPath $testRoots -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop }
        catch { throw (New-DailyBriefRuntimeError "$($script:DailyBriefTestRootsEnvVar) file is not valid JSON: '$testRoots'.") }
        foreach ($key in @('user_home', 'app_data', 'local_app_data')) {
            $v = [string]$sim.$key
            if (-not [string]::IsNullOrWhiteSpace($v) -and -not (Test-DailyBriefAbsolutePath $v)) {
                throw (New-DailyBriefRuntimeError "$($script:DailyBriefTestRootsEnvVar): '$key' must be an absolute path, got '$v'.")
            }
        }
        if ([string]::IsNullOrWhiteSpace([string]$sim.user_home)) {
            throw (New-DailyBriefRuntimeError "$($script:DailyBriefTestRootsEnvVar): 'user_home' is required.")
        }
        return [pscustomobject]@{
            UserHome        = [string]$sim.user_home
            AppData         = [string]$sim.app_data
            LocalAppData    = [string]$sim.local_app_data
            PackageFullName = $(if ($sim.PSObject.Properties['package_full_name']) { [string]$sim.package_full_name } else { $null })
            # { "<path as seen>": "<final path>" }: reproduces a packaged app's
            # redirected AppData view for tests.
            Redirects       = $(if ($sim.PSObject.Properties['redirects']) { $sim.redirects } else { $null })
            Simulated       = $true
            Source          = "env:$($script:DailyBriefTestRootsEnvVar)"
        }
    }

    $userHome = [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile)
    if ([string]::IsNullOrWhiteSpace($userHome)) { $userHome = $HOME }
    return [pscustomobject]@{
        UserHome        = $userHome
        AppData         = [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::ApplicationData)
        LocalAppData    = [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData)
        PackageFullName = $null
        Redirects       = $null
        Simulated       = $false
        Source          = 'os'
    }
}

function Get-DailyBriefRuntimeAuthorityPath {
    param([object]$Roots = (Get-DailyBriefMachineRoots))
    if ([string]::IsNullOrWhiteSpace($Roots.UserHome) -or -not (Test-DailyBriefAbsolutePath $Roots.UserHome)) {
        throw (New-DailyBriefRuntimeError "cannot determine the user home directory. Set $($script:DailyBriefRuntimeEnvVar) to the runtime.local.json path.")
    }
    return (Join-Path (Join-Path $Roots.UserHome $script:DailyBriefStateDirName) $script:DailyBriefRuntimeFileName)
}

function Get-DailyBriefRuntimeConfigLocation {
    param([object]$Roots = (Get-DailyBriefMachineRoots))
    $authority = Get-DailyBriefRuntimeAuthorityPath -Roots $Roots
    $fromEnv = [System.Environment]::GetEnvironmentVariable($script:DailyBriefRuntimeEnvVar)
    if (-not [string]::IsNullOrWhiteSpace($fromEnv)) {
        if (-not (Test-DailyBriefAbsolutePath $fromEnv)) {
            throw (New-DailyBriefRuntimeError "$($script:DailyBriefRuntimeEnvVar) must be an absolute file path, got '$fromEnv'.")
        }
        return [pscustomobject]@{ Path = $fromEnv; Source = "env:$($script:DailyBriefRuntimeEnvVar)"; Authority = $authority; Overridden = $true; Simulated = $Roots.Simulated }
    }
    return [pscustomobject]@{ Path = $authority; Source = 'default:user-home'; Authority = $authority; Overridden = $false; Simulated = $Roots.Simulated }
}

function Test-DailyBriefPathInside {
    param([string]$Child, [string]$Parent)
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $c = [System.IO.Path]::GetFullPath($Child).TrimEnd('\', '/') + $sep
    $p = [System.IO.Path]::GetFullPath($Parent).TrimEnd('\', '/') + $sep
    $comparison = if ($IsWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
    return $c.StartsWith($p, $comparison)
}

function Resolve-DailyBriefConfigRootValue {
    <# Check the config_root value of a parsed runtime.local.json. #>
    param([object]$LocalConfig, [string]$Path, [string]$SkillRoot)
    $initScript = Join-Path (Join-Path $SkillRoot 'scripts') 'init-runtime.ps1'
    $value = [string]$LocalConfig.config_root
    if ([string]::IsNullOrWhiteSpace($value)) {
        throw (New-DailyBriefRuntimeError "runtime.local.json has no config_root: '$Path'. Personal config lives outside the skill. This machine is already initialized, so nothing is created or replaced automatically. Run: pwsh -File `"$initScript`" -ConfigRoot <folder holding daily-brief.config.json and profiles/> -Update")
    }
    if (-not (Test-DailyBriefAbsolutePath $value)) {
        throw (New-DailyBriefRuntimeError "runtime.local.json config_root must be an absolute path without placeholders, got '$value': '$Path'.")
    }
    $root = [System.IO.Path]::GetFullPath($value).TrimEnd('\', '/')
    if (Test-DailyBriefPathInside -Child $root -Parent $SkillRoot) {
        throw (New-DailyBriefRuntimeError "config_root '$root' is inside the skill directory '$SkillRoot'. Keep personal config outside the Git working tree.")
    }
    if (-not (Test-Path -LiteralPath $root -PathType Container)) {
        throw (New-DailyBriefRuntimeError "config_root does not exist or is not a directory: '$root'. Restore it from a backup or fix runtime.local.json; the example config is never used instead.")
    }
    return $root
}

function Get-DailyBriefConfigRoot {
    <#
      Folder of the personal config on this machine, from config_root in
      runtime.local.json. Throws RUNTIME_CONFIG_ERROR; no fallback. Checks
      only the location, so Settings can still open a config that needs fixing.
    #>
    param([object]$Roots = (Get-DailyBriefMachineRoots))
    $skillRoot = Get-DailyBriefSkillRoot
    $path = (Get-DailyBriefRuntimeConfigLocation -Roots $Roots).Path
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw (New-DailyBriefRuntimeError "machine-local runtime config not found: '$path'. This machine has not been initialized. Run: pwsh -File `"$(Join-Path (Join-Path $skillRoot 'scripts') 'init-runtime.ps1')`"")
    }
    try { $local = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop }
    catch { throw (New-DailyBriefRuntimeError "runtime.local.json is not valid JSON: '$path' ($($_.Exception.Message)).") }
    return (Resolve-DailyBriefConfigRootValue -LocalConfig $local -Path $path -SkillRoot $skillRoot)
}

function Test-DailyBriefExampleConfig {
    <#
      True for the shipped example (examples/config): profile ids starting with
      "example-" are reserved for it. The one check behind both the config
      gate below and send-if-ready.
    #>
    param([object]$Config)
    return ([string]$Config.profile.id).StartsWith('example-', [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-DailyBriefExampleConfigMessage {
    param([string]$Path)
    return "the active config is still the shipped example: '$Path'. Nothing is written or sent with it. Open the settings window, create your own environment and switch to it."
}

function Assert-DailyBriefFormalConfig {
    <#
      Config gate of every formal run: the canonical config exists, parses, is
      not the shipped example and passes scripts/validate-config.ps1. Throws
      RUNTIME_CONFIG_ERROR otherwise.
    #>
    param([Parameter(Mandatory = $true)][string]$ConfigRoot)
    $file = Join-Path $ConfigRoot 'daily-brief.config.json'
    $hint = 'The machine is initialized, so this is a production config problem: restore it from a backup or fix it. Nothing was replaced.'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw (New-DailyBriefRuntimeError "config not found: '$file'. $hint")
    }
    try { $config = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop }
    catch { throw (New-DailyBriefRuntimeError "config is not valid JSON: '$file' ($($_.Exception.Message)). $hint") }
    if ($config -isnot [System.Management.Automation.PSCustomObject]) {
        throw (New-DailyBriefRuntimeError "config is not a JSON object: '$file'. $hint")
    }
    if (Test-DailyBriefExampleConfig $config) {
        throw (New-DailyBriefRuntimeError (Get-DailyBriefExampleConfigMessage $file))
    }
    $result = Invoke-DailyBriefConfigValidation -ConfigRoot $ConfigRoot
    if ($result.ExitCode -ne 0) {
        $detail = @($result.Lines | Where-Object { $_ -match '^(ERROR|USAGE_ERROR)' } | Select-Object -First 3) -join ' | '
        throw (New-DailyBriefRuntimeError "config validation failed for '$ConfigRoot': $detail. $hint")
    }
}

function Read-DailyBriefLocalConfig {
    <#
      Parse and validate runtime.local.json. Returns a normalized object:
        machine_id, data_root, config_root, email_command (string or $null).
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

    $allowedTop = @('schema_version', 'machine_id', 'data_root', 'config_root', 'tools', 'created_at', 'updated_at')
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

    $configRoot = Resolve-DailyBriefConfigRootValue -LocalConfig $cfg -Path $Path -SkillRoot $SkillRoot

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
        config_root   = $configRoot
        email_command = $emailCommand
    }
}

function Resolve-DailyBriefRuntime {
    <#
    .SYNOPSIS
      Resolve all runtime paths for one stage, or throw RUNTIME_CONFIG_ERROR.
    .PARAMETER Stage
      core | collector | writer | supervisor | sender | recovery | weekly |
      monthly | archive | reminder | all. Only 'sender', 'reminder' and 'all'
      require the email tool.
    .PARAMETER SkipConfigCheck
      Init, Doctor and Settings only: resolve paths without the config gate,
      because these tools report or repair the config themselves.
    #>
    param(
        [string]$Stage = 'core',
        [switch]$SkipConfigCheck
    )

    if (-not $script:DailyBriefStageRequirements.ContainsKey($Stage)) {
        throw (New-DailyBriefRuntimeError "unknown stage '$Stage' (allowed: $((Get-DailyBriefRuntimeStages) -join ', ')).")
    }

    $skillRoot = Get-DailyBriefSkillRoot
    $roots = Get-DailyBriefMachineRoots
    $location = Get-DailyBriefRuntimeConfigLocation -Roots $roots
    $local = Read-DailyBriefLocalConfig -Path $location.Path -SkillRoot $skillRoot

    $scriptsDir = Join-Path $skillRoot 'scripts'
    $configRoot = $local.config_root
    if (-not $SkipConfigCheck) { Assert-DailyBriefFormalConfig -ConfigRoot $configRoot }
    $promptDir = Join-Path $skillRoot 'prompt'
    $dataRoot = $local.data_root
    $knowledgeRoot = Join-Path $dataRoot 'knowledge'

    $skillFiles = [ordered]@{
        template                = Join-Path (Join-Path $skillRoot 'templates') 'daily-brief.md'
        validator               = Join-Path $scriptsDir 'validate-daily-brief.ps1'
        status_update           = Join-Path $scriptsDir 'update-daily-brief-status.ps1'
        post_write_check        = Join-Path $scriptsDir 'test-brief-written.ps1'
        send_if_ready           = Join-Path $scriptsDir 'send-if-ready.ps1'
        recover                 = Join-Path $scriptsDir 'recover-daily-brief.ps1'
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
        local_config     = [pscustomobject][ordered]@{ path = $location.Path; source = $location.Source; authority = $location.Authority; simulated = [bool]$location.Simulated }
        skill_root       = $skillRoot
        data_root        = $dataRoot
        config           = [pscustomobject][ordered]@{ root = $configRoot; brief = (Join-Path $configRoot 'daily-brief.config.json'); profiles = (Join-Path $configRoot 'profiles') }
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

# OS glue (final-path checks of the packaged-app redirection). Loading it
# defines functions only; native helpers compile on first use.
. (Join-Path $PSScriptRoot 'machine-context.ps1')
# The config gate runs the validator in this process.
. (Join-Path $PSScriptRoot 'config-validation.ps1')

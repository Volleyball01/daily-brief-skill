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

  runtime.local.json location (docs/portable-runtime-and-deployment.md):
    1. $env:DAILY_BRIEF_RUNTIME_CONFIG, when set (absolute path to the file).
       When it is set but the file is missing, resolution fails; it never
       falls back to the default location.
    2. otherwise the machine authority <user home>/.daily-brief/runtime.local.json
       (Windows: %USERPROFILE%\.daily-brief\runtime.local.json). The user home
       is outside the folders Windows redirects for packaged (MSIX) apps, so
       every process of this user - any Agent, Explorer, a plain terminal -
       sees the same file.
    3. nothing else. Locations used before Issue #37 (%APPDATA%\daily-brief\,
       ~/.config/daily-brief/, and packaged-app private copies under
       %LOCALAPPDATA%\Packages\<package>\LocalCache\Roaming\daily-brief\) are
       detected and reported, never read: scripts/migrate-runtime.ps1 copies
       them to the authority after checking they agree.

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
$script:DailyBriefLegacyDirName = 'daily-brief'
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

# ---------------------------------------------------------------------------
# Legacy locations (before Issue #37) - detected and reported, never read as
# the runtime config.
# ---------------------------------------------------------------------------

function Find-DailyBriefLegacyRuntimeConfigs {
    <#
      Returns every existing legacy runtime.local.json:
        appdata          <ApplicationData>/daily-brief/runtime.local.json
                         (Windows %APPDATA%; Linux/macOS ~/.config)
        package-private  <LocalAppData>/Packages/<package>/LocalCache/Roaming/
                         daily-brief/runtime.local.json - a copy Windows kept
                         private to one packaged (MSIX) app.
      Each real file is reported once. Inside a packaged app's view the
      %APPDATA% path can be that app's private copy (same file, verified by its
      final path); it is then folded into the package-private entry and listed
      in SeenAs instead of being counted as a second, shared copy.
      Read-only.
    #>
    param([object]$Roots = (Get-DailyBriefMachineRoots))
    $found = New-Object System.Collections.Generic.List[object]
    if (($IsWindows -or $Roots.Simulated) -and -not [string]::IsNullOrWhiteSpace($Roots.LocalAppData)) {
        $packages = Join-Path $Roots.LocalAppData 'Packages'
        if (Test-Path -LiteralPath $packages -PathType Container) {
            foreach ($dir in @(Get-ChildItem -LiteralPath $packages -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
                $p = [System.IO.Path]::Combine($dir.FullName, 'LocalCache', 'Roaming', $script:DailyBriefLegacyDirName, $script:DailyBriefRuntimeFileName)
                if (Test-Path -LiteralPath $p -PathType Leaf) { $found.Add([pscustomobject]@{ Kind = 'package-private'; Package = $dir.Name; Path = $p; SeenAs = @() }) }
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($Roots.AppData)) {
        $p = Join-Path (Join-Path $Roots.AppData $script:DailyBriefLegacyDirName) $script:DailyBriefRuntimeFileName
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            $info = Get-DailyBriefRedirectInfo -Path $p -Roots $Roots
            $same = if ($info.Redirected) { @($found | Where-Object { [string]::Equals($_.Path, $info.FinalPath, [System.StringComparison]::OrdinalIgnoreCase) }) } else { @() }
            if ($same.Count) { $same[0].SeenAs = @($same[0].SeenAs) + @($p) }
            elseif ($info.Redirected) { $found.Add([pscustomobject]@{ Kind = 'package-private'; Package = $info.Package; Path = $info.FinalPath; SeenAs = @($p) }) }
            else { $found.Insert(0, [pscustomobject]@{ Kind = 'appdata'; Package = $null; Path = $p; SeenAs = @() }) }
        }
    }
    # Unrolled on purpose: callers wrap with @(), so "none found" is an empty array.
    return $found.ToArray()
}

function Format-DailyBriefLegacyEntry {
    param([Parameter(Mandatory = $true)][object]$Entry)
    $s = $Entry.Path
    if ($Entry.Package) { $s += " (private to packaged app $($Entry.Package)" + $(if (@($Entry.SeenAs).Count) { "; that app's processes see it as $(@($Entry.SeenAs) -join ', ')" } else { '' }) + ")" }
    return $s
}

function Get-DailyBriefRuntimeFingerprint {
    <#
      Parse one runtime.local.json without filesystem checks and reduce it to
      the settings that matter (schema_version, machine_id, data_root,
      tools.email_command). Timestamps and "_" comments are ignored, so two
      copies of the same settings compare equal. Never throws.
    #>
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $obj = [System.Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json -ErrorAction Stop
        if ($obj -isnot [System.Management.Automation.PSCustomObject]) { throw "not a JSON object" }
        $email = if ($null -ne $obj.tools -and $obj.tools -is [System.Management.Automation.PSCustomObject]) { [string]$obj.tools.email_command } else { '' }
        $dataRoot = [string]$obj.data_root
        $norm = [ordered]@{
            schema_version = [string]$obj.schema_version
            machine_id     = [string]$obj.machine_id
            data_root      = $dataRoot.TrimEnd('\', '/')
            email_command  = $email
        }
        return [pscustomobject]@{
            Ok          = $true
            Error       = $null
            Fingerprint = ($norm | ConvertTo-Json -Compress)
            Sha256      = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
            MachineId   = $norm.machine_id
        }
    }
    catch {
        return [pscustomobject]@{ Ok = $false; Error = $_.Exception.Message; Fingerprint = $null; Sha256 = $null; MachineId = $null }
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
      monthly | archive | reminder | all. Only 'sender', 'reminder' and 'all'
      require the email tool.
    #>
    param(
        [string]$Stage = 'core'
    )

    if (-not $script:DailyBriefStageRequirements.ContainsKey($Stage)) {
        throw (New-DailyBriefRuntimeError "unknown stage '$Stage' (allowed: $((Get-DailyBriefRuntimeStages) -join ', ')).")
    }

    $skillRoot = Get-DailyBriefSkillRoot
    $roots = Get-DailyBriefMachineRoots
    $location = Get-DailyBriefRuntimeConfigLocation -Roots $roots
    if (-not $location.Overridden -and -not (Test-Path -LiteralPath $location.Path -PathType Leaf)) {
        # Explain, never read: a legacy copy may be private to one packaged app.
        $legacy = @(Find-DailyBriefLegacyRuntimeConfigs -Roots $roots)
        if ($legacy.Count -gt 0) {
            $list = ($legacy | ForEach-Object { Format-DailyBriefLegacyEntry $_ }) -join '; '
            $migrate = Join-Path (Join-Path $skillRoot 'scripts') 'migrate-runtime.ps1'
            throw (New-DailyBriefRuntimeError "machine-local runtime config not found at the authority location '$($location.Path)'. Found runtime.local.json at a location used before Issue #37, which is not read any more: $list. Run: pwsh -File `"$migrate`" (dry run, explains what it would copy), then add -Apply.")
        }
    }
    $local = Read-DailyBriefLocalConfig -Path $location.Path -SkillRoot $skillRoot

    $scriptsDir = Join-Path $skillRoot 'scripts'
    $configDir = Join-Path $skillRoot 'config'
    $promptDir = Join-Path $skillRoot 'prompt'
    $dataRoot = $local.data_root
    $knowledgeRoot = Join-Path $dataRoot 'knowledge'

    $skillFiles = [ordered]@{
        brief_config            = Join-Path $configDir 'daily-brief.config.json'
        runtime_config          = Join-Path $configDir 'daily-brief.config.json'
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
        local_config     = [pscustomobject][ordered]@{ path = $location.Path; source = $location.Source; authority = $location.Authority; simulated = [bool]$location.Simulated }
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

# OS glue used by the legacy scan (final-path checks). Loading it defines
# functions only; native helpers compile on first use.
. (Join-Path $PSScriptRoot 'machine-context.ps1')

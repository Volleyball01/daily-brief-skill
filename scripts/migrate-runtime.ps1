#Requires -Version 7.0
<#
.SYNOPSIS
  Move this machine's runtime.local.json from a pre-Issue-#37 location to the
  machine authority location. Dry run unless -Apply.

.DESCRIPTION
  Looks for runtime.local.json at the locations used before Issue #37:
    - %APPDATA%\daily-brief\ (Linux/macOS: ~/.config/daily-brief/)
    - %LOCALAPPDATA%\Packages\<package>\LocalCache\Roaming\daily-brief\
      (a copy Windows kept private to one packaged app, e.g. when init ran
      inside a packaged Agent)
  and explains what it found. With -Apply it copies the file byte-for-byte to
  <user home>/.daily-brief/runtime.local.json (or $env:DAILY_BRIEF_RUNTIME_CONFIG)
  when, and only when:
    - the target does not exist yet (it is never overwritten),
    - every legacy copy is valid and they all have the same settings.
  Conflicts and invalid copies fail closed with an explanation. Legacy files
  are never deleted or changed; delete them by hand once the new location
  works. Safe to re-run: after a migration it reports already_migrated.

  Output: human-readable lines, ending with
    MIGRATION_STATE: <state>
  States: nothing_to_migrate | no_legacy | already_migrated | ready (dry run)
          | migrated | conflict | legacy_invalid | target_invalid
          | target_exists | source_changed | refused | failed

  Exit codes: 0 nothing to do / ready / migrated; 1 needs a human decision
  (conflict, invalid, refused, failed); 2 usage or runtime error.

.PARAMETER Apply
  Perform the copy (default: dry run, nothing is written).

.PARAMETER Json
  Print the plan / result as JSON instead of text.

.EXAMPLE
  pwsh -File .\scripts\migrate-runtime.ps1
.EXAMPLE
  pwsh -File .\scripts\migrate-runtime.ps1 -Apply
#>

param(
    [switch]$Apply,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'
$libDir = Join-Path $PSScriptRoot 'lib'
. (Join-Path $libDir 'runtime-paths.ps1')
. (Join-Path $libDir 'machine-context.ps1')
. (Join-Path $libDir 'runtime-migration.ps1')

try {
    $skillRoot = Get-DailyBriefSkillRoot
    $roots = Get-DailyBriefMachineRoots
    $context = Get-DailyBriefExecutionContext -Roots $roots
    $plan = Get-DailyBriefRuntimeMigrationPlan -Roots $roots -SkillRoot $skillRoot
}
catch {
    Write-Output $_.Exception.Message
    Write-Output "MIGRATION_STATE: failed"
    exit 2
}

$applied = $null
if ($Apply.IsPresent -and $plan.State -eq 'ready') {
    $applied = Invoke-DailyBriefRuntimeMigration -Plan $plan -Roots $roots -Context $context -SkillRoot $skillRoot
}
$finalState = if ($applied) { $applied.State } else { $plan.State }

$verify = $null
if ($finalState -eq 'migrated') {
    try {
        $rt = Resolve-DailyBriefRuntime -Stage 'core'
        $verify = [pscustomobject]@{ ok = $true; message = "resolver OK (machine_id=$($rt.machine_id), data_root=$($rt.data_root))" }
    }
    catch {
        $verify = [pscustomobject]@{ ok = $false; message = $_.Exception.Message }
        $finalState = 'failed'
    }
}

$exitCode = switch ($finalState) {
    { $_ -in @('nothing_to_migrate', 'no_legacy', 'already_migrated', 'ready', 'migrated') } { 0 }
    default { 1 }
}

if ($Json.IsPresent) {
    [ordered]@{
        schema           = 'daily-brief/runtime-migration@1'
        state            = $finalState
        applied          = [bool]$Apply.IsPresent
        execution_context = [ordered]@{ platform = $context.Platform; packaged = $context.Packaged; package = $context.PackageFullName; simulated = [bool]$roots.Simulated }
        target           = [ordered]@{ path = $plan.Target; source = $plan.TargetSource; state = $plan.TargetState; error = $plan.TargetError }
        legacy           = @($plan.Legacy | ForEach-Object { [ordered]@{ kind = $_.Kind; package = $_.Package; path = $_.Path; seen_as = @($_.SeenAs); sha256 = $_.Sha256; valid = $_.Valid; error = $_.Error; matches_target = $_.MatchesTarget } })
        source           = $(if ($plan.Source) { $plan.Source.Path } else { $null })
        reasons          = $plan.Reasons
        result           = $(if ($applied) { [ordered]@{ state = $applied.State; message = $applied.Message; visibility = $(if ($applied.Visibility) { $applied.Visibility.Verdict } else { $null }) } } else { $null })
        verify           = $verify
    } | ConvertTo-Json -Depth 6
    exit $exitCode
}

Write-Output "Daily Brief runtime migration$(if ($Apply.IsPresent) { '' } else { ' (dry run)' })"
Write-Output "  execution context: $($context.Packaged)$(if ($context.PackageFullName) { " ($($context.PackageFullName))" })$(if ($roots.Simulated) { ' [SIMULATED roots]' })"
Write-Output "  target:            $($plan.Target) [$($plan.TargetSource)] - $($plan.TargetState)"
if ($plan.Legacy.Count -eq 0) {
    Write-Output "  legacy copies:     none found"
}
else {
    Write-Output "  legacy copies:"
    foreach ($l in $plan.Legacy) {
        $tag = if ($l.Kind -eq 'package-private') { "private to packaged app $($l.Package)$(if (@($l.SeenAs).Count) { "; seen by that app as $(@($l.SeenAs) -join ', ')" })" } else { 'pre-#37 default' }
        $match = if ($null -eq $l.MatchesTarget) { '' } elseif ($l.MatchesTarget) { ', same settings as target' } else { ', DIFFERENT settings from target' }
        Write-Output "    - $($l.Path) [$tag] $(if ($l.Valid) { 'valid' } else { "invalid: $($l.Error)" })$match"
    }
}
foreach ($r in $plan.Reasons) { Write-Output "  -> $r" }
if ($applied) {
    Write-Output "  result: $($applied.State) - $($applied.Message)"
    if ($applied.Visibility) {
        Write-Output "  visibility: $($applied.Visibility.Verdict)$(if ($applied.Visibility.Notes.Count) { ' (' + ($applied.Visibility.Notes -join '; ') + ')' })"
    }
}
elseif ($plan.State -eq 'ready') {
    Write-Output "  Dry run: nothing was written. Re-run with -Apply to copy."
}
if ($verify) { Write-Output "  verify: $($verify.message)" }
if ($finalState -eq 'migrated') {
    Write-Output "  The legacy file was left in place. Delete it by hand after the new location has worked for a while."
}
Write-Output "MIGRATION_STATE: $finalState"
exit $exitCode

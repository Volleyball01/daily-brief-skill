<#
.SYNOPSIS
  Plan and apply the move of runtime.local.json from a pre-Issue-#37
  location to the machine authority location.

.DESCRIPTION
  Dot-source after scripts/lib/runtime-paths.ps1 and
  scripts/lib/machine-context.ps1.

  Semantics (docs/portable-runtime-and-deployment.md, "Migration"):
    - The target is the effective location (DAILY_BRIEF_RUNTIME_CONFIG, else
      the authority <home>/.daily-brief/runtime.local.json).
    - Copies are compared by their settings (schema_version, machine_id,
      data_root, tools.email_command); timestamps and comments are ignored.
    - Copy only when the target does not exist and every legacy copy is valid
      and agrees. Anything else fails closed and is explained.
    - The copy is byte-for-byte, never overwrites (a target that appears in
      the meantime wins), is read back, validated and resolved.
    - Legacy files are never deleted or changed.
    - Re-running after success reports already_migrated and changes nothing.
    - A target that exists but does not pass full validation (unparseable or
      semantically invalid) is target_invalid, whatever the legacy copies say.
#>

function Get-DailyBriefRuntimeMigrationPlan {
    param(
        [object]$Roots = (Get-DailyBriefMachineRoots),
        [string]$SkillRoot = (Get-DailyBriefSkillRoot)
    )
    $location = Get-DailyBriefRuntimeConfigLocation -Roots $Roots
    $target = $location.Path

    $targetState = 'missing'
    $targetFp = $null
    $targetError = $null
    if (Test-Path -LiteralPath $target -PathType Leaf) {
        $targetFp = Get-DailyBriefRuntimeFingerprint -Path $target
        if ($targetFp.Ok) {
            try { $null = Read-DailyBriefLocalConfig -Path $target -SkillRoot $SkillRoot; $targetState = 'valid' }
            catch { $targetState = 'present-invalid'; $targetError = $_.Exception.Message }
        }
        else {
            $targetState = 'unreadable'
            $targetError = $targetFp.Error
        }
    }

    $legacy = foreach ($l in (Find-DailyBriefLegacyRuntimeConfigs -Roots $Roots)) {
        $fp = Get-DailyBriefRuntimeFingerprint -Path $l.Path
        $valid = $false
        $err = $fp.Error
        if ($fp.Ok) {
            try { $null = Read-DailyBriefLocalConfig -Path $l.Path -SkillRoot $SkillRoot; $valid = $true }
            catch { $err = $_.Exception.Message }
        }
        [pscustomobject]@{
            Kind          = $l.Kind
            Package       = $l.Package
            SeenAs        = @($l.SeenAs)
            Path          = $l.Path
            Sha256        = $fp.Sha256
            Fingerprint   = $fp.Fingerprint
            Valid         = $valid
            Error         = $err
            MatchesTarget = $(if ($null -ne $targetFp -and $targetFp.Ok -and $fp.Ok) { $fp.Fingerprint -ceq $targetFp.Fingerprint } else { $null })
        }
    }
    $legacy = @($legacy)

    $reasons = New-Object System.Collections.Generic.List[string]
    $source = $null
    if ($targetState -eq 'unreadable') {
        $state = 'target_invalid'
        $reasons.Add("the file at the target location cannot be parsed ($targetError); fix or remove it by hand. Nothing is copied over it.")
    }
    elseif ($targetState -eq 'present-invalid') {
        # Matching legacy settings prove nothing about a target that does not
        # validate: never report no_legacy / already_migrated for it.
        $state = 'target_invalid'
        $reasons.Add("the file at the target location is not a valid runtime config ($targetError); fix it by hand. Nothing is copied over it.")
    }
    elseif ($targetState -ne 'missing') {
        if ($legacy.Count -eq 0) {
            $state = 'no_legacy'
            $reasons.Add("the target exists and no legacy copy was found.")
        }
        elseif (@($legacy | Where-Object { $_.MatchesTarget -ne $true }).Count -eq 0) {
            $state = 'already_migrated'
            $reasons.Add("every legacy copy has the same settings as the target; the legacy files are kept and can be deleted by hand once you are satisfied.")
        }
        else {
            $state = 'conflict'
            foreach ($l in ($legacy | Where-Object { $_.MatchesTarget -ne $true })) {
                $reasons.Add("legacy copy '$($l.Path)' has different settings from the target '$target' (or cannot be parsed). The target stays authoritative; decide by hand which settings are right.")
            }
        }
    }
    else {
        if ($legacy.Count -eq 0) {
            $state = 'nothing_to_migrate'
            $reasons.Add("no runtime.local.json at the target and no legacy copy; initialize this machine with scripts/init-runtime.ps1.")
        }
        elseif (@($legacy | Where-Object { -not $_.Valid }).Count -gt 0) {
            $state = 'legacy_invalid'
            foreach ($l in ($legacy | Where-Object { -not $_.Valid })) { $reasons.Add("legacy copy '$($l.Path)' is not a valid runtime config: $($l.Error)") }
        }
        elseif (@($legacy | Select-Object -ExpandProperty Fingerprint -Unique).Count -gt 1) {
            $state = 'conflict'
            $reasons.Add("the legacy copies have different settings: $(($legacy | ForEach-Object { $_.Path }) -join '; '). Decide by hand which one is right, then run scripts/init-runtime.ps1 with those values.")
        }
        else {
            $state = 'ready'
            # Prefer the copy normal processes see over a packaged-app private one.
            $source = @($legacy | Sort-Object @{ Expression = { if ($_.Kind -eq 'appdata') { 0 } else { 1 } } }, Path)[0]
            $reasons.Add("all $($legacy.Count) legacy cop$(if ($legacy.Count -eq 1) { 'y' } else { 'ies' }) agree and are valid; '$($source.Path)' would be copied to '$target'.")
        }
    }

    return [pscustomobject]@{
        State        = $state
        Target       = $target
        TargetSource = $location.Source
        TargetState  = $targetState
        TargetError  = $targetError
        Authority    = $location.Authority
        Legacy       = $legacy
        Source       = $source
        Reasons      = @($reasons)
        Simulated    = [bool]$Roots.Simulated
    }
}

function Invoke-DailyBriefRuntimeMigration {
    <#
      Apply a plan in state 'ready'. Returns { State, Target, Source, Sha256,
      Visibility, Message }. State: migrated | target_exists | source_changed |
      refused | failed. Never overwrites, never deletes the legacy file.
    #>
    param(
        [Parameter(Mandatory = $true)][object]$Plan,
        [object]$Roots = (Get-DailyBriefMachineRoots),
        [object]$Context = (Get-DailyBriefExecutionContext -Roots $Roots),
        [string]$SkillRoot = (Get-DailyBriefSkillRoot)
    )
    $result = { param($s, $m, $vis) [pscustomobject]@{ State = $s; Target = $Plan.Target; Source = $(if ($Plan.Source) { $Plan.Source.Path } else { $null }); Sha256 = $(if ($Plan.Source) { $Plan.Source.Sha256 } else { $null }); Visibility = $vis; Message = $m } }
    if ($Plan.State -ne 'ready') { return (& $result 'refused' "plan state is '$($Plan.State)', nothing to apply." $null) }

    $guard = Test-DailyBriefWriteTarget -Path $Plan.Target -Roots $Roots -Context $Context
    if (-not $guard.Allowed) { return (& $result 'refused' $guard.Reason $null) }

    if (Test-Path -LiteralPath $Plan.Target) { return (& $result 'target_exists' "'$($Plan.Target)' appeared after the plan was made; it is not overwritten. Re-run to compare." $null) }

    $bytes = [System.IO.File]::ReadAllBytes($Plan.Source.Path)
    $sha = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
    if ($sha -ne $Plan.Source.Sha256) { return (& $result 'source_changed' "'$($Plan.Source.Path)' changed after the plan was made; re-run to re-check." $null) }

    $dir = Split-Path -Parent $Plan.Target
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = Join-Path $dir (".runtime.local.json.migrate-" + [guid]::NewGuid().ToString('N') + ".tmp")
    try {
        [System.IO.File]::WriteAllBytes($tmp, $bytes)
        try {
            # No-overwrite move: a target created in the meantime wins.
            [System.IO.File]::Move($tmp, $Plan.Target)
        }
        catch [System.IO.IOException] {
            return (& $result 'target_exists' "'$($Plan.Target)' appeared while copying; it is not overwritten. Re-run to compare." $null)
        }
    }
    finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }

    # Where it really landed comes first: a redirected copy must not be left
    # behind looking like a success.
    $vis = Test-DailyBriefRuntimeVisibility -Path $Plan.Target -Roots $Roots -Context $Context
    if ($vis.Verdict -eq 'virtualized') {
        Remove-Item -LiteralPath $Plan.Target -Force -ErrorAction SilentlyContinue
        return (& $result 'failed' "the copy landed in a packaged app's private storage and was removed again: $($vis.Notes -join '; ')" $vis)
    }
    $back = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.IO.File]::ReadAllBytes($Plan.Target))).ToLowerInvariant()
    if ($back -ne $sha) { return (& $result 'failed' "read-back of '$($Plan.Target)' does not match the source; inspect it by hand." $null) }
    try { $null = Read-DailyBriefLocalConfig -Path $Plan.Target -SkillRoot $SkillRoot }
    catch { return (& $result 'failed' "the copied file does not validate: $($_.Exception.Message)" $null) }

    return (& $result 'migrated' "copied byte-for-byte; the legacy file is unchanged." $vis)
}

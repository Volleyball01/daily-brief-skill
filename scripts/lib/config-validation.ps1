<#
.SYNOPSIS
  Runs scripts/validate-config.ps1 inside the calling process, with a
  content-fingerprint cache (Issue #58).

.DESCRIPTION
  Dot-source, then call Invoke-DailyBriefConfigValidation -ConfigRoot <dir>.
  Same contract as `pwsh -NoProfile -File scripts/validate-config.ps1
  -ConfigRoot <dir> 2>&1`: returns
    ExitCode  0 PASS / 1 FAIL / 2 usage error or the check did not complete
    Lines     the validator's output lines (ERROR / WARN / CONFIG_VALIDATION ...)
    Cached    $true when the result was reused (see below)

  Why in-process: a child pwsh costs its start-up plus the validator's cold
  start on every call (~1 s). In a long-lived process (the settings server)
  later calls run warm (~0.3 s), and the Doctor saves a process.

  Cache: a validation result depends only on what the validator reads, so a
  PASS / FAIL result is reused while the SHA-256 fingerprint of all of that is
  unchanged: the config root path, the validator script and rules file
  bytes, the name and bytes of every file directly in the config root, the
  name of every directory under profiles/ and the name and bytes of every
  file directly in them. The fingerprint is taken before and after a run and
  the result is cached only if both agree, so a file written during the run
  is never paired with a stale result. Exit 2 / exceptions are never cached.
  Any change to config/, the rules or the validator re-runs it.

  The validator's process-wide side effect ([Console]::OutputEncoding) and
  $global:LASTEXITCODE are restored afterwards. An exception from the
  validator becomes exit 2 ("did not complete"), never a FAIL.
#>

$script:DailyBriefValidatorPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'validate-config.ps1'
$script:DailyBriefValidatorRulesPath = Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'settings') 'config-rules.json'
# Kept across dot-sourcing (lib/doctor.ps1 loads this file too).
if ($null -eq $script:DailyBriefConfigValidationCache) {
    $script:DailyBriefConfigValidationCache = [System.Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
}
$script:DailyBriefConfigValidationCacheSize = 8

function Get-DailyBriefConfigFingerprint {
    param([string]$ConfigRoot)
    $hash = [System.Security.Cryptography.IncrementalHash]::CreateHash([System.Security.Cryptography.HashAlgorithmName]::SHA256)
    $utf8 = [System.Text.Encoding]::UTF8
    $addText = { param([string]$s) $b = $utf8.GetBytes($s + [char]0); $hash.AppendData($b) }
    $addFile = {
        param([string]$label, [string]$path)
        & $addText $label
        if ([IO.File]::Exists($path)) { $b = [IO.File]::ReadAllBytes($path); & $addText ([string]$b.Length); $hash.AppendData($b) }
        else { & $addText '<missing>' }
    }
    try {
        & $addText ([IO.Path]::GetFullPath($ConfigRoot))
        & $addFile 'validator' $script:DailyBriefValidatorPath
        & $addFile 'rules' $script:DailyBriefValidatorRulesPath
        if (-not [IO.Directory]::Exists($ConfigRoot)) { & $addText '<no-root>' }
        else {
            foreach ($f in @([IO.Directory]::GetFiles($ConfigRoot) | Sort-Object -CaseSensitive)) { & $addFile ('f:' + [IO.Path]::GetFileName($f)) $f }
            $profiles = Join-Path $ConfigRoot 'profiles'
            if ([IO.File]::Exists($profiles)) { & $addText '<profiles-is-file>' }
            if ([IO.Directory]::Exists($profiles)) {
                foreach ($d in @([IO.Directory]::GetDirectories($profiles) | Sort-Object -CaseSensitive)) {
                    & $addText ('d:' + [IO.Path]::GetFileName($d))
                    foreach ($f in @([IO.Directory]::GetFiles($d) | Sort-Object -CaseSensitive)) { & $addFile ('p:' + [IO.Path]::GetFileName($f)) $f }
                }
            }
        }
        return [Convert]::ToHexString($hash.GetHashAndReset())
    }
    catch {
        return $null   # unreadable: do not cache
    }
    finally {
        $hash.Dispose()
    }
}

function Invoke-DailyBriefConfigValidation {
    param([Parameter(Mandatory = $true)][string]$ConfigRoot)
    $cache = $script:DailyBriefConfigValidationCache
    $before = Get-DailyBriefConfigFingerprint $ConfigRoot
    if ($null -ne $before -and $cache.Contains($before)) {
        $hit = $cache[$before]
        return [ordered]@{ ExitCode = $hit.ExitCode; Lines = @($hit.Lines); Cached = $true }
    }

    $savedEncoding = try { [Console]::OutputEncoding } catch { $null }
    $savedExit = $global:LASTEXITCODE
    $lines = @()
    $code = 2
    try {
        $global:LASTEXITCODE = 0
        $lines = @(& $script:DailyBriefValidatorPath -ConfigRoot $ConfigRoot 2>&1 | ForEach-Object { [string]$_ })
        $code = [int]$global:LASTEXITCODE
    }
    catch {
        $lines = @($lines) + @("USAGE_ERROR: validator did not complete: $($_.Exception.Message)")
        $code = 2
    }
    finally {
        # Equals, not CodePage: UTF-8 with and without a BOM share code page 65001.
        try { if ($null -ne $savedEncoding -and -not [Console]::OutputEncoding.Equals($savedEncoding)) { [Console]::OutputEncoding = $savedEncoding } } catch { }
        $global:LASTEXITCODE = $savedExit
    }

    if (($code -eq 0 -or $code -eq 1) -and $null -ne $before -and $before -eq (Get-DailyBriefConfigFingerprint $ConfigRoot)) {
        $cache[$before] = [PSCustomObject]@{ ExitCode = $code; Lines = $lines }
        while ($cache.Count -gt $script:DailyBriefConfigValidationCacheSize) { $cache.RemoveAt(0) }
    }
    return [ordered]@{ ExitCode = $code; Lines = $lines; Cached = $false }
}

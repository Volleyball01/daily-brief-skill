param()

# Issue #58 — in-process config validation (scripts/lib/config-validation.ps1).
#
# The settings server and the Doctor run scripts/validate-config.ps1 inside
# their own process and reuse a result while nothing it reads has changed.
# These tests pin that contract:
#   - same exit code and output lines as `pwsh -File validate-config.ps1`;
#   - an unchanged config/ is answered from the cache, any change to a file,
#     a file name in a profile directory, or the rules re-runs the validator;
#   - a validator that throws or exits 2 is "did not complete" (exit 2) and is
#     never cached;
#   - the caller's $LASTEXITCODE and console encoding survive.

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$validator = Join-Path $repoRoot "scripts/validate-config.ps1"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-config-validation-" + [guid]::NewGuid().ToString("N"))

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}

function New-Workspace {
    param([string]$Name)
    $dir = Join-Path $tempRoot $Name
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item -Path (Join-Path $repoRoot "config/*") -Destination $dir -Recurse -Force
    $backup = Join-Path $dir ".backup"
    if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
    return $dir
}

function Invoke-Child {
    param([string]$Root)
    $out = @(& pwsh -NoProfile -File $validator -ConfigRoot $Root 2>&1 | ForEach-Object { [string]$_ })
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Lines = $out }
}

function Assert-SameAsChild {
    param([string]$Case, [string]$Root)
    $child = Invoke-Child $Root
    $inproc = Invoke-DailyBriefConfigValidation -ConfigRoot $Root
    Assert-True ($inproc.ExitCode -eq $child.ExitCode) "${Case}: in-process exit $($inproc.ExitCode) must equal child exit $($child.ExitCode)."
    Assert-True ((@($inproc.Lines) -join "`n") -ceq (@($child.Lines) -join "`n")) "${Case}: in-process output must equal the child's.`nchild:`n$($child.Lines -join "`n")`nin-process:`n$($inproc.Lines -join "`n")"
    return $inproc
}

. (Join-Path $repoRoot "scripts/lib/config-validation.ps1")

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    # Same result as the command line, PASS and FAIL.
    $ws = New-Workspace "same"
    $r = Assert-SameAsChild "clean workspace" $ws
    Assert-True ($r.ExitCode -eq 0) "clean workspace must pass. $($r.Lines -join ' | ')"
    $bad = New-Workspace "bad"
    $brief = Join-Path $bad "daily-brief.config.json"
    [IO.File]::WriteAllText($brief, [IO.File]::ReadAllText($brief).Replace('"dedupe_days": 7,', '"dedupe_days": 9,'), $utf8NoBom)
    $r = Assert-SameAsChild "drifted workspace" $bad
    Assert-True ($r.ExitCode -eq 1 -and ($r.Lines -join ' ') -match 'canonical-snapshot-drift') "drifted workspace must fail with canonical-snapshot-drift."
    Write-Output "PASS: in-process result equals pwsh -File (exit code and every line)"

    # Issue #66: the replaced air_station / yellow_sand_url fields are errors, not silently ignored.
    $old = New-Workspace "removed-fields"
    foreach ($f in @(Get-ChildItem -LiteralPath $old -Recurse -Filter "daily-brief.config.json")) {
        $t = [IO.File]::ReadAllText($f.FullName)
        if ($t -notmatch '"air_sources"') { continue }
        $t = $t.Replace('"air_sources": [', '"air_station": { "code": "27212010", "name": "八尾站" }, "yellow_sand_url": "https://tenki.jp/yellow-sand/6/30/", "air_sources": [')
        [IO.File]::WriteAllText($f.FullName, $t, $utf8NoBom)
    }
    $r = Assert-SameAsChild "removed fields" $old
    $text = $r.Lines -join ' '
    Assert-True ($r.ExitCode -eq 1 -and $text -match 'weather-location-air-station-removed' -and $text -match 'weather-location-yellow-sand-url-removed' -and $text -match 'air_sources' -and $text -match 'dust_sources') "old air_station / yellow_sand_url must fail and name the new fields. $text"
    Write-Output "PASS: replaced weather fields fail validation and point to the new lists"

    # Cache: unchanged -> reused; any change -> re-run.
    $first = Invoke-DailyBriefConfigValidation -ConfigRoot $ws
    $again = Invoke-DailyBriefConfigValidation -ConfigRoot $ws
    Assert-True ($again.Cached -and $again.ExitCode -eq $first.ExitCode -and ($again.Lines -join "`n") -ceq ($first.Lines -join "`n")) "unchanged config/ must be answered from the cache with the same result."

    $canon = Join-Path $ws "daily-brief.config.json"
    $orig = [IO.File]::ReadAllBytes($canon)
    [IO.File]::WriteAllText($canon, [IO.File]::ReadAllText($canon).Replace('"dedupe_days": 7,', '"dedupe_days": 8,'), $utf8NoBom)
    $r = Invoke-DailyBriefConfigValidation -ConfigRoot $ws
    Assert-True (-not $r.Cached -and $r.ExitCode -eq 1) "a changed canonical must be re-validated (and fail). $($r.Lines -join ' | ')"
    [IO.File]::WriteAllBytes($canon, $orig)
    $r = Invoke-DailyBriefConfigValidation -ConfigRoot $ws
    Assert-True ($r.ExitCode -eq 0) "restored canonical must pass again."

    $active = ([IO.File]::ReadAllText($canon) | ConvertFrom-Json).profile.id
    $stray = Join-Path $ws "profiles/$active/notes.txt"
    [IO.File]::WriteAllText($stray, "x", $utf8NoBom)
    $r = Invoke-DailyBriefConfigValidation -ConfigRoot $ws
    Assert-True (-not $r.Cached -and $r.ExitCode -eq 1 -and ($r.Lines -join ' ') -match 'profile-dir-files') "a new file in a profile directory must be re-validated."
    Remove-Item -LiteralPath $stray
    $emptyProfile = Join-Path $ws "profiles/zz-empty"
    New-Item -ItemType Directory -Path $emptyProfile | Out-Null
    $r = Invoke-DailyBriefConfigValidation -ConfigRoot $ws
    Assert-True (-not $r.Cached -and $r.ExitCode -eq 1 -and ($r.Lines -join ' ') -match 'profile-dir-files') "a new profile directory must be re-validated."
    Remove-Item -LiteralPath $emptyProfile

    $fp = Get-DailyBriefConfigFingerprint $ws
    $savedRules = $DailyBriefValidatorRulesPath
    $rulesCopy = Join-Path $tempRoot "rules.json"
    Copy-Item -LiteralPath $savedRules -Destination $rulesCopy
    $DailyBriefValidatorRulesPath = $rulesCopy
    $fpCopy = Get-DailyBriefConfigFingerprint $ws
    [IO.File]::AppendAllText($rulesCopy, " ")
    $fpChanged = Get-DailyBriefConfigFingerprint $ws
    $DailyBriefValidatorRulesPath = $savedRules
    Assert-True ($fp -eq $fpCopy -and $fpCopy -ne $fpChanged) "the fingerprint must follow the rules file bytes."
    Assert-True ((Get-DailyBriefConfigFingerprint $ws) -ne (Get-DailyBriefConfigFingerprint $bad)) "different config roots must never share a result."
    Write-Output "PASS: results are reused only while config/, the rules and the validator are unchanged"

    # A validator that throws or cannot complete: exit 2, never cached.
    $savedValidator = $DailyBriefValidatorPath
    $throwing = Join-Path $tempRoot "throwing-validator.ps1"
    # It also switches the console to UTF-8 without a BOM, as the real one does.
    [IO.File]::WriteAllText($throwing, 'param([string]$ConfigRoot) $ErrorActionPreference = "Stop"; try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch { }; Write-Output "partial"; throw "boom"', $utf8NoBom)
    $DailyBriefValidatorPath = $throwing
    $global:LASTEXITCODE = 7
    $callerEncoding = try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($true); [Console]::OutputEncoding } catch { $null }
    $r1 = Invoke-DailyBriefConfigValidation -ConfigRoot $ws
    Assert-True ($global:LASTEXITCODE -eq 7) "the caller's LASTEXITCODE must survive."
    # Same code page (65001) either way, so only Equals tells them apart.
    if ($null -ne $callerEncoding) {
        Assert-True ([Console]::OutputEncoding.Equals($callerEncoding)) "the caller's console encoding (UTF-8 with BOM) must be restored after an exception."
    }
    $r2 = Invoke-DailyBriefConfigValidation -ConfigRoot $ws
    Assert-True ($r1.ExitCode -eq 2 -and ($r1.Lines -join ' ') -match 'USAGE_ERROR: validator did not complete: boom') "a throwing validator must be exit 2 'did not complete', not a FAIL. $($r1.Lines -join ' | ')"
    Assert-True (-not $r2.Cached) "a validator exception must not be cached."
    $usage = Join-Path $tempRoot "usage-validator.ps1"
    [IO.File]::WriteAllText($usage, 'param([string]$ConfigRoot) Write-Output "USAGE_ERROR: nope"; exit 2', $utf8NoBom)
    $DailyBriefValidatorPath = $usage
    $null = Invoke-DailyBriefConfigValidation -ConfigRoot $ws
    $r = Invoke-DailyBriefConfigValidation -ConfigRoot $ws
    Assert-True ($r.ExitCode -eq 2 -and -not $r.Cached) "exit 2 must not be cached."
    $DailyBriefValidatorPath = $savedValidator
    Write-Output "PASS: a validator that does not complete is exit 2 and never cached"

    Write-Output ""
    Write-Output "All config-validation tests PASS."
    Write-Output "PASS"
    exit 0
}
catch {
    Write-Output $_.Exception.Message
    Write-Output "FAIL"
    exit 1
}
finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}

# migrate-knowledge-schema.ps1
#
# Upgrades historical knowledge JSONL files (weather.jsonl, deep_reading.jsonl,
# events.jsonl, monthly_knowledge.jsonl) to the canonical schema defined in
# scripts/lib/knowledge-schema.ps1.
#
# Default mode is PREVIEW: it reads the files and reports, per file,
#   - total lines, unchanged (already canonical), convertible, unresolved
#   - detected schema variants: "canonical", "legacy[<non-canonical keys>]"
#     or "canonical-keys-invalid-values" (right keys, wrong types/values)
#   - every field mapping that would be applied, with counts
#   - every unresolved line with its reasons
# Nothing is written in preview mode.
#
# Migration only normalizes; it never reinterprets facts:
#   - renames documented legacy aliases (e.g. weather -> condition,
#     temp_high -> high_c, reason -> why_it_matters); an alias whose canonical
#     field is also present must carry an identical value, else unresolved
#   - converts unambiguous numeric strings ("32", "-1.5") to numbers
#   - drops optional fields whose value is null
#   - drops legacy derived fields (week, recap_date) only when the record's
#     own date implies them; inconsistent values stay unresolved
#   - removes blank lines (they hold no data and block append-knowledge.ps1)
#   - removes a later line whose dedup key AND canonical content are identical
#     to an earlier line (exact duplicate, no information lost)
# Provenance is never guessed: a missing source_file / created_from is
# reported as unresolved. Same dedup key with different content is reported
# as duplicate_key_conflict (unresolved). Unresolved and malformed lines are
# never interpreted or modified: their record text is written back unchanged
# (the rewritten file as a whole is normalized to UTF-8 no BOM + LF line
# endings). Distinct records are never deleted.
#
# -Apply is all-or-nothing by default: if the analysis finds ANY unresolved
# line in ANY file, it refuses (exit 1) and writes nothing, so a knowledge
# directory never ends up half canonical / half legacy by accident. The
# intended flow is: preview until unresolved=0 -> -Apply -> validate with
# 0 violations. -AllowPartial is an explicit opt-in to rewrite the
# convertible lines anyway and leave unresolved lines in place.
#
# When writing, only files with changes are rewritten. Before ANY file is
# touched, a preflight re-reads every file to be written and compares it with
# the bytes captured during analysis; if any differs (modified concurrently),
# the whole apply is refused (exit 1) with no file, backup or temp written.
# Only then is each file copied to "<file>.<timestamp>.pre-migration.bak" in
# the same directory, written to a temp file and atomically replaced. This
# guards against detected concurrent edits, not against a crash mid-write.
# Re-running after a successful apply changes nothing.
#
# Test seam (tests only): $env:DAILY_BRIEF_TEST_MIGRATE_AFTER_ANALYSIS may name
# a .ps1 that is invoked with -Dir after analysis and before the preflight, to
# simulate a concurrent modification deterministically.
#
# .PARAMETER Dir
#   Knowledge directory containing the target .jsonl files.
#
# .PARAMETER Apply
#   Actually rewrite the files (refused while unresolved lines exist).
#
# .PARAMETER AllowPartial
#   With -Apply: also write when unresolved lines exist (they stay unchanged).
#
# .PARAMETER ReportFile
#   Optional path for a JSON copy of the report (UTF-8 no BOM). Must not exist.
#
# .EXAMPLE
#   .\migrate-knowledge-schema.ps1 -Dir "<runtime.knowledge.root>"
#   .\migrate-knowledge-schema.ps1 -Dir "<runtime.knowledge.root>" -Apply

param(
    [Parameter(Mandatory = $true)]
    [string]$Dir,

    [switch]$Apply,

    [switch]$AllowPartial,

    [string]$ReportFile
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "lib\knowledge-schema.ps1")

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

if (-not (Test-Path -LiteralPath $Dir -PathType Container)) {
    Write-Error "Directory does not exist: $Dir"
    exit 1
}
if ($AllowPartial -and -not $Apply) {
    Write-Error "-AllowPartial only makes sense together with -Apply."
    exit 1
}
if ($ReportFile -and (Test-Path -LiteralPath $ReportFile)) {
    Write-Error "ReportFile already exists (refusing to overwrite): $ReportFile"
    exit 1
}

function Test-SameJsonValue {
    param($A, $B)
    return ((ConvertTo-Json -InputObject $A -Compress -Depth 6) -ceq (ConvertTo-Json -InputObject $B -Compress -Depth 6))
}

function Invoke-NormalizeRecord {
    # Returns @{ Record; Mappings; Issues } for one parsed, non-canonical record.
    param([string]$Kind, $Record)

    $schema = Get-KnowledgeSchema $Kind
    $defs = @{}
    foreach ($d in $schema.Fields) { $defs[$d.Name] = $d }
    $aliases = $script:KnowledgeLegacyAliases[$Kind]
    $derived = $script:KnowledgeLegacyDerivedFields[$Kind]

    $work = [ordered]@{}
    foreach ($p in $Record.PSObject.Properties) { $work[$p.Name] = $p.Value }
    $mappings = @()
    $issues = @()

    foreach ($alias in @($aliases.Keys)) {
        if (-not $work.Contains($alias)) { continue }
        $target = $aliases[$alias]
        $value = $work[$alias]
        $targetDef = $defs[$target]
        if ($targetDef.Type -eq 'string[]' -and $value -isnot [array]) {
            $issues += ("{0} -> {1}: value is not an array; not converted (ambiguous)" -f $alias, $target)
            continue
        }
        if ($targetDef.Type -eq 'string' -and $value -isnot [string]) {
            $issues += ("{0} -> {1}: value is not a string; not converted" -f $alias, $target)
            continue
        }
        if ($work.Contains($target)) {
            if (Test-SameJsonValue $value $work[$target]) {
                $work.Remove($alias)
                $mappings += ("drop {0} (duplicate of {1})" -f $alias, $target)
            }
            else {
                $issues += ("{0} conflicts with existing {1} (different values)" -f $alias, $target)
            }
            continue
        }
        $work.Remove($alias)
        $work[$target] = $value
        $mappings += ("{0} -> {1}" -f $alias, $target)
    }

    foreach ($name in @($work.Keys)) {
        $def = $defs[$name]
        if ($null -eq $def) { continue }
        $value = $work[$name]
        if ($null -eq $value) {
            if (-not $def.Required) {
                $work.Remove($name)
                $mappings += ("drop null optional {0}" -f $name)
            }
            continue
        }
        if ($value -is [string]) {
            $text = $value.Trim()
            if ($def.Type -eq 'number' -and $text -match '^-?\d+(\.\d+)?$') {
                if ($text -match '^-?\d+$') { $work[$name] = [long]$text }
                else { $work[$name] = [double]::Parse($text, [Globalization.CultureInfo]::InvariantCulture) }
                $mappings += ("{0}: numeric string -> number" -f $name)
            }
            elseif ($def.Type -eq 'integer' -and $text -match '^-?\d+$') {
                $work[$name] = [long]$text
                $mappings += ("{0}: numeric string -> integer" -f $name)
            }
        }
    }

    $probe = [pscustomobject]$work
    foreach ($f in $derived) {
        if (-not $work.Contains($f)) { continue }
        if (Test-KnowledgeLegacyDerivedField -Field $f -Value $work[$f] -Record $probe) {
            $work.Remove($f)
            $mappings += ("drop derived {0}" -f $f)
        }
        else {
            $issues += ("derived field {0}='{1}' is not implied by the record date; kept" -f $f, $work[$f])
        }
    }

    return @{ Record = [pscustomobject]$work; Mappings = $mappings; Issues = $issues }
}

function Get-FilePlan {
    # Analyzes one knowledge file; never writes.
    param([string]$Kind, [string]$Path)

    $originalBytes = [IO.File]::ReadAllBytes($Path)
    $lines = [IO.File]::ReadAllLines($Path, $utf8NoBom)
    $canonicalNames = @((Get-KnowledgeSchema $Kind).Fields | ForEach-Object { $_.Name })
    $variants = [ordered]@{}
    $entries = @()

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        $entry = @{ Line = $i + 1; Original = $line; Status = ''; Output = $line; Record = $null; Canonical = $null; Mappings = @(); Reasons = @() }
        $entries += $entry
        if ([string]::IsNullOrWhiteSpace($line)) {
            $entry.Status = 'blank'
            continue
        }
        try {
            $obj = ConvertFrom-KnowledgeJsonLine $line
        }
        catch {
            $entry.Status = 'unresolved'
            $entry.Reasons = @("malformed JSON: " + $_.Exception.Message)
            continue
        }
        $entry.Record = $obj

        $extra = @()
        if ($obj -is [System.Management.Automation.PSCustomObject]) {
            $extra = @($obj.PSObject.Properties.Name | Where-Object { $canonicalNames -cnotcontains $_ } | Sort-Object -CaseSensitive)
        }
        $violations = @(Get-KnowledgeRecordViolations -Kind $Kind -Record $obj)
        $variant = if ($violations.Count -eq 0) { 'canonical' } elseif ($extra.Count -gt 0) { 'legacy[' + ($extra -join ',') + ']' } else { 'canonical-keys-invalid-values' }
        $variants[$variant] = 1 + [int]$variants[$variant]

        if ($violations.Count -eq 0) {
            $entry.Status = 'unchanged'
            $entry.Canonical = ConvertTo-KnowledgeJsonLine -Kind $Kind -Record $obj
            continue
        }
        if ($obj -isnot [System.Management.Automation.PSCustomObject]) {
            $entry.Status = 'unresolved'
            $entry.Reasons = @("line is not a JSON object")
            continue
        }

        $result = Invoke-NormalizeRecord -Kind $Kind -Record $obj
        $after = @(Get-KnowledgeRecordViolations -Kind $Kind -Record $result.Record)
        if ($result.Issues.Count -eq 0 -and $after.Count -eq 0) {
            $entry.Status = 'converted'
            $entry.Record = $result.Record
            $entry.Canonical = ConvertTo-KnowledgeJsonLine -Kind $Kind -Record $result.Record
            $entry.Output = $entry.Canonical
            $entry.Mappings = $result.Mappings
        }
        else {
            $entry.Status = 'unresolved'
            $entry.Reasons = @($result.Issues) + @($after | ForEach-Object { Format-KnowledgeViolation $_ })
        }
    }

    # Dedup on the post-migration records: identical duplicates are removed,
    # anything else with the same key is unresolved (never silently merged).
    $keyNames = (Get-KnowledgeSchema $Kind).DedupKeys -join '+'
    $seen = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($entry in $entries) {
        if ($null -eq $entry.Record) { continue }
        $key = Get-KnowledgeDedupKey -Kind $Kind -Record $entry.Record
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $entry
            continue
        }
        $first = $seen[$key]
        if ($null -ne $entry.Canonical -and $null -ne $first.Canonical -and $entry.Canonical -ceq $first.Canonical) {
            $entry.Status = 'duplicate_removed'
            $entry.Reasons = @("identical to line {0}" -f $first.Line)
            continue
        }
        $code = if ($null -ne $entry.Canonical -and $null -ne $first.Canonical) { 'duplicate_key_conflict' } else { 'duplicate_key' }
        if ($entry.Status -ne 'unresolved') {
            $entry.Status = 'unresolved'
            $entry.Output = $entry.Original
            $entry.Mappings = @()
        }
        $entry.Reasons = @($entry.Reasons) + @("{0} {1}: same key as line {2} ({3})" -f $code, $keyNames, $first.Line, (Format-KnowledgeDedupKey -Kind $Kind -Record $entry.Record))
    }

    $mappingCounts = [ordered]@{}
    foreach ($entry in $entries | Where-Object { $_.Status -eq 'converted' }) {
        foreach ($m in $entry.Mappings) { $mappingCounts[$m] = 1 + [int]$mappingCounts[$m] }
    }
    $count = { param($s) @($entries | Where-Object { $_.Status -eq $s }).Count }
    $output = @($entries | Where-Object { $_.Status -notin @('blank', 'duplicate_removed') } | ForEach-Object { $_.Output })

    return [ordered]@{
        file              = [IO.Path]::GetFileName($Path)
        kind              = $Kind
        path              = $Path
        lines             = $lines.Count
        unchanged         = (& $count 'unchanged')
        convertible       = (& $count 'converted')
        unresolved        = (& $count 'unresolved')
        blank_removed     = (& $count 'blank')
        duplicate_removed = (& $count 'duplicate_removed')
        variants          = $variants
        mappings          = $mappingCounts
        unresolved_lines  = @($entries | Where-Object { $_.Status -eq 'unresolved' } | ForEach-Object { [ordered]@{ line = $_.Line; reasons = @($_.Reasons) } })
        removed_duplicates = @($entries | Where-Object { $_.Status -eq 'duplicate_removed' } | ForEach-Object { [ordered]@{ line = $_.Line; reason = $_.Reasons[0] } })
        written           = $false
        backup            = $null
        _bytes            = $originalBytes
        _output           = $output
    }
}

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$mode = if ($Apply -and $AllowPartial) { 'apply-partial' } elseif ($Apply) { 'apply' } else { 'preview' }
Write-Output ("mode={0} dir={1}" -f $mode, $Dir)
if (-not $Apply) {
    Write-Output "preview only: no file will be changed (pass -Apply to write)"
}

$plans = @()
foreach ($kind in Get-KnowledgeKinds) {
    $path = Join-Path $Dir (Get-KnowledgeSchema $kind).FileName
    if (Test-Path -LiteralPath $path) {
        $plans += Get-FilePlan -Kind $kind -Path $path
    }
}

foreach ($plan in $plans) {
    Write-Output ""
    Write-Output ("== {0} (kind={1}) ==" -f $plan.file, $plan.kind)
    Write-Output ("lines={0} unchanged={1} convertible={2} unresolved={3} blank_removed={4} duplicate_removed={5}" -f $plan.lines, $plan.unchanged, $plan.convertible, $plan.unresolved, $plan.blank_removed, $plan.duplicate_removed)
    Write-Output "variants:"
    foreach ($v in $plan.variants.Keys) { Write-Output ("  {0}: {1}" -f $v, $plan.variants[$v]) }
    if ($plan.mappings.Count -gt 0) {
        Write-Output "mappings:"
        foreach ($m in $plan.mappings.Keys) { Write-Output ("  {0}: {1}" -f $m, $plan.mappings[$m]) }
    }
    if ($plan.duplicate_removed -gt 0) {
        Write-Output "exact duplicates (removed):"
        foreach ($d in $plan.removed_duplicates) { Write-Output ("  line {0}: {1}" -f $d.line, $d.reason) }
    }
    if ($plan.unresolved -gt 0) {
        Write-Output "unresolved (not interpreted or modified):"
        foreach ($u in $plan.unresolved_lines) { Write-Output ("  line {0}: {1}" -f $u.line, ($u.reasons -join '; ')) }
    }
}

$totals = [ordered]@{ lines = 0; unchanged = 0; convertible = 0; unresolved = 0; blank_removed = 0; duplicate_removed = 0 }
foreach ($plan in $plans) {
    foreach ($k in @($totals.Keys)) { $totals[$k] += $plan[$k] }
}
Write-Output ""
Write-Output ("total lines={0} unchanged={1} convertible={2} unresolved={3} mode={4}" -f $totals.lines, $totals.unchanged, $totals.convertible, $totals.unresolved, $mode)

$failed = $false
$refused = $false
if ($Apply) {
    if ($totals.unresolved -gt 0 -and -not $AllowPartial) {
        $refused = $true
        Write-Output ("REFUSED: {0} unresolved line(s); no file was changed. Resolve them and preview again until unresolved=0 (or pass -AllowPartial to knowingly leave them in place)." -f $totals.unresolved)
    }
    else {
        $toWrite = @($plans | Where-Object { ($_.convertible + $_.blank_removed + $_.duplicate_removed) -gt 0 })
        if ($env:DAILY_BRIEF_TEST_MIGRATE_AFTER_ANALYSIS) {
            & $env:DAILY_BRIEF_TEST_MIGRATE_AFTER_ANALYSIS -Dir $Dir
        }
        # Preflight: every file to be written must still match its analyzed bytes.
        $changed = @()
        foreach ($plan in $toWrite) {
            $current = if (Test-Path -LiteralPath $plan.path) { [Convert]::ToBase64String([IO.File]::ReadAllBytes($plan.path)) } else { $null }
            if ($current -cne [Convert]::ToBase64String($plan._bytes)) {
                $changed += $plan.file
            }
        }
        if ($changed.Count -gt 0) {
            $failed = $true
            Write-Output ("REFUSED: {0} changed after analysis; no file was changed. Re-run the preview." -f ($changed -join ', '))
            $toWrite = @()
        }
        foreach ($plan in $toWrite) {
            $backup = "{0}.{1}.pre-migration.bak" -f $plan.path, $timestamp
            [IO.File]::WriteAllBytes($backup, $plan._bytes)
            $tmp = "{0}.{1}.migrating.tmp" -f $plan.path, $timestamp
            $text = if ($plan._output.Count -gt 0) { ($plan._output -join "`n") + "`n" } else { "" }
            [IO.File]::WriteAllText($tmp, $text, $utf8NoBom)
            [IO.File]::Move($tmp, $plan.path, $true)
            $plan.written = $true
            $plan.backup = $backup
            Write-Output ("written: {0} (backup: {1})" -f $plan.file, [IO.Path]::GetFileName($backup))
        }
    }
}

if ($ReportFile) {
    $files = foreach ($plan in $plans) {
        $copy = [ordered]@{}
        foreach ($k in $plan.Keys) { if (-not $k.StartsWith('_') -and $k -ne 'path') { $copy[$k] = $plan[$k] } }
        $copy
    }
    $report = [ordered]@{ mode = $mode; dir = $Dir; refused = $refused; files = @($files); totals = $totals }
    [IO.File]::WriteAllText($ReportFile, ($report | ConvertTo-Json -Depth 8), $utf8NoBom)
}

if ($refused -or $failed) {
    exit 1
}
exit 0

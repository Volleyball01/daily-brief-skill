# validate-knowledge.ps1
#
# Validates the knowledge JSONL files in a directory line by line against the
# canonical schema in scripts/lib/knowledge-schema.ps1:
#   weather.jsonl, deep_reading.jsonl, events.jsonl, monthly_knowledge.jsonl
#
# Every problem is reported as one line:
#   <filename>:<lineno>: [<kind>] Invalid JSON line: <reason>
#   <filename>:<lineno>: [<kind>] <code> <field>: <reason>
# where <code> is missing_field | unknown_field | type | value | provenance |
# duplicate_key (same key; identical content, or a legacy line involved) |
# duplicate_key_conflict (same key, different canonical content).
# Then one summary line per present file and a total:
#   lines=<n> invalid=<lines with any problem> violations=<problems>
#
# Exit code: 0 when every line of every present target file is canonical,
# 1 when any line is invalid (or the directory does not exist). Missing files
# are skipped. Historical data written before the schema gate is expected to
# fail here; preview the upgrade with scripts/migrate-knowledge-schema.ps1
# (which does not depend on this validator passing).
#
# .PARAMETER Dir
#   Knowledge directory containing the target .jsonl files.
#
# .EXAMPLE
#   .\validate-knowledge.ps1 -Dir "<runtime.knowledge.root>"

param(
    [Parameter(Mandatory = $true)]
    [string]$Dir
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "lib\knowledge-schema.ps1")

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

if (-not (Test-Path -LiteralPath $Dir)) {
    Write-Error "Directory does not exist: $Dir"
    exit 1
}

$invalidCount = 0
$violationCount = 0
$checkedLines = 0
foreach ($kind in Get-KnowledgeKinds) {
    $name = (Get-KnowledgeSchema $kind).FileName
    $path = Join-Path $Dir $name
    if (-not (Test-Path -LiteralPath $path)) {
        continue
    }
    $seenKeys = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $fileInvalid = 0
    $lines = [IO.File]::ReadAllLines($path, $utf8NoBom)
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $checkedLines++
        $lineNo = $i + 1
        try {
            $obj = ConvertFrom-KnowledgeJsonLine $lines[$i]
        }
        catch {
            Write-Output ("{0}:{1}: [{2}] Invalid JSON line: {3}" -f $name, $lineNo, $kind, $_.Exception.Message)
            $fileInvalid++
            $violationCount++
            continue
        }
        $problems = @(Get-KnowledgeRecordViolations -Kind $kind -Record $obj | ForEach-Object { Format-KnowledgeViolation $_ })
        $canonical = if ($problems.Count -eq 0) { ConvertTo-KnowledgeJsonLine -Kind $kind -Record $obj } else { $null }
        $key = Get-KnowledgeDedupKey -Kind $kind -Record $obj
        $keyNames = (Get-KnowledgeSchema $kind).DedupKeys -join '+'
        if ($seenKeys.ContainsKey($key)) {
            $first = $seenKeys[$key]
            if ($null -ne $canonical -and $null -ne $first.Canonical -and $canonical -cne $first.Canonical) {
                $problems += ("duplicate_key_conflict {0}: same key as line {1} with different content" -f $keyNames, $first.Line)
            }
            else {
                $problems += ("duplicate_key {0}: same key as line {1}" -f $keyNames, $first.Line)
            }
        }
        else {
            $seenKeys[$key] = @{ Line = $lineNo; Canonical = $canonical }
        }
        foreach ($p in $problems) {
            Write-Output ("{0}:{1}: [{2}] {3}" -f $name, $lineNo, $kind, $p)
        }
        if ($problems.Count -gt 0) {
            $fileInvalid++
            $violationCount += $problems.Count
        }
    }
    Write-Output ("{0}: lines={1} invalid={2}" -f $name, $lines.Count, $fileInvalid)
    $invalidCount += $fileInvalid
}

Write-Output ("lines={0} invalid={1} violations={2}" -f $checkedLines, $invalidCount, $violationCount)
if ($invalidCount -gt 0) {
    exit 1
}
exit 0

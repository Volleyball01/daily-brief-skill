# validate-knowledge.ps1
#
# Validates the knowledge JSONL files (weather.jsonl, deep_reading.jsonl,
# events.jsonl) in a given directory line by line.
#
# Reports every invalid line as "<filename>:<lineno>: Invalid JSON line: <reason>".
# Exit code: 0 when every line of every present target file parses as JSON,
# 1 when any line fails (or the directory does not exist).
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

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$targetFiles = @("weather.jsonl", "deep_reading.jsonl", "events.jsonl")

if (-not (Test-Path -LiteralPath $Dir)) {
    Write-Error "Directory does not exist: $Dir"
    exit 1
}

$invalidCount = 0
$checkedLines = 0
foreach ($name in $targetFiles) {
    $path = Join-Path $Dir $name
    if (-not (Test-Path -LiteralPath $path)) {
        continue
    }
    $lines = [IO.File]::ReadAllLines($path, $utf8NoBom)
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $checkedLines++
        $line = $lines[$i]
        if ([string]::IsNullOrWhiteSpace($line)) {
            Write-Output ("{0}:{1}: Invalid JSON line: blank line" -f $name, ($i + 1))
            $invalidCount++
            continue
        }
        try {
            $null = $line | ConvertFrom-Json
        }
        catch {
            Write-Output ("{0}:{1}: Invalid JSON line: {2}" -f $name, ($i + 1), $_.Exception.Message)
            $invalidCount++
        }
    }
}

Write-Output ("lines={0} invalid={1}" -f $checkedLines, $invalidCount)
if ($invalidCount -gt 0) {
    exit 1
}
exit 0

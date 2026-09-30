param()

# Guard for Issue #37: shared (Git-tracked) files must not carry machine-specific
# absolute paths. Machine paths belong in the untracked runtime.local.json only.
#
# Scans every tracked file plus untracked, non-ignored files (so a new file is
# caught before its first commit). No file is exempt; this test builds its own
# patterns from fragments so it does not match itself.
#
# Forbidden:
#   1. the old machine's user name
#   2. a concrete Windows user profile path  (X:\Users\<name>\...)
#   3. the HanaAgent root on a drive letter
#   4. an absolute .hanako path (drive-letter, /home/<name>/ or /Users/<name>/ prefix)
# Allowed (generic, not machine-specific): placeholders such as <skill_root>,
# <data_root>, C:\Users\<user>, and home-relative ~/.hanako or %USERPROFILE%\.hanako.

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot

$oldUser = "example" + "user"
$patterns = [ordered]@{
    "old machine user name"       = "(?i)" + [regex]::Escape($oldUser)
    "concrete Windows user path"  = "(?i)[A-Za-z]:[\\/]+Users[\\/]+(?!\.\.\.|<|%|\$|\*)[^\\/\s""'``<>*|]+"
    "HanaAgent root on a drive"   = "(?i)[A-Za-z]:[\\/]+" + "Hana" + "Agent(?![A-Za-z])"
    "absolute .hanako path"       = "(?i)(?:[A-Za-z]:[\\/][^\s""'``<]*|/(?:home|Users)/[^/\s""'``<]+/)\." + "hanako(?![A-Za-z])"
}

Push-Location $repoRoot
try {
    $files = @(& git -c core.quotepath=off ls-files --cached --others --exclude-standard 2>$null)
    if ($LASTEXITCODE -ne 0 -or $files.Count -eq 0) {
        throw "git ls-files failed; this test must run inside the Git working tree."
    }
}
finally {
    Pop-Location
}

$violations = New-Object System.Collections.Generic.List[string]
$scanned = 0
foreach ($relative in $files) {
    $full = Join-Path $repoRoot $relative
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
    $bytes = [System.IO.File]::ReadAllBytes($full)
    if ([Array]::IndexOf($bytes, [byte]0) -ge 0) { continue }  # binary
    $scanned++
    $lines = [System.Text.Encoding]::UTF8.GetString($bytes) -split "`r?`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        foreach ($p in $patterns.GetEnumerator()) {
            $m = [regex]::Match($lines[$i], $p.Value)
            if ($m.Success) {
                $violations.Add("${relative}:$($i + 1) [$($p.Key)] $($m.Value)")
            }
        }
    }
}

Write-Output "Scanned $scanned tracked/untracked text files."
if ($violations.Count -gt 0) {
    Write-Output "Machine-specific hardcoded paths found ($($violations.Count)):"
    $violations | ForEach-Object { Write-Output "  $_" }
    Write-Output "Move machine paths to runtime.local.json (scripts/init-runtime.ps1) or use placeholders such as <skill_root> / <data_root>."
    Write-Output "FAIL"
    exit 1
}

Write-Output "PASS"
exit 0

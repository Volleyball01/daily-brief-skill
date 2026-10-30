param()

# Issue #18 — settings engine tests (scripts/settings/engine.js).
#
# Runs tests/settings-engine.test.js with Node (write planning across profile
# snapshots, minimal diff, browser rule evaluation), then checks that
# scripts/validate-config.ps1 reports exactly the same rule ids for the same
# mutated configs, so the browser and the command line never disagree.
# Skips (exit 0) when Node.js is not installed; the settings window itself
# does not need Node.

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$validator = Join-Path $repoRoot "scripts/validate-config.ps1"
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-settings-engine-" + [guid]::NewGuid().ToString("N"))

if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    # Only SKIP (no PASS line), so run-tests.ps1 reports the whole test as skipped.
    Write-Output "SKIP: Node.js not found; engine tests need node."
    exit 0
}

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
    $out = & node (Join-Path $PSScriptRoot "settings-engine.test.js") $tempRoot 2>&1
    $out | ForEach-Object { Write-Output $_ }
    if ($LASTEXITCODE -ne 0) { throw "FAIL: settings-engine.test.js exited $LASTEXITCODE" }

    $manifest = Get-Content -LiteralPath (Join-Path $tempRoot "manifest.json") -Raw | ConvertFrom-Json
    foreach ($c in $manifest) {
        $v = & pwsh -NoProfile -File $validator -ConfigPath $c.path -Kind $c.kind 2>&1
        $ids = @($v | ForEach-Object { if ($_ -match '^ERROR \[([^\]]+)\]') { $Matches[1] } } | Sort-Object -Unique)
        if ((@($c.rules) -join ",") -ne ($ids -join ",")) {
            throw "FAIL: rule parity for case '$($c.id)': browser [$(@($c.rules) -join ',')] vs validate-config.ps1 [$($ids -join ',')]"
        }
    }
    Write-Output "PASS: browser engine and validate-config.ps1 agree ($(@($manifest).Count) cases)"

    Write-Output ""
    Write-Output "All settings-engine tests PASS."
    Write-Output "PASS"
    exit 0
}
finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}

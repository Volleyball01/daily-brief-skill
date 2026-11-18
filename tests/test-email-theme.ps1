param([switch]$KeepTemp)

# email-theme/: the Daily Brief HTML email layout (daily_brief_theme.py),
# the cover picture (daily_brief_cover.py) and the renderer send-if-ready.ps1
# runs before sending (render_email.py). The tests are Python unittest in
# tests/email-theme/; this wrapper runs them with the same `python` the
# sender uses and needs the `markdown` package (init-runtime checks it).
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$testDir = Join-Path $PSScriptRoot "email-theme"

$python = Get-Command python -ErrorAction SilentlyContinue
if (-not $python) { Write-Output "python not found on PATH."; Write-Output "FAIL"; exit 1 }
$null = & python -c "import markdown" 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Output "python cannot import markdown; install it with: python -m pip install --user markdown"
    Write-Output "FAIL"
    exit 1
}

$env:PYTHONDONTWRITEBYTECODE = "1"
$out = & python -m unittest discover -s $testDir -p "test_*.py" 2>&1
$code = $LASTEXITCODE
$out | ForEach-Object { Write-Output "  $_" }
if ($code -ne 0) { Write-Output "email-theme unittest failed (exit $code)."; Write-Output "FAIL"; exit 1 }
Write-Output "All email-theme tests PASS."
Write-Output "PASS"

#Requires -Version 7.0
<#
.SYNOPSIS
  Print the resolved Daily Brief runtime paths for this machine as JSON.

.DESCRIPTION
  The single entry agents use to learn where data and tools live on the
  current machine. Run it once at the start of a stage and use the printed
  values (`<runtime.status.root>`, `<runtime.validator.path>`, ...) for the
  rest of the run.

  Exit codes:
    0  resolved; JSON on stdout (or written to -OutFile)
    2  RUNTIME_CONFIG_ERROR; one line starting with RUNTIME_CONFIG_ERROR on
       stdout. The agent must stop the stage, must not guess or substitute
       paths, and must not create replacement directories.

.PARAMETER Stage
  core | collector | writer | supervisor | sender | recovery | weekly |
  monthly | archive | reminder | all. Default: core. Only sender / reminder /
  all require the email tool.

.PARAMETER OutFile
  Optional. Write the JSON (UTF-8, no BOM) to this new file instead of
  stdout, for agent shells that do not relay stdout reliably. Fails closed if
  the file already exists.

.EXAMPLE
  pwsh -NoProfile -File "<skill_root>/scripts/resolve-runtime.ps1" -Stage writer
.EXAMPLE
  pwsh -NoProfile -File "<skill_root>\scripts\resolve-runtime.ps1" -Stage weekly -OutFile "$env:TEMP\daily-brief-runtime-<random>.json"
#>

param(
    [Parameter(Mandatory = $false)]
    [string]$Stage = 'core',

    [Parameter(Mandatory = $false)]
    [string]$OutFile
)

$ErrorActionPreference = 'Stop'

. (Join-Path (Join-Path $PSScriptRoot 'lib') 'runtime-paths.ps1')

if (-not [string]::IsNullOrWhiteSpace($OutFile) -and (Test-Path -LiteralPath $OutFile)) {
    Write-Output "RUNTIME_CONFIG_ERROR: -OutFile already exists: '$OutFile'. Use a new unique file name."
    exit 2
}

try {
    $runtime = Resolve-DailyBriefRuntime -Stage $Stage
}
catch {
    $message = $_.Exception.Message
    if ($message -notmatch '^RUNTIME_CONFIG_ERROR') { $message = "RUNTIME_CONFIG_ERROR: $message" }
    Write-Output $message
    exit 2
}

$json = $runtime | ConvertTo-Json -Depth 6
if ([string]::IsNullOrWhiteSpace($OutFile)) {
    Write-Output $json
}
else {
    [System.IO.File]::WriteAllText($OutFile, $json, [System.Text.UTF8Encoding]::new($false))
    Write-Output "RUNTIME_RESOLVED: $OutFile"
}
exit 0

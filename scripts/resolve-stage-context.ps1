#Requires -Version 7.0
<#
.SYNOPSIS
  Print today's stage context for the daily Collector or Writer/Sender as JSON.

.DESCRIPTION
  The single start-of-stage call for the daily Collector and Writer/Sender.
  It resolves, deterministically and once:

    date / weekday / run_started_at   from the config timezone
    reader                            short reader brief derived from config
    paths                             evidence dir, formal brief file, status
                                      root and updater, skill root
    config                            only the config keys this stage uses
                                      (canonical key names, no new values)
  Collector only:
    time_budget                       active profile resolved to cutoffs or null
    deep_reading_recent               Deep Reading URLs in the dedupe window
                                      (knowledge index + recent briefs)
  Writer only:
    evidence                          deterministic check of today's evidence:
                                      OK | ANOMALY | UNUSABLE | MISSING
    paths.finalize / email_command    gate-and-send script, failure-mail tool

  Exit codes:
    0  resolved; JSON on stdout (or written to -OutFile)
    2  RUNTIME_CONFIG_ERROR; one line on stdout. Stop the stage; do not guess
       or substitute paths or settings.

.PARAMETER Stage
  collector | writer

.PARAMETER Date
  Optional yyyy-MM-dd. Default: today in the config timezone.

.PARAMETER ConfigPath
  Optional. Default: the skill's config/daily-brief.config.json.

.PARAMETER OutFile
  Optional. Write the JSON (UTF-8, no BOM) to this new file instead of
  stdout, for agent shells that do not relay stdout reliably. Fails closed if
  the file already exists.

.EXAMPLE
  pwsh -NoProfile -File "<skill_root>/scripts/resolve-stage-context.ps1" -Stage writer
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Stage,

    [Parameter(Mandatory = $false)]
    [string]$Date,

    [Parameter(Mandatory = $false)]
    [string]$ConfigPath,

    [Parameter(Mandatory = $false)]
    [string]$OutFile
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom

. (Join-Path (Join-Path $PSScriptRoot 'lib') 'stage-context.ps1')

if (-not [string]::IsNullOrWhiteSpace($OutFile) -and (Test-Path -LiteralPath $OutFile)) {
    Write-Output "RUNTIME_CONFIG_ERROR: -OutFile already exists: '$OutFile'. Use a new unique file name."
    exit 2
}

try {
    $context = Resolve-DailyBriefStageContext -Stage $Stage -Date $Date -ConfigPath $ConfigPath
}
catch {
    $message = $_.Exception.Message
    if ($message -notmatch '^RUNTIME_CONFIG_ERROR') { $message = "RUNTIME_CONFIG_ERROR: $message" }
    Write-Output $message
    exit 2
}

$json = $context | ConvertTo-Json -Depth 12 -Compress
if ([string]::IsNullOrWhiteSpace($OutFile)) {
    Write-Output $json
}
else {
    [System.IO.File]::WriteAllText($OutFile, $json, $Utf8NoBom)
    Write-Output "STAGE_CONTEXT_RESOLVED: $OutFile"
}
exit 0

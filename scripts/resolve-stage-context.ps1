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

  With -RunId it also prepares this run's temp directory:
  <TEMP>/daily-brief/<RunId>/ is created, the JSON is written there as
  ctx.json, and paths.tmp_dir names it. Run directories older than 3 days are
  removed first; a cleanup problem is only a warning. Without -RunId nothing
  is created or removed.

  Exit codes:
    0  resolved; JSON on stdout (or written to -OutFile / ctx.json)
    2  RUNTIME_CONFIG_ERROR; one line on stdout. Stop the stage; do not guess
       or substitute paths or settings.

.PARAMETER Stage
  collector | writer

.PARAMETER Date
  Optional yyyy-MM-dd. Default: today in the config timezone.

.PARAMETER ConfigPath
  Optional. Default: <config_root>/daily-brief.config.json (runtime.local.json).

.PARAMETER OutFile
  Optional. Write the JSON (UTF-8, no BOM) to this new file instead of
  stdout, for agent shells that do not relay stdout reliably. Fails closed if
  the file already exists.

.PARAMETER RunId
  Optional. A new id for this call: <yyyyMMdd>-<stage>-<HHmmss>, for example
  20261222-collector-075051. A reused id replaces its earlier ctx.json.
  Cannot be combined with -OutFile.

.EXAMPLE
  pwsh -NoProfile -File "<skill_root>/scripts/resolve-stage-context.ps1" -Stage writer -RunId 20261222-writer-080512
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Stage,

    [Parameter(Mandatory = $false)]
    [string]$Date,

    [Parameter(Mandatory = $false)]
    [string]$ConfigPath,

    [Parameter(Mandatory = $false)]
    [string]$OutFile,

    [Parameter(Mandatory = $false)]
    [string]$RunId
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom

. (Join-Path (Join-Path $PSScriptRoot 'lib') 'stage-context.ps1')

if (-not [string]::IsNullOrWhiteSpace($OutFile) -and (Test-Path -LiteralPath $OutFile)) {
    Write-Output "RUNTIME_CONFIG_ERROR: -OutFile already exists: '$OutFile'. Use a new unique file name."
    exit 2
}

$useRunDir = $PSBoundParameters.ContainsKey('RunId')
if ($useRunDir -and -not [string]::IsNullOrWhiteSpace($OutFile)) {
    Write-Output 'RUNTIME_CONFIG_ERROR: use either -RunId or -OutFile, not both.'
    exit 2
}

try {
    if ($useRunDir) {
        # First of all: no failure below, a broken runtime config included,
        # may leave an earlier ctx.json behind.
        $runDir = New-DailyBriefRunTempDir -RunId $RunId -Stage $Stage
        $runtime = Resolve-DailyBriefRuntime -Stage $Stage
        $cleanupWarnings = @(Clear-DailyBriefExpiredRuns -RunDir $runDir -ProtectedRoots @(
            $runtime.output.root, $runtime.evidence.root, $runtime.status.root, $runtime.skill_root))
    }
    $context = Resolve-DailyBriefStageContext -Stage $Stage -Date $Date -ConfigPath $ConfigPath
    if ($useRunDir) {
        $context.paths.tmp_dir = $runDir
        $context.warnings = @($context.warnings) + $cleanupWarnings
        $OutFile = Join-Path $runDir 'ctx.json'
    }
    $json = $context | ConvertTo-Json -Depth 12 -Compress
    if (-not [string]::IsNullOrWhiteSpace($OutFile)) {
        # Write next to the target and move, so a failed write leaves no
        # truncated JSON under the final name.
        $part = "$OutFile.$PID.part"
        try {
            [System.IO.File]::WriteAllText($part, $json, $Utf8NoBom)
            [System.IO.File]::Move($part, $OutFile)
        }
        finally { if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue } }
    }
}
catch {
    $message = $_.Exception.Message
    if ($message -notmatch '^RUNTIME_CONFIG_ERROR') { $message = "RUNTIME_CONFIG_ERROR: $message" }
    Write-Output $message
    exit 2
}

if ([string]::IsNullOrWhiteSpace($OutFile)) {
    Write-Output $json
}
else {
    Write-Output "STAGE_CONTEXT_RESOLVED: $OutFile"
}
exit 0

#Requires -Version 7.0
<#
.SYNOPSIS
  Daily Brief Environment Doctor: what can this machine / this process run,
  what is missing, what cannot be confirmed. Read-only.

.DESCRIPTION
  Checks (schema daily-brief/doctor@1, see scripts/lib/doctor.ps1):
    platform, execution_context, shell, runtime, data_root, config, profile
      (required: they decide "overall")
    git, browser, legacy_runtime, email (required while automatic delivery is
      on), scheduler, notification, web_search, agent_tools, skill_repo
      (optional: reported, never change "overall")
  Status: ok 正常 / attention 需要注意 / unknown 无法确认 / error 异常.
  "unknown" means this process cannot observe it, not that Daily Brief is
  broken.

  Writes nothing (except -OutFile), sends nothing, makes no network calls.

  Exit codes: 0 overall ok / attention / unknown; 1 overall error;
  2 the Doctor itself failed.

.PARAMETER Json
  Print the structured report as JSON (for the settings window and Agents).

.PARAMETER OutFile
  Write the JSON report to this new file (fails if it exists).

.PARAMETER ConfigRoot
  Config folder to check. Default: <skill_root>/config.

.EXAMPLE
  pwsh -File .\scripts\doctor.ps1
.EXAMPLE
  pwsh -File .\scripts\doctor.ps1 -Json
#>

param(
    [switch]$Json,
    [string]$OutFile,
    [string]$ConfigRoot = ''
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$libDir = Join-Path $PSScriptRoot 'lib'
. (Join-Path $libDir 'runtime-paths.ps1')
. (Join-Path $libDir 'machine-context.ps1')
. (Join-Path $libDir 'runtime-migration.ps1')
. (Join-Path $libDir 'doctor.ps1')

if ($OutFile -and (Test-Path -LiteralPath $OutFile)) {
    Write-Output "DOCTOR_FAILED: -OutFile already exists: '$OutFile'."
    exit 2
}

try {
    $report = Invoke-DailyBriefDoctor -ConfigRoot $ConfigRoot
}
catch {
    Write-Output "DOCTOR_FAILED: $($_.Exception.Message)"
    exit 2
}
$exitCode = if ($report.overall -eq 'error') { 1 } else { 0 }

if ($OutFile) {
    [System.IO.File]::WriteAllText($OutFile, ($report | ConvertTo-Json -Depth 8), $Utf8NoBom)
}
if ($Json.IsPresent) {
    $report | ConvertTo-Json -Depth 8
    exit $exitCode
}

$mark = @{ ok = '  OK '; attention = ' WARN'; unknown = ' ????'; error = '  ERR' }
Write-Output "Daily Brief Environment Doctor"
Write-Output "  skill_root:   $($report.skill_root)"
Write-Output "  runtime:      $($report.context.runtime_path) [$($report.context.runtime_source)]"
Write-Output "  process:      $($report.context.platform), $($report.context.packaged)$(if ($report.context.package_full_name) { " ($($report.context.package_full_name))" })$(if ($report.context.simulated_roots) { ' [SIMULATED roots]' })"
Write-Output ""
foreach ($group in @(@('必需', $true), @('可选 / 事实', $false))) {
    Write-Output "[$($group[0])]"
    foreach ($c in ($report.checks | Where-Object { $_.required -eq $group[1] })) {
        Write-Output ("{0} {1}（{2}）：{3}" -f $mark[$c.status], $c.title, $c.label, $c.summary)
        if ($c.next_step -and $c.status -ne 'ok') { Write-Output "        下一步：$($c.next_step)" }
        if ($c.id -eq 'agent_tools') {
            foreach ($t in $c.facts.tools) { Write-Output ("        - {0}: {1}" -f $t.label, $t.state) }
        }
    }
    Write-Output ""
}
Write-Output "DOCTOR_RESULT: $($report.overall) ($($report.overall_label)) - ok $($report.counts.ok) / attention $($report.counts.attention) / unknown $($report.counts.unknown) / error $($report.counts.error)"
exit $exitCode

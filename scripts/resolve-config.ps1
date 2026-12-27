#Requires -Version 7.0
<#
.SYNOPSIS
  Print the path of this machine's personal config, after checking it.

.DESCRIPTION
  First step of the recap prompts: they read their own switch (enabled,
  trigger, schedule) before anything else, so a disabled task never needs the
  data folder or the email tool.

  Prints one line, the absolute path of <config_root>/daily-brief.config.json,
  and exits 0. A config that is missing, damaged, invalid or still the shipped
  example prints RUNTIME_CONFIG_ERROR and exits 2: stop the task, do not look
  for another config.

.EXAMPLE
  pwsh -NoProfile -File "<skill_root>/scripts/resolve-config.ps1"
#>

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
. (Join-Path (Join-Path $PSScriptRoot 'lib') 'runtime-paths.ps1')

try {
    $root = Get-DailyBriefConfigRoot
    Assert-DailyBriefFormalConfig -ConfigRoot $root
}
catch {
    $message = $_.Exception.Message
    if ($message -notmatch '^RUNTIME_CONFIG_ERROR') { $message = "RUNTIME_CONFIG_ERROR: $message" }
    Write-Output $message
    exit 2
}
Write-Output (Join-Path $root 'daily-brief.config.json')
exit 0

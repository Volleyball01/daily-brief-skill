param()

# Static contract checks for a prompt-driven reminder. These do not execute an
# LLM, render real mail, or prove model adherence. Settings/runtime behavioral
# cases live in test-settings-ui.ps1 and test-runtime-paths.ps1.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$prompt = [IO.File]::ReadAllText((Join-Path $repo 'prompt/recap-reminder.md'))
$deployment = [IO.File]::ReadAllText((Join-Path $repo 'docs/deployment-modes.md'))
function Require([bool]$Condition, [string]$Message) { if (-not $Condition) { throw $Message } }

foreach ($selector in @('weekly', 'monthly', 'archive', 'monthly-maintenance')) {
    Require ($prompt.Contains($selector) -and $deployment.Contains('task=' + $selector)) "Missing canonical selector: $selector"
}
$guard = $prompt.Substring($prompt.IndexOf('### 合并 selector'), $prompt.IndexOf('### 独立 selector') - $prompt.IndexOf('### 合并 selector'))
foreach ($key in @('monthly.enabled','monthly.trigger','monthly.schedule','archive.enabled','archive.trigger','archive.schedule')) {
    Require ($guard.Contains('recap.' + $key)) "Combined guard must read existing key: $key"
}
foreach ($phrase in @('enabled=true','trigger=reminder','schedule.day_of_month','schedule.time','完全相同','缺省 trigger 仍是 scheduled','不解析 runtime、不检查材料、不生成临时正文、不发送邮件','不自行改 config，不自行拆任务')) {
    Require ($guard.Contains($phrase)) "Combined stale guard missing: $phrase"
}
Require ($guard.Contains('平台上的 monthly-maintenance reminder 已与 config 不一致，请同步定时任务')) 'Combined stale task must request synchronization'
Require ($prompt.IndexOf('### 合并 selector') -lt $prompt.IndexOf('## 2. 运行时路径')) 'Stale guard must precede runtime or mail'
Require ($prompt.Contains('每次运行重新读取当前 config') -and $prompt.Contains('发送前再次核对当前 config')) 'Combined eligibility must be refreshed'
foreach ($phrase in @('一次检查上述 monthly 与 archive 两部分','不连续启动 task=monthly 和 task=archive','不执行月回顾/归档入口','一个标题、一个临时正文文件','只发送一次','不重试','只预览')) {
    Require ($prompt.Contains($phrase)) "Combined one-message contract missing: $phrase"
}
Require ([regex]::Matches($prompt, '(?m)^& "<runtime.email.command>" --subject').Count -eq 1) 'Reminder must have a single shared mail invocation'

# Four readiness cases and ambiguity are part of the canonical prompt contract.
$cases = @{
    '月报存在且已归档' = '本月维护已完成，无需操作'
    '月报存在但未归档' = '月报已完成'
    '月报不存在且未归档' = '先 Monthly Recap，再 Monthly Archive'
    '月报不存在但已归档' = '无需重复归档'
}
foreach ($state in $cases.Keys) {
    $line = @($prompt -split '\r?\n' | Where-Object { $_.StartsWith('| ' + $state + ' |') })
    Require ($line.Count -eq 1 -and $line[0].Contains($cases[$state])) "Missing readiness outcome: $state"
}
foreach ($phrase in @('Monthly Recap','Monthly Archive','至少 5 篇日报','材料不足','先请用户核对','不建议直接归档或宣称完成')) {
    Require ($prompt.Contains($phrase)) "Combined readiness boundary missing: $phrase"
}
$canonical = [regex]::Match($deployment, '(?ms)^```text\r?\n(执行 Daily Brief <任务名>。.*?)^```').Groups[1].Value
Require ($canonical.Length -gt 0 -and $canonical -notmatch 'monthly-maintenance|至少 5|Monthly Archive|collector_status|resolve-runtime') 'Scheduler template must stay minimal'
foreach ($path in @('config/daily-brief.config.json','config/profiles/china-home/daily-brief.config.json','config/profiles/china-suzhou/daily-brief.config.json','config/profiles/japan-osaka/daily-brief.config.json')) {
    $config = Get-Content -LiteralPath (Join-Path $repo $path) -Raw | ConvertFrom-Json
    Require (-not ($config.recap.PSObject.Properties.Name -contains 'monthly_maintenance')) 'No combined reminder config schema'
}
Write-Output 'PASS: combined reminder prompt contract (selectors, refreshed stale guard, four readiness states, one body/mail invocation, minimal scheduler template)'

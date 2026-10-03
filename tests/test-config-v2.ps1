param()
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('config-v2-cases-' + [guid]::NewGuid().ToString('N'))
try {
    New-Item -ItemType Directory -Path $scratch | Out-Null
    & node "$PSScriptRoot/config-v2.test.js" $scratch
    if ($LASTEXITCODE -ne 0) { throw 'Config v2 Node tests failed.' }
    foreach ($case in (Get-Content "$scratch/cases.json" -Raw | ConvertFrom-Json)) {
        $out = & pwsh -NoProfile -File "$repo/scripts/validate-config.ps1" -ConfigPath "$scratch/$($case.id).json" -Kind daily-brief.config.json
        if (($LASTEXITCODE -eq 0) -ne $case.valid) { throw "CLI/browser disagreement: $($case.id): $out" }
    }
    foreach ($pair in @(@('weekly-runtime.md','weekly'), @('monthly-recap.md','monthly'), @('monthly-archive.md','archive'))) {
        $text = Get-Content "$repo/prompt/$($pair[0])" -Raw
        if (-not $text.Contains("recap.$($pair[1]).enabled") -or -not $text.Contains('enabled=false') -or -not $text.Contains('不解析 runtime')) { throw "Agent early guard absent: $($pair[0])" }
    }
    $monthly = Get-Content "$repo/prompt/monthly-recap.md" -Raw
    if ($monthly.Contains('00:50') -or -not $monthly.Contains('减去 10 分钟') -or -not $monthly.Contains('每次写盘或追加知识前重新检查')) { throw 'Independent deadline or missing write-time check.' }
    $collector = Get-Content "$repo/prompt/collector-runtime.md" -Raw
    if (-not $collector.Contains('绝不恢复默认主题') -or -not $collector.Contains('deep_reading=null')) { throw 'Empty Topic Library contract absent.' }
    # Issue #45: trigger contracts. Each entry point reads its trigger, treats
    # absence as scheduled and stops on any other value before side effects.
    foreach ($pair in @(@('weekly-runtime.md','weekly'), @('monthly-recap.md','monthly'), @('monthly-archive.md','archive'))) {
        $text = Get-Content "$repo/prompt/$($pair[0])" -Raw
        foreach ($needle in @("recap.$($pair[1]).trigger", '缺省（字段不存在）= `scheduled`', 'prompt/recap-reminder.md', "recap.$($pair[1]).trigger 无效")) {
            if (-not $text.Contains($needle)) { throw "Trigger contract absent in $($pair[0]): $needle" }
        }
    }
    # Monthly: deadline only for scheduled runs; reminder runs read and write the archived month.
    foreach ($needle in @('派生截止时间只约束 `recap.monthly.trigger=scheduled`', '`trigger=reminder` 时跳过本条全部截止检查', '<runtime.output.archive_root>/YYYY-MM/', '两处都有正式日报 → 停止', '写回 `<runtime.output.archive_root>/YYYY-MM/`', '不得为已归档月份重新创建', '更新其中的 INDEX.md')) {
        if (-not $monthly.Contains($needle)) { throw "Monthly reminder/archived contract absent: $needle" }
    }
    # Scheduled monthly keeps its #42 deadline semantics, anchor included.
    foreach ($needle in @('即使 archive.enabled=false', '到达派生截止时间即停止', '不写半成品、不重试')) {
        if (-not $monthly.Contains($needle)) { throw "Scheduled monthly deadline contract changed: $needle" }
    }
    # Archive: already-archived months are skipped, INDEX refreshed for a late monthly.
    $archive = Get-Content "$repo/prompt/monthly-archive.md" -Raw
    foreach ($needle in @('### 1b. 已归档检查', '跳过步骤 2–5，不移动、不重命名、不创建 _BCK', '月报晚于归档写入', '索引更新时间', '源目录存在 → 按原步骤 2 起执行', '自动运行时不得提前于配置归档时刻开始移动')) {
        if (-not $archive.Contains($needle)) { throw "Archive idempotency contract absent: $needle" }
    }
    # Weekly: optional ISO week for manual backfill; archived month output.
    $weekly = Get-Content "$repo/prompt/weekly-runtime.md" -Raw
    foreach ($needle in @('手动补跑', '`YYYY-Wxx`', '默认范围：config 时区今天所在的 ISO 周', '不得重新创建 `<output_root>/<YYYY-MM>`')) {
        if (-not $weekly.Contains($needle)) { throw "Weekly manual-run contract absent: $needle" }
    }
    # Reminder: config-only authority, runtime email tool, read-only, no stale double runs.
    $reminder = Get-Content "$repo/prompt/recap-reminder.md" -Raw
    foreach ($needle in @('唯一配置权威是 `<skill_root>/config/daily-brief.config.json`', 'resolve-runtime.ps1" -Stage reminder', '<runtime.email.command>', '`trigger=scheduled`（含缺省） | 立即结束，不发邮件', '`enabled=false` | 立即结束', 'list-weekly-brief-paths.ps1', '本任务只读', '不得在平台任务里写规则、时区、时刻、路径或邮箱', '只预览')) {
        if (-not $reminder.Contains($needle)) { throw "Reminder contract absent: $needle" }
    }
    if ($reminder -match '(?<![A-Za-z0-9])[A-Za-z]:[\\/]|@[A-Za-z0-9-]+\.[A-Za-z]{2,}|daily-runtime\.config') { throw 'Reminder prompt must not embed machine paths, email addresses or a second config.' }
    foreach ($rel in @('prompt/recap-reminder.md', 'prompt/monthly-recap.md', 'prompt/monthly-archive.md', 'prompt/weekly-runtime.md', 'SKILL.md', 'docs/config-settings-v2.md')) {
        if ((Get-Content "$repo/$rel" -Raw).Contains('daily-runtime.config.json')) { throw "$rel reintroduces the retired runtime config" }
    }
    Write-Output 'PASS: CLI/browser parity and existing Agent enabled/deadline/null contracts'
    Write-Output 'PASS: Issue #45 trigger contracts (reminder, archived month, already-archived skip, ISO week backfill)'
} finally {
    if ([IO.Path]::GetFullPath($scratch).StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()))) { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
}

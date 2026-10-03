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
    Write-Output 'PASS: CLI/browser parity and existing Agent enabled/deadline/null contracts'
} finally {
    if ([IO.Path]::GetFullPath($scratch).StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()))) { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
}

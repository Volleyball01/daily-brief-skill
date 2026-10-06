param()

# Keeps prompts and docs aligned with the executable knowledge schema
# (scripts/lib/knowledge-schema.ps1). Static text checks only; no data access.
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "scripts\lib\knowledge-schema.ps1")

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Read-Text {
    param([string]$Relative)
    return [IO.File]::ReadAllText((Join-Path $repoRoot $Relative), [Text.Encoding]::UTF8)
}

$weeklyRecap = Read-Text "prompt/weekly-runtime.md"
$weeklyRuntime = Read-Text "prompt/weekly-runtime.md"
$monthlyRecap = Read-Text "prompt/monthly-recap.md"
$docs = @{
    weather      = Read-Text "docs/knowledge-weather-deep-reading.md"
    deep_reading = Read-Text "docs/knowledge-weather-deep-reading.md"
    events       = Read-Text "docs/knowledge-index-mvp.md"
    monthly      = Read-Text "docs/monthly-knowledge-design.md"
}
$prompts = @{
    weather      = $weeklyRecap
    deep_reading = $weeklyRecap
    events       = $weeklyRecap
    monthly      = $monthlyRecap
}

Write-Output "[Case 1] Every canonical field is in its owning doc and prompts route the schema..."
foreach ($kind in Get-KnowledgeKinds) {
    foreach ($def in (Get-KnowledgeSchema $kind).Fields) {
        $token = '`' + $def.Name + '`'
        Assert-True ($prompts[$kind].Contains("scripts/lib/knowledge-schema.ps1")) "Prompt for $kind must route the executable schema."
        Assert-True ($docs[$kind].Contains($token)) "Doc for $kind must name field $token."
    }
}

Write-Output "[Case 2] Prompts route all knowledge writes through the schema gate..."
Assert-True ($weeklyRecap -match 'scripts/lib/knowledge-schema\.ps1') "weekly-recap must cite the schema authority."
Assert-True ($weeklyRecap -match '不得自行命名') "weekly-recap must forbid agent-invented field names."
Assert-True ($weeklyRecap -match 'schema gate') "weekly-recap must mention the schema gate."
Assert-True ($weeklyRecap -match '最多修正一次') "weekly-recap must allow exactly one corrected retry."
Assert-True ($weeklyRuntime -match 'Schema gate' -and $weeklyRuntime -match '最多修正一次') "weekly-runtime must define the bounded retry."
Assert-True ($monthlyRecap -match 'append-knowledge\.ps1" -File "<runtime\.knowledge\.monthly_index>" -Kind monthly -RecordsJsonFile') "monthly-recap must append through append-knowledge.ps1 -Kind monthly."
Assert-True ($monthlyRecap -notmatch '追加前读取现有') "monthly-recap must not keep manual dedup."
Assert-True ($monthlyRecap -notmatch '直接追加到') "monthly-recap must not append JSONL directly."
Assert-True ($monthlyRecap -match '不要读取现有 `monthly_knowledge\.jsonl` 手工查重') "monthly-recap must delegate dedup to the script."
Assert-True ($monthlyRecap -match '最多修正一次') "monthly-recap must define the bounded retry."
Assert-True ($weeklyRecap -notmatch '日报未提及') "weekly-recap must not ask for sentinel text to satisfy the schema."
foreach ($pair in @(@('weekly-recap', $weeklyRecap), @('weekly-runtime', $weeklyRuntime), @('monthly-recap', $monthlyRecap))) {
    Assert-True ($pair[1] -match 'duplicate_key_conflict') "$($pair[0]) must define duplicate_key_conflict handling."
}
Assert-True ($weeklyRecap -match 'duplicate_key_conflict.*不属于可修正的格式错误：不重试、不改 key') "weekly-recap must forbid retrying a dedup conflict."
Assert-True ($monthlyRecap -match '`duplicate_key_conflict` 不可重试') "monthly-recap must forbid retrying a dedup conflict."
foreach ($c in @('来源锚定','时间跨度', '类型标记', '结构性增益', '禁止把预测写作事实')) {
    Assert-True ($monthlyRecap.Contains($c)) "monthly-recap must keep hard constraint '$c'."
}

Write-Output "[Case 3] Every kind has a canonical example file..."
foreach ($kind in Get-KnowledgeKinds) {
    $example = Join-Path $repoRoot ("examples\{0}" -f ((Get-KnowledgeSchema $kind).FileName -replace '\.jsonl$', '.example.jsonl'))
    Assert-True (Test-Path -LiteralPath $example) "Missing example for ${kind}: $example"
    foreach ($line in [IO.File]::ReadAllLines($example, [Text.UTF8Encoding]::new($false))) {
        $violations = @(Get-KnowledgeRecordViolations -Kind $kind -Record ($line | ConvertFrom-Json))
        Assert-True ($violations.Count -eq 0) ("Example for {0} violates schema: {1}" -f $kind, (($violations | ForEach-Object { Format-KnowledgeViolation $_ }) -join '; '))
    }
}

Write-Output "PASS"

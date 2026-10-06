param(
    [switch]$KeepTemp
)

# Auxiliary prompt-structure contract tests for the Stage 2/3 rescue
# authority refactor. This is a LIGHTWEIGHT structural check only; the
# primary verification is behavioral (test-stage2-3-contract.ps1) plus the
# acceptance matrix in 设计参考/acceptance/stage2-3-acceptance-matrix.md.

$repoRoot = Split-Path -Parent $PSScriptRoot
$gptSupervisor = Join-Path $repoRoot "prompt\gpt-supervisor-runtime.md"
$writerSender = Join-Path $repoRoot "prompt\writer-sender-runtime.md"

$allPassed = $true

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        Write-Output "FAIL: $Message"
        $script:allPassed = $false
    }
}

$supervisorContent = Get-Content -LiteralPath $gptSupervisor -Raw -Encoding UTF8
$writerContent = Get-Content -LiteralPath $writerSender -Raw -Encoding UTF8

Write-Output "=== shared run contract: no Collector-incompatible actions ==="
$runContract = Get-Content -LiteralPath (Join-Path $repoRoot 'docs/daily-run-contract.md') -Raw -Encoding UTF8
$contentPolicy = Get-Content -LiteralPath (Join-Path $repoRoot 'docs/daily-content-policy.md') -Raw -Encoding UTF8
Assert-True ($runContract -notmatch 'runtime\.validator\.path|send-if-ready|runtime\.email\.command|notify_email|故障报告|exactly one final artifact') "Shared run contract must not assign validation, delivery or final Markdown output to Collector"
Assert-True ($contentPolicy -match 'runtime\.validator\.path' -and $contentPolicy -match 'runtime\.send_if_ready\.command') "Content stages must retain the validator and unified delivery invocation contracts"
Assert-True ($contentPolicy -match 'For the current run/date, create exactly one final artifact') "Content policy must retain the current-date final artifact constraint"
Assert-True ($contentPolicy -match 'direct-email exception') "Content policy must retain the failure-email exception"

Write-Output "=== gpt-supervisor-runtime: canonical contract loading ==="
foreach ($authority in @('daily-content-policy.md', 'daily-artifact-schema.md', 'daily-research-policy.md')) {
    Assert-True ($supervisorContent.Contains($authority)) "Supervisor must route $authority when needed"
}

Write-Output "=== gpt-supervisor-runtime: removed constructs ==="
Assert-True (-not ($supervisorContent -match '决策树')) "gpt-supervisor-runtime must not contain the old decision tree section"
Assert-True (-not ($supervisorContent -match 'emergency_full_run')) "gpt-supervisor-runtime must not reference emergency_full_run"
Assert-True (-not ($supervisorContent -match '简短版')) "gpt-supervisor-runtime must not contain the removed short-version strategy"
Assert-True (-not ($supervisorContent -match '不覆盖已有有效简报')) "gpt-supervisor-runtime must not contain the removed fuzzy artifact-protection wording"

Write-Output "=== gpt-supervisor-runtime: key semantics present ==="
Assert-True ($supervisorContent -match 'email_sent=true') "Mission/no-op must handle email_sent=true"
Assert-True ($supervisorContent -match 'SENDABLE') "Start/no-op must handle SENDABLE state"
Assert-True ($supervisorContent -match 'send-if-ready\.ps1') "Delivery must go through send-if-ready.ps1"
Assert-True ($supervisorContent -match 'manual_review_required') "Gate must set manual_review_required on failure"
Assert-True ($supervisorContent -match 'corrective') "Gate must bound rescue passes with a corrective pass"
Assert-True ($supervisorContent -match 'collector-runtime\.md') "Rescue principles must reference collector-runtime.md"
Assert-True ($supervisorContent -match 'writer-sender-runtime\.md') "Rescue principles must reference writer-sender-runtime.md"
Assert-True ($supervisorContent -match 'inputs to evaluate') "Rescue principles must state the core principle"

Write-Output "=== writer-sender-runtime: bounded repair present ==="
Assert-True ($writerContent -match 'Evidence Repair') "writer-sender-runtime must contain the Evidence Repair section"
Assert-True ($writerContent -match '局部缺陷|local defect') "writer-sender-runtime must define local defects"
Assert-True ($writerContent -match '系统性|systematic') "writer-sender-runtime must define systematic untrustworthiness"
Assert-True ($writerContent -match 'One bounded repair|一轮') "writer-sender-runtime must bound repair to one pass"
Assert-True ($writerContent -match 'item = null|item=null') "writer-sender-runtime must treat deep_reading item=null as nonfatal"

if ($allPassed) {
    Write-Output "PASS"
    exit 0
}
else {
    Write-Output "FAIL"
    exit 1
}

param(
    [switch]$KeepTemp
)

$repoRoot = Split-Path -Parent $PSScriptRoot
$updateScript = Join-Path $repoRoot "scripts\update-daily-brief-status.ps1"

$tempRoot = Join-Path $PSScriptRoot ".tmp-status-contract"
if (Test-Path -LiteralPath $tempRoot) {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

$statusRoot = Join-Path $tempRoot "status"
New-Item -ItemType Directory -Path $statusRoot -Force | Out-Null

$allPassed = $true

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        Write-Output "FAIL: $Message"
        $script:allPassed = $false
    }
}

try {

# ================================================================
# Case 1: PatchJson still works (backward compatibility)
# ================================================================
Write-Output "=== Case 1: PatchJson backward compatibility ==="
$output1 = & $updateScript -Date "2026-07-07" -StatusRoot $statusRoot -PatchJson '{"brief_written":true,"validator_status":"PASS"}' 2>&1
Assert-True (($output1 -join "`n") -match '\[OK\]') "Case 1: must output [OK]"
$statusFile = Join-Path $statusRoot "2026-07-07.json"
Assert-True (Test-Path -LiteralPath $statusFile) "Case 1: status file must exist"
$status1 = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-True ($status1.brief_written -eq $true) "Case 1: brief_written must be true"
Assert-True ($status1.validator_status -eq "PASS") "Case 1: validator_status must be PASS"
Assert-True ($status1.date -eq "2026-07-07") "Case 1: date must be preserved"
Assert-True ($status1.collector_status -eq "PENDING") "Case 1: default collector_status must be PENDING"
Assert-True ($status1.evidence_written -eq $false) "Case 1: default evidence_written must be false"

# ================================================================
# Case 2: PatchJsonFile works with Chinese text
# ================================================================
Write-Output "=== Case 2: PatchJsonFile with Chinese text ==="
$patchFile2 = Join-Path $tempRoot "patch2.json"
$patchContent2 = @'
{
  "run_status": "interrupted",
  "error": "写作阶段失败：模型输出退化，write 未执行",
  "reviewer_detail": "Agent A自救检查已转交 recovery"
}
'@
[System.IO.File]::WriteAllText($patchFile2, $patchContent2, [System.Text.UTF8Encoding]::new($false))

$output2 = & $updateScript -Date "2026-07-07" -StatusRoot $statusRoot -PatchJsonFile $patchFile2 2>&1
Assert-True (($output2 -join "`n") -match '\[OK\]') "Case 2: must output [OK]"
$status2 = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-True ($status2.run_status -eq "interrupted") "Case 2: run_status must be interrupted"
Assert-True ($status2.error -eq "写作阶段失败：模型输出退化，write 未执行") "Case 2: Chinese error text must be preserved"
Assert-True ($status2.reviewer_detail -eq "Agent A自救检查已转交 recovery") "Case 2: Chinese reviewer_detail must be preserved"

# ================================================================
# Case 3: PatchJsonFile works with Windows paths and quotes
# ================================================================
Write-Output "=== Case 3: PatchJsonFile with Windows paths and quotes ==="
$patchFile3 = Join-Path $tempRoot "patch3.json"
$patchContent3 = @'
{
  "brief_path": "D:\\Data\\daily-brief\\2026-07\\2026-07-07-早间简报.md",
  "error": "Command failed: \"A positional parameter cannot be found\""
}
'@
[System.IO.File]::WriteAllText($patchFile3, $patchContent3, [System.Text.UTF8Encoding]::new($false))

$output3 = & $updateScript -Date "2026-07-07" -StatusRoot $statusRoot -PatchJsonFile $patchFile3 2>&1
Assert-True (($output3 -join "`n") -match '\[OK\]') "Case 3: must output [OK]"
$status3 = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
$expectedPath = "D:\Data\daily-brief\2026-07\2026-07-07-早间简报.md"
Assert-True ($status3.brief_path -eq $expectedPath) "Case 3: Windows path with backslashes must be preserved"
$expectedError = 'Command failed: "A positional parameter cannot be found"'
Assert-True ($status3.error -eq $expectedError) "Case 3: error with embedded quotes must be preserved"

# ================================================================
# Case 4: Both PatchJson and PatchJsonFile provided → fail
# ================================================================
Write-Output "=== Case 4: Both parameters provided must fail ==="
try {
    $null = & $updateScript -Date "2026-07-07" -StatusRoot $statusRoot -PatchJson '{"test":1}' -PatchJsonFile $patchFile2 2>&1
    Assert-True $false "Case 4: must throw an error"
}
catch {
    Assert-True ($_.Exception.Message -match "Both -PatchJson and -PatchJsonFile") "Case 4: must mention both parameters conflict"
}

# ================================================================
# Case 5: Neither PatchJson nor PatchJsonFile provided → fail
# ================================================================
Write-Output "=== Case 5: Neither parameter provided must fail ==="
try {
    $null = & $updateScript -Date "2026-07-07" -StatusRoot $statusRoot 2>&1
    Assert-True $false "Case 5: must throw an error"
}
catch {
    Assert-True ($_.Exception.Message -match "Neither -PatchJson nor -PatchJsonFile") "Case 5: must mention neither provided"
}

# ================================================================
# Case 6: DryRun still works with PatchJsonFile
# ================================================================
Write-Output "=== Case 6: DryRun with PatchJsonFile ==="
$patchFile6 = Join-Path $tempRoot "patch6.json"
[System.IO.File]::WriteAllText($patchFile6, '{"collector_status":"DONE","evidence_written":true}', [System.Text.UTF8Encoding]::new($false))

$output6 = & $updateScript -Date "2026-07-07" -StatusRoot $statusRoot -PatchJsonFile $patchFile6 -DryRun 2>&1
# DryRun outputs JSON to stdout
$dryRunStatus6 = ($output6 -join "`n") | ConvertFrom-Json
Assert-True ($dryRunStatus6.collector_status -eq "DONE") "Case 6: DryRun must show merged collector_status"
Assert-True ($dryRunStatus6.evidence_written -eq $true) "Case 6: DryRun must show evidence_written true"
# Verify DryRun did NOT write to the status file
$status6After = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-True ($status6After.collector_status -ne "DONE") "Case 6: DryRun must NOT write to file"

# ================================================================
# Case 7: PatchJsonFile works through an external pwsh -File process
# ================================================================
Write-Output "=== Case 7: external pwsh -File with PatchJsonFile ==="
$statusRoot7 = Join-Path $tempRoot "status with spaces"
New-Item -ItemType Directory -Path $statusRoot7 -Force | Out-Null
$patchDir7 = Join-Path $tempRoot "patch dir with spaces"
New-Item -ItemType Directory -Path $patchDir7 -Force | Out-Null
$patchFile7 = Join-Path $patchDir7 "patch 7.json"
$patchContent7 = @'
{
  "brief_path": "D:\\Data\\daily-brief\\2026-07\\2026-07-07-早间简报.md",
  "error": "Recovered from degraded session: \"validator PASS\"; path=D:\\Data\\status",
  "reviewer_detail": "系统内 agent 子进程调用稳定性测试"
}
'@
[System.IO.File]::WriteAllText($patchFile7, $patchContent7, [System.Text.UTF8Encoding]::new($false))

$output7 = & pwsh -NoProfile -File $updateScript -Date "2026-07-08" -StatusRoot $statusRoot7 -PatchJsonFile $patchFile7 2>&1
Assert-True (($output7 -join "`n") -match '\[OK\]') "Case 7: external pwsh -File invocation must output [OK]"
$statusFile7 = Join-Path $statusRoot7 "2026-07-08.json"
Assert-True (Test-Path -LiteralPath $statusFile7) "Case 7: status file must exist"
$status7 = Get-Content -LiteralPath $statusFile7 -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-True ($status7.error -eq 'Recovered from degraded session: "validator PASS"; path=D:\Data\status') "Case 7: external process must preserve quotes and Windows path"
Assert-True ($status7.reviewer_detail -eq "系统内 agent 子进程调用稳定性测试") "Case 7: external process must preserve Chinese text"

# ================================================================
# Summary
# ================================================================
if ($allPassed) {
    Write-Output "PASS"
}
else {
    Write-Output "FAIL"
}

}
finally {
    if (-not $KeepTemp -and (Test-Path -LiteralPath $tempRoot)) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($allPassed) { exit 0 } else { exit 1 }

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
# Stage 3 writes its own SENDABLE patch; the news floor and Brief-vs-Evidence
# must still be enforced by the same deterministic Check the Writer uses.
$supervisorGate = [regex]::Match($supervisorContent, '(?s)## 5\. Gate(.*?)## 6\.').Groups[1].Value
Assert-True ($supervisorGate -match 'finalize-daily-brief\.ps1" -Date' -and $supervisorGate -notmatch '-Mode Approve') "Supervisor Gate must run finalize-daily-brief.ps1 in Check mode (not Approve)"
Assert-True ($supervisorGate -match 'FINALIZE_CHECK: PASS[^\n]*SENDABLE') "Supervisor must not write SENDABLE without FINALIZE_CHECK: PASS"
Assert-True ($contentPolicy -match 'Supervisor writes the patch itself, and only after `scripts/finalize-daily-brief\.ps1') "Content policy must require the finalize Check before the Supervisor SENDABLE patch"

Write-Output "=== writer-sender-runtime: bounded repair present ==="
Assert-True ($writerContent -match 'Evidence Repair') "writer-sender-runtime must contain the Evidence Repair section"
Assert-True ($writerContent -match '局部缺陷|local defect') "writer-sender-runtime must define local defects"
Assert-True ($writerContent -match '系统性|systematic') "writer-sender-runtime must define systematic untrustworthiness"
Assert-True ($writerContent -match 'One bounded repair|一轮') "writer-sender-runtime must bound repair to one pass"
Assert-True ($writerContent -match 'item = null|item=null') "writer-sender-runtime must treat deep_reading item=null as nonfatal"

Write-Output "=== Issue #52: normal-path runtime context stays small and stage-specific ==="
# Repository authority is not runtime context. Collector and Writer start from
# the deterministic stage context; engineering contracts are on demand only.
$collectorContent = Get-Content -LiteralPath (Join-Path $repoRoot "prompt\collector-runtime.md") -Raw -Encoding UTF8
foreach ($prompt in @(@{ Name = 'collector'; Text = $collectorContent }, @{ Name = 'writer'; Text = $writerContent })) {
    Assert-True ($prompt.Text -match "resolve-stage-context\.ps1`" -Stage $($prompt.Name)") "$($prompt.Name) must start from resolve-stage-context.ps1 -Stage $($prompt.Name)"
    Assert-True ($prompt.Text -match "-Stage $($prompt.Name) -RunId <RunId>") "$($prompt.Name) must start with a -RunId so the script owns the temp directory"
    Assert-True ($prompt.Text -match '一律写入 `ctx\.paths\.tmp_dir`，不写进工作区') "$($prompt.Name) must keep temporary files in ctx.paths.tmp_dir"
    Assert-True ($prompt.Text -match '唯一例外是[^\n]*原子写入临时文件') "$($prompt.Name) must exempt atomic evidence writes from tmp_dir"
    Assert-True ($prompt.Text -match '\*\*运行记忆\*\*[^\n]*没有就跳过[^\n]*以本文件为准[^\n]*不整篇重写') "$($prompt.Name) must keep any run memory optional, short and subordinate to the prompt"
    Assert-True (-not ($prompt.Text -match '-OutFile')) "$($prompt.Name) must not choose its own -OutFile path"
    Assert-True (-not ($prompt.Text -match '完整读取 `docs/daily-run-contract\.md`|daily-status-schema\.md')) "$($prompt.Name) normal path must not read the run contract or status schema"
    Assert-True (-not ($prompt.Text -match '读取 `config/daily-brief\.config\.json`')) "$($prompt.Name) must use the stage config projection, not the full config"
    Assert-True (($prompt.Text.IndexOf('## 1. 你的任务') -ge 0) -and ($prompt.Text.IndexOf('## 1. 你的任务') -lt $prompt.Text.IndexOf('## 2. 开始'))) "$($prompt.Name) must put the mission before the interface"
}
Assert-True (-not ($collectorContent -match 'daily-content-policy\.md|templates/daily-brief\.md')) "Collector must not load writing gates or the template"
Assert-True ($collectorContent -match 'why_it_matters') "Collector must hand its editorial reason to the Writer"
Assert-True (-not ($writerContent -match '写作前先做一次|健康检查')) "Writer must not run a proactive LLM evidence health check"
Assert-True ($writerContent -match '`ANOMALY`[^\n]*docs/evidence-repair\.md') "Writer must load the repair guide only on ANOMALY"
Assert-True ($writerContent -match '## 5\. 失败路径（按需）[\s\S]*docs/daily-content-policy\.md') "Writer must read the content policy only on the failure path"
Assert-True (-not ($writerContent -match 'writer-patch\.json"\s*\r?\n\s*\$patch = \[ordered\]@\{')) "Writer must not hand-assemble the SENDABLE patch (finalize does)"
Assert-True ($writerContent -match 'finalize>.*-Mode Approve') "Writer must approve and send through finalize-daily-brief.ps1"

Write-Output "=== Search discovery: first round, bounded follow-up, evidence status ==="
$researchPolicy = Get-Content -LiteralPath (Join-Path $repoRoot "docs\daily-research-policy.md") -Raw -Encoding UTF8
$stylePolicy = Get-Content -LiteralPath (Join-Path $repoRoot "docs\brief-style-policy.md") -Raw -Encoding UTF8
Assert-True ($collectorContent -match '三种语言都必须实际执行') "Collector must keep the mandatory three-language first round"
Assert-True ($collectorContent -match '不强制给每条查询追加年月') "Collector must not force a date onto every query"
$followUp = [regex]::Match($collectorContent, '\*\*动态跟进查询\*\*[^\n]*').Value
Assert-True ($followUp -ne '') "Collector must define the dynamic follow-up query in the search budget section"
Assert-True ($followUp -match '整次运行最多 1 条' -and $followUp -match '计入所属栏目的查询预算') "Follow-up query must be capped at one per run and counted in the section budget"
Assert-True ($followUp -match '不得编造' -and $followUp -match '不替代三语首轮' -and $followUp -match '失败不重试') "Follow-up query must be grounded, must not replace the first round and must not retry"
Assert-True (([regex]::Matches($collectorContent, '动态跟进查询')).Count -le 3) "Follow-up query must be defined once (plus references), not repeated as a second mechanism"
Assert-True ($collectorContent -match '`article_type` 写明证据状态') "Collector must record the evidence status in article_type"
Assert-True ($researchPolicy -match '预印本（未经同行评审）') "Research policy (read by the Collector every run) must define the preprint label"
Assert-True ($stylePolicy -match '预印本必须写明"未经同行评审"') "Style policy (read by the Writer in both modes) must carry the preprint label into the brief"

Write-Output "=== News source concentration: channels supplement, bounded review, no hard quota ==="
$rssRule = [regex]::Match($collectorContent, '(?m)^5\. 媒体 RSS[^\n]*').Value
Assert-True ($rssRule -match '只补充候选，不替代首轮' -and $rssRule -match '打开最终正文核验' -and $rssRule -match 'news\.candidate_limit') "RSS/list entries must only supplement the first round, be verified on the final page and count toward candidate_limit"
Assert-True ($rssRule -match 'news\.web\.nhk/n-data/conf/na/rss/cat0\.xml' -and $rssRule -match '不推断整家媒体不可用') "Collector must name the current NHK RSS and not generalize one dead entry to a whole outlet"
$review = [regex]::Match($collectorContent, '\*\*来源集中复查\*\*[^\n]*').Value
Assert-True ($review -match '过半且至少 3 条' -and $review -match '已有候选池' -and $review -match '有限前瞻额度') "Concentration review must trigger on >half and >=3, starting from the existing pool and lookahead budget"
Assert-True ($review -match 'news\.query_limit' -and $review -match '429' -and $review -match '最多再做 1 条') "Concentration review must stay within query_limit, stop after 429 and add at most one query"
Assert-True ($review -match '明显更高才替换' -and $review -match '保留原选择') "Concentration review must replace only clearly better news and otherwise keep the selection"
Assert-True ($collectorContent -notmatch '最多 2 条同|至少 3 家|来源多样优先') "Collector must not introduce a hard per-outlet quota"
Assert-True ($researchPolicy -match 'news\.web\.nhk') "Research policy must treat news.web.nhk as a legitimate NHK domain"

# Fixed normal-path instruction budget (bytes, UTF-8). Before #52: Collector
# ~57 KB, Writer ~57 KB; September 2026 baseline ~24 KB / ~22 KB. At #52 PR 1
# the chains measure ~22.3 KB / ~14.8 KB; the limits leave ~15-20% headroom so
# a genuinely useful editorial paragraph never fails mechanically, while any
# drift back toward the old engineering-heavy chains does. Raising a budget
# needs a written reason in the #52 issue docs: prefer moving content to a
# script, the stage context or an on-demand document.
# 2026-10-30: by then the chains had grown through reviewed features (follow-up
# query, research evidence status, source concentration review, weather
# extras) to ~25.7 KB / ~18.0 KB, leaving no headroom. The limits were reset
# to the same ~15-20% headroom over the measured size after a cleanup pass.
# Bytes are counted as UTF-8 with LF line endings and no BOM, so a CRLF
# checkout (Windows autocrlf) measures the same as the repository.
$budgets = @(
    @{ Stage = 'Collector'; Limit = 30000; Files = @('prompt/collector-runtime.md', 'docs/daily-research-policy.md', 'docs/daily-artifact-schema.md') },
    @{ Stage = 'Writer'; Limit = 21000; Files = @('prompt/writer-sender-runtime.md', 'docs/brief-style-policy.md', 'templates/daily-brief.md') }
)
$warnRatio = 0.9
foreach ($b in $budgets) {
    $bytes = 0
    foreach ($f in $b.Files) {
        $text = [IO.File]::ReadAllText((Join-Path $repoRoot $f), [Text.UTF8Encoding]::new($false)).TrimStart([char]0xFEFF).Replace("`r`n", "`n")
        $bytes += [Text.Encoding]::UTF8.GetByteCount($text)
    }
    $used = $bytes / $b.Limit
    Write-Output ("  {0} normal-path fixed instructions: {1} / {2} bytes ({3:P1} used, {4} left)" -f $b.Stage, $bytes, $b.Limit, $used, ($b.Limit - $bytes))
    if ($bytes -le $b.Limit -and $used -ge $warnRatio) { Write-Output "  WARN: $($b.Stage) is within $([math]::Round((1 - $warnRatio) * 100))% of its budget" }
    Assert-True ($bytes -le $b.Limit) "$($b.Stage) normal-path instructions $bytes bytes exceed the budget $($b.Limit); move content to a script, the stage context or an on-demand document"
}

if ($allPassed) {
    Write-Output "PASS"
    exit 0
}
else {
    Write-Output "FAIL"
    exit 1
}

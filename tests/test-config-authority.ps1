param(
    [switch]$KeepTemp
)

# Config authority tests (Issue #37 Phase B).
#
# The contract: a user preference / run parameter registered in
# scripts/settings/config-rules.json ("preferences") has one source - config.
#   Config -> prompts / workflow read the key -> scripts read the key ->
#   tests check the contract -> Settings writes every copy.
#
# Real failure modes covered:
#   - a prompt / script / doc restates a production value (a second, silently
#     stale source: "UI changed it, the run still does 4");
#   - a consumer that is supposed to follow a key does not mention it;
#   - two copies of one preference drift (brief vs runtime vs snapshots);
#   - a switch that is shown as a setting but nothing obeys
#     (send_if_ready.enabled, recovery.enabled, deep_reading.enabled,
#     email.subject_format): changing config must change behavior;
#   - out-of-range values are rejected while in-range changes are accepted
#     (no test pins today's numbers).
#
# Integration cases run in temp directories with DAILY_BRIEF_RUNTIME_CONFIG
# pointing at a scratch runtime and a fake email tool; nothing is sent and no
# real data / config is touched.

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "lib/test-config.ps1")

$repoRoot = Split-Path -Parent $PSScriptRoot
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$pwshPath = (Get-Process -Id $PID).Path
$rules = [IO.File]::ReadAllText((Join-Path $repoRoot "scripts/settings/config-rules.json"), $utf8NoBom) | ConvertFrom-Json -AsHashtable
$canonicalNames = @($rules.files.Keys | Sort-Object)
$profileIds = @(Get-ChildItem -LiteralPath (Join-Path $repoRoot "examples/config/profiles") -Directory | Where-Object { -not $_.Name.StartsWith(".") } | Sort-Object Name | ForEach-Object Name)

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) "daily-brief-config-authority-$PID"
if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force }
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
$savedEnv = @{ cfg = $env:DAILY_BRIEF_RUNTIME_CONFIG; roots = $env:DAILY_BRIEF_TEST_ROOTS; render = $env:DAILY_BRIEF_RENDER_EMAIL; tmp = $env:TMP; temp = $env:TEMP }

$failures = New-Object System.Collections.Generic.List[string]
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { $script:failures.Add($Message); Write-Output "  FAIL: $Message" }
}

function Read-Json { param([string]$Path) return ([IO.File]::ReadAllText($Path, $utf8NoBom) | ConvertFrom-Json -AsHashtable) }
function Get-At {
    param($Obj, [string]$Dotted)
    $cur = $Obj
    foreach ($seg in ($Dotted -split '\.')) {
        if ($cur -is [System.Collections.IDictionary] -and $cur.Contains($seg)) { $cur = $cur[$seg] } else { return [pscustomobject]@{ Exists = $false; Value = $null } }
    }
    return [pscustomobject]@{ Exists = $true; Value = $cur }
}
function Get-Files { param($Item) if ($Item.Contains("files")) { return @($Item.files) } return @($rules.preferences.default_files) }

$items = @($rules.preferences.items)
$brief = Read-Json (Join-Path $repoRoot "examples/config/daily-brief.config.json")

try {
    # ===================================================================
    Write-Output "[1] registry integrity: every preference exists, once, with one value everywhere"
    Assert-True ($items.Count -ge 20) "registry must list the preferences (got $($items.Count))"
    $ids = @($items | ForEach-Object { $_.id })
    Assert-True ($ids.Count -eq @($ids | Sort-Object -Unique).Count) "preference ids must be unique"
    foreach ($item in $items) {
        Assert-True (-not [string]::IsNullOrWhiteSpace([string]$item.label) -and $null -ne $item.user_facing) "preference $($item.id) needs a label and user_facing"
        $values = @{}
        foreach ($name in (Get-Files $item)) {
            Assert-True ($canonicalNames -contains $name) "preference $($item.id) lists unknown file $name"
            foreach ($rel in @("examples/config/$name") + @($profileIds | ForEach-Object { "examples/config/profiles/$_/$name" })) {
                $v = Get-At (Read-Json (Join-Path $repoRoot $rel)) $item.id
                # A registered default (Issue #45 recap triggers) lets the key be absent.
                $hasDefault = $item.Contains('default')
                Assert-True ($v.Exists -or $hasDefault) "preference $($item.id) missing in $rel"
                if ($v.Exists) { $values[$rel] = ($v.Value | ConvertTo-Json -Compress -Depth 5) }
                elseif ($hasDefault) { $values[$rel] = ($item.default | ConvertTo-Json -Compress -Depth 5) }
            }
        }
        Assert-True (@($values.Values | Sort-Object -Unique).Count -le 1) "preference $($item.id) has more than one value across files/snapshots: $(($values.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; ')"
        foreach ($c in @($item.consumers)) { Assert-True (Test-Path -LiteralPath (Join-Path $repoRoot $c) -PathType Leaf) "preference $($item.id): consumer $c does not exist" }
    }
    $r = & $pwshPath -NoProfile -File (Join-Path $repoRoot "scripts/validate-config.ps1") -ConfigRoot (Join-Path $repoRoot "examples/config") 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "the shipped example config must validate: $($r -join ' ')"

    # ===================================================================
    Write-Output "[2] every consumer reads the key it is registered for"
    foreach ($item in $items) {
        $segs = @($item.id -split '\.')
        foreach ($c in @($item.consumers)) {
            $src = [IO.File]::ReadAllText((Join-Path $repoRoot $c), $utf8NoBom)
            if ($c -like "*.md") {
                Assert-True ($src.Contains($item.id)) "$c must reference ``$($item.id)`` (prompts name the key, config holds the value)"
            }
            else {
                $ok = ($src.Contains($item.id)) -or (@($segs | Where-Object { -not $src.Contains($_) }).Count -eq 0)
                Assert-True $ok "$c must read $($item.id)"
            }
        }
    }

    # ===================================================================
    Write-Output "[3] no prompt / contract doc / script restates a production value"
    $promptFiles = @("prompt/collector-runtime.md", "prompt/writer-sender-runtime.md", "prompt/gpt-supervisor-runtime.md", "prompt/recovery-policy.md", "prompt/full-run.md", "docs/deployment-modes.md", "SKILL.md", "docs/daily-content-policy.md", "docs/daily-run-contract.md", "docs/daily-research-policy.md", "docs/daily-artifact-schema.md", "docs/four-stage-runtime-design.md", "scripts/调用方式.md")
    $scriptFiles = @("scripts/send-if-ready.ps1", "scripts/recover-daily-brief.ps1", "scripts/switch-profile.ps1", "scripts/settings/settings-server.ps1", "scripts/settings/app.js", "scripts/settings/engine.js", "scripts/settings/handoff.js", "scripts/settings/doctor-view.js")
    $texts = @{}
    foreach ($f in $promptFiles + $scriptFiles) { $texts[$f] = [IO.File]::ReadAllText((Join-Path $repoRoot $f), $utf8NoBom) }

    # 3a. "<key>=<value>" / "<key> (<value>)" for every numeric preference.
    foreach ($item in $items) {
        $v = (Get-At $brief $item.id)
        if (-not $v.Exists) { $v = Get-At (Read-Json (Join-Path $repoRoot "examples/config/daily-brief.config.json")) $item.id }
        if ($v.Value -isnot [long] -and $v.Value -isnot [int] -and $v.Value -isnot [double]) { continue }
        $leaf = [regex]::Escape(@($item.id -split '\.')[-1])
        $val = [regex]::Escape([string]$v.Value)
        foreach ($f in $promptFiles) {
            $m = [regex]::Match($texts[$f], "$leaf``?\s*(?:=|＝|[（(]\s*≈?)\s*$val(?![\d.])")
            Assert-True (-not $m.Success) "$f restates $($item.id) as '$($m.Value)'; reference the key only"
        }
    }

    # 3b. Phrases that restate today's values in prose, built from config.
    $n = $brief.news; $dr = $brief.deep_reading; $t = $n.timeliness
    $phrases = @(
        "约 $($n.count_target) 条", "达到 $($n.count_target) 条", "获得 $($n.count_target) 条", "保留原 $($n.count_target) 条", "少于 $($n.count_target) 条",
        "扩容到 $($n.count_target + 1)-$($n.count_max)", "第 $($n.count_target + 1) 或第 $($n.count_max) 条", "expansion to $($n.count_target + 1)-$($n.count_max)",
        "$($t.current_hours) 小时内", "$($t.current_hours)-$($t.recent_hours) 小时", "超过 $($t.recent_hours) 小时", "超 $($t.recent_hours) 小时", "超过 $($t.hard_expiry_days) 天", "($($t.hard_expiry_days) days)",
        "within $($t.current_hours)h", "$($t.current_hours)-$($t.recent_hours)h", "over $($t.recent_hours)h",
        "最近 $($dr.dedupe_days) 天", "0 或 $($dr.count_target) 篇", "目标：$($dr.count_target) 篇", "(normally $($dr.count_target))", "通常为 $($dr.count_target) 条",
        "最多执行 $($n.supplement_queries.max_queries) 条", "最多再核验 $($n.selection_policy.post_target_lookahead_limit)", "up to $($n.supplement_queries.max_queries), only when", "(up to $($n.selection_policy.post_target_lookahead_limit) more"
    )
    foreach ($f in $promptFiles) {
        foreach ($p in $phrases) { Assert-True (-not $texts[$f].Contains($p)) "$f restates a production value: '$p'" }
    }

    # 3c. Schedule times: stage prompts, SKILL.md and the scripts take them
    # from config schedule.* (README may show the defaults to users).
    $times = @($brief.schedule.collector, $brief.schedule.writer_sender, $brief.schedule.supervisor, $brief.schedule.recovery)
    $parts = $brief.schedule.recovery -split ':'
    $times += ("{0:D2}:{1:D2}" -f [int]$parts[0], ([int]$parts[1] + 1))
    foreach ($f in $promptFiles + $scriptFiles) {
        foreach ($tm in $times) {
            $hits = @([regex]::Matches($texts[$f], "(?<![\d:])$([regex]::Escape($tm))(?![\d])") | ForEach-Object { $_.Value })
            Assert-True ($hits.Count -eq 0) "$f hardcodes the schedule time $tm; use config schedule.*"
        }
    }
    foreach ($f in $scriptFiles) {
        Assert-True ($texts[$f] -notmatch '\b480\b|\b510\b') "$f must not hardcode the run window in minutes"
    }

    # Production routing has one authority.
    Assert-True ($texts["SKILL.md"] -match 'Production daily entries are the four stage prompts') "SKILL.md must name the production entries (no second authority)"

    # ===================================================================
    Write-Output "[4] valid ranges: in-range changes accepted, out-of-range rejected"
    function New-ConfigWorkspace { param([string]$Name) $d = Join-Path $tempRoot $Name; $null = New-TestConfigRoot $d; return $d }
    function Set-Everywhere {
        param([string]$Ws, [string]$Old, [string]$New, [string[]]$Files = $canonicalNames)
        foreach ($name in $Files) {
            foreach ($p in @((Join-Path $Ws $name)) + @($profileIds | ForEach-Object { Join-Path (Join-Path (Join-Path $Ws "profiles") $_.Replace("example-", "test-")) $name })) {
                $txt = [IO.File]::ReadAllText($p, $utf8NoBom)
                $idx = $txt.IndexOf($Old)
                Assert-True ($idx -ge 0) "fixture anchor '$Old' missing in $p"
                if ($idx -ge 0) { [IO.File]::WriteAllText($p, $txt.Substring(0, $idx) + $New + $txt.Substring($idx + $Old.Length), $utf8NoBom) }
            }
        }
    }
    function Test-Validate { param([string]$Ws) $out = & $pwshPath -NoProfile -File (Join-Path $repoRoot "scripts/validate-config.ps1") -ConfigRoot $Ws 2>&1; return [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($out -join "`n") } }

    $ct = [int]$n.count_target; $cm = [int]$n.count_max
    $ws = New-ConfigWorkspace "in-range"
    Set-Everywhere $ws "`"count_target`": $ct," "`"count_target`": $($ct + 1),"
    $r = Test-Validate $ws
    Assert-True ($r.Code -eq 0) "count_target $($ct + 1) (<= count_max $cm) everywhere must be accepted: $($r.Text)"
    $ws = New-ConfigWorkspace "out-of-range"
    Set-Everywhere $ws "`"count_target`": $ct," "`"count_target`": $($cm + 1),"
    $r = Test-Validate $ws
    Assert-True ($r.Code -eq 1 -and $r.Text -match 'news-count-order-max') "count_target above count_max must be rejected: $($r.Text)"
    $ws = New-ConfigWorkspace "dr-off"
    foreach ($name in $canonicalNames) {
        foreach ($p in @((Join-Path $ws $name)) + @($profileIds | ForEach-Object { Join-Path (Join-Path (Join-Path $ws "profiles") $_.Replace("example-", "test-")) $name })) {
            $txt = [IO.File]::ReadAllText($p, $utf8NoBom)
            $txt = [regex]::Replace($txt, '("deep_reading":\s*\{\s*"enabled":\s*)true', '${1}false', 1)
            [IO.File]::WriteAllText($p, $txt, $utf8NoBom)
        }
    }
    $r = Test-Validate $ws
    Assert-True ($r.Code -eq 0) "turning Deep Reading off everywhere must be accepted: $($r.Text)"
    Assert-True (-not (Get-At (Read-Json (Join-Path $ws "daily-brief.config.json")) "deep_reading.enabled").Value) "fixture: deep_reading.enabled must now be false"

    # ===================================================================
    Write-Output "[5] behavior follows config: send-if-ready, recovery, validator"
    $data = Join-Path $tempRoot "data"
    $month = Join-Path $data "2026-06"
    $statusDir = Join-Path $data "status"
    New-Item -ItemType Directory -Path $month, $statusDir -Force | Out-Null
    $marker = Join-Path $tempRoot "mail-sent.txt"
    $mailTool = Join-Path $tempRoot "fake-mail.ps1"
    $mailCalls = Join-Path $tempRoot "mail-call-count.txt"
    [IO.File]::WriteAllText($mailTool, "[System.IO.File]::AppendAllText('$mailCalls', 'call' + [Environment]::NewLine); [System.IO.File]::WriteAllText('$marker', (`$args -join '|'), [System.Text.UTF8Encoding]::new(`$false)); exit 0", $utf8NoBom)
    function Get-MailCalls { return @(Get-Content -LiteralPath $mailCalls -ErrorAction SilentlyContinue | Where-Object { $_ }).Count }
    function Reset-Mail { Remove-Item -LiteralPath $marker, $mailCalls -Force -ErrorAction SilentlyContinue }
    # send-if-ready renders into its own folder under the temp directory and
    # removes it afterwards; a private temp directory makes that checkable.
    $scratchTmp = Join-Path $tempRoot "tmp"
    New-Item -ItemType Directory -Path $scratchTmp -Force | Out-Null
    $env:TMP = $scratchTmp; $env:TEMP = $scratchTmp
    function Get-RenderLeftovers { return @(Get-ChildItem -LiteralPath $scratchTmp -Force -ErrorAction SilentlyContinue).Count }
    $runtimeFile = Join-Path $tempRoot "runtime.local.json"
    [IO.File]::WriteAllText($runtimeFile, ([ordered]@{ schema_version = 1; machine_id = "authority-test"; data_root = $data; config_root = (New-TestConfigRoot "$data-config"); tools = [ordered]@{ email_command = $mailTool } } | ConvertTo-Json -Depth 4), $utf8NoBom)
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $runtimeFile
    # Stand-in for email-theme/render_email.py (no network): logs its
    # arguments, writes the HTML, and a cover when --cover-file is given.
    # FAKE_RENDER_MODE: fail = exit 1 at once; partial = cover written and
    # announced, then exit 1; ghostcover = HTML written, a cover announced
    # that does not exist.
    $renderLog = Join-Path $tempRoot "render-args.txt"
    $fakeRender = Join-Path $tempRoot "fake_render.py"
    [IO.File]::WriteAllText($fakeRender, @"
import os, sys
from pathlib import Path
a = sys.argv[1:]
Path(r'$renderLog').write_text('|'.join(a), encoding='utf-8')
mode = os.environ.get('FAKE_RENDER_MODE', '')
if mode == 'fail':
    print('[ERROR] boom', file=sys.stderr); sys.exit(1)
c = Path(a[a.index('--cover-out') + 1] + '.jpg')
if mode == 'partial':
    c.write_bytes(b'\xff\xd8'); print('COVER_FILE=' + str(c)); print('[ERROR] died after the cover', file=sys.stderr); sys.exit(1)
if '--cover-file' in a:
    c.write_bytes(b'\xff\xd8'); print('COVER_FILE=' + str(c))
if mode == 'ghostcover':
    print('COVER_FILE=' + str(c.with_name('missing.jpg')))
out = Path(a[a.index('--out') + 1]); out.parent.mkdir(parents=True, exist_ok=True)
out.write_text('<html><img src="cid:daily-brief-cover"></html>', encoding='utf-8')
"@, $utf8NoBom)
    $env:DAILY_BRIEF_RENDER_EMAIL = $fakeRender
    $emailHtml = Join-Path $data "evidence/2026-06-05/email.html"

    $date = "2026-06-05"
    $briefPath = Join-Path $month "$date-早间简报.md"
    $fixture = @"
# 2026年06月05日（星期五）早间简报

## 🌤 今日天气

### 大阪·八尾

- 天气：晴
- 气温：最高 25℃ / 最低 18℃
- 降水概率：上午 10%，下午 20%
- 带伞建议：无需带伞
- 预警/注意报：无
- 来源：[测试天气来源](https://example.com/weather)

## 📰 今日要闻

1. **测试新闻** — 已由来源正文支持。[来源](https://example.com/news)

## 📖 今日值得读

今日未启用深度阅读推荐。

## 💬 今日寄语

把注意力留给今天真正重要的一件事。
"@
    [IO.File]::WriteAllText($briefPath, $fixture, $utf8NoBom)
    $validator = Join-Path $repoRoot "scripts/validate-daily-brief.ps1"
    $vout = & $pwshPath -NoProfile -File $validator -FilePath $briefPath -ExpectedDate $date 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "validator must accept the Deep-Reading-disabled marker: $($vout -join ' ')"
    $conflict = $fixture.Replace("今日未启用深度阅读推荐。", "今日未启用深度阅读推荐。`n`n- **一篇文章**`n  - 类型：分析`n  - 推荐理由：x`n  - 适合用途：y`n  - 来源：[Pew](https://example.com/dr)")
    $conflictPath = Join-Path $tempRoot "conflict-$date-早间简报.md"
    [IO.File]::WriteAllText($conflictPath, $conflict, $utf8NoBom)
    $null = & $pwshPath -NoProfile -File $validator -FilePath $conflictPath -ExpectedDate $date 2>&1
    Assert-True ($LASTEXITCODE -ne 0) "validator must reject 'Deep Reading disabled' together with a recommendation"

    function New-Sendable {
        $s = [ordered]@{ date = $date; run_started = $true; brief_written = $true; brief_path = $briefPath; validator_status = "PASS"; self_check_status = "PASS"; gate_status = "SENDABLE"; delivery_allowed = $true; delivery_reason = "validator_pass_controller_self_check_pass"; email_sent = $false; sent_at = $null; error = $null; updated_at = ""; manual_review_required = $false }
        [IO.File]::WriteAllText((Join-Path $statusDir "$date.json"), ($s | ConvertTo-Json), $utf8NoBom)
    }
    function New-ScratchBriefConfig {
        param([bool]$AutoSend = $true, [bool]$Recovery = $true, [string]$Subject = "")
        $c = Read-Json (Join-Path $repoRoot "examples/config/daily-brief.config.json")
        $c.profile.id = "test-osaka"  # the example id itself is refused
        $c.send_if_ready.enabled = $AutoSend
        $c.recovery.enabled = $Recovery
        if ($Subject) { $c.email.subject_format = $Subject }
        $p = Join-Path $tempRoot ("brief-" + [guid]::NewGuid().ToString("N") + ".json")
        [IO.File]::WriteAllText($p, ($c | ConvertTo-Json -Depth 20), $utf8NoBom)
        return $p
    }
    $send = Join-Path $repoRoot "scripts/send-if-ready.ps1"
    $recover = Join-Path $repoRoot "scripts/recover-daily-brief.ps1"
    $statusFile = Join-Path $statusDir "$date.json"

    # auto-send off: nothing sent, status untouched, exit 3
    New-Sendable
    $before = Get-FileHash -LiteralPath $statusFile
    $out = & $pwshPath -NoProfile -File $send -Date $date -ConfigPath (New-ScratchBriefConfig -AutoSend $false) 2>&1
    Assert-True ($LASTEXITCODE -eq 3 -and ($out -join ' ') -match 'DELIVERY_DISABLED_BY_CONFIG') "send-if-ready with send_if_ready.enabled=false must exit 3 DELIVERY_DISABLED_BY_CONFIG: $($out -join ' ')"
    Assert-True (-not (Test-Path -LiteralPath $marker)) "auto-send off must not call the email tool"
    Assert-True ((Get-FileHash -LiteralPath $statusFile).Hash -eq $before.Hash) "auto-send off must not change the status"

    # recovery with auto-send off: AUTO_SEND_DISABLED, nothing sent, status kept
    $out = & $pwshPath -NoProfile -File $recover -Date $date -ConfigPath (New-ScratchBriefConfig -AutoSend $false) 2>&1
    Assert-True ($LASTEXITCODE -eq 0 -and ($out -join ' ') -match 'AUTO_SEND_DISABLED') "recovery must report AUTO_SEND_DISABLED: $($out -join ' ')"
    Assert-True (-not (Test-Path -LiteralPath $marker) -and (Get-FileHash -LiteralPath $statusFile).Hash -eq $before.Hash) "recovery with auto-send off must neither send nor touch the status"

    # recovery off: exits before anything, even without a usable runtime
    $env:DAILY_BRIEF_RUNTIME_CONFIG = Join-Path $tempRoot "missing\runtime.local.json"
    $out = & $pwshPath -NoProfile -File $recover -Date $date -ConfigPath (New-ScratchBriefConfig -Recovery $false) 2>&1
    Assert-True ($LASTEXITCODE -eq 0 -and ($out -join ' ') -match 'RECOVERY_DISABLED_BY_CONFIG') "recovery.enabled=false must exit 0 before resolving the runtime: $($out -join ' ')"
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $runtimeFile
    Assert-True ((Get-FileHash -LiteralPath $statusFile).Hash -eq $before.Hash) "disabled recovery must not touch the status"

    # auto-send on: sends once, subject comes from config email.subject_format
    $out = & $pwshPath -NoProfile -File $send -Date $date -ConfigPath (New-ScratchBriefConfig -Subject "'AUTHORITY' yyyy-MM-dd") 2>&1
    Assert-True ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $marker)) "send-if-ready with auto-send on must call the email tool: $($out -join ' ')"
    if (Test-Path -LiteralPath $marker) {
        $sentArgs = [IO.File]::ReadAllText($marker, $utf8NoBom)
        Assert-True ($sentArgs -match '--subject\|AUTHORITY 2026-06-05\|--body-file') "the subject must follow config email.subject_format, got '$sentArgs'"
        Assert-True ($sentArgs -match '\|--html-file\|[^|]*daily-brief-email-[0-9a-f]{32}[\\/]email\.html$') "the email tool must get this call's own rendered HTML (no cover when the renderer had none), got '$sentArgs'"
        Assert-True ((Get-MailCalls) -eq 1 -and (Get-RenderLeftovers) -eq 0) "one send, and the render folder is removed afterwards: calls=$(Get-MailCalls) leftovers=$(Get-RenderLeftovers)"
        $renderArgs = [IO.File]::ReadAllText($renderLog, $utf8NoBom)
        Assert-True ($renderArgs -match '--palette\|amber$') "the renderer must get config email.palette and no cover option (Bing = renderer default), got '$renderArgs'"
        Assert-True (($out -join ' ') -match 'EMAIL_LAYOUT=html-file' -and (Test-Path -LiteralPath $emailHtml)) "a rendered send reports EMAIL_LAYOUT=html-file and keeps evidence/<date>/email.html: $($out -join ' ')"
    }
    Reset-Mail

    # email.palette / email.cover follow config (settings panel)
    function New-LookConfig([string]$Palette, [string]$Cover) {
        $p = New-ScratchBriefConfig
        $c = Read-Json $p
        $c.email.palette = $Palette
        $c.email.cover = $Cover
        [IO.File]::WriteAllText($p, ($c | ConvertTo-Json -Depth 20), $utf8NoBom)
        return $p
    }
    New-Sendable
    $null = & $pwshPath -NoProfile -File $send -Date $date -ConfigPath (New-LookConfig "teal" "none") 2>&1
    $sentArgs = if (Test-Path -LiteralPath $marker) { [IO.File]::ReadAllText($marker, $utf8NoBom) } else { "" }
    $renderArgs = [IO.File]::ReadAllText($renderLog, $utf8NoBom)
    Assert-True ($renderArgs -match '--palette\|teal\|--no-cover$' -and $sentArgs -match '\|--html-file\|' -and $sentArgs -notmatch 'inline-image') "email.palette=teal, email.cover=none must reach the renderer and send without a cover, got '$renderArgs' / '$sentArgs'"
    Reset-Mail
    $coverDir = Join-Path $data "covers"
    New-Item -ItemType Directory -Path $coverDir -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $coverDir "a.jpg"), [byte[]](0xFF, 0xD8, 0xFF))
    New-Sendable
    $null = & $pwshPath -NoProfile -File $send -Date $date -ConfigPath (New-LookConfig "amber" "local") 2>&1
    $sentArgs = if (Test-Path -LiteralPath $marker) { [IO.File]::ReadAllText($marker, $utf8NoBom) } else { "" }
    $renderArgs = [IO.File]::ReadAllText($renderLog, $utf8NoBom)
    Assert-True ($renderArgs -match '\|--cover-file\|.*covers[\\/]a\.jpg$') "email.cover=local must pass a picture from <data_root>/covers to the renderer, got '$renderArgs'"
    $coverSent = if ($sentArgs -match '\|--inline-image\|daily-brief-cover=(.+)$') { $Matches[1] } else { $null }
    Assert-True ($coverSent -and -not (Test-Path -LiteralPath $coverSent)) "the cover must be sent as --inline-image daily-brief-cover=<file> and deleted afterwards, got '$sentArgs'"
    Remove-Item -LiteralPath $coverDir -Recurse -Force
    New-Sendable
    $out = & $pwshPath -NoProfile -File $send -Date $date -ConfigPath (New-LookConfig "amber" "local") 2>&1
    $sentArgs = if (Test-Path -LiteralPath $marker) { [IO.File]::ReadAllText($marker, $utf8NoBom) } else { "" }
    $renderArgs = [IO.File]::ReadAllText($renderLog, $utf8NoBom)
    Assert-True ($renderArgs -match '\|--no-cover$' -and ($out -join ' ') -match 'COVER_LOCAL_EMPTY') "email.cover=local with no pictures must render without a cover, got '$renderArgs'"
    Assert-True ((Read-Json $statusFile).email_sent -eq $true) "a successful send must set email_sent=true"
    Assert-True ((Test-Path -LiteralPath $emailHtml) -and [IO.File]::ReadAllText($emailHtml) -match 'cid:daily-brief-cover') "a rendered send keeps a copy in evidence/<date>/email.html"
    Reset-Mail

    # renderer problems: EMAIL_RENDER_FAILED, exactly one send with the plain
    # Markdown layout, the earlier evidence email.html removed, nothing left in temp
    $coverDir = Join-Path $data "covers"
    New-Item -ItemType Directory -Path $coverDir -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $coverDir "a.jpg"), [byte[]](0xFF, 0xD8, 0xFF))
    foreach ($mode in 'fail', 'partial', 'ghostcover') {
        $env:FAKE_RENDER_MODE = $mode
        New-Sendable
        $out = & $pwshPath -NoProfile -File $send -Date $date -ConfigPath (New-LookConfig "amber" "local") 2>&1
        $sendExit = $LASTEXITCODE
        $env:FAKE_RENDER_MODE = $null
        $sentArgs = if (Test-Path -LiteralPath $marker) { [IO.File]::ReadAllText($marker, $utf8NoBom) } else { "" }
        Assert-True ($sendExit -eq 0 -and (Get-MailCalls) -eq 1 -and $sentArgs -match '\|--body-file\|[^|]*\|--markdown$') "render $mode : exactly one send with --markdown, got exit=$sendExit calls=$(Get-MailCalls) '$sentArgs'"
        Assert-True (($out -join ' ') -match 'EMAIL_RENDER_FAILED' -and ($out -join ' ') -match 'EMAIL_LAYOUT=markdown-fallback') "render $mode must be reported: $($out -join ' ')"
        Assert-True (-not (Test-Path -LiteralPath $emailHtml) -and (Get-RenderLeftovers) -eq 0) "render $mode : no stale evidence email.html and nothing left in temp (leftovers=$(Get-RenderLeftovers))"
        Reset-Mail
    }
    Remove-Item -LiteralPath $coverDir -Recurse -Force

    # the real renderer (no cover, so no network) writes the evidence HTML
    $null = & python -c "import markdown" 2>&1
    if ($LASTEXITCODE -eq 0) {
        $env:DAILY_BRIEF_RENDER_EMAIL = $null
        New-Sendable
        $out = & $pwshPath -NoProfile -File $send -Date $date -ConfigPath (New-LookConfig "indigo" "none") 2>&1
        $env:DAILY_BRIEF_RENDER_EMAIL = $fakeRender
        $sentArgs = if (Test-Path -LiteralPath $marker) { [IO.File]::ReadAllText($marker, $utf8NoBom) } else { "" }
        $page = if (Test-Path -LiteralPath $emailHtml) { [IO.File]::ReadAllText($emailHtml, $utf8NoBom) } else { "" }
        Assert-True ($sentArgs -match '\|--html-file\|' -and (Get-MailCalls) -eq 1 -and $page -match 'class="db-card"' -and ($out -join ' ') -match 'EMAIL_LAYOUT=html-file') "the real renderer must produce the daily-brief HTML: $($out -join ' ')"
        Reset-Mail
    }
    else { Write-Output "  (skip) python cannot import markdown; real renderer not exercised" }

    # an older email tool without --html-file: one call only, no retry, failure recorded for Recovery
    $mailToolSource = [IO.File]::ReadAllText($mailTool, $utf8NoBom)
    $callLog = Join-Path $tempRoot "mail-calls.txt"
    # like an old send_mail.py: a native process writes the argparse error to stderr and exits 2
    $oldTool = Join-Path $tempRoot "old_send_mail.py"
    [IO.File]::WriteAllText($oldTool, "import sys`nsys.stderr.write('usage: send_mail.py ...\nsend_mail.py: error: unrecognized arguments: --html-file x.html\n')`nsys.exit(2)`n", $utf8NoBom)
    [IO.File]::WriteAllText($mailTool, "[System.IO.File]::AppendAllText('$callLog', (`$args -join '|') + [Environment]::NewLine); if (`$args -contains '--html-file') { & python '$oldTool'; exit `$LASTEXITCODE }; [System.IO.File]::WriteAllText('$marker', (`$args -join '|'), [System.Text.UTF8Encoding]::new(`$false)); exit 0", $utf8NoBom)
    New-Sendable
    $out = & $pwshPath -NoProfile -File $send -Date $date -ConfigPath (New-ScratchBriefConfig) 2>&1
    $sendExit = $LASTEXITCODE
    $calls = @(Get-Content -LiteralPath $callLog -ErrorAction SilentlyContinue | Where-Object { $_ })
    $st = Read-Json $statusFile
    Assert-True ($sendExit -eq 1 -and $calls.Count -eq 1 -and -not (Test-Path -LiteralPath $marker)) "an incompatible email tool must be called exactly once and never retried: exit=$sendExit calls=$($calls.Count) $($out -join ' ')"
    Assert-True ($st.email_sent -eq $false -and $st.delivery_allowed -eq $true -and $st.error -match '^EMAIL_TOOL_INCOMPATIBLE') "an incompatible email tool must leave an EMAIL_TOOL_INCOMPATIBLE error and keep the approval for Recovery, got '$($st.error)'"

    # any other non-zero exit (here 2 without the --html-file message) is also not retried
    Remove-Item -LiteralPath $callLog -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText($mailTool, "[System.IO.File]::AppendAllText('$callLog', 'call' + [Environment]::NewLine); Write-Output 'some other failure'; exit 2", $utf8NoBom)
    New-Sendable
    $out = & $pwshPath -NoProfile -File $send -Date $date -ConfigPath (New-ScratchBriefConfig) 2>&1
    $sendExit = $LASTEXITCODE
    $calls = @(Get-Content -LiteralPath $callLog -ErrorAction SilentlyContinue | Where-Object { $_ })
    $st = Read-Json $statusFile
    Assert-True ($sendExit -eq 1 -and $calls.Count -eq 1 -and $st.error -eq 'Email send failed with exit code 2') "exit code 2 alone must not trigger a retry: exit=$sendExit calls=$($calls.Count) error='$($st.error)'"
    [IO.File]::WriteAllText($mailTool, $mailToolSource, $utf8NoBom)
    Remove-Item -LiteralPath $marker, $callLog -Force -ErrorAction SilentlyContinue

    # recovery with auto-send on resends an approved, unsent brief (regression)
    New-Sendable
    $out = & $pwshPath -NoProfile -File $recover -Date $date -ConfigPath (New-ScratchBriefConfig) 2>&1
    Assert-True ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $marker) -and -not (Test-Path -LiteralPath $statusFile)) "recovery with auto-send on must resend and clean up the status: $($out -join ' ')"
}
finally {
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $savedEnv.cfg
    $env:DAILY_BRIEF_TEST_ROOTS = $savedEnv.roots
    $env:DAILY_BRIEF_RENDER_EMAIL = $savedEnv.render
    $env:FAKE_RENDER_MODE = $null
    $env:TMP = $savedEnv.tmp
    $env:TEMP = $savedEnv.temp
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) {
    Write-Output "$($failures.Count) config-authority assertion(s) failed."
    Write-Output "FAIL"
    exit 1
}
Write-Output "All config-authority tests PASS."
Write-Output "PASS"
exit 0

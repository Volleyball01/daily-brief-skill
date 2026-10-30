param()

# Repository-wide documentation checks. Read tracked files only: user drafts
# are not release content. No runtime, email, scheduler or data access.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$files = @(& git -C $repo -c core.quotepath=off ls-files) + @(& git -C $repo -c core.quotepath=off ls-files --others --exclude-standard docs prompt tests)
$problems = [Collections.Generic.List[string]]::new()
$links = 0
$references = 0
$commands = 0

function Slug([string]$heading) {
    return (($heading.Trim().ToLowerInvariant() -replace '[^\p{L}\p{N}_\-\s]', '') -replace '\s', '-')
}

foreach ($relative in $files) {
    $full = Join-Path $repo $relative
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
    if ([IO.Path]::GetExtension($relative) -notin @('.md', '.json', '.js', '.ps1', '.html', '.css', '.txt', '.yml', '.yaml')) { continue }
    $bytes = [IO.File]::ReadAllBytes($full)
    if ($relative -notlike '*.ps1' -and $bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) {
        $problems.Add("UTF-8 BOM: $relative")
    }
    $text = [Text.Encoding]::UTF8.GetString($bytes)
    if ($relative -notlike '*.md') { continue }
    # Code fences contain illustrative links, not navigable repository links.
    $prose = [regex]::Replace($text, '(?ms)^```[^\n]*\n.*?^```\s*$', '')
    foreach ($m in [regex]::Matches($prose, '\[[^\]\r\n]+\]\(([^)\r\n]+)\)')) {
        $url = $m.Groups[1].Value.Trim().Trim('<', '>')
        if ($url -match '^(https?://|mailto:)' -or $url -match '^(URL|链接)$') { continue }
        $parts = $url -split '#', 2
        $path = [uri]::UnescapeDataString($parts[0])
        $target = if ($path) { [IO.Path]::GetFullPath((Join-Path (Split-Path $full -Parent) $path)) } else { $full }
        $links++
        if (-not (Test-Path -LiteralPath $target)) { $problems.Add("Broken link: $relative -> $url"); continue }
        if ($parts.Count -eq 2 -and $parts[1] -and $target -like '*.md') {
            $headings = @([regex]::Matches([IO.File]::ReadAllText($target), '(?m)^#{1,6}\s+(.+?)\s*$') | ForEach-Object { Slug $_.Groups[1].Value })
            if ([uri]::UnescapeDataString($parts[1]) -notin $headings) { $problems.Add("Broken anchor: $relative -> $url") }
        }
    }
    # Literal paths in current docs/prompts: root-relative contract references,
    # not runtime-derived paths, schema examples or historical records.
    if ($relative -like '设计参考/*' -or $relative -like 'issues/*' -or $relative -eq 'run-reports/SKILL.md') { continue }
    foreach ($m in [regex]::Matches($text, '`((?:docs|prompt|scripts|config|templates|examples|tests)/[^`<>*\r\n]+\.(?:md|ps1|json|jsonl|js|html|css))`')) {
        $references++
        if (-not (Test-Path -LiteralPath (Join-Path $repo $m.Groups[1].Value))) {
            $problems.Add("Broken literal path: $relative -> $($m.Groups[1].Value)")
        }
    }
}

$skill = [IO.File]::ReadAllText((Join-Path $repo 'SKILL.md'))
foreach ($entry in @('full-run', 'collector-runtime', 'writer-sender-runtime', 'gpt-supervisor-runtime', 'recovery-policy', 'weekly-runtime', 'monthly-recap', 'monthly-archive', 'recap-reminder')) {
    if (-not $skill.Contains("(prompt/$entry.md)")) { $problems.Add("Missing route: $entry") }
    $entryText = [IO.File]::ReadAllText((Join-Path $repo "prompt/$entry.md"))
    if ($entryText -match '（Issue #(?:42|45)(?:，先于预扫描)?）') { $problems.Add("Historical Issue label in production prompt: $entry") }
}
$policies = @{ 'collector-runtime' = 'daily-research-policy'; 'writer-sender-runtime' = 'daily-content-policy'; 'gpt-supervisor-runtime' = 'daily-content-policy' }
foreach ($entry in $policies.Keys) {
    if (-not ([IO.File]::ReadAllText((Join-Path $repo "prompt/$entry.md"))).Contains("docs/$($policies[$entry]).md")) {
        $problems.Add("Policy consumer not routed: $entry")
    }
}

# Scheduler template has one authority; runtime entries remain the existing routes.
$deployment = [IO.File]::ReadAllText((Join-Path $repo 'docs/deployment-modes.md'))
$templateBlocks = @([regex]::Matches($deployment, '(?ms)^```text\r?\n(执行 Daily Brief <任务名>。.*?)^```'))
if ($templateBlocks.Count -ne 1) { $problems.Add('Expected one canonical scheduler template') }
else {
    $template = $templateBlocks[0].Groups[1].Value
    if (-not $template.Contains('<absolute-skill-root>\prompt\<canonical-entry>.md') -or
        -not $template.Contains('该绝对路径仅用于定位 Daily Brief skill 入口。')) {
        $problems.Add('Scheduler template bootstrap boundary missing')
    }
    if ($template -match 'SKILL\.md|weather\.json|collector_status|schedule\.|send-if-ready|resolve-runtime') {
        $problems.Add('Scheduler template duplicates execution rules or adds a pre-read')
    }
}
foreach ($relative in $files) {
    if ($relative -eq 'docs/deployment-modes.md' -or $relative -like '设计参考/*' -or $relative -like 'run-reports/*') { continue }
    $full = Join-Path $repo $relative
    if ((Test-Path -LiteralPath $full -PathType Leaf) -and $relative -like '*.md' -and
        [IO.File]::ReadAllText($full).Contains('执行 Daily Brief <任务名>。')) {
        $problems.Add("Duplicate scheduler template: $relative")
    }
}

$getting = [IO.File]::ReadAllText((Join-Path $repo 'docs/getting-started.md'))
foreach ($m in [regex]::Matches($getting, '(?m)^pwsh -NoProfile -File "<skill_root>/([^"\r\n]+)"([^\r\n]*)$')) {
    $scriptPath = Join-Path $repo $m.Groups[1].Value
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$errors)
    if ($errors.Count) { $problems.Add("Command script parse error: $scriptPath") }
    $params = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
    foreach ($flag in [regex]::Matches($m.Groups[2].Value, '(?<!\S)-([A-Za-z][A-Za-z0-9]*)')) {
        if ($flag.Groups[1].Value -notin $params) { $problems.Add("Unsupported command flag: $($m.Value)") }
    }
    $commands++
}
# 12: the core setup / verification commands (the one-off migration commands were retired).
if ($commands -lt 12 -or -not $getting.Contains('resolve-runtime.ps1" -Stage reminder')) { $problems.Add('Getting Started commands/reminder readiness incomplete') }

# Scan removed/moved source paths everywhere. A historical record may mention a
# retired path as history; migration/tests may mention the retired config to
# assert that it is rejected. None is an active file consumer.
$removed = @(& git -C $repo -c core.quotepath=off diff main --name-only --diff-filter=D)
foreach ($relative in $files) {
    if ($relative -like '设计参考/*' -or $relative -like 'issues/*' -or $relative -like 'run-reports/*') { continue }
    $full = Join-Path $repo $relative
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
    $text = [IO.File]::ReadAllText($full)
    foreach ($old in $removed) {
        if ($text.Contains($old)) { $problems.Add("Retired path reference: $relative -> $old") }
    }
}

Write-Output "Checked $links local links/anchors, $references current literal paths, $commands Getting Started command lines, 9 core routes and removed paths. External URLs are syntax-only; historical literal/runtime-derived paths are not active consumers."
if ($problems.Count) { $problems | ForEach-Object { Write-Output $_ }; throw "$($problems.Count) documentation problems" }
Write-Output 'PASS'

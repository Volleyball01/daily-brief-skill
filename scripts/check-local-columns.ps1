#Requires -Version 7.0
<#
.SYNOPSIS
  Checks the brief's weekday columns (本周末活动, 本周日本流行, 本周搜索热点)
  against the verified evidence local_columns.json and removes a column that
  does not match it. Never blocks the brief.

.DESCRIPTION
  The columns are optional: a wrong one is dropped, the rest of the brief is
  sent as usual. A column section is removed when
    - local_columns.json is missing, or its field for the column is null or
      has no items (the writer must not write a column without evidence);
    - an item's link is not one of the evidence links: events item.url,
      trends item.url, music mv_url (a music item without MV has no link);
    - a music item's title (**歌名**) is not one of the evidence titles;
    - it has more items than the evidence.
  A verified column that the brief left out is only reported (a column cannot
  be written here). Deterministic from the brief and the evidence: Check and
  Approve write the same bytes. Lines added by finalize itself (周末天气,
  天气·…, indented 天气) are ignored. Always exits 0 and reports
  LOCAL_COLUMNS_CHECK lines, except for invalid arguments (exit 2).

.PARAMETER BriefPath
  The formal brief Markdown file.
.PARAMETER EvidenceDir
  The day's evidence directory (local_columns.json).
#>

param(
    [Parameter(Mandatory = $true)][string]$BriefPath,
    [Parameter(Mandatory = $true)][string]$EvidenceDir
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom

$Columns = [ordered]@{ events = '本周末活动'; music = '本周日本流行'; trends = '本周搜索热点' }
$ItemPattern = '^\s*\d+[.、]\s+(.*)$'
$LinkPattern = '\]\((https?://[^\s)]+)\)'

function Write-FileAtomic([string]$Path, [string]$Content) {
    $tmp = "$Path.tmp-$PID"
    [IO.File]::WriteAllText($tmp, $Content, $Utf8NoBom)
    [IO.File]::Move($tmp, $Path, $true)
}

function Get-ColumnProblem([string]$Key, $Evidence, [string[]]$Items) {
    # $null when the section matches its evidence, otherwise why it does not.
    if ($null -eq $Evidence -or -not @($Evidence.items).Count) { return 'no verified evidence for this column' }
    $ev = @($Evidence.items)
    if ($Items.Count -gt $ev.Count) { return "$($Items.Count) items, evidence has $($ev.Count)" }
    $allowed = switch ($Key) {
        'music' { @($ev | ForEach-Object { [string]$_.mv_url } | Where-Object { $_ }) }
        default { @($ev | ForEach-Object { [string]$_.url } | Where-Object { $_ }) }
    }
    $titles = @($ev | ForEach-Object { [string]$_.title })
    for ($n = 0; $n -lt $Items.Count; $n++) {
        $text = $Items[$n]
        $links = @([regex]::Matches($text, $LinkPattern) | ForEach-Object { $_.Groups[1].Value })
        foreach ($u in $links) { if ($allowed -notcontains $u) { return "item $($n + 1): link not in evidence ($u)" } }
        if ($Key -ne 'music' -and -not $links.Count) { return "item $($n + 1): no link" }
        if ($Key -eq 'music') {
            $m = [regex]::Match($text, '^\*\*(.+?)\*\*')
            if (-not $m.Success -or $titles -notcontains $m.Groups[1].Value) { return "item $($n + 1): title not in evidence ($($m.Groups[1].Value))" }
        }
    }
    return $null
}

if (-not (Test-Path -LiteralPath $BriefPath -PathType Leaf)) { Write-Output 'LOCAL_COLUMNS_CHECK: SKIPPED (brief not found)'; exit 0 }
if (-not $EvidenceDir) { Write-Output 'LOCAL_COLUMNS_CHECK: invalid -EvidenceDir'; exit 2 }

try {
    $text = [IO.File]::ReadAllText($BriefPath)
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [System.Collections.Generic.List[string]]::new([string[]]($text -split "`r?`n"))
    $evFile = Join-Path $EvidenceDir 'local_columns.json'
    $evidence = $null
    if (Test-Path -LiteralPath $evFile -PathType Leaf) {
        try { $evidence = Get-Content -LiteralPath $evFile -Raw -Encoding UTF8 | ConvertFrom-Json }
        catch { Write-Output "LOCAL_COLUMNS_CHECK: local_columns.json unreadable ($($_.Exception.Message)), columns treated as unverified" }
    }
    $report = @()
    foreach ($key in $Columns.Keys) {
        $title = $Columns[$key]
        $start = -1; $end = $lines.Count
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($start -lt 0 -and $lines[$i] -match "^##\s.*$title") { $start = $i; continue }
            if ($start -ge 0 -and $lines[$i] -match '^##\s') { $end = $i; break }
        }
        $col = if ($evidence) { $evidence.$key } else { $null }
        if ($start -lt 0) {
            if ($col -and @($col.items).Count) { $report += "LOCAL_COLUMNS_CHECK: $key verified but not in the brief (left as is)" }
            continue
        }
        $items = @(for ($i = $start + 1; $i -lt $end; $i++) { if ($lines[$i] -match $ItemPattern) { $Matches[1] } })
        $problem = Get-ColumnProblem $key $col ([string[]]$items)
        if ($null -eq $problem) { $report += "LOCAL_COLUMNS_CHECK: $key ok ($($items.Count))"; continue }
        $lines.RemoveRange($start, $end - $start)
        $report += "LOCAL_COLUMNS_CHECK: $key removed ($problem)"
    }
    $newText = $lines -join $nl
    if ($newText -ne $text) { Write-FileAtomic $BriefPath $newText }
    $report | ForEach-Object { Write-Output $_ }
}
catch {
    Write-Output "LOCAL_COLUMNS_CHECK: SKIPPED ($($_.Exception.Message))"
}
exit 0

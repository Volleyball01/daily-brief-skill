#Requires -Version 7.0
<#
  Settings-window preferences: which browser opens the window and where it
  opens. Machine-local UI state, kept next to runtime.local.json in
  <user home>/.daily-brief/settings-window.json; never part of config/ and
  never committed.

    browser    chrome | edge | firefox | default (system default browser)
               Chrome/Edge open an app window; Firefox and the system default
               open a normal window, which pages cannot move or resize.
    open_mode  centered | maximized | remember
    aspect     16:10 | 16:9          (centered)
    scale      60..100, percent of the screen's work area (centered)
    last       { x, y, w, h, maximized } as the window last reported it, in
               CSS pixels (= Windows logical pixels at 100 % page zoom)

  The browser's --window-size / --window-position / --start-maximized are
  honoured only when the browser starts cold, so they are hints; the page
  places itself with moveTo/resizeTo once it has loaded (app.js), which also
  works while the browser is already running.
#>

$script:SettingsWindowDefaults = [ordered]@{ browser = 'chrome'; open_mode = 'centered'; aspect = '16:10'; scale = 80; last = $null }
$script:SettingsWindowChoices = @{
    browser   = @('chrome', 'edge', 'firefox', 'default')
    open_mode = @('centered', 'maximized', 'remember')
    aspect    = @('16:10', '16:9')
}

function Get-SettingsWindowPrefsPath {
    param([string]$Override = '')
    if (-not [string]::IsNullOrWhiteSpace($Override)) { return $Override }
    $authority = Get-DailyBriefRuntimeAuthorityPath
    return (Join-Path (Split-Path -Parent $authority) 'settings-window.json')
}

# Returns a cleaned last-bounds hashtable or $null.
function ConvertTo-SettingsWindowBounds {
    param($Value)
    if ($Value -isnot [System.Collections.IDictionary]) { return $null }
    $out = [ordered]@{}
    foreach ($k in 'x', 'y', 'w', 'h') {
        $v = $Value[$k]
        if ($v -isnot [int] -and $v -isnot [long] -and $v -isnot [double]) { return $null }
        if ([double]::IsNaN([double]$v) -or [Math]::Abs([double]$v) -gt 100000) { return $null }
        $out[$k] = [int][Math]::Round([double]$v)
    }
    if ($out.w -lt 400 -or $out.h -lt 300) { return $null }
    $out.maximized = ($Value['maximized'] -eq $true)
    return $out
}

# Validates a partial update; returns @{ ok; prefs; message }.
function Test-SettingsWindowUpdate {
    param([System.Collections.IDictionary]$Update)
    $clean = [ordered]@{}
    foreach ($k in @($Update.Keys)) {
        switch ($k) {
            { $_ -in 'browser', 'open_mode', 'aspect' } {
                if ($script:SettingsWindowChoices[$k] -cnotcontains [string]$Update[$k]) { return @{ ok = $false; message = "$k 只能是 $($script:SettingsWindowChoices[$k] -join ' / ')。" } }
                $clean[$k] = [string]$Update[$k]
            }
            'scale' {
                $v = $Update[$k]
                if (($v -isnot [int] -and $v -isnot [long]) -or $v -lt 60 -or $v -gt 100) { return @{ ok = $false; message = 'scale 必须是 60 到 100 的整数。' } }
                $clean[$k] = [int]$v
            }
            'last' {
                if ($null -eq $Update[$k]) { $clean[$k] = $null; break }
                $b = ConvertTo-SettingsWindowBounds $Update[$k]
                if ($null -eq $b) { return @{ ok = $false; message = 'last 必须是 {x, y, w, h, maximized}，宽高不小于 400×300。' } }
                $clean[$k] = $b
            }
            default { return @{ ok = $false; message = "未知的窗口设置：$k。" } }
        }
    }
    return @{ ok = $true; prefs = $clean }
}

# Reads the file; anything missing, unreadable or invalid falls back to the default.
function Read-SettingsWindowPrefs {
    param([string]$Path)
    $prefs = [ordered]@{}
    foreach ($k in $script:SettingsWindowDefaults.Keys) { $prefs[$k] = $script:SettingsWindowDefaults[$k] }
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $prefs }
    try { $raw = [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false)) | ConvertFrom-Json -AsHashtable } catch { return $prefs }
    if ($raw -isnot [System.Collections.IDictionary]) { return $prefs }
    foreach ($k in @($script:SettingsWindowDefaults.Keys)) {
        if (-not $raw.Contains($k)) { continue }
        $one = Test-SettingsWindowUpdate @{ $k = $raw[$k] }
        if ($one.ok) { $prefs[$k] = $one.prefs[$k] }
    }
    return $prefs
}

function Write-SettingsWindowPrefs {
    param([string]$Path, [System.Collections.IDictionary]$Prefs)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = "$Path.$PID.tmp"
    [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $Prefs -Depth 5), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

# Centered rectangle for the given work area (same formula as app.js).
function Get-SettingsWindowCentered {
    param([int]$AreaX, [int]$AreaY, [int]$AreaW, [int]$AreaH, [string]$Aspect, [int]$Scale)
    $ratio = if ($Aspect -eq '16:9') { 16.0 / 9 } else { 16.0 / 10 }
    $w = $AreaW * $Scale / 100.0
    $h = $w / $ratio
    $maxH = $AreaH * $Scale / 100.0
    if ($h -gt $maxH) { $h = $maxH; $w = $h * $ratio }
    $w = [int][Math]::Round($w); $h = [int][Math]::Round($h)
    return [ordered]@{ x = $AreaX + [int][Math]::Floor(($AreaW - $w) / 2); y = $AreaY + [int][Math]::Floor(($AreaH - $h) / 2); w = $w; h = $h }
}

# Browser command-line hints for a cold start. Work area in logical pixels
# (this process is not DPI-aware on Windows, so WinForms reports them).
function Get-SettingsWindowLaunchArgs {
    param([System.Collections.IDictionary]$Prefs)
    $mode = $Prefs.open_mode
    $last = $Prefs.last
    if ($mode -eq 'maximized' -or ($mode -eq 'remember' -and $last -and $last.maximized)) { return @('--start-maximized') }
    if ($mode -eq 'remember' -and $last) { return @("--window-size=$($last.w),$($last.h)", "--window-position=$($last.x),$($last.y)") }
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $a = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $r = Get-SettingsWindowCentered $a.X $a.Y $a.Width $a.Height $Prefs.aspect $Prefs.scale
        return @("--window-size=$($r.w),$($r.h)", "--window-position=$($r.x),$($r.y)")
    }
    catch { return @('--window-size=1280,800') }
}

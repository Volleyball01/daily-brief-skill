<#
.SYNOPSIS
  OS-specific glue for the machine runtime: in which process context is this
  script running, and did a file really land where it was written?

.DESCRIPTION
  Dot-source after scripts/lib/runtime-paths.ps1.

  Windows is the reference implementation. Packaged (MSIX) desktop apps get
  file-system virtualization: their writes under AppData are redirected to
  %LOCALAPPDATA%\Packages\<package>\LocalCache\..., visible only to that
  package. Child processes (pwsh started by the app) inherit the package
  identity. The machine runtime authority lives in the user home, outside the
  redirected folders; these helpers make that verifiable:

    Get-DailyBriefExecutionContext   packaged / unpackaged / not-applicable /
                                     unknown, from the OS (GetCurrentPackage-
                                     FullName), not from guessing the vendor.
                                     Informational only: verified on a real
                                     machine, processes started by a packaged
                                     app can report "unpackaged" yet still see
                                     its private AppData copies.
    Get-DailyBriefRedirectInfo       the reliable signal: the final path of an
                                     existing file (inside a package's
                                     LocalCache = private copy).
    Test-DailyBriefWriteTarget       refuse to write runtime state into a
                                     redirected folder from a packaged process.
    Test-DailyBriefRuntimeVisibility after writing: where did the bytes go
                                     (GetFinalPathNameByHandle)?

  On other platforms there is no packaged-app redirection to detect; the
  context is "not-applicable" and the final-path check is skipped.
  Native helpers load only when called, so the daily resolver never pays for
  them.
#>

$script:DailyBriefNativeState = $null

function Initialize-DailyBriefNative {
    if ($null -ne $script:DailyBriefNativeState) { return $script:DailyBriefNativeState }
    $script:DailyBriefNativeState = $false
    if (-not $IsWindows) { return $false }
    try {
        if (-not ('DailyBrief.Native' -as [type])) {
            Add-Type -Namespace DailyBrief -Name Native -MemberDefinition @'
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
public static extern int GetCurrentPackageFullName(ref int packageFullNameLength, System.Text.StringBuilder packageFullName);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern uint GetFinalPathNameByHandle(Microsoft.Win32.SafeHandles.SafeFileHandle hFile, System.Text.StringBuilder lpszFilePath, uint cchFilePath, uint dwFlags);
'@
        }
        $script:DailyBriefNativeState = $true
    }
    catch {
        $script:DailyBriefNativeState = $false
    }
    return $script:DailyBriefNativeState
}

function Get-DailyBriefExecutionContext {
    <#
      Packaged: 'packaged' | 'unpackaged' | 'not-applicable' (non-Windows) |
      'unknown' (the OS call itself failed).
    #>
    param([object]$Roots = (Get-DailyBriefMachineRoots))
    $platform = if ($IsWindows) { 'windows' } elseif ($IsMacOS) { 'macos' } elseif ($IsLinux) { 'linux' } else { 'unknown' }
    if ($Roots.Simulated) {
        $packaged = -not [string]::IsNullOrWhiteSpace($Roots.PackageFullName)
        return [pscustomobject]@{ Platform = $platform; Packaged = $(if ($packaged) { 'packaged' } else { 'unpackaged' }); PackageFullName = $Roots.PackageFullName; Simulated = $true }
    }
    if (-not $IsWindows) {
        return [pscustomobject]@{ Platform = $platform; Packaged = 'not-applicable'; PackageFullName = $null; Simulated = $false }
    }
    if (-not (Initialize-DailyBriefNative)) {
        return [pscustomobject]@{ Platform = $platform; Packaged = 'unknown'; PackageFullName = $null; Simulated = $false }
    }
    $len = 0
    $rc = [DailyBrief.Native]::GetCurrentPackageFullName([ref]$len, $null)
    if ($rc -eq 15700) {
        # APPMODEL_ERROR_NO_PACKAGE
        return [pscustomobject]@{ Platform = $platform; Packaged = 'unpackaged'; PackageFullName = $null; Simulated = $false }
    }
    if ($rc -eq 122 -and $len -gt 0) {
        # ERROR_INSUFFICIENT_BUFFER: there is a package; read its name.
        $sb = [System.Text.StringBuilder]::new($len)
        if ([DailyBrief.Native]::GetCurrentPackageFullName([ref]$len, $sb) -eq 0) {
            return [pscustomobject]@{ Platform = $platform; Packaged = 'packaged'; PackageFullName = $sb.ToString(); Simulated = $false }
        }
    }
    return [pscustomobject]@{ Platform = $platform; Packaged = 'unknown'; PackageFullName = $null; Simulated = $false }
}

function Get-DailyBriefRedirectedRoots {
    # Folders Windows redirects for packaged apps.
    param([object]$Roots = (Get-DailyBriefMachineRoots))
    if (-not ($IsWindows -or $Roots.Simulated)) { return @() }
    return @(@($Roots.AppData, $Roots.LocalAppData) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

function Test-DailyBriefWriteTarget {
    <#
      Before writing runtime state: from a packaged process, a target under
      AppData / LocalAppData may silently become a private copy. Refuse.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [object]$Roots = (Get-DailyBriefMachineRoots),
        [object]$Context = (Get-DailyBriefExecutionContext -Roots $Roots)
    )
    if ($Context.Packaged -eq 'packaged') {
        foreach ($root in (Get-DailyBriefRedirectedRoots -Roots $Roots)) {
            if (Test-DailyBriefPathInside -Child $Path -Parent $root) {
                return [pscustomobject]@{ Allowed = $false; Reason = "this process runs inside the packaged app '$($Context.PackageFullName)'; Windows keeps files it writes under '$root' private to that app, so other Agents and normal processes would not see '$Path'. Use the default authority location (user home) or run from a normal terminal." }
            }
        }
    }
    return [pscustomobject]@{ Allowed = $true; Reason = $null }
}

function Get-DailyBriefFinalPath {
    <#
      Where the OS says an open file really is (Windows); $null elsewhere.
      This, not package identity, is the reliable signal: on a real machine a
      process started by a packaged app can report "unpackaged" and still see
      that app's private AppData copy at the plain %APPDATA% path. Simulated
      roots may map paths to redirected final paths ("redirects") so tests
      can reproduce that view.
    #>
    param([Parameter(Mandatory = $true)][string]$Path, [object]$Roots = $null)
    if ($null -ne $Roots -and $Roots.Simulated -and $null -ne $Roots.Redirects) {
        foreach ($p in $Roots.Redirects.PSObject.Properties) {
            if ([string]::Equals($p.Name, $Path, [System.StringComparison]::OrdinalIgnoreCase)) { return [string]$p.Value }
        }
        return $Path
    }
    if (-not (Initialize-DailyBriefNative)) { return $null }
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sb = [System.Text.StringBuilder]::new(1024)
        $n = [DailyBrief.Native]::GetFinalPathNameByHandle($fs.SafeFileHandle, $sb, 1024, 0)
        if ($n -eq 0 -or $n -ge 1024) { return $null }
        $final = $sb.ToString()
        if ($final.StartsWith('\\?\UNC\')) { return '\\' + $final.Substring(8) }
        if ($final.StartsWith('\\?\')) { return $final.Substring(4) }
        return $final
    }
    catch {
        return $null
    }
    finally {
        if ($fs) { $fs.Dispose() }
    }
}

function Get-DailyBriefRedirectInfo {
    # { FinalPath, Redirected, Package }: is this path really a packaged
    # app's private copy (final path inside Packages\<package>\LocalCache)?
    param([Parameter(Mandatory = $true)][string]$Path, [object]$Roots = $null)
    $final = Get-DailyBriefFinalPath -Path $Path -Roots $Roots
    $m = if ($final) { [regex]::Match($final, '[\\/]Packages[\\/]([^\\/]+)[\\/]LocalCache[\\/]') } else { $null }
    return [pscustomobject]@{ FinalPath = $final; Redirected = [bool]($m -and $m.Success); Package = $(if ($m -and $m.Success) { $m.Groups[1].Value } else { $null }) }
}

function Find-DailyBriefAppBrowser {
    <#
      Browser for the settings window. -Prefer picks which one is tried first
      (default Chrome); if it is missing the fallback is Chrome, then Edge
      (present on every Windows). Chrome and Edge open an app window; Firefox
      has no app mode and opens a normal window. Returns { Name, Path } or
      $null (callers then use the system default). Windows paths only; other
      platforms return $null until adapted.
    #>
    param([ValidateSet('chrome', 'edge', 'firefox')][string]$Prefer = 'chrome')
    if (-not $IsWindows) { return $null }
    $candidates = @(
        @{ Name = 'firefox'; Path = "$env:ProgramFiles\Mozilla Firefox\firefox.exe" },
        @{ Name = 'firefox'; Path = "${env:ProgramFiles(x86)}\Mozilla Firefox\firefox.exe" },
        @{ Name = 'firefox'; Path = "$env:LOCALAPPDATA\Mozilla Firefox\firefox.exe" },
        @{ Name = 'chrome'; Path = "$env:ProgramFiles\Google\Chrome\Application\chrome.exe" },
        @{ Name = 'chrome'; Path = "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe" },
        @{ Name = 'chrome'; Path = "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe" },
        @{ Name = 'edge'; Path = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe" },
        @{ Name = 'edge'; Path = "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe" },
        @{ Name = 'edge'; Path = "$env:LOCALAPPDATA\Microsoft\Edge\Application\msedge.exe" }
    )
    $order = @($Prefer) + @('chrome', 'edge' | Where-Object { $_ -ne $Prefer })
    $candidates = foreach ($name in $order) { $candidates | Where-Object { $_.Name -eq $name } }
    foreach ($c in $candidates) {
        if ($c.Path -and -not $c.Path.StartsWith('\') -and (Test-Path -LiteralPath $c.Path -PathType Leaf)) { return [pscustomobject]$c }
    }
    return $null
}

function Test-DailyBriefRuntimeVisibility {
    <#
      After writing runtime state, classify where it landed:
        shared        normal file every process of this user can see
        virtualized   the OS redirected it into a packaged app's private store
        unverified    the check could not run (e.g. context unknown)
      Never throws.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [object]$Roots = (Get-DailyBriefMachineRoots),
        [object]$Context = (Get-DailyBriefExecutionContext -Roots $Roots)
    )
    $info = Get-DailyBriefRedirectInfo -Path $Path -Roots $Roots
    $final = $info.FinalPath
    $notes = New-Object System.Collections.Generic.List[string]
    $redirected = $info.Redirected
    if ($final) {
        $full = [System.IO.Path]::GetFullPath($Path)
        if (-not $redirected -and -not [string]::Equals($final, $full, [System.StringComparison]::OrdinalIgnoreCase)) {
            $notes.Add("the OS reports the file at '$final' (a link or junction in the path)")
        }
    }
    $guard = Test-DailyBriefWriteTarget -Path $Path -Roots $Roots -Context $Context
    if ($redirected -or -not $guard.Allowed) {
        $where = if ($redirected) { "the OS stored it at '$final', private to packaged app '$($info.Package)'" } else { "the file is private to a packaged app" }
        return [pscustomobject]@{ Verdict = 'virtualized'; FinalPath = $final; Packaged = $Context.Packaged; Notes = @($notes) + @("$where and not visible to other processes") }
    }
    switch ($Context.Packaged) {
        'packaged' { $notes.Add("written from inside packaged app '$($Context.PackageFullName)'; the target is outside the folders Windows redirects, so other processes see the same file") }
        'unknown' { return [pscustomobject]@{ Verdict = 'unverified'; FinalPath = $final; Packaged = $Context.Packaged; Notes = @($notes) + @("could not determine whether this process is packaged") } }
    }
    return [pscustomobject]@{ Verdict = 'shared'; FinalPath = $final; Packaged = $Context.Packaged; Notes = @($notes) }
}

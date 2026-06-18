<#
.SYNOPSIS
  Show a Windows desktop notification for daily-brief recovery events.

.DESCRIPTION
  Uses Windows Toast notification (via COM). Falls back to console output
  if Toast is unavailable. Never throws or blocks the caller.

.PARAMETER Title
  Notification title (max 50 chars recommended).

.PARAMETER Message
  Notification body text.

.PARAMETER Level
  Severity level: info, warn, error.

.EXAMPLE
  .\notify-desktop.ps1 -Title "早间简报兜底失败" -Message "validator 仍未通过" -Level error
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Title,

    [Parameter(Mandatory = $true)]
    [string]$Message,

    [Parameter(Mandatory = $false)]
    [ValidateSet("info", "warn", "error")]
    [string]$Level = "info"
)

$ErrorActionPreference = "Continue"

$notified = $false

# Try Windows Toast notification via COM
try {
    $osInfo = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
    $isWindows10OrLater = ($osInfo.Version -ge 10)

    if ($isWindows10OrLater) {
        $appId = "DailyBrief.Recovery"
        $logoPath = ""

        $xml = @"
<toast duration="short">
  <visual>
    <binding template="ToastText02">
      <text id="1">$Title</text>
      <text id="2">$Message</text>
    </binding>
  </visual>
</toast>
"@

        $toast = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]::CreateToastNotifier($appId)
        $xmlDoc = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]::new()
        $xmlDoc.LoadXml($xml)
        $toast.Show($xmlDoc)
        $notified = $true
    }
}
catch {
    # COM Toast not available; fall through
}

# Fallback 1: .NET NotifyIcon
if (-not $notified) {
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        $iconType = [System.Windows.Forms.ToolTipIcon]::None
        switch ($Level) {
            "warn"  { $iconType = [System.Windows.Forms.ToolTipIcon]::Warning }
            "error" { $iconType = [System.Windows.Forms.ToolTipIcon]::Error }
        }
        $notify = New-Object System.Windows.Forms.NotifyIcon
        $notify.Icon = [System.Drawing.SystemIcons]::Information
        $notify.BalloonTipTitle = $Title
        $notify.BalloonTipText = $Message
        $notify.BalloonTipIcon = $iconType
        $notify.Visible = $true
        $notify.ShowBalloonTip(5000)
        Start-Sleep -Milliseconds 100
        $notify.Dispose()
        $notified = $true
    }
    catch {
        # Fall through to console
    }
}

# Final fallback: console output
if (-not $notified) {
    $prefix = switch ($Level) {
        "warn"  { "[WARN]" }
        "error" { "[ERROR]" }
        default { "[INFO]" }
    }
    Write-Output "$prefix $Title — $Message"
}

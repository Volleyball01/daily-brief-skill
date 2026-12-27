param(
    [string]$ProfilesRoot = "",
    [string]$OutFile = ""
)

# Resolves the stable display_area -> location map from ALL profile configs
# under <config_root>/profiles/*/daily-brief.config.json (runtime.local.json).
#
# Why: weekly recap extracts weather from briefs written during the whole week,
# but the active canonical config may have been switched to another profile
# mid-week. Mapping against only the current canonical would silently skip
# weather records from the previous profile. This script aggregates every
# profile so the map is stable across switches.
#
# Rules:
# - Identity of display_area and location is exact (Ordinal) string
#   comparison: strings that differ only by letter case are DIFFERENT
#   values (no case folding, fuzzy matching, or normalization). This is
#   the same identity semantics as scripts/append-knowledge.ps1.
# - Same display_area + location in multiple profiles -> single mapping entry
#   (profiles[] lists the profiles that declare it).
# - Same display_area mapping to DIFFERENT locations (conflict) -> excluded
#   from mappings and reported under conflicts; callers must NOT guess.
# - A profile daily-brief.config.json that exists but is invalid JSON or
#   lacks a non-empty weather.locations[] -> exit 1 (fail closed).
#
# Output (stdout, or OutFile when given): UTF-8 no BOM JSON
# {
#   "source": "<config_root>/profiles/*/daily-brief.config.json",
#   "mappings": [ { "display_area": "...", "location": "...", "profiles": ["..."] } ],
#   "conflicts": [ { "display_area": "...", "locations": ["..."], "profiles": ["..."] } ]
# }
#
# Usage: pwsh -File scripts/resolve-display-area-map.ps1
#        pwsh -File scripts/resolve-display-area-map.ps1 -ProfilesRoot <dir> -OutFile <file>

$ErrorActionPreference = "Stop"
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$OutputEncoding = $Utf8NoBom

if ([string]::IsNullOrWhiteSpace($ProfilesRoot)) {
    . (Join-Path (Join-Path $PSScriptRoot "lib") "runtime-paths.ps1")
    try {
        $configRoot = Get-DailyBriefConfigRoot
        Assert-DailyBriefFormalConfig -ConfigRoot $configRoot
    }
    catch {
        Write-Output $_.Exception.Message
        exit 2
    }
    $ProfilesRoot = Join-Path $configRoot "profiles"
}

if (-not (Test-Path -LiteralPath $ProfilesRoot)) {
    Write-Output "ERROR: profiles root not found: $ProfilesRoot"
    exit 1
}

# display_area -> [ [location, profileId], ... ]
# Ordinal (case-sensitive) keys: identity is the exact string.
$entries = [System.Collections.Generic.Dictionary[string, System.Collections.ArrayList]]::new([StringComparer]::Ordinal)
$profileDirs = Get-ChildItem -LiteralPath $ProfilesRoot -Directory | Sort-Object Name
foreach ($profileDir in $profileDirs) {
    $configPath = Join-Path $profileDir.FullName "daily-brief.config.json"
    if (-not (Test-Path -LiteralPath $configPath)) { continue }
    $cfg = $null
    try {
        $cfg = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch {
        Write-Output "ERROR: invalid JSON in $configPath : $($_.Exception.Message)"
        exit 1
    }
    if ($null -eq $cfg.weather -or $null -eq $cfg.weather.locations -or @($cfg.weather.locations).Count -eq 0) {
        Write-Output "ERROR: $configPath must have non-empty weather.locations[]."
        exit 1
    }
    $profileId = if ($null -ne $cfg.profile -and -not [string]::IsNullOrWhiteSpace([string]$cfg.profile.id)) { [string]$cfg.profile.id } else { $profileDir.Name }
    foreach ($loc in $cfg.weather.locations) {
        $area = [string]$loc.display_area
        $location = [string]$loc.location
        if ([string]::IsNullOrWhiteSpace($area) -or [string]::IsNullOrWhiteSpace($location)) { continue }
        if (-not $entries.ContainsKey($area)) { $entries[$area] = [System.Collections.ArrayList]::new() }
        [void]$entries[$area].Add(@{ Location = $location; ProfileId = $profileId })
    }
}

$mappings = @()
$conflicts = @()
foreach ($area in ($entries.Keys | Sort-Object)) {
    # Dedupe locations with Ordinal (case-sensitive) identity. Group-Object is
    # culture/case-insensitive by default, so build the groups manually.
    $locationGroups = [System.Collections.Generic.Dictionary[string, System.Collections.ArrayList]]::new([StringComparer]::Ordinal)
    foreach ($entry in $entries[$area]) {
        $loc = [string]$entry.Location
        if (-not $locationGroups.ContainsKey($loc)) { $locationGroups[$loc] = [System.Collections.ArrayList]::new() }
        [void]$locationGroups[$loc].Add($entry.ProfileId)
    }
    $distinctLocations = @($locationGroups.Keys | Sort-Object)
    if ($distinctLocations.Count -gt 1) {
        $conflicts += [PSCustomObject]@{
            display_area = $area
            locations    = $distinctLocations
            profiles     = @($entries[$area] | ForEach-Object { $_.ProfileId } | Sort-Object -Unique)
        }
        continue
    }
    $mappings += [PSCustomObject]@{
        display_area = $area
        location     = $distinctLocations[0]
        profiles     = @($locationGroups[$distinctLocations[0]] | Sort-Object -Unique)
    }
}

$result = [PSCustomObject]@{
    source    = "config/profiles/*/daily-brief.config.json"
    mappings  = @($mappings)
    conflicts = @($conflicts)
}

$json = $result | ConvertTo-Json -Depth 6
if (-not [string]::IsNullOrWhiteSpace($OutFile)) {
    [System.IO.File]::WriteAllText($OutFile, $json, $Utf8NoBom)
}
else {
    Write-Output $json
}
exit 0

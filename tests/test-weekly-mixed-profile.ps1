param()

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$resolverPath = Join-Path $repoRoot "scripts\resolve-display-area-map.ps1"
$weeklyRecapPath = Join-Path $repoRoot "prompt\weekly-runtime.md"
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("daily-brief-mixed-week-" + [guid]::NewGuid().ToString("N"))
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw "FAIL: $Message"
    }
}

function Write-ProfileConfig {
    param(
        [string]$ProfileDir,
        [string]$ProfileId,
        [object[]]$Locations
    )

    New-Item -ItemType Directory -Path $ProfileDir -Force | Out-Null
    $cfg = [PSCustomObject]@{
        timezone              = "Asia/Shanghai"
        validator_timezone_id = "China Standard Time"
        profile               = @{ id = $ProfileId; display_name = $ProfileId }
        weather               = @{ locations = $Locations }
    }
    [System.IO.File]::WriteAllText(
        (Join-Path $ProfileDir "daily-brief.config.json"),
        ($cfg | ConvertTo-Json -Depth 8),
        $utf8NoBom
    )
}

function Invoke-Resolver {
    param([string]$ProfilesRoot)

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = "pwsh"
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = $utf8NoBom
    $startInfo.StandardErrorEncoding = $utf8NoBom
    foreach ($argument in @("-NoProfile", "-File", $resolverPath, "-ProfilesRoot", $ProfilesRoot)) {
        $startInfo.ArgumentList.Add($argument)
    }
    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    $null = $process.Start()
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    return [PSCustomObject]@{
        ExitCode = $process.ExitCode
        StdOut   = $stdout
        StdErr   = $stderr
    }
}

try {
    # ============================================================
    # Case 1: weekly-runtime.md text contract (must instruct the
    #         all-profiles map and forbid guessing on conflict)
    # ============================================================
    Write-Output "[Case 1] weekly-runtime.md must reference the all-profiles resolver..."
    $recap = Get-Content -LiteralPath $weeklyRecapPath -Raw -Encoding UTF8
    Assert-True ($recap -match "resolve-display-area-map\.ps1") "weekly-runtime must reference scripts/resolve-display-area-map.ps1."
    Assert-True ($recap -match "<config_root>/profiles/\*") "weekly-runtime must aggregate <config_root>/profiles/*."
    Assert-True ($recap -match "conflicts") "weekly-runtime must handle conflicts."
    Assert-True ($recap -match "不得猜测") "weekly-runtime must forbid guessing on conflict."
    Assert-True ($recap -notmatch "config/daily-brief\.config\.json.*weather\.locations\[\]" -and $recap -match "不能只用当前 canonical") "weekly-runtime must not map against the current canonical only."
    Write-Output "  PASS"

    # ============================================================
    # Case 2: mixed-profile week - records from a switched-away
    #         profile must still resolve (none skipped)
    # ============================================================
    Write-Output "[Case 2] Mixed-profile week: previous profile weather must not be skipped..."
    $case2Root = Join-Path $tempRoot "case2"
    $case2Profiles = Join-Path $case2Root "profiles"
    Write-ProfileConfig -ProfileDir (Join-Path $case2Profiles "test-osaka") -ProfileId "test-osaka" -Locations @(
        [PSCustomObject]@{ id = "yao"; role = "self"; location = "大阪府八尾市"; display_area = "大阪·八尾" }
    )
    Write-ProfileConfig -ProfileDir (Join-Path $case2Profiles "test-shanghai") -ProfileId "test-shanghai" -Locations @(
        [PSCustomObject]@{ id = "shanghai-pudong"; role = "self"; location = "上海市浦东新区"; display_area = "上海·浦东" },
        [PSCustomObject]@{ id = "hangzhou-xixing"; role = "other"; location = "浙江省杭州市滨江区"; display_area = "杭州·西兴" }
    )

    $r2 = Invoke-Resolver -ProfilesRoot $case2Profiles
    Assert-True ($r2.ExitCode -eq 0) "Resolver must exit 0 on valid profiles. stderr=$($r2.StdErr)"
    $map2 = $r2.StdOut | ConvertFrom-Json
    Assert-True (@($map2.conflicts).Count -eq 0) "Case 2 must have no conflicts."

    # Simulate a mixed week: Mon-Wed written under test-osaka, Thu-Sun under test-shanghai.
    $extracted = @()
    $briefBlocks = @(
        @{ day = "Mon"; area = "大阪·八尾" },
        @{ day = "Tue"; area = "大阪·八尾" },
        @{ day = "Wed"; area = "大阪·八尾" },
        @{ day = "Thu"; area = "上海·浦东" },
        @{ day = "Fri"; area = "杭州·西兴" },
        @{ day = "Sat"; area = "上海·浦东" },
        @{ day = "Sun"; area = "杭州·西兴" }
    )
    foreach ($block in $briefBlocks) {
        $mapped = @($map2.mappings | Where-Object { $_.display_area -eq $block.area })
        Assert-True ($mapped.Count -eq 1) "Every block area must resolve to exactly one mapping. area=$($block.area)"
        $extracted += $mapped[0].location
    }
    Assert-True ($extracted.Count -eq 7) "All 7 daily weather records must be extracted, none skipped."
    Assert-True ($extracted -contains "大阪府八尾市") "Weather from the switched-away profile (大阪府八尾市) must be kept."
    Assert-True ($extracted -contains "上海市浦东新区") "Weather from the current profile (上海) must be kept."
    Assert-True ($extracted -contains "浙江省杭州市滨江区") "Weather from the current profile (杭州) must be kept."
    Write-Output "  PASS"

    # ============================================================
    # Case 3: conflict (same display_area, different locations) is
    #         reported and never guessed
    # ============================================================
    Write-Output "[Case 3] Conflicting display_area must be flagged, not guessed..."
    $case3Root = Join-Path $tempRoot "case3"
    $case3Profiles = Join-Path $case3Root "profiles"
    Write-ProfileConfig -ProfileDir (Join-Path $case3Profiles "test-shanghai") -ProfileId "test-shanghai" -Locations @(
        [PSCustomObject]@{ id = "hangzhou-xixing"; role = "other"; location = "浙江省杭州市滨江区"; display_area = "杭州·西兴" }
    )
    Write-ProfileConfig -ProfileDir (Join-Path $case3Profiles "other-profile") -ProfileId "other-profile" -Locations @(
        [PSCustomObject]@{ id = "hangzhou-xuanwu"; role = "self"; location = "江苏省杭州市玄武区"; display_area = "杭州·西兴" }
    )
    $r3 = Invoke-Resolver -ProfilesRoot $case3Profiles
    Assert-True ($r3.ExitCode -eq 0) "Resolver must exit 0 and report conflicts as data. stderr=$($r3.StdErr)"
    $map3 = $r3.StdOut | ConvertFrom-Json
    $conflict3 = @($map3.conflicts | Where-Object { $_.display_area -eq "杭州·西兴" })
    Assert-True ($conflict3.Count -eq 1) "Conflict must be reported for the ambiguous display_area."
    Assert-True (@($conflict3[0].locations).Count -eq 2) "Conflict must list both conflicting locations."
    $mapped3 = @($map3.mappings | Where-Object { $_.display_area -eq "杭州·西兴" })
    Assert-True ($mapped3.Count -eq 0) "Conflicting display_area must be excluded from mappings (no guess)."
    Write-Output "  PASS"

    # ============================================================
    # Case 4: same display_area+location in multiple profiles is one
    #         stable mapping listing all profiles
    # ============================================================
    Write-Output "[Case 4] Shared display_area across profiles must dedupe to one mapping..."
    $case4Root = Join-Path $tempRoot "case4"
    $case4Profiles = Join-Path $case4Root "profiles"
    Write-ProfileConfig -ProfileDir (Join-Path $case4Profiles "test-shanghai") -ProfileId "test-shanghai" -Locations @(
        [PSCustomObject]@{ id = "shanghai-pudong"; role = "self"; location = "上海市浦东新区"; display_area = "上海·浦东" }
    )
    Write-ProfileConfig -ProfileDir (Join-Path $case4Profiles "china-other") -ProfileId "china-other" -Locations @(
        [PSCustomObject]@{ id = "shanghai-pudong"; role = "self"; location = "上海市浦东新区"; display_area = "上海·浦东" }
    )
    $r4 = Invoke-Resolver -ProfilesRoot $case4Profiles
    Assert-True ($r4.ExitCode -eq 0) "Resolver must exit 0. stderr=$($r4.StdErr)"
    $map4 = $r4.StdOut | ConvertFrom-Json
    $mapped4 = @($map4.mappings | Where-Object { $_.display_area -eq "上海·浦东" })
    Assert-True ($mapped4.Count -eq 1) "Shared display_area must be a single mapping entry."
    Assert-True (@($mapped4[0].profiles).Count -eq 2) "Mapping must list all declaring profiles."
    Assert-True (@($map4.conflicts).Count -eq 0) "Shared identical location must not be a conflict."
    Write-Output "  PASS"

    # ============================================================
    # Case 5: unreadable profile config must fail closed (no guess)
    # ============================================================
    Write-Output "[Case 5] Invalid profile config must fail closed..."
    $case5Root = Join-Path $tempRoot "case5"
    $case5Profiles = Join-Path $case5Root "profiles"
    New-Item -ItemType Directory -Path (Join-Path $case5Profiles "bad-profile") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $case5Profiles "bad-profile\daily-brief.config.json"), "not json", $utf8NoBom)
    $r5 = Invoke-Resolver -ProfilesRoot $case5Profiles
    Assert-True ($r5.ExitCode -ne 0) "Resolver must exit non-zero on invalid profile config."
    Assert-True ($r5.StdOut -match "ERROR") "Resolver must report the invalid profile."
    Write-Output "  PASS"

    # ============================================================
    # Case 6: location identity is exact (Ordinal) - strings differing
    #         only by case are different locations (a conflict, not a merge)
    # ============================================================
    Write-Output "[Case 6] Location identity is exact: case differences are distinct locations..."
    $case6Root = Join-Path $tempRoot "case6"
    $case6Profiles = Join-Path $case6Root "profiles"
    Write-ProfileConfig -ProfileDir (Join-Path $case6Profiles "test-osaka") -ProfileId "test-osaka" -Locations @(
        [PSCustomObject]@{ id = "yao"; role = "self"; location = "Osaka"; display_area = "Test Area" }
    )
    Write-ProfileConfig -ProfileDir (Join-Path $case6Profiles "other-profile") -ProfileId "other-profile" -Locations @(
        [PSCustomObject]@{ id = "yao2"; role = "self"; location = "osaka"; display_area = "Test Area" }
    )
    $r6 = Invoke-Resolver -ProfilesRoot $case6Profiles
    Assert-True ($r6.ExitCode -eq 0) "Resolver must exit 0. stderr=$($r6.StdErr)"
    $map6 = $r6.StdOut | ConvertFrom-Json
    $conflict6 = @($map6.conflicts | Where-Object { $_.display_area -eq "Test Area" })
    Assert-True ($conflict6.Count -eq 1) "Case-different locations under the same display_area must be a conflict (exact identity), not merged."
    Assert-True (@($conflict6[0].locations).Count -eq 2) "Conflict must list both case-different locations."
    $mapped6 = @($map6.mappings | Where-Object { $_.display_area -eq "Test Area" })
    Assert-True ($mapped6.Count -eq 0) "Case-different locations must not collapse into a single mapping."
    Write-Output "  PASS"

    Write-Output "All 6 mixed-profile-week tests PASS."
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

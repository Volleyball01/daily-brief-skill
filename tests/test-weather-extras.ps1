param([switch]$KeepTemp)

# scripts/add-weather-extras.ps1: sunrise/sunset and moon phase computed
# locally, inserted into each region of the weather section; idempotent;
# never fails the run. Runs with -Offline, so no network is used.
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "lib/test-config.ps1")

$repoRoot = Split-Path -Parent $PSScriptRoot
$script = Join-Path $repoRoot "scripts/add-weather-extras.ps1"
$validator = Join-Path $repoRoot "scripts/validate-daily-brief.ps1"
$pwshPath = (Get-Process -Id $PID).Path
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$failures = New-Object System.Collections.Generic.List[string]
. (Join-Path $PSScriptRoot "lib/invoke-inproc.ps1")
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { $failures.Add($Message); Write-Output "  FAIL: $Message" } }

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) "daily-brief-weather-extras-$PID"
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

function New-Config([object[]]$Locations, [string]$TimeZone = "Asia/Tokyo") {
    $p = Join-Path $tempRoot ("config-" + [guid]::NewGuid().ToString("N") + ".json")
    [IO.File]::WriteAllText($p, ([ordered]@{ timezone = $TimeZone; weather = [ordered]@{ locations = $Locations } } | ConvertTo-Json -Depth 8), $utf8NoBom)
    return $p
}
function Invoke-Extras([string]$Brief, [string]$Date, [string]$Config, [string]$Snapshot = '', [string]$Seam = '') {
    # Without -Seam the run is -Offline; with it, Open-Meteo is answered from that directory.
    $a = @('-BriefPath', $Brief, '-Date', $Date, '-ConfigPath', $Config)
    if ($Snapshot) { $a += @('-SnapshotPath', $Snapshot) }
    if ($Seam) { $env:DAILY_BRIEF_TEST_OPEN_METEO = $Seam } else { $a += '-Offline' }
    try { $r = Invoke-ScriptInProcess -Path $script -Arguments $a }
    finally { $env:DAILY_BRIEF_TEST_OPEN_METEO = $null }
    return [pscustomobject]@{ Code = $r.ExitCode; Text = ($r.Lines -join "`n") }
}
function New-Seam([switch]$Air, [switch]$Forecast, [object]$Aqi = 42, [string]$Tag = '', [string[]]$Times, [object]$Offset = $null, [double]$UvNoon = 5.2) {
    # A directory standing in for Open-Meteo; a missing file is a network failure.
    # -Aqi: one us_aqi value for every hour, or a list of 24 hourly values ($null allowed).
    # -Offset: utc_offset_seconds of the response (Open-Meteo's one offset for the whole request).
    $d = Join-Path $tempRoot ("seam-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $d | Out-Null
    $hours = 0..23
    if (-not $Times) { $Times = @($hours | ForEach-Object { "2026-06-21T{0:D2}:00" -f $_ }) }
    $series = { param($v) if ($v -is [array]) { , $v } else { , @($hours | ForEach-Object { $v }) } }
    if ($Air) {
        $body = [ordered]@{ hourly = [ordered]@{ time = $Times; us_aqi = (& $series $Aqi); uv_index = @($hours | ForEach-Object { if ($_ -eq 12) { $UvNoon } else { 1 } }) } }
        if ($null -ne $Offset) { $body.utc_offset_seconds = $Offset }
        [IO.File]::WriteAllText((Join-Path $d "air-quality$Tag.json"), ($body | ConvertTo-Json -Depth 4), $utf8NoBom)
    }
    if ($Forecast) {
        $body = [ordered]@{ hourly = [ordered]@{ time = @($hours | ForEach-Object { "2026-06-21T{0:D2}:00" -f $_ }); relative_humidity_2m = @($hours | ForEach-Object { 40 + $_ * 2 }) } }
        [IO.File]::WriteAllText((Join-Path $d "forecast$Tag.json"), ($body | ConvertTo-Json -Depth 4), $utf8NoBom)
    }
    return $d
}
function Get-Requests([string]$Seam) {
    $log = Join-Path $Seam 'requests.log'
    if (Test-Path -LiteralPath $log) { return @(Get-Content -LiteralPath $log | Where-Object { $_ }) } else { return @() }
}
function New-Brief([string]$Name, [string]$Text = $brief) {
    $dir = Join-Path $tempRoot "$Name\2026-06"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $p = Join-Path $dir "2026-06-21-早间简报.md"
    [IO.File]::WriteAllText($p, $Text, $utf8NoBom)
    return $p
}

$brief = @"
# 2026年06月21日（星期日）早间简报

## ☀️ 今日天气

### 大阪·八尾

- 天气：晴
- 气温：最高 31℃ / 最低 22℃
- 降水概率：上午 0%／午后 10%／夜间 0%
- 带伞建议：不用带伞。
- 预警/注意报：无。
- 来源：[tenki.jp 八尾市](https://tenki.jp/forecast/6/30/6200/27212/)

### 杭州·西兴

- 天气：多云
- 气温：最高 30℃ / 最低 24℃
- 降水概率：上午 10%／午后 20%／夜间 10%
- 带伞建议：不用带伞。
- 预警/注意报：无。
- 来源：[中国天气网 滨江](https://www.weather.com.cn/weather/101190104.shtml)

## 📰 今日要闻

1. **测试新闻** — 已由来源正文支持。[来源](https://example.com/news)

## 📖 今日值得读

今日未启用深度阅读推荐。

## 💬 今日寄语

把注意力留给今天真正重要的一件事。祝周日愉快！(๑•̀ㅂ•́)و✧
"@

try {
    Write-Output "[1] two regions: lines go to the end of each region block"
    $path = Join-Path $tempRoot "2026-06-21-早间简报.md"
    [IO.File]::WriteAllText($path, $brief, $utf8NoBom)
    $config = New-Config @(
        [ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 },
        [ordered]@{ display_area = "杭州·西兴"; latitude = 30.21; longitude = 120.21 })
    $r = Invoke-Extras $path "2026-06-21" $config
    $text = [IO.File]::ReadAllText($path)
    Assert-True ($r.Code -eq 0) "exit 0: $($r.Text)"
    Assert-True ($r.Text -match "WEATHER_EXTRAS: 大阪·八尾 sun\+moon" -and $r.Text -match "WEATHER_EXTRAS: 杭州·西兴 sun\+moon") "both regions reported: $($r.Text)"
    $osaka = [regex]::Match($text, "(?s)### 大阪·八尾(.*?)### 杭州").Groups[1].Value
    $sun = [regex]::Match($osaka, "- 日出日落：(\d\d):(\d\d) / (\d\d):(\d\d)")
    Assert-True $sun.Success "Osaka block has 日出日落"
    if ($sun.Success) {
        # Osaka around the June solstice: sunrise about 04:45, sunset about 19:15 (JST).
        $rise = [int]$sun.Groups[1].Value * 60 + [int]$sun.Groups[2].Value
        $set = [int]$sun.Groups[3].Value * 60 + [int]$sun.Groups[4].Value
        Assert-True ([math]::Abs($rise - (4 * 60 + 45)) -le 6 -and [math]::Abs($set - (19 * 60 + 15)) -le 6) "Osaka solstice sun times plausible: $($sun.Value)"
    }
    Assert-True ($osaka -match "- 来源：\[tenki\.jp[^\n]*\r?\n- 日出日落：[^\n]*\r?\n- 月相：") "extras follow the region's last bullet"
    Assert-True ($text -match "(?s)### 杭州·西兴.*- 日出日落：.*- 月相：.*## 📰") "Hangzhou block has its own extras"
    Assert-True ($text -match "(?m)^- 空气质量：暂不可用\r?\n- 紫外线：暂不可用\r?\n- 湿度：暂不可用\r?$" -and $text -notmatch "环境数据来源：") "offline: each Open-Meteo item says 暂不可用, no source line"

    Write-Output "[2] idempotent: a second run replaces, never duplicates"
    $null = Invoke-Extras $path "2026-06-21" $config
    $again = [IO.File]::ReadAllText($path)
    Assert-True ($again -eq $text) "second run leaves the file unchanged"
    Assert-True (([regex]::Matches($again, "- 日出日落：")).Count -eq 2) "one 日出日落 line per region"

    Write-Output "[3] the validator still accepts the brief"
    $out = (Invoke-ScriptInProcess -Path $validator -Arguments @('-FilePath', $path, '-ExpectedDate', "2026-06-21")).Lines
    Assert-True ($LASTEXITCODE -eq 0) "validator PASS with extras: $(($out | Select-Object -Last 8) -join ' ')"

    Write-Output "[4] moon phase near a known full moon"
    $moonPath = Join-Path $tempRoot "moon.md"
    [IO.File]::WriteAllText($moonPath, ($brief -replace "(?s)### 杭州.*?(?=## 📰)", ""), $utf8NoBom)
    $null = Invoke-Extras $moonPath "2026-10-26" (New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 }))
    Assert-True ([IO.File]::ReadAllText($moonPath) -match "- 月相：🌕 满月 · (9\d|100)%") "2026-10-26 is a full moon: $([regex]::Match([IO.File]::ReadAllText($moonPath), '- 月相：.*').Value)"

    Write-Output "[5] regions without coordinates and missing files are skipped, never fatal"
    $noCoords = Join-Path $tempRoot "nocoords.md"
    [IO.File]::WriteAllText($noCoords, $brief, $utf8NoBom)
    $r = Invoke-Extras $noCoords "2026-06-21" (New-Config @([ordered]@{ display_area = "大阪·八尾" }))
    Assert-True ($r.Code -eq 0 -and [IO.File]::ReadAllText($noCoords) -eq $brief) "no coordinates: exit 0, file untouched: $($r.Text)"
    $r = Invoke-Extras (Join-Path $tempRoot "missing.md") "2026-06-21" $config
    Assert-True ($r.Code -eq 0 -and $r.Text -match "SKIPPED") "missing brief: exit 0 + SKIPPED"
    $partial = Join-Path $tempRoot "partial.md"
    [IO.File]::WriteAllText($partial, $brief, $utf8NoBom)
    $r = Invoke-Extras $partial "2026-06-21" (New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 }))
    Assert-True ($r.Text -match "杭州·西兴 skipped" -and ([regex]::Matches([IO.File]::ReadAllText($partial), "- 日出日落：")).Count -eq 1) "only the region with coordinates gets extras"

    $osakaOnly = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 })
    $one = $brief -replace "(?s)### 杭州.*?(?=## 📰)", ""

    Write-Output "[6] first online run: US AQI, UV, humidity, source line, snapshot"
    $p = New-Brief "s6.md" $one; $snap = Join-Path $tempRoot "s6\weather-extras.json"; $seam = New-Seam -Air -Forecast
    $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snap $seam
    $t6 = [IO.File]::ReadAllText($p)
    Assert-True ($t6 -match "(?m)^- 空气质量：良好 · 美标 AQI 42（白天预测最高）$") "air line is the labelled daytime US AQI peak: $([regex]::Match($t6, '- 空气质量：.*').Value)"
    Assert-True ($t6 -notmatch "颗粒物估算") "no particulate-estimate wording in the brief"
    Assert-True ($t6 -match "(?m)^- 紫外线：中等 · 最高 5（12–13 时需防晒）$" -and $t6 -match "(?m)^- 湿度：52–82%$") "UV peak and 06–21 h humidity"
    Assert-True ($t6 -match "(?m)^- 湿度：[^\n]*\r?\n- 环境数据来源：Open-Meteo 模型预报（空气质量、紫外线、湿度）；空气质量为 Copernicus CAMS 模型预报的美标 AQI，非监测站实测$") "Open-Meteo source line follows the extras, naming CAMS and US AQI"
    Assert-True ($t6 -match "- 来源：\[tenki\.jp[^\n]*\r?\n- 日出日落：") "the region's own source line stays before the extras"
    Assert-True ((Get-Requests $seam).Count -eq 2) "two requests on the first run: $((Get-Requests $seam) -join ', ')"
    $s = Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json
    $e = $s.locations[0]
    Assert-True ($s.date -eq "2026-06-21" -and $s.timezone -eq "Asia/Tokyo" -and $e.display_area -eq "大阪·八尾" -and [double]$e.latitude -eq 34.63) "snapshot records date, time zone, place and coordinates"
    Assert-True ($e.detail.air.index -eq "us_aqi" -and $e.detail.air.max -eq 42 -and $e.detail.air.grade -eq "良好" -and $e.detail.air.hours -eq 16 -and $e.detail.air.of -eq 16 -and $e.detail.air.window -eq "06:00-21:00" -and $s.schema_version -eq 9) "snapshot keeps the US AQI detail"
    Assert-True ([string]$s.sources.'空气质量' -match "us_aqi" -and [string]$s.sources.'空气质量' -match "not a station measurement") "snapshot states what the air figure is"
    Assert-True (-not (Get-ChildItem (Split-Path $snap) -Filter "*.tmp-*")) "no temp files left behind"
    $out = (Invoke-ScriptInProcess -Path $validator -Arguments @('-FilePath', $p, '-ExpectedDate', "2026-06-21")).Lines
    Assert-True ($LASTEXITCODE -eq 0) "validator PASS with all extras and the source line: $(($out | Select-Object -Last 6) -join ' ')"

    Write-Output "[7] snapshot reused: no request, no change, network down or not"
    $down = New-Seam
    $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snap $down
    Assert-True ([IO.File]::ReadAllText($p) -eq $t6 -and (Get-Requests $down).Count -eq 0 -and $r.Text -match "from snapshot") "second run with the network down: unchanged, no request: $($r.Text)"
    $null = Invoke-Extras $p "2026-06-21" $osakaOnly $snap $seam
    Assert-True ([IO.File]::ReadAllText($p) -eq $t6 -and (Get-Requests $seam).Count -eq 2) "third run with the network up: still unchanged, still two requests in total"
    $null = Invoke-Extras $p "2026-06-21" $osakaOnly $snap
    Assert-True ([IO.File]::ReadAllText($p) -eq $t6) "an offline run reuses the snapshot too"
    $edited = $t6 -replace "(?m)^- 湿度：.*\r?\n", ""
    [IO.File]::WriteAllText($p, $edited, $utf8NoBom)
    $null = Invoke-Extras $p "2026-06-21" $osakaOnly $snap $down
    Assert-True ([IO.File]::ReadAllText($p) -eq $t6) "a removed extras line is restored from the snapshot"

    Write-Output "[8] first run with the network down is final for the day"
    $p = New-Brief "s8.md" $one; $snap = Join-Path $tempRoot "s8\weather-extras.json"
    $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam)
    $t8 = [IO.File]::ReadAllText($p)
    Assert-True ($t8 -match "- 月相：" -and $t8 -match "(?m)^- 空气质量：暂不可用\r?$" -and $t8 -match "(?m)^- 紫外线：暂不可用\r?$" -and $t8 -match "(?m)^- 湿度：暂不可用\r?$" -and $t8 -notmatch "环境数据来源：") "network down: status lines, no source line: $($r.Text)"
    Assert-True ($r.Text -match "missing: .*空气质量=network") "missing items reported"
    $m = (Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json).locations[0].missing
    Assert-True ([string]$m.'空气质量' -match "network" -and [string]$m.'湿度' -match "network") "snapshot records why items are missing"
    $up = New-Seam -Air -Forecast
    $null = Invoke-Extras $p "2026-06-21" $osakaOnly $snap $up
    Assert-True ([IO.File]::ReadAllText($p) -eq $t8 -and (Get-Requests $up).Count -eq 0) "network back later: the reviewed brief does not change"

    Write-Output "[9] partial failure: air quality up, forecast down"
    $p = New-Brief "s9.md" $one; $snap = Join-Path $tempRoot "s9\weather-extras.json"
    $null = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam -Air)
    $t9 = [IO.File]::ReadAllText($p)
    Assert-True ($t9 -match "- 空气质量：良好" -and $t9 -match "- 紫外线：中等" -and $t9 -match "(?m)^- 湿度：暂不可用\r?$") "air and UV present, humidity 暂不可用"
    Assert-True ($t9 -match "(?m)^- 环境数据来源：Open-Meteo 模型预报（空气质量、紫外线）；空气质量为 Copernicus CAMS 模型预报的美标 AQI，非监测站实测$") "source line names only the items present"

    Write-Output "[10] no snapshot yet, network down, lines already in the brief: kept"
    $p = New-Brief "s10.md" $t6; $snap = Join-Path $tempRoot "s10\weather-extras.json"
    $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam)
    Assert-True ([IO.File]::ReadAllText($p) -eq $t6 -and $r.Text -match "kept from brief: 空气质量,紫外线,湿度") "existing lines survive a failed fetch: $($r.Text)"
    Assert-True (@((Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json).locations[0].kept_from_brief).Count -eq 3) "kept items recorded in the snapshot"
    $p = New-Brief "s10b.md" $t8; $snap = Join-Path $tempRoot "s10b\weather-extras.json"
    $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam)
    Assert-True ($r.Text -notmatch "kept from brief" -and @((Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json).locations[0].kept_from_brief).Count -eq 0) "a status line in the brief is never kept as a value: $($r.Text)"

    Write-Output "[11] two regions; a changed location is computed, the other reused"
    $p = New-Brief "s11.md"; $snap = Join-Path $tempRoot "s11\weather-extras.json"
    $two = New-Config @(
        [ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 },
        [ordered]@{ display_area = "杭州·西兴"; latitude = 30.21; longitude = 120.21 })
    $seam = New-Seam -Air -Forecast
    [IO.File]::Copy((Join-Path (New-Seam -Air -Aqi 168 -Tag "_30.21_120.21") "air-quality_30.21_120.21.json"), (Join-Path $seam "air-quality_30.21_120.21.json"))
    $null = Invoke-Extras $p "2026-06-21" $two $snap $seam
    $t11 = [IO.File]::ReadAllText($p)
    $hangzhou = [regex]::Match($t11, "(?s)### 杭州·西兴(.*?)## 📰").Groups[1].Value
    Assert-True ($hangzhou -match "- 空气质量：不健康 · 美标 AQI 168（白天预测最高）") "per-location data: $([regex]::Match($hangzhou, '- 空气质量：.*').Value)"
    Assert-True ((Get-Requests $seam).Count -eq 4) "two requests per region"
    $moved = New-Config @(
        [ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 },
        [ordered]@{ display_area = "杭州·西兴"; latitude = 32.10; longitude = 120.21 })
    $r = Invoke-Extras $p "2026-06-21" $moved $snap $seam
    $req = Get-Requests $seam
    Assert-True ($req.Count -eq 6 -and ($req[4..5] -join ' ') -match "32\.1_120\.21" -and $r.Text -match "杭州·西兴 .*location changed" -and $r.Text -match "大阪·八尾 .*from snapshot") "only the moved region is fetched again: $($req -join ', ') / $($r.Text)"
    Assert-True (([regex]::Match([IO.File]::ReadAllText($p), "(?s)### 大阪·八尾(.*?)### 杭州").Groups[1].Value) -eq ([regex]::Match($t11, "(?s)### 大阪·八尾(.*?)### 杭州").Groups[1].Value)) "the unchanged region keeps its lines"

    Write-Output "[12] stale or broken snapshots are rebuilt, never fatal"
    $p = New-Brief "s12.md" $one; $snap = Join-Path $tempRoot "s12\weather-extras.json"
    $null = Invoke-Extras $p "2026-06-21" $osakaOnly $snap
    $r = Invoke-Extras $p "2026-06-21" (New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 }) "China Standard Time") $snap
    Assert-True ($r.Text -match "snapshot stale" -and (Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json).timezone -eq "China Standard Time") "time zone change rebuilds the snapshot: $($r.Text)"
    [IO.File]::WriteAllText($snap, "{ broken", $utf8NoBom)
    $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snap
    Assert-True ($r.Code -eq 0 -and $r.Text -match "snapshot unreadable" -and (Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json).date -eq "2026-06-21") "broken snapshot: exit 0, rebuilt: $($r.Text)"

    Write-Output "[13] finalize: Check fixes the extras, a later Check and Approve change nothing"
    $data = Join-Path $tempRoot "data"
    $month = Join-Path $data "2026-06"; $statusDir = Join-Path $data "status"; $evid = Join-Path $data "evidence\2026-06-21"
    New-Item -ItemType Directory -Path $month, $statusDir, $evid -Force | Out-Null
    $mailLog = Join-Path $tempRoot "mail-calls.txt"
    $mailTool = Join-Path $tempRoot "fake-mail.ps1"
    [IO.File]::WriteAllText($mailTool, "[System.IO.File]::AppendAllText('$mailLog', (`$args -join '|') + [Environment]::NewLine); exit 0", $utf8NoBom)
    $runtimeFile = Join-Path $tempRoot "runtime.local.json"
    [IO.File]::WriteAllText($runtimeFile, ([ordered]@{ schema_version = 1; machine_id = "weather-extras-test"; data_root = $data; config_root = (New-TestConfigRoot "$data-config"); tools = [ordered]@{ email_command = $mailTool } } | ConvertTo-Json -Depth 4), $utf8NoBom)
    $cfg = Get-Content -LiteralPath (Join-Path $repoRoot "examples/config/daily-brief.config.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    $cfg.profile.id = "test-osaka"; $cfg.timezone = "Asia/Tokyo"; $cfg.validator_timezone_id = "Asia/Tokyo"
    $cfg.weather.locations = @([pscustomobject]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 })
    $cfg.news.count_min = 1; $cfg.deep_reading.enabled = $false; $cfg.send_if_ready.enabled = $true; $cfg.email.cover = "none"  # no Bing request in tests
    $briefCfg = Join-Path $tempRoot "finalize-config.json"
    [IO.File]::WriteAllText($briefCfg, ($cfg | ConvertTo-Json -Depth 20), $utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $evid "news.json"), ([ordered]@{ items = @([ordered]@{ title = "测试新闻"; url = "https://example.com/news" }) } | ConvertTo-Json -Depth 4), $utf8NoBom)
    $fbrief = Join-Path $month "2026-06-21-早间简报.md"
    [IO.File]::WriteAllText($fbrief, $one, $utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $statusDir "2026-06-21.json"), ([ordered]@{ date = "2026-06-21"; run_started = $true; collector_status = "DONE"; evidence_written = $true; brief_written = $false; validator_status = "PENDING"; gate_status = "PENDING"; delivery_allowed = $false; delivery_reason = ""; self_check_status = "PENDING"; writer_status = "PENDING"; email_sent = $false; sent_at = $null; error = $null; updated_at = ""; manual_review_required = $false } | ConvertTo-Json), $utf8NoBom)
    $finalize = Join-Path $repoRoot "scripts/finalize-daily-brief.ps1"
    $saved = @{ cfg = $env:DAILY_BRIEF_RUNTIME_CONFIG; mode = $env:DAILY_BRIEF_WEATHER_EXTRAS }
    $env:DAILY_BRIEF_RUNTIME_CONFIG = $runtimeFile
    try {
        $env:DAILY_BRIEF_WEATHER_EXTRAS = 'off'
        $out = & $pwshPath -NoProfile -File $finalize -Date "2026-06-21" -ConfigPath $briefCfg 2>&1
        Assert-True ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllText($fbrief) -eq $one -and -not (Test-Path (Join-Path $evid "weather-extras.json"))) "=off: Check passes, brief untouched, no snapshot: $(($out | Select-Object -Last 4) -join ' ')"
        $env:DAILY_BRIEF_WEATHER_EXTRAS = $null

        $seam = New-Seam -Air -Forecast
        $env:DAILY_BRIEF_TEST_OPEN_METEO = $seam
        $out = (Invoke-ScriptInProcess -Path $finalize -Arguments @('-Date', "2026-06-21", '-ConfigPath', $briefCfg)).Lines
        $afterCheck = [IO.File]::ReadAllText($fbrief)
        Assert-True ($LASTEXITCODE -eq 0 -and ($out -join ' ') -match "WEATHER_EXTRAS: 大阪·八尾 sun\+moon\+air\+uv\+humidity \(new snapshot\)") "first Check writes extras and the snapshot: $(($out | Select-Object -First 3) -join ' ')"
        Assert-True ($afterCheck -match "- 空气质量：良好 · 美标 AQI 42（白天预测最高）" -and (Test-Path (Join-Path $evid "weather-extras.json"))) "snapshot lives in the evidence directory of the date"
        $out = (Invoke-ScriptInProcess -Path $finalize -Arguments @('-Date', "2026-06-21", '-ConfigPath', $briefCfg)).Lines
        Assert-True ([IO.File]::ReadAllText($fbrief) -eq $afterCheck -and (Get-Requests $seam).Count -eq 2) "second Check: same bytes, no new request"

        # self-check passes; the network is now down for Approve
        $env:DAILY_BRIEF_TEST_OPEN_METEO = (New-Seam)
        $out = (Invoke-ScriptInProcess -Path $finalize -Arguments @('-Date', "2026-06-21", '-ConfigPath', $briefCfg, '-Mode', 'Approve')).Lines
        Assert-True ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllText($fbrief) -eq $afterCheck) "Approve sends the reviewed brief unchanged: $(($out | Select-Object -Last 5) -join ' ')"
        Assert-True ((Get-Content -LiteralPath $mailLog -Raw) -match "--html-file\|.*email\.html|\|--markdown") "the mail tool gets the rendered HTML (or the plain fallback)"
        Assert-True ((Get-Content -LiteralPath (Join-Path $statusDir "2026-06-21.json") -Raw | ConvertFrom-Json).email_sent -eq $true) "status records the send"

        Write-Output "[14] a schema-2 (HJ 633) snapshot: Approve leaves the reviewed brief alone, Check rebuilds"
        $snapFile = Join-Path $evid "weather-extras.json"
        $v1 = (Get-Content -LiteralPath $snapFile -Raw | ConvertFrom-Json); $v1.schema_version = 2
        $v1Text = $v1 | ConvertTo-Json -Depth 8
        [IO.File]::WriteAllText($snapFile, $v1Text, $utf8NoBom)
        $reviewed = $afterCheck.Replace("良好 · 美标 AQI 42（白天预测最高）", "良 · 颗粒物估算指数 28")  # as an HJ 633 run wrote it
        [IO.File]::WriteAllText($fbrief, $reviewed, $utf8NoBom)
        $seam = New-Seam -Air -Forecast
        $env:DAILY_BRIEF_TEST_OPEN_METEO = $seam
        $out = (Invoke-ScriptInProcess -Path $finalize -Arguments @('-Date', "2026-06-21", '-ConfigPath', $briefCfg, '-Mode', 'Approve')).Lines
        Assert-True ([IO.File]::ReadAllText($fbrief) -eq $reviewed -and [IO.File]::ReadAllText($snapFile) -eq $v1Text -and (Get-Requests $seam).Count -eq 0) "Approve: brief and snapshot untouched, no request"
        Assert-True (($out -join ' ') -match "WEATHER_EXTRAS: frozen, no current snapshot") "Approve reports that it did not compute: $(($out | Select-Object -First 2) -join ' ')"
        $out = (Invoke-ScriptInProcess -Path $finalize -Arguments @('-Date', "2026-06-21", '-ConfigPath', $briefCfg)).Lines
        Assert-True ([IO.File]::ReadAllText($fbrief) -match "美标 AQI 42" -and [IO.File]::ReadAllText($fbrief) -notmatch "颗粒物估算" -and (Get-Content -LiteralPath $snapFile -Raw | ConvertFrom-Json).schema_version -eq 9) "Check rebuilds with US AQI: $(($out | Select-Object -First 1) -join ' ')"
        Assert-True (($out -join ' ') -match "schema 2 superseded by 9") "the rebuild says why"
        $checked = [IO.File]::ReadAllText($fbrief)
        $movedCfg = Join-Path $tempRoot "finalize-config-moved.json"
        $cfg.weather.locations = @([pscustomobject]@{ display_area = "大阪·八尾"; latitude = 34.9; longitude = 135.61 })
        [IO.File]::WriteAllText($movedCfg, ($cfg | ConvertTo-Json -Depth 20), $utf8NoBom)
        $before = (Get-Requests $seam).Count
        $out = (Invoke-ScriptInProcess -Path $finalize -Arguments @('-Date', "2026-06-21", '-ConfigPath', $movedCfg, '-Mode', 'Approve')).Lines
        Assert-True ([IO.File]::ReadAllText($fbrief) -eq $checked -and (Get-Requests $seam).Count -eq $before -and ($out -join ' ') -match "frozen, not in snapshot") "Approve after a location change: region left as reviewed, no request"
    }
    finally {
        $env:DAILY_BRIEF_RUNTIME_CONFIG = $saved.cfg; $env:DAILY_BRIEF_WEATHER_EXTRAS = $saved.mode; $env:DAILY_BRIEF_TEST_OPEN_METEO = $null
    }

    function Get-AirLine([object]$Aqi, [string[]]$Times) {
        # One fresh run with the given hourly us_aqi series; returns the air line (or '') and the run report.
        $p = New-Brief ("air-" + [guid]::NewGuid().ToString("N")) $one
        $snapPath = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
        $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snapPath (New-Seam -Air -Aqi $Aqi -Times $Times)
        $m = [regex]::Match([IO.File]::ReadAllText($p), "(?m)^- 空气质量：(.*)$")
        return [pscustomobject]@{ Line = $(if ($m.Success) { $m.Groups[1].Value.TrimEnd("`r") } else { '' }); Text = $r.Text; Snapshot = $snapPath }
    }
    # 24 hourly values: $Rest everywhere except the hours in $At.
    $hourly = { param([hashtable]$At, $Rest = 40) , @(0..23 | ForEach-Object { if ($At.ContainsKey($_)) { $At[$_] } else { $Rest } }) }

    Write-Output "[15] US AQI categories, including values above 500"
    $cases = @(
        @(0, "良好"), @(50, "良好"), @(51, "中等"), @(100, "中等"), @(101, "对敏感人群不健康"), @(150, "对敏感人群不健康"),
        @(151, "不健康"), @(200, "不健康"), @(201, "非常不健康"), @(300, "非常不健康"), @(301, "危险"), @(520, "危险")
    )
    foreach ($c in $cases) {
        $got = (Get-AirLine $c[0]).Line
        $want = "$($c[1]) · 美标 AQI $($c[0])（白天预测最高）"
        Assert-True ($got -eq $want) "us_aqi $($c[0]): expected '$want', got '$got'"
    }

    Write-Output "[16] daytime peak: 06:00-21:00 local, at least 12 of 16 hours, gaps never read as 0"
    $r = Get-AirLine (& $hourly @{ 2 = 180; 14 = 95; 22 = 160; 23 = 170 })
    Assert-True ($r.Line -eq "中等 · 美标 AQI 95（白天预测最高）") "night hours do not count: '$($r.Line)'"
    $r = Get-AirLine (& $hourly @{ 6 = 61; 21 = 77 } 30)
    Assert-True ($r.Line -eq "中等 · 美标 AQI 77（白天预测最高）") "06:00 and 21:00 are both in the window: '$($r.Line)'"
    $r = Get-AirLine (& $hourly @{ 0 = $null; 3 = $null; 23 = $null } 40)
    Assert-True ($r.Line -eq "良好 · 美标 AQI 40（白天预测最高）") "gaps outside the window do not matter: '$($r.Line)'"
    $r = Get-AirLine (& $hourly @{ 9 = $null; 12 = -5 } 160)
    Assert-True ($r.Line -eq "不健康 · 美标 AQI 160（预测仅覆盖白天 14/16 小时，为已覆盖时段最高值）") "two daytime gaps (null, negative): the line says how much it covers: '$($r.Line)'"
    $r = Get-AirLine (& $hourly @{ 6 = $null; 7 = $null; 8 = $null; 9 = $null } 160)
    Assert-True ($r.Line -eq "不健康 · 美标 AQI 160（预测仅覆盖白天 12/16 小时，为已覆盖时段最高值）") "12 of 16 hours is still enough: '$($r.Line)'"
    $m = (Get-Content -LiteralPath $r.Snapshot -Raw | ConvertFrom-Json).locations[0]
    Assert-True ($m.detail.air.hours -eq 12 -and $m.detail.air.of -eq 16) "snapshot records the coverage"
    $r = Get-AirLine (& $hourly @{ 6 = $null; 7 = $null; 8 = $null; 9 = $null; 10 = $null } 160)
    Assert-True ($r.Line -eq "数据不足（白天仅 11/16 小时有预测）" -and $r.Text -match "空气质量=insufficient data: us_aqi 11/16 daytime hours \(need 12\)") "11 of 16 hours: 数据不足, no number, reason reported: '$($r.Line)' $($r.Text)"
    $m = (Get-Content -LiteralPath $r.Snapshot -Raw | ConvertFrom-Json).locations[0]
    Assert-True ([string]$m.missing.'空气质量' -match "11/16" -and $m.lines.'紫外线' -eq "中等 · 最高 5（12–13 时需防晒）" -and $m.lines.'空气质量' -notmatch "AQI") "snapshot records the reason; UV from the same response is kept"
    $r = Get-AirLine (& $hourly @{} $null)
    Assert-True ($r.Line -eq "今日暂无数据" -and $r.Text -match "us_aqi 0/16") "all values null: 今日暂无数据, never a 0: '$($r.Line)'"
    $r = Get-AirLine 40 -Times @(0..23 | ForEach-Object { "2026-06-20T{0:D2}:00" -f $_ })
    Assert-True ($r.Line -eq "今日暂无数据" -and $r.Text -match "us_aqi 0/16") "hours of another date do not count: '$($r.Line)'"
    $r = Get-AirLine (& $hourly @{ 15 = 90 } 40) -Times @(0..23 | ForEach-Object { "2026-06-21T{0:D2}:00" -f ($_ % 12 + 6) })
    Assert-True ($r.Line -eq "中等 · 美标 AQI 90（预测仅覆盖白天 12/16 小时，为已覆盖时段最高值）") "a repeated hour counts once and keeps its larger value: '$($r.Line)'"

    Write-Output "[18] rounding: once, half away from zero; the category follows the shown number"
    foreach ($c in @(@(50.4, "良好 · 美标 AQI 50"), @(50.5, "中等 · 美标 AQI 51"), @(100.49, "中等 · 美标 AQI 100"), @(100.5, "对敏感人群不健康 · 美标 AQI 101"), @(150.5, "不健康 · 美标 AQI 151"))) {
        $got = (Get-AirLine (& $hourly @{ 13 = $c[0] } 20)).Line
        Assert-True ($got -eq "$($c[1])（白天预测最高）") "us_aqi $($c[0]): expected '$($c[1])', got '$got'"
    }

    Write-Output "[19] malformed times are skipped; the UV index of the same response survives"
    $bad = @(0..23 | ForEach-Object { "2026-06-21T{0:D2}:00" -f $_ })
    $bad[7] = "garbage"; $bad[8] = "2026-06-21T25:00"; $bad[9] = ""; $bad[10] = "2026-06-21 10:00"
    $r = Get-AirLine (& $hourly @{ 8 = 300; 14 = 70 } 40) -Times $bad
    Assert-True ($r.Line -eq "中等 · 美标 AQI 70（预测仅覆盖白天 12/16 小时，为已覆盖时段最高值）") "bad times skipped, their values never used: '$($r.Line)'"
    $r = Get-AirLine 40 -Times @(0..23 | ForEach-Object { "not-a-time-$_" })
    $m = (Get-Content -LiteralPath $r.Snapshot -Raw | ConvertFrom-Json).locations[0]
    Assert-True ($r.Line -eq "今日暂无数据" -and $m.lines.'紫外线' -eq "中等 · 最高 5") "all times bad: 今日暂无数据, the UV index is kept: $($r.Text)"
    $r = Get-AirLine (& $hourly @{ 14 = "n/a"; 15 = "NaN" } 40)
    Assert-True ($r.Line -eq "良好 · 美标 AQI 40（预测仅覆盖白天 14/16 小时，为已覆盖时段最高值）") "non-numeric values are gaps: '$($r.Line)'"

    Write-Output "[20] DST: Open-Meteo's one fixed offset is turned into real local time"
    # New York, 2026-11-01 (DST ends 02:00): a response stamped at EDT (-14400) all day.
    # After the change, wall time "22:00" at -4 h is 21:00 EST (in the window) and "06:00" is 05:00 EST (not).
    $ny = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 }) "America/New_York"
    $times = @(0..23 | ForEach-Object { "2026-11-01T{0:D2}:00" -f $_ })
    $p = New-Brief "s20.md" $one; $snap = Join-Path $tempRoot "s20\weather-extras.json"
    $null = Invoke-Extras $p "2026-11-01" $ny $snap (New-Seam -Air -Aqi (& $hourly @{ 6 = 180; 22 = 95 } 40) -Times $times -Offset -14400)
    $line = [regex]::Match([IO.File]::ReadAllText($p), "(?m)^- 空气质量：(.*)$").Groups[1].Value.TrimEnd("`r")
    Assert-True ($line -eq "中等 · 美标 AQI 95（白天预测最高）") "fall-back day: wall times 07-22 are 06-21 local, 06:00 is not: '$line'"
    # Tokyo has no DST: the offset changes nothing.
    $p = New-Brief "s20b.md" $one; $snap = Join-Path $tempRoot "s20b\weather-extras.json"
    $null = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam -Air -Aqi (& $hourly @{ 6 = 61; 22 = 160 } 40) -Offset 32400)
    $line = [regex]::Match([IO.File]::ReadAllText($p), "(?m)^- 空气质量：(.*)$").Groups[1].Value.TrimEnd("`r")
    Assert-True ($line -eq "中等 · 美标 AQI 61（白天预测最高）") "fixed-offset zone: unchanged: '$line'"

    Write-Output "[17] an HJ 633 air line in a brief is never carried over as US AQI"
    $old = $t6.Replace("良好 · 美标 AQI 42（白天预测最高）", "良 · 颗粒物估算指数 28")
    $p = New-Brief "s17.md" $old; $snap = Join-Path $tempRoot "s17\weather-extras.json"
    New-Item -ItemType Directory -Path (Split-Path $snap) -Force | Out-Null
    [IO.File]::WriteAllText($snap, ([ordered]@{ schema_version = 2; date = "2026-06-21"; timezone = "Asia/Tokyo"; locations = @() } | ConvertTo-Json), $utf8NoBom)
    $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam)
    $t17 = [IO.File]::ReadAllText($p)
    Assert-True ($t17 -match "(?m)^- 空气质量：暂不可用\r?$" -and $t17 -match "- 紫外线：中等 · 最高 5" -and $r.Text -match "older air line in the brief not kept") "network down after a schema change: old air value replaced by 暂不可用, UV kept: $($r.Text)"
    Assert-True ($t17 -match "(?m)^- 环境数据来源：Open-Meteo 模型预报（紫外线、湿度）$") "without an air line the source line has no AQI note"
    foreach ($line in @("良 · 颗粒物估算指数 28", "优 · AQI 33")) {
        $p = New-Brief ("s17-" + [guid]::NewGuid().ToString("N")) ($one.Replace("- 来源：[tenki.jp", "- 空气质量：$line`n- 来源：[tenki.jp")); $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
        $null = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam)
        Assert-True ([IO.File]::ReadAllText($p) -match "(?m)^- 空气质量：暂不可用\r?$") "no snapshot, network down: '$line' is not kept"
    }

    # ---- station air (soramame), UV window, yellow sand -------------------
    # Sources answered from $env:DAILY_BRIEF_TEST_WEATHER_SOURCES (<type>.body);
    # the run time is pinned with $env:DAILY_BRIEF_TEST_NOW.
    function New-SourceSeam([string]$Soramame, [string]$YellowSand, [string]$Api) {
        $d = Join-Path $tempRoot ("src-" + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $d | Out-Null
        if ($Soramame) { [IO.File]::WriteAllText((Join-Path $d "soramame.body"), $Soramame, $utf8NoBom) }
        if ($Api) { [IO.File]::WriteAllText((Join-Path $d "soramame_api.body"), $Api, $utf8NoBom) }
        if ($YellowSand) { [IO.File]::WriteAllText((Join-Path $d "tenki_yellow_sand.body"), $YellowSand, $utf8NoBom) }
        return $d
    }
    function New-StationCsv([hashtable]$Values) {
        # 7day.csv rows: 年,月,日,時(hour-ending 01-24),…,PM2.5,…  $Values: 'yyyy-MM-dd HH' -> value text
        $rows = @('年,月,日,時,SO2,NO,NO2,NOX,CO,OX,NMHC,CH4,THC,SPM,PM2.5,SP,WD,WS,TEMP,HUM')
        foreach ($k in ($Values.Keys | Sort-Object)) {
            $y, $mo, $dd = $k.Substring(0, 10).Split('-'); $h = $k.Substring(11, 2)
            $rows += "$y,$mo,$dd,$h,0,0.001,0.010,0.011,  ,0.012,  ,  ,  ,0.009,$($Values[$k]),  ,北,1.9,11,  "
        }
        return ($rows -join "`r`n")
    }
    function New-StationApi([hashtable]$Values) {
        # data_search JSON rows for the same 'yyyy-MM-dd HH' -> value table.
        $rows = foreach ($k in ($Values.Keys | Sort-Object)) { [ordered]@{ SKT_CD = "27212010"; SKT_DATE = $k.Substring(0, 10).Replace('-', '/'); SKT_TIME = $k.Substring(11, 2); PM2_5 = $Values[$k] } }
        return (ConvertTo-Json @($rows) -Compress)
    }
    function New-Hours([string]$LastEnd, [int]$Count, [string]$Value) {
        # $Count hourly values ending at $LastEnd (hour-end time), all $Value, keyed
        # the soramame way ('yyyy-MM-dd HH', hour-ending 01-24).
        $out = @{}; $last = [datetime]$LastEnd
        for ($i = 0; $i -lt $Count; $i++) {
            $end = $last.AddHours($i - $Count + 1)
            $d = if ($end.Hour -eq 0) { $end.AddDays(-1) } else { $end }; $hh = if ($end.Hour -eq 0) { 24 } else { $end.Hour }
            $out[('{0:yyyy-MM-dd} {1:D2}' -f $d, $hh)] = $Value
        }
        return $out
    }
    function Get-AirLine([string]$Path) { return [regex]::Match([IO.File]::ReadAllText($Path), "(?m)^- 空气质量：(.*)$").Groups[1].Value.TrimEnd("`r") }
    function Invoke-WithSources([string]$Brief, [string]$Config, [string]$Snapshot, [string]$Sources, [string]$Now = "2026-06-21T08:20:00+09:00") {
        $env:DAILY_BRIEF_TEST_WEATHER_SOURCES = $Sources; $env:DAILY_BRIEF_TEST_NOW = $Now
        try { return Invoke-Extras $Brief "2026-06-21" $Config $Snapshot (New-Seam -Air -Forecast) }
        finally { $env:DAILY_BRIEF_TEST_WEATHER_SOURCES = $null; $env:DAILY_BRIEF_TEST_NOW = $null }
    }
    $stationCfg = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61; air_sources = @([ordered]@{ type = "soramame"; station = "27212010"; name = "八尾站" }); dust_sources = @([ordered]@{ type = "tenki_yellow_sand"; url = "https://tenki.jp/yellow-sand/6/30/" }) })
    # 24 hours ending 2026-06-21 08:00 (hour-ending 09 on the 20th .. 08 on the 21st), values 4..12 and two later hours after the run time.
    $vals = @{}
    $t0 = [datetime]'2026-06-20T09:00'
    for ($i = 0; $i -lt 24; $i++) { $end = $t0.AddHours($i); $d = if ($end.Hour -eq 0) { $end.AddDays(-1) } else { $end }; $hh = if ($end.Hour -eq 0) { 24 } else { $end.Hour }; $vals[('{0:yyyy-MM-dd} {1:D2}' -f $d, $hh)] = [string](4 + ($i % 9)) }
    $vals['2026-06-21 09'] = '80'; $vals['2026-06-21 10'] = '90'   # after 08:20, never used
    $sand = { param($a, $b) "<table class=`"common-info-table yellow-sand-info-table`"><tr><th>&nbsp;</th><th class=`"citydate`">6月21日(<span>日</span>)</th><th class=`"citydate`">6月22日(<span>月</span>)</th></tr><tr><th>大阪府(大阪)</th><td><picture><source srcset=`"https://x/images/icon/yellow-sand/icon-$a.png`"><img src=`"/images/icon/yellow-sand/icon-$a.png`" alt=`"x`"></picture></td><td><picture><source srcset=`"https://x/images/icon/yellow-sand/icon-$b.png`"><img src=`"/images/icon/yellow-sand/icon-$b.png`" alt=`"x`"></picture></td></tr></table>" }

    Write-Output "[21] station air: daytime estimate = last 6 measured hours + 0.9, AQI of the estimate"
    $p = New-Brief ("s21-" + [guid]::NewGuid().ToString("N")) $one; $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
    $src = New-SourceSeam -Soramame (New-StationCsv $vals) -YellowSand (& $sand 1 1)
    $r = Invoke-WithSources $p $stationCfg $snap $src
    $t21 = [IO.File]::ReadAllText($p)
    # last 6 hours (hour-ending 03..08 on the 21st) are 4..9: mean 6.5 + 0.9 = 7.4 -> AQI round(50/9*7.4) = 41, shown 7
    Assert-True ($t21 -match "(?m)^- 空气质量：良好 · 今日日均 PM2\.5 预计约 7 µg/m³（美标 AQI 41）· 八尾站截至 8 时近 6 小时实测\r?$") "station line: $([regex]::Match($t21, '- 空气质量：.*').Value)"
    Assert-True ($t21 -match "(?m)^- 环境数据来源：空气质量按环境省そらまめ君 八尾站 PM2\.5 实测推算；Open-Meteo 模型预报（紫外线、湿度）\r?$") "source line names the station and Open-Meteo for the rest: $([regex]::Match($t21, '- 环境数据来源：.*').Value)"
    Assert-True ($t21 -notmatch "- 黄砂：") "yellow sand ほぼ無 both days: no line"
    $e = (Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json).locations[0]
    Assert-True ($e.detail.air.source -eq "soramame" -and $e.detail.air.method -eq "recent" -and $e.detail.air.hours -eq 6 -and $e.detail.air.until -eq "2026-06-21T08:00" -and $e.detail.air.estimate -eq 7.4 -and $e.detail.air.graded_concentration -eq 7.4 -and $e.detail.air.aqi -eq 41 -and $e.detail.yellow_sand.today -eq 1) "snapshot keeps the station detail: $($e.detail | ConvertTo-Json -Compress -Depth 4)"
    $log = @(Get-Content -LiteralPath (Join-Path $src 'requests.log'))
    Assert-True ([bool]($log -match "soramame https://soramame\.env\.go\.jp/data/sokutei/NoudoTime/27212010/7day\.csv") -and -not [bool]($log -match "soramame_api")) "station data comes from the station's 7day.csv; the API is not asked when the file is enough"

    Write-Output "[22] station air without usable data never falls back to the model"
    $old = @{}; foreach ($k in $vals.Keys) { $old[(([datetime]::ParseExact($k.Substring(0, 10), 'yyyy-MM-dd', $null)).AddDays(-1).ToString('yyyy-MM-dd')) + $k.Substring(10)] = $vals[$k] }
    $few = New-Hours '2026-06-21T08:00' 3 '6'
    foreach ($c in @(
            @((New-StationCsv $old), "今日暂无数据", "too old"),
            @((New-StationCsv $few), "数据不足（近 24 小时仅 3 小时有实测）", "too few hours"),
            @($null, "暂不可用", "network down"))) {
        $p = New-Brief ("s22-" + [guid]::NewGuid().ToString("N")) $one; $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
        $r = Invoke-WithSources $p $stationCfg $snap (New-SourceSeam -Soramame $c[0] -YellowSand (& $sand 1 1))
        $air = Get-AirLine $p
        Assert-True ($air.StartsWith($c[1]) -and $air -notmatch "AQI") "$($c[2]): '$air' ($($r.Text))"
    }

    Write-Output "[23] UV: the peak and the hours at UV 3 or more"
    Assert-True ($t21 -match "(?m)^- 紫外线：中等 · 最高 5（12–13 时需防晒）\r?$") "UV line with the strong hours: $([regex]::Match($t21, '- 紫外线：.*').Value)"

    # Grade, peak and window all use the whole-number index: 2.6 is 3 (中等), 2.4 is 2 (低).
    foreach ($c in @(@(2.6, "中等 · 最高 3（12–13 时需防晒）"), @(2.4, "低 · 最高 2"), @(5.5, "高 · 最高 6（12–13 时需防晒）"))) {
        $p = New-Brief "uv-$($c[0])"
        $null = Invoke-Extras $p "2026-06-21" (New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 })) '' (New-Seam -Air -Forecast -UvNoon $c[0])
        $uvLine = [regex]::Match([IO.File]::ReadAllText($p), "(?m)^- 紫外线：(.*?)\r?$").Groups[1].Value
        Assert-True ($uvLine -eq $c[1]) "UV $($c[0]): '$uvLine'"
    }

    Write-Output "[24] yellow sand: a line only when today is 少ない+ or tomorrow やや多+"
    foreach ($c in @(@(2, 1, "今天少量（tenki.jp 黄砂预报）"), @(1, 3, "明天较多（tenki.jp 黄砂预报）"), @(4, 5, "今天多，明天非常多（tenki.jp 黄砂预报）"), @(1, 2, $null))) {
        $p = New-Brief ("s24-" + [guid]::NewGuid().ToString("N")) $one; $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
        $null = Invoke-WithSources $p $stationCfg $snap (New-SourceSeam -Soramame (New-StationCsv $vals) -YellowSand (& $sand $c[0] $c[1]))
        $sl = [regex]::Match([IO.File]::ReadAllText($p), "(?m)^- 黄砂：(.*)$").Groups[1].Value.TrimEnd("`r")
        if ($c[2]) { Assert-True ($sl -eq $c[2]) "levels $($c[0])/$($c[1]): '$sl'" } else { Assert-True (-not $sl) "levels $($c[0])/$($c[1]): no line, got '$sl'" }
    }
    $p = New-Brief ("s24-" + [guid]::NewGuid().ToString("N")) $one; $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
    $r = Invoke-WithSources $p $stationCfg $snap (New-SourceSeam -Soramame (New-StationCsv $vals))
    Assert-True ([IO.File]::ReadAllText($p) -notmatch "- 黄砂：" -and $r.Text -match "黄砂=yellow sand: simulated network failure") "yellow sand page down: no line, reason reported: $($r.Text)"

    Write-Output "[25] station estimate: fallback, partial hours, grade band, API fill, bad rows, kept line"
    function Invoke-Station([string]$Csv, [string]$Now = "2026-06-21T08:20:00+09:00", [string]$Api) {
        $p = New-Brief ("s25-" + [guid]::NewGuid().ToString("N")) $one; $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
        $src = New-SourceSeam -Soramame $Csv -YellowSand (& $sand 1 1) -Api $Api
        $r = Invoke-WithSources $p $stationCfg $snap $src $Now
        return [pscustomobject]@{ Air = (Get-AirLine $p); Snap = $snap; Src = $src; Text = $r.Text; Path = $p }
    }
    # Newest value (hour-ending 05) 3.3 h old at 08:20: the last 6 hours are too stale; the 24-hour
    # mean of the 21 hours present, 159/21 = 7.57, is used without offset.
    $v24 = $vals.Clone(); foreach ($h in '06', '07', '08', '09', '10') { $v24.Remove("2026-06-21 $h") }
    $x = Invoke-Station (New-StationCsv $v24)
    Assert-True ($x.Air -eq "良好 · 今日日均 PM2.5 预计约 8 µg/m³（美标 AQI 42）· 八尾站截至 5 时近 24 小时实测（21 小时有值）") "fallback to 24 hours: '$($x.Air)'"
    Assert-True ((Get-Content -LiteralPath $x.Snap -Raw | ConvertFrom-Json).locations[0].detail.air.method -eq "mean24") "snapshot names the fallback method"
    # An afternoon first run uses values up to 09:00 only: the afternoon's high hours (40) are not taken for the day's mean.
    $vpm = $vals.Clone(); $vpm['2026-06-21 09'] = '9'; foreach ($h in 10..14) { $vpm[('2026-06-21 {0:D2}' -f $h)] = '40' }
    $x = Invoke-Station (New-StationCsv $vpm) "2026-06-21T15:20:00+09:00"
    Assert-True ($x.Air -match "八尾站截至 9 时近 6 小时实测$" -and $x.Air -notmatch "^中等") "afternoon run cut at 09:00: '$($x.Air)'"
    # 5 of the last 6 hours: hour-ending 05 (value 6) missing -> (4+5+7+8+9)/5 = 6.6 + 0.9 = 7.5 -> AQI 42, shown 8.
    $v5 = $vals.Clone(); $v5.Remove('2026-06-21 05')
    $x = Invoke-Station (New-StationCsv $v5)
    Assert-True ($x.Air -eq "良好 · 今日日均 PM2.5 预计约 8 µg/m³（美标 AQI 42）· 八尾站截至 8 时近 6 小时实测（5 小时有值）") "5 of 6 hours: '$($x.Air)'"
    # 3 of the last 6 hours but 21 of 24: the 24-hour mean stands in.
    $v3 = $vals.Clone(); foreach ($h in '04', '05', '06') { $v3.Remove("2026-06-21 $h") }
    $x = Invoke-Station (New-StationCsv $v3)
    Assert-True ($x.Air -match "近 24 小时实测（21 小时有值）$") "3 of 6 recent hours, 21 of 24: '$($x.Air)'"
    # Grade band 8.0-10.0 (truncated to 0.1): 7.9 良好, 8.0 and 10.0 良好～中等, 10.1 中等.
    foreach ($c in @(@('7', "良好 · 今日日均 PM2.5 预计约 8 µg/m³（美标 AQI 44）"), @('7.1', "良好～中等 · 今日日均 PM2.5 预计约 8 µg/m³（接近美标 AQI 50）"), @('9.1', "良好～中等 · 今日日均 PM2.5 预计约 10 µg/m³（接近美标 AQI 50）"), @('9.2', "中等 · 今日日均 PM2.5 预计约 10 µg/m³（美标 AQI 53）"))) {
        $x = Invoke-Station (New-StationCsv (New-Hours '2026-06-21T08:00' 24 $c[0]))
        Assert-True ($x.Air.StartsWith($c[1])) "constant $($c[0]) + 0.9: '$($x.Air)'"
    }
    # Only old hours in 7day.csv: the data_search API fills the window.
    $x = Invoke-Station (New-StationCsv $old) -Api (New-StationApi $vals)
    Assert-True ($x.Air -eq "良好 · 今日日均 PM2.5 预计约 7 µg/m³（美标 AQI 41）· 八尾站截至 8 时近 6 小时实测") "API fills a stale 7day.csv: '$($x.Air)' ($($x.Text))"
    Assert-True ([bool](@(Get-Content -LiteralPath (Join-Path $x.Src 'requests.log')) -match "soramame_api https://soramame\.env\.go\.jp/soramame/api/data_search\?")) "the API was asked"
    # Bad rows are skipped: hour 00, Infinity, a huge value. Hour-ending 06 and 07 unreadable -> (4+5+6+9)/4 = 6.0 + 0.9 = 6.9 -> AQI 38, shown 7.
    $vb = $vals.Clone(); $vb['2026-06-21 07'] = 'Infinity'; $vb['2026-06-21 00'] = '500'; $vb['2026-06-21 06'] = '99999'
    $x = Invoke-Station (New-StationCsv $vb)
    Assert-True ($x.Air -eq "良好 · 今日日均 PM2.5 预计约 7 µg/m³（美标 AQI 38）· 八尾站截至 8 时近 6 小时实测（4 小时有值）") "bad rows skipped: '$($x.Air)'"
    # Data ending at midnight (hour-ending 24 of the day before): the day is named.
    $x = Invoke-Station (New-StationCsv (New-Hours '2026-06-21T00:00' 24 '5')) "2026-06-21T01:30:00+09:00"
    Assert-True ($x.Air -match "八尾站截至 06-20 24 时近 6 小时实测$") "midnight data names the day: '$($x.Air)'"
    # No snapshot, station down: a station line already in the brief is kept and still credited to the station.
    $x = Invoke-Station (New-StationCsv $vals)
    Remove-Item -LiteralPath $x.Snap
    $null = Invoke-WithSources $x.Path $stationCfg $x.Snap (New-SourceSeam -YellowSand (& $sand 1 1))
    $t = [IO.File]::ReadAllText($x.Path)
    Assert-True ((Get-AirLine $x.Path) -eq $x.Air -and $t -match "(?m)^- 环境数据来源：空气质量按环境省そらまめ君 八尾站 PM2\.5 实测推算；" -and $t -notmatch "CAMS") "kept station line keeps the station credit: $([regex]::Match($t, '- 环境数据来源：.*').Value)"
    # Station switched the same day, new station down: neither the snapshot nor the old station's line is reused.
    $x = Invoke-Station (New-StationCsv $vals)
    Assert-True ((Get-Content -LiteralPath $x.Snap -Raw | ConvertFrom-Json).locations[0].air_sources -match '"27212010"') "snapshot records the station list"
    $otherCfg = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61; air_sources = @([ordered]@{ type = "soramame"; station = "27203010"; name = "豊中站" }) })
    $r = Invoke-WithSources $x.Path $otherCfg $x.Snap (New-SourceSeam)
    $air = Get-AirLine $x.Path
    Assert-True ($air -notmatch "八尾站" -and $r.Text -match "location changed" -and (Get-Content -LiteralPath $x.Snap -Raw | ConvertFrom-Json).locations[0].air_sources -match '"27203010"') "another station: old line and snapshot not reused: '$air' ($($r.Text))"
    Remove-Item -LiteralPath $x.Snap
    Set-Content -LiteralPath $x.Path -Value ([IO.File]::ReadAllText($x.Path) -replace "(?m)^- 空气质量：.*$", "- 空气质量：$($x.Air)") -NoNewline -Encoding utf8
    $r = Invoke-WithSources $x.Path $otherCfg $x.Snap (New-SourceSeam)
    Assert-True ((Get-AirLine $x.Path) -notmatch "八尾站" -and $r.Text -match "older air line in the brief not kept") "no snapshot: a line naming another station is not kept: '$(Get-AirLine $x.Path)'"
    # Only the station code changes, the name stays 八尾站: today's snapshot names the old code, so the old line is not kept.
    $x = Invoke-Station (New-StationCsv $vals)
    $sameName = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61; air_sources = @([ordered]@{ type = "soramame"; station = "27203010"; name = "八尾站" }); dust_sources = @([ordered]@{ type = "tenki_yellow_sand"; url = "https://tenki.jp/yellow-sand/6/30/" }) })
    $r = Invoke-WithSources $x.Path $sameName $x.Snap (New-SourceSeam)
    Assert-True ((Get-AirLine $x.Path) -notmatch "实测" -and $r.Text -match "older air line in the brief not kept") "new code, same name: the old station's line is not kept: '$(Get-AirLine $x.Path)' ($($r.Text))"
    # A station that throws (a malformed code reaching the API URL) gives a status line, not a missing line.
    $p = New-Brief ("s25e-" + [guid]::NewGuid().ToString("N")) $one; $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
    $badCode = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61; air_sources = @([ordered]@{ type = "soramame"; station = "1"; name = "坏站" }) })
    $r = Invoke-WithSources $p $badCode $snap (New-SourceSeam)
    Assert-True ((Get-AirLine $p) -eq "暂不可用") "station error: 暂不可用: '$(Get-AirLine $p)' ($($r.Text))"

    Write-Output "[25b] yellow sand: kept when it cannot be fetched, never from another page; the page is part of the snapshot key"
    function Get-SandLine([string]$Path) { return [regex]::Match([IO.File]::ReadAllText($Path), "(?m)^- 黄砂：(.*)$").Groups[1].Value.TrimEnd("`r") }
    $x = Invoke-Station (New-StationCsv $vals)
    $null = Invoke-WithSources $x.Path $stationCfg ($x.Snap + ".none") (New-SourceSeam -Soramame (New-StationCsv $vals) -YellowSand (& $sand 3 1))
    $sandLine = Get-SandLine $x.Path
    Assert-True ($sandLine -eq "今天较多（tenki.jp 黄砂预报）") "a 黄砂 line to start from: '$sandLine'"
    Remove-Item -LiteralPath $x.Snap
    $r = Invoke-WithSources $x.Path $stationCfg $x.Snap (New-SourceSeam -Soramame (New-StationCsv $vals))
    Assert-True ((Get-SandLine $x.Path) -eq $sandLine -and $r.Text -match "kept from brief: [^;]*黄砂") "page down, no snapshot: the 黄砂 line is kept: $($r.Text)"
    Remove-Item -LiteralPath $x.Snap
    $r = Invoke-Extras $x.Path "2026-06-21" $stationCfg $x.Snap
    Assert-True ((Get-SandLine $x.Path) -eq $sandLine) "offline: the 黄砂 line is kept: $($r.Text)"
    # Today's snapshot recorded this page; with another page configured the snapshot is not reused and the old line is not kept.
    $otherSand = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61; air_sources = @([ordered]@{ type = "soramame"; station = "27212010"; name = "八尾站" }); dust_sources = @([ordered]@{ type = "tenki_yellow_sand"; url = "https://tenki.jp/yellow-sand/3/16/" }) })
    $r = Invoke-WithSources $x.Path $otherSand $x.Snap (New-SourceSeam -Soramame (New-StationCsv $vals))
    Assert-True ((Get-SandLine $x.Path) -eq "" -and $r.Text -match "location changed") "another page, that page down: the old 黄砂 line is dropped: $($r.Text)"
    # Page removed from the config: the snapshot is not reused, no 黄砂 line.
    $null = Invoke-WithSources $x.Path $stationCfg $x.Snap (New-SourceSeam -Soramame (New-StationCsv $vals) -YellowSand (& $sand 3 1))
    $noSand = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61; air_sources = @([ordered]@{ type = "soramame"; station = "27212010"; name = "八尾站" }) })
    $r = Invoke-WithSources $x.Path $noSand $x.Snap (New-SourceSeam -Soramame (New-StationCsv $vals))
    Assert-True ((Get-SandLine $x.Path) -eq "" -and $r.Text -match "location changed") "page removed: no 黄砂 line from the snapshot: $($r.Text)"

    Write-Output "[25c] air_sources / dust_sources: tried in order, snapshot keyed on the whole lists"
    # Per-address seam bodies: <type>@<url path as _>.body.
    function Add-SeamBody([string]$Seam, [string]$Name, [string]$Body) { [IO.File]::WriteAllText((Join-Path $Seam "$Name.body"), $Body, $utf8NoBom) }
    $twoStations = @([ordered]@{ type = "soramame"; station = "27203010"; name = "豊中站" }, [ordered]@{ type = "soramame"; station = "27212010"; name = "八尾站" })
    $twoPages = @([ordered]@{ type = "tenki_yellow_sand"; url = "https://tenki.jp/yellow-sand/3/16/" }, [ordered]@{ type = "tenki_yellow_sand"; url = "https://tenki.jp/yellow-sand/6/30/" })
    $multiCfg = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61; air_sources = $twoStations; dust_sources = $twoPages })
    # First station down, second answers: the second station's line.
    $p = New-Brief ("s25c-" + [guid]::NewGuid().ToString("N")) $one; $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
    $src = New-SourceSeam
    Add-SeamBody $src "soramame@data_sokutei_NoudoTime_27212010_7day_csv" (New-StationCsv $vals)
    Add-SeamBody $src "tenki_yellow_sand@yellow_sand_6_30" (& $sand 3 1)
    $r = Invoke-WithSources $p $multiCfg $snap $src
    $e = (Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json).locations[0]
    Assert-True ((Get-AirLine $p) -match "· 八尾站截至 8 时近 6 小时实测$" -and $e.detail.air.station -eq "27212010") "first station down, second used: '$(Get-AirLine $p)'"
    # First page down (request failed), second read: the second page's line.
    Assert-True ((Get-SandLine $p) -eq "今天较多（tenki.jp 黄砂预报）" -and $e.detail.yellow_sand.url -eq "https://tenki.jp/yellow-sand/6/30/") "first page down, second used: '$(Get-SandLine $p)'"
    $log = @(Get-Content -LiteralPath (Join-Path $src 'requests.log'))
    Assert-True (@($log -match "NoudoTime/27203010/").Count -ge 1 -and @($log -match "yellow-sand/3/16/").Count -eq 1) "both first sources were tried: $($log -join ' | ')"
    # Every station down: a status line, never the CAMS model line.
    $p = New-Brief ("s25c-" + [guid]::NewGuid().ToString("N")) $one; $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
    $r = Invoke-WithSources $p $multiCfg $snap (New-SourceSeam)
    $t = [IO.File]::ReadAllText($p)
    Assert-True ((Get-AirLine $p) -eq "暂不可用" -and $t -notmatch "CAMS" -and $r.Text -match "27203010 .*\| 27212010 ") "all stations down: status line, no model: '$(Get-AirLine $p)' ($($r.Text))"
    # First page read with low levels: a success, no line, the second page is not asked.
    $p = New-Brief ("s25c-" + [guid]::NewGuid().ToString("N")) $one; $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
    $src = New-SourceSeam -Soramame (New-StationCsv $vals)
    Add-SeamBody $src "tenki_yellow_sand@yellow_sand_3_16" (& $sand 1 1)
    Add-SeamBody $src "tenki_yellow_sand@yellow_sand_6_30" (& $sand 4 4)
    $null = Invoke-WithSources $p $multiCfg $snap $src
    $log = @(Get-Content -LiteralPath (Join-Path $src 'requests.log'))
    Assert-True ((Get-SandLine $p) -eq "" -and -not [bool]($log -match "yellow-sand/6/30/")) "low levels on the first page end the list: '$(Get-SandLine $p)'"
    # Empty lists: the CAMS line and no 黄砂 line.
    $p = New-Brief ("s25c-" + [guid]::NewGuid().ToString("N")) $one
    $null = Invoke-WithSources $p (New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61; air_sources = @(); dust_sources = @() })) '' (New-SourceSeam -Soramame (New-StationCsv $vals) -YellowSand (& $sand 4 4))
    $t = [IO.File]::ReadAllText($p)
    Assert-True ((Get-AirLine $p) -match "美标 AQI 42（白天预测最高）$" -and $t -notmatch "- 黄砂：" -and $t -match "CAMS") "empty lists: model air line, no 黄砂: '$(Get-AirLine $p)'"
    # Snapshot reuse: the same lists reuse it; a new station code, a swapped order or another page each recompute.
    $base = [ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61; air_sources = $twoStations; dust_sources = $twoPages }
    $p = New-Brief ("s25c-" + [guid]::NewGuid().ToString("N")) $one; $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
    $null = Invoke-WithSources $p (New-Config @($base)) $snap (New-SourceSeam -Soramame (New-StationCsv $vals) -YellowSand (& $sand 1 1))
    $r = Invoke-WithSources $p (New-Config @($base)) $snap (New-SourceSeam)
    Assert-True ($r.Text -notmatch "location changed" -and (Get-AirLine $p) -match "实测") "same lists: snapshot reused ($($r.Text))"
    $variants = [ordered]@{
        'station code' = @([ordered]@{ type = "soramame"; station = "27203010"; name = "豊中站" }, [ordered]@{ type = "soramame"; station = "27212011"; name = "八尾站" })
        'order'        = @($twoStations[1], $twoStations[0])
    }
    foreach ($v in $variants.GetEnumerator()) {
        $c = [ordered]@{}; foreach ($k in $base.Keys) { $c[$k] = $base[$k] }; $c.air_sources = $v.Value
        $null = Invoke-WithSources $p (New-Config @($base)) $snap (New-SourceSeam -Soramame (New-StationCsv $vals) -YellowSand (& $sand 1 1))
        $r = Invoke-WithSources $p (New-Config @($c)) $snap (New-SourceSeam)
        Assert-True ($r.Text -match "location changed") "$($v.Key) changed: snapshot not reused ($($r.Text))"
    }
    $c = [ordered]@{}; foreach ($k in $base.Keys) { $c[$k] = $base[$k] }; $c.dust_sources = @($twoPages[0], [ordered]@{ type = "tenki_yellow_sand"; url = "https://tenki.jp/yellow-sand/6/29/" })
    $null = Invoke-WithSources $p (New-Config @($base)) $snap (New-SourceSeam -Soramame (New-StationCsv $vals) -YellowSand (& $sand 1 1))
    $r = Invoke-WithSources $p (New-Config @($c)) $snap (New-SourceSeam)
    Assert-True ($r.Text -match "location changed") "yellow-sand page changed: snapshot not reused ($($r.Text))"

    Write-Output "[25d] Test-AirDustSource: the settings window's four judgements"
    $tad = {
        param([string]$Seam, $Src, [string]$Now = "2026-06-21T08:20:00+09:00")
        $env:DAILY_BRIEF_TEST_WEATHER_SOURCES = $Seam; $env:DAILY_BRIEF_TEST_NOW = $Now
        try { return (& pwsh -NoProfile -Command "`$ErrorActionPreference='Stop'; . '$repoRoot/scripts/lib/air-dust-sources.ps1'; Test-AirDustSource (ConvertFrom-Json '$(($Src | ConvertTo-Json -Compress))') '2026-06-21' | ConvertTo-Json -Depth 6 -Compress" | ConvertFrom-Json) }
        finally { $env:DAILY_BRIEF_TEST_WEATHER_SOURCES = $null; $env:DAILY_BRIEF_TEST_NOW = $null }
    }
    $st = [ordered]@{ type = "soramame"; station = "27212010"; name = "八尾站" }
    $a = & $tad (New-SourceSeam -Soramame (New-StationCsv $vals)) $st
    Assert-True ($a.state -eq "ok" -and $a.request -eq "ok" -and $a.data_time -eq "2026-06-21T08:00" -and $a.data.line -match "八尾站截至 8 时") "station ok: $($a | ConvertTo-Json -Compress -Depth 4)"
    $a = & $tad (New-SourceSeam) $st
    Assert-True ($a.state -eq "unconfirmed" -and $a.request -eq "fail") "station down: unconfirmed: $($a.state)/$($a.request)"
    $a = & $tad (New-SourceSeam -Soramame (New-StationCsv $old)) $st
    Assert-True ($a.state -eq "unconfirmed" -and $a.timely -eq "stale" -and $a.detail -match "数据过旧") "station data too old: not shown as usable (unconfirmed/stale, reason kept): $($a.state)/$($a.timely) $($a.detail)"
    $a = & $tad (New-SourceSeam -Soramame (New-StationCsv $few)) $st
    Assert-True ($a.state -eq "unconfirmed" -and $a.valid -eq "fail" -and $a.detail -match "数据不足") "station with too few hours: unconfirmed, reason kept: $($a.state)/$($a.valid) $($a.detail)"
    $a = & $tad (New-SourceSeam) ([ordered]@{ type = "soramame"; station = "1" })
    Assert-True ($a.state -eq "failed" -and $a.request -eq "skip") "bad station code: failed before any request: $($a.state)/$($a.request)"
    $ysSrc = [ordered]@{ type = "tenki_yellow_sand"; url = "https://tenki.jp/yellow-sand/6/30/" }
    $a = & $tad (New-SourceSeam -YellowSand (& $sand 1 1)) $ysSrc
    Assert-True ($a.state -eq "ok" -and $null -eq $a.data.line -and $a.data.detail.today -eq 1) "yellow sand low levels: ok without a line: $($a | ConvertTo-Json -Compress -Depth 4)"
    $a = & $tad (New-SourceSeam -YellowSand "<html>no table</html>") $ysSrc
    Assert-True ($a.state -eq "failed" -and $a.parse -eq "fail") "yellow sand page changed: failed/parse: $($a.state)/$($a.parse)"
    $a = & $tad (New-SourceSeam) $ysSrc
    Assert-True ($a.state -eq "unconfirmed" -and $a.request -eq "fail") "yellow sand down: unconfirmed: $($a.state)/$($a.request)"

    Write-Output "[26] section heading: 今日户外环境 with the season's icon"
    $spring = "`u{1F337}"; $summer = "`u{1F33B}"; $autumn = "`u{1F341}"; $winter = "`u{2603}`u{FE0F}"
    $osakaOnly = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 })
    $sydney = New-Config @([ordered]@{ display_area = "大阪·八尾"; latitude = -33.87; longitude = 151.21 })
    foreach ($c in @(@("2026-03-01", $osakaOnly, $spring), @("2026-05-31", $osakaOnly, $spring), @("2026-06-21", $osakaOnly, $summer),
                     @("2026-08-31", $osakaOnly, $summer), @("2026-09-01", $osakaOnly, $autumn), @("2026-11-17", $osakaOnly, $autumn),
                     @("2026-12-01", $osakaOnly, $winter), @("2026-02-28", $osakaOnly, $winter), @("2026-01-15", $sydney, $summer),
                     @("2026-07-15", $sydney, $winter))) {
        $p = New-Brief "season-$($c[0])"
        $null = Invoke-Extras $p $c[0] $c[1]
        $t = [IO.File]::ReadAllText($p)
        $heads = @([regex]::Matches($t, "(?m)^## .*$") | ForEach-Object { $_.Value.TrimEnd("`r") })
        Assert-True ($heads[0] -eq "## $($c[2]) 今日户外环境" -and $t -notmatch "今日天气") "$($c[0]): '$($heads[0])'"
        Assert-True ($heads[1] -eq "## 📰 今日要闻") "$($c[0]): other headings untouched"
        $null = Invoke-Extras $p $c[0] $c[1]
        Assert-True ([IO.File]::ReadAllText($p) -eq $t) "$($c[0]): a rerun changes nothing"
    }
    # The template's heading is found too, even when no region matches a location.
    $p = New-Brief "season-plain" ($brief -replace "## ☀️ 今日天气", "## 今日户外环境")
    $r = Invoke-Extras $p "2026-11-17" (New-Config @([ordered]@{ display_area = "别处"; latitude = 34.63; longitude = 135.61 }))
    Assert-True ([IO.File]::ReadAllText($p) -match "(?m)^## $autumn 今日户外环境\r?$") "template heading gets the icon: $($r.Text)"

    Write-Output "[27] 彩虹 line: copied from the morning's weather-fetch.json"
    $rbText = "16–17 时阵雨间有阳光，东北方天空可能见到彩虹"
    function New-RainbowRun([string]$Name, [string]$Status, [string]$FetchDate = "2026-06-21") {
        $dir = Join-Path $tempRoot "rainbow-$Name"; New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $rb = [ordered]@{ status = $Status; windows = @([ordered]@{ from = 16; to = 17; side = "东" }); text = $(if ($Status -eq "possible") { $rbText } else { $null }) }
        $wf = [ordered]@{ schema = "daily-brief/weather-fetch@1"; date = $FetchDate; locations = @([ordered]@{ display_area = "大阪·八尾"; rainbow = $rb }) }
        [IO.File]::WriteAllText((Join-Path $dir "weather-fetch.json"), ($wf | ConvertTo-Json -Depth 6), $utf8NoBom)
        $p = New-Brief "rainbow-$Name"
        $r = Invoke-Extras $p "2026-06-21" $osakaOnly (Join-Path $dir "weather-extras.json")
        return [pscustomobject]@{ Path = $p; Dir = $dir; Text = [IO.File]::ReadAllText($p); Report = $r.Text }
    }
    $x = New-RainbowRun "possible" "possible"
    Assert-True ($x.Text -match "(?m)^- 湿度：[^\n]*\r?\n- 彩虹：16–17 时阵雨间有阳光，东北方天空可能见到彩虹\r?\n- 环境数据来源：Open-Meteo 模型预报（彩虹）\r?$") "彩虹 line after the other extras, credited to Open-Meteo: $([regex]::Match($x.Text, '(?s)- 湿度.*?\n\n').Value)"
    Assert-True ($x.Report -match "\+rainbow") "reported: $($x.Report)"
    Remove-Item -LiteralPath (Join-Path $x.Dir "weather-fetch.json")
    $null = Invoke-Extras $x.Path "2026-06-21" $osakaOnly (Join-Path $x.Dir "weather-extras.json")
    Assert-True ([IO.File]::ReadAllText($x.Path) -eq $x.Text) "a rerun from the snapshot keeps the 彩虹 line"
    foreach ($c in @(@("none", "none", "2026-06-21"), @("unavailable", "unavailable", "2026-06-21"), @("otherday", "possible", "2026-06-20"))) {
        $x = New-RainbowRun $c[0] $c[1] $c[2]
        Assert-True ($x.Text -notmatch "彩虹") "$($c[0]): no 彩虹 line"
    }
}
finally {
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) { Write-Output "$($failures.Count) weather-extras assertion(s) failed."; Write-Output "FAIL"; exit 1 }
Write-Output "All weather-extras tests PASS."
Write-Output "PASS"

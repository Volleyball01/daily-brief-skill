param([switch]$KeepTemp)

# scripts/add-weather-extras.ps1: sunrise/sunset and moon phase computed
# locally, inserted into each region of the weather section; idempotent;
# never fails the run. Runs with -Offline, so no network is used.
$ErrorActionPreference = "Stop"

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
    [IO.File]::WriteAllText($p, ([ordered]@{ timezone = $TimeZone; weather = [ordered]@{ locations = $Locations } } | ConvertTo-Json -Depth 5), $utf8NoBom)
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
function New-Seam([switch]$Air, [switch]$Forecast, [object]$Aqi = 42, [string]$Tag = '', [string[]]$Times, [object]$Offset = $null) {
    # A directory standing in for Open-Meteo; a missing file is a network failure.
    # -Aqi: one us_aqi value for every hour, or a list of 24 hourly values ($null allowed).
    # -Offset: utc_offset_seconds of the response (Open-Meteo's one offset for the whole request).
    $d = Join-Path $tempRoot ("seam-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $d | Out-Null
    $hours = 0..23
    if (-not $Times) { $Times = @($hours | ForEach-Object { "2026-06-21T{0:D2}:00" -f $_ }) }
    $series = { param($v) if ($v -is [array]) { , $v } else { , @($hours | ForEach-Object { $v }) } }
    if ($Air) {
        $body = [ordered]@{ hourly = [ordered]@{ time = $Times; us_aqi = (& $series $Aqi); uv_index = @($hours | ForEach-Object { if ($_ -eq 12) { 5.2 } else { 1 } }) } }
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
    Assert-True ($t6 -match "(?m)^- 紫外线：中等 · 5$" -and $t6 -match "(?m)^- 湿度：52–82%$") "UV peak and 06–21 h humidity"
    Assert-True ($t6 -match "(?m)^- 湿度：[^\n]*\r?\n- 环境数据来源：Open-Meteo 模型预报（空气质量、紫外线、湿度）；空气质量为 Copernicus CAMS 模型预报的美标 AQI，非监测站实测$") "Open-Meteo source line follows the extras, naming CAMS and US AQI"
    Assert-True ($t6 -match "- 来源：\[tenki\.jp[^\n]*\r?\n- 日出日落：") "the region's own source line stays before the extras"
    Assert-True ((Get-Requests $seam).Count -eq 2) "two requests on the first run: $((Get-Requests $seam) -join ', ')"
    $s = Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json
    $e = $s.locations[0]
    Assert-True ($s.date -eq "2026-06-21" -and $s.timezone -eq "Asia/Tokyo" -and $e.display_area -eq "大阪·八尾" -and [double]$e.latitude -eq 34.63) "snapshot records date, time zone, place and coordinates"
    Assert-True ($e.detail.air.index -eq "us_aqi" -and $e.detail.air.max -eq 42 -and $e.detail.air.grade -eq "良好" -and $e.detail.air.hours -eq 16 -and $e.detail.air.of -eq 16 -and $e.detail.air.window -eq "06:00-21:00" -and $s.schema_version -eq 4) "snapshot keeps the US AQI detail"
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
    Assert-True ($req.Count -eq 6 -and ($req[4..5] -join ' ') -match "32\.1_118\.9" -and $r.Text -match "杭州·西兴 .*location changed" -and $r.Text -match "大阪·八尾 .*from snapshot") "only the moved region is fetched again: $($req -join ', ') / $($r.Text)"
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
    [IO.File]::WriteAllText($runtimeFile, ([ordered]@{ schema_version = 1; machine_id = "weather-extras-test"; data_root = $data; tools = [ordered]@{ email_command = $mailTool } } | ConvertTo-Json -Depth 4), $utf8NoBom)
    $cfg = Get-Content -LiteralPath (Join-Path $repoRoot "config/daily-brief.config.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    $cfg.timezone = "Asia/Tokyo"; $cfg.validator_timezone_id = "Asia/Tokyo"
    $cfg.weather.locations = @([pscustomobject]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 })
    $cfg.news.count_min = 1; $cfg.deep_reading.enabled = $false; $cfg.send_if_ready.enabled = $true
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
        Assert-True ((Get-Content -LiteralPath $mailLog -Raw) -match "--markdown\|--theme\|daily-brief") "the mail tool still gets the daily-brief layout arguments"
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
        Assert-True ([IO.File]::ReadAllText($fbrief) -match "美标 AQI 42" -and [IO.File]::ReadAllText($fbrief) -notmatch "颗粒物估算" -and (Get-Content -LiteralPath $snapFile -Raw | ConvertFrom-Json).schema_version -eq 4) "Check rebuilds with US AQI: $(($out | Select-Object -First 1) -join ' ')"
        Assert-True (($out -join ' ') -match "schema 2 superseded by 4") "the rebuild says why"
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
    Assert-True ([string]$m.missing.'空气质量' -match "11/16" -and $m.lines.'紫外线' -eq "中等 · 5" -and $m.lines.'空气质量' -notmatch "AQI") "snapshot records the reason; UV from the same response is kept"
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
    Assert-True ($r.Line -eq "今日暂无数据" -and $m.lines.'紫外线' -eq "中等 · 5") "all times bad: 今日暂无数据, the UV index is kept: $($r.Text)"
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
    Assert-True ($t17 -match "(?m)^- 空气质量：暂不可用\r?$" -and $t17 -match "- 紫外线：中等 · 5" -and $r.Text -match "older air line in the brief not kept") "network down after a schema change: old air value replaced by 暂不可用, UV kept: $($r.Text)"
    Assert-True ($t17 -match "(?m)^- 环境数据来源：Open-Meteo 模型预报（紫外线、湿度）$") "without an air line the source line has no AQI note"
    foreach ($line in @("良 · 颗粒物估算指数 28", "优 · AQI 33")) {
        $p = New-Brief ("s17-" + [guid]::NewGuid().ToString("N")) ($one.Replace("- 来源：[tenki.jp", "- 空气质量：$line`n- 来源：[tenki.jp")); $snap = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
        $null = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam)
        Assert-True ([IO.File]::ReadAllText($p) -match "(?m)^- 空气质量：暂不可用\r?$") "no snapshot, network down: '$line' is not kept"
    }
}
finally {
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) { Write-Output "$($failures.Count) weather-extras assertion(s) failed."; Write-Output "FAIL"; exit 1 }
Write-Output "All weather-extras tests PASS."
Write-Output "PASS"

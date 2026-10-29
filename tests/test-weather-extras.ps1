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
    try { $out = & $pwshPath -NoProfile -File $script @a 2>&1 }
    finally { $env:DAILY_BRIEF_TEST_OPEN_METEO = $null }
    return [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($out -join "`n") }
}
function New-Seam([switch]$Air, [switch]$Forecast, [object]$Pm25 = 50, [object]$Pm10 = 60, [string]$Tag = '', [string[]]$Times) {
    # A directory standing in for Open-Meteo; a missing file is a network failure.
    # -Pm25 / -Pm10: one value for every hour, or a list of 24 hourly values ($null allowed).
    $d = Join-Path $tempRoot ("seam-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $d | Out-Null
    $hours = 0..23
    if (-not $Times) { $Times = @($hours | ForEach-Object { "2026-06-21T{0:D2}:00" -f $_ }) }
    $series = { param($v) if ($v -is [array]) { , $v } else { , @($hours | ForEach-Object { $v }) } }
    if ($Air) {
        $body = [ordered]@{ hourly = [ordered]@{ time = $Times; pm2_5 = (& $series $Pm25); pm10 = (& $series $Pm10); uv_index = @($hours | ForEach-Object { if ($_ -eq 12) { 5.2 } else { 1 } }) } }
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
    Assert-True ($text -notmatch "空气质量：|紫外线：|湿度：") "offline: no air quality / UV / humidity lines"

    Write-Output "[2] idempotent: a second run replaces, never duplicates"
    $null = Invoke-Extras $path "2026-06-21" $config
    $again = [IO.File]::ReadAllText($path)
    Assert-True ($again -eq $text) "second run leaves the file unchanged"
    Assert-True (([regex]::Matches($again, "- 日出日落：")).Count -eq 2) "one 日出日落 line per region"

    Write-Output "[3] the validator still accepts the brief"
    $out = & $pwshPath -NoProfile -File $validator -FilePath $path -ExpectedDate "2026-06-21" 2>&1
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

    Write-Output "[6] first online run: particulate estimate, UV, humidity, source line, snapshot"
    $p = New-Brief "s6.md" $one; $snap = Join-Path $tempRoot "s6\weather-extras.json"; $seam = New-Seam -Air -Forecast
    $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snap $seam
    $t6 = [IO.File]::ReadAllText($p)
    # HJ 633—2026: PM2.5 50 → IAQI 80, PM10 60 → IAQI 57.1 → 58; the larger: 80 (良)
    Assert-True ($t6 -match "(?m)^- 空气质量：良 · 颗粒物估算指数 80$") "air line is a labelled particulate estimate: $([regex]::Match($t6, '- 空气质量：.*').Value)"
    Assert-True ($t6 -notmatch "AQI") "no AQI wording in the brief"
    Assert-True ($t6 -match "(?m)^- 紫外线：中等 · 5$" -and $t6 -match "(?m)^- 湿度：52–82%$") "UV peak and 06–21 h humidity"
    Assert-True ($t6 -match "(?m)^- 湿度：[^\n]*\r?\n- 环境数据来源：Open-Meteo 模型预报（空气质量、紫外线、湿度）$") "Open-Meteo source line follows the extras"
    Assert-True ($t6 -match "- 来源：\[tenki\.jp[^\n]*\r?\n- 日出日落：") "the region's own source line stays before the extras"
    Assert-True ((Get-Requests $seam).Count -eq 2) "two requests on the first run: $((Get-Requests $seam) -join ', ')"
    $s = Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json
    $e = $s.locations[0]
    Assert-True ($s.date -eq "2026-06-21" -and $s.timezone -eq "Asia/Tokyo" -and $e.display_area -eq "大阪·八尾" -and [double]$e.latitude -eq 34.63) "snapshot records date, time zone, place and coordinates"
    Assert-True ($e.detail.air.iaqi_pm2_5 -eq 80 -and $e.detail.air.iaqi_pm10 -eq 58 -and $e.detail.air.index -eq 80 -and $e.detail.air.grade -eq "良" -and $e.detail.air.standard -eq "HJ 633—2026" -and $e.detail.air.pm2_5_hours -eq 24 -and $s.schema_version -eq 2) "snapshot keeps the IAQI breakdown"
    Assert-True ([string]$s.sources.'空气质量' -match "not a full AQI") "snapshot states what the air figure is"
    Assert-True (-not (Get-ChildItem (Split-Path $snap) -Filter "*.tmp-*")) "no temp files left behind"
    $out = & $pwshPath -NoProfile -File $validator -FilePath $p -ExpectedDate "2026-06-21" 2>&1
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
    Assert-True ($t8 -match "- 月相：" -and $t8 -notmatch "空气质量：|紫外线：|湿度：|环境数据来源：") "only local lines, no source line: $($r.Text)"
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
    Assert-True ($t9 -match "- 空气质量：" -and $t9 -match "- 紫外线：" -and $t9 -notmatch "- 湿度：") "air and UV present, humidity missing"
    Assert-True ($t9 -match "(?m)^- 环境数据来源：Open-Meteo 模型预报（空气质量、紫外线）$") "source line names only the items present"

    Write-Output "[10] no snapshot yet, network down, lines already in the brief: kept"
    $p = New-Brief "s10.md" $t6; $snap = Join-Path $tempRoot "s10\weather-extras.json"
    $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam)
    Assert-True ([IO.File]::ReadAllText($p) -eq $t6 -and $r.Text -match "kept from brief: 空气质量,紫外线,湿度") "existing lines survive a failed fetch: $($r.Text)"
    Assert-True (@((Get-Content -LiteralPath $snap -Raw | ConvertFrom-Json).locations[0].kept_from_brief).Count -eq 3) "kept items recorded in the snapshot"

    Write-Output "[11] two regions; a changed location is computed, the other reused"
    $p = New-Brief "s11.md"; $snap = Join-Path $tempRoot "s11\weather-extras.json"
    $two = New-Config @(
        [ordered]@{ display_area = "大阪·八尾"; latitude = 34.63; longitude = 135.61 },
        [ordered]@{ display_area = "杭州·西兴"; latitude = 30.21; longitude = 120.21 })
    $seam = New-Seam -Air -Forecast
    [IO.File]::Copy((Join-Path (New-Seam -Air -Pm25 120 -Pm10 80 -Tag "_30.21_120.21") "air-quality_30.21_120.21.json"), (Join-Path $seam "air-quality_30.21_120.21.json"))
    $null = Invoke-Extras $p "2026-06-21" $two $snap $seam
    $t11 = [IO.File]::ReadAllText($p)
    $hangzhou = [regex]::Match($t11, "(?s)### 杭州·西兴(.*?)## 📰").Groups[1].Value
    # PM2.5 120 → IAQI 157.1 → 158 (中度污染); PM10 80 → 71.4 → 72
    Assert-True ($hangzhou -match "- 空气质量：中度污染 · 颗粒物估算指数 158") "per-location data: $([regex]::Match($hangzhou, '- 空气质量：.*').Value)"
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
        $out = & $pwshPath -NoProfile -File $finalize -Date "2026-06-21" -ConfigPath $briefCfg 2>&1
        $afterCheck = [IO.File]::ReadAllText($fbrief)
        Assert-True ($LASTEXITCODE -eq 0 -and ($out -join ' ') -match "WEATHER_EXTRAS: 大阪·八尾 sun\+moon\+air\+uv\+humidity \(new snapshot\)") "first Check writes extras and the snapshot: $(($out | Select-Object -First 3) -join ' ')"
        Assert-True ($afterCheck -match "- 空气质量：良 · 颗粒物估算指数 80" -and (Test-Path (Join-Path $evid "weather-extras.json"))) "snapshot lives in the evidence directory of the date"
        $out = & $pwshPath -NoProfile -File $finalize -Date "2026-06-21" -ConfigPath $briefCfg 2>&1
        Assert-True ([IO.File]::ReadAllText($fbrief) -eq $afterCheck -and (Get-Requests $seam).Count -eq 2) "second Check: same bytes, no new request"

        # self-check passes; the network is now down for Approve
        $env:DAILY_BRIEF_TEST_OPEN_METEO = (New-Seam)
        $out = & $pwshPath -NoProfile -File $finalize -Date "2026-06-21" -ConfigPath $briefCfg -Mode Approve 2>&1
        Assert-True ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllText($fbrief) -eq $afterCheck) "Approve sends the reviewed brief unchanged: $(($out | Select-Object -Last 5) -join ' ')"
        Assert-True ((Get-Content -LiteralPath $mailLog -Raw) -match "--markdown\|--theme\|daily-brief") "the mail tool still gets the daily-brief layout arguments"
        Assert-True ((Get-Content -LiteralPath (Join-Path $statusDir "2026-06-21.json") -Raw | ConvertFrom-Json).email_sent -eq $true) "status records the send"

        Write-Output "[14] an older snapshot schema: Approve leaves the reviewed brief alone, Check rebuilds"
        $snapFile = Join-Path $evid "weather-extras.json"
        $v1 = (Get-Content -LiteralPath $snapFile -Raw | ConvertFrom-Json); $v1.schema_version = 1
        $v1Text = $v1 | ConvertTo-Json -Depth 8
        [IO.File]::WriteAllText($snapFile, $v1Text, $utf8NoBom)
        $reviewed = $afterCheck.Replace("颗粒物估算指数 80", "颗粒物估算指数 69")  # as an HJ 633—2012 run wrote it
        [IO.File]::WriteAllText($fbrief, $reviewed, $utf8NoBom)
        $seam = New-Seam -Air -Forecast
        $env:DAILY_BRIEF_TEST_OPEN_METEO = $seam
        $out = & $pwshPath -NoProfile -File $finalize -Date "2026-06-21" -ConfigPath $briefCfg -Mode Approve 2>&1
        Assert-True ([IO.File]::ReadAllText($fbrief) -eq $reviewed -and [IO.File]::ReadAllText($snapFile) -eq $v1Text -and (Get-Requests $seam).Count -eq 0) "Approve: brief and snapshot untouched, no request"
        Assert-True (($out -join ' ') -match "WEATHER_EXTRAS: frozen, no current snapshot") "Approve reports that it did not compute: $(($out | Select-Object -First 2) -join ' ')"
        $out = & $pwshPath -NoProfile -File $finalize -Date "2026-06-21" -ConfigPath $briefCfg 2>&1
        Assert-True ([IO.File]::ReadAllText($fbrief) -match "颗粒物估算指数 80" -and (Get-Content -LiteralPath $snapFile -Raw | ConvertFrom-Json).schema_version -eq 2) "Check rebuilds with the current standard: $(($out | Select-Object -First 1) -join ' ')"
        Assert-True (($out -join ' ') -match "schema 1 superseded by 2") "the rebuild says why"
        $checked = [IO.File]::ReadAllText($fbrief)
        $movedCfg = Join-Path $tempRoot "finalize-config-moved.json"
        $cfg.weather.locations = @([pscustomobject]@{ display_area = "大阪·八尾"; latitude = 34.9; longitude = 135.61 })
        [IO.File]::WriteAllText($movedCfg, ($cfg | ConvertTo-Json -Depth 20), $utf8NoBom)
        $before = (Get-Requests $seam).Count
        $out = & $pwshPath -NoProfile -File $finalize -Date "2026-06-21" -ConfigPath $movedCfg -Mode Approve 2>&1
        Assert-True ([IO.File]::ReadAllText($fbrief) -eq $checked -and (Get-Requests $seam).Count -eq $before -and ($out -join ' ') -match "frozen, not in snapshot") "Approve after a location change: region left as reviewed, no request"
    }
    finally {
        $env:DAILY_BRIEF_RUNTIME_CONFIG = $saved.cfg; $env:DAILY_BRIEF_WEATHER_EXTRAS = $saved.mode; $env:DAILY_BRIEF_TEST_OPEN_METEO = $null
    }

    function Get-AirLine([object]$Pm25, [object]$Pm10, [string[]]$Times) {
        # One fresh run with the given hourly PM series; returns the air line (or '') and the run report.
        $p = New-Brief ("air-" + [guid]::NewGuid().ToString("N")) $one
        $snapPath = Join-Path (Split-Path (Split-Path $p)) "weather-extras.json"
        $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snapPath (New-Seam -Air -Pm25 $Pm25 -Pm10 $Pm10 -Times $Times)
        $m = [regex]::Match([IO.File]::ReadAllText($p), "(?m)^- 空气质量：(.*)$")
        return [pscustomobject]@{ Line = $(if ($m.Success) { $m.Groups[1].Value.TrimEnd("`r") } else { '' }); Text = $r.Text; Snapshot = $snapPath }
    }

    Write-Output "[15] HJ 633—2026 breakpoints, grades and rounding"
    $cases = @(
        @(0, 0, "优 · 颗粒物估算指数 1"),          # the index starts at 1
        @(35, 0, "优 · 颗粒物估算指数 50"), @(36, 0, "良 · 颗粒物估算指数 52"),
        @(60, 0, "良 · 颗粒物估算指数 100"),       # 2012 used 75 here
        @(61, 0, "轻度污染 · 颗粒物估算指数 101"),
        @(150, 0, "中度污染 · 颗粒物估算指数 200"), @(151, 0, "重度污染 · 颗粒物估算指数 201"),
        @(250, 0, "重度污染 · 颗粒物估算指数 300"), @(251, 0, "严重污染 · 颗粒物估算指数 301"),
        @(0, 50, "优 · 颗粒物估算指数 50"), @(0, 51, "良 · 颗粒物估算指数 51"),
        @(0, 120, "良 · 颗粒物估算指数 100"),      # 2012 used 150 here
        @(0, 121, "轻度污染 · 颗粒物估算指数 101"),
        @(600, 700, "严重污染 · 颗粒物估算指数 500"),
        @(35.4, 0, "优 · 颗粒物估算指数 50"),      # mean 35.4 → 35
        @(34.5, 0, "优 · 颗粒物估算指数 49"),      # GB/T 8170 half to even: 34.5 → 34
        @(35.5, 0, "良 · 颗粒物估算指数 52")       # 35.5 → 36
    )
    foreach ($c in $cases) {
        $got = (Get-AirLine $c[0] $c[1]).Line
        Assert-True ($got -eq $c[2]) "PM2.5 $($c[0]) / PM10 $($c[1]): expected '$($c[2])', got '$got'"
    }

    Write-Output "[16] completeness: at least 20 valid hours of the day for each pollutant"
    $gaps = { param([int]$n, $fill) , @(0..23 | ForEach-Object { if ($_ -lt $n) { $fill } else { 60 } }) }
    $r = Get-AirLine (& $gaps 4 $null) 0
    Assert-True ($r.Line -eq "良 · 颗粒物估算指数 100") "20 valid hours: estimate from those hours only (gaps are not zeros): '$($r.Line)'"
    $r = Get-AirLine (& $gaps 5 $null) 0
    Assert-True ($r.Line -eq '' -and $r.Text -match "空气质量=insufficient data: PM2\.5 19/24 valid hours \(need 20\)") "19 valid hours: no estimate, reason reported: $($r.Text)"
    $m = (Get-Content -LiteralPath $r.Snapshot -Raw | ConvertFrom-Json).locations[0]
    Assert-True ([string]$m.missing.'空气质量' -match "PM2\.5 19/24" -and $m.lines.'紫外线' -and -not $m.lines.'空气质量') "snapshot records the reason; UV from the same response is kept"
    $r = Get-AirLine (& $gaps 5 -3) 0
    Assert-True ($r.Line -eq '') "negative values are invalid hours"
    $r = Get-AirLine 40 (& $gaps 6 $null)
    Assert-True ($r.Line -eq '' -and $r.Text -match "PM10 18/24") "PM2.5 complete but PM10 short: no partial estimate"
    $r = Get-AirLine 40 40 -Times @(0..23 | ForEach-Object { "2026-06-20T{0:D2}:00" -f $_ })
    Assert-True ($r.Line -eq '' -and $r.Text -match "PM2\.5 0/24") "hours of another date do not count"
    $r = Get-AirLine 40 40 -Times @(0..23 | ForEach-Object { "2026-06-21T{0:D2}:00" -f ($_ % 12) })
    Assert-True ($r.Line -eq '' -and $r.Text -match "PM2\.5 12/24") "repeated hours count once"

    Write-Output "[17] older air line in a brief is not carried into a new snapshot"
    $p = New-Brief "s17.md" ($t6.Replace("颗粒物估算指数 80", "颗粒物估算指数 69")); $snap = Join-Path $tempRoot "s17\weather-extras.json"
    New-Item -ItemType Directory -Path (Split-Path $snap) -Force | Out-Null
    [IO.File]::WriteAllText($snap, ([ordered]@{ schema_version = 1; date = "2026-06-21"; timezone = "Asia/Tokyo"; locations = @() } | ConvertTo-Json), $utf8NoBom)
    $r = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam)
    $t17 = [IO.File]::ReadAllText($p)
    Assert-True ($t17 -notmatch "- 空气质量：" -and $t17 -match "- 紫外线：中等 · 5" -and $r.Text -match "older air line in the brief not kept") "network down after a schema change: air line dropped, UV kept: $($r.Text)"
    $p = New-Brief "s17b.md" ($one.Replace("- 来源：[tenki.jp", "- 空气质量：优 · AQI 33`n- 来源：[tenki.jp")); $snap = Join-Path $tempRoot "s17b\weather-extras.json"
    $null = Invoke-Extras $p "2026-06-21" $osakaOnly $snap (New-Seam)
    Assert-True ([IO.File]::ReadAllText($p) -notmatch "AQI") "the former AQI wording is never kept"
}
finally {
    if (-not $KeepTemp) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) { Write-Output "$($failures.Count) weather-extras assertion(s) failed."; Write-Output "FAIL"; exit 1 }
Write-Output "All weather-extras tests PASS."
Write-Output "PASS"

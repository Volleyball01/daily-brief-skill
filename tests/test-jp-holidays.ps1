param([switch]$KeepTemp)

# scripts/lib/jp-holidays.ps1: Japanese holidays from the rules of the law,
# checked against the Cabinet Office lists, and the 连休 run around a weekend.
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "scripts/lib/jp-holidays.ps1")
$failures = New-Object System.Collections.Generic.List[string]
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { $failures.Add($Message); Write-Output "  FAIL: $Message" } }

# Official lists (内閣府「国民の祝日について」, 2026 and 2027 as published; 2024
# and 2025 from the same office's CSV), holidays and 休日 alike.
$official = @{
    2024 = '01-01 01-08 02-11 02-12 02-23 03-20 04-29 05-03 05-04 05-05 05-06 07-15 08-11 08-12 09-16 09-22 09-23 10-14 11-03 11-04 11-23'
    2025 = '01-01 01-13 02-11 02-23 02-24 03-20 04-29 05-03 05-04 05-05 05-06 07-21 08-11 09-15 09-23 10-13 11-03 11-23 11-24'
    2026 = '01-01 01-12 02-11 02-23 03-20 04-29 05-03 05-04 05-05 05-06 07-20 08-11 09-21 09-22 09-23 10-12 11-03 11-23'
    2027 = '01-01 01-11 02-11 02-23 03-21 03-22 04-29 05-03 05-04 05-05 07-19 08-11 09-20 09-23 10-11 11-03 11-23'
}
foreach ($y in $official.Keys) {
    $got = ((Get-JpHolidays $y).Keys | ForEach-Object { $_.Substring(5) }) -join ' '
    Assert-True ($got -eq $official[$y]) "$y holidays: $got"
}
$h = Get-JpHolidays 2026
Assert-True ($h['2026-09-22'] -eq '国民休息日' -and $h['2026-05-06'] -eq '补休' -and $h['2026-11-23'] -eq '勤劳感谢日') "names: $($h['2026-09-22']) $($h['2026-05-06']) $($h['2026-11-23'])"
# Equinox formula: published days (NAOJ) for the years ahead.
Assert-True ((Get-JpHolidays 2028).Contains('2028-03-20') -and (Get-JpHolidays 2028).Contains('2028-09-22')) "2028 equinoxes"
Assert-True ((Get-JpHolidays 2030).Contains('2030-03-20') -and (Get-JpHolidays 2030).Contains('2030-09-23')) "2030 equinoxes"
$threw = $false; try { Get-JpHolidays 2021 | Out-Null } catch { $threw = $true }
Assert-True $threw "years before 2022 are refused (2020/2021 holidays were moved by a special law)"

# 连休 around a weekend.
function Get-Run([string]$Sat) { $r = Get-JpLongWeekend ([datetime]$Sat); return "$($r.Start.ToString('MM-dd'))..$($r.End.ToString('MM-dd')) $($r.Days) $(@($r.Holidays | ForEach-Object { $_.Name }) -join ',')" }
Assert-True ((Get-Run '2026-11-14') -eq '11-14..11-15 2 ') "plain weekend: $(Get-Run '2026-11-14')"
Assert-True ((Get-Run '2026-11-21') -eq '11-21..11-23 3 勤劳感谢日') "Monday holiday: $(Get-Run '2026-11-21')"
Assert-True ((Get-Run '2026-10-31') -eq '10-31..11-01 2 ') "Tuesday holiday is not joined: $(Get-Run '2026-10-31')"
Assert-True ((Get-Run '2026-05-02') -eq '05-02..05-06 5 绿之日,儿童节,补休') "Golden Week: $(Get-Run '2026-05-02')"
Assert-True ((Get-Run '2026-09-19') -eq '09-19..09-23 5 敬老之日,国民休息日,秋分日') "Silver Week: $(Get-Run '2026-09-19')"
Assert-True ((Get-Run '2027-01-02') -eq '12-29..01-03 6 年末年始,年末年始,年末年始,元日') "year end: $(Get-Run '2027-01-02')"
Assert-True ((Get-Run '2026-12-26') -eq '12-26..12-27 2 ') "the weekend before 12/29 is plain: $(Get-Run '2026-12-26')"
Assert-True ((Get-Run '2027-03-20') -eq '03-20..03-22 3 补休') "holiday on Sunday gives Monday off: $(Get-Run '2027-03-20')"
Assert-True ((Get-Run '2026-07-18') -eq '07-18..07-20 3 海之日') "Happy Monday: $(Get-Run '2026-07-18')"

# Every Saturday 2026-2035 gives a run that contains the weekend.
for ($d = [datetime]'2026-01-03'; $d.Year -le 2035; $d = $d.AddDays(7)) {
    $r = Get-JpLongWeekend $d
    if (-not ($r.Start -le $d -and $r.End -ge $d.AddDays(1) -and $r.Days -ge 2 -and $r.Days -le 10)) { Assert-True $false "run of $($d.ToString('yyyy-MM-dd')): $($r.Days)"; break }
}

if ($failures.Count -gt 0) { Write-Output "$($failures.Count) jp-holidays assertion(s) failed."; Write-Output "FAIL"; exit 1 }
Write-Output "All jp-holidays tests PASS."
Write-Output "PASS"

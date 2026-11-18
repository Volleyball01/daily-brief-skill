# Japanese national holidays computed from the rules of the 祝日法 (国民の祝日に関する法律),
# so no yearly data file is needed. Dot-source this file.
#
# Rules (law as in force since 2022; years 2022-2099 are supported):
#   fixed dates; 成人の日 / 海の日 / 敬老の日 / スポーツの日 on the 2nd / 3rd / 3rd /
#   2nd Monday of Jan / Jul / Sep / Oct; 春分の日 and 秋分の日 from the usual
#   approximation of the equinox days (exact for 1980-2099);
#   振替休日: a holiday on a Sunday makes the next non-holiday day a holiday;
#   国民の休日: a non-holiday weekday between two holidays is a holiday.
# 年末年始 (12/29-1/3) is not a legal holiday but is a day off for government
# offices and most companies; Test-JpDayOff counts it, Get-JpHolidays does not.
#
# When the law changes (a new holiday, a one-off move such as 2020/2021),
# add the dates to $script:JpHolidayOverrides: name = $null removes a date.
# The official list for checking is published by the Cabinet Office:
# https://www8.cao.go.jp/chosei/shukujitsu/gaiyou.html (next year each February).

$script:JpHolidayOverrides = @{
    # 'yyyy-MM-dd' = '名称'   (or $null to remove a rule-made date)
}

function Get-JpNthMonday([int]$Year, [int]$Month, [int]$N) {
    $d = [datetime]::new($Year, $Month, 1)
    $offset = ((1 - [int]$d.DayOfWeek) + 7) % 7
    return $d.AddDays($offset + 7 * ($N - 1))
}

function Get-JpHolidays {
    <# Ordered map 'yyyy-MM-dd' -> Chinese name of every holiday of the year (legal holidays, 补休, 国民休息日). #>
    param([Parameter(Mandatory = $true)][int]$Year)
    if ($Year -lt 2022 -or $Year -gt 2099) { throw "只支持 2022–2099 年的日本祝日（$Year）。" }
    $y = $Year - 1980
    $spring = [Math]::Floor(20.8431 + 0.242194 * $y - [Math]::Floor($y / 4))
    $autumn = [Math]::Floor(23.2488 + 0.242194 * $y - [Math]::Floor($y / 4))
    $days = @{}
    $add = { param($m, $d, $name) $days[[datetime]::new($Year, $m, $d).ToString('yyyy-MM-dd')] = $name }
    & $add 1 1 '元日'
    $days[(Get-JpNthMonday $Year 1 2).ToString('yyyy-MM-dd')] = '成人之日'
    & $add 2 11 '建国纪念日'
    & $add 2 23 '天皇诞生日'
    & $add 3 $spring '春分日'
    & $add 4 29 '昭和之日'
    & $add 5 3 '宪法纪念日'
    & $add 5 4 '绿之日'
    & $add 5 5 '儿童节'
    $days[(Get-JpNthMonday $Year 7 3).ToString('yyyy-MM-dd')] = '海之日'
    & $add 8 11 '山之日'
    $days[(Get-JpNthMonday $Year 9 3).ToString('yyyy-MM-dd')] = '敬老之日'
    & $add 9 $autumn '秋分日'
    $days[(Get-JpNthMonday $Year 10 2).ToString('yyyy-MM-dd')] = '体育之日'
    & $add 11 3 '文化之日'
    & $add 11 23 '勤劳感谢日'
    foreach ($k in @($script:JpHolidayOverrides.Keys | Where-Object { $_.StartsWith("$Year-") })) {
        if ($null -eq $script:JpHolidayOverrides[$k]) { $days.Remove($k) } else { $days[$k] = $script:JpHolidayOverrides[$k] }
    }
    # 国民の休日: a weekday (not Sunday) whose day before and after are legal holidays.
    $legal = @($days.Keys)
    $start = [datetime]::new($Year, 1, 2)
    for ($d = $start; $d.Year -eq $Year -and $d.Month -le 12 -and $d -lt [datetime]::new($Year, 12, 31); $d = $d.AddDays(1)) {
        $k = $d.ToString('yyyy-MM-dd')
        if ($days.ContainsKey($k) -or $d.DayOfWeek -eq [DayOfWeek]::Sunday) { continue }
        if ($legal -contains $d.AddDays(-1).ToString('yyyy-MM-dd') -and $legal -contains $d.AddDays(1).ToString('yyyy-MM-dd')) { $days[$k] = '国民休息日' }
    }
    # 振替休日: a legal holiday on a Sunday -> the next day that is not a holiday.
    foreach ($k in @($legal | Sort-Object)) {
        $d = [datetime]::ParseExact($k, 'yyyy-MM-dd', $null)
        if ($d.DayOfWeek -ne [DayOfWeek]::Sunday) { continue }
        $n = $d.AddDays(1)
        while ($days.ContainsKey($n.ToString('yyyy-MM-dd'))) { $n = $n.AddDays(1) }
        if ($n.Year -eq $Year) { $days[$n.ToString('yyyy-MM-dd')] = '补休' }
    }
    $out = [ordered]@{}
    foreach ($k in @($days.Keys | Sort-Object)) { $out[$k] = $days[$k] }
    return $out
}

function Test-JpYearEnd([datetime]$Day) { return ($Day.Month -eq 12 -and $Day.Day -ge 29) -or ($Day.Month -eq 1 -and $Day.Day -le 3) }

function Test-JpDayOff {
    <# Saturday, Sunday, a holiday of Get-JpHolidays, or 年末年始 (12/29-1/3). #>
    param([Parameter(Mandatory = $true)][datetime]$Day)
    if ($Day.DayOfWeek -in [DayOfWeek]::Saturday, [DayOfWeek]::Sunday) { return $true }
    if (Test-JpYearEnd $Day) { return $true }
    return (Get-JpHolidays $Day.Year).Contains($Day.ToString('yyyy-MM-dd'))
}

function Get-JpLongWeekend {
    <#
      The run of consecutive days off around the weekend of $Saturday:
      @{ Start; End; Days; Holidays = @(@{ Date; Name }) } where Holidays lists
      the weekdays off in the run (legal holidays, 补休, 国民休息日, 年末年始).
    #>
    param([Parameter(Mandatory = $true)][datetime]$Saturday)
    $sat = $Saturday.Date
    if ($sat.DayOfWeek -ne [DayOfWeek]::Saturday) { throw "Get-JpLongWeekend 需要星期六（$($sat.ToString('yyyy-MM-dd'))）。" }
    $start = $sat; $end = $sat.AddDays(1)
    while (Test-JpDayOff $start.AddDays(-1)) { $start = $start.AddDays(-1) }
    while (Test-JpDayOff $end.AddDays(1)) { $end = $end.AddDays(1) }
    $hol = @()
    for ($d = $start; $d -le $end; $d = $d.AddDays(1)) {
        if ($d.DayOfWeek -in [DayOfWeek]::Saturday, [DayOfWeek]::Sunday) { continue }
        $names = Get-JpHolidays $d.Year
        $k = $d.ToString('yyyy-MM-dd')
        $name = if ($names.Contains($k)) { $names[$k] } elseif (Test-JpYearEnd $d) { '年末年始' } else { $null }
        if ($name) { $hol += @{ Date = $d; Name = $name } }
    }
    return @{ Start = $start; End = $end; Days = [int]($end - $start).TotalDays + 1; Holidays = $hol }
}

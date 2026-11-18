# The 24 solar terms (二十四节气) of any year, computed: a term begins when the
# Sun's apparent ecliptic longitude reaches a multiple of 15° (小寒 285°, 大寒
# 300°, … 冬至 270°); its day is the local calendar day of that instant.
# Dot-source this file.
#
# Sun position: Earth's heliocentric longitude from the abridged VSOP87 series
# (J. Meeus, Astronomical Algorithms, 2nd ed., table 32.A, about 1" over
# centuries), + 180°, the FK5 correction, nutation in longitude (ch. 22, 0.5")
# and aberration. An error of 1" is about 25 seconds of time, so a computed
# day can only differ from the published one when the instant falls within a
# minute or so of local midnight. ΔT (TT - UT) from the Espenak–Meeus
# polynomials, valid from 2005 on, hence the 2005–2200 range. Checked against the 国立天文台 tables (tests/test-seasonal-line.ps1).

$script:SolarTermNames = @('小寒', '大寒', '立春', '雨水', '启蛰', '春分', '清明', '谷雨', '立夏', '小满', '芒种', '夏至',
    '小暑', '大暑', '立秋', '处暑', '白露', '秋分', '寒露', '霜降', '立冬', '小雪', '大雪', '冬至')

# Earth heliocentric longitude, VSOP87 abridged: rows of A, B, C (A·cos(B + C·τ)), units 1e-8 rad.
$script:Vsop87L = @(
    @(@(175347046, 0, 0), @(3341656, 4.6692568, 6283.07585), @(34894, 4.6261, 12566.1517), @(3497, 2.7441, 5753.3849),
      @(3418, 2.8289, 3.5231), @(3136, 3.6277, 77713.7715), @(2676, 4.4181, 7860.4194), @(2343, 6.1352, 3930.2097),
      @(1324, 0.7425, 11506.7698), @(1273, 2.0371, 529.691), @(1199, 1.1096, 1577.3435), @(990, 5.233, 5884.927),
      @(902, 2.045, 26.298), @(857, 3.508, 398.149), @(780, 1.179, 5223.694), @(753, 2.533, 5507.553),
      @(505, 4.583, 18849.228), @(492, 4.205, 775.523), @(357, 2.92, 0.067), @(317, 5.849, 11790.629),
      @(284, 1.899, 796.298), @(271, 0.315, 10977.079), @(243, 0.345, 5486.778), @(206, 4.806, 2544.314),
      @(205, 1.869, 5573.143), @(202, 2.458, 6069.777), @(156, 0.833, 213.299), @(132, 3.411, 2942.463),
      @(126, 1.083, 20.775), @(115, 0.645, 0.98), @(103, 0.636, 4694.003), @(102, 0.976, 15720.839),
      @(102, 4.267, 7.114), @(99, 6.21, 2146.17), @(98, 0.68, 155.42), @(86, 5.98, 161000.69),
      @(85, 1.3, 6275.96), @(85, 3.67, 71430.7), @(80, 1.81, 17260.15), @(79, 3.04, 12036.46),
      @(75, 1.76, 5088.63), @(74, 3.5, 3154.69), @(74, 4.68, 801.82), @(70, 0.83, 9437.76),
      @(62, 3.98, 8827.39), @(61, 1.82, 7084.9), @(57, 2.78, 6286.6), @(56, 4.39, 14143.5),
      @(56, 3.47, 6279.55), @(52, 0.19, 12139.55), @(52, 1.33, 1748.02), @(51, 0.28, 5856.48),
      @(49, 0.49, 1194.45), @(41, 5.37, 8429.24), @(41, 2.4, 19651.05), @(39, 6.17, 10447.39),
      @(37, 6.04, 10213.29), @(37, 2.57, 1059.38), @(36, 1.71, 2352.87), @(36, 1.78, 6812.77),
      @(33, 0.59, 17789.85), @(30, 0.44, 83996.85), @(30, 2.74, 1349.87), @(25, 3.16, 4690.48)),
    @(@(628331966747, 0, 0), @(206059, 2.678235, 6283.07585), @(4303, 2.6351, 12566.1517), @(425, 1.59, 3.523),
      @(119, 5.796, 26.298), @(109, 2.966, 1577.344), @(93, 2.59, 18849.23), @(72, 1.14, 529.69),
      @(68, 1.87, 398.15), @(67, 4.41, 5507.55), @(59, 2.89, 5223.69), @(56, 2.17, 155.42),
      @(45, 0.4, 796.3), @(36, 0.47, 775.52), @(29, 2.65, 7.11), @(21, 5.34, 0.98),
      @(19, 1.85, 5486.78), @(19, 4.97, 213.3), @(17, 2.99, 6275.96), @(16, 0.03, 2544.31),
      @(16, 1.43, 2146.17), @(15, 1.21, 10977.08), @(12, 2.83, 1748.02), @(12, 3.26, 5088.63),
      @(12, 5.27, 1194.45), @(12, 2.08, 4694.0), @(11, 0.77, 553.57), @(10, 1.3, 6286.6),
      @(10, 4.24, 1349.87), @(9, 2.7, 242.73), @(9, 5.64, 951.72), @(8, 5.3, 2352.87),
      @(6, 2.65, 9437.76), @(6, 4.67, 4690.48)),
    @(@(52919, 0, 0), @(8720, 1.0721, 6283.0758), @(309, 0.867, 12566.152), @(27, 0.05, 3.52),
      @(16, 5.19, 26.3), @(16, 3.68, 155.42), @(10, 0.76, 18849.23), @(9, 2.06, 77713.77),
      @(7, 0.83, 775.52), @(5, 4.66, 1577.34), @(4, 1.03, 7.11), @(4, 3.44, 5573.14),
      @(3, 5.14, 796.3), @(3, 6.05, 5507.55), @(3, 1.19, 242.73), @(3, 6.12, 529.69),
      @(3, 0.31, 398.15), @(3, 2.28, 553.57), @(2, 4.38, 5223.69), @(2, 3.75, 0.98)),
    @(@(289, 5.844, 6283.076), @(35, 0, 0), @(17, 5.49, 12566.15), @(3, 5.2, 155.42),
      @(1, 4.72, 3.52), @(1, 5.3, 18849.23), @(1, 5.97, 242.73)),
    @(@(114, 3.142, 0), @(8, 4.13, 6283.08), @(1, 3.84, 12566.15)),
    @(, @(1, 3.14, 0))
)

function Get-SunApparentLongitude([double]$Jde) {
    # Degrees, 0-360, apparent geocentric longitude of the Sun at JDE (TT).
    $tau = ($Jde - 2451545.0) / 365250.0
    $L = 0.0
    for ($n = 0; $n -lt $script:Vsop87L.Count; $n++) {
        $sum = 0.0
        foreach ($t in $script:Vsop87L[$n]) { $sum += $t[0] * [Math]::Cos($t[1] + $t[2] * $tau) }
        $L += $sum * [Math]::Pow($tau, $n)
    }
    $deg = ($L / 1e8) * 180.0 / [Math]::PI + 180.0
    $T = $tau * 10.0
    # FK5 correction (−0.09033"), nutation in longitude, aberration (−20.4898"/R, R ≈ 1).
    $omega = (125.04452 - 1934.136261 * $T) * [Math]::PI / 180.0
    $ls = (280.4665 + 36000.7698 * $T) * [Math]::PI / 180.0
    $lm = (218.3165 + 481267.8813 * $T) * [Math]::PI / 180.0
    $dpsi = -17.20 * [Math]::Sin($omega) - 1.32 * [Math]::Sin(2 * $ls) - 0.23 * [Math]::Sin(2 * $lm) + 0.21 * [Math]::Sin(2 * $omega)
    $deg += (-0.09033 + $dpsi - 20.4898) / 3600.0
    return (($deg % 360.0) + 360.0) % 360.0
}

function Get-DeltaTSeconds([double]$Year) {
    if ($Year -lt 2050) { $t = $Year - 2000; return 62.92 + 0.32217 * $t + 0.005589 * $t * $t }
    if ($Year -lt 2150) { $u = ($Year - 1820) / 100; return -20 + 32 * $u * $u - 0.5628 * (2150 - $Year) }
    $u = ($Year - 1820) / 100; return -20 + 32 * $u * $u
}

function Get-SolarTermDays {
    <#
      @( @{ Day = [datetime] (local date); Name; Instant = [datetime] UTC } ) for
      the 24 terms of $Year in calendar order, local day at UTC+$UtcOffsetHours.
    #>
    param([Parameter(Mandatory = $true)][int]$Year, [double]$UtcOffsetHours = 9)
    if ($Year -lt 2005 -or $Year -gt 2200) { throw "只计算 2005–2200 年的节气（$Year）。" }
    $epoch = [datetime]::new(2000, 1, 1, 12, 0, 0, [DateTimeKind]::Utc)   # JD 2451545.0
    $march20 = 2451545.0 + ([datetime]::new($Year, 3, 20, 0, 0, 0, [DateTimeKind]::Utc) - $epoch).TotalDays
    $out = @()
    for ($k = 0; $k -lt 24; $k++) {
        $target = (285 + 15 * $k) % 360
        $fromEquinox = if ($target -ge 285) { $target - 360 } else { $target }   # 小寒 −75 … 冬至 +270
        $jde = $march20 + $fromEquinox / 360.0 * 365.2422
        for ($i = 0; $i -lt 50; $i++) {
            $diff = $target - (Get-SunApparentLongitude $jde)
            $diff = (($diff + 540) % 360) - 180
            $step = 58.13 * [Math]::Sin($diff * [Math]::PI / 180.0)
            $jde += $step
            if ([Math]::Abs($step) -lt 1e-7) { break }
        }
        $ut = $epoch.AddDays($jde - 2451545.0).AddSeconds(-(Get-DeltaTSeconds ($Year + 0.5)))
        $out += @{ Day = $ut.AddHours($UtcOffsetHours).Date; Name = $script:SolarTermNames[$k]; Instant = $ut }
    }
    return $out
}

<#
.SYNOPSIS
  Validate daily-brief configs with the same rules the config panel uses.

.DESCRIPTION
  Issue #18. The validation rules live in ONE place:
  scripts/settings/config-rules.json. The settings UI evaluates them in the
  browser (scripts/settings/engine.js) for instant feedback; this script
  evaluates the same rules from the command line, from tests, and as the
  authority the settings server (scripts/settings/settings-server.ps1) runs
  before and after every write.

  Default (workspace) mode validates config/:
    - both canonical configs (daily-brief.config.json, daily-runtime.config.json)
    - every profile snapshot under config/profiles/<id>/
    - profile directories contain exactly the two canonical file names
    - the two canonicals agree on cross_file_paths (profile, timezone, ...)
    - each canonical is byte-identical to its active profile snapshot
    - shared (non-profile) fields are identical across canonical + snapshots

  Single-file mode (-ConfigPath) validates one file against its rule sets.

  Also checks what the browser cannot: validator_timezone_id must be a
  time zone id this machine's .NET can resolve (send-if-ready.ps1 and
  recover-daily-brief.ps1 call FindSystemTimeZoneById with it).

.PARAMETER ConfigRoot
  Directory holding the canonical configs and profiles/. Default: <repo>/config.

.PARAMETER ConfigPath
  Validate a single config file instead of the whole workspace.

.PARAMETER Kind
  Rule set to use in single-file mode: daily-brief.config.json or
  daily-runtime.config.json. Default: the file name of -ConfigPath.

.PARAMETER RulesPath
  Rules JSON file. Default: <repo>/scripts/settings/config-rules.json.

.EXAMPLE
  pwsh -NoProfile -File scripts/validate-config.ps1
  pwsh -NoProfile -File scripts/validate-config.ps1 -ConfigPath config/daily-brief.config.json

Exit codes:
  0 - PASS (warnings allowed)
  1 - FAIL (at least one error)
  2 - usage error / rules could not be loaded
#>

param(
    [Parameter(Mandatory = $false)]
    [string]$ConfigRoot = "",

    [Parameter(Mandatory = $false)]
    [string]$ConfigPath = "",

    [Parameter(Mandatory = $false)]
    [string]$Kind = "",

    [Parameter(Mandatory = $false)]
    [string]$RulesPath = ""
)

$ErrorActionPreference = "Stop"
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $Utf8NoBom
$OutputEncoding = $Utf8NoBom

$repoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ConfigRoot)) { $ConfigRoot = Join-Path $repoRoot "config" }
if ([string]::IsNullOrWhiteSpace($RulesPath)) { $RulesPath = Join-Path $repoRoot "scripts/settings/config-rules.json" }

# ---------------------------------------------------------------
# Rules
# ---------------------------------------------------------------
function Get-ConfigRules {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "rules file not found: $Path" }
    return ([IO.File]::ReadAllText($Path, $Utf8NoBom) | ConvertFrom-Json -AsHashtable)
}

try {
    $Rules = Get-ConfigRules -Path $RulesPath
}
catch {
    Write-Output "USAGE_ERROR: cannot load validation rules: $($_.Exception.Message)"
    exit 2
}
$CanonicalNames = @($Rules.files.Keys | Sort-Object)
$ProfilePaths = @($Rules.profile_paths | ForEach-Object { , @($_ -split '\.') })

# ---------------------------------------------------------------
# JSON loading with exact types (System.Text.Json; no date coercion)
# ---------------------------------------------------------------
function ConvertFrom-JsonElement {
    param([System.Text.Json.JsonElement]$Element)
    switch ($Element.ValueKind) {
        'Object' {
            $d = [System.Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
            foreach ($p in $Element.EnumerateObject()) { $d[$p.Name] = ConvertFrom-JsonElement $p.Value }
            return , $d
        }
        'Array' {
            $l = [System.Collections.Generic.List[object]]::new()
            foreach ($i in $Element.EnumerateArray()) { $l.Add((ConvertFrom-JsonElement $i)) }
            return , $l
        }
        'String' { return $Element.GetString() }
        'Number' {
            [long]$asLong = 0
            if ($Element.TryGetInt64([ref]$asLong)) { return $asLong }
            return $Element.GetDouble()
        }
        'True' { return $true }
        'False' { return $false }
        default { return $null }
    }
}

function Read-ConfigFile {
    param([string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    $text = [System.Text.UTF8Encoding]::new($false, $true).GetString($bytes)
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    $doc = [System.Text.Json.JsonDocument]::Parse($text)
    try {
        $value = ConvertFrom-JsonElement $doc.RootElement
    }
    finally {
        $doc.Dispose()
    }
    return [PSCustomObject]@{ Bytes = $bytes; Value = $value }
}

# ---------------------------------------------------------------
# Helpers mirroring the panel's rule engine
# ---------------------------------------------------------------
function Test-IsObject { param($v) return ($v -is [System.Collections.Specialized.OrderedDictionary]) }
function Test-IsArray { param($v) return ($v -is [System.Collections.Generic.List[object]]) }

function Get-JType {
    param($v)
    if ($null -eq $v) { return "null" }
    if ($v -is [string]) { return "string" }
    if ($v -is [bool]) { return "boolean" }
    if ($v -is [long]) { return "integer" }
    if ($v -is [double]) {
        if (-not [double]::IsInfinity($v) -and [math]::Floor($v) -eq $v) { return "integer" }
        return "number"
    }
    if (Test-IsObject $v) { return "object" }
    if (Test-IsArray $v) { return "array" }
    return "unknown"
}

$TypeLabel = @{ string = "字符串"; integer = "整数"; number = "数字"; boolean = "布尔值 true/false"; array = "数组"; object = "对象"; null = "null"; unknown = "未知类型" }

function Format-Path {
    param([object[]]$Path)
    $s = ""
    foreach ($p in $Path) {
        if ($p -is [int]) { $s += "[$p]" }
        elseif ($s) { $s += ".$p" }
        else { $s = "$p" }
    }
    if (-not $s) { return "(根)" }
    return $s
}

function Format-Value {
    param($v)
    $s = Format-Canonical $v @() $null
    if ($s.Length -gt 60) { return $s.Substring(0, 57) + "…" }
    return $s
}

function Split-RulePath {
    param([string]$PathStr)
    $tokens = [System.Collections.Generic.List[object]]::new()
    foreach ($part in ($PathStr -split '\.')) {
        $m = [regex]::Match($part, '^([^\[]*)((?:\[\d*\])*)$')
        if ($m.Groups[1].Value) { $tokens.Add($m.Groups[1].Value) }
        foreach ($b in [regex]::Matches($m.Groups[2].Value, '\[\d*\]')) {
            if ($b.Value -eq "[]") { $tokens.Add("[]") } else { $tokens.Add([int]$b.Value.Trim('[', ']')) }
        }
    }
    return , $tokens
}

function New-Match { param([object[]]$Path, $Value, [bool]$Exists) return [PSCustomObject]@{ Path = $Path; Value = $Value; Exists = $Exists } }

function Resolve-RulePath {
    param($Root, [string]$PathStr)
    $cur = [System.Collections.Generic.List[object]]::new()
    $cur.Add((New-Match @() $Root $true))
    foreach ($t in (Split-RulePath $PathStr)) {
        $next = [System.Collections.Generic.List[object]]::new()
        foreach ($m in $cur) {
            if (-not $m.Exists) { continue }
            $v = $m.Value
            if ($t -is [string] -and $t -eq "[]") {
                if (Test-IsArray $v) { for ($n = 0; $n -lt $v.Count; $n++) { $next.Add((New-Match ($m.Path + @($n)) $v[$n] $true)) } }
            }
            elseif ($t -is [string] -and $t -eq "*") {
                if (Test-IsObject $v) { foreach ($k in @($v.Keys)) { $next.Add((New-Match ($m.Path + @($k)) $v[$k] $true)) } }
            }
            elseif ($t -is [int]) {
                if (Test-IsArray $v) {
                    if ($t -lt $v.Count) { $next.Add((New-Match ($m.Path + @($t)) $v[$t] $true)) }
                    else { $next.Add((New-Match ($m.Path + @($t)) $null $false)) }
                }
            }
            elseif (Test-IsObject $v) {
                if ($v.Contains($t)) { $next.Add((New-Match ($m.Path + @($t)) $v[$t] $true)) }
                else { $next.Add((New-Match ($m.Path + @($t)) $null $false)) }
            }
            elseif ($null -eq $v) {
                $next.Add((New-Match ($m.Path + @($t)) $null $false))
            }
        }
        $cur = $next
    }
    return , $cur
}

function Test-TypeOk {
    param($v, [string]$Type)
    $actual = Get-JType $v
    foreach ($t in ($Type -split '\|')) {
        if ($t -eq $actual -or ($t -eq "number" -and $actual -eq "integer")) { return $true }
    }
    return $false
}

function Get-ExprValue {
    param($Root, $Expr)
    if ($Expr -is [string]) {
        $ms = Resolve-RulePath $Root $Expr
        if ($ms.Count -eq 1 -and $ms[0].Exists) {
            $t = Get-JType $ms[0].Value
            if ($t -eq "integer" -or $t -eq "number") { return [double]$ms[0].Value }
        }
        return $null
    }
    if ($Expr -is [System.Collections.IDictionary]) {
        $op = if ($Expr.Contains("sum")) { "sum" } else { "mul" }
        $acc = if ($op -eq "sum") { 0.0 } else { 1.0 }
        foreach ($e in $Expr[$op]) {
            $x = Get-ExprValue $Root $e
            if ($null -eq $x) { return $null }
            if ($op -eq "sum") { $acc += $x } else { $acc *= $x }
        }
        return $acc
    }
    return [double]$Expr
}

function Get-ExprLabel {
    param($Expr)
    if ($Expr -is [System.Collections.IDictionary]) {
        if ($Expr.Contains("sum")) { return (@($Expr.sum | ForEach-Object { Get-ExprLabel $_ }) -join " + ") }
        return (@($Expr.mul | ForEach-Object { Get-ExprLabel $_ }) -join " × ")
    }
    return [string]$Expr
}

function Get-ExprPath {
    param($Expr)
    if ($Expr -is [string]) { return , @((Split-RulePath $Expr) | Where-Object { -not ($_ -is [string] -and ($_ -eq "[]" -or $_ -eq "*")) }) }
    if ($Expr -is [System.Collections.IDictionary]) {
        $list = if ($Expr.Contains("sum")) { $Expr.sum } else { $Expr.mul }
        foreach ($e in $list) { if ($e -is [string]) { return (Get-ExprPath $e) } }
    }
    return , @()
}

function Format-Number { param([double]$x) return $x.ToString("R", [Globalization.CultureInfo]::InvariantCulture) }

function New-RegexFromSpec {
    param($Spec)
    $opts = [System.Text.RegularExpressions.RegexOptions]::None
    if ([string]$Spec.flags -match 'i') { $opts = $opts -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase }
    return [regex]::new([string]$Spec.pattern, $opts)
}

function Test-TimeZoneId {
    param([string]$Id)
    try { $null = [System.TimeZoneInfo]::FindSystemTimeZoneById($Id); return $true } catch { return $false }
}

function ConvertTo-JsonString {
    param([string]$s)
    $sb = [System.Text.StringBuilder]::new('"')
    foreach ($c in $s.ToCharArray()) {
        switch ($c) {
            '"' { [void]$sb.Append('\"') }
            '\' { [void]$sb.Append('\\') }
            default {
                if ([int]$c -lt 0x20) { [void]$sb.Append(('\u{0:x4}' -f [int]$c)) } else { [void]$sb.Append($c) }
            }
        }
    }
    return $sb.Append('"').ToString()
}

# Compact canonical JSON, optionally skipping the profile-specific paths.
function Format-Canonical {
    param($v, [object[]]$Path, $SkipPaths)
    if ($null -ne $SkipPaths) {
        foreach ($sp in $SkipPaths) {
            if ($sp.Count -eq $Path.Count) {
                $same = $true
                for ($n = 0; $n -lt $sp.Count; $n++) { if ([string]$sp[$n] -cne [string]$Path[$n]) { $same = $false; break } }
                if ($same) { return $null }
            }
        }
    }
    if ($null -eq $v) { return "null" }
    if ($v -is [string]) { return (ConvertTo-JsonString $v) }
    if ($v -is [bool]) { if ($v) { return "true" } else { return "false" } }
    if ($v -is [long]) { return $v.ToString([Globalization.CultureInfo]::InvariantCulture) }
    if ($v -is [double]) { return (Format-Number $v) }
    if (Test-IsArray $v) {
        $parts = for ($n = 0; $n -lt $v.Count; $n++) { Format-Canonical $v[$n] ($Path + @($n)) $SkipPaths }
        return "[" + (@($parts) -join ",") + "]"
    }
    if (Test-IsObject $v) {
        $parts = foreach ($k in @($v.Keys)) {
            $inner = Format-Canonical $v[$k] ($Path + @($k)) $SkipPaths
            if ($null -ne $inner) { (ConvertTo-JsonString ([string]$k)) + ":" + $inner }
        }
        return "{" + (@($parts) -join ",") + "}"
    }
    return (ConvertTo-JsonString ([string]$v))
}

function Get-AllStrings {
    param($v, [object[]]$Path, [System.Collections.Generic.List[object]]$Out)
    if ($v -is [string]) { $Out.Add([PSCustomObject]@{ Path = $Path; Text = $v; IsKey = $false }) }
    elseif (Test-IsArray $v) { for ($n = 0; $n -lt $v.Count; $n++) { Get-AllStrings $v[$n] ($Path + @($n)) $Out } }
    elseif (Test-IsObject $v) {
        foreach ($k in @($v.Keys)) {
            $Out.Add([PSCustomObject]@{ Path = ($Path + @($k)); Text = [string]$k; IsKey = $true })
            Get-AllStrings $v[$k] ($Path + @($k)) $Out
        }
    }
}

# ---------------------------------------------------------------
# Rule evaluation
# ---------------------------------------------------------------
$Issues = [System.Collections.Generic.List[object]]::new()

function Add-Issue {
    param([string]$File, [string]$Severity, [string]$Rule, [object[]]$Path, [string]$Message)
    $Issues.Add([PSCustomObject]@{ File = $File; Severity = $Severity; Rule = $Rule; Path = (Format-Path $Path); Message = $Message })
}

function Invoke-ConfigRules {
    param($Root, [string]$FileName, [string]$Label)
    if (-not (Test-IsObject $Root)) { Add-Issue $Label "error" "root-object" @() "配置文件顶层必须是 JSON 对象。"; return }
    if (-not $Rules.files.Contains($FileName)) { Add-Issue $Label "error" "unknown-file" @() "未知的配置文件名：$FileName"; return }
    foreach ($setName in $Rules.files[$FileName].rule_sets) {
        foreach ($rule in $Rules.rule_sets[$setName]) {
            $sev = if ($rule.Contains("severity")) { [string]$rule.severity } else { "error" }
            switch ($rule.kind) {
                "type" {
                    foreach ($m in (Resolve-RulePath $Root $rule.path)) {
                        $where = Format-Path $m.Path
                        if (-not $m.Exists) {
                            if (-not $rule.optional) { Add-Issue $Label $sev $rule.id $m.Path "缺少必填字段 $where。" }
                            continue
                        }
                        $v = $m.Value
                        if (-not (Test-TypeOk $v $rule.type)) {
                            $want = (@(($rule.type -split '\|') | ForEach-Object { $TypeLabel[$_] }) -join " 或 ")
                            Add-Issue $Label $sev $rule.id $m.Path "$where 必须是$want（当前是$($TypeLabel[(Get-JType $v)]) $(Format-Value $v)）。"
                            continue
                        }
                        if ($v -is [string]) {
                            if ($rule.nonBlank -and [string]::IsNullOrWhiteSpace($v)) { Add-Issue $Label $sev $rule.id $m.Path "$where 不能为空或只含空白。" }
                            elseif ($rule.Contains("enum") -and -not (@($rule.enum) -ccontains $v)) { Add-Issue $Label $sev $rule.id $m.Path "$where 只能是 $(@($rule.enum) -join ' / ')（当前 $(Format-Value $v)）。" }
                            elseif ($rule.Contains("pattern") -and -not [regex]::IsMatch($v, [string]$rule.pattern)) { Add-Issue $Label $sev $rule.id $m.Path "$where 格式不正确（当前 $(Format-Value $v)，要求匹配 $($rule.pattern)）。" }
                            elseif ($rule.Contains("timezone") -and -not (Test-TimeZoneId $v)) { Add-Issue $Label $sev $rule.id $m.Path "$where 不是本机可识别的时区 ID：$(Format-Value $v)。" }
                        }
                        $jt = Get-JType $v
                        if ($jt -eq "integer" -or $jt -eq "number") {
                            $x = [double]$v
                            if ($rule.Contains("min")) {
                                $min = [double]$rule.min
                                $bad = if ($rule.exclusiveMin) { $x -le $min } else { $x -lt $min }
                                if ($bad) {
                                    $cmp = if ($rule.exclusiveMin) { "大于 " } else { "≥ " }
                                    Add-Issue $Label $sev $rule.id $m.Path "$where 必须$cmp$(Format-Number $min)（当前 $(Format-Number $x)）。"
                                }
                            }
                            if ($rule.Contains("max") -and $x -gt [double]$rule.max) { Add-Issue $Label $sev $rule.id $m.Path "$where 必须 ≤ $(Format-Number ([double]$rule.max))（当前 $(Format-Number $x)）。" }
                        }
                        if (Test-IsArray $v) {
                            if ($rule.Contains("minItems") -and $v.Count -lt [int]$rule.minItems) { Add-Issue $Label $sev $rule.id $m.Path "$where 至少需要 $($rule.minItems) 项（当前 $($v.Count) 项）。" }
                            if ($rule.Contains("maxItems") -and $v.Count -gt [int]$rule.maxItems) { Add-Issue $Label $sev $rule.id $m.Path "$where 最多 $($rule.maxItems) 项（当前 $($v.Count) 项）。" }
                        }
                    }
                }
                "compare" {
                    $l = Get-ExprValue $Root $rule.left
                    $r = Get-ExprValue $Root $rule.right
                    if ($null -eq $l -or $null -eq $r) { continue }
                    $ok = switch ($rule.op) { "<" { $l -lt $r } "<=" { $l -le $r } "==" { $l -eq $r } ">=" { $l -ge $r } ">" { $l -gt $r } }
                    if (-not $ok) {
                        $msg = if ($rule.Contains("message")) { [string]$rule.message } else { "$(Get-ExprLabel $rule.left) $($rule.op) $(Get-ExprLabel $rule.right) 不成立。" }
                        Add-Issue $Label $sev $rule.id (Get-ExprPath $rule.left) "$msg（当前 $(Format-Number $l) vs $(Format-Number $r)）"
                    }
                }
                "unique" {
                    $seen = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
                    foreach ($m in (Resolve-RulePath $Root $rule.path)) {
                        if (-not $m.Exists -or -not ($m.Value -is [string])) { continue }
                        if ($seen.ContainsKey($m.Value)) { Add-Issue $Label $sev $rule.id $m.Path "$(Format-Path $m.Path) 与 $(Format-Path $seen[$m.Value]) 重复：$(Format-Value $m.Value)。" }
                        else { $seen[$m.Value] = $m.Path }
                    }
                }
                "subsetOf" {
                    $allowed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
                    foreach ($m in (Resolve-RulePath $Root $rule.of)) { if ($m.Exists -and $m.Value -is [string]) { $null = $allowed.Add($m.Value) } }
                    foreach ($m in (Resolve-RulePath $Root $rule.path)) {
                        if ($m.Exists -and -not ($m.Value -is [string] -and $allowed.Contains($m.Value))) {
                            $msg = if ($rule.Contains("message")) { [string]$rule.message } else { "$(Format-Path $m.Path) 不在允许的集合中。" }
                            Add-Issue $Label $sev $rule.id $m.Path "$msg（$(Format-Value $m.Value)）"
                        }
                    }
                }
                "keyOf" {
                    $ms = Resolve-RulePath $Root $rule.path
                    $objs = Resolve-RulePath $Root $rule.object
                    if ($ms.Count -ne 1 -or -not $ms[0].Exists -or -not ($ms[0].Value -is [string]) -or $objs.Count -ne 1 -or -not (Test-IsObject $objs[0].Value)) { continue }
                    $obj = $objs[0].Value
                    $key = $ms[0].Value
                    $bad = -not $obj.Contains($key)
                    if (-not $bad -and $rule.Contains("requireTrue")) {
                        $target = $obj[$key]
                        $bad = -not ((Test-IsObject $target) -and $target.Contains($rule.requireTrue) -and $target[$rule.requireTrue] -is [bool] -and $target[$rule.requireTrue])
                    }
                    if ($bad) {
                        $msg = if ($rule.Contains("message")) { [string]$rule.message } else { "$(Format-Path $ms[0].Path) 必须是 $($rule.object) 的键。" }
                        Add-Issue $Label $sev $rule.id $ms[0].Path "$msg（当前 $(Format-Value $key)，可选：$(@($obj.Keys) -join ' / ')）"
                    }
                }
                "recapOrder" {
                    if ($Root.recap.monthly.enabled -and $Root.recap.archive.enabled) {
                        $m = [string]$Root.recap.monthly.schedule.time
                        $a = [string]$Root.recap.archive.schedule.time
                        if ($m -match '^([01][0-9]|2[0-3]):[0-5][0-9]$' -and $a -match '^([01][0-9]|2[0-3]):[0-5][0-9]$') {
                            $mm = [TimeSpan]::Parse($m).TotalMinutes
                            $am = [TimeSpan]::Parse($a).TotalMinutes
                            if ($mm -ge ($am - 10)) { Add-Issue $Label $sev $rule.id @('recap','monthly','schedule','time') $rule.message }
                        }
                    }
                }
                "ascendingTimes" {
                    # HH:mm values that must strictly increase within one day;
                    # malformed / missing values are left to their type rules.
                    $mins = foreach ($p in $rule.paths) {
                        $ms = Resolve-RulePath $Root $p
                        if ($ms.Count -ne 1 -or -not $ms[0].Exists -or $ms[0].Value -isnot [string] -or $ms[0].Value -notmatch '^([01][0-9]|2[0-3]):([0-5][0-9])$') { $null; continue }
                        [int]$Matches[1] * 60 + [int]$Matches[2]
                    }
                    $mins = @($mins)
                    if ($mins.Count -ne @($rule.paths).Count -or @($mins | Where-Object { $null -eq $_ }).Count) { continue }
                    for ($n = 1; $n -lt $mins.Count; $n++) {
                        if ($mins[$n] -le $mins[$n - 1]) {
                            Add-Issue $Label $sev $rule.id (Split-RulePath $rule.paths[$n]) "$($rule.message)（$($rule.paths[$n - 1]) 与 $($rule.paths[$n])）"
                            break
                        }
                    }
                }
                "noMachinePaths" {
                    $pats = @($Rules.machine_path_patterns | ForEach-Object { [PSCustomObject]@{ Re = (New-RegexFromSpec $_); Label = $_.label } })
                    $strings = [System.Collections.Generic.List[object]]::new()
                    Get-AllStrings $Root @() $strings
                    foreach ($s in $strings) {
                        if ($s.IsKey) { continue }
                        foreach ($p in $pats) {
                            if ($p.Re.IsMatch($s.Text)) {
                                Add-Issue $Label $sev $rule.id $s.Path "$(Format-Path $s.Path) 含有$($p.Label)（$(Format-Value $s.Text)）。共享配置不得包含机器路径；机器路径只属于 runtime.local.json（scripts/init-runtime.ps1）。"
                                break
                            }
                        }
                    }
                }
                "noSecretKeys" {
                    $re = New-RegexFromSpec $Rules.forbidden_key_pattern
                    $strings = [System.Collections.Generic.List[object]]::new()
                    Get-AllStrings $Root @() $strings
                    foreach ($s in $strings) {
                        if ($s.IsKey -and $re.IsMatch($s.Text)) { Add-Issue $Label $sev $rule.id $s.Path "字段名 $(Format-Path $s.Path) 看起来像密钥 / 凭据。配置文件不得保存 secret；请使用环境变量或凭据管理器。" }
                    }
                }
                default { Add-Issue $Label "error" "unknown-rule-kind" @() "未知规则类型 '$($rule.kind)'（rule $($rule.id)）。" }
            }
        }
    }
}

function Get-ValueAtPath {
    param($Root, [string[]]$Path)
    $cur = $Root
    foreach ($p in $Path) {
        if ((Test-IsObject $cur) -and $cur.Contains($p)) { $cur = $cur[$p] } else { return [PSCustomObject]@{ Exists = $false; Value = $null } }
    }
    return [PSCustomObject]@{ Exists = $true; Value = $cur }
}

function Test-BytesEqual {
    param([byte[]]$A, [byte[]]$B)
    if ($A.Length -ne $B.Length) { return $false }
    return [System.Linq.Enumerable]::SequenceEqual($A, $B)
}

# ---------------------------------------------------------------
# Single-file mode
# ---------------------------------------------------------------
if (-not [string]::IsNullOrWhiteSpace($ConfigPath)) {
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { Write-Output "USAGE_ERROR: config file not found: $ConfigPath"; exit 2 }
    $fileKind = if ([string]::IsNullOrWhiteSpace($Kind)) { Split-Path -Leaf $ConfigPath } else { $Kind }
    if (-not $Rules.files.Contains($fileKind)) { Write-Output "USAGE_ERROR: cannot infer rule set for '$fileKind'; pass -Kind $($CanonicalNames -join ' | ')"; exit 2 }
    try {
        $loaded = Read-ConfigFile $ConfigPath
        Invoke-ConfigRules $loaded.Value $fileKind $ConfigPath
    }
    catch {
        Add-Issue $ConfigPath "error" "json-parse" @() "不是合法 JSON / UTF-8：$($_.Exception.Message)"
    }
}
else {
    # -----------------------------------------------------------
    # Workspace mode
    # -----------------------------------------------------------
    if (-not (Test-Path -LiteralPath $ConfigRoot -PathType Container)) { Write-Output "USAGE_ERROR: config root not found: $ConfigRoot"; exit 2 }
    $profilesRoot = Join-Path $ConfigRoot "profiles"
    if (Test-Path -LiteralPath (Join-Path $ConfigRoot 'daily-runtime.config.json')) {
        Add-Issue 'config/daily-runtime.config.json' 'error' 'independent-runtime' @() 'Independent runtime authority is forbidden; use explicit migrate-config.ps1 first.'
    }
    $profileIds = @()
    if (Test-Path -LiteralPath $profilesRoot -PathType Container) {
        $profileIds = @(Get-ChildItem -LiteralPath $profilesRoot -Directory | Where-Object { -not $_.Name.StartsWith(".") } | Sort-Object Name | Select-Object -ExpandProperty Name)
    }

    foreach ($id in $profileIds) {
        $present = @(Get-ChildItem -LiteralPath (Join-Path $profilesRoot $id) -File | Select-Object -ExpandProperty Name)
        $missing = @($CanonicalNames | Where-Object { $_ -notin $present })
        $extra = @($present | Where-Object { $_ -notin $CanonicalNames })
        if ($missing.Count -gt 0 -or $extra.Count -gt 0) {
            Add-Issue "config/profiles/$id" "error" "profile-dir-files" @() "Profile 目录必须且只能包含 $($CanonicalNames -join ', ')（switch-profile.ps1 要求）。缺少：$($missing -join ', ') 多余：$($extra -join ', ')"
        }
    }

    $canonicals = @{}
    foreach ($name in $CanonicalNames) {
        $label = "config/$name"
        $path = Join-Path $ConfigRoot $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Add-Issue $label "error" "missing-file" @() "缺少 canonical 配置文件。"; continue }
        try { $canonicals[$name] = Read-ConfigFile $path }
        catch { Add-Issue $label "error" "json-parse" @() "不是合法 JSON / UTF-8：$($_.Exception.Message)"; continue }
        Invoke-ConfigRules $canonicals[$name].Value $name $label

        $snapshots = @{}
        foreach ($id in $profileIds) {
            $spath = Join-Path (Join-Path $profilesRoot $id) $name
            $slabel = "config/profiles/$id/$name"
            if (-not (Test-Path -LiteralPath $spath -PathType Leaf)) { continue }
            try { $snapshots[$id] = Read-ConfigFile $spath }
            catch { Add-Issue $slabel "error" "json-parse" @() "不是合法 JSON / UTF-8：$($_.Exception.Message)"; continue }
            Invoke-ConfigRules $snapshots[$id].Value $name $slabel
            $sid = Get-ValueAtPath $snapshots[$id].Value @("profile", "id")
            if (-not $sid.Exists -or [string]$sid.Value -cne $id) { Add-Issue $slabel "error" "snapshot-profile-id" @("profile", "id") "快照的 profile.id 必须等于目录名 '$id'。" }
        }

        if ($profileIds.Count -gt 0) {
            $active = Get-ValueAtPath $canonicals[$name].Value @("profile", "id")
            $activeId = [string]$active.Value
            if (-not $active.Exists -or -not $snapshots.ContainsKey($activeId)) {
                Add-Issue $label "error" "active-snapshot-missing" @("profile", "id") "profile.id = '$activeId'，但 config/profiles/ 下没有可读的同名快照。"
            }
            elseif (-not (Test-BytesEqual $canonicals[$name].Bytes $snapshots[$activeId].Bytes)) {
                Add-Issue $label "error" "canonical-snapshot-drift" @() "与 config/profiles/$activeId/$name 不是逐字节一致（SKILL.md：切换后 canonical 与快照一致）。"
            }
            $base = Format-Canonical $canonicals[$name].Value @() $ProfilePaths
            foreach ($id in $snapshots.Keys | Sort-Object) {
                if ((Format-Canonical $snapshots[$id].Value @() $ProfilePaths) -cne $base) {
                    Add-Issue "config/profiles/$id/$name" "error" "profile-shared-drift" @() "共享字段与 canonical 不一致（Profile 之间只允许 $($Rules.profile_paths -join '、') 不同）。"
                }
            }
        }
    }

    if ($canonicals.Count -eq $CanonicalNames.Count) {
        $a = $CanonicalNames[0]; $b = $CanonicalNames[0]
        foreach ($p in $Rules.cross_file_paths) {
            $segs = @($p -split '\.')
            $va = Get-ValueAtPath $canonicals[$a].Value $segs
            $vb = Get-ValueAtPath $canonicals[$b].Value $segs
            if ((Format-Canonical $va.Value @() $null) -cne (Format-Canonical $vb.Value @() $null) -or $va.Exists -ne $vb.Exists) {
                Add-Issue "config/$b" "error" "cross-file" $segs "$a 与 $b 的 $p 不一致，两份 canonical 必须相同。"
            }
        }

        # Config authority: every registered preference lives in each of its
        # files with one value (snapshots follow via the shared-drift check).
        if ($Rules.Contains("preferences")) {
            foreach ($item in $Rules.preferences.items) {
                $files = if ($item.Contains("files")) { @($item.files) } else { @($Rules.preferences.default_files) }
                $segs = @(([string]$item.id) -split '\.')
                $first = $null; $firstName = $null
                foreach ($name in $files) {
                    if (-not $canonicals.ContainsKey($name)) { Add-Issue "config/$name" "error" "preference-registry" @() "偏好 $($item.id) 指向未知的配置文件 $name。"; continue }
                    $v = Get-ValueAtPath $canonicals[$name].Value $segs
                    if (-not $v.Exists) { Add-Issue "config/$name" "error" "preference-missing" $segs "偏好 $($item.id)（$($item.label)）必须写在 $name 中：运行流程从这里读取。"; continue }
                    $text = Format-Canonical $v.Value @() $null
                    if ($null -eq $first) { $first = $text; $firstName = $name }
                    elseif ($text -cne $first) { Add-Issue "config/$name" "error" "preference-cross-file" $segs "偏好 $($item.id)（$($item.label)）在 $firstName 与 $name 中不一致（$first vs $text）。同一偏好只能有一个值。" }
                }
            }
        }
    }
}

# ---------------------------------------------------------------
# Report
# ---------------------------------------------------------------
$errors = @($Issues | Where-Object { $_.Severity -eq "error" })
$warnings = @($Issues | Where-Object { $_.Severity -ne "error" })
foreach ($i in $Issues) {
    $tag = if ($i.Severity -eq "error") { "ERROR" } else { "WARN" }
    Write-Output "${tag} [$($i.Rule)] $($i.File): $($i.Path): $($i.Message)"
}
if ($errors.Count -gt 0) {
    Write-Output "CONFIG_VALIDATION: FAIL ($($errors.Count) error(s), $($warnings.Count) warning(s))"
    exit 1
}
Write-Output "CONFIG_VALIDATION: PASS ($($warnings.Count) warning(s))"
exit 0

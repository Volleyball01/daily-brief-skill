# knowledge-schema.ps1
#
# Single executable authority for the knowledge JSONL schema
# (weather / deep_reading / events / monthly). Dot-sourced by
# append-knowledge.ps1, validate-knowledge.ps1, migrate-knowledge-schema.ps1
# and the tests. Docs and prompts describe this contract; this file enforces
# it. Do not copy field lists into other scripts.
#
# Field definition keys:
#   Name      exact (Ordinal) JSON key
#   Type      string | number | integer | string[]
#   Required  $true when the key must be present
#   Pattern   regex the string value (or every string[] item) must match
#   Enum      allowed string values
#   Min       minimum for integer values
#   MinItems  minimum number of items for string[]
#   Date      $true when the string must also be a real calendar date
# Every string and string[] item must be non-blank. Optional keys are omitted
# when absent; null is never a valid value.

$script:KnowledgeBriefFilePattern = '^\d{4}-\d{2}-\d{2}-早间简报\.md$'
$script:KnowledgeHttpUrlPattern = '^https?://\S+$'

$script:KnowledgeSchemas = [ordered]@{
    weather = @{
        FileName  = 'weather.jsonl'
        DedupKeys = @('date', 'location')
        Fields    = @(
            @{ Name = 'date'; Type = 'string'; Required = $true; Pattern = '^\d{4}-\d{2}-\d{2}$'; Date = $true }
            @{ Name = 'location'; Type = 'string'; Required = $true }
            @{ Name = 'condition'; Type = 'string'; Required = $true }
            @{ Name = 'high_c'; Type = 'number'; Required = $false }
            @{ Name = 'low_c'; Type = 'number'; Required = $false }
            @{ Name = 'precipitation_summary'; Type = 'string'; Required = $false }
            @{ Name = 'warnings'; Type = 'string[]'; Required = $false; MinItems = 0 }
            @{ Name = 'umbrella_advice'; Type = 'string'; Required = $false }
            @{ Name = 'source_file'; Type = 'string'; Required = $false; Pattern = $script:KnowledgeBriefFilePattern }
            @{ Name = 'source_name'; Type = 'string'; Required = $false }
            @{ Name = 'source_url'; Type = 'string'; Required = $false; Pattern = $script:KnowledgeHttpUrlPattern }
            @{ Name = 'created_from'; Type = 'string'; Required = $true }
        )
    }
    deep_reading = @{
        FileName  = 'deep_reading.jsonl'
        DedupKeys = @('date', 'url')
        Fields    = @(
            @{ Name = 'date'; Type = 'string'; Required = $true; Pattern = '^\d{4}-\d{2}-\d{2}$'; Date = $true }
            @{ Name = 'title'; Type = 'string'; Required = $true }
            @{ Name = 'url'; Type = 'string'; Required = $true; Pattern = $script:KnowledgeHttpUrlPattern }
            @{ Name = 'source'; Type = 'string'; Required = $true }
            @{ Name = 'topic'; Type = 'string'; Required = $true }
            @{ Name = 'article_type'; Type = 'string'; Required = $true }
            @{ Name = 'why_it_matters'; Type = 'string'; Required = $true }
            @{ Name = 'learning_direction'; Type = 'string'; Required = $true }
            @{ Name = 'source_file'; Type = 'string'; Required = $true; Pattern = $script:KnowledgeBriefFilePattern }
            @{ Name = 'created_from'; Type = 'string'; Required = $true }
        )
    }
    events = @{
        FileName  = 'events.jsonl'
        DedupKeys = @('period', 'source_file', 'topic')
        Fields    = @(
            # Weekly writes YYYY-Wxx; YYYY-MM is the documented historical range (docs/knowledge-index-mvp.md).
            @{ Name = 'period'; Type = 'string'; Required = $true; Pattern = '^\d{4}-(W(0[1-9]|[1-4]\d|5[0-3])|(0[1-9]|1[0-2]))$' }
            @{ Name = 'topic'; Type = 'string'; Required = $true }
            @{ Name = 'what_changed'; Type = 'string'; Required = $true }
            @{ Name = 'why_it_matters'; Type = 'string'; Required = $true }
            @{ Name = 'source_file'; Type = 'string'; Required = $true; Pattern = '^(\d{4}-W\d{2}-本周回顾|\d{4}-\d{2}-月度回顾)\.md$' }
            @{ Name = 'tags'; Type = 'string[]'; Required = $true; MinItems = 1 }
        )
    }
    monthly = @{
        FileName  = 'monthly_knowledge.jsonl'
        DedupKeys = @('period', 'topic')
        Fields    = @(
            @{ Name = 'period'; Type = 'string'; Required = $true; Pattern = '^\d{4}-(0[1-9]|1[0-2])$' }
            @{ Name = 'granularity'; Type = 'string'; Required = $true; Enum = @('month') }
            @{ Name = 'type'; Type = 'string'; Required = $true; Enum = @('insight', 'trend', 'watchlist', 'open_question', 'forecast') }
            @{ Name = 'topic'; Type = 'string'; Required = $true }
            @{ Name = 'thesis'; Type = 'string'; Required = $true }
            @{ Name = 'shifts'; Type = 'string[]'; Required = $true; MinItems = 1 }
            @{ Name = 'carry'; Type = 'string[]'; Required = $false; MinItems = 0 }
            @{ Name = 'open'; Type = 'string[]'; Required = $false; MinItems = 0 }
            @{ Name = 'note'; Type = 'string'; Required = $false }
            @{ Name = 'source_periods'; Type = 'string[]'; Required = $true; MinItems = 2; Pattern = '^\d{4}-W(0[1-9]|[1-4]\d|5[0-3])$' }
            @{ Name = 'source_files'; Type = 'string[]'; Required = $false; MinItems = 0; Pattern = '^[^\\/:]+\.md$' }
            @{ Name = 'structural_gain'; Type = 'string'; Required = $true }
            @{ Name = 'span_days'; Type = 'integer'; Required = $true; Min = 14 }
            @{ Name = 'confidence'; Type = 'string'; Required = $true; Enum = @('high', 'medium', 'low') }
        )
    }
}

# Historical field names that migrate-knowledge-schema.ps1 may rename to a
# canonical field without reinterpreting the value. Only used by migration;
# append and validate always reject these names as unknown fields.
$script:KnowledgeLegacyAliases = @{
    weather      = [ordered]@{
        weather        = 'condition'
        temp_high      = 'high_c'
        high_temp_c    = 'high_c'
        high_temp      = 'high_c'
        temp_low       = 'low_c'
        low_temp_c     = 'low_c'
        low_temp       = 'low_c'
        precip_summary = 'precipitation_summary'
        precipitation  = 'precipitation_summary'
        warning        = 'warnings'
    }
    deep_reading = [ordered]@{
        reason    = 'why_it_matters'
        direction = 'learning_direction'
        use_for   = 'learning_direction'
    }
    events       = [ordered]@{}
    monthly      = [ordered]@{}
}

# Redundant legacy fields that migration may drop only after checking that
# they carry no information beyond the record itself (see
# Test-KnowledgeLegacyDerivedField). Not part of the canonical schema.
$script:KnowledgeLegacyDerivedFields = @{
    weather      = @('week', 'recap_date')
    deep_reading = @('week', 'recap_date')
    events       = @()
    monthly      = @()
}

function Get-KnowledgeKinds {
    return @($script:KnowledgeSchemas.Keys)
}

function Get-KnowledgeSchema {
    param([Parameter(Mandatory = $true)][string]$Kind)
    if (-not $script:KnowledgeSchemas.Contains($Kind)) {
        throw ("Unsupported knowledge kind: {0} (expected {1})" -f $Kind, ((Get-KnowledgeKinds) -join '|'))
    }
    return $script:KnowledgeSchemas[$Kind]
}

function Get-KnowledgeKindForFileName {
    param([Parameter(Mandatory = $true)][string]$FileName)
    foreach ($kind in Get-KnowledgeKinds) {
        if ([string]::Equals($script:KnowledgeSchemas[$kind].FileName, $FileName, [StringComparison]::OrdinalIgnoreCase)) {
            return $kind
        }
    }
    return $null
}

function Test-KnowledgeIsNumber {
    param($Value)
    return ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or $Value -is [single])
}

function Test-KnowledgeIsDate {
    param([string]$Value)
    $parsed = [datetime]::MinValue
    return [datetime]::TryParseExact($Value, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsed)
}

function New-KnowledgeViolation {
    param([string]$Code, [string]$Field, [string]$Message)
    return [pscustomobject]@{ Code = $Code; Field = $Field; Message = $Message }
}

function Get-KnowledgeFieldValueViolations {
    param([hashtable]$Def, $Value)

    $name = $Def.Name
    $out = @()
    if ($null -eq $Value) {
        return @(New-KnowledgeViolation 'type' $name 'must not be null (omit optional fields instead)')
    }
    switch ($Def.Type) {
        'string' {
            if ($Value -isnot [string]) {
                return @(New-KnowledgeViolation 'type' $name ("expected string, got {0}" -f $Value.GetType().Name))
            }
            if ([string]::IsNullOrWhiteSpace($Value)) {
                return @(New-KnowledgeViolation 'value' $name 'must be a non-blank string')
            }
            if ($Def.Pattern -and $Value -notmatch $Def.Pattern) {
                $out += New-KnowledgeViolation 'value' $name ("'{0}' does not match {1}" -f $Value, $Def.Pattern)
            }
            elseif ($Def.Date -and -not (Test-KnowledgeIsDate $Value)) {
                $out += New-KnowledgeViolation 'value' $name ("'{0}' is not a real calendar date" -f $Value)
            }
            if ($Def.Enum -and ($Def.Enum -cnotcontains $Value)) {
                $out += New-KnowledgeViolation 'value' $name ("'{0}' not in enum [{1}]" -f $Value, ($Def.Enum -join ', '))
            }
        }
        'number' {
            if (-not (Test-KnowledgeIsNumber $Value)) {
                return @(New-KnowledgeViolation 'type' $name ("expected number, got {0}" -f $Value.GetType().Name))
            }
        }
        'integer' {
            if (-not ($Value -is [int] -or $Value -is [long])) {
                return @(New-KnowledgeViolation 'type' $name ("expected integer, got {0}" -f $Value.GetType().Name))
            }
            if ($null -ne $Def.Min -and $Value -lt $Def.Min) {
                $out += New-KnowledgeViolation 'value' $name ("{0} is below minimum {1}" -f $Value, $Def.Min)
            }
        }
        'string[]' {
            if ($Value -isnot [array]) {
                return @(New-KnowledgeViolation 'type' $name ("expected array of string, got {0}" -f $Value.GetType().Name))
            }
            $items = @($Value)
            for ($i = 0; $i -lt $items.Count; $i++) {
                $item = $items[$i]
                if ($item -isnot [string] -or [string]::IsNullOrWhiteSpace($item)) {
                    $out += New-KnowledgeViolation 'type' $name ("item [{0}] must be a non-blank string" -f $i)
                }
                elseif ($Def.Pattern -and $item -notmatch $Def.Pattern) {
                    $out += New-KnowledgeViolation 'value' $name ("item [{0}] '{1}' does not match {2}" -f $i, $item, $Def.Pattern)
                }
            }
            if ($null -ne $Def.MinItems -and $items.Count -lt $Def.MinItems) {
                $out += New-KnowledgeViolation 'value' $name ("needs at least {0} item(s), got {1}" -f $Def.MinItems, $items.Count)
            }
        }
    }
    return $out
}

function Get-KnowledgeRecordViolations {
    # Returns every schema violation of one parsed record (empty array = valid).
    param(
        [Parameter(Mandatory = $true)][string]$Kind,
        [AllowNull()]$Record
    )

    $schema = Get-KnowledgeSchema $Kind
    if ($Record -isnot [System.Management.Automation.PSCustomObject]) {
        return @(New-KnowledgeViolation 'type' '' 'record must be a JSON object')
    }

    $props = @{}
    foreach ($p in $Record.PSObject.Properties) { $props[$p.Name] = $p }
    $known = @($schema.Fields | ForEach-Object { $_.Name })
    $out = @()

    $aliases = $script:KnowledgeLegacyAliases[$Kind]
    foreach ($p in $Record.PSObject.Properties) {
        if ($known -cnotcontains $p.Name) {
            $message = 'field is not part of the canonical schema'
            if ($aliases.Contains($p.Name)) {
                $message += (" (legacy name; canonical field is '{0}')" -f $aliases[$p.Name])
            }
            $out += New-KnowledgeViolation 'unknown_field' $p.Name $message
        }
    }
    foreach ($def in $schema.Fields) {
        $p = $Record.PSObject.Properties[$def.Name]
        # PSObject property lookup is case-insensitive; require the exact key.
        if ($null -eq $p -or $p.Name -cne $def.Name) {
            if ($def.Required) {
                $out += New-KnowledgeViolation 'missing_field' $def.Name 'required field is missing'
            }
            continue
        }
        $out += @(Get-KnowledgeFieldValueViolations -Def $def -Value $p.Value)
    }

    switch ($Kind) {
        'weather' {
            $hasFile = $null -ne $Record.PSObject.Properties['source_file']
            $hasName = $null -ne $Record.PSObject.Properties['source_name']
            $hasUrl = $null -ne $Record.PSObject.Properties['source_url']
            if ($hasName -ne $hasUrl) {
                $out += New-KnowledgeViolation 'provenance' 'source_name/source_url' 'source_name and source_url must be provided together'
            }
            if (-not $hasFile -and -not ($hasName -and $hasUrl)) {
                $out += New-KnowledgeViolation 'provenance' 'source_file' 'needs source_file (daily brief) or source_name + source_url (backfill)'
            }
            $hi = $Record.PSObject.Properties['high_c']
            $lo = $Record.PSObject.Properties['low_c']
            if ($hi -and $lo -and (Test-KnowledgeIsNumber $hi.Value) -and (Test-KnowledgeIsNumber $lo.Value) -and $hi.Value -lt $lo.Value) {
                $out += New-KnowledgeViolation 'value' 'high_c' ("high_c {0} is below low_c {1}" -f $hi.Value, $lo.Value)
            }
        }
        'monthly' {
            $sp = $Record.PSObject.Properties['source_periods']
            if ($sp -and $sp.Value -is [array]) {
                $distinct = @($sp.Value | Where-Object { $_ -is [string] } | Sort-Object -Unique -CaseSensitive)
                if ($distinct.Count -lt 2) {
                    $out += New-KnowledgeViolation 'value' 'source_periods' 'needs at least 2 distinct weekly periods'
                }
            }
        }
    }
    return $out
}

function Format-KnowledgeViolation {
    param($Violation)
    if ([string]::IsNullOrEmpty($Violation.Field)) {
        return ("{0}: {1}" -f $Violation.Code, $Violation.Message)
    }
    return ("{0} {1}: {2}" -f $Violation.Code, $Violation.Field, $Violation.Message)
}

function Get-KnowledgeDedupKey {
    # Exact (Ordinal) identity; works on legacy records too (missing parts become empty).
    param(
        [Parameter(Mandatory = $true)][string]$Kind,
        $Record
    )
    $sep = [string][char]0x1F
    $parts = foreach ($k in (Get-KnowledgeSchema $Kind).DedupKeys) {
        $p = if ($Record -is [System.Management.Automation.PSCustomObject]) { $Record.PSObject.Properties[$k] } else { $null }
        if ($p) { [string]$p.Value } else { '' }
    }
    return (@($parts) -join $sep)
}

function Format-KnowledgeDedupKey {
    # Human-readable dedup key for error messages, e.g. "date=2026-07-06, location=东京".
    param(
        [Parameter(Mandatory = $true)][string]$Kind,
        $Record
    )
    $parts = foreach ($k in (Get-KnowledgeSchema $Kind).DedupKeys) {
        $p = if ($Record -is [System.Management.Automation.PSCustomObject]) { $Record.PSObject.Properties[$k] } else { $null }
        "{0}={1}" -f $k, $(if ($p) { [string]$p.Value } else { '' })
    }
    return (@($parts) -join ', ')
}
function ConvertTo-KnowledgeJsonLine {
    # Serializes a valid record with keys in canonical schema order.
    param(
        [Parameter(Mandatory = $true)][string]$Kind,
        [Parameter(Mandatory = $true)]$Record
    )
    $ordered = [ordered]@{}
    foreach ($def in (Get-KnowledgeSchema $Kind).Fields) {
        $p = $Record.PSObject.Properties[$def.Name]
        if ($p) {
            if ($def.Type -eq 'string[]') {
                $ordered[$def.Name] = [object[]]@($p.Value)
            }
            else {
                $ordered[$def.Name] = $p.Value
            }
        }
    }
    return ($ordered | ConvertTo-Json -Compress -Depth 6)
}

function ConvertFrom-KnowledgeJsonLine {
    # Parses one JSONL line; throws on malformed JSON or blank input.
    param([string]$Line)
    if ([string]::IsNullOrWhiteSpace($Line)) {
        throw 'blank line'
    }
    return ($Line | ConvertFrom-Json)
}

function Get-KnowledgeIsoWeek {
    param([string]$Date)
    $d = [datetime]::ParseExact($Date, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    return [pscustomobject]@{
        Year = [Globalization.ISOWeek]::GetYear($d)
        Week = [Globalization.ISOWeek]::GetWeekOfYear($d)
    }
}

function Test-KnowledgeLegacyDerivedField {
    # $true when a legacy derived field is fully implied by the record and can be dropped losslessly.
    param(
        [string]$Field,
        $Value,
        $Record
    )
    $dateProp = $Record.PSObject.Properties['date']
    if (-not $dateProp -or $dateProp.Value -isnot [string] -or -not (Test-KnowledgeIsDate $dateProp.Value)) {
        return $false
    }
    $date = [string]$dateProp.Value
    switch ($Field) {
        'week' {
            $iso = Get-KnowledgeIsoWeek $date
            $text = [string]$Value
            $candidates = @(
                [string]$iso.Week,
                ('{0:D2}' -f $iso.Week),
                ('W{0:D2}' -f $iso.Week),
                ('{0}-W{1:D2}' -f $iso.Year, $iso.Week)
            )
            return (($Value -is [string] -or $Value -is [int] -or $Value -is [long]) -and ($candidates -ccontains $text))
        }
        'recap_date' {
            # Date the weekly recap ran: process metadata, valid only on/after the record date.
            if ($Value -isnot [string] -or -not (Test-KnowledgeIsDate $Value)) { return $false }
            return ([string]::CompareOrdinal($Value, $date) -ge 0)
        }
    }
    return $false
}

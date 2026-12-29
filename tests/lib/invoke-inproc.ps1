# Runs a script in the current process instead of a `pwsh -NoProfile -File`
# child. A child pwsh costs 1-3 s to start on Windows, which dominated the
# suite's run time. The result mirrors what the child run gave the caller:
#   ExitCode - the script's `exit N`; 0 when it ends normally; 1 when it ends
#              with an uncaught error (as `pwsh -File` reports it)
#   Lines    - every output stream merged, as text, like `2>&1` on a child
#   Output   - the lines a child writes to stdout (all but errors)
#   Errors   - the lines a child writes to stderr (errors, uncaught or not)
# The caller's environment variables, location and console output encoding
# are restored afterwards. Other process-wide state (loaded types, static
# .NET settings) is shared, so this suits the repository's own scripts, not
# arbitrary ones.
# Keep a real child process where the process itself is under test (exit
# codes seen by a scheduler, environment isolation, nested children).

function ConvertTo-InProcessArguments {
    # Turns command-line style tokens ("-ConfigRoot", $path, "-Offline") into
    # named and positional arguments. Array splatting alone would pass
    # "-ConfigRoot" as a plain positional string.
    param([string]$Path, [object[]]$Arguments)
    $params = (Get-Command -Name $Path -CommandType ExternalScript).Parameters
    $named = @{}
    $positional = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $token = $Arguments[$i]
        if ($token -is [string] -and $token -match '^-([A-Za-z_][\w]*)(:(.*))?$') {
            $name = $Matches[1]
            $hit = @($params.Keys | Where-Object { $_ -ieq $name -or $params[$_].Aliases -icontains $name })
            if ($hit.Count -eq 0) { $hit = @($params.Keys | Where-Object { $_ -like "$name*" }) }
            if ($hit.Count -eq 1) {
                $p = $params[$hit[0]]
                if ($Matches[2]) { $named[$p.Name] = $Matches[3] }
                elseif ($p.SwitchParameter) { $named[$p.Name] = $true }
                else {
                    if ($i + 1 -ge $Arguments.Count) { throw "Invoke-ScriptInProcess: missing value for -$name" }
                    $named[$p.Name] = $Arguments[++$i]
                }
                continue
            }
        }
        $positional.Add($token)
    }
    return @{ Named = $named; Positional = $positional.ToArray() }
}

function Invoke-ScriptInProcess {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [object[]]$Arguments = @()
    )
    $bound = ConvertTo-InProcessArguments -Path $Path -Arguments $Arguments
    $named = $bound.Named
    $positional = $bound.Positional
    $savedEnv = [Environment]::GetEnvironmentVariables()
    $savedLocation = Get-Location
    $savedEncoding = [Console]::OutputEncoding
    $lines = [System.Collections.Generic.List[string]]::new()
    $output = [System.Collections.Generic.List[string]]::new()
    $errors = [System.Collections.Generic.List[string]]::new()
    $code = 0
    $global:LASTEXITCODE = 0
    try {
        & $Path @named @positional *>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) { $lines.Add([string]$_); $errors.Add([string]$_) }
            elseif ($_ -is [System.Management.Automation.WarningRecord]) { $lines.Add("WARNING: $($_.Message)"); $output.Add("WARNING: $($_.Message)") }
            elseif ($_ -is [string] -or $_ -is [System.Management.Automation.InformationRecord]) { $lines.Add([string]$_); $output.Add([string]$_) }
            else { foreach ($l in @($_ | Out-String -Stream)) { $lines.Add($l); $output.Add($l) } }
        }
        $code = [int]$global:LASTEXITCODE
    }
    catch {
        $lines.Add([string]$_)
        $errors.Add([string]$_)
        $code = 1
    }
    finally {
        $now = [Environment]::GetEnvironmentVariables()
        # [NullString]::Value: PowerShell turns a plain $null into "" for a string parameter, and newer .NET keeps a
        # variable set to "" instead of removing it (PowerShell 7.5+), so the variable would survive as empty.
        foreach ($k in $now.Keys) { if (-not $savedEnv.Contains($k)) { [Environment]::SetEnvironmentVariable($k, [NullString]::Value) } }
        foreach ($k in $savedEnv.Keys) { if ($now[$k] -ne $savedEnv[$k]) { [Environment]::SetEnvironmentVariable($k, $savedEnv[$k]) } }
        Set-Location -LiteralPath $savedLocation
        if ([Console]::OutputEncoding.CodePage -ne $savedEncoding.CodePage) { [Console]::OutputEncoding = $savedEncoding }
    }
    $global:LASTEXITCODE = $code
    return [pscustomobject]@{ ExitCode = $code; Lines = $lines.ToArray(); Output = $output.ToArray(); Errors = $errors.ToArray() }
}

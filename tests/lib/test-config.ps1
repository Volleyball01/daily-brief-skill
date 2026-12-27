# A valid personal config for tests: examples/config with ordinary Profile ids,
# because the shipped example itself is refused by every formal run.
#   example-osaka -> test-osaka, example-shanghai -> test-shanghai
function New-TestConfigRoot {
    param([Parameter(Mandatory = $true)][string]$Path)
    $source = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'examples/config'
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    foreach ($file in Get-ChildItem -LiteralPath $source -Recurse -File) {
        $relative = [IO.Path]::GetRelativePath($source, $file.FullName).Replace('example-', 'test-')
        $target = Join-Path $Path $relative
        New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
        [IO.File]::WriteAllText($target, [IO.File]::ReadAllText($file.FullName, $utf8).Replace('"id": "example-', '"id": "test-'), $utf8)
    }
    return $Path
}

# Test manifest for tests/run-tests.ps1. Every tests/test-*.ps1 is listed
# exactly once (tests/test-run-tests.ps1 checks this).
#
# Tier
#   Fast         seconds; static contracts, docs, small scripts
#   Integration  cross-script behavior; up to about half a minute
#   Slow         long end-to-end runs (servers, many scenarios)
#   -Mode Fast runs Fast; Integration runs Fast + Integration; Full runs all.
#
# Covers (optional)
#   Repo-relative wildcard patterns (PowerShell -like) of files this test
#   guards beyond the ones its source names. run-tests.ps1 -For already
#   finds a test when its source names the changed file, or names a script
#   that uses the changed file; Covers adds folders and shared inputs.
#
# Always (optional)
#   $true for whole-repository checks: added to every -For selection, but a
#   match on them alone does not stop the fall back to Integration.
#
# Serial (optional)
#   $true keeps the test out of -Parallel batches.
@{
    Tests = @(
        @{ Name = "test-brief-written"; Tier = "Fast" }
        @{ Name = "test-config-authority"; Tier = "Integration"; Covers = @("config/*", "examples/config/*", "prompt/*", "docs/*") }
        @{ Name = "test-config-gate"; Tier = "Integration"; Covers = @("examples/config/*", "scripts/lib/runtime-paths.ps1", "scripts/*") }
        @{ Name = "test-config-panel"; Tier = "Slow"; Covers = @("config/*", "examples/config/*", "scripts/settings/*") }
        @{ Name = "test-config-v2"; Tier = "Slow"; Covers = @("config/*", "examples/config/*", "prompt/*") }
        @{ Name = "test-config-validation"; Tier = "Integration"; Covers = @("scripts/settings/config-rules.json") }
        @{ Name = "test-daily-brief-optimization"; Tier = "Slow"; Covers = @("SKILL.md", "config/*", "examples/config/*", "prompt/*", "templates/*", "examples/*", "docs/*") }
        @{ Name = "test-doctor"; Tier = "Slow"; Covers = @("scripts/lib/*") }
        @{ Name = "test-documentation"; Tier = "Fast"; Covers = @("README.md", "SKILL.md", "docs/*", "prompt/*") }
        @{ Name = "test-email-theme"; Tier = "Fast"; Covers = @("email-theme/*", "tests/email-theme/*") }
        @{ Name = "test-jp-holidays"; Tier = "Fast"; Covers = @("scripts/lib/jp-holidays.ps1") }
        @{ Name = "test-knowledge-append"; Tier = "Slow" }
        @{ Name = "test-knowledge-contract"; Tier = "Fast"; Covers = @("docs/*knowledge*", "prompt/*") }
        @{ Name = "test-knowledge-validate"; Tier = "Integration" }
        @{ Name = "test-local-columns-check"; Tier = "Integration"; Covers = @("tests/lib/*") }
        @{ Name = "test-local-columns-fetch"; Tier = "Integration"; Covers = @("tests/fixtures/local-columns/*", "scripts/lib/weather-sources.ps1", "tests/lib/*") }
        @{ Name = "test-news-sources"; Tier = "Integration"; Covers = @("config/news-source-catalog.json") }
        @{ Name = "test-no-machine-paths"; Tier = "Fast"; Always = $true }
        @{ Name = "test-profile-switch"; Tier = "Integration"; Covers = @("examples/config/*") }
        @{ Name = "test-prompts-contract"; Tier = "Fast"; Covers = @("prompt/*", "docs/*") }
        @{ Name = "test-reminder-contract"; Tier = "Fast"; Covers = @("prompt/*", "config/*", "examples/config/*") }
        @{ Name = "test-run-tests"; Tier = "Integration"; Covers = @("tests/run-tests.ps1", "tests/test-groups.psd1", "tests/lib/*") }
        @{ Name = "test-runtime-paths"; Tier = "Integration"; Covers = @("runtime.local.example.json") }
        @{ Name = "test-seasonal-line"; Tier = "Integration"; Covers = @("config/seasonal/*", "scripts/lib/solar-terms.ps1", "scripts/lib/jp-holidays.ps1", "tests/lib/*") }
        @{ Name = "test-settings-engine"; Tier = "Integration"; Covers = @("scripts/settings/*", "config/*", "examples/config/*") }
        @{ Name = "test-settings-server"; Tier = "Slow"; Covers = @("scripts/settings/*", "config/*", "examples/config/*") }
        @{ Name = "test-settings-ui"; Tier = "Integration"; Covers = @("scripts/settings/*", "prompt/*") }
        @{ Name = "test-stage-context"; Tier = "Slow"; Covers = @("config/*", "examples/config/*", "tests/lib/*") }
        @{ Name = "test-stage2-3-contract"; Tier = "Fast" }
        @{ Name = "test-status-update-contract"; Tier = "Fast" }
        @{ Name = "test-validator-expression-guard"; Tier = "Integration" }
        @{ Name = "test-weekend-weather"; Tier = "Integration"; Covers = @("tests/fixtures/weekend-weather/*", "config/places/*", "scripts/lib/jp-holidays.ps1", "scripts/lib/weather-sources.ps1", "tests/lib/*") }
        @{ Name = "test-weather-extras"; Tier = "Slow"; Covers = @("tests/lib/*") }
        @{ Name = "test-weather-fetch"; Tier = "Integration"; Covers = @("tests/fixtures/weather-sources/*") }
        @{ Name = "test-weekly-mixed-profile"; Tier = "Integration"; Covers = @("examples/config/*", "prompt/weekly-runtime.md") }
        @{ Name = "test-weekly-paths"; Tier = "Integration" }
    )
}

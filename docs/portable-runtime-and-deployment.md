# Portable runtime and deployment

Stable architecture of how Daily Brief finds its machine state, checks its
environment and reads user preferences. GitHub Issue #37 is the living
roadmap; this document records the contracts that are implemented. README is
the user entry, `SKILL.md` the run contract for Agents.

## 1. Layers

```text
Core (platform-neutral)          config schema + Location Profiles, preference
                                 registry, prompts / workflow contract,
                                 validators, settings UI (HTML/CSS/JS),
                                 Doctor result schema, migration semantics
Machine runtime                  one runtime.local.json per user per machine
OS-specific glue                 runtime location roots, packaged-app checks,
                                 launcher (.cmd), browser launch, desktop
                                 notification, scheduler / tool discovery
Agent platforms (external)       run the stage prompts on a schedule; not
                                 controlled or integrated by this repository
```

Windows + PowerShell 7 is the reference implementation and the only platform
verified on real machines. Other platforms keep the same Core; their glue is
meant to be adapted by the user's own Agent (Issue #37 Phase C). Nothing here
claims macOS / Linux support.

Location Profiles (`config/profiles/<id>/`) answer *where the person is*
(timezone, weather places). The machine runtime answers *where data and
tools are on this computer*. Neither contains the other.

## 2. Machine runtime authority

### Location and resolution order

1. `DAILY_BRIEF_RUNTIME_CONFIG` - absolute path of the file. Explicit and
   final: if it is set and the file is missing, resolution fails; it never
   falls back.
2. The machine authority `<user home>/.daily-brief/runtime.local.json`
   (Windows `%USERPROFILE%\.daily-brief\runtime.local.json`).
3. Nothing else. Missing or invalid means `RUNTIME_CONFIG_ERROR` (exit 2);
   no guessing, no historical paths, no substitute directories.

Implemented once in `scripts/lib/runtime-paths.ps1`; `resolve-runtime.ps1`,
`send-if-ready.ps1`, `recover-daily-brief.ps1`, init, migration, Doctor and
the settings window all use it. The resolution JSON reports `local_config.path`,
`source` (`env:DAILY_BRIEF_RUNTIME_CONFIG` or `default:user-home`) and
`authority`.

### Why the user home

On Windows, packaged (MSIX) desktop apps run with file-system virtualization:
files they write under `%APPDATA%` / `%LOCALAPPDATA%` can be redirected to
`%LOCALAPPDATA%\Packages\<package>\LocalCache\...`, visible only to that
package. Processes the app starts (e.g. `pwsh` launched by an Agent) inherit
the package identity. The pre-#37 default `%APPDATA%\daily-brief\` therefore
produced the real incident: initialized from inside a packaged Agent, the
command reported success, but only that Agent could read the file.

The user home itself is not redirected, which is also why `~/.claude`,
`~/.codex` and `~/.hanako` are shared between packaged and unpackaged
processes. One relative path (`~/.daily-brief/`) on every platform keeps
documentation and Agent-assisted adaptation simple; XDG purity on Linux was
traded for that. The location is vendor-neutral: no Agent product appears in
the path or in the resolution logic.

### Results are verified, not assumed

`scripts/lib/machine-context.ps1` (OS glue) provides:

- execution context from the OS (`GetCurrentPackageFullName`): `packaged` /
  `unpackaged` / `not-applicable` / `unknown`. Not a guess about which
  vendor is running;
- a write guard: a packaged process may not write runtime state into
  `%APPDATA%` / `%LOCALAPPDATA%` (only reachable through an explicit
  override);
- a post-write check: where the OS says the file really is
  (`GetFinalPathNameByHandle`); a path inside a package's `LocalCache` is a
  failure.

`init-runtime.ps1` prints `AUTHORITY_PATH`, the execution context and an
`authority visibility` check, then resolves the full runtime. It is
idempotent (`UNCHANGED`), never overwrites a file that appears while it runs,
rewrites an existing file only with `-Update` (keeping
`runtime.local.json.<timestamp>.bak`), and stops with `LEGACY_RUNTIME_FOUND`
instead of starting a second, diverging config next to an old one
(`-IgnoreLegacy` to start fresh on purpose). `-CreateDataRoot` creates the
data directory only after every check passed.

### Test seam

`DAILY_BRIEF_TEST_ROOTS` names a JSON file replacing the OS folders
(`user_home`, `app_data`, `local_app_data`) and, optionally, the packaged
identity (`package_full_name`). Results built from it are marked simulated.
Tests use it so they never read or write the real home or AppData; a real
run should never have it set.

## 3. Migration

Pre-#37 locations, detected but never read as the runtime config:

| Kind | Path |
|------|------|
| `appdata` | `%APPDATA%\daily-brief\runtime.local.json` (Linux/macOS `~/.config/daily-brief/`) |
| `package-private` | `%LOCALAPPDATA%\Packages\<package>\LocalCache\Roaming\daily-brief\runtime.local.json` |

When the authority is missing and a legacy copy exists, the resolver error
names the copies and the migration command. `scripts/migrate-runtime.ps1`:

- dry run by default; `-Apply` copies; `-Json` emits `daily-brief/runtime-migration@1`;
- compares copies by settings (`schema_version`, `machine_id`, `data_root`,
  `tools.email_command`), ignoring timestamps and `_` comments;
- copies only when the target is absent and every legacy copy is valid and
  agrees, preferring the `appdata` copy; byte-for-byte, no-overwrite move,
  read back, validated, then resolved;
- fails closed (exit 1) on `conflict` (copies disagree, or the existing
  target differs), `legacy_invalid`, `target_invalid`, `target_exists`
  (appeared mid-way), `refused` (packaged process, redirected target);
- never deletes or edits legacy files; re-running reports `already_migrated`.

State machine: `nothing_to_migrate` / `no_legacy` / `already_migrated` /
`ready` (dry run) / `migrated` are exit 0; everything else needs a human or
Agent decision.

Production adoption is an explicit step: before the first scheduled run on
new code, run the migration (or init) on that machine and confirm with the
Doctor; until then every stage fails closed with the migration hint.

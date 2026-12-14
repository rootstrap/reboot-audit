# Contributing to RebootAudit

Thanks for helping. Issues and pull requests are welcome at https://github.com/rootstrap/reboot-audit.

## Ground rules

- **Read-only, always.** RebootAudit must never change a setting, write to a target, restart anything or store a credential. Remediation is printed guidance only. Pull requests that break this will not be merged.
- **Windows PowerShell 5.1 and PowerShell 7+.** No PowerShell 7-only syntax in the module (no `??`, `?.`, ternary, `ForEach-Object -Parallel`, etc.). PSScriptAnalyzer checks syntax compatibility with 5.1 and 7.0.
- **Mockable I/O.** Every remote, CIM, registry, event log and AD call goes through a small private wrapper in `src/RebootAudit/Private` (for example `Get-RebootAuditCimInstance`, `Invoke-RebootAuditCimMethod`, `Invoke-RebootAuditLdapSearch`), so tests can mock it. CI has no Windows fleet and no domain.
- **Small and typed.** One function per file, `[CmdletBinding()]`, typed parameters, comment-based help for public functions. Public functions live in `Public/` and are listed in the manifest `FunctionsToExport` and in `RebootAudit.psm1`.
- **ASCII in `.ps1` / `.psd1` files.** Windows PowerShell 5.1 reads files without a BOM as ANSI, so a stray non-ASCII character can break it.

## Development

Requirements: PowerShell 7+ (or Windows PowerShell 5.1), [Pester 5](https://pester.dev) and [PSScriptAnalyzer](https://github.com/PowerShell/PSScriptAnalyzer).

```powershell
Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -SkipPublisherCheck
Install-Module PSScriptAnalyzer -Scope CurrentUser

./build.ps1 -Task Lint      # PSScriptAnalyzer over src, tests, examples, tools and build.ps1
./build.ps1 -Task Test      # Pester tests
./build.ps1                 # both
./build.ps1 -Task Sample    # regenerate docs/sample-report.html from mocked data
./build.ps1 -Task Package   # out/RebootAudit-<version>.zip and .sha256
```

Lint and tests must pass with no warnings. Do not disable rules or skip tests to get green. CI runs lint and tests on ubuntu-latest (pwsh) and tests on windows-latest under both pwsh and Windows PowerShell 5.1.

If you change the HTML report, run `./build.ps1 -Task Sample` and commit the updated `docs/sample-report.html`.

## Pull requests

- One topic per pull request, with tests for the behavior you add or change.
- Update the README or `docs/usage.md` when a parameter, property or rule changes, and add a line under `Unreleased` in `CHANGELOG.md`.
- Describe how you tested it, especially anything you checked on real Windows hosts.

## Releasing (maintainers)

1. Move the `Unreleased` entries in `CHANGELOG.md` to a new version section and set `ModuleVersion` in `src/RebootAudit/RebootAudit.psd1` and the expected version in `tests/RebootAudit.Tests.ps1`.
2. Merge to `main`, then tag it: `git tag v0.1.0 && git push origin v0.1.0`.
3. The Release workflow runs the lint and tests, checks that the tag matches `ModuleVersion`, builds the zip and attaches it with its `.sha256` file to the GitHub release.

## Security

Please do not put exploit details in a public issue. Use GitHub private vulnerability reporting (Security tab) if it is available, or open an issue asking a maintainer for a private contact.

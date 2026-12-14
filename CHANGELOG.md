# Changelog

All notable changes to RebootAudit are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.0] - 2026-12-14

First public release.

### Added

- `Get-RebootAuditTarget`: targets from Active Directory (plain LDAP, OU, LDAP filter, stale / disabled / server filtering), text or CSV files, explicit names, or the local machine.
- `Get-RebootState`: per-host Fast Startup state, real boot history (Kernel-Boot event 27, Kernel-General 12/13, User32 1074), pending-reboot signals and patch context over CIM (WinRM, then DCOM), in parallel with a per-host timeout.
- `Measure-RebootRisk`: effective uptime (time since the last real restart), risk flags and severity per host, thresholds from parameters or a `.json` / `.psd1` config file.
- `Get-RebootRiskSummary`, `Export-RebootRiskBaseline` and `Compare-RebootRiskBaseline`: fleet summary (Fast Startup %, real cold-boot rate) and baseline diffs.
- `Invoke-RebootAudit`: one command for discovery, collection and analysis with CSV, JSON and self-contained HTML reports, and `-FailOn` for scheduled tasks and CI.
- `Get-RebootRemediation`: printed guidance for GPO, powercfg, Intune, registry and restart deadlines (never applied).
- `Get-RebootAuditInfo`: module name, version and read-only mode.
- README, usage reference, sample HTML report, example config and scheduled-task script, CONTRIBUTING.
- PowerShell Gallery-ready manifest and a release workflow that tests, zips and attaches the module to the GitHub release on `v*` tags.

[Unreleased]: https://github.com/rootstrap/reboot-audit/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/rootstrap/reboot-audit/releases/tag/v0.1.0

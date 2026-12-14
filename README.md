# reboot-audit

Created using [Rootshift](https://rootshift.ai), by [Rootstrap](https://www.rootstrap.com).

Free, read-only PowerShell audit of Windows Fast Startup, real (cold) boot history and pending reboots across a fleet, so patches that need a restart actually land.

Work in progress, built in the open with Rootshift. Inspired by [this r/sysadmin thread](https://www.reddit.com/r/sysadmin/comments/1ykavdk/).

## Usage

```powershell
Import-Module ./src/RebootAudit/RebootAudit.psd1

# Targets: local machine (default), explicit names, a text/CSV file, or Active Directory (LDAP, no RSAT needed)
Get-RebootAuditTarget
Get-RebootAuditTarget -ComputerName PC1, pc2.contoso.com
Get-RebootAuditTarget -Path .\computers.csv
Get-RebootAuditTarget -SearchBase 'OU=Workstations,DC=contoso,DC=com' -StaleDays 30
```

AD discovery skips disabled accounts, accounts that have not logged on within `-StaleDays` (default 90, `0` turns this off) and servers (add them back with `-IncludeServers`). `-WorkstationsOnly` keeps only Windows client OS accounts. Names that you list yourself are never filtered out.

### Collect reboot state

```powershell
# Local machine, explicit names, or targets piped from Get-RebootAuditTarget
Get-RebootState
Get-RebootState -ComputerName PC1, PC2 -Credential (Get-Credential) -HistoryDays 30
Get-RebootAuditTarget -SearchBase 'OU=Workstations,DC=contoso,DC=com' |
    Get-RebootState -ThrottleLimit 32 -TimeoutSeconds 300 |
    Export-Csv -Path .\reboot-state.csv -NoTypeInformation
```

`Get-RebootState` returns one `RebootAudit.State` object per host (times in UTC):

| Area | Properties |
| --- | --- |
| Status | `Status` (OK / Unreachable / AccessDenied / Error), `Message`, `Transport` (Wsman / Dcom / Local) |
| Fast Startup | `HiberbootEnabled`, `HiberbootPolicy` (GPO), `HibernateEnabled`, `FastStartupEnabled` |
| Boot history (`-HistoryDays`, default 60) | `LastBootUpTime`, `ReportedUptimeDays`, `LastColdBoot`, `LastFastStartupBoot`, `LastHibernateResume`, `LastBootType`, `ColdBootCount`, `FastStartupBootCount`, `HibernateResumeCount` (Kernel-Boot event 27), `LastKernelStart` / `LastKernelShutdown` (Kernel-General 12/13), `RestartInitiatedCount`, `ShutdownInitiatedCount`, `LastRestartInitiated`, `LastShutdownInitiated` (User32 1074), `BootEvents`, `ShutdownEvents` |
| Pending reboot | `RebootPending`, `CbsRebootPending`, `WindowsUpdateRebootRequired`, `PendingFileRenameOperations`, `PendingComputerRename`, `PendingDomainJoin`, `ConfigMgrRebootPending`, `RebootPendingSince` |
| Patch context | `OSCaption`, `OSBuildNumber`, `OSUBR`, `LatestHotFixId`, `LatestHotFixInstalledOn` |

Signals are `$true`, `$false` or `$null` (could not be read, listed in `Message`). Hosts are read with CIM over WinRM, falling back to CIM over DCOM; the local machine is read without remoting. Registry values come from `StdRegProv` and events from `Win32_NTLogEvent` over the same connection, so no extra firewall rules are needed. Hosts run in parallel (`-ThrottleLimit`, default 16) with a per-host `-TimeoutSeconds` (default 300). The credential is only passed to the CIM session and is never stored. Nothing is changed on the hosts.

### Analyze: effective uptime, risk flags, fleet summary, baseline diff

```powershell
$risks = Get-RebootAuditTarget -SearchBase 'OU=Workstations,DC=contoso,DC=com' | Get-RebootState | Measure-RebootRisk
$risks | Where-Object Severity -in 'High', 'Medium' | Sort-Object EffectiveUptimeDays -Descending
$risks | Get-RebootRiskSummary -Top 20

# Thresholds: parameters win over a .json or .psd1 config file, which wins over the defaults (7 / 14 days)
$states | Measure-RebootRisk -ConfigPath .\thresholds.json -NoRealRestartDays 30

# Baseline now, diff later
$risks | Export-RebootRiskBaseline -Path .\baseline.json
$later | Measure-RebootRisk | Compare-RebootRiskBaseline -BaselinePath .\baseline.json | Where-Object Change -in 'NewOffender', 'Worse', 'Fixed'
```

`Measure-RebootRisk` returns one `RebootAudit.Risk` per host. Ages are measured from the time the host was read (`CollectedAt`):

- `EffectiveUptimeDays`: days since the last **real** restart, meaning the newest cold boot or restart (Kernel-Boot event 27, type 0x0). If no cold boot was logged in the history window, it shows the age of the oldest boot the log still proves (the oldest boot event read, or `LastBootUpTime` if older) as a minimum (`EffectiveUptimeIsMinimum`); the window length is not assumed, because the System log may have wrapped inside it. `ReportedUptimeDays` (from `LastBootUpTime`) is kept for comparison.
- Flags (`$true` / `$false` / `$null` when unknown): `FastStartupEnabled`, `PendingReboot`, `PendingRebootOverDays` (`-PendingRebootDays`, default 7), `NoRealRestartInDays` (`-NoRealRestartDays`, default 14; unknown when only a minimum uptime below the threshold is known), `PatchedButNotRebooted` (the newest hotfix was installed on a later day than the last real restart; `InstalledOn` is a local date and restart times are UTC, so a restart within the host's UTC offset of midnight can be off by a day), and `HibernateDisabled` (informational only: Fast Startup cannot run).
- `Severity`: **High** = the reboot has been pending too long, or there has been no real restart for too long while a reboot is pending or a hotfix waits for a restart. **Medium** = any one of `NoRealRestartInDays`, `PatchedButNotRebooted` or `PendingReboot`. **Low** = Fast Startup on. **OK** = no risk flag. **Unknown** = the host could not be read.

`Get-RebootRiskSummary` reports hosts scanned / OK / failed, % with Fast Startup on, the fleet real cold-boot rate (cold boots / all event-27 boots, hibernate resumes included), the count of hosts per flag and severity, and the top offenders by effective uptime. `Compare-RebootRiskBaseline` labels each host `NewOffender`, `Fixed`, `Worse`, `Improved`, `StillOffender`, `OK`, `Unknown` (unreachable now) or `NotScanned`. An offender is a host with severity Low or higher. Unreachable and missing hosts are never counted as fixed.

### One command: reports and CI-style checks

```powershell
# Discovery + collection + analysis, then CSV / JSON / HTML into one folder
Invoke-RebootAudit -SearchBase 'OU=Workstations,DC=contoso,DC=com' -OutputPath C:\Reports\RebootAudit

# Scheduled task / CI check: reports are written first, then the command fails when any host is High
Invoke-RebootAudit -Path .\pcs.txt -HistoryDays 30 -NoRealRestartDays 21 -FailOn High
```

`Invoke-RebootAudit` takes the main parameters of `Get-RebootAuditTarget` (`-ComputerName`, `-Path`, `-ActiveDirectory`, `-SearchBase`, `-LdapFilter`, `-StaleDays`, `-IncludeServers`, `-WorkstationsOnly`), `Get-RebootState` (`-Credential`, `-HistoryDays`, `-ThrottleLimit`, `-TimeoutSeconds`) and `Measure-RebootRisk` (`-PendingRebootDays`, `-NoRealRestartDays`, `-ConfigPath`). It writes to `-OutputPath` (default `.\RebootAudit-<yyyyMMdd-HHmmss>`):

- `reboot-audit.csv`: one row per host with severity, flags, effective and reported uptime, Fast Startup values, each pending-reboot signal and patch context. Dates are ISO 8601 UTC.
- `reboot-audit.json`: everything: run metadata, thresholds, fleet summary and the full risk and state objects per host, boot and shutdown events included.
- `reboot-audit.html`: a single self-contained file (no CDN or other external assets) with summary cards (Fast Startup %, real cold-boot rate, pending reboots, no real restart, severities), a sortable host table and per-host details.

It returns a `RebootAudit.AuditResult` with the file paths, the summary and the risks. With `-FailOn Low|Medium|High`, it throws a terminating error (ErrorId `RebootAudit.FailOn`) when any host has that severity or a higher one, after the reports are written; run from `pwsh -File` / `powershell -File`, the exit code is then 1. Hosts that could not be read never trip `-FailOn`; check `Summary.HostsFailed` for those. The credential is never written to the reports.

### Remediation guidance (printed, never applied)

```powershell
Get-RebootRemediation                                   # readable text
Get-RebootRemediation -Topic Intune -Format Object      # objects; .Sample holds the script sample
```

Covers the GPO (Computer Configuration > Administrative Templates > System > Shutdown > Require use of fast startup = Disabled) and its caveats, `powercfg /h off` notes, the Intune Settings catalog setting with a detection / remediation script sample, the `HiberbootEnabled` registry values and restart deadline policies. RebootAudit only prints this guidance; it runs none of it.

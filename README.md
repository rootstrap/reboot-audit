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

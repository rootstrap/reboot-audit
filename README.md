# reboot-audit

Created using [Rootshift](https://rootshift.ai), by [Rootstrap](https://www.rootstrap.com).

Free, read-only PowerShell audit of Windows Fast Startup, real (cold) boot history and pending reboots across a fleet, so patches that need a restart actually land.

## What it does and why

Users click **Shut down** every evening and think the PC restarted. With Fast Startup on (`HiberbootEnabled = 1`, the Windows client default) that shutdown is really a hibernation of the kernel session: the next boot resumes the same kernel. So:

- kernel and driver updates that wait for a restart stay pending for weeks, and the machine stays exposed;
- Group Policy computer processing and startup scripts that only run at a real boot are skipped;
- `LastBootUpTime` looks recent, yet the real uptime is 47 days, and reboot-pending flags pile up.

RebootAudit measures this across a fleet and gives you numbers you can show to security and auditors:

- **Fast Startup state** per host (local setting, GPO policy, hibernation on or off).
- **Real boot history** from the System event log: Kernel-Boot event 27 tells a cold boot from a Fast Startup boot or a hibernate resume. From that you get the *effective* uptime (time since the last real restart) and the fleet's real cold-boot rate.
- **Pending reboots** from every common signal (CBS, Windows Update, pending file renames, computer rename, domain join, ConfigMgr) and how long they have been pending.
- **Risk flags and a severity** per host, a fleet summary, baseline diffs over time, and CSV / JSON / self-contained HTML reports.
- **Remediation guidance** (GPO, Intune, registry, restart deadlines) printed for you to review. RebootAudit never applies it.

See a [sample HTML report](docs/sample-report.html) built from mocked data (download the file and open it in a browser).

## Quickstart

Install from a release zip (Windows PowerShell 5.1 or PowerShell 7+):

```powershell
# Download RebootAudit-<version>.zip from https://github.com/rootstrap/reboot-audit/releases, then:
Unblock-File -Path .\RebootAudit-0.1.0.zip
$modules = Join-Path -Path ([Environment]::GetFolderPath('MyDocuments')) -ChildPath 'WindowsPowerShell\Modules'   # PowerShell 7: 'PowerShell\Modules'
Expand-Archive -Path .\RebootAudit-0.1.0.zip -DestinationPath $modules
Import-Module RebootAudit
```

Each release also has a `.sha256` file; compare it with `(Get-FileHash .\RebootAudit-0.1.0.zip).Hash`.

Or from source:

```powershell
git clone https://github.com/rootstrap/reboot-audit.git
Import-Module .\reboot-audit\src\RebootAudit\RebootAudit.psd1
```

Then one command audits the targets and writes the reports:

```powershell
Invoke-RebootAudit -SearchBase 'OU=Workstations,DC=contoso,DC=com' -OutputPath C:\Reports\RebootAudit
```

Open `reboot-audit.html` in the output folder. `reboot-audit.csv` and `reboot-audit.json` hold the same data for Excel, Power BI or your SIEM.

## Requirements and permissions

- **PowerShell**: Windows PowerShell 5.1 or PowerShell 7+ on the machine that runs the audit. Targets are Windows 10 / 11 (servers are skipped by AD discovery unless `-IncludeServers`).
- **Admin on the targets**: the account running the audit (or `-Credential`) must be a local administrator on each target, to read the registry over WMI (`StdRegProv`) and the System event log. For the local machine, run it from an elevated session so every value can be read.
- **WinRM or DCOM reachable**: hosts are read with CIM over WinRM (TCP 5985) and, if that fails, CIM over DCOM (RPC, TCP 135 + dynamic ports). No agent and no extra firewall rules beyond one of these.
- **Event Log read**: the System log (Kernel-Boot 27, Kernel-General 12/13, User32 1074) must be readable over WMI, which local admins can do. Keep the System log large enough to cover `-HistoryDays` (default 60).
- **Active Directory discovery** (`-SearchBase`, `-ActiveDirectory`, `-LdapFilter`): any domain account that can read computer objects. Plain LDAP, no RSAT or ActiveDirectory module needed.

## Examples

```powershell
# Local machine (elevated session)
Invoke-RebootAudit

# An OU, skipping computers that have not logged on in 30 days
Invoke-RebootAudit -SearchBase 'OU=Workstations,DC=contoso,DC=com' -StaleDays 30 -OutputPath C:\Reports\RebootAudit

# From a file (one name per line, or a CSV with a ComputerName column), with a separate admin account
Invoke-RebootAudit -Path .\computers.txt -Credential (Get-Credential CONTOSO\pc-auditor)

# With a config file for the thresholds (parameters still win over the file)
Invoke-RebootAudit -Path .\computers.txt -ConfigPath .\thresholds.json
```

Example files: [examples/computers.txt](examples/computers.txt), [examples/thresholds.json](examples/thresholds.json) and [examples/thresholds.psd1](examples/thresholds.psd1). The config file only takes `PendingRebootDays` (default 7) and `NoRealRestartDays` (default 14).

Baseline diff: save today's results, compare next week's run, and see who got worse or got fixed.

```powershell
$risks = Get-RebootAuditTarget -SearchBase 'OU=Workstations,DC=contoso,DC=com' | Get-RebootState | Measure-RebootRisk
$risks | Export-RebootRiskBaseline -Path .\baseline.json

# A week later
Get-RebootAuditTarget -SearchBase 'OU=Workstations,DC=contoso,DC=com' | Get-RebootState | Measure-RebootRisk |
    Compare-RebootRiskBaseline -BaselinePath .\baseline.json |
    Where-Object Change -in 'NewOffender', 'Worse', 'Fixed'
```

Scheduled task with `-FailOn`: the reports are written first, then the run fails (exit code 1 with `-File`) when any host is at that severity or higher, so the task history or CI job turns red. [examples/Invoke-ScheduledRebootAudit.ps1](examples/Invoke-ScheduledRebootAudit.ps1) is a ready wrapper; copy it with `thresholds.json` (optional) to `C:\RebootAudit\`. Run it as an account that is admin on the targets, such as a gMSA, so no password is stored:

```powershell
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -File C:\RebootAudit\Invoke-ScheduledRebootAudit.ps1 -SearchBase "OU=Workstations,DC=contoso,DC=com" -FailOn High'
$trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday -At 7am
$principal = New-ScheduledTaskPrincipal -UserId 'CONTOSO\svc-rebootaudit$' -LogonType Password
Register-ScheduledTask -TaskName 'RebootAudit weekly' -Action $action -Trigger $trigger -Principal $principal
```

The [usage reference](docs/usage.md) covers every command, property, flag and severity rule.

### Severity at a glance

| Severity | Meaning |
| --- | --- |
| High | A reboot has been pending too long, or no real restart for too long while a reboot is pending or a hotfix waits for a restart. |
| Medium | One of: no real restart in `NoRealRestartDays`, patched but not rebooted, or a reboot is pending. |
| Low | Fast Startup is on, nothing else. |
| OK | No risk flag. |
| Unknown | The host could not be read (listed in the summary as failed). |

## Security notes

- **Read-only.** RebootAudit only reads: registry values and WMI classes through CIM, the System event log, and AD computer objects. It changes no setting, writes nothing on the targets, and never restarts, shuts down or logs off anything.
- **No credential storage.** `-Credential` is only passed to the CIM session for the run. It is never written to disk, to the reports or to the baseline. For scheduled runs use a gMSA or the task's own account rather than a saved password.
- **Reports contain inventory data** (host names, OS builds, hotfix IDs, pending-reboot state). Store them like any other asset inventory.
- **Self-contained HTML**: no CDN, script or font is loaded from the internet, and every value is HTML-encoded.
- **Remediation is text only.** `Get-RebootRemediation` prints guidance and sample scripts; it runs none of them.

## How to remediate

```powershell
Get-RebootRemediation                                   # all topics as readable text
Get-RebootRemediation -Topic GroupPolicy, ScheduledRestart
Get-RebootRemediation -Topic Intune -Format Object | Select-Object -ExpandProperty Sample
```

Topics: **GroupPolicy** (Computer Configuration > Administrative Templates > System > Shutdown > Require use of fast startup = Disabled, and its caveats), **PowerCfg** (`powercfg /h off` notes), **Intune** (Settings catalog setting plus a detection / remediation script sample), **Registry** (the `HiberbootEnabled` values) and **ScheduledRestart** (restart deadline policies so pending updates get their restart). Review and test the guidance, then deploy it with your own tools.

## Known limitations

- **Event log retention.** Boot history only goes back as far as the System log does. If no cold boot is left in the log, the effective uptime is a minimum (shown as `>=` / `EffectiveUptimeIsMinimum`), and some flags stay unknown.
- **Hotfix dates are days, not times.** `InstalledOn` is a local date and restart times are UTC, so "patched but not rebooted" can be off by a day for a restart near midnight within the host's UTC offset.
- **Unreachable hosts** (offline, firewalled, access denied) are reported as `Unknown` and never trip `-FailOn`. Check `Summary.HostsFailed` or the `Status` column.
- **Windows only.** Collection needs CIM over WinRM or DCOM from a Windows machine; on Linux or macOS the module is only useful for tests and for analyzing saved results.
- **Pending-reboot signals are heuristics** used by Windows and ConfigMgr; a third-party patch tool with its own reboot flag is not detected.
- **Not on the PowerShell Gallery yet.** The manifest is Gallery-ready; for now install from a release zip or from source.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and the [CHANGELOG](CHANGELOG.md).

## Inspiration

Built for the r/sysadmin thread [Windows Fast Startup is still treated like a helpdesk joke instead of a massive security blind spot](https://www.reddit.com/r/sysadmin/comments/1ykavdk/), where one commenter's dashboard on Kernel-Boot event 27 showed a real cold-boot rate of 8%. RebootAudit gives every admin that measurement for free.

## License

[MIT](LICENSE)

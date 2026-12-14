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

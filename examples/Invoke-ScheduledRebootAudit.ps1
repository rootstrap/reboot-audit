<#
.SYNOPSIS
    Example wrapper for a scheduled task or CI job: audit an OU, keep dated reports, fail on High.
.DESCRIPTION
    Run it with 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File' (or 'pwsh -File') under an
    account that is a local administrator on the targets (for example a gMSA), so no password is
    stored anywhere. Reports go to a dated folder under -ReportRoot. The exit code is 1 when any
    host is at -FailOn or higher, and 0 otherwise, so the task history or CI job shows the result.
    Read-only: the targets are only read, nothing is changed or restarted.
.EXAMPLE
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\RebootAudit\Invoke-ScheduledRebootAudit.ps1 -SearchBase 'OU=Workstations,DC=contoso,DC=com'
#>
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$SearchBase = 'OU=Workstations,DC=contoso,DC=com',

    [ValidateNotNullOrEmpty()]
    [string]$ReportRoot = 'C:\Reports\RebootAudit',

    [ValidateNotNullOrEmpty()]
    [string]$ConfigPath = (Join-Path -Path $PSScriptRoot -ChildPath 'thresholds.json'),

    [ValidateSet('Low', 'Medium', 'High')]
    [string]$FailOn = 'High'
)

$ErrorActionPreference = 'Stop'
Import-Module -Name RebootAudit

$stamp = (Get-Date).ToString('yyyy-MM-dd_HHmm')
$auditArgs = @{
    SearchBase = $SearchBase
    OutputPath = Join-Path -Path $ReportRoot -ChildPath $stamp
    FailOn     = $FailOn
}
# Use the thresholds file when it was copied next to this script; otherwise the defaults (7 / 14 days).
if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) { $auditArgs.ConfigPath = $ConfigPath }
# Throws (exit code 1) after the reports are written when a host is at $FailOn or higher.
$result = Invoke-RebootAudit @auditArgs
Write-Output "Report: $($result.HtmlPath)"

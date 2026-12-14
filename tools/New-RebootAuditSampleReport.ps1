<#
.SYNOPSIS
    Writes the sample HTML report (docs/sample-report.html) from mocked data.
.DESCRIPTION
    Builds RebootAudit.State objects for fictional hosts (contoso.com) and renders them through
    the same Measure-RebootRisk, Get-RebootRiskSummary and HTML code that Invoke-RebootAudit uses.
    No host is contacted: nothing is read from this machine or the network. Times are fixed, so
    the output only changes when the module or this script changes.
.PARAMETER Path
    Output file. Default: docs/sample-report.html in the repository.
.EXAMPLE
    ./tools/New-RebootAuditSampleReport.ps1
#>
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$Path = (Join-Path -Path $PSScriptRoot -ChildPath '../docs/sample-report.html')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$manifestPath = Join-Path -Path $PSScriptRoot -ChildPath '../src/RebootAudit/RebootAudit.psd1'
$module = Import-Module -Name $manifestPath -Force -PassThru

$html = & $module {
    $now = [datetime]::SpecifyKind([datetime]'2026-12-14T09:00:00', [System.DateTimeKind]::Utc)
    $base = @{
        CollectedAt             = $now
        HistoryDays             = 60
        Transport               = 'Wsman'
        OSCaption               = 'Microsoft Windows 11 Enterprise'
        OSBuildNumber           = '26100'
        OSUBR                   = 2605
        HiberbootEnabled        = 0
        HibernateEnabled        = $true
        FastStartupEnabled      = $false
        LastBootUpTime          = $now.AddDays(-3).AddHours(-2)
        LastColdBoot            = $now.AddDays(-3).AddHours(-2)
        LastBootType            = 'Cold'
        ColdBootCount           = 12
        FastStartupBootCount    = 0
        HibernateResumeCount    = 0
        RebootPending           = $false
        CbsRebootPending        = $false
        WindowsUpdateRebootRequired = $false
        PendingFileRenameOperations = $false
        PendingComputerRename   = $false
        PendingDomainJoin       = $false
        LatestHotFixId          = 'KB5048667'
        LatestHotFixInstalledOn = $now.Date.AddDays(-5)
    }

    # Each entry: name, status, message, changes to $base (the leading comma keeps each entry an array).
    $hosts = @(
        , @('WS-ACCT-01.contoso.com', 'OK', $null, @{})
        , @('WS-ACCT-02.contoso.com', 'OK', $null, @{
                HiberbootEnabled = 1; FastStartupEnabled = $true; LastBootType = 'FastStartup'
                LastBootUpTime = $now.AddDays(-1).AddHours(-5); LastColdBoot = $now.AddDays(-9)
                LastFastStartupBoot = $now.AddDays(-1).AddHours(-5); ColdBootCount = 2; FastStartupBootCount = 7
                LatestHotFixInstalledOn = $now.Date.AddDays(-12)
            })
        , @('WS-SALES-07.contoso.com', 'OK', $null, @{
                HiberbootEnabled = 1; FastStartupEnabled = $true; LastBootType = 'FastStartup'
                LastBootUpTime = $now.AddHours(-20); LastColdBoot = $now.AddDays(-47).AddHours(-3)
                LastFastStartupBoot = $now.AddHours(-20); ColdBootCount = 1; FastStartupBootCount = 31
                RebootPending = $true; CbsRebootPending = $true; WindowsUpdateRebootRequired = $true
                RebootPendingSince = $now.AddDays(-19); RebootPendingSinceSource = 'WindowsUpdate'
                LatestHotFixId = 'KB5048667'; LatestHotFixInstalledOn = $now.Date.AddDays(-19)
            })
        , @('WS-SALES-11.contoso.com', 'OK', $null, @{
                HiberbootEnabled = 1; FastStartupEnabled = $true; LastBootType = 'FastStartup'
                LastBootUpTime = $now.AddDays(-2); LastColdBoot = $now.AddDays(-23)
                LastFastStartupBoot = $now.AddDays(-2); ColdBootCount = 1; FastStartupBootCount = 14
                LatestHotFixId = 'KB5048667'; LatestHotFixInstalledOn = $now.Date.AddDays(-12)
            })
        , @('WS-HR-03.contoso.com', 'OK', $null, @{
                RebootPending = $true; PendingFileRenameOperations = $true
                RebootPendingSince = $now.AddDays(-2); RebootPendingSinceSource = 'PendingFileRenameOperations'
            })
        , @('WS-DEV-21.contoso.com', 'OK', $null, @{
                HiberbootEnabled = 1; HiberbootPolicy = 1; FastStartupEnabled = $true; LastBootType = 'FastStartup'
                LastBootUpTime = $now.AddDays(-4); LastColdBoot = $null; LastFastStartupBoot = $now.AddDays(-4)
                ColdBootCount = 0; FastStartupBootCount = 22; HibernateResumeCount = 3
                BootEvents = @([pscustomobject]@{ TimeCreated = $now.AddDays(-58); BootType = 'FastStartup' })
            })
        , @('WS-LAB-02.contoso.com', 'OK', $null, @{
                HiberbootEnabled = 1; HibernateEnabled = $false; FastStartupEnabled = $false; Transport = 'Dcom'
                LastBootUpTime = $now.AddDays(-6); LastColdBoot = $now.AddDays(-6); ColdBootCount = 8
                LatestHotFixInstalledOn = $now.Date.AddDays(-12)
            })
        , @('WS-KIOSK-05.contoso.com', 'Unreachable', 'WinRM and DCOM both failed: the RPC server is unavailable.', @{ HistoryDays = 60 })
    )

    $states = foreach ($entry in $hosts) {
        $data = $base.Clone()
        if ($entry[1] -ne 'OK') { $data = @{ HistoryDays = 60; CollectedAt = $now } }
        foreach ($key in $entry[3].Keys) { $data[$key] = $entry[3][$key] }
        ConvertTo-RebootAuditState -ComputerName $entry[0] -Status $entry[1] -Message $entry[2] -Data $data
    }

    $risks = @($states | Measure-RebootRisk)
    $summary = $risks | Get-RebootRiskSummary -Top 10
    $rows = @(foreach ($risk in $risks) {
            $state = $states | Where-Object { $_.ComputerName -eq $risk.ComputerName } | Select-Object -First 1
            ConvertTo-RebootAuditReportRow -Risk $risk -State $state
        })
    $metadata = [ordered]@{
        GeneratedAt       = Format-RebootAuditValue -Value $now
        ModuleVersion     = [string](Get-RebootAuditModuleVersion)
        PendingRebootDays = 7
        NoRealRestartDays = 14
        HistoryDays       = 60
        FailOn            = $null
    }
    ConvertTo-RebootAuditHtml -Row $rows -Summary $summary -Metadata $metadata
}

$fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
$folder = Split-Path -Path $fullPath -Parent
if (-not (Test-Path -LiteralPath $folder -PathType Container)) { $null = New-Item -Path $folder -ItemType Directory -Force }
Set-Content -LiteralPath $fullPath -Value $html -Encoding UTF8
Get-Item -LiteralPath $fullPath

function ConvertTo-RebootAuditState {
    <#
    .SYNOPSIS
        Builds a RebootAudit.State object with the full, stable property set.
    .DESCRIPTION
        Every host gets the same properties whatever its Status, so results can be exported to CSV
        and analyzed together. Properties that were not collected are $null; times are UTC.
    #>
    [CmdletBinding()]
    [OutputType('RebootAudit.State')]
    param(
        [Parameter(Mandatory)]
        [string]$ComputerName,

        [Parameter(Mandatory)]
        [ValidateSet('OK', 'Unreachable', 'AccessDenied', 'Error')]
        [string]$Status,

        [AllowNull()]
        [AllowEmptyString()]
        [string]$Message,

        [hashtable]$Data = @{}
    )

    $names = @(
        'Transport', 'CollectedAt',
        'OSCaption', 'OSBuildNumber', 'OSUBR', 'LatestHotFixId', 'LatestHotFixInstalledOn',
        'HiberbootEnabled', 'HiberbootPolicy', 'HibernateEnabled', 'FastStartupEnabled',
        'LastBootUpTime', 'ReportedUptimeDays',
        'HistoryDays', 'LastColdBoot', 'LastFastStartupBoot', 'LastHibernateResume', 'LastBootType',
        'ColdBootCount', 'FastStartupBootCount', 'HibernateResumeCount',
        'LastKernelStart', 'LastKernelShutdown',
        'RestartInitiatedCount', 'ShutdownInitiatedCount', 'LastRestartInitiated', 'LastShutdownInitiated',
        'RebootPending', 'CbsRebootPending', 'WindowsUpdateRebootRequired', 'PendingFileRenameOperations',
        'PendingComputerRename', 'PendingDomainJoin', 'ConfigMgrRebootPending',
        'RebootPendingSince', 'RebootPendingSinceSource'
    )

    $state = [ordered]@{
        PSTypeName   = 'RebootAudit.State'
        ComputerName = $ComputerName
        Status       = $Status
        Message      = $null
    }
    if ($Message) { $state.Message = $Message }
    foreach ($name in $names) {
        $state[$name] = $null
        if ($Data.ContainsKey($name)) { $state[$name] = $Data[$name] }
    }
    if ($null -eq $state.CollectedAt) { $state.CollectedAt = [datetime]::UtcNow }
    $state.BootEvents = @()
    $state.ShutdownEvents = @()
    if ($Data.ContainsKey('BootEvents')) { $state.BootEvents = @($Data.BootEvents) }
    if ($Data.ContainsKey('ShutdownEvents')) { $state.ShutdownEvents = @($Data.ShutdownEvents) }
    [pscustomobject]$state
}

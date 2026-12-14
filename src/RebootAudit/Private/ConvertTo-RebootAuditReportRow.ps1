function ConvertTo-RebootAuditReportRow {
    <#
    .SYNOPSIS
        Builds the flat per-host report row (CSV columns) from a risk and its state.
    .DESCRIPTION
        Values come from the RebootAudit.Risk object, or from the RebootAudit.State object for
        the columns the risk does not carry. Every value is report text (see Format-RebootAuditValue).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [object]$Risk,

        [AllowNull()]
        [object]$State
    )

    $columns = @(
        'ComputerName', 'Status', 'Severity', 'Flags',
        'EffectiveUptimeDays', 'EffectiveUptimeIsMinimum', 'EffectiveUptimeSource', 'ReportedUptimeDays',
        'LastRealRestart', 'LastBootUpTime', 'LastBootType',
        'FastStartupEnabled', 'HiberbootEnabled', 'HiberbootPolicy', 'HibernateEnabled',
        'PendingReboot', 'PendingRebootSince', 'PendingRebootDays', 'PendingRebootOverDays',
        'NoRealRestartInDays', 'PatchedButNotRebooted',
        'CbsRebootPending', 'WindowsUpdateRebootRequired', 'PendingFileRenameOperations',
        'PendingComputerRename', 'PendingDomainJoin', 'ConfigMgrRebootPending',
        'LatestHotFixId', 'LatestHotFixInstalledOn',
        'ColdBootCount', 'FastStartupBootCount', 'HibernateResumeCount', 'BootCount',
        'OSCaption', 'OSBuildNumber', 'OSUBR', 'Transport', 'CollectedAt', 'Message'
    )

    $row = [ordered]@{}
    foreach ($column in $columns) {
        $source = $State
        if ($null -ne $Risk.PSObject.Properties[$column]) { $source = $Risk }
        $row[$column] = Format-RebootAuditValue -Value (Get-RebootAuditPropertyValue -InputObject $source -Name $column)
    }
    [pscustomobject]$row
}

function Get-RebootAuditEventLogEntry {
    <#
    .SYNOPSIS
        Reads System event log entries of one provider through Win32_NTLogEvent (internal wrapper, mocked in tests).
    .DESCRIPTION
        Win32_NTLogEvent goes through the same CIM session (WinRM, DCOM or local) as everything
        else, so no extra firewall rule or transport is needed. Filters on provider (SourceName),
        event IDs and time, because other providers also log IDs such as 12, 13 and 27.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [AllowNull()]
        [object]$CimSession,

        [Parameter(Mandatory)]
        [string]$SourceName,

        [Parameter(Mandatory)]
        [int[]]$EventCode,

        [Parameter(Mandatory)]
        [datetime]$After,

        [ValidateRange(1, 86400)]
        [int]$OperationTimeoutSec = 300
    )

    $filter = Get-RebootAuditEventLogFilter -SourceName $SourceName -EventCode $EventCode -After $After
    Get-RebootAuditCimInstance -CimSession $CimSession -ClassName 'Win32_NTLogEvent' -Filter $filter -Property @('TimeGenerated', 'EventCode', 'SourceName', 'InsertionStrings', 'Message') -OperationTimeoutSec $OperationTimeoutSec
}

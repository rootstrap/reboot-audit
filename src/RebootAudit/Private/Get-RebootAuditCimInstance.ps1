function Get-RebootAuditCimInstance {
    <#
    .SYNOPSIS
        Reads CIM instances, locally or through a CIM session (internal wrapper, mocked in tests).
    .DESCRIPTION
        Without -CimSession the query runs against the local machine without remoting.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [AllowNull()]
        [object]$CimSession,

        [Parameter(Mandatory)]
        [string]$ClassName,

        [string]$Namespace = 'root/cimv2',

        [string]$Filter,

        [string[]]$Property,

        [ValidateRange(1, 86400)]
        [int]$OperationTimeoutSec = 300
    )

    $cimArgs = @{
        ClassName           = $ClassName
        Namespace           = $Namespace
        OperationTimeoutSec = $OperationTimeoutSec
        ErrorAction         = 'Stop'
    }
    if ($null -ne $CimSession) { $cimArgs.CimSession = $CimSession }
    if ($Filter) { $cimArgs.Filter = $Filter }
    if ($Property) { $cimArgs.Property = $Property }
    Get-CimInstance @cimArgs
}

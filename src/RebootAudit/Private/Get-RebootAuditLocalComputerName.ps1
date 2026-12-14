function Get-RebootAuditLocalComputerName {
    <#
    .SYNOPSIS
        Returns the NetBIOS name of the local machine (internal wrapper, mocked in tests).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    return [Environment]::MachineName
}

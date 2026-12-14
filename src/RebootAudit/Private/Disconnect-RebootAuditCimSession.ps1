function Disconnect-RebootAuditCimSession {
    <#
    .SYNOPSIS
        Closes a CIM session opened by Connect-RebootAuditCimSession (internal wrapper, mocked in tests).
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object]$CimSession
    )

    if ($null -ne $CimSession) {
        Remove-CimSession -CimSession $CimSession -ErrorAction SilentlyContinue
    }
}

function Connect-RebootAuditCimSession {
    <#
    .SYNOPSIS
        Opens a CIM session over WinRM (WSMan) or DCOM (internal wrapper, mocked in tests).
    .DESCRIPTION
        The credential is only handed to New-CimSession; it is never stored or logged.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [Parameter(Mandatory)]
        [string]$ComputerName,

        [Parameter(Mandatory)]
        [ValidateSet('Wsman', 'Dcom')]
        [string]$Protocol,

        [System.Management.Automation.PSCredential]
        [System.Management.Automation.Credential()]
        $Credential = [System.Management.Automation.PSCredential]::Empty,

        [ValidateRange(1, 86400)]
        [int]$OperationTimeoutSec = 300
    )

    $sessionArgs = @{
        ComputerName        = $ComputerName
        SessionOption       = (New-CimSessionOption -Protocol $Protocol)
        OperationTimeoutSec = $OperationTimeoutSec
        ErrorAction         = 'Stop'
    }
    if ($Credential -ne [System.Management.Automation.PSCredential]::Empty) {
        $sessionArgs.Credential = $Credential
    }
    New-CimSession @sessionArgs
}

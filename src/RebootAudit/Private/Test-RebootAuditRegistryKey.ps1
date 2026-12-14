function Test-RebootAuditRegistryKey {
    <#
    .SYNOPSIS
        Tests whether an HKLM registry key exists, through StdRegProv (internal wrapper, mocked in tests).
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowNull()]
        [object]$CimSession,

        [Parameter(Mandatory)]
        [string]$Key,

        [ValidateRange(1, 86400)]
        [int]$OperationTimeoutSec = 300
    )

    $arguments = @{ hDefKey = [uint32]2147483650; sSubKeyName = $Key }
    $result = Invoke-RebootAuditCimMethod -CimSession $CimSession -Namespace 'root/default' -ClassName 'StdRegProv' -MethodName 'EnumKey' -Arguments $arguments -OperationTimeoutSec $OperationTimeoutSec
    if ($null -eq $result -or $null -eq $result.ReturnValue) { throw "StdRegProv.EnumKey returned no result for HKLM\$Key." }
    $code = [int]$result.ReturnValue
    if ($code -eq 0) { return $true }
    if ($code -eq 1 -or $code -eq 2) { return $false }
    throw "StdRegProv.EnumKey failed for HKLM\$Key (return value $code)."
}

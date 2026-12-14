function Get-RebootAuditRegistryValue {
    <#
    .SYNOPSIS
        Reads one HKLM registry value through the StdRegProv CIM class (internal wrapper, mocked in tests).
    .DESCRIPTION
        StdRegProv works the same locally, over WinRM and over DCOM, so the transport and the
        credential apply to registry reads too. Returns $null when the key or value does not exist.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [AllowNull()]
        [object]$CimSession,

        [Parameter(Mandatory)]
        [string]$Key,

        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [ValidateSet('DWord', 'String', 'MultiString')]
        [string]$Type,

        [ValidateRange(1, 86400)]
        [int]$OperationTimeoutSec = 300
    )

    $method = @{ DWord = 'GetDWORDValue'; String = 'GetStringValue'; MultiString = 'GetMultiStringValue' }[$Type]
    $field = @{ DWord = 'uValue'; String = 'sValue'; MultiString = 'sValue' }[$Type]
    $arguments = @{ hDefKey = [uint32]2147483650; sSubKeyName = $Key; sValueName = $Name }
    $result = Invoke-RebootAuditCimMethod -CimSession $CimSession -Namespace 'root/default' -ClassName 'StdRegProv' -MethodName $method -Arguments $arguments -OperationTimeoutSec $OperationTimeoutSec
    if ($null -eq $result -or $null -eq $result.ReturnValue) { throw "StdRegProv.$method returned no result for HKLM\$Key\$Name." }
    $code = [int]$result.ReturnValue
    if ($code -eq 1 -or $code -eq 2) { return $null }
    if ($code -ne 0) { throw "StdRegProv.$method failed for HKLM\$Key\$Name (return value $code)." }
    $value = $result.PSObject.Properties[$field]
    if ($null -eq $value) { return $null }
    return $value.Value
}

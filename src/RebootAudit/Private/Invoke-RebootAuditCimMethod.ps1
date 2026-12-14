function Invoke-RebootAuditCimMethod {
    <#
    .SYNOPSIS
        Calls a static CIM method, locally or through a CIM session (internal wrapper, mocked in tests).
    .DESCRIPTION
        Only used for read-only methods (StdRegProv Get*/EnumKey, CCM_ClientUtilities
        DetermineIfRebootPending). Returns a plain object with ReturnValue and the out parameters.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowNull()]
        [object]$CimSession,

        [Parameter(Mandatory)]
        [string]$ClassName,

        [string]$Namespace = 'root/cimv2',

        [Parameter(Mandatory)]
        [string]$MethodName,

        [hashtable]$Arguments = @{},

        [ValidateRange(1, 86400)]
        [int]$OperationTimeoutSec = 300
    )

    $cimArgs = @{
        ClassName           = $ClassName
        Namespace           = $Namespace
        MethodName          = $MethodName
        Arguments           = $Arguments
        OperationTimeoutSec = $OperationTimeoutSec
        ErrorAction         = 'Stop'
    }
    if ($null -ne $CimSession) { $cimArgs.CimSession = $CimSession }
    $result = Invoke-CimMethod @cimArgs
    if ($null -eq $result) { return }

    # Invoke-CimMethod usually emits a PSObject with ReturnValue and the out parameters as
    # properties; a raw CimMethodResult is handled too, via reflection rather than CIM type
    # literals so this file also loads where CIM is absent.
    $values = [ordered]@{ ReturnValue = $null }
    $outProperty = $result.GetType().GetProperty('OutParameters')
    if ($outProperty) {
        $returnValue = $result.GetType().GetProperty('ReturnValue').GetValue($result)
        if ($null -ne $returnValue) { $values.ReturnValue = $returnValue.Value }
        foreach ($parameter in $outProperty.GetValue($result)) {
            $values[$parameter.Name] = $parameter.Value
        }
    }
    else {
        foreach ($property in $result.PSObject.Properties) {
            if ($property.Name -ne 'PSComputerName') { $values[$property.Name] = $property.Value }
        }
    }
    [pscustomobject]$values
}

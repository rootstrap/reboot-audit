function Get-RebootAuditErrorStatus {
    <#
    .SYNOPSIS
        Classifies an error as 'AccessDenied', 'Unreachable' or the given default status.
    .DESCRIPTION
        Looks at the HResult, the CIM NativeErrorCode and the message of the exception and its
        inner exceptions. No CIM type literals are used, so this also works where CIM is absent.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [object]$ErrorRecord,

        [ValidateSet('Unreachable', 'Error')]
        [string]$Default = 'Error'
    )

    $exception = $ErrorRecord
    if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) { $exception = $ErrorRecord.Exception }

    $messages = New-Object -TypeName System.Collections.Generic.List[string]
    $hresults = New-Object -TypeName System.Collections.Generic.List[int]
    $native = New-Object -TypeName System.Collections.Generic.List[string]
    while ($null -ne $exception) {
        if ($exception -is [System.Exception]) {
            $messages.Add($exception.Message)
            $hresults.Add($exception.HResult)
            $code = Get-RebootAuditPropertyValue -InputObject $exception -Name 'NativeErrorCode'
            if ($null -ne $code) { $native.Add([string]$code) }
            $exception = $exception.InnerException
        }
        else {
            $messages.Add([string]$exception)
            $exception = $null
        }
    }
    $text = $messages -join ' | '

    # 0x80070005 E_ACCESSDENIED; 0x8007052E logon failure.
    if ($hresults -contains -2147024891 -or $hresults -contains -2147023570 -or $native -contains 'AccessDenied' -or
        $text -match 'access (is )?denied|unauthori[sz]ed|logon failure|user name or password is incorrect|0x80070005') {
        return 'AccessDenied'
    }
    # 0x800706BA RPC server unavailable; 0x80338012 WinRM client cannot connect.
    if ($hresults -contains -2147023174 -or $hresults -contains -2144108526 -or
        $text -match 'RPC server is unavailable|cannot connect|cannot complete the operation|cannot find the computer|network path was not found|no such host|name resolution|could not be resolved|timed out|timeout|unreachable|0x800706BA|0x80338012') {
        return 'Unreachable'
    }
    return $Default
}

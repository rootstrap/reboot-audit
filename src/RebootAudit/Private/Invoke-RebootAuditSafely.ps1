function Invoke-RebootAuditSafely {
    <#
    .SYNOPSIS
        Runs one collection step; on failure records '<Label>: <message>' and returns $null.
    .DESCRIPTION
        Lets one unreadable signal leave its value $null without losing the rest of the host.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [Parameter(Mandatory)]
        [string]$Label,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[string]]$Problem,

        [Parameter(Mandatory)]
        [scriptblock]$ScriptBlock
    )

    try {
        & $ScriptBlock
    }
    catch {
        $Problem.Add("${Label}: $($_.Exception.Message)")
        $null
    }
}

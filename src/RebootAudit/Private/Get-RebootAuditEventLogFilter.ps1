function Get-RebootAuditEventLogFilter {
    <#
    .SYNOPSIS
        Builds the WQL filter used by Get-RebootAuditEventLogEntry.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9_.-]+$')]
        [string]$SourceName,

        [Parameter(Mandatory)]
        [int[]]$EventCode,

        [Parameter(Mandatory)]
        [datetime]$After
    )

    # DMTF datetime with a +000 (UTC) offset, built by hand so System.Management is not needed.
    $dmtf = $After.ToUniversalTime().ToString('yyyyMMddHHmmss', [System.Globalization.CultureInfo]::InvariantCulture) + '.000000+000'
    $codes = ($EventCode | ForEach-Object { "EventCode=$_" }) -join ' OR '
    return "Logfile='System' AND SourceName='$SourceName' AND ($codes) AND TimeGenerated>='$dmtf'"
}

function Get-RebootAuditInfo {
    <#
    .SYNOPSIS
        Describes the RebootAudit module.
    .DESCRIPTION
        Returns the module name and version. RebootAudit is strictly read-only:
        it never changes settings, never reboots machines and never stores credentials.
    .EXAMPLE
        Get-RebootAuditInfo
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    [pscustomobject]@{
        Name     = 'RebootAudit'
        Version  = Get-RebootAuditModuleVersion
        ReadOnly = $true
    }
}

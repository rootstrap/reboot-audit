function Get-RebootAuditModuleVersion {
    <#
    .SYNOPSIS
        Returns the version of the loaded RebootAudit module.
    #>
    [CmdletBinding()]
    [OutputType([version])]
    param()

    return [version]$MyInvocation.MyCommand.Module.Version
}

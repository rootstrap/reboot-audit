function Invoke-RebootAuditLdapSearch {
    <#
    .SYNOPSIS
        Runs a read-only LDAP search for computer objects (internal wrapper, mocked in tests).
    .DESCRIPTION
        Uses System.DirectoryServices directly, so the ActiveDirectory module (RSAT) is not needed.
        Returns plain objects with the raw attribute values; all filtering happens in the caller.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$Filter,

        [string]$SearchBase
    )

    $searcher = New-Object -TypeName System.DirectoryServices.DirectorySearcher
    if ($SearchBase) {
        $searcher.SearchRoot = New-Object -TypeName System.DirectoryServices.DirectoryEntry -ArgumentList "LDAP://$SearchBase"
    }
    $searcher.Filter = $Filter
    $searcher.PageSize = 1000
    $searcher.SearchScope = 'Subtree'
    foreach ($property in @('name', 'dnshostname', 'operatingsystem', 'useraccountcontrol', 'lastlogontimestamp')) {
        [void]$searcher.PropertiesToLoad.Add($property)
    }

    $results = $searcher.FindAll()
    try {
        foreach ($result in $results) {
            $props = $result.Properties
            $first = {
                param([string]$Name)
                if ($props.Contains($Name) -and $props[$Name].Count -gt 0) { $props[$Name][0] } else { $null }
            }
            [pscustomobject]@{
                Name               = & $first 'name'
                DnsHostName        = & $first 'dnshostname'
                OperatingSystem    = & $first 'operatingsystem'
                UserAccountControl = & $first 'useraccountcontrol'
                LastLogonTimestamp = & $first 'lastlogontimestamp'
            }
        }
    }
    finally {
        $results.Dispose()
        $searcher.Dispose()
    }
}

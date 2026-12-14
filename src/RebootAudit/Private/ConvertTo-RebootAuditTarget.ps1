function ConvertTo-RebootAuditTarget {
    <#
    .SYNOPSIS
        Normalizes a computer name and builds a RebootAudit.Target object.
    .DESCRIPTION
        Trims whitespace, a leading '\\', a trailing '$' and a trailing '.'; splits an FQDN into
        an upper-case short name (ComputerName) and a lower-case DnsHostName. IP addresses are kept
        as-is. Returns nothing (with a warning) for names that are not valid computer names.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Name,

        [AllowNull()]
        [string]$DnsHostName,

        [AllowNull()]
        [string]$OperatingSystem,

        [Parameter(Mandatory)]
        [ValidateSet('ActiveDirectory', 'File', 'ComputerName', 'Local')]
        [string]$Source,

        [AllowNull()]
        [Nullable[datetime]]$LastLogon
    )

    if ($null -eq $Name) { return }
    $clean = $Name.Trim().TrimStart('\').TrimEnd('$').TrimEnd('.')
    if ($clean -eq '') { return }

    $address = $null
    if ([System.Net.IPAddress]::TryParse($clean, [ref]$address)) {
        $shortName = $address.ToString()
    }
    else {
        $shortName = $clean.Split('.')[0]
        if ($shortName -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,62}$') {
            Write-Warning "Skipping invalid computer name '$Name' (source: $Source)."
            return
        }
        $shortName = $shortName.ToUpperInvariant()
        if (-not $DnsHostName -and $clean.Contains('.')) {
            $DnsHostName = $clean
        }
    }

    if ($DnsHostName) { $DnsHostName = $DnsHostName.Trim().TrimEnd('.').ToLowerInvariant() }
    if (-not $DnsHostName) { $DnsHostName = $null }
    if (-not $OperatingSystem) { $OperatingSystem = $null }

    [pscustomobject]@{
        PSTypeName      = 'RebootAudit.Target'
        ComputerName    = $shortName
        DnsHostName     = $DnsHostName
        OperatingSystem = $OperatingSystem
        Source          = $Source
        LastLogon       = $LastLogon
    }
}

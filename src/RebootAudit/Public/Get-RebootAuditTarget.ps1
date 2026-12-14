function Get-RebootAuditTarget {
    <#
    .SYNOPSIS
        Builds the list of computers to audit.
    .DESCRIPTION
        Collects targets from Active Directory (plain LDAP via System.DirectoryServices, no RSAT or
        ActiveDirectory module needed), from text/CSV files, from an explicit -ComputerName list and,
        when no source is given, the local machine. Sources can be combined.

        Names are normalized (trimmed, short name upper-case, FQDN kept as DnsHostName) and
        de-duplicated case-insensitively by short name; the first source wins, in the order
        Active Directory, file, -ComputerName, so the richer AD record is kept.

        Active Directory results are filtered:
        - disabled computer accounts are skipped;
        - stale accounts are skipped: lastLogonTimestamp older than -StaleDays (default 90), or never
          set. Use -StaleDays 0 to keep stale accounts;
        - servers (operatingSystem containing 'Server') are skipped unless -IncludeServers is given,
          because Fast Startup is a client-only feature;
        - -WorkstationsOnly additionally skips accounts whose operatingSystem is empty or is not a
          Windows client OS.
        Explicitly named targets (file, -ComputerName, local) are never filtered out, because their
        account state and OS are unknown at this point.

        Read-only: this only reads the directory and the given files.
    .PARAMETER ActiveDirectory
        Discover computer accounts in Active Directory (whole domain unless -SearchBase is given).
    .PARAMETER SearchBase
        Distinguished name of the OU to search, e.g. 'OU=Workstations,DC=contoso,DC=com'. Implies -ActiveDirectory.
    .PARAMETER LdapFilter
        Extra LDAP filter, ANDed with (objectCategory=computer), e.g. '(name=LAB-*)'. Implies -ActiveDirectory.
    .PARAMETER Path
        Text file (one name per line, '#' comments allowed) or CSV file (column ComputerName,
        Name or DnsHostName, otherwise the first column).
    .PARAMETER ComputerName
        Explicit computer names (NetBIOS, FQDN or IP). Accepts pipeline input.
    .PARAMETER StaleDays
        Skip AD computers whose lastLogonTimestamp is older than this many days. 0 disables the check.
    .PARAMETER IncludeServers
        Keep AD computers running a Windows Server OS.
    .PARAMETER WorkstationsOnly
        Keep only AD computers whose operatingSystem is a Windows client OS. Cannot be combined with -IncludeServers.
    .EXAMPLE
        Get-RebootAuditTarget
        Returns the local machine.
    .EXAMPLE
        Get-RebootAuditTarget -SearchBase 'OU=Workstations,DC=contoso,DC=com' -StaleDays 30
    .EXAMPLE
        Get-RebootAuditTarget -Path .\computers.csv -ComputerName PC1, pc2.contoso.com
    #>
    [CmdletBinding()]
    [OutputType('RebootAudit.Target')]
    param(
        [switch]$ActiveDirectory,

        [ValidateNotNullOrEmpty()]
        [string]$SearchBase,

        [ValidateNotNullOrEmpty()]
        [string]$LdapFilter,

        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
        [string[]]$Path,

        [Parameter(ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('Name', 'DnsHostName', 'CN')]
        [string[]]$ComputerName,

        [ValidateRange(0, 36500)]
        [int]$StaleDays = 90,

        [switch]$IncludeServers,

        [switch]$WorkstationsOnly
    )

    begin {
        if ($IncludeServers -and $WorkstationsOnly) {
            throw '-IncludeServers and -WorkstationsOnly cannot be used together.'
        }
        $candidates = New-Object -TypeName System.Collections.Generic.List[object]
        $listed = New-Object -TypeName System.Collections.Generic.List[string]
    }

    process {
        foreach ($name in @($ComputerName)) {
            if ($null -ne $name) { $listed.Add($name) }
        }
    }

    end {
        $useAd = $ActiveDirectory -or $PSBoundParameters.ContainsKey('SearchBase') -or $PSBoundParameters.ContainsKey('LdapFilter')

        if ($useAd) {
            $filter = '(objectCategory=computer)'
            if ($LdapFilter) {
                $extra = $LdapFilter.Trim()
                if (-not $extra.StartsWith('(')) { $extra = "($extra)" }
                $filter = "(&$filter$extra)"
            }
            $searchArgs = @{ Filter = $filter }
            if ($SearchBase) { $searchArgs.SearchBase = $SearchBase }
            $cutoff = [datetime]::UtcNow.AddDays(-$StaleDays)

            foreach ($entry in @(Invoke-RebootAuditLdapSearch @searchArgs)) {
                if ($null -eq $entry) { continue }
                $uac = 0
                if ($null -ne $entry.UserAccountControl) { $uac = [int]$entry.UserAccountControl }
                if ($uac -band 2) {
                    Write-Verbose "Skipping disabled computer '$($entry.Name)'."
                    continue
                }

                $lastLogon = $null
                if ($null -ne $entry.LastLogonTimestamp -and [long]$entry.LastLogonTimestamp -gt 0) {
                    $lastLogon = [datetime]::FromFileTimeUtc([long]$entry.LastLogonTimestamp)
                }
                if ($StaleDays -gt 0 -and ($null -eq $lastLogon -or $lastLogon -lt $cutoff)) {
                    Write-Verbose "Skipping stale computer '$($entry.Name)' (last logon: $lastLogon)."
                    continue
                }

                $os = [string]$entry.OperatingSystem
                $isServer = $os -match 'Server'
                if ($isServer -and -not $IncludeServers) {
                    Write-Verbose "Skipping server '$($entry.Name)' ($os)."
                    continue
                }
                if ($WorkstationsOnly -and ($os -notmatch '^Windows' -or $isServer)) {
                    Write-Verbose "Skipping non-workstation '$($entry.Name)' ($os)."
                    continue
                }

                $target = ConvertTo-RebootAuditTarget -Name ([string]$entry.Name) -DnsHostName ([string]$entry.DnsHostName) -OperatingSystem $os -Source 'ActiveDirectory' -LastLogon $lastLogon
                if ($target) { $candidates.Add($target) }
            }
        }

        foreach ($file in @($Path)) {
            if (-not $file) { continue }
            $names = @()
            if ([System.IO.Path]::GetExtension($file) -eq '.csv') {
                $rows = @(Import-Csv -LiteralPath $file)
                if ($rows.Count -gt 0) {
                    $columns = @($rows[0].PSObject.Properties | ForEach-Object { $_.Name })
                    $column = @(@('ComputerName', 'Name', 'DnsHostName') | Where-Object { $columns -contains $_ }) + $columns | Select-Object -First 1
                    $names = @($rows | ForEach-Object { $_.$column })
                }
            }
            else {
                $names = @(Get-Content -LiteralPath $file | Where-Object { $_ -notmatch '^\s*(#|$)' })
            }
            foreach ($name in $names) {
                $target = ConvertTo-RebootAuditTarget -Name $name -Source 'File'
                if ($target) { $candidates.Add($target) }
            }
        }

        foreach ($name in $listed) {
            $target = ConvertTo-RebootAuditTarget -Name $name -Source 'ComputerName'
            if ($target) { $candidates.Add($target) }
        }

        if (-not $useAd -and -not $Path -and $listed.Count -eq 0) {
            $target = ConvertTo-RebootAuditTarget -Name (Get-RebootAuditLocalComputerName) -Source 'Local'
            if ($target) { $candidates.Add($target) }
        }

        $seen = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($candidate in $candidates) {
            if ($seen.Add($candidate.ComputerName)) {
                $candidate
            }
            else {
                Write-Verbose "Skipping duplicate '$($candidate.ComputerName)' from $($candidate.Source)."
            }
        }
    }
}

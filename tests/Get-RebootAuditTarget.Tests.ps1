BeforeAll {
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath '../src/RebootAudit/RebootAudit.psd1'
    Get-Module -Name RebootAudit | Remove-Module -Force
    Import-Module -Name $manifestPath -Force

    function Get-TestAdComputer {
        param(
            [string]$Name,
            [string]$OperatingSystem = 'Windows 11 Enterprise',
            [int]$DaysSinceLogon = 5,
            [int]$UserAccountControl = 4096,
            [switch]$NeverLoggedOn
        )
        $timestamp = $null
        if (-not $NeverLoggedOn) { $timestamp = [datetime]::UtcNow.AddDays(-$DaysSinceLogon).ToFileTimeUtc() }
        [pscustomobject]@{
            Name               = $Name
            DnsHostName        = "$($Name.ToLowerInvariant()).contoso.com"
            OperatingSystem    = $OperatingSystem
            UserAccountControl = $UserAccountControl
            LastLogonTimestamp = $timestamp
        }
    }
}

AfterAll {
    Get-Module -Name RebootAudit | Remove-Module -Force
}

Describe 'Get-RebootAuditTarget' {
    BeforeEach {
        Mock -ModuleName RebootAudit -CommandName Get-RebootAuditLocalComputerName -MockWith { 'localbox' }
        Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditLdapSearch -MockWith { throw 'LDAP should not be called' }
    }

    Context 'local machine (default)' {
        It 'returns the local machine when no source is given' {
            $result = @(Get-RebootAuditTarget)
            $result.Count | Should -Be 1
            $result[0].ComputerName | Should -Be 'LOCALBOX'
            $result[0].Source | Should -Be 'Local'
            $result[0].DnsHostName | Should -BeNullOrEmpty
            $result[0].LastLogon | Should -BeNullOrEmpty
            Should -Invoke -ModuleName RebootAudit -CommandName Invoke-RebootAuditLdapSearch -Times 0
        }

        It 'emits objects with the documented properties' {
            $result = Get-RebootAuditTarget
            $result.PSObject.TypeNames | Should -Contain 'RebootAudit.Target'
            @($result.PSObject.Properties.Name) | Should -Be @('ComputerName', 'DnsHostName', 'OperatingSystem', 'Source', 'LastLogon')
        }

        It 'does not add the local machine when another source is given' {
            $names = @('pc1')
            $result = @(Get-RebootAuditTarget -ComputerName $names)
            $result.ComputerName | Should -Not -Contain 'LOCALBOX'
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootAuditLocalComputerName -Times 0
        }
    }

    Context 'explicit -ComputerName list' {
        It 'normalizes names, splits FQDNs and keeps IP addresses' {
            $names = @('  pc1 ', 'PC2.Contoso.COM.', '\\pc3', 'PC4$', '10.0.0.5')
            $result = @(Get-RebootAuditTarget -ComputerName $names)
            $result.ComputerName | Should -Be @('PC1', 'PC2', 'PC3', 'PC4', '10.0.0.5')
            $result[1].DnsHostName | Should -Be 'pc2.contoso.com'
            $result[0].DnsHostName | Should -BeNullOrEmpty
            $result[4].DnsHostName | Should -BeNullOrEmpty
            @($result.Source | Select-Object -Unique) | Should -Be @('ComputerName')
        }

        It 'accepts pipeline input' {
            $result = @('pc1', 'pc2' | Get-RebootAuditTarget)
            $result.ComputerName | Should -Be @('PC1', 'PC2')
        }

        It 'de-duplicates case-insensitively, including short name versus FQDN' {
            $names = @('pc1', 'PC1', 'pc1.contoso.com', 'pc2')
            $result = @(Get-RebootAuditTarget -ComputerName $names)
            $result.ComputerName | Should -Be @('PC1', 'PC2')
        }

        It 'skips blank and invalid names with a warning' {
            $names = @('', '   ', 'bad name', 'pc1')
            $result = @(Get-RebootAuditTarget -ComputerName $names -WarningVariable warnings -WarningAction SilentlyContinue)
            $result.ComputerName | Should -Be @('PC1')
            @($warnings).Count | Should -Be 1
        }
    }

    Context 'file source' {
        It 'reads a text file, skipping blank lines and comments' {
            $file = Join-Path -Path $TestDrive -ChildPath 'computers.txt'
            Set-Content -LiteralPath $file -Value @('# workstations', 'pc1', '', '  pc2.contoso.com  ', '   # indented comment', 'PC1')
            $result = @(Get-RebootAuditTarget -Path $file)
            $result.ComputerName | Should -Be @('PC1', 'PC2')
            $result[1].DnsHostName | Should -Be 'pc2.contoso.com'
            @($result.Source | Select-Object -Unique) | Should -Be @('File')
        }

        It 'reads the ComputerName column of a CSV file' {
            $file = Join-Path -Path $TestDrive -ChildPath 'computers.csv'
            Set-Content -LiteralPath $file -Value @('Owner,ComputerName', 'alice,pc1', 'bob,pc2')
            $result = @(Get-RebootAuditTarget -Path $file)
            $result.ComputerName | Should -Be @('PC1', 'PC2')
        }

        It 'falls back to the Name column, then the first column, of a CSV file' {
            $byName = Join-Path -Path $TestDrive -ChildPath 'byname.csv'
            Set-Content -LiteralPath $byName -Value @('Owner,Name', 'alice,pc1')
            $first = Join-Path -Path $TestDrive -ChildPath 'first.csv'
            Set-Content -LiteralPath $first -Value @('Host,Owner', 'pc9,alice')

            (Get-RebootAuditTarget -Path $byName).ComputerName | Should -Be 'PC1'
            (Get-RebootAuditTarget -Path $first).ComputerName | Should -Be 'PC9'
        }

        It 'returns nothing for an empty CSV file' {
            $file = Join-Path -Path $TestDrive -ChildPath 'empty.csv'
            Set-Content -LiteralPath $file -Value @('ComputerName')
            @(Get-RebootAuditTarget -Path $file).Count | Should -Be 0
        }

        It 'rejects a missing file' {
            $missing = Join-Path -Path $TestDrive -ChildPath 'missing.txt'
            { Get-RebootAuditTarget -Path $missing } | Should -Throw
        }
    }

    Context 'Active Directory source' {
        BeforeEach {
            Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditLdapSearch -MockWith {
                Get-TestAdComputer -Name 'WS01'
                Get-TestAdComputer -Name 'WS02' -OperatingSystem 'Windows 10 Pro' -DaysSinceLogon 30
                Get-TestAdComputer -Name 'DISABLED01' -UserAccountControl 4098
                Get-TestAdComputer -Name 'STALE01' -DaysSinceLogon 100
                Get-TestAdComputer -Name 'NEVER01' -NeverLoggedOn
                Get-TestAdComputer -Name 'SRV01' -OperatingSystem 'Windows Server 2022 Standard'
                Get-TestAdComputer -Name 'NOOS01' -OperatingSystem ''
                Get-TestAdComputer -Name 'MAC01' -OperatingSystem 'macOS'
            }
        }

        It 'searches all computers in the domain with -ActiveDirectory' {
            $null = Get-RebootAuditTarget -ActiveDirectory
            Should -Invoke -ModuleName RebootAudit -CommandName Invoke-RebootAuditLdapSearch -Times 1 -Exactly -ParameterFilter {
                $Filter -eq '(objectCategory=computer)' -and -not $SearchBase
            }
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootAuditLocalComputerName -Times 0
        }

        It 'passes -SearchBase and ANDs -LdapFilter, and either implies -ActiveDirectory' {
            $ou = 'OU=Workstations,DC=contoso,DC=com'
            $null = Get-RebootAuditTarget -SearchBase $ou -LdapFilter 'name=WS*'
            Should -Invoke -ModuleName RebootAudit -CommandName Invoke-RebootAuditLdapSearch -Times 1 -Exactly -ParameterFilter {
                $Filter -eq '(&(objectCategory=computer)(name=WS*))' -and $SearchBase -eq $ou
            }
        }

        It 'returns AD objects with DNS name, OS, source and last logon' {
            $result = @(Get-RebootAuditTarget -ActiveDirectory)
            $ws01 = $result | Where-Object { $_.ComputerName -eq 'WS01' }
            $ws01.DnsHostName | Should -Be 'ws01.contoso.com'
            $ws01.OperatingSystem | Should -Be 'Windows 11 Enterprise'
            $ws01.Source | Should -Be 'ActiveDirectory'
            $ws01.LastLogon | Should -BeOfType ([datetime])
            $ws01.LastLogon | Should -BeGreaterThan ([datetime]::UtcNow.AddDays(-6))
        }

        It 'by default skips disabled, stale, never-logged-on accounts and servers' {
            $result = @(Get-RebootAuditTarget -ActiveDirectory)
            $result.ComputerName | Should -Be @('WS01', 'WS02', 'NOOS01', 'MAC01')
        }

        It 'honours a custom -StaleDays' {
            $result = @(Get-RebootAuditTarget -ActiveDirectory -StaleDays 10)
            $result.ComputerName | Should -Not -Contain 'WS02'
            $result.ComputerName | Should -Contain 'WS01'
        }

        It 'keeps stale and never-logged-on accounts with -StaleDays 0' {
            $result = @(Get-RebootAuditTarget -ActiveDirectory -StaleDays 0)
            $result.ComputerName | Should -Contain 'STALE01'
            $result.ComputerName | Should -Contain 'NEVER01'
            ($result | Where-Object { $_.ComputerName -eq 'NEVER01' }).LastLogon | Should -BeNullOrEmpty
            $result.ComputerName | Should -Not -Contain 'DISABLED01'
        }

        It 'keeps servers with -IncludeServers' {
            $result = @(Get-RebootAuditTarget -ActiveDirectory -IncludeServers)
            $result.ComputerName | Should -Be @('WS01', 'WS02', 'SRV01', 'NOOS01', 'MAC01')
        }

        It 'keeps only Windows client OS with -WorkstationsOnly' {
            $result = @(Get-RebootAuditTarget -ActiveDirectory -WorkstationsOnly)
            $result.ComputerName | Should -Be @('WS01', 'WS02')
        }

        It 'rejects -IncludeServers together with -WorkstationsOnly' {
            { Get-RebootAuditTarget -ActiveDirectory -IncludeServers -WorkstationsOnly } | Should -Throw '*cannot be used together*'
        }

        It 'returns nothing when the search finds nothing' {
            Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditLdapSearch -MockWith { }
            @(Get-RebootAuditTarget -ActiveDirectory).Count | Should -Be 0
        }
    }

    Context 'combined sources' {
        BeforeEach {
            Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditLdapSearch -MockWith {
                Get-TestAdComputer -Name 'WS01'
            }
        }

        It 'merges AD, file and list, preferring the AD record for duplicates' {
            $file = Join-Path -Path $TestDrive -ChildPath 'merge.txt'
            Set-Content -LiteralPath $file -Value @('ws01.contoso.com', 'pc1')
            $names = @('PC1', 'pc2', 'Ws01')
            $result = @(Get-RebootAuditTarget -ActiveDirectory -Path $file -ComputerName $names)

            $result.ComputerName | Should -Be @('WS01', 'PC1', 'PC2')
            $result.Source | Should -Be @('ActiveDirectory', 'File', 'ComputerName')
        }

        It 'does not apply AD filters to explicitly named targets' {
            $names = @('srv01.contoso.com')
            $result = @(Get-RebootAuditTarget -ComputerName $names -WorkstationsOnly -StaleDays 1)
            $result.ComputerName | Should -Be @('SRV01')
        }
    }
}

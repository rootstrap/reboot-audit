BeforeAll {
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath '../src/RebootAudit/RebootAudit.psd1'
    Get-Module -Name RebootAudit | Remove-Module -Force
    Import-Module -Name $manifestPath -Force

    function Get-TestEvent {
        param(
            [datetime]$Time,
            [int]$EventCode,
            [string]$SourceName = 'Microsoft-Windows-Kernel-Boot',
            [string[]]$InsertionStrings = @(),
            [string]$Message = ''
        )
        [pscustomobject]@{
            TimeGenerated    = $Time
            EventCode        = $EventCode
            SourceName       = $SourceName
            InsertionStrings = $InsertionStrings
            Message          = $Message
        }
    }

    function Get-TestBootEvent {
        param([int]$DaysAgo, [string]$BootType)
        Get-TestEvent -Time ([datetime]::UtcNow.AddDays(-$DaysAgo)) -EventCode 27 -InsertionStrings @($BootType, '', 'false', 'false') -Message "The boot type was $BootType."
    }

    function Get-TestShutdownEvent {
        param([int]$DaysAgo, [string]$Type, [string]$User = 'CONTOSO\alice')
        $strings = @('C:\Windows\System32\winlogon.exe (PC1)', 'PC1', 'Other (Unplanned)', '0x500ff', $Type, '', $User)
        Get-TestEvent -Time ([datetime]::UtcNow.AddDays(-$DaysAgo)) -EventCode 1074 -SourceName 'User32' -InsertionStrings $strings -Message "The process winlogon.exe has initiated the $Type of computer PC1."
    }

    # A healthy Windows 11 client with Fast Startup on and nothing pending; tests change these tables.
    function Initialize-TestHost {
        $script:LastBoot = [datetime]::UtcNow.AddDays(-47)
        $script:Registry = @{
            'SYSTEM\CurrentControlSet\Control\Session Manager\Power|HiberbootEnabled'              = 1
            'SYSTEM\CurrentControlSet\Control\Power|HibernateEnabled'                              = 1
            'SOFTWARE\Microsoft\Windows NT\CurrentVersion|UBR'                                     = 4602
            'SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName|ComputerName'        = 'PC1'
            'SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName|ComputerName'              = 'PC1'
        }
        $script:Keys = @()
        $script:Events = @{
            'Microsoft-Windows-Kernel-Boot'         = @(
                Get-TestBootEvent -DaysAgo 1 -BootType '0x1'
                Get-TestBootEvent -DaysAgo 5 -BootType '0x1'
                Get-TestBootEvent -DaysAgo 9 -BootType '0x2'
                Get-TestBootEvent -DaysAgo 47 -BootType '0x0'
            )
            'Microsoft-Windows-Kernel-General'      = @(
                Get-TestEvent -Time ([datetime]::UtcNow.AddDays(-47)) -EventCode 12 -SourceName 'Microsoft-Windows-Kernel-General'
                Get-TestEvent -Time ([datetime]::UtcNow.AddDays(-48)) -EventCode 13 -SourceName 'Microsoft-Windows-Kernel-General'
            )
            'User32'                                = @(
                Get-TestShutdownEvent -DaysAgo 2 -Type 'power off'
                Get-TestShutdownEvent -DaysAgo 6 -Type 'power off'
                Get-TestShutdownEvent -DaysAgo 48 -Type 'restart'
            )
            'Microsoft-Windows-WindowsUpdateClient' = @()
        }
        $script:HotFixes = @(
            [pscustomobject]@{ HotFixID = 'KB5048685'; InstalledOn = '12/10/2026' }
            [pscustomobject]@{ HotFixID = 'KB5046617'; InstalledOn = '11/12/2026' }
            [pscustomobject]@{ HotFixID = 'KB0000001'; InstalledOn = '' }
        )
        $script:ConfigMgr = $null
        $script:Failing = @{}
    }

    function Invoke-TestCollector {
        param([hashtable]$Arguments = @{})
        $collectorArgs = @{ ComputerName = 'PC1'; ConnectName = 'pc1.contoso.com' } + $Arguments
        InModuleScope RebootAudit -Parameters @{ CollectorArgs = $collectorArgs } {
            param($CollectorArgs)
            Get-RebootAuditHostState @CollectorArgs
        }
    }
}

AfterAll {
    Get-Module -Name RebootAudit | Remove-Module -Force
}

Describe 'Get-RebootAuditHostState (single host collector)' {
    BeforeEach {
        Initialize-TestHost
        Mock -ModuleName RebootAudit -CommandName Connect-RebootAuditCimSession -MockWith { "session-$Protocol" }
        Mock -ModuleName RebootAudit -CommandName Disconnect-RebootAuditCimSession -MockWith { }
        Mock -ModuleName RebootAudit -CommandName Get-RebootAuditCimInstance -MockWith {
            if ($script:Failing.ContainsKey($ClassName)) { throw $script:Failing[$ClassName] }
            switch ($ClassName) {
                'Win32_OperatingSystem' {
                    [pscustomobject]@{ Caption = 'Microsoft Windows 11 Enterprise '; BuildNumber = '22631'; LastBootUpTime = $script:LastBoot }
                }
                'Win32_QuickFixEngineering' { $script:HotFixes }
                '__NAMESPACE' {
                    if ($null -eq $script:ConfigMgr) { throw 'Invalid namespace "root/ccm"' }
                    [pscustomobject]@{ Name = 'ClientSDK' }
                }
                default { throw "Unexpected class $ClassName" }
            }
        }
        Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -MockWith {
            if ($ClassName -ne 'CCM_ClientUtilities') { throw "Unexpected method $ClassName.$MethodName" }
            $script:ConfigMgr
        }
        Mock -ModuleName RebootAudit -CommandName Get-RebootAuditRegistryValue -MockWith {
            if ($script:Failing.ContainsKey($Name)) { throw $script:Failing[$Name] }
            $script:Registry["$Key|$Name"]
        }
        Mock -ModuleName RebootAudit -CommandName Test-RebootAuditRegistryKey -MockWith { $script:Keys -contains $Key }
        Mock -ModuleName RebootAudit -CommandName Get-RebootAuditEventLogEntry -MockWith {
            if ($script:Failing.ContainsKey($SourceName)) { throw $script:Failing[$SourceName] }
            $script:Events[$SourceName] | Where-Object { $EventCode -contains $_.EventCode -and $_.TimeGenerated -ge $After }
        }
    }

    Context 'transport and status' {
        It 'connects over WinRM first, reuses the session and closes it' {
            $state = Invoke-TestCollector
            $state.Status | Should -Be 'OK'
            $state.Message | Should -BeNullOrEmpty
            $state.Transport | Should -Be 'Wsman'
            Should -Invoke -ModuleName RebootAudit -CommandName Connect-RebootAuditCimSession -Times 1 -Exactly -ParameterFilter { $Protocol -eq 'Wsman' -and $ComputerName -eq 'pc1.contoso.com' }
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootAuditRegistryValue -ParameterFilter { $CimSession -ne 'session-Wsman' } -Times 0 -Exactly
            Should -Invoke -ModuleName RebootAudit -CommandName Disconnect-RebootAuditCimSession -ParameterFilter { $CimSession -eq 'session-Wsman' } -Times 1 -Exactly
        }

        It 'falls back to DCOM when WinRM fails' {
            Mock -ModuleName RebootAudit -CommandName Connect-RebootAuditCimSession -ParameterFilter { $Protocol -eq 'Wsman' } -MockWith { throw 'WinRM cannot complete the operation.' }
            $state = Invoke-TestCollector
            $state.Status | Should -Be 'OK'
            $state.Transport | Should -Be 'Dcom'
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootAuditEventLogEntry -ParameterFilter { $CimSession -eq 'session-Dcom' }
        }

        It 'reads the local machine without remoting' {
            $state = Invoke-TestCollector -Arguments @{ Local = $true }
            $state.Status | Should -Be 'OK'
            $state.Transport | Should -Be 'Local'
            Should -Invoke -ModuleName RebootAudit -CommandName Connect-RebootAuditCimSession -Times 0 -Exactly
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootAuditRegistryValue -ParameterFilter { $null -ne $CimSession } -Times 0 -Exactly
        }

        It 'passes the credential only to the session' {
            $password = New-Object -TypeName System.Security.SecureString
            $credential = New-Object -TypeName System.Management.Automation.PSCredential -ArgumentList 'CONTOSO\auditor', $password
            $state = Invoke-TestCollector -Arguments @{ Credential = $credential }
            Should -Invoke -ModuleName RebootAudit -CommandName Connect-RebootAuditCimSession -ParameterFilter { $Credential.UserName -eq 'CONTOSO\auditor' } -Times 1 -Exactly
            @($state.PSObject.Properties | Where-Object { $_.Value -is [System.Management.Automation.PSCredential] }).Count | Should -Be 0
        }

        It 'reports Unreachable when both transports fail' {
            Mock -ModuleName RebootAudit -CommandName Connect-RebootAuditCimSession -MockWith { throw 'The RPC server is unavailable. (0x800706BA)' }
            $state = Invoke-TestCollector
            $state.Status | Should -Be 'Unreachable'
            $state.Message | Should -BeLike '*Wsman:*Dcom:*'
            $state.Transport | Should -BeNullOrEmpty
            $state.ComputerName | Should -Be 'PC1'
        }

        It 'reports AccessDenied when a transport is denied' {
            Mock -ModuleName RebootAudit -CommandName Connect-RebootAuditCimSession -ParameterFilter { $Protocol -eq 'Wsman' } -MockWith { throw 'Access is denied.' }
            Mock -ModuleName RebootAudit -CommandName Connect-RebootAuditCimSession -ParameterFilter { $Protocol -eq 'Dcom' } -MockWith { throw 'The RPC server is unavailable.' }
            (Invoke-TestCollector).Status | Should -Be 'AccessDenied'
        }

        It 'tries DCOM and closes the WinRM session when the first query fails' {
            Mock -ModuleName RebootAudit -CommandName Get-RebootAuditCimInstance -ParameterFilter { $CimSession -eq 'session-Wsman' } -MockWith { throw 'The client cannot connect to the destination.' }
            $state = Invoke-TestCollector
            $state.Transport | Should -Be 'Dcom'
            Should -Invoke -ModuleName RebootAudit -CommandName Disconnect-RebootAuditCimSession -ParameterFilter { $CimSession -eq 'session-Wsman' } -Times 1 -Exactly
        }

        It 'reports AccessDenied for the local machine and never throws' {
            $script:Failing['Win32_OperatingSystem'] = 'Access denied'
            $state = Invoke-TestCollector -Arguments @{ Local = $true }
            $state.Status | Should -Be 'AccessDenied'
        }

        It 'keeps the host OK with partial data when one signal cannot be read' {
            $script:Failing['Microsoft-Windows-Kernel-Boot'] = 'Quota violation'
            $state = Invoke-TestCollector
            $state.Status | Should -Be 'OK'
            $state.Message | Should -BeLike 'Partial data.*Kernel-Boot 27 events: Quota violation*'
            $state.ColdBootCount | Should -BeNullOrEmpty
            $state.LastBootUpTime | Should -Not -BeNullOrEmpty
            $state.HiberbootEnabled | Should -Be 1
        }

        It 'returns Error instead of throwing on an unexpected failure' {
            Mock -ModuleName RebootAudit -CommandName Get-RebootAuditPatchInfo -MockWith { throw 'Something odd' }
            $state = Invoke-TestCollector
            $state.Status | Should -Be 'Error'
            $state.Message | Should -Be 'Something odd'
        }
    }

    Context 'Fast Startup' {
        It 'reports Fast Startup on when HiberbootEnabled is 1 and hibernation is on' {
            $state = Invoke-TestCollector
            $state.HiberbootEnabled | Should -Be 1
            $state.HiberbootPolicy | Should -BeNullOrEmpty
            $state.HibernateEnabled | Should -BeTrue
            $state.FastStartupEnabled | Should -BeTrue
        }

        It 'reports Fast Startup off when HiberbootEnabled is 0' {
            $script:Registry['SYSTEM\CurrentControlSet\Control\Session Manager\Power|HiberbootEnabled'] = 0
            (Invoke-TestCollector).FastStartupEnabled | Should -BeFalse
        }

        It 'reports Fast Startup off when hibernation is disabled' {
            $script:Registry['SYSTEM\CurrentControlSet\Control\Power|HibernateEnabled'] = 0
            $state = Invoke-TestCollector
            $state.HibernateEnabled | Should -BeFalse
            $state.FastStartupEnabled | Should -BeFalse
        }

        It 'falls back to HibernateEnabledDefault' {
            $script:Registry.Remove('SYSTEM\CurrentControlSet\Control\Power|HibernateEnabled')
            $script:Registry['SYSTEM\CurrentControlSet\Control\Power|HibernateEnabledDefault'] = 1
            (Invoke-TestCollector).HibernateEnabled | Should -BeTrue
        }

        It 'lets the GPO policy override the local setting' {
            $script:Registry['SOFTWARE\Policies\Microsoft\Windows\System|HiberbootEnabled'] = 0
            $state = Invoke-TestCollector
            $state.HiberbootPolicy | Should -Be 0
            $state.HiberbootEnabled | Should -Be 1
            $state.FastStartupEnabled | Should -BeFalse

            $script:Registry['SOFTWARE\Policies\Microsoft\Windows\System|HiberbootEnabled'] = 1
            $script:Registry['SYSTEM\CurrentControlSet\Control\Session Manager\Power|HiberbootEnabled'] = 0
            (Invoke-TestCollector).FastStartupEnabled | Should -BeTrue
        }

        It 'reports unknown ($null) when the values are missing' {
            $script:Registry.Remove('SYSTEM\CurrentControlSet\Control\Session Manager\Power|HiberbootEnabled')
            $script:Registry.Remove('SYSTEM\CurrentControlSet\Control\Power|HibernateEnabled')
            $state = Invoke-TestCollector
            $state.HiberbootEnabled | Should -BeNullOrEmpty
            $state.HibernateEnabled | Should -BeNullOrEmpty
            $state.FastStartupEnabled | Should -BeNullOrEmpty
        }
    }

    Context 'boot history' {
        It 'reports LastBootUpTime and the reported uptime' {
            $state = Invoke-TestCollector
            $state.LastBootUpTime | Should -Be $script:LastBoot
            $state.ReportedUptimeDays | Should -Be 47
        }

        It 'counts each boot type and finds the last real cold boot' {
            $state = Invoke-TestCollector
            $state.ColdBootCount | Should -Be 1
            $state.FastStartupBootCount | Should -Be 2
            $state.HibernateResumeCount | Should -Be 1
            $state.LastBootType | Should -Be 'FastStartup'
            $state.LastColdBoot | Should -Be $script:Events['Microsoft-Windows-Kernel-Boot'][3].TimeGenerated
            $state.LastFastStartupBoot | Should -Be $script:Events['Microsoft-Windows-Kernel-Boot'][0].TimeGenerated
            $state.LastHibernateResume | Should -Be $script:Events['Microsoft-Windows-Kernel-Boot'][2].TimeGenerated
            @($state.BootEvents.BootTypeName) | Should -Be @('FastStartup', 'FastStartup', 'HibernateResume', 'ColdBoot')
        }

        It 'reads events for -HistoryDays only' {
            $state = Invoke-TestCollector -Arguments @{ HistoryDays = 30 }
            $state.HistoryDays | Should -Be 30
            $state.ColdBootCount | Should -Be 0
            $state.LastColdBoot | Should -BeNullOrEmpty
            $state.FastStartupBootCount | Should -Be 2
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootAuditEventLogEntry -ParameterFilter {
                $SourceName -eq 'Microsoft-Windows-Kernel-Boot' -and $EventCode -contains 27 -and $After -lt [datetime]::UtcNow.AddDays(-29) -and $After -gt [datetime]::UtcNow.AddDays(-31)
            } -Times 1 -Exactly
        }

        It 'defaults to 60 days of history' {
            (Invoke-TestCollector).HistoryDays | Should -Be 60
        }

        It 'reports zero counts when there are no boot events' {
            $script:Events['Microsoft-Windows-Kernel-Boot'] = @()
            $state = Invoke-TestCollector
            $state.ColdBootCount | Should -Be 0
            $state.FastStartupBootCount | Should -Be 0
            $state.LastBootType | Should -BeNullOrEmpty
            @($state.BootEvents).Count | Should -Be 0
        }

        It 'reports the last Kernel-General 12 (start) and 13 (shutdown)' {
            $state = Invoke-TestCollector
            $state.LastKernelStart | Should -Be $script:Events['Microsoft-Windows-Kernel-General'][0].TimeGenerated
            $state.LastKernelShutdown | Should -Be $script:Events['Microsoft-Windows-Kernel-General'][1].TimeGenerated
        }

        It 'separates User32 1074 restarts from shutdowns' {
            $state = Invoke-TestCollector
            $state.RestartInitiatedCount | Should -Be 1
            $state.ShutdownInitiatedCount | Should -Be 2
            $state.LastRestartInitiated | Should -Be $script:Events['User32'][2].TimeGenerated
            $state.LastShutdownInitiated | Should -Be $script:Events['User32'][0].TimeGenerated
            $state.ShutdownEvents[0].User | Should -Be 'CONTOSO\alice'
        }
    }

    Context 'pending reboot signals' {
        It 'reports nothing pending on a clean host' {
            $state = Invoke-TestCollector
            $state.RebootPending | Should -BeFalse
            foreach ($name in @('CbsRebootPending', 'WindowsUpdateRebootRequired', 'PendingFileRenameOperations', 'PendingComputerRename', 'PendingDomainJoin')) {
                $state.$name | Should -BeFalse -Because $name
            }
            $state.ConfigMgrRebootPending | Should -BeNullOrEmpty
            $state.RebootPendingSince | Should -BeNullOrEmpty
        }

        It 'reports <Signal> on its own' -ForEach @(
            @{ Signal = 'CbsRebootPending'; Key = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending' }
            @{ Signal = 'WindowsUpdateRebootRequired'; Key = 'SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' }
            @{ Signal = 'PendingDomainJoin'; Key = 'SYSTEM\CurrentControlSet\Services\Netlogon\JoinDomain' }
            @{ Signal = 'PendingDomainJoin'; Key = 'SYSTEM\CurrentControlSet\Services\Netlogon\AvoidSpnSet' }
        ) {
            $script:Keys = @($Key)
            $state = Invoke-TestCollector
            $state.$Signal | Should -BeTrue
            $state.RebootPending | Should -BeTrue
            foreach ($other in @('CbsRebootPending', 'WindowsUpdateRebootRequired', 'PendingFileRenameOperations', 'PendingComputerRename', 'PendingDomainJoin') | Where-Object { $_ -ne $Signal }) {
                $state.$other | Should -BeFalse -Because $other
            }
        }

        It 'reports PendingFileRenameOperations when the value has entries' {
            $script:Registry['SYSTEM\CurrentControlSet\Control\Session Manager|PendingFileRenameOperations'] = @('\??\C:\Windows\Temp\a.dll', '')
            $state = Invoke-TestCollector
            $state.PendingFileRenameOperations | Should -BeTrue
            $state.RebootPending | Should -BeTrue
        }

        It 'ignores an empty PendingFileRenameOperations value' {
            $script:Registry['SYSTEM\CurrentControlSet\Control\Session Manager|PendingFileRenameOperations'] = @('', '')
            (Invoke-TestCollector).PendingFileRenameOperations | Should -BeFalse
        }

        It 'reports a pending computer rename' {
            $script:Registry['SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName|ComputerName'] = 'PC1-NEW'
            $state = Invoke-TestCollector
            $state.PendingComputerRename | Should -BeTrue
            $state.RebootPending | Should -BeTrue
        }

        It 'reports ConfigMgr <Field> when the client is installed' -ForEach @(
            @{ Field = 'RebootPending' }
            @{ Field = 'IsHardRebootPending' }
        ) {
            $script:ConfigMgr = [pscustomobject]@{ ReturnValue = 0; RebootPending = $false; IsHardRebootPending = $false }
            $script:ConfigMgr.$Field = $true
            $state = Invoke-TestCollector
            $state.ConfigMgrRebootPending | Should -BeTrue
            $state.RebootPending | Should -BeTrue
            Should -Invoke -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -ParameterFilter {
                $Namespace -eq 'root/ccm/ClientSDK' -and $MethodName -eq 'DetermineIfRebootPending'
            } -Times 1 -Exactly
        }

        It 'reports ConfigMgr not pending and does not call it without the client' {
            $script:ConfigMgr = [pscustomobject]@{ ReturnValue = 0; RebootPending = $false; IsHardRebootPending = $false }
            (Invoke-TestCollector).ConfigMgrRebootPending | Should -BeFalse

            $script:ConfigMgr = $null
            $state = Invoke-TestCollector
            $state.ConfigMgrRebootPending | Should -BeNullOrEmpty
            $state.Message | Should -BeNullOrEmpty
        }

        It 'reports unknown ($null) when a signal cannot be read' {
            $script:Failing['PendingFileRenameOperations'] = 'Access denied'
            $state = Invoke-TestCollector
            $state.PendingFileRenameOperations | Should -BeNullOrEmpty
            $state.RebootPending | Should -BeNullOrEmpty
            $state.Message | Should -BeLike '*PendingFileRenameOperations: Access denied*'
        }

        It 'derives the earliest pending time from Windows Update "Restart Required" events since the last boot' {
            $script:Keys = @('SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
            $first = [datetime]::UtcNow.AddDays(-20)
            $script:Events['Microsoft-Windows-WindowsUpdateClient'] = @(
                Get-TestEvent -Time ([datetime]::UtcNow.AddDays(-3)) -EventCode 21 -SourceName 'Microsoft-Windows-WindowsUpdateClient'
                Get-TestEvent -Time $first -EventCode 21 -SourceName 'Microsoft-Windows-WindowsUpdateClient'
                Get-TestEvent -Time ([datetime]::UtcNow.AddDays(-25)) -EventCode 19 -SourceName 'Microsoft-Windows-WindowsUpdateClient'
                Get-TestEvent -Time ([datetime]::UtcNow.AddDays(-50)) -EventCode 21 -SourceName 'Microsoft-Windows-WindowsUpdateClient'
            )
            $state = Invoke-TestCollector
            $state.RebootPendingSince | Should -Be $first
            $state.RebootPendingSinceSource | Should -Be 'WindowsUpdateClient/21'
        }

        It 'does not guess a pending time for signals other than CBS or Windows Update' {
            $script:Registry['SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName|ComputerName'] = 'PC1-NEW'
            $script:Events['Microsoft-Windows-WindowsUpdateClient'] = @(
                Get-TestEvent -Time ([datetime]::UtcNow.AddDays(-3)) -EventCode 21 -SourceName 'Microsoft-Windows-WindowsUpdateClient'
            )
            $state = Invoke-TestCollector
            $state.RebootPending | Should -BeTrue
            $state.RebootPendingSince | Should -BeNullOrEmpty
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootAuditEventLogEntry -ParameterFilter { $SourceName -eq 'Microsoft-Windows-WindowsUpdateClient' } -Times 0 -Exactly
        }
    }

    Context 'patch context' {
        It 'reports OS caption, build, UBR and the newest hotfix' {
            $state = Invoke-TestCollector
            $state.OSCaption | Should -Be 'Microsoft Windows 11 Enterprise'
            $state.OSBuildNumber | Should -Be '22631'
            $state.OSUBR | Should -Be 4602
            $state.LatestHotFixId | Should -Be 'KB5048685'
            $state.LatestHotFixInstalledOn | Should -Be ([datetime]::new(2026, 12, 10, 0, 0, 0, [System.DateTimeKind]::Utc))
        }
    }
}

Describe 'event payload parsing' {
    It 'parses Kernel-Boot 27 boot type <Raw> as <Name>' -ForEach @(
        @{ Raw = '0x0'; Type = 0; Name = 'ColdBoot' }
        @{ Raw = '0x1'; Type = 1; Name = 'FastStartup' }
        @{ Raw = '0x2'; Type = 2; Name = 'HibernateResume' }
        @{ Raw = '0'; Type = 0; Name = 'ColdBoot' }
        @{ Raw = '1'; Type = 1; Name = 'FastStartup' }
        @{ Raw = '2'; Type = 2; Name = 'HibernateResume' }
        @{ Raw = '0x5'; Type = 5; Name = 'Unknown' }
    ) {
        $time = [datetime]::new(2026, 12, 1, 8, 0, 0, [System.DateTimeKind]::Utc)
        $logEntry = Get-TestEvent -Time $time -EventCode 27 -InsertionStrings @($Raw, '')
        $parsed = InModuleScope RebootAudit -Parameters @{ Entry = $logEntry } { param($Entry) ConvertFrom-RebootAuditBootEvent -InputObject $Entry }
        $parsed.BootType | Should -Be $Type
        $parsed.BootTypeName | Should -Be $Name
        $parsed.TimeCreated | Should -Be $time
    }

    It 'falls back to the message when there are no insertion strings' {
        $logEntry = Get-TestEvent -Time ([datetime]::UtcNow) -EventCode 27 -Message 'The boot type was 0x1.'
        $parsed = InModuleScope RebootAudit -Parameters @{ Entry = $logEntry } { param($Entry) ConvertFrom-RebootAuditBootEvent -InputObject $Entry }
        $parsed.BootTypeName | Should -Be 'FastStartup'
    }

    It 'reports Unknown when the boot type cannot be read' {
        $logEntry = Get-TestEvent -Time ([datetime]::UtcNow) -EventCode 27
        $parsed = InModuleScope RebootAudit -Parameters @{ Entry = $logEntry } { param($Entry) ConvertFrom-RebootAuditBootEvent -InputObject $Entry }
        $parsed.BootType | Should -BeNullOrEmpty
        $parsed.BootTypeName | Should -Be 'Unknown'
    }

    It 'parses all User32 1074 fields' {
        $logEntry = Get-TestShutdownEvent -DaysAgo 1 -Type 'restart' -User 'NT AUTHORITY\SYSTEM'
        $parsed = InModuleScope RebootAudit -Parameters @{ Entry = $logEntry } { param($Entry) ConvertFrom-RebootAuditShutdownEvent -InputObject $Entry }
        $parsed.Action | Should -Be 'Restart'
        $parsed.ShutdownType | Should -Be 'restart'
        $parsed.Process | Should -Be 'C:\Windows\System32\winlogon.exe (PC1)'
        $parsed.Reason | Should -Be 'Other (Unplanned)'
        $parsed.ReasonCode | Should -Be '0x500ff'
        $parsed.User | Should -Be 'NT AUTHORITY\SYSTEM'
    }

    It 'classifies 1074 shutdown type <Type> as <Action>' -ForEach @(
        @{ Type = 'power off'; Action = 'Shutdown' }
        @{ Type = 'restart'; Action = 'Restart' }
        @{ Type = 'Neustart'; Action = 'Restart' }
        @{ Type = 'Ausschalten'; Action = 'Shutdown' }
        @{ Type = '???'; Action = 'Unknown' }
    ) {
        $logEntry = Get-TestEvent -Time ([datetime]::UtcNow) -EventCode 1074 -SourceName 'User32' -InsertionStrings @('p', 'PC1', 'r', '0x0', $Type, '', 'u')
        $parsed = InModuleScope RebootAudit -Parameters @{ Entry = $logEntry } { param($Entry) ConvertFrom-RebootAuditShutdownEvent -InputObject $Entry }
        $parsed.Action | Should -Be $Action
    }

    It 'builds a provider, ID and time filter for Win32_NTLogEvent' {
        $after = [datetime]::new(2026, 10, 15, 13, 5, 9, [System.DateTimeKind]::Utc)
        $filter = InModuleScope RebootAudit -Parameters @{ After = $after } {
            param($After)
            Get-RebootAuditEventLogFilter -SourceName 'Microsoft-Windows-Kernel-General' -EventCode 12, 13 -After $After
        }
        $filter | Should -Be "Logfile='System' AND SourceName='Microsoft-Windows-Kernel-General' AND (EventCode=12 OR EventCode=13) AND TimeGenerated>='20261015130509.000000+000'"
    }

    It 'converts hotfix InstalledOn value <Value>' -ForEach @(
        @{ Value = '12/10/2026'; Expected = '2026-12-10' }
        @{ Value = '1/2/2026'; Expected = '2026-01-02' }
        @{ Value = '20261210'; Expected = '2026-12-10' }
        @{ Value = '01d1b1c9a4c7c000'; Expected = '2016-05-19' }
        @{ Value = '20261210083000.000000+060'; Expected = '2026-12-10' }
        @{ Value = ''; Expected = $null }
        @{ Value = 'garbage'; Expected = $null }
    ) {
        $result = InModuleScope RebootAudit -Parameters @{ Value = $Value } { param($Value) ConvertTo-RebootAuditUtc -Value $Value }
        if ($null -eq $Expected) { $result | Should -BeNullOrEmpty }
        else { $result.ToString('yyyy-MM-dd') | Should -Be $Expected }
    }
}

Describe 'Get-RebootAuditErrorStatus' {
    It 'classifies "<Message>" as <Status>' -ForEach @(
        @{ Message = 'Access is denied.'; Status = 'AccessDenied' }
        @{ Message = 'The user name or password is incorrect.'; Status = 'AccessDenied' }
        @{ Message = 'The RPC server is unavailable.'; Status = 'Unreachable' }
        @{ Message = 'WinRM cannot complete the operation.'; Status = 'Unreachable' }
        @{ Message = 'Invalid class'; Status = 'Error' }
    ) {
        $status = InModuleScope RebootAudit -Parameters @{ Message = $Message } {
            param($Message)
            try { throw $Message } catch { Get-RebootAuditErrorStatus -ErrorRecord $_ }
        }
        $status | Should -Be $Status
    }

    It 'uses the HResult and inner exceptions' {
        $status = InModuleScope RebootAudit {
            $inner = New-Object -TypeName System.UnauthorizedAccessException -ArgumentList 'x'
            $outer = New-Object -TypeName System.Exception -ArgumentList 'wrapper', $inner
            Get-RebootAuditErrorStatus -ErrorRecord $outer
        }
        $status | Should -Be 'AccessDenied'
    }

    It 'uses the given default for unknown errors' {
        InModuleScope RebootAudit { Get-RebootAuditErrorStatus -ErrorRecord 'odd' -Default 'Unreachable' } | Should -Be 'Unreachable'
    }
}

Describe 'Get-RebootState' {
    BeforeEach {
        Mock -ModuleName RebootAudit -CommandName Get-RebootAuditLocalComputerName -MockWith { 'localbox' }
        # Run the work items in-process so the collector mock applies (mocks do not cross runspaces).
        Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditParallel -MockWith {
            foreach ($item in $InputObject) {
                [pscustomobject]@{ InputObject = $item; Output = @(& $ScriptBlock -InputObject $item @Parameters); ErrorMessage = $null; TimedOut = $false }
            }
        }
        Mock -ModuleName RebootAudit -CommandName Get-RebootAuditHostState -MockWith {
            [pscustomobject]@{ PSTypeName = 'RebootAudit.State'; ComputerName = $ComputerName; Status = 'OK'; ConnectName = $ConnectName; Local = [bool]$Local; HistoryDays = $HistoryDays; TimeoutSeconds = $TimeoutSeconds }
        }
    }

    It 'audits the local machine without remoting by default' {
        $result = @(Get-RebootState)
        $result.Count | Should -Be 1
        $result[0].ComputerName | Should -Be 'LOCALBOX'
        $result[0].Local | Should -BeTrue
        $result[0].HistoryDays | Should -Be 60
    }

    It 'treats localhost as local and other names as remote' {
        $names = @('localhost', 'pc1')
        $result = @(Get-RebootState -ComputerName $names)
        ($result | Where-Object { $_.ComputerName -eq 'LOCALHOST' }).Local | Should -BeTrue
        ($result | Where-Object { $_.ComputerName -eq 'PC1' }).Local | Should -BeFalse
    }

    It 'takes pipeline input from Get-RebootAuditTarget and connects with the DNS name' {
        $names = @('pc1.contoso.com', 'pc2')
        $result = @(Get-RebootAuditTarget -ComputerName $names | Get-RebootState)
        $result.ComputerName | Should -Be @('PC1', 'PC2')
        $result[0].ConnectName | Should -Be 'pc1.contoso.com'
        $result[1].ConnectName | Should -Be 'PC2'
        $result.Local | Should -Not -Contain $true
    }

    It 'takes plain strings from the pipeline and removes duplicates' {
        $result = @('pc1', 'PC1.contoso.com', 'pc2' | Get-RebootState)
        $result.ComputerName | Should -Be @('PC1', 'PC2')
    }

    It 'does nothing for empty pipeline input' {
        $empty = @()
        @($empty | Get-RebootState).Count | Should -Be 0
        Should -Invoke -ModuleName RebootAudit -CommandName Invoke-RebootAuditParallel -Times 0 -Exactly
    }

    It 'passes -HistoryDays, -ThrottleLimit and -TimeoutSeconds through' {
        $names = @('pc1')
        $result = Get-RebootState -ComputerName $names -HistoryDays 14 -ThrottleLimit 4 -TimeoutSeconds 30
        $result.HistoryDays | Should -Be 14
        $result.TimeoutSeconds | Should -Be 30
        Should -Invoke -ModuleName RebootAudit -CommandName Invoke-RebootAuditParallel -ParameterFilter {
            $ThrottleLimit -eq 4 -and $TimeoutSeconds -eq 30 -and $ModulePath -like '*RebootAudit.psd1'
        } -Times 1 -Exactly
    }

    It 'returns one Error object per timed-out or failed host and keeps going' {
        Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditParallel -MockWith {
            [pscustomobject]@{ InputObject = $InputObject[0]; Output = @(); ErrorMessage = 'Timed out after 30 seconds.'; TimedOut = $true }
            [pscustomobject]@{ InputObject = $InputObject[1]; Output = @(); ErrorMessage = 'Runspace failed'; TimedOut = $false }
            [pscustomobject]@{ InputObject = $InputObject[2]; Output = @(& $ScriptBlock -InputObject $InputObject[2] @Parameters); ErrorMessage = $null; TimedOut = $false }
        }
        $names = @('pc1', 'pc2', 'pc3')
        $result = @(Get-RebootState -ComputerName $names)
        $result.Count | Should -Be 3
        $result[0].Status | Should -Be 'Error'
        $result[0].Message | Should -BeLike 'Timed out*'
        $result[0].PSObject.TypeNames | Should -Contain 'RebootAudit.State'
        $result[1].Status | Should -Be 'Error'
        $result[1].Message | Should -Be 'Runspace failed'
        $result[2].Status | Should -Be 'OK'
    }

    It 'emits the same property set for every status' {
        $ok = InModuleScope RebootAudit { $name = 'PC1'; ConvertTo-RebootAuditState -ComputerName $name -Status 'OK' -Data @{ Transport = 'Wsman' } }
        $bad = InModuleScope RebootAudit { $name = 'PC2'; ConvertTo-RebootAuditState -ComputerName $name -Status 'Unreachable' -Message 'down' }
        @($ok.PSObject.Properties.Name) | Should -Be @($bad.PSObject.Properties.Name)
        @($ok.PSObject.Properties.Name)[0..2] | Should -Be @('ComputerName', 'Status', 'Message')
        $bad.CollectedAt.Kind | Should -Be 'Utc'
    }
}

Describe 'StdRegProv registry wrappers' {
    It 'Get-RebootAuditRegistryValue returns the value for return code 0' {
        Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -MockWith { [pscustomobject]@{ ReturnValue = 0; uValue = 4602 } }
        InModuleScope RebootAudit { Get-RebootAuditRegistryValue -Key 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name 'UBR' -Type 'DWord' } | Should -Be 4602
        Should -Invoke -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -ParameterFilter {
            $Namespace -eq 'root/default' -and $ClassName -eq 'StdRegProv' -and $MethodName -eq 'GetDWORDValue' -and
            $Arguments.hDefKey -eq 2147483650 -and $Arguments.sValueName -eq 'UBR'
        } -Times 1 -Exactly
    }

    It 'Get-RebootAuditRegistryValue reads <Type> values from <Method>' -ForEach @(
        @{ Type = 'String'; Method = 'GetStringValue'; Field = 'sValue'; Value = 'PC1' }
        @{ Type = 'MultiString'; Method = 'GetMultiStringValue'; Field = 'sValue'; Value = @('a', 'b') }
    ) {
        $script:Reply = [pscustomobject]@{ ReturnValue = 0 }
        $script:Reply | Add-Member -NotePropertyName $Field -NotePropertyValue $Value
        Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -MockWith { $script:Reply }
        $result = InModuleScope RebootAudit -Parameters @{ Type = $Type } { param($Type) Get-RebootAuditRegistryValue -Key 'K' -Name 'N' -Type $Type }
        $result | Should -Be $Value
        Should -Invoke -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -ParameterFilter { $MethodName -eq $Method } -Times 1 -Exactly
    }

    It 'returns $null / $false for a missing key or value (return code <Code>)' -ForEach @(@{ Code = 1 }, @{ Code = 2 }) {
        $script:Code = $Code
        Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -MockWith { [pscustomobject]@{ ReturnValue = $script:Code } }
        InModuleScope RebootAudit { Get-RebootAuditRegistryValue -Key 'K' -Name 'N' -Type 'DWord' } | Should -BeNullOrEmpty
        InModuleScope RebootAudit { Test-RebootAuditRegistryKey -Key 'K' } | Should -BeFalse
    }

    It 'Test-RebootAuditRegistryKey returns $true when EnumKey succeeds' {
        Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -MockWith { [pscustomobject]@{ ReturnValue = 0; sNames = @() } }
        InModuleScope RebootAudit { Test-RebootAuditRegistryKey -Key 'K' } | Should -BeTrue
        Should -Invoke -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -ParameterFilter { $MethodName -eq 'EnumKey' } -Times 1 -Exactly
    }

    It 'throws on access denied (5) or no result, so the signal becomes unknown' {
        Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -MockWith { [pscustomobject]@{ ReturnValue = 5 } }
        { InModuleScope RebootAudit { Get-RebootAuditRegistryValue -Key 'K' -Name 'N' -Type 'DWord' } } | Should -Throw '*return value 5*'
        { InModuleScope RebootAudit { Test-RebootAuditRegistryKey -Key 'K' } } | Should -Throw '*return value 5*'
        Mock -ModuleName RebootAudit -CommandName Invoke-RebootAuditCimMethod -MockWith { }
        { InModuleScope RebootAudit { Get-RebootAuditRegistryValue -Key 'K' -Name 'N' -Type 'DWord' } } | Should -Throw '*no result*'
        { InModuleScope RebootAudit { Test-RebootAuditRegistryKey -Key 'K' } } | Should -Throw '*no result*'
    }
}

Describe 'Invoke-RebootAuditParallel (real runspaces)' {
    It 'runs every item inside the module scope, in parallel' {
        $modulePath = Join-Path -Path $PSScriptRoot -ChildPath '../src/RebootAudit/RebootAudit.psd1'
        $results = InModuleScope RebootAudit -Parameters @{ ModulePath = $modulePath } {
            param($ModulePath)
            $items = @(1, 2, 3, 4)
            $block = { param($InputObject, $Suffix) Start-Sleep -Milliseconds 300; "$InputObject-$Suffix-$((Get-RebootAuditPropertyValue -InputObject ([pscustomobject]@{ A = 'private' }) -Name 'A'))" }
            Invoke-RebootAuditParallel -InputObject $items -ScriptBlock $block -Parameters @{ Suffix = 'ok' } -ThrottleLimit 4 -TimeoutSeconds 30 -ModulePath $ModulePath
        }
        @($results).Count | Should -Be 4
        @($results | ForEach-Object { $_.Output[0] } | Sort-Object) | Should -Be @('1-ok-private', '2-ok-private', '3-ok-private', '4-ok-private')
        @($results | Where-Object { $_.TimedOut -or $_.ErrorMessage }).Count | Should -Be 0
    }

    It 'stops an item that exceeds the timeout and still returns the others' {
        $results = InModuleScope RebootAudit {
            $block = { param($InputObject) if ($InputObject -eq 'slow') { Start-Sleep -Seconds 120 }; "$InputObject done" }
            Invoke-RebootAuditParallel -InputObject @('slow', 'fast') -ScriptBlock $block -ThrottleLimit 2 -TimeoutSeconds 8
        }
        $slow = $results | Where-Object { $_.InputObject -eq 'slow' }
        $fast = $results | Where-Object { $_.InputObject -eq 'fast' }
        $slow.TimedOut | Should -BeTrue
        $slow.ErrorMessage | Should -BeLike 'Timed out*'
        $fast.Output | Should -Be 'fast done'
    }

    It 'starts the timeout clock when an item starts, not while it is queued' {
        $results = InModuleScope RebootAudit {
            $block = { param($InputObject) Start-Sleep -Seconds 2; $InputObject }
            Invoke-RebootAuditParallel -InputObject @(1, 2, 3, 4) -ScriptBlock $block -ThrottleLimit 1 -TimeoutSeconds 6
        }
        @($results | Where-Object { $_.TimedOut }).Count | Should -Be 0
        @($results.Output | Sort-Object) | Should -Be @(1, 2, 3, 4)
    }

    It 'reports an item that throws as an error' {
        $result = InModuleScope RebootAudit {
            Invoke-RebootAuditParallel -InputObject @('x') -ScriptBlock { param($InputObject) throw "boom $InputObject" } -TimeoutSeconds 30
        }
        $result.ErrorMessage | Should -Be 'boom x'
        $result.TimedOut | Should -BeFalse
    }
}

Describe 'Get-RebootState on a real Windows machine' -Skip:($env:OS -ne 'Windows_NT') {
    It 'reads real registry values and keys through StdRegProv' {
        InModuleScope RebootAudit {
            Get-RebootAuditRegistryValue -Key 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name 'CurrentBuildNumber' -Type 'String' | Should -Match '^\d+$'
            Get-RebootAuditRegistryValue -Key 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name 'NoSuchValue-RebootAudit' -Type 'DWord' | Should -BeNullOrEmpty
            Get-RebootAuditRegistryValue -Key 'SOFTWARE\NoSuchKey-RebootAudit' -Name 'X' -Type 'String' | Should -BeNullOrEmpty
            Test-RebootAuditRegistryKey -Key 'SOFTWARE\Microsoft' | Should -BeTrue
            Test-RebootAuditRegistryKey -Key 'SOFTWARE\NoSuchKey-RebootAudit' | Should -BeFalse
        }
    }

    It 'collects the local machine' {
        $state = Get-RebootState -HistoryDays 7 -TimeoutSeconds 600
        $state.Status | Should -Be 'OK' -Because $state.Message
        $state.Transport | Should -Be 'Local'
        $state.LastBootUpTime | Should -BeOfType ([datetime])
        $state.OSBuildNumber | Should -Not -BeNullOrEmpty
        $state.ColdBootCount | Should -Not -BeNullOrEmpty
        $state.OSUBR | Should -Not -BeNullOrEmpty
        $state.PendingComputerRename | Should -BeOfType ([bool])
        $state.CbsRebootPending | Should -BeOfType ([bool])
        $state.WindowsUpdateRebootRequired | Should -BeOfType ([bool])
    }
}

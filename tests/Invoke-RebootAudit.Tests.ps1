BeforeAll {
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath '../src/RebootAudit/RebootAudit.psd1'
    Get-Module -Name RebootAudit | Remove-Module -Force
    Import-Module -Name $manifestPath -Force
}

AfterAll {
    Get-Module -Name RebootAudit | Remove-Module -Force
}

Describe 'Invoke-RebootAudit' {
    BeforeAll {
        $script:ExpectedColumns = @(
            'ComputerName', 'Status', 'Severity', 'Flags',
            'EffectiveUptimeDays', 'EffectiveUptimeIsMinimum', 'EffectiveUptimeSource', 'ReportedUptimeDays',
            'LastRealRestart', 'LastBootUpTime', 'LastBootType',
            'FastStartupEnabled', 'HiberbootEnabled', 'HiberbootPolicy', 'HibernateEnabled',
            'PendingReboot', 'PendingRebootSince', 'PendingRebootDays', 'PendingRebootOverDays',
            'NoRealRestartInDays', 'PatchedButNotRebooted',
            'CbsRebootPending', 'WindowsUpdateRebootRequired', 'PendingFileRenameOperations',
            'PendingComputerRename', 'PendingDomainJoin', 'ConfigMgrRebootPending',
            'LatestHotFixId', 'LatestHotFixInstalledOn',
            'ColdBootCount', 'FastStartupBootCount', 'HibernateResumeCount', 'BootCount',
            'OSCaption', 'OSBuildNumber', 'OSUBR', 'Transport', 'CollectedAt', 'Message'
        )
    }

    BeforeEach {
        function Get-TestAuditState {
            param([string]$Name, [string]$Status, [string]$Message, [hashtable]$Data)
            InModuleScope RebootAudit -Parameters @{ HostName = $Name; Status = $Status; Message = $Message; Values = $Data } {
                param($HostName, $Status, $Message, $Values)
                ConvertTo-RebootAuditState -ComputerName $HostName -Status $Status -Message $Message -Data $Values
            }
        }
        # OK: healthy. FAST: Fast Startup on only (Low). STALE: Fast Startup hides a 40-day-old
        # cold boot and a reboot has been pending for 20 days (High). DOWN: unreachable (Unknown).
        $script:Hosts = @('OK1', 'FAST', 'STALE', 'DOWN')
        Mock -ModuleName RebootAudit -CommandName Get-RebootAuditTarget -MockWith {
            foreach ($name in $script:Hosts) { [pscustomobject]@{ PSTypeName = 'RebootAudit.Target'; ComputerName = $name; DnsHostName = $null } }
        }
        Mock -ModuleName RebootAudit -CommandName Get-RebootState -MockWith {
            $now = [datetime]::UtcNow
            $base = @{
                CollectedAt             = $now
                HistoryDays             = 60
                Transport               = 'Wsman'
                HiberbootEnabled        = 0
                HibernateEnabled        = $true
                FastStartupEnabled      = $false
                LastBootUpTime          = $now.AddDays(-2)
                LastColdBoot            = $now.AddDays(-2)
                ColdBootCount           = 1
                FastStartupBootCount    = 0
                HibernateResumeCount    = 0
                RebootPending           = $false
                LatestHotFixId          = 'KB5048685'
                LatestHotFixInstalledOn = $now.Date.AddDays(-10)
                OSCaption               = 'Microsoft Windows 11 Enterprise'
            }
            foreach ($name in $ComputerName) {
                $data = $base.Clone()
                switch ($name) {
                    'FAST' { $data.HiberbootEnabled = 1; $data.FastStartupEnabled = $true }
                    'STALE' {
                        $data.HiberbootEnabled = 1; $data.FastStartupEnabled = $true
                        $data.LastColdBoot = $now.AddDays(-40); $data.FastStartupBootCount = 9
                        $data.RebootPending = $true; $data.CbsRebootPending = $true; $data.RebootPendingSince = $now.AddDays(-20)
                        $data.LatestHotFixInstalledOn = $now.Date.AddDays(-20)
                    }
                }
                if ($name -eq 'DOWN') {
                    Get-TestAuditState -Name $name -Status 'Unreachable' -Message 'The RPC server is <unavailable> & "down".' -Data @{ HistoryDays = 60 }
                }
                else {
                    Get-TestAuditState -Name $name -Status 'OK' -Data $data
                }
            }
        }
        $script:Out = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
    }

    Context 'output folder' {
        It 'writes CSV, JSON and HTML and returns their paths' {
            $result = Invoke-RebootAudit -OutputPath $script:Out
            $result.PSObject.TypeNames | Should -Contain 'RebootAudit.AuditResult'
            $result.OutputPath | Should -Be $script:Out
            foreach ($file in @($result.CsvPath, $result.JsonPath, $result.HtmlPath)) {
                Test-Path -LiteralPath $file -PathType Leaf | Should -BeTrue
                Split-Path -Path $file -Parent | Should -Be $script:Out
            }
            @($result.Risk).Count | Should -Be 4
            $result.Summary.HostsScanned | Should -Be 4
        }

        It 'passes the main parameters through to discovery, collection and analysis' {
            $result = Invoke-RebootAudit -OutputPath $script:Out -SearchBase 'OU=PCs,DC=contoso,DC=com' -StaleDays 30 -HistoryDays 30 -ThrottleLimit 4 -NoRealRestartDays 60
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootAuditTarget -Times 1 -Exactly -ParameterFilter {
                $SearchBase -eq 'OU=PCs,DC=contoso,DC=com' -and $StaleDays -eq 30
            }
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootState -ParameterFilter { $HistoryDays -eq 30 -and $ThrottleLimit -eq 4 }
            ($result.Risk | Where-Object ComputerName -eq 'STALE').NoRealRestartThresholdDays | Should -Be 60
        }

        It 'passes explicit computer names, including from the pipeline' {
            $null = 'PC1', 'PC2' | Invoke-RebootAudit -OutputPath $script:Out
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootAuditTarget -Times 1 -Exactly -ParameterFilter {
                ($ComputerName -join ',') -eq 'PC1,PC2'
            }
        }

        It 'still writes all three reports when no host was found' {
            $script:Hosts = @()
            $result = Invoke-RebootAudit -OutputPath $script:Out
            $result.Summary.HostsScanned | Should -Be 0
            @((Get-Content -LiteralPath $result.CsvPath -TotalCount 1).Split(',') | ForEach-Object { $_.Trim('"') }) | Should -Be $script:ExpectedColumns
            (Get-Content -LiteralPath $result.HtmlPath -Raw) | Should -Match 'No hosts were scanned'
            @((Get-Content -LiteralPath $result.JsonPath -Raw | ConvertFrom-Json).Hosts).Count | Should -Be 0
        }

        It 'never writes the credential to the reports' {
            $secret = New-Object -TypeName System.Security.SecureString
            foreach ($char in 'Sup3r-S3cret!'.ToCharArray()) { $secret.AppendChar($char) }
            $credential = New-Object -TypeName System.Management.Automation.PSCredential -ArgumentList 'CONTOSO\auditor', $secret
            $result = Invoke-RebootAudit -OutputPath $script:Out -Credential $credential
            Should -Invoke -ModuleName RebootAudit -CommandName Get-RebootState -ParameterFilter { $Credential.UserName -eq 'CONTOSO\auditor' }
            foreach ($file in @($result.CsvPath, $result.JsonPath, $result.HtmlPath)) {
                $text = Get-Content -LiteralPath $file -Raw
                $text | Should -Not -Match 'Sup3r-S3cret'
                $text | Should -Not -Match 'auditor'
            }
        }
    }

    Context 'CSV' {
        It 'has one row per host with the expected columns' {
            $result = Invoke-RebootAudit -OutputPath $script:Out
            $rows = @(Import-Csv -LiteralPath $result.CsvPath)
            $rows.Count | Should -Be 4
            @($rows[0].PSObject.Properties.Name) | Should -Be $script:ExpectedColumns
            ($rows | Where-Object ComputerName -eq 'STALE').Severity | Should -Be 'High'
            ($rows | Where-Object ComputerName -eq 'FAST').Severity | Should -Be 'Low'
            ($rows | Where-Object ComputerName -eq 'DOWN').Status | Should -Be 'Unreachable'
            ($rows | Where-Object ComputerName -eq 'STALE').CbsRebootPending | Should -Be 'True'
            ($rows | Where-Object ComputerName -eq 'STALE').OSCaption | Should -Be 'Microsoft Windows 11 Enterprise'
        }

        It 'writes culture-independent numbers and ISO 8601 UTC dates' {
            $result = Invoke-RebootAudit -OutputPath $script:Out
            $stale = Import-Csv -LiteralPath $result.CsvPath | Where-Object ComputerName -eq 'STALE'
            $stale.EffectiveUptimeDays | Should -Match '^40(\.\d)?$'
            $stale.LastRealRestart | Should -Match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$'
        }
    }

    Context 'JSON' {
        It 'contains run metadata, the summary and the full risk and state per host' {
            $result = Invoke-RebootAudit -OutputPath $script:Out
            $raw = Get-Content -LiteralPath $result.JsonPath -Raw
            # Arrays must stay plain JSON arrays on 5.1 too (not {"value": [...], "Count": n}).
            $raw | Should -Not -Match '"Count"\s*:'
            $json = $raw | ConvertFrom-Json
            $json.Summary.TopOffenders[0].ComputerName | Should -Be 'STALE'
            $json.Tool | Should -Be 'RebootAudit'
            $json.SchemaVersion | Should -Be 1
            $json.Run.PendingRebootDays | Should -Be 7
            $json.Summary.HostsScanned | Should -Be 4
            @($json.Hosts).Count | Should -Be 4
            $stale = $json.Hosts | Where-Object ComputerName -eq 'STALE'
            $stale.Risk.Severity | Should -Be 'High'
            $stale.State.CbsRebootPending | Should -BeTrue
            $stale.State.HiberbootEnabled | Should -Be 1
            $stale.State.PSObject.Properties.Name | Should -Contain 'BootEvents'
        }
    }

    Context 'HTML' {
        BeforeAll {
            $script:Result = $null
        }

        BeforeEach {
            $script:Result = Invoke-RebootAudit -OutputPath $script:Out
            $script:Html = Get-Content -LiteralPath $script:Result.HtmlPath -Raw
        }

        It 'is a complete HTML document with the expected sections' {
            $script:Html | Should -Match '^\s*<!DOCTYPE html>'
            $script:Html | Should -Match '</html>\s*$'
            foreach ($id in @('summary', 'host-table', 'host-details', 'hosts')) {
                $script:Html | Should -Match ('id="' + $id + '"')
            }
        }

        It 'shows the summary cards: Fast Startup %, cold-boot rate and pending reboots' {
            # FAST and STALE of 3 readable hosts have Fast Startup on; 3 cold boots of 12 boots.
            $script:Html | Should -Match '(?s)id="card-faststartup".*?Fast Startup on.*?66\.7%'
            $script:Html | Should -Match '(?s)id="card-coldboot".*?Real cold-boot rate.*?25%'
            $script:Html | Should -Match '(?s)id="card-pending".*?Pending reboots.*?class="value">1<'
        }

        It 'has a sortable host table with one row and one details block per host' {
            $script:Html | Should -Match '<th data-col="ComputerName"'
            $script:Html | Should -Match 'addEventListener\(''click'''
            ([regex]::Matches($script:Html, '<details id="host-\d+"')).Count | Should -Be 4
            foreach ($name in $script:Hosts) { $script:Html | Should -Match ">$name<" }
        }

        It 'is self-contained: no external scripts, styles or images' {
            $script:Html | Should -Not -Match '(?i)<(script|img|iframe)[^>]+src='
            $script:Html | Should -Not -Match '(?i)<link\b'
            $script:Html | Should -Not -Match '(?i)(https?:)?//[a-z0-9.-]+\.[a-z]{2,}/'
            $script:Html | Should -Not -Match '(?i)@import'
        }

        It 'HTML-encodes host data' {
            $script:Html | Should -Match 'The RPC server is &lt;unavailable&gt; &amp; &quot;down&quot;\.'
            $script:Html | Should -Not -Match '<unavailable>'
        }
    }

    Context '-FailOn' {
        It 'does not throw without -FailOn' {
            { Invoke-RebootAudit -OutputPath $script:Out } | Should -Not -Throw
        }

        It 'throws a terminating RebootAudit.FailOn error when a host meets the severity' {
            { Invoke-RebootAudit -OutputPath $script:Out -FailOn High } | Should -Throw -ErrorId 'RebootAudit.FailOn' -ExpectedMessage '*STALE*'
        }

        It 'counts higher severities too' {
            $err = $null
            try { $null = Invoke-RebootAudit -OutputPath $script:Out -FailOn Low } catch { $err = $_ }
            $err | Should -Not -BeNullOrEmpty
            $err.Exception.Message | Should -Match '^2 host\(s\) at severity Low or higher'
            @($err.TargetObject | Sort-Object) | Should -Be @('FAST', 'STALE')
        }

        It 'does not throw when no host meets the severity, and unreachable hosts never trip it' {
            $script:Hosts = @('OK1', 'FAST', 'DOWN')
            $result = Invoke-RebootAudit -OutputPath $script:Out -FailOn Medium
            $result.FailOn | Should -Be 'Medium'
            @($result.FailingHosts).Count | Should -Be 0
        }

        It 'writes the reports before failing' {
            { Invoke-RebootAudit -OutputPath $script:Out -FailOn High } | Should -Throw
            foreach ($name in @('reboot-audit.csv', 'reboot-audit.json', 'reboot-audit.html')) {
                Test-Path -LiteralPath (Join-Path -Path $script:Out -ChildPath $name) | Should -BeTrue
            }
        }

        It 'makes a script run with -File exit non-zero' {
            $pwsh = (Get-Process -Id $PID).Path
            $script = Join-Path -Path $TestDrive -ChildPath 'failon.ps1'
            $manifest = (Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '../src/RebootAudit/RebootAudit.psd1')).Path
            Set-Content -LiteralPath $script -Value @"
Import-Module -Name '$manifest' -Force
& (Get-Module RebootAudit) { function script:Get-RebootAuditTarget { [pscustomobject]@{ ComputerName = 'PC1' } } }
& (Get-Module RebootAudit) { function script:Get-RebootState { process { ConvertTo-RebootAuditState -ComputerName 'PC1' -Status 'OK' -Data @{ FastStartupEnabled = `$true; HibernateEnabled = `$true; RebootPending = `$false } } } }
Invoke-RebootAudit -OutputPath '$($script:Out)' -FailOn Low
Write-Output 'not reached'
"@
            # Windows PowerShell 5.1 turns redirected native stderr into an error under 'Stop'.
            $ErrorActionPreference = 'Continue'
            $output = & $pwsh -NoProfile -NonInteractive -File $script 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 1
            $output | Should -Not -Match 'not reached'
        }
    }
}

BeforeAll {
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath '../src/RebootAudit/RebootAudit.psd1'
    Get-Module -Name RebootAudit | Remove-Module -Force
    Import-Module -Name $manifestPath -Force

    $script:Now = [datetime]::SpecifyKind([datetime]'2026-12-14T12:00:00', [System.DateTimeKind]::Utc)

    # A healthy host: Fast Startup off, restarted 3 days ago, patched before that, nothing pending.
    function Get-TestState {
        param(
            [string]$Name = 'PC1',
            [string]$Status = 'OK',
            [hashtable]$Data = @{}
        )
        $values = @{
            CollectedAt             = $script:Now
            HistoryDays             = 60
            HiberbootEnabled        = 0
            HibernateEnabled        = $false
            FastStartupEnabled      = $false
            LastBootUpTime          = $script:Now.AddDays(-3)
            LastColdBoot            = $script:Now.AddDays(-3)
            ColdBootCount           = 2
            FastStartupBootCount    = 0
            HibernateResumeCount    = 0
            RebootPending           = $false
            LatestHotFixId          = 'KB5048685'
            LatestHotFixInstalledOn = $script:Now.Date.AddDays(-10)
        }
        if ($Status -ne 'OK') { $values = @{ CollectedAt = $script:Now; HistoryDays = 60 } }
        foreach ($key in $Data.Keys) { $values[$key] = $Data[$key] }
        InModuleScope RebootAudit -Parameters @{ HostName = $Name; Status = $Status; Values = $values } {
            param($HostName, $Status, $Values)
            ConvertTo-RebootAuditState -ComputerName $HostName -Status $Status -Data $Values
        }
    }

    # Kernel-Boot 27 events as Get-RebootState returns them: one per boot, days before $script:Now.
    function Get-TestBootEvent {
        param([double[]]$DaysAgo, [int]$BootType = 1)
        foreach ($day in $DaysAgo) {
            [pscustomobject]@{ TimeCreated = $script:Now.AddDays(-$day); BootType = $BootType }
        }
    }

    function Get-TestRisk {
        param([hashtable]$Data = @{}, [hashtable]$Parameters = @{})
        Get-TestState -Data $Data | Measure-RebootRisk @Parameters
    }
}

AfterAll {
    Get-Module -Name RebootAudit | Remove-Module -Force
}

Describe 'Measure-RebootRisk' {
    Context 'healthy host' {
        It 'is OK with no risk flags' {
            $risk = Get-TestRisk
            $risk.PSObject.TypeNames | Should -Contain 'RebootAudit.Risk'
            $risk.Severity | Should -Be 'OK'
            $risk.Flags | Should -Be ''
            $risk.FastStartupEnabled | Should -BeFalse
            $risk.PendingReboot | Should -BeFalse
            $risk.PendingRebootOverDays | Should -BeFalse
            $risk.NoRealRestartInDays | Should -BeFalse
            $risk.PatchedButNotRebooted | Should -BeFalse
            $risk.HibernateDisabled | Should -BeTrue
            $risk.PendingRebootThresholdDays | Should -Be 7
            $risk.NoRealRestartThresholdDays | Should -Be 14
        }
    }

    Context 'effective uptime' {
        It 'uses the last cold boot, not LastBootUpTime' {
            $risk = Get-TestRisk -Data @{ FastStartupEnabled = $true; LastBootUpTime = $script:Now.AddDays(-1); LastColdBoot = $script:Now.AddDays(-20.34) }
            $risk.EffectiveUptimeDays | Should -Be 20.3
            $risk.ReportedUptimeDays | Should -Be 1
            $risk.EffectiveUptimeSource | Should -Be 'ColdBootEvent'
            $risk.EffectiveUptimeIsMinimum | Should -BeFalse
            $risk.LastRealRestart | Should -Be $script:Now.AddDays(-20.34)
        }

        It 'reports the age of the oldest logged boot as a minimum when no cold boot was logged' {
            $risk = Get-TestRisk -Data @{ FastStartupEnabled = $true; LastBootUpTime = $script:Now.AddDays(-2); LastColdBoot = $null; ColdBootCount = 0; FastStartupBootCount = 3; BootEvents = @(Get-TestBootEvent -DaysAgo 2, 20, 58.5) }
            $risk.EffectiveUptimeDays | Should -Be 58.5
            $risk.EffectiveUptimeIsMinimum | Should -BeTrue
            $risk.EffectiveUptimeSource | Should -Be 'NoColdBootInHistory'
            $risk.LastRealRestart | Should -BeNullOrEmpty
            $risk.NoRealRestartInDays | Should -BeTrue
        }

        It 'uses the reported uptime as the minimum when it is longer than the history window' {
            $risk = Get-TestRisk -Data @{ LastBootUpTime = $script:Now.AddDays(-75); LastColdBoot = $null; ColdBootCount = 0 }
            $risk.EffectiveUptimeDays | Should -Be 75
            $risk.EffectiveUptimeIsMinimum | Should -BeTrue
        }

        It 'treats an empty boot history with a recent LastBootUpTime as unreadable (log wrapped)' {
            $off = Get-TestRisk -Data @{ LastBootUpTime = $script:Now.AddDays(-5); LastColdBoot = $null; ColdBootCount = 0; LatestHotFixInstalledOn = $script:Now.Date.AddDays(-2) }
            $off.EffectiveUptimeSource | Should -Be 'LastBootUpTime'
            $off.EffectiveUptimeDays | Should -Be 5
            $off.NoRealRestartInDays | Should -BeFalse
            $off.Severity | Should -Not -Be 'High'
            $on = Get-TestRisk -Data @{ FastStartupEnabled = $true; LastBootUpTime = $script:Now.AddDays(-5); LastColdBoot = $null; ColdBootCount = 0 }
            $on.EffectiveUptimeDays | Should -BeNullOrEmpty
            $on.NoRealRestartInDays | Should -BeNullOrEmpty
        }

        It 'does not claim the whole history window when the log wrapped part-way through it' {
            # The log keeps only ~15 days of boots; the real restart (18 days ago) and the hotfix
            # (20 days ago, before that restart) are older than what the log proves.
            $risk = Get-TestRisk -Data @{ FastStartupEnabled = $true; HibernateEnabled = $true; LastBootUpTime = $script:Now.AddDays(-1); LastColdBoot = $null; ColdBootCount = 0; FastStartupBootCount = 5; BootEvents = @(Get-TestBootEvent -DaysAgo 1, 4, 8, 11, 15); LatestHotFixInstalledOn = $script:Now.Date.AddDays(-20) }
            $risk.EffectiveUptimeDays | Should -Be 15
            $risk.EffectiveUptimeIsMinimum | Should -BeTrue
            $risk.EffectiveUptimeSource | Should -Be 'NoColdBootInHistory'
            $risk.NoRealRestartInDays | Should -BeTrue
            $risk.PatchedButNotRebooted | Should -BeNullOrEmpty
            $risk.Severity | Should -Be 'Medium'
        }

        It 'leaves NoRealRestartInDays unknown when the proven minimum is below the threshold' {
            $risk = Get-TestRisk -Data @{ FastStartupEnabled = $true; LastBootUpTime = $script:Now.AddDays(-1); LastColdBoot = $null; ColdBootCount = 0; FastStartupBootCount = 2; BootEvents = @(Get-TestBootEvent -DaysAgo 1, 6) }
            $risk.EffectiveUptimeDays | Should -Be 6
            $risk.EffectiveUptimeIsMinimum | Should -BeTrue
            $risk.NoRealRestartInDays | Should -BeNullOrEmpty
            $risk.Severity | Should -Be 'Low'
        }

        It 'uses LastBootUpTime as the proven minimum when the boot events carry no times' {
            $risk = Get-TestRisk -Data @{ FastStartupEnabled = $true; LastBootUpTime = $script:Now.AddDays(-2); LastColdBoot = $null; ColdBootCount = 0; FastStartupBootCount = 3 }
            $risk.EffectiveUptimeDays | Should -Be 2
            $risk.EffectiveUptimeIsMinimum | Should -BeTrue
            $risk.NoRealRestartInDays | Should -BeNullOrEmpty
        }

        It 'falls back to LastBootUpTime when events are unreadable and Fast Startup is off' {
            $risk = Get-TestRisk -Data @{ LastBootUpTime = $script:Now.AddDays(-30); LastColdBoot = $null; ColdBootCount = $null }
            $risk.EffectiveUptimeDays | Should -Be 30
            $risk.EffectiveUptimeSource | Should -Be 'LastBootUpTime'
            $risk.NoRealRestartInDays | Should -BeTrue
        }

        It 'is unknown when events are unreadable and Fast Startup is on' {
            $risk = Get-TestRisk -Data @{ FastStartupEnabled = $true; LastBootUpTime = $script:Now.AddDays(-30); LastColdBoot = $null; ColdBootCount = $null }
            $risk.EffectiveUptimeDays | Should -BeNullOrEmpty
            $risk.EffectiveUptimeSource | Should -BeNullOrEmpty
            $risk.NoRealRestartInDays | Should -BeNullOrEmpty
            $risk.PatchedButNotRebooted | Should -BeNullOrEmpty
            $risk.BootCount | Should -BeNullOrEmpty
            $risk.Severity | Should -Be 'Low'
        }
    }

    Context 'flags' {
        It 'FastStartupEnabled alone is Low' {
            $risk = Get-TestRisk -Data @{ FastStartupEnabled = $true; HibernateEnabled = $true }
            $risk.FastStartupEnabled | Should -BeTrue
            $risk.HibernateDisabled | Should -BeFalse
            $risk.Flags | Should -Be 'FastStartupEnabled'
            $risk.Severity | Should -Be 'Low'
        }

        It 'HibernateDisabled is informational and $null when unknown' {
            (Get-TestRisk -Data @{ HibernateEnabled = $null }).HibernateDisabled | Should -BeNullOrEmpty
            $risk = Get-TestRisk -Data @{ HibernateEnabled = $false }
            $risk.Flags | Should -Not -Match 'Hibernate'
            $risk.Severity | Should -Be 'OK'
        }

        It 'PendingReboot within the threshold is Medium' {
            $risk = Get-TestRisk -Data @{ RebootPending = $true; RebootPendingSince = $script:Now.AddDays(-2) }
            $risk.PendingReboot | Should -BeTrue
            $risk.PendingRebootDays | Should -Be 2
            $risk.PendingRebootOverDays | Should -BeFalse
            $risk.Flags | Should -Be 'PendingReboot'
            $risk.Severity | Should -Be 'Medium'
        }

        It 'PendingRebootOverDays is High' {
            $risk = Get-TestRisk -Data @{ RebootPending = $true; RebootPendingSince = $script:Now.AddDays(-9) }
            $risk.PendingRebootDays | Should -Be 9
            $risk.PendingRebootOverDays | Should -BeTrue
            $risk.Flags | Should -Be 'PendingReboot, PendingRebootOverDays'
            $risk.Severity | Should -Be 'High'
        }

        It 'PendingRebootOverDays is $null when the start of the pending reboot is unknown' {
            $risk = Get-TestRisk -Data @{ RebootPending = $true }
            $risk.PendingRebootOverDays | Should -BeNullOrEmpty
            $risk.PendingRebootDays | Should -BeNullOrEmpty
        }

        It 'PendingRebootOverDays falls back to the hotfix date when patched but not rebooted' {
            $risk = Get-TestRisk -Data @{ RebootPending = $true; LatestHotFixInstalledOn = $script:Now.Date.AddDays(-1); LastColdBoot = $script:Now.AddDays(-12) }
            $risk.PendingRebootSince | Should -Be $script:Now.Date.AddDays(-1)
            $risk.PendingRebootDays | Should -Be 1.5
            $risk.PendingRebootOverDays | Should -BeFalse
        }

        It 'PendingReboot unknown leaves PendingRebootOverDays unknown' {
            $risk = Get-TestRisk -Data @{ RebootPending = $null }
            $risk.PendingReboot | Should -BeNullOrEmpty
            $risk.PendingRebootOverDays | Should -BeNullOrEmpty
        }

        It 'NoRealRestartInDays is Medium on its own' {
            $risk = Get-TestRisk -Data @{ LastColdBoot = $script:Now.AddDays(-15); LatestHotFixInstalledOn = $script:Now.Date.AddDays(-20) }
            $risk.NoRealRestartInDays | Should -BeTrue
            $risk.PatchedButNotRebooted | Should -BeFalse
            $risk.Flags | Should -Be 'NoRealRestartInDays'
            $risk.Severity | Should -Be 'Medium'
        }

        It 'NoRealRestartInDays is not set at exactly the threshold' {
            (Get-TestRisk -Data @{ LastColdBoot = $script:Now.AddDays(-14) }).NoRealRestartInDays | Should -BeFalse
        }

        It 'PatchedButNotRebooted is Medium on its own' {
            $risk = Get-TestRisk -Data @{ LastColdBoot = $script:Now.AddDays(-5); LatestHotFixInstalledOn = $script:Now.Date.AddDays(-1) }
            $risk.PatchedButNotRebooted | Should -BeTrue
            $risk.Flags | Should -Be 'PatchedButNotRebooted'
            $risk.Severity | Should -Be 'Medium'
        }

        It 'PatchedButNotRebooted ignores a hotfix installed on the day of the restart' {
            $restart = $script:Now.Date.AddDays(-2).AddHours(15)
            $risk = Get-TestRisk -Data @{ LastColdBoot = $restart; LatestHotFixInstalledOn = $restart.Date }
            $risk.PatchedButNotRebooted | Should -BeFalse
        }

        It 'PatchedButNotRebooted is $null without hotfix data' {
            (Get-TestRisk -Data @{ LatestHotFixInstalledOn = $null }).PatchedButNotRebooted | Should -BeNullOrEmpty
        }

        It 'PatchedButNotRebooted is set when no cold boot was logged since before the hotfix' {
            $risk = Get-TestRisk -Data @{ LastColdBoot = $null; ColdBootCount = 0; FastStartupBootCount = 4; BootEvents = @(Get-TestBootEvent -DaysAgo 3, 10, 20, 30); LatestHotFixInstalledOn = $script:Now.Date.AddDays(-4) }
            $risk.PatchedButNotRebooted | Should -BeTrue
            $risk.Severity | Should -Be 'High'
        }

        It 'PatchedButNotRebooted is $null when the hotfix is older than a minimum uptime' {
            $risk = Get-TestRisk -Data @{ LastColdBoot = $null; ColdBootCount = 0; FastStartupBootCount = 4; BootEvents = @(Get-TestBootEvent -DaysAgo 3, 10, 30, 59); LatestHotFixInstalledOn = $script:Now.Date.AddDays(-70) }
            $risk.EffectiveUptimeIsMinimum | Should -BeTrue
            $risk.PatchedButNotRebooted | Should -BeNullOrEmpty
        }

        It 'NoRealRestartInDays with PendingReboot is High' {
            $risk = Get-TestRisk -Data @{ LastColdBoot = $script:Now.AddDays(-47); LatestHotFixInstalledOn = $script:Now.Date.AddDays(-50); RebootPending = $true }
            $risk.Severity | Should -Be 'High'
            $risk.Flags | Should -Be 'PendingReboot, NoRealRestartInDays'
        }
    }

    Context 'failed hosts' {
        It 'gives severity Unknown and $null flags' {
            $risk = Get-TestState -Status 'Unreachable' | Measure-RebootRisk
            $risk.Severity | Should -Be 'Unknown'
            $risk.Status | Should -Be 'Unreachable'
            $risk.Flags | Should -Be ''
            $risk.FastStartupEnabled | Should -BeNullOrEmpty
            $risk.NoRealRestartInDays | Should -BeNullOrEmpty
            $risk.EffectiveUptimeDays | Should -BeNullOrEmpty
        }
    }

    Context 'pipeline' {
        It 'returns one object per host and skips $null and objects without a ComputerName' {
            $states = @((Get-TestState -Name 'A'), $null, (Get-TestState -Name 'B'))
            $risks = @($states | Measure-RebootRisk)
            $risks.ComputerName | Should -Be @('A', 'B')
            @([pscustomobject]@{ Foo = 1 } | Measure-RebootRisk -WarningAction SilentlyContinue).Count | Should -Be 0
        }
    }

    Context 'thresholds' {
        BeforeAll {
            $script:Pending = @{ RebootPending = $true; RebootPendingSince = $script:Now.AddDays(-10); LastColdBoot = $script:Now.AddDays(-20); LatestHotFixInstalledOn = $script:Now.Date.AddDays(-30) }
        }

        It 'uses parameters' {
            $risk = Get-TestRisk -Data $script:Pending -Parameters @{ PendingRebootDays = 12; NoRealRestartDays = 21 }
            $risk.PendingRebootOverDays | Should -BeFalse
            $risk.NoRealRestartInDays | Should -BeFalse
            $risk.PendingRebootThresholdDays | Should -Be 12
            $risk.NoRealRestartThresholdDays | Should -Be 21
        }

        It 'reads a JSON config file' {
            $path = Join-Path -Path $TestDrive -ChildPath 'thresholds.json'
            Set-Content -LiteralPath $path -Value '{ "PendingRebootDays": 12, "NoRealRestartDays": 21 }'
            $risk = Get-TestRisk -Data $script:Pending -Parameters @{ ConfigPath = $path }
            $risk.PendingRebootThresholdDays | Should -Be 12
            $risk.NoRealRestartThresholdDays | Should -Be 21
        }

        It 'reads a PSD1 config file and keeps defaults for missing keys' {
            $path = Join-Path -Path $TestDrive -ChildPath 'thresholds.psd1'
            Set-Content -LiteralPath $path -Value '@{ NoRealRestartDays = 30 }'
            $risk = Get-TestRisk -Data $script:Pending -Parameters @{ ConfigPath = $path }
            $risk.PendingRebootThresholdDays | Should -Be 7
            $risk.NoRealRestartThresholdDays | Should -Be 30
        }

        It 'lets parameters win over the config file' {
            $path = Join-Path -Path $TestDrive -ChildPath 'precedence.json'
            Set-Content -LiteralPath $path -Value '{ "PendingRebootDays": 12, "NoRealRestartDays": 21 }'
            $risk = Get-TestRisk -Data $script:Pending -Parameters @{ ConfigPath = $path; PendingRebootDays = 3 }
            $risk.PendingRebootThresholdDays | Should -Be 3
            $risk.NoRealRestartThresholdDays | Should -Be 21
        }

        It 'rejects unknown keys, bad values, missing files and other extensions' {
            $unknown = Join-Path -Path $TestDrive -ChildPath 'unknown.json'
            Set-Content -LiteralPath $unknown -Value '{ "PendingDays": 3 }'
            $bad = Join-Path -Path $TestDrive -ChildPath 'bad.psd1'
            Set-Content -LiteralPath $bad -Value "@{ PendingRebootDays = 'soon' }"
            $zero = Join-Path -Path $TestDrive -ChildPath 'zero.json'
            Set-Content -LiteralPath $zero -Value '{ "NoRealRestartDays": 0 }'
            $text = Join-Path -Path $TestDrive -ChildPath 'thresholds.txt'
            Set-Content -LiteralPath $text -Value 'PendingRebootDays=3'
            $state = Get-TestState

            { $state | Measure-RebootRisk -ConfigPath $unknown } | Should -Throw '*Unknown threshold*'
            { $state | Measure-RebootRisk -ConfigPath $bad } | Should -Throw '*whole number*'
            { $state | Measure-RebootRisk -ConfigPath $zero } | Should -Throw '*whole number*'
            { $state | Measure-RebootRisk -ConfigPath $text } | Should -Throw '*.json or .psd1*'
            { $state | Measure-RebootRisk -ConfigPath (Join-Path -Path $TestDrive -ChildPath 'missing.json') } | Should -Throw '*not found*'
        }
    }
}

Describe 'Get-RebootRiskSummary' {
    BeforeAll {
        $states = @(
            # OK, Fast Startup off: 4 cold boots of 4.
            Get-TestState -Name 'GOOD' -Data @{ ColdBootCount = 4 }
            # Fast Startup on, 47 days without a real restart, patched since: High. 1 cold of 10 boots.
            Get-TestState -Name 'STALE' -Data @{ FastStartupEnabled = $true; LastColdBoot = $script:Now.AddDays(-47); ColdBootCount = 1; FastStartupBootCount = 8; HibernateResumeCount = 1; LatestHotFixInstalledOn = $script:Now.Date.AddDays(-4) }
            # Fast Startup on only: Low. 1 cold of 6 boots.
            Get-TestState -Name 'FAST' -Data @{ FastStartupEnabled = $true; ColdBootCount = 1; FastStartupBootCount = 5 }
            # Pending for 2 days: Medium. Fast Startup unknown, boot events unreadable.
            Get-TestState -Name 'PEND' -Data @{ FastStartupEnabled = $null; RebootPending = $true; RebootPendingSince = $script:Now.AddDays(-2); ColdBootCount = $null; FastStartupBootCount = $null; HibernateResumeCount = $null }
            Get-TestState -Name 'DOWN' -Status 'Unreachable'
            Get-TestState -Name 'DENIED' -Status 'AccessDenied'
        )
        $script:Summary = $states | Measure-RebootRisk | Get-RebootRiskSummary
    }

    It 'counts scanned, OK and failed hosts' {
        $script:Summary.PSObject.TypeNames | Should -Contain 'RebootAudit.Summary'
        $script:Summary.HostsScanned | Should -Be 6
        $script:Summary.HostsOk | Should -Be 4
        $script:Summary.HostsFailed | Should -Be 2
    }

    It 'computes the Fast Startup percentage over OK hosts where it is known' {
        $script:Summary.FastStartupEnabledCount | Should -Be 2
        $script:Summary.FastStartupEnabledPercent | Should -Be 66.7
    }

    It 'computes the fleet cold-boot rate as cold boots over all boots, including hibernate resumes' {
        $script:Summary.ColdBootCount | Should -Be 6
        $script:Summary.BootCount | Should -Be 20
        $script:Summary.ColdBootRatePercent | Should -Be 30
    }

    It 'counts flags and severities' {
        $script:Summary.PendingRebootCount | Should -Be 1
        $script:Summary.PendingRebootOverDaysCount | Should -Be 0
        $script:Summary.NoRealRestartInDaysCount | Should -Be 1
        $script:Summary.PatchedButNotRebootedCount | Should -Be 1
        $script:Summary.HighCount | Should -Be 1
        $script:Summary.MediumCount | Should -Be 1
        $script:Summary.LowCount | Should -Be 1
        $script:Summary.OkCount | Should -Be 1
    }

    It 'lists offenders by effective uptime, longest first, and honors -Top' {
        @($script:Summary.TopOffenders.ComputerName) | Should -Be @('STALE', 'FAST', 'PEND')
        $script:Summary.TopOffenders[0].EffectiveUptimeDays | Should -Be 47
        $script:Summary.TopOffenders[0].Severity | Should -Be 'High'
        $top = Get-TestState -Name 'STALE' -Data @{ FastStartupEnabled = $true; LastColdBoot = $script:Now.AddDays(-47) } |
            Measure-RebootRisk | Get-RebootRiskSummary -Top 0
        @($top.TopOffenders).Count | Should -Be 0
    }

    It 'returns $null percentages when nothing could be counted' {
        $summary = Get-TestState -Name 'DOWN' -Status 'Error' | Measure-RebootRisk | Get-RebootRiskSummary
        $summary.HostsFailed | Should -Be 1
        $summary.FastStartupEnabledPercent | Should -BeNullOrEmpty
        $summary.ColdBootRatePercent | Should -BeNullOrEmpty
    }
}

Describe 'Export-RebootRiskBaseline and Compare-RebootRiskBaseline' {
    BeforeAll {
        $script:BaselinePath = Join-Path -Path $TestDrive -ChildPath 'baseline.json'
        $before = @(
            Get-TestState -Name 'FIXED' -Data @{ RebootPending = $true; RebootPendingSince = $script:Now.AddDays(-9) }
            Get-TestState -Name 'NEWBAD'
            Get-TestState -Name 'WORSE' -Data @{ FastStartupEnabled = $true }
            Get-TestState -Name 'SAME' -Data @{ FastStartupEnabled = $true }
            Get-TestState -Name 'DOWNNOW' -Data @{ FastStartupEnabled = $true }
            Get-TestState -Name 'GONE' -Data @{ FastStartupEnabled = $true }
            Get-TestState -Name 'BETTER' -Data @{ RebootPending = $true; RebootPendingSince = $script:Now.AddDays(-9) }
        )
        $script:File = $before | Measure-RebootRisk | Export-RebootRiskBaseline -Path $script:BaselinePath

        $after = @(
            Get-TestState -Name 'fixed'
            Get-TestState -Name 'NEWBAD' -Data @{ LastColdBoot = $script:Now.AddDays(-30); LatestHotFixInstalledOn = $script:Now.Date.AddDays(-40) }
            Get-TestState -Name 'WORSE' -Data @{ FastStartupEnabled = $true; RebootPending = $true; RebootPendingSince = $script:Now.AddDays(-1) }
            Get-TestState -Name 'SAME' -Data @{ FastStartupEnabled = $true }
            Get-TestState -Name 'DOWNNOW' -Status 'Unreachable'
            Get-TestState -Name 'BETTER' -Data @{ FastStartupEnabled = $true }
            Get-TestState -Name 'BRANDNEW' -Data @{ FastStartupEnabled = $true }
        )
        $script:Changes = @{}
        foreach ($change in @($after | Measure-RebootRisk | Compare-RebootRiskBaseline -BaselinePath $script:BaselinePath)) {
            $script:Changes[$change.ComputerName] = $change
        }
    }

    It 'writes a JSON baseline with thresholds and one entry per host' {
        $script:File.FullName | Should -Be (Get-Item -LiteralPath $script:BaselinePath).FullName
        $json = Get-Content -LiteralPath $script:BaselinePath -Raw | ConvertFrom-Json
        $json.SchemaVersion | Should -Be 1
        $json.Thresholds.PendingRebootDays | Should -Be 7
        $json.Thresholds.NoRealRestartDays | Should -Be 14
        @($json.Hosts).Count | Should -Be 7
        $fixed = @($json.Hosts) | Where-Object { $_.ComputerName -eq 'FIXED' }
        $fixed.Severity | Should -Be 'High'
        $fixed.Flags | Should -Be 'PendingReboot, PendingRebootOverDays'
    }

    It 'reports a new offender with its new flags' {
        $script:Changes['NEWBAD'].Change | Should -Be 'NewOffender'
        $script:Changes['NEWBAD'].BaselineSeverity | Should -Be 'OK'
        $script:Changes['NEWBAD'].CurrentSeverity | Should -Be 'Medium'
        $script:Changes['NEWBAD'].NewFlags | Should -Be 'NoRealRestartInDays'
        $script:Changes['NEWBAD'].CurrentEffectiveUptimeDays | Should -Be 30
    }

    It 'reports a fixed host (names match case-insensitively) with its cleared flags' {
        $script:Changes['FIXED'].Change | Should -Be 'Fixed'
        $script:Changes['FIXED'].ClearedFlags | Should -Be 'PendingReboot, PendingRebootOverDays'
    }

    It 'reports worse, improved and unchanged offenders' {
        $script:Changes['WORSE'].Change | Should -Be 'Worse'
        $script:Changes['WORSE'].NewFlags | Should -Be 'PendingReboot'
        $script:Changes['BETTER'].Change | Should -Be 'Improved'
        $script:Changes['SAME'].Change | Should -Be 'StillOffender'
    }

    It 'never reports an unreachable or missing host as fixed' {
        $script:Changes['DOWNNOW'].Change | Should -Be 'Unknown'
        $script:Changes['DOWNNOW'].CurrentSeverity | Should -Be 'Unknown'
        $script:Changes['GONE'].Change | Should -Be 'NotScanned'
        $script:Changes['GONE'].CurrentSeverity | Should -BeNullOrEmpty
    }

    It 'reports a host that is not in the baseline' {
        $script:Changes['BRANDNEW'].Change | Should -Be 'NewOffender'
        $script:Changes['BRANDNEW'].BaselineSeverity | Should -BeNullOrEmpty
        $script:Changes['BRANDNEW'].NewFlags | Should -Be 'FastStartupEnabled'
    }

    It 'round-trips a baseline with a single host' {
        $path = Join-Path -Path $TestDrive -ChildPath 'single.json'
        Get-TestState -Name 'ONE' | Measure-RebootRisk | Export-RebootRiskBaseline -Path $path | Out-Null
        $change = Get-TestState -Name 'ONE' | Measure-RebootRisk | Compare-RebootRiskBaseline -BaselinePath $path
        $change.Change | Should -Be 'OK'
        $change.BaselineSeverity | Should -Be 'OK'
    }

    It 'rejects a file that is not a baseline' {
        $path = Join-Path -Path $TestDrive -ChildPath 'other.json'
        Set-Content -LiteralPath $path -Value '{ "Foo": 1 }'
        { Get-TestState | Measure-RebootRisk | Compare-RebootRiskBaseline -BaselinePath $path } | Should -Throw '*not a RebootAudit baseline*'
    }
}

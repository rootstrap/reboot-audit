function Get-RebootRiskSummary {
    <#
    .SYNOPSIS
        Summarizes Measure-RebootRisk output for the whole fleet.
    .DESCRIPTION
        Returns one RebootAudit.Summary object:
        - HostsScanned, HostsOk (Status OK) and HostsFailed (unreachable, access denied or error).
        - FastStartupEnabledPercent: hosts with Fast Startup on, out of the OK hosts where it is known.
        - ColdBootRatePercent: cold boots / all boots (cold, Fast Startup and hibernate resume,
          Kernel-Boot event 27) summed over the fleet within the history window.
        - Counts of hosts per flag and per severity.
        - TopOffenders: up to -Top hosts with severity Low or higher, longest effective uptime first.
        Percentages are rounded to one decimal and are $null when nothing could be counted.
        Failed hosts are counted as failed and left out of every percentage.
    .PARAMETER InputObject
        RebootAudit.Risk objects from Measure-RebootRisk. Accepts pipeline input.
    .PARAMETER Top
        Number of top offenders to list. Default 10.
    .EXAMPLE
        Get-RebootState -ComputerName (Get-Content .\pcs.txt) | Measure-RebootRisk | Get-RebootRiskSummary
    #>
    [CmdletBinding()]
    [OutputType('RebootAudit.Summary')]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [AllowNull()]
        [object[]]$InputObject,

        [ValidateRange(0, 100000)]
        [int]$Top = 10
    )

    begin {
        $risks = New-Object -TypeName System.Collections.Generic.List[object]
    }

    process {
        foreach ($risk in @($InputObject)) {
            if ($null -ne $risk) { $risks.Add($risk) }
        }
    }

    end {
        $get = { param([object]$Item, [string]$Name) Get-RebootAuditPropertyValue -InputObject $Item -Name $Name }
        $percent = { param([double]$Part, [double]$Whole) if ($Whole -gt 0) { [math]::Round(100 * $Part / $Whole, 1) } else { $null } }
        $count = { param([object[]]$Items, [string]$Name) @($Items | Where-Object { (& $get $_ $Name) -eq $true }).Count }

        $all = $risks.ToArray()
        $ok = @($all | Where-Object { (& $get $_ 'Status') -eq 'OK' })
        $fastKnown = @($ok | Where-Object { $null -ne (& $get $_ 'FastStartupEnabled') })
        $fastOn = & $count $ok 'FastStartupEnabled'
        $coldBoots = 0
        $boots = 0
        foreach ($risk in $ok) {
            $bootCount = & $get $risk 'BootCount'
            if ($null -eq $bootCount) { continue }
            $boots += [int]$bootCount
            $coldBoots += [int](& $get $risk 'ColdBootCount')
        }

        $severity = @{}
        foreach ($level in @('High', 'Medium', 'Low', 'OK')) {
            $severity[$level] = @($ok | Where-Object { (& $get $_ 'Severity') -eq $level }).Count
        }

        $offenders = @($ok | Where-Object { (& $get $_ 'Severity') -in @('High', 'Medium', 'Low') } |
                Sort-Object -Property @(
                    @{ Expression = { $uptime = & $get $_ 'EffectiveUptimeDays'; if ($null -eq $uptime) { -1 } else { [double]$uptime } }; Descending = $true },
                    @{ Expression = { [string](& $get $_ 'ComputerName') }; Descending = $false }
                ) | Select-Object -First $Top | ForEach-Object {
                    [pscustomobject]@{
                        ComputerName             = & $get $_ 'ComputerName'
                        Severity                 = & $get $_ 'Severity'
                        EffectiveUptimeDays      = & $get $_ 'EffectiveUptimeDays'
                        EffectiveUptimeIsMinimum = & $get $_ 'EffectiveUptimeIsMinimum'
                        Flags                    = & $get $_ 'Flags'
                    }
                })

        [pscustomobject]@{
            PSTypeName                 = 'RebootAudit.Summary'
            HostsScanned               = $all.Count
            HostsOk                    = $ok.Count
            HostsFailed                = $all.Count - $ok.Count
            FastStartupEnabledCount    = $fastOn
            FastStartupEnabledPercent  = & $percent $fastOn $fastKnown.Count
            ColdBootCount              = $coldBoots
            BootCount                  = $boots
            ColdBootRatePercent        = & $percent $coldBoots $boots
            PendingRebootCount         = & $count $ok 'PendingReboot'
            PendingRebootOverDaysCount = & $count $ok 'PendingRebootOverDays'
            NoRealRestartInDaysCount   = & $count $ok 'NoRealRestartInDays'
            PatchedButNotRebootedCount = & $count $ok 'PatchedButNotRebooted'
            HighCount                  = $severity.High
            MediumCount                = $severity.Medium
            LowCount                   = $severity.Low
            OkCount                    = $severity.OK
            TopOffenders               = $offenders
        }
    }
}

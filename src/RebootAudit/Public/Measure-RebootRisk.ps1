function Measure-RebootRisk {
    <#
    .SYNOPSIS
        Computes effective uptime, reboot debt, risk flags and a severity per host from Get-RebootState output.
    .DESCRIPTION
        Takes RebootAudit.State objects and returns one RebootAudit.Risk object per host. Ages are
        measured from the state's CollectedAt (UTC), so re-running the analysis later gives the same result.

        Effective uptime is the time since the last REAL restart (cold boot or restart, Kernel-Boot
        event 27 type 0x0), which Fast Startup hides behind a recent-looking boot:
        - EffectiveUptimeSource 'ColdBootEvent': from the newest cold boot event.
        - 'NoColdBootInHistory': events were read but none in the HistoryDays window was a cold boot.
          EffectiveUptimeDays is then a minimum (EffectiveUptimeIsMinimum = $true): the age of the
          oldest boot the log still proves (the oldest boot event read, or LastBootUpTime if older).
          The window length is not used, because the System log may have wrapped inside it. When
          no boot event at all was found although LastBootUpTime is inside the window, the events
          are treated as unreadable (next rule).
        - 'LastBootUpTime': events could not be read and Fast Startup is off, so the reported boot is real.
        - Otherwise EffectiveUptimeDays is $null.
        ReportedUptimeDays (from LastBootUpTime) is kept for comparison.

        Flags are $true, $false or $null (not enough data):
        - FastStartupEnabled: Fast Startup is effectively on.
        - HibernateDisabled: hibernation is off, so Fast Startup cannot run (informational, never a risk).
        - PendingReboot: any pending-reboot signal is set.
        - PendingRebootOverDays: a reboot has been pending for more than -PendingRebootDays. The
          start is RebootPendingSince, or else the newest hotfix install date when the host was
          patched but not restarted; with neither the flag is $null.
        - NoRealRestartInDays: EffectiveUptimeDays is more than -NoRealRestartDays ($null when only a
          minimum uptime is known and it is not above the threshold).
        - PatchedButNotRebooted: the newest hotfix was installed on a later day than the last real restart
          ($null when only a minimum uptime is known and the hotfix is older than that). InstalledOn
          is the host's local calendar date while restart times are UTC, so for a restart within the
          host's UTC offset of midnight the day comparison can be off by one.
        Flags lists the risk flags that are $true (HibernateDisabled is not a risk).

        Severity:
        - High: PendingRebootOverDays, or NoRealRestartInDays together with PendingReboot or PatchedButNotRebooted.
        - Medium: NoRealRestartInDays, PatchedButNotRebooted or PendingReboot.
        - Low: only FastStartupEnabled.
        - OK: no risk flag.
        - Unknown: the host could not be read (Status is not OK); all flags are $null.

        Read-only: this only analyzes the objects it is given.
    .PARAMETER InputObject
        RebootAudit.State objects from Get-RebootState. Accepts pipeline input.
    .PARAMETER PendingRebootDays
        Days a reboot may be pending before PendingRebootOverDays is set. Default 7.
    .PARAMETER NoRealRestartDays
        Days without a real restart before NoRealRestartInDays is set. Default 14.
    .PARAMETER ConfigPath
        JSON (.json) or PowerShell data (.psd1) file with PendingRebootDays and/or NoRealRestartDays.
        Parameters given on the command line win over the file.
    .EXAMPLE
        Get-RebootState -ComputerName PC1, PC2 | Measure-RebootRisk | Where-Object Severity -in 'High', 'Medium'
    .EXAMPLE
        $states | Measure-RebootRisk -ConfigPath .\thresholds.json -NoRealRestartDays 30
    #>
    [CmdletBinding()]
    [OutputType('RebootAudit.Risk')]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [AllowNull()]
        [object[]]$InputObject,

        [ValidateRange(1, 3650)]
        [int]$PendingRebootDays,

        [ValidateRange(1, 3650)]
        [int]$NoRealRestartDays,

        [ValidateNotNullOrEmpty()]
        [string]$ConfigPath
    )

    begin {
        $override = @{}
        foreach ($name in @('PendingRebootDays', 'NoRealRestartDays')) {
            if ($PSBoundParameters.ContainsKey($name)) { $override[$name] = $PSBoundParameters[$name] }
        }
        $threshold = Resolve-RebootAuditThreshold -ConfigPath $ConfigPath -Override $override
    }

    process {
        foreach ($state in @($InputObject)) {
            if ($null -eq $state) { continue }
            if (-not (Get-RebootAuditPropertyValue -InputObject $state -Name 'ComputerName')) {
                Write-Warning 'Skipping an input object without a ComputerName; pipe Get-RebootState output.'
                continue
            }
            ConvertTo-RebootAuditRisk -State $state -Threshold $threshold
        }
    }
}

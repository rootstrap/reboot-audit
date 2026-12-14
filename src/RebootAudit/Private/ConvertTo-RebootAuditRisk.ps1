function ConvertTo-RebootAuditRisk {
    <#
    .SYNOPSIS
        Turns one RebootAudit.State object into a RebootAudit.Risk object.
    .DESCRIPTION
        All ages are measured from the state's CollectedAt, so results do not change when the
        analysis is run again later. See Measure-RebootRisk for the meaning of every property.
    #>
    [CmdletBinding()]
    [OutputType('RebootAudit.Risk')]
    param(
        [Parameter(Mandatory)]
        [object]$State,

        [Parameter(Mandatory)]
        [hashtable]$Threshold
    )

    $source = $State
    $get = { param([string]$Name) Get-RebootAuditPropertyValue -InputObject $source -Name $Name }
    $days = { param([datetime]$From, [datetime]$To) [math]::Round(($To - $From).TotalDays, 1) }

    $risk = [ordered]@{
        PSTypeName                 = 'RebootAudit.Risk'
        ComputerName               = [string](& $get 'ComputerName')
        Status                     = [string](& $get 'Status')
        Severity                   = 'Unknown'
        Flags                      = ''
        EffectiveUptimeDays        = $null
        EffectiveUptimeIsMinimum   = $null
        EffectiveUptimeSource      = $null
        ReportedUptimeDays         = $null
        LastRealRestart            = $null
        LastBootUpTime             = $null
        FastStartupEnabled         = $null
        HibernateDisabled          = $null
        PendingReboot              = $null
        PendingRebootSince         = $null
        PendingRebootDays          = $null
        PendingRebootOverDays      = $null
        NoRealRestartInDays        = $null
        PatchedButNotRebooted      = $null
        LatestHotFixId             = $null
        LatestHotFixInstalledOn    = $null
        ColdBootCount              = $null
        BootCount                  = $null
        HistoryDays                = & $get 'HistoryDays'
        PendingRebootThresholdDays = $Threshold.PendingRebootDays
        NoRealRestartThresholdDays = $Threshold.NoRealRestartDays
        CollectedAt                = ConvertTo-RebootAuditUtc -Value (& $get 'CollectedAt')
        Message                    = & $get 'Message'
    }
    if ($risk.Status -ne 'OK') { return [pscustomobject]$risk }

    $now = $risk.CollectedAt
    if ($null -eq $now) { $now = [datetime]::UtcNow; $risk.CollectedAt = $now }
    $lastBoot = ConvertTo-RebootAuditUtc -Value (& $get 'LastBootUpTime')
    $lastCold = ConvertTo-RebootAuditUtc -Value (& $get 'LastColdBoot')
    $hotfixOn = ConvertTo-RebootAuditUtc -Value (& $get 'LatestHotFixInstalledOn')
    $fastStartup = & $get 'FastStartupEnabled'
    $hibernate = & $get 'HibernateEnabled'
    $coldCount = & $get 'ColdBootCount'

    $risk.LastBootUpTime = $lastBoot
    if ($null -ne $lastBoot) { $risk.ReportedUptimeDays = & $days $lastBoot $now }
    $risk.LatestHotFixId = & $get 'LatestHotFixId'
    $risk.LatestHotFixInstalledOn = $hotfixOn
    $risk.FastStartupEnabled = $fastStartup
    if ($null -ne $hibernate) { $risk.HibernateDisabled = -not [bool]$hibernate }
    if ($null -ne $coldCount) {
        $risk.ColdBootCount = [int]$coldCount
        $risk.BootCount = [int]$coldCount + [int](& $get 'FastStartupBootCount') + [int](& $get 'HibernateResumeCount')
    }

    # Effective uptime: time since the last real (cold) boot or restart.
    # $restartBy is the latest time the last real restart can have happened.
    $restartBy = $null
    # No boot event at all while LastBootUpTime is inside the window means the log did not keep
    # them (e.g. the System log wrapped), so treat the boot history as unreadable.
    $logCovered = $null -ne $coldCount -and $null -ne $risk.HistoryDays -and
        -not ($risk.BootCount -eq 0 -and $null -ne $lastBoot -and $lastBoot -gt $now.AddDays(-[double]$risk.HistoryDays))
    if ($null -ne $lastCold) {
        $restartBy = $lastCold
        $risk.LastRealRestart = $lastCold
        $risk.EffectiveUptimeDays = & $days $lastCold $now
        $risk.EffectiveUptimeIsMinimum = $false
        $risk.EffectiveUptimeSource = 'ColdBootEvent'
    }
    elseif ($logCovered) {
        # Boot events were read but none was a cold boot, so the last real restart happened before
        # the oldest boot the log still proves: the oldest boot event read (the System log may have
        # wrapped inside the window, so the window length itself proves nothing) or LastBootUpTime.
        $provenSince = $null
        foreach ($bootEvent in @(& $get 'BootEvents')) {
            if ($null -eq $bootEvent) { continue }
            $time = ConvertTo-RebootAuditUtc -Value (Get-RebootAuditPropertyValue -InputObject $bootEvent -Name 'TimeCreated')
            if ($null -ne $time -and ($null -eq $provenSince -or $time -lt $provenSince)) { $provenSince = $time }
        }
        if ($null -ne $lastBoot -and ($null -eq $provenSince -or $lastBoot -lt $provenSince)) { $provenSince = $lastBoot }
        if ($null -ne $provenSince) {
            $restartBy = $provenSince
            $risk.EffectiveUptimeDays = & $days $provenSince $now
            $risk.EffectiveUptimeIsMinimum = $true
            $risk.EffectiveUptimeSource = 'NoColdBootInHistory'
        }
    }
    elseif ($fastStartup -eq $false -and $null -ne $lastBoot) {
        # Boot events unreadable; without Fast Startup the reported boot time is a real boot.
        $restartBy = $lastBoot
        $risk.LastRealRestart = $lastBoot
        $risk.EffectiveUptimeDays = $risk.ReportedUptimeDays
        $risk.EffectiveUptimeIsMinimum = $false
        $risk.EffectiveUptimeSource = 'LastBootUpTime'
    }

    if ($null -ne $risk.EffectiveUptimeDays) {
        $over = $risk.EffectiveUptimeDays -gt $Threshold.NoRealRestartDays
        # A minimum below the threshold does not prove the host restarted recently.
        if ($over -or $risk.EffectiveUptimeIsMinimum -ne $true) { $risk.NoRealRestartInDays = $over }
    }
    # InstalledOn is a date without a time, so only a later calendar day counts.
    if ($null -ne $hotfixOn -and $null -ne $restartBy) {
        $patched = $hotfixOn.Date -gt $restartBy.Date
        # With only a minimum uptime, an older hotfix may or may not predate the real restart.
        if ($patched -or $risk.EffectiveUptimeIsMinimum -ne $true) { $risk.PatchedButNotRebooted = $patched }
    }

    $risk.PendingReboot = & $get 'RebootPending'
    if ($risk.PendingReboot -eq $false) {
        $risk.PendingRebootOverDays = $false
    }
    elseif ($risk.PendingReboot -eq $true) {
        $since = ConvertTo-RebootAuditUtc -Value (& $get 'RebootPendingSince')
        if ($null -eq $since -and $risk.PatchedButNotRebooted -eq $true) { $since = $hotfixOn }
        if ($null -ne $since) {
            $risk.PendingRebootSince = $since
            $risk.PendingRebootDays = & $days $since $now
            $risk.PendingRebootOverDays = $risk.PendingRebootDays -gt $Threshold.PendingRebootDays
        }
    }

    $flags = @('FastStartupEnabled', 'PendingReboot', 'PendingRebootOverDays', 'NoRealRestartInDays', 'PatchedButNotRebooted') |
        Where-Object { $risk[$_] -eq $true }
    $risk.Flags = @($flags) -join ', '

    $is = { param([string]$Name) $risk[$Name] -eq $true }
    if ((& $is 'PendingRebootOverDays') -or ((& $is 'NoRealRestartInDays') -and ((& $is 'PatchedButNotRebooted') -or (& $is 'PendingReboot')))) {
        $risk.Severity = 'High'
    }
    elseif ((& $is 'NoRealRestartInDays') -or (& $is 'PatchedButNotRebooted') -or (& $is 'PendingReboot')) {
        $risk.Severity = 'Medium'
    }
    elseif (& $is 'FastStartupEnabled') {
        $risk.Severity = 'Low'
    }
    else {
        $risk.Severity = 'OK'
    }

    [pscustomobject]$risk
}

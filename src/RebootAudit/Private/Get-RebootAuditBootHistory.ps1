function Get-RebootAuditBootHistory {
    <#
    .SYNOPSIS
        Reads the boot and shutdown history of one host from the System event log.
    .DESCRIPTION
        - Microsoft-Windows-Kernel-Boot 27: boot type of every start (cold boot, Fast Startup, hibernate resume).
        - Microsoft-Windows-Kernel-General 12 / 13: the kernel started / shut down (full start and stop only).
        - User32 1074: a user or process initiated a restart or a shutdown.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        [object]$CimSession,

        [Parameter(Mandatory)]
        [datetime]$Since,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[string]]$Problem,

        [int]$OperationTimeoutSec = 300
    )

    $log = @{ CimSession = $CimSession; After = $Since; OperationTimeoutSec = $OperationTimeoutSec }
    $data = @{}
    $newest = { param($Items) @($Items | Sort-Object -Property TimeCreated -Descending) | Select-Object -First 1 }

    $bootRaw = Invoke-RebootAuditSafely -Label 'Kernel-Boot 27 events' -Problem $Problem -ScriptBlock {
        , @(Get-RebootAuditEventLogEntry @log -SourceName 'Microsoft-Windows-Kernel-Boot' -EventCode 27)
    }
    if ($null -ne $bootRaw) {
        $boots = @($bootRaw | Where-Object { $null -ne $_ } | ConvertFrom-RebootAuditBootEvent | Sort-Object -Property TimeCreated -Descending)
        $cold = @($boots | Where-Object { $_.BootType -eq 0 })
        $fast = @($boots | Where-Object { $_.BootType -eq 1 })
        $resume = @($boots | Where-Object { $_.BootType -eq 2 })
        $data.BootEvents = $boots
        $data.ColdBootCount = $cold.Count
        $data.FastStartupBootCount = $fast.Count
        $data.HibernateResumeCount = $resume.Count
        if ($cold.Count -gt 0) { $data.LastColdBoot = $cold[0].TimeCreated }
        if ($fast.Count -gt 0) { $data.LastFastStartupBoot = $fast[0].TimeCreated }
        if ($resume.Count -gt 0) { $data.LastHibernateResume = $resume[0].TimeCreated }
        if ($boots.Count -gt 0) { $data.LastBootType = $boots[0].BootTypeName }
    }

    $kernelRaw = Invoke-RebootAuditSafely -Label 'Kernel-General 12/13 events' -Problem $Problem -ScriptBlock {
        , @(Get-RebootAuditEventLogEntry @log -SourceName 'Microsoft-Windows-Kernel-General' -EventCode 12, 13)
    }
    if ($null -ne $kernelRaw) {
        $kernel = @($kernelRaw | Where-Object { $null -ne $_ } | ForEach-Object {
                [pscustomobject]@{
                    EventCode   = [int](Get-RebootAuditPropertyValue -InputObject $_ -Name 'EventCode')
                    TimeCreated = ConvertTo-RebootAuditUtc -Value (Get-RebootAuditPropertyValue -InputObject $_ -Name 'TimeGenerated')
                }
            })
        $start = & $newest @($kernel | Where-Object { $_.EventCode -eq 12 })
        $stop = & $newest @($kernel | Where-Object { $_.EventCode -eq 13 })
        if ($start) { $data.LastKernelStart = $start.TimeCreated }
        if ($stop) { $data.LastKernelShutdown = $stop.TimeCreated }
    }

    $shutdownRaw = Invoke-RebootAuditSafely -Label 'User32 1074 events' -Problem $Problem -ScriptBlock {
        , @(Get-RebootAuditEventLogEntry @log -SourceName 'User32' -EventCode 1074)
    }
    if ($null -ne $shutdownRaw) {
        $shutdowns = @($shutdownRaw | Where-Object { $null -ne $_ } | ConvertFrom-RebootAuditShutdownEvent | Sort-Object -Property TimeCreated -Descending)
        $restarts = @($shutdowns | Where-Object { $_.Action -eq 'Restart' })
        $powerOffs = @($shutdowns | Where-Object { $_.Action -eq 'Shutdown' })
        $data.ShutdownEvents = $shutdowns
        $data.RestartInitiatedCount = $restarts.Count
        $data.ShutdownInitiatedCount = $powerOffs.Count
        if ($restarts.Count -gt 0) { $data.LastRestartInitiated = $restarts[0].TimeCreated }
        if ($powerOffs.Count -gt 0) { $data.LastShutdownInitiated = $powerOffs[0].TimeCreated }
    }

    $data
}

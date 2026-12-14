function Get-RebootAuditHostState {
    <#
    .SYNOPSIS
        Collects the reboot state of one host and never throws.
    .DESCRIPTION
        Connects with CIM over WinRM, falls back to CIM over DCOM, or uses no remoting for the
        local machine, then reads Fast Startup settings, boot history, pending-reboot signals and
        patch context through the same session. Connection failures give Status 'Unreachable' or
        'AccessDenied'; a signal that cannot be read stays $null and is listed in Message.
    #>
    [CmdletBinding()]
    [OutputType('RebootAudit.State')]
    param(
        [Parameter(Mandatory)]
        [string]$ComputerName,

        [string]$ConnectName,

        [switch]$Local,

        [System.Management.Automation.PSCredential]
        [System.Management.Automation.Credential()]
        $Credential = [System.Management.Automation.PSCredential]::Empty,

        [ValidateRange(1, 36500)]
        [int]$HistoryDays = 60,

        [ValidateRange(1, 86400)]
        [int]$TimeoutSeconds = 300
    )

    if (-not $ConnectName) { $ConnectName = $ComputerName }
    $now = [datetime]::UtcNow
    $data = @{ CollectedAt = $now; HistoryDays = $HistoryDays }
    $session = $null
    $os = $null

    try {
        if ($Local) {
            $data.Transport = 'Local'
            try {
                $os = Get-RebootAuditCimInstance -ClassName 'Win32_OperatingSystem' -OperationTimeoutSec $TimeoutSeconds
            }
            catch {
                return ConvertTo-RebootAuditState -ComputerName $ComputerName -Status (Get-RebootAuditErrorStatus -ErrorRecord $_) -Message $_.Exception.Message -Data $data
            }
        }
        else {
            $failures = New-Object -TypeName System.Collections.Generic.List[string]
            $statuses = New-Object -TypeName System.Collections.Generic.List[string]
            foreach ($protocol in @('Wsman', 'Dcom')) {
                try {
                    $session = Connect-RebootAuditCimSession -ComputerName $ConnectName -Protocol $protocol -Credential $Credential -OperationTimeoutSec $TimeoutSeconds
                    $os = Get-RebootAuditCimInstance -CimSession $session -ClassName 'Win32_OperatingSystem' -OperationTimeoutSec $TimeoutSeconds
                    $data.Transport = $protocol
                    break
                }
                catch {
                    $failures.Add("${protocol}: $($_.Exception.Message)")
                    $statuses.Add((Get-RebootAuditErrorStatus -ErrorRecord $_ -Default 'Unreachable'))
                    Disconnect-RebootAuditCimSession -CimSession $session
                    $session = $null
                    $os = $null
                }
            }
            if ($null -eq $os) {
                $status = 'Unreachable'
                if ($statuses -contains 'AccessDenied') { $status = 'AccessDenied' }
                return ConvertTo-RebootAuditState -ComputerName $ComputerName -Status $status -Message ($failures -join ' ') -Data $data
            }
        }

        $problems = New-Object -TypeName System.Collections.Generic.List[string]
        $lastBoot = ConvertTo-RebootAuditUtc -Value (Get-RebootAuditPropertyValue -InputObject $os -Name 'LastBootUpTime')
        $data.LastBootUpTime = $lastBoot
        if ($null -ne $lastBoot) { $data.ReportedUptimeDays = [math]::Round(($now - $lastBoot).TotalDays, 1) }

        $common = @{ CimSession = $session; Problem = $problems; OperationTimeoutSec = $TimeoutSeconds }
        $sections = @(
            (Get-RebootAuditPatchInfo @common -OperatingSystem $os),
            (Get-RebootAuditFastStartup @common),
            (Get-RebootAuditBootHistory @common -Since $now.AddDays(-$HistoryDays)),
            (Get-RebootAuditPendingReboot @common -LastBootUpTime $lastBoot)
        )
        foreach ($section in $sections) {
            foreach ($key in $section.Keys) { $data[$key] = $section[$key] }
        }

        $message = $null
        if ($problems.Count -gt 0) { $message = 'Partial data. ' + ($problems -join ' ') }
        ConvertTo-RebootAuditState -ComputerName $ComputerName -Status 'OK' -Message $message -Data $data
    }
    catch {
        ConvertTo-RebootAuditState -ComputerName $ComputerName -Status (Get-RebootAuditErrorStatus -ErrorRecord $_) -Message $_.Exception.Message -Data $data
    }
    finally {
        Disconnect-RebootAuditCimSession -CimSession $session
    }
}

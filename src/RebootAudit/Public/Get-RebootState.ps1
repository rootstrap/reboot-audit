function Get-RebootState {
    <#
    .SYNOPSIS
        Collects Fast Startup settings, real boot history and pending-reboot signals per host.
    .DESCRIPTION
        For each computer, reads (strictly read-only):
        - Fast Startup: HiberbootEnabled (local setting and GPO policy) and whether hibernation is on.
        - Boot history over -HistoryDays: Win32_OperatingSystem LastBootUpTime (the reported uptime)
          and Microsoft-Windows-Kernel-Boot event 27, which tells cold boots (0x0), Fast Startup boots
          (0x1) and hibernate resumes (0x2) apart, so the last REAL cold boot or restart is known.
          Also Kernel-General 12/13 (kernel start/shutdown) and User32 1074 (restart or shutdown
          initiated by a user or process).
        - Pending reboot signals, each reported separately: CBS RebootPending, Windows Update
          RebootRequired, PendingFileRenameOperations, pending computer rename, pending domain join
          and ConfigMgr DetermineIfRebootPending (when the client is installed), plus the earliest
          known time the reboot became pending.
        - Patch context: OS caption, build, UBR and the newest Win32_QuickFixEngineering InstalledOn.

        Transport: CIM over WinRM, falling back to CIM over DCOM; the local machine is read without
        remoting. Registry values are read through StdRegProv and events through Win32_NTLogEvent,
        so everything uses the same connection and credential. The credential is only passed on to
        the CIM session and is never stored.

        Hosts are collected in parallel runspaces. Every host returns one RebootAudit.State object
        with Status OK, Unreachable, AccessDenied or Error and a Message; one bad host never stops
        the run. Signals that could not be read are $null and listed in Message. Times are UTC.
    .PARAMETER ComputerName
        Computers to audit. Accepts pipeline input, including RebootAudit.Target objects from
        Get-RebootAuditTarget. Defaults to the local machine.
    .PARAMETER DnsHostName
        Name used to connect, bound from Get-RebootAuditTarget output. Only used when it matches ComputerName.
    .PARAMETER Credential
        Optional credential for remote hosts. Not used for the local machine.
    .PARAMETER HistoryDays
        How many days of boot and shutdown events to read. Default 60.
    .PARAMETER ThrottleLimit
        Maximum number of hosts collected at the same time. Default 16.
    .PARAMETER TimeoutSeconds
        Maximum time per host, and per CIM operation. Default 300.
    .EXAMPLE
        Get-RebootState
        Audits the local machine.
    .EXAMPLE
        Get-RebootAuditTarget -SearchBase 'OU=Workstations,DC=contoso,DC=com' | Get-RebootState -ThrottleLimit 32 |
            Export-Csv -Path .\reboot-state.csv -NoTypeInformation
    .EXAMPLE
        Get-RebootState -ComputerName PC1, PC2 -Credential (Get-Credential) -HistoryDays 30
    #>
    [CmdletBinding()]
    [OutputType('RebootAudit.State')]
    param(
        [Parameter(ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('Name', 'CN')]
        [string[]]$ComputerName,

        [Parameter(ValueFromPipelineByPropertyName)]
        [AllowNull()]
        [AllowEmptyString()]
        [string]$DnsHostName,

        [System.Management.Automation.PSCredential]
        [System.Management.Automation.Credential()]
        $Credential = [System.Management.Automation.PSCredential]::Empty,

        [ValidateRange(1, 3650)]
        [int]$HistoryDays = 60,

        [ValidateRange(1, 256)]
        [int]$ThrottleLimit = 16,

        [ValidateRange(5, 86400)]
        [int]$TimeoutSeconds = 300
    )

    begin {
        $localName = Get-RebootAuditLocalComputerName
        $work = New-Object -TypeName System.Collections.Generic.List[object]
        $seen = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([System.StringComparer]::OrdinalIgnoreCase)
        $addHost = {
            param([string]$Name, [string]$Dns)
            $target = ConvertTo-RebootAuditTarget -Name $Name -DnsHostName $Dns -Source 'ComputerName'
            if (-not $target) { return }
            if (-not $seen.Add($target.ComputerName)) {
                Write-Verbose "Skipping duplicate '$($target.ComputerName)'."
                return
            }
            $isLocal = $target.ComputerName -in @($localName.ToUpperInvariant(), 'LOCALHOST', '127.0.0.1', '::1')
            $connect = $target.ComputerName
            if ($target.DnsHostName) { $connect = $target.DnsHostName }
            $work.Add([pscustomobject]@{ ComputerName = $target.ComputerName; ConnectName = $connect; IsLocal = $isLocal })
        }
    }

    process {
        $names = @($ComputerName | Where-Object { $null -ne $_ })
        foreach ($name in $names) {
            # Use the piped DnsHostName only for its own record (same short name).
            $dns = $null
            if ($names.Count -eq 1 -and $DnsHostName -and $DnsHostName.Split('.')[0] -eq $name.Trim().Split('.')[0]) { $dns = $DnsHostName }
            & $addHost $name $dns
        }
    }

    end {
        if ($work.Count -eq 0 -and -not $PSBoundParameters.ContainsKey('ComputerName') -and -not $MyInvocation.ExpectingInput) {
            & $addHost $localName $null
        }
        if ($work.Count -eq 0) { return }
        if ($Credential -ne [System.Management.Automation.PSCredential]::Empty -and @($work | Where-Object { $_.IsLocal }).Count -gt 0) {
            Write-Verbose 'The credential is not used for the local machine.'
        }

        $hostArgs = @{ HistoryDays = $HistoryDays; TimeoutSeconds = $TimeoutSeconds; Credential = $Credential }
        $modulePath = Join-Path -Path $MyInvocation.MyCommand.Module.ModuleBase -ChildPath 'RebootAudit.psd1'
        $collect = {
            param(
                [object]$InputObject,
                [int]$HistoryDays,
                [int]$TimeoutSeconds,
                [System.Management.Automation.PSCredential]$Credential
            )
            Get-RebootAuditHostState -ComputerName $InputObject.ComputerName -ConnectName $InputObject.ConnectName -Local:([bool]$InputObject.IsLocal) -Credential $Credential -HistoryDays $HistoryDays -TimeoutSeconds $TimeoutSeconds
        }

        $results = Invoke-RebootAuditParallel -InputObject $work.ToArray() -ScriptBlock $collect -Parameters $hostArgs -ThrottleLimit $ThrottleLimit -TimeoutSeconds $TimeoutSeconds -ModulePath $modulePath
        foreach ($result in $results) {
            $state = @($result.Output | Where-Object { $null -ne $_ -and $_.PSObject.TypeNames -contains 'RebootAudit.State' }) | Select-Object -First 1
            if ($state -and -not $result.TimedOut) {
                $state
                continue
            }
            $message = $result.ErrorMessage
            if (-not $message) { $message = 'The collector returned no result.' }
            ConvertTo-RebootAuditState -ComputerName $result.InputObject.ComputerName -Status 'Error' -Message $message -Data @{ HistoryDays = $HistoryDays }
        }
    }
}

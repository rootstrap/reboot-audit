function Get-RebootAuditPendingReboot {
    <#
    .SYNOPSIS
        Reads every pending-reboot signal of one host separately.
    .DESCRIPTION
        Each signal is $true, $false, or $null when it could not be read:
        - CbsRebootPending: ...\Component Based Servicing\RebootPending key exists.
        - WindowsUpdateRebootRequired: ...\WindowsUpdate\Auto Update\RebootRequired key exists.
        - PendingFileRenameOperations: Session Manager PendingFileRenameOperations(2) is not empty.
        - PendingComputerRename: ActiveComputerName differs from the configured ComputerName.
        - PendingDomainJoin: Netlogon JoinDomain or AvoidSpnSet key exists.
        - ConfigMgrRebootPending: CCM_ClientUtilities.DetermineIfRebootPending ($null without a ConfigMgr client).
        RebootPending is $true if any signal is $true. When the CBS or Windows Update signal is set,
        RebootPendingSince is the first WindowsUpdateClient event 21 ("Restart Required") after the
        last boot, when one was logged; otherwise it stays $null.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        [object]$CimSession,

        [AllowNull()]
        [Nullable[datetime]]$LastBootUpTime,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[string]]$Problem,

        [int]$OperationTimeoutSec = 300
    )

    $cim = @{ CimSession = $CimSession; OperationTimeoutSec = $OperationTimeoutSec }
    $data = @{}

    $data.CbsRebootPending = Invoke-RebootAuditSafely -Label 'CBS RebootPending' -Problem $Problem -ScriptBlock {
        Test-RebootAuditRegistryKey @cim -Key 'SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
    }
    $data.WindowsUpdateRebootRequired = Invoke-RebootAuditSafely -Label 'Windows Update RebootRequired' -Problem $Problem -ScriptBlock {
        Test-RebootAuditRegistryKey @cim -Key 'SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    }
    $data.PendingFileRenameOperations = Invoke-RebootAuditSafely -Label 'PendingFileRenameOperations' -Problem $Problem -ScriptBlock {
        $entries = @()
        foreach ($name in @('PendingFileRenameOperations', 'PendingFileRenameOperations2')) {
            $entries += @(Get-RebootAuditRegistryValue @cim -Key 'SYSTEM\CurrentControlSet\Control\Session Manager' -Name $name -Type 'MultiString' |
                    Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
        }
        $entries.Count -gt 0
    }
    $data.PendingComputerRename = Invoke-RebootAuditSafely -Label 'Pending computer rename' -Problem $Problem -ScriptBlock {
        $active = Get-RebootAuditRegistryValue @cim -Key 'SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName' -Name 'ComputerName' -Type 'String'
        $pending = Get-RebootAuditRegistryValue @cim -Key 'SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' -Name 'ComputerName' -Type 'String'
        if ($null -eq $active -or $null -eq $pending) { $null } else { $active -ne $pending }
    }
    $data.PendingDomainJoin = Invoke-RebootAuditSafely -Label 'Pending domain join' -Problem $Problem -ScriptBlock {
        (Test-RebootAuditRegistryKey @cim -Key 'SYSTEM\CurrentControlSet\Services\Netlogon\JoinDomain') -or
        (Test-RebootAuditRegistryKey @cim -Key 'SYSTEM\CurrentControlSet\Services\Netlogon\AvoidSpnSet')
    }
    $data.ConfigMgrRebootPending = Invoke-RebootAuditSafely -Label 'ConfigMgr DetermineIfRebootPending' -Problem $Problem -ScriptBlock {
        $clientSdk = $null
        try {
            $clientSdk = Get-RebootAuditCimInstance @cim -Namespace 'root/ccm' -ClassName '__NAMESPACE' -Filter "Name='ClientSDK'"
        }
        catch {
            Write-Verbose "No ConfigMgr client namespace: $($_.Exception.Message)"
        }
        if ($null -eq $clientSdk) {
            $null
        }
        else {
            $result = Invoke-RebootAuditCimMethod @cim -Namespace 'root/ccm/ClientSDK' -ClassName 'CCM_ClientUtilities' -MethodName 'DetermineIfRebootPending'
            [bool](Get-RebootAuditPropertyValue -InputObject $result -Name 'RebootPending') -or
            [bool](Get-RebootAuditPropertyValue -InputObject $result -Name 'IsHardRebootPending')
        }
    }

    $core = @($data.CbsRebootPending, $data.WindowsUpdateRebootRequired, $data.PendingFileRenameOperations, $data.PendingComputerRename, $data.PendingDomainJoin)
    if (@($core + $data.ConfigMgrRebootPending) -contains $true) { $data.RebootPending = $true }
    elseif ($core -contains $null) { $data.RebootPending = $null }
    else { $data.RebootPending = $false }

    $updatePending = $data.CbsRebootPending -eq $true -or $data.WindowsUpdateRebootRequired -eq $true
    if ($updatePending -and $null -ne $LastBootUpTime) {
        $restartRequired = Invoke-RebootAuditSafely -Label 'WindowsUpdateClient 21 events' -Problem $Problem -ScriptBlock {
            , @(Get-RebootAuditEventLogEntry @cim -SourceName 'Microsoft-Windows-WindowsUpdateClient' -EventCode 21 -After $LastBootUpTime)
        }
        $times = @($restartRequired | Where-Object { $null -ne $_ } | ForEach-Object {
                ConvertTo-RebootAuditUtc -Value (Get-RebootAuditPropertyValue -InputObject $_ -Name 'TimeGenerated')
            } | Where-Object { $null -ne $_ } | Sort-Object)
        if ($times.Count -gt 0) {
            $data.RebootPendingSince = $times[0]
            $data.RebootPendingSinceSource = 'WindowsUpdateClient/21'
        }
    }

    $data
}

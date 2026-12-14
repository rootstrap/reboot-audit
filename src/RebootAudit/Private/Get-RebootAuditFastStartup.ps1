function Get-RebootAuditFastStartup {
    <#
    .SYNOPSIS
        Reads the Fast Startup (hiberboot) and hibernation settings of one host.
    .DESCRIPTION
        - HiberbootEnabled: HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power (local setting).
        - HiberbootPolicy: HKLM\SOFTWARE\Policies\Microsoft\Windows\System HiberbootEnabled (GPO), $null if not set.
        - HibernateEnabled: HKLM\SYSTEM\CurrentControlSet\Control\Power HibernateEnabled, else
          HibernateEnabledDefault (what powercfg /hibernate changes). Fast Startup needs hibernation.
        - FastStartupEnabled: the policy wins over the local setting, and hibernation must be on.
          $null when a needed value could not be determined.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        [object]$CimSession,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[string]]$Problem,

        [int]$OperationTimeoutSec = 300
    )

    $reg = @{ CimSession = $CimSession; Type = 'DWord'; OperationTimeoutSec = $OperationTimeoutSec }
    $toInt = { param($Value) if ($null -eq $Value) { $null } else { [int]$Value } }

    $hiberboot = & $toInt (Invoke-RebootAuditSafely -Label 'HiberbootEnabled' -Problem $Problem -ScriptBlock {
            Get-RebootAuditRegistryValue @reg -Key 'SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled'
        })
    $policy = & $toInt (Invoke-RebootAuditSafely -Label 'HiberbootEnabled policy' -Problem $Problem -ScriptBlock {
            Get-RebootAuditRegistryValue @reg -Key 'SOFTWARE\Policies\Microsoft\Windows\System' -Name 'HiberbootEnabled'
        })
    $hibernateValue = Invoke-RebootAuditSafely -Label 'HibernateEnabled' -Problem $Problem -ScriptBlock {
        $value = Get-RebootAuditRegistryValue @reg -Key 'SYSTEM\CurrentControlSet\Control\Power' -Name 'HibernateEnabled'
        if ($null -eq $value) {
            $value = Get-RebootAuditRegistryValue @reg -Key 'SYSTEM\CurrentControlSet\Control\Power' -Name 'HibernateEnabledDefault'
        }
        $value
    }
    $hibernate = $null
    if ($null -ne $hibernateValue) { $hibernate = [int]$hibernateValue -ne 0 }

    $configured = $null
    if ($null -ne $policy) { $configured = $policy -eq 1 }
    elseif ($null -ne $hiberboot) { $configured = $hiberboot -eq 1 }

    $effective = $null
    if ($configured -eq $false -or $hibernate -eq $false) { $effective = $false }
    elseif ($configured -eq $true -and $hibernate -eq $true) { $effective = $true }

    @{
        HiberbootEnabled   = $hiberboot
        HiberbootPolicy    = $policy
        HibernateEnabled   = $hibernate
        FastStartupEnabled = $effective
    }
}

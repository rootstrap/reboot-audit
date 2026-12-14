function Get-RebootAuditPatchInfo {
    <#
    .SYNOPSIS
        Reads the OS caption, build, UBR and newest installed hotfix of one host.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        [object]$CimSession,

        [AllowNull()]
        [object]$OperatingSystem,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[string]]$Problem,

        [int]$OperationTimeoutSec = 300
    )

    $cim = @{ CimSession = $CimSession; OperationTimeoutSec = $OperationTimeoutSec }
    $data = @{
        OSCaption     = Get-RebootAuditPropertyValue -InputObject $OperatingSystem -Name 'Caption'
        OSBuildNumber = Get-RebootAuditPropertyValue -InputObject $OperatingSystem -Name 'BuildNumber'
    }
    if ($data.OSCaption) { $data.OSCaption = ([string]$data.OSCaption).Trim() }

    $data.OSUBR = Invoke-RebootAuditSafely -Label 'UBR' -Problem $Problem -ScriptBlock {
        $ubr = Get-RebootAuditRegistryValue @cim -Key 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name 'UBR' -Type 'DWord'
        if ($null -ne $ubr) { [int]$ubr }
    }

    $hotfixes = Invoke-RebootAuditSafely -Label 'Win32_QuickFixEngineering' -Problem $Problem -ScriptBlock {
        , @(Get-RebootAuditCimInstance @cim -ClassName 'Win32_QuickFixEngineering' -Property @('HotFixID', 'InstalledOn'))
    }
    $latest = @($hotfixes | Where-Object { $null -ne $_ } | ForEach-Object {
            [pscustomobject]@{
                HotFixId    = Get-RebootAuditPropertyValue -InputObject $_ -Name 'HotFixID'
                InstalledOn = ConvertTo-RebootAuditUtc -Value (Get-RebootAuditPropertyValue -InputObject $_ -Name 'InstalledOn')
            }
        } | Where-Object { $null -ne $_.InstalledOn } | Sort-Object -Property InstalledOn -Descending) | Select-Object -First 1
    if ($latest) {
        $data.LatestHotFixId = $latest.HotFixId
        $data.LatestHotFixInstalledOn = $latest.InstalledOn
    }

    $data
}

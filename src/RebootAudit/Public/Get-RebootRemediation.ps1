function Get-RebootRemediation {
    <#
    .SYNOPSIS
        Prints remediation guidance for Fast Startup and stalled restarts. Never applies anything.
    .DESCRIPTION
        Returns guidance only, as text (default) or as RebootAudit.Remediation objects:
        - GroupPolicy: Computer Configuration > Administrative Templates > System > Shutdown >
          Require use of fast startup = Disabled.
        - PowerCfg: notes on powercfg /h off (turns hibernation, and with it Fast Startup, off).
        - Intune: the Settings catalog setting and a sample detection / remediation script pair.
        - Registry: the HiberbootEnabled values (local setting and policy) and a reg.exe sample.
        - ScheduledRestart: restart deadline policies, so pending updates actually get their restart.
        Commands and scripts appear only as text samples for you to review, test and deploy with
        your own tools. This command changes nothing and runs none of them.
    .PARAMETER Topic
        Topics to include. Default: all, in the order above.
    .PARAMETER Format
        Text (default): one readable block of text. Object: one object per topic.
    .EXAMPLE
        Get-RebootRemediation
    .EXAMPLE
        Get-RebootRemediation -Topic Intune -Format Object | Select-Object -ExpandProperty Sample
    .EXAMPLE
        Get-RebootRemediation | Set-Content -Path .\fast-startup-remediation.txt
    #>
    [CmdletBinding()]
    [OutputType([string])]
    [OutputType('RebootAudit.Remediation')]
    param(
        [ValidateSet('GroupPolicy', 'PowerCfg', 'Intune', 'Registry', 'ScheduledRestart')]
        [string[]]$Topic = @('GroupPolicy', 'PowerCfg', 'Intune', 'Registry', 'ScheduledRestart'),

        [ValidateSet('Text', 'Object')]
        [string]$Format = 'Text'
    )

    $localKey = 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
    $policyKey = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System'

    # Samples are plain strings: they are printed for review and never run here.
    $intuneSample = @'
# --- Detection script (exit 1 = Fast Startup on, remediation needed) ---
$policy = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
$local = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
if ($null -ne $policy) { $effective = $policy } else { $effective = $local }
if ($effective -eq 0) { Write-Output 'Fast Startup is off.'; exit 0 }
Write-Output "Fast Startup is on (policy=$policy, local=$local)."
exit 1

# --- Remediation script (sets the local value; a policy value still wins) ---
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -Value 0 -Type DWord
Write-Output 'HiberbootEnabled set to 0. The next Shut down is a full shutdown.'
'@
    $registrySample = @"
reg add "$localKey" /v HiberbootEnabled /t REG_DWORD /d 0 /f
"@
    $powercfgSample = @'
powercfg /hibernate off
'@

    $items = @(
        [pscustomobject]@{
            PSTypeName = 'RebootAudit.Remediation'
            Topic      = 'GroupPolicy'
            Title      = 'Group Policy: turn Fast Startup off'
            Setting    = 'Computer Configuration > Administrative Templates > System > Shutdown > Require use of fast startup'
            Value      = 'Disabled'
            Guidance   = [string[]]@(
                "Disabled writes the policy value HiberbootEnabled = 0 under $policyKey, which overrides the local setting (RebootAudit reports it as HiberbootPolicy = 0).",
                'Microsoft''s help text says that when the policy is disabled or not configured the local setting is used, so confirm the result with Invoke-RebootAudit; if hosts still show FastStartupEnabled, also deploy the Registry value below (Group Policy Preferences) or use powercfg /h off.',
                'Computer policy is applied at startup and Fast Startup skips that, so hosts pick the change up after their next real Restart (or gpupdate /target:computer), not after Shut down.',
                'Pilot on a test OU first. Not Configured leaves the choice to each machine.'
            )
            Sample     = ''
        }
        [pscustomobject]@{
            PSTypeName = 'RebootAudit.Remediation'
            Topic      = 'PowerCfg'
            Title      = 'powercfg /h off: turn hibernation off'
            Setting    = 'powercfg /hibernate off (short form: powercfg /h off), run elevated'
            Value      = 'Hibernation off'
            Guidance   = [string[]]@(
                'Fast Startup needs hibernation, so this turns Fast Startup off too and deletes hiberfil.sys (frees disk space).',
                'It also removes Hibernate for users, which laptop users may rely on; prefer HiberbootEnabled = 0 when Hibernate must stay.',
                'Undo with powercfg /hibernate on. Deploy with your own tooling (startup script, Intune, ConfigMgr).'
            )
            Sample     = $powercfgSample.Trim()
        }
        [pscustomobject]@{
            PSTypeName = 'RebootAudit.Remediation'
            Topic      = 'Intune'
            Title      = 'Intune: Settings catalog and a remediation script'
            Setting    = 'Devices > Configuration > Create > Settings catalog: search "Require use of fast startup" (Administrative Templates > System > Shutdown)'
            Value      = 'Disabled'
            Guidance   = [string[]]@(
                'The Settings catalog entry is the same administrative template as the GPO, with the same caveats.',
                'For enforcement and reporting use Devices > Scripts and remediations (needs a Windows Enterprise/Education E3/E5 or equivalent license) with the detection and remediation script sample below; run it in 64-bit PowerShell as SYSTEM.',
                'Pair it with an update ring restart deadline (see ScheduledRestart).'
            )
            Sample     = $intuneSample.Trim()
        }
        [pscustomobject]@{
            PSTypeName = 'RebootAudit.Remediation'
            Topic      = 'Registry'
            Title      = 'Registry: the values behind Fast Startup'
            Setting    = "$localKey\HiberbootEnabled (REG_DWORD)"
            Value      = '0'
            Guidance   = [string[]]@(
                '0 = Fast Startup off, 1 = on (the "Turn on fast startup" checkbox in Power Options).',
                "The policy value $policyKey\HiberbootEnabled wins when it is present: 1 forces Fast Startup on, 0 forces it off.",
                'Deploy with Group Policy Preferences (Computer Configuration > Preferences > Windows Settings > Registry, action Update) or the reg.exe sample below. Takes effect at the next shutdown.'
            )
            Sample     = $registrySample.Trim()
        }
        [pscustomobject]@{
            PSTypeName = 'RebootAudit.Remediation'
            Topic      = 'ScheduledRestart'
            Title      = 'Scheduled restart policies: make pending reboots land'
            Setting    = 'Computer Configuration > Administrative Templates > Windows Components > Windows Update (> Manage end user experience on Windows 11) > Specify deadlines for automatic updates and restarts'
            Value      = 'Enabled, with a quality update deadline and grace period that fit your patch cycle'
            Guidance   = [string[]]@(
                'Fast Startup only changes Shut down; Restart always restarts the kernel. A restart deadline makes sure updates that wait for a restart get one, whatever users click.',
                'Intune: Windows Update rings > Deadline for quality updates, Grace period and Auto reboot before deadline. ConfigMgr: client settings > Computer restart, plus maintenance windows.',
                'Schedule Invoke-RebootAudit -FailOn High to catch hosts that still slip through.'
            )
            Sample     = ''
        }
    )
    $selected = @($items | Where-Object { $Topic -contains $_.Topic })

    if ($Format -eq 'Object') { return $selected }

    $lines = New-Object -TypeName System.Collections.Generic.List[string]
    $lines.Add('Reboot audit remediation guidance (printed only: RebootAudit has not changed anything).')
    $lines.Add('Review and test every step in a pilot group before deploying it with your own tools.')
    foreach ($item in $selected) {
        $lines.Add('')
        $lines.Add("== $($item.Title) ==")
        $lines.Add("Setting: $($item.Setting)")
        $lines.Add("Value:   $($item.Value)")
        foreach ($note in $item.Guidance) { $lines.Add("- $note") }
        if ($item.Sample) {
            $lines.Add('Sample (text only, not run):')
            foreach ($sampleLine in ($item.Sample -split "`r?`n")) { $lines.Add("    $sampleLine") }
        }
    }
    $lines.ToArray() -join [System.Environment]::NewLine
}

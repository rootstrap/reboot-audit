@{
    RootModule           = 'RebootAudit.psm1'
    ModuleVersion        = '0.1.0'
    GUID                 = '66dbccd6-f0fb-40ed-8db2-db6a2233ecab'
    Author               = 'Rootstrap'
    CompanyName          = 'Rootstrap'
    Copyright            = '(c) Rootstrap. MIT License.'
    Description          = 'Read-only audit of Windows Fast Startup, real (cold) boot history and pending reboots across a fleet.'
    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport    = @(
        'Compare-RebootRiskBaseline'
        'Export-RebootRiskBaseline'
        'Get-RebootAuditInfo'
        'Get-RebootAuditTarget'
        'Get-RebootRemediation'
        'Get-RebootRiskSummary'
        'Get-RebootState'
        'Invoke-RebootAudit'
        'Measure-RebootRisk'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags         = @('Windows', 'FastStartup', 'Hiberboot', 'Reboot', 'PendingReboot', 'Uptime', 'Audit', 'Security', 'Patching', 'Compliance', 'PSEdition_Desktop', 'PSEdition_Core')
            LicenseUri   = 'https://github.com/rootstrap/reboot-audit/blob/main/LICENSE'
            ProjectUri   = 'https://github.com/rootstrap/reboot-audit'
            ReleaseNotes = 'https://github.com/rootstrap/reboot-audit/blob/main/CHANGELOG.md'
        }
    }
}

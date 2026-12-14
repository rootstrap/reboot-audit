@{
    RootModule           = 'RebootAudit.psm1'
    ModuleVersion        = '0.0.1'
    GUID                 = '66dbccd6-f0fb-40ed-8db2-db6a2233ecab'
    Author               = 'Rootstrap'
    CompanyName          = 'Rootstrap'
    Copyright            = '(c) Rootstrap. MIT License.'
    Description          = 'Read-only audit of Windows Fast Startup, real (cold) boot history and pending reboots across a fleet.'
    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport    = @(
        'Get-RebootAuditInfo'
        'Get-RebootAuditTarget'
        'Get-RebootState'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('Windows', 'FastStartup', 'Reboot', 'Audit', 'Security', 'Patching')
            LicenseUri = 'https://github.com/rootstrap/reboot-audit/blob/main/LICENSE'
            ProjectUri = 'https://github.com/rootstrap/reboot-audit'
        }
    }
}

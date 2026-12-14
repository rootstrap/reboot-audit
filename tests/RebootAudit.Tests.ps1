BeforeAll {
    $script:ModuleRoot = Join-Path -Path $PSScriptRoot -ChildPath '../src/RebootAudit'
    $script:ManifestPath = Join-Path -Path $script:ModuleRoot -ChildPath 'RebootAudit.psd1'
    Get-Module -Name RebootAudit | Remove-Module -Force
    Import-Module -Name $script:ManifestPath -Force
}

AfterAll {
    Get-Module -Name RebootAudit | Remove-Module -Force
}

Describe 'RebootAudit module' {
    It 'has a valid manifest' {
        { Test-ModuleManifest -Path $script:ManifestPath -ErrorAction Stop } | Should -Not -Throw
    }

    It 'is version 0.1.0 and requires PowerShell 5.1' {
        $manifest = Test-ModuleManifest -Path $script:ManifestPath
        $manifest.Version | Should -Be ([version]'0.1.0')
        $manifest.PowerShellVersion | Should -Be ([version]'5.1')
    }

    It 'has the PowerShell Gallery metadata' {
        $psData = (Import-PowerShellDataFile -Path $script:ManifestPath).PrivateData.PSData
        $psData.ProjectUri | Should -Be 'https://github.com/rootstrap/reboot-audit'
        $psData.LicenseUri | Should -Be 'https://github.com/rootstrap/reboot-audit/blob/main/LICENSE'
        $psData.ReleaseNotes | Should -Not -BeNullOrEmpty
        @($psData.Tags) | Should -Contain 'FastStartup'
        @($psData.Tags) | Should -Contain 'PSEdition_Desktop'
        @($psData.Tags) | Should -Contain 'PSEdition_Core'
        foreach ($tag in $psData.Tags) { $tag | Should -Match '^[A-Za-z0-9_.-]+$' }
    }

    It 'has a description and author for the Gallery' {
        $manifest = Test-ModuleManifest -Path $script:ManifestPath
        $manifest.Description | Should -Not -BeNullOrEmpty
        $manifest.Author | Should -Be 'Rootstrap'
    }

    It 'imports' {
        Get-Module -Name RebootAudit | Should -Not -BeNullOrEmpty
    }

    It 'exports exactly the manifest functions, one per Public file' {
        $manifest = Import-PowerShellDataFile -Path $script:ManifestPath
        $publicFiles = Get-ChildItem -Path (Join-Path -Path $script:ModuleRoot -ChildPath 'Public') -Filter '*.ps1' |
            ForEach-Object { $_.BaseName }
        $exported = (Get-Module -Name RebootAudit).ExportedFunctions.Keys

        @($exported | Sort-Object) | Should -Be @($manifest.FunctionsToExport | Sort-Object)
        @($publicFiles | Sort-Object) | Should -Be @($manifest.FunctionsToExport | Sort-Object)
    }

    It 'does not export private functions' {
        Get-Command -Module RebootAudit -Name Get-RebootAuditModuleVersion -ErrorAction SilentlyContinue |
            Should -BeNullOrEmpty
    }
}

Describe 'Get-RebootAuditInfo' {
    It 'reports the module name, version and read-only mode' {
        $info = Get-RebootAuditInfo
        $info.Name | Should -Be 'RebootAudit'
        $info.Version | Should -Be ([version]'0.1.0')
        $info.ReadOnly | Should -BeTrue
    }
}

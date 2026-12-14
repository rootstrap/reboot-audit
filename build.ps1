<#
.SYNOPSIS
    Build entry points for RebootAudit.
.EXAMPLE
    ./build.ps1 -Task Lint
.EXAMPLE
    ./build.ps1 -Task Test
.EXAMPLE
    ./build.ps1 -Task Package
    Writes out/RebootAudit-<version>.zip (a RebootAudit folder ready for a PSModulePath) and its .sha256 file.
.EXAMPLE
    ./build.ps1 -Task Sample
    Regenerates docs/sample-report.html from mocked data.
#>
[CmdletBinding()]
param(
    [ValidateSet('Test', 'Lint', 'Package', 'Sample', 'All')]
    [string]$Task = 'All',

    # Folder for the Package task.
    [string]$OutputPath = (Join-Path -Path $PSScriptRoot -ChildPath 'out')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Lint {
    Import-Module -Name PSScriptAnalyzer -ErrorAction Stop
    $settings = Join-Path -Path $PSScriptRoot -ChildPath 'PSScriptAnalyzerSettings.psd1'
    $targets = @(
        (Join-Path -Path $PSScriptRoot -ChildPath 'src'),
        (Join-Path -Path $PSScriptRoot -ChildPath 'tests'),
        (Join-Path -Path $PSScriptRoot -ChildPath 'examples'),
        (Join-Path -Path $PSScriptRoot -ChildPath 'tools'),
        (Join-Path -Path $PSScriptRoot -ChildPath 'build.ps1')
    )
    $results = @(foreach ($target in $targets) {
            Invoke-ScriptAnalyzer -Path $target -Recurse -Settings $settings
        })
    if ($results.Count -gt 0) {
        $results | Format-Table -AutoSize -Property Severity, RuleName, ScriptName, Line, Message | Out-String -Width 200 | Write-Output
        throw "PSScriptAnalyzer found $($results.Count) issue(s)."
    }
    Write-Output 'PSScriptAnalyzer: no issues found.'
}

function Invoke-Test {
    $data = Import-PowerShellDataFile -Path (Join-Path -Path $PSScriptRoot -ChildPath 'tests/PesterConfiguration.psd1')
    $config = New-PesterConfiguration -Hashtable $data
    $config.Run.Path = Join-Path -Path $PSScriptRoot -ChildPath 'tests'
    $config.TestResult.OutputPath = Join-Path -Path $PSScriptRoot -ChildPath 'testResults.xml'
    Invoke-Pester -Configuration $config
}

function Invoke-Package {
    param([string]$Destination)
    $source = Join-Path -Path $PSScriptRoot -ChildPath 'src/RebootAudit'
    $manifest = Test-ModuleManifest -Path (Join-Path -Path $source -ChildPath 'RebootAudit.psd1') -ErrorAction Stop
    $version = $manifest.Version.ToString()

    $null = New-Item -Path $Destination -ItemType Directory -Force
    $staging = Join-Path -Path $Destination -ChildPath 'staging'
    if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
    $moduleDir = Join-Path -Path $staging -ChildPath 'RebootAudit'
    $null = New-Item -Path $moduleDir -ItemType Directory -Force
    Copy-Item -Path (Join-Path -Path $source -ChildPath '*') -Destination $moduleDir -Recurse -Force
    foreach ($file in @('LICENSE', 'README.md', 'CHANGELOG.md')) {
        Copy-Item -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath $file) -Destination $moduleDir -Force
    }

    $zip = Join-Path -Path $Destination -ChildPath "RebootAudit-$version.zip"
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    Compress-Archive -Path $moduleDir -DestinationPath $zip
    Remove-Item -LiteralPath $staging -Recurse -Force

    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    Set-Content -LiteralPath "$zip.sha256" -Value "$hash  RebootAudit-$version.zip" -Encoding Ascii
    Write-Output $zip
}

function Invoke-Sample {
    $script = Join-Path -Path $PSScriptRoot -ChildPath 'tools/New-RebootAuditSampleReport.ps1'
    & $script -Path (Join-Path -Path $PSScriptRoot -ChildPath 'docs/sample-report.html')
}

# Load Pester 5 before anything else so command auto-discovery (e.g. during lint) cannot load another major version first.
if ($Task -in @('Test', 'All')) {
    Import-Module -Name Pester -MinimumVersion 5.0 -MaximumVersion 5.99.99 -ErrorAction Stop
}

if ($Task -in @('Lint', 'All')) { Invoke-Lint }
if ($Task -in @('Test', 'All')) { Invoke-Test }
if ($Task -eq 'Package') { Invoke-Package -Destination $OutputPath }
if ($Task -eq 'Sample') { Invoke-Sample }

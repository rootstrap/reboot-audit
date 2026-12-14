<#
.SYNOPSIS
    Build entry points for RebootAudit.
.EXAMPLE
    ./build.ps1 -Task Lint
.EXAMPLE
    ./build.ps1 -Task Test
#>
[CmdletBinding()]
param(
    [ValidateSet('Test', 'Lint', 'All')]
    [string]$Task = 'All'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Lint {
    Import-Module -Name PSScriptAnalyzer -ErrorAction Stop
    $settings = Join-Path -Path $PSScriptRoot -ChildPath 'PSScriptAnalyzerSettings.psd1'
    $targets = @(
        (Join-Path -Path $PSScriptRoot -ChildPath 'src'),
        (Join-Path -Path $PSScriptRoot -ChildPath 'tests'),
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

# Load Pester 5 before anything else so command auto-discovery (e.g. during lint) cannot load another major version first.
if ($Task -in @('Test', 'All')) {
    Import-Module -Name Pester -MinimumVersion 5.0 -MaximumVersion 5.99.99 -ErrorAction Stop
}

if ($Task -in @('Lint', 'All')) { Invoke-Lint }
if ($Task -in @('Test', 'All')) { Invoke-Test }

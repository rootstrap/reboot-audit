Set-StrictMode -Version Latest

$private = @(Get-ChildItem -Path (Join-Path -Path $PSScriptRoot -ChildPath 'Private') -Filter '*.ps1' -ErrorAction SilentlyContinue)
$public = @(Get-ChildItem -Path (Join-Path -Path $PSScriptRoot -ChildPath 'Public') -Filter '*.ps1' -ErrorAction SilentlyContinue)

foreach ($file in @($private + $public)) {
    . $file.FullName
}

Export-ModuleMember -Function @(
    'Compare-RebootRiskBaseline',
    'Export-RebootRiskBaseline',
    'Get-RebootAuditInfo',
    'Get-RebootAuditTarget',
    'Get-RebootRemediation',
    'Get-RebootRiskSummary',
    'Get-RebootState',
    'Invoke-RebootAudit',
    'Measure-RebootRisk'
)

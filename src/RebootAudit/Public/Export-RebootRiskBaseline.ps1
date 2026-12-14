function Export-RebootRiskBaseline {
    <#
    .SYNOPSIS
        Saves Measure-RebootRisk output as a JSON baseline for Compare-RebootRiskBaseline.
    .DESCRIPTION
        Writes a small JSON file (UTF-8, overwritten if it exists) with SchemaVersion, CreatedAt,
        the thresholds used and, per host: ComputerName, Status, Severity, Flags,
        EffectiveUptimeDays and CollectedAt. Times are ISO 8601 UTC strings. If a host appears more
        than once, the first record is kept. Returns the file.
    .PARAMETER InputObject
        RebootAudit.Risk objects from Measure-RebootRisk. Accepts pipeline input.
    .PARAMETER Path
        File to write, e.g. .\reboot-baseline.json.
    .EXAMPLE
        Get-RebootState -ComputerName PC1, PC2 | Measure-RebootRisk | Export-RebootRiskBaseline -Path .\baseline.json
    #>
    [CmdletBinding()]
    [OutputType([System.IO.FileInfo])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [AllowNull()]
        [object[]]$InputObject,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Path
    )

    begin {
        $hosts = New-Object -TypeName System.Collections.Generic.List[object]
        $seen = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([System.StringComparer]::OrdinalIgnoreCase)
        $thresholds = $null
        $iso = {
            param([object]$Value)
            $utc = ConvertTo-RebootAuditUtc -Value $Value
            if ($null -ne $utc) { $utc.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture) }
        }
    }

    process {
        foreach ($risk in @($InputObject)) {
            if ($null -eq $risk) { continue }
            $get = { param([string]$Name) Get-RebootAuditPropertyValue -InputObject $risk -Name $Name }
            $name = [string](& $get 'ComputerName')
            if (-not $name -or -not $seen.Add($name)) { continue }
            if ($null -eq $thresholds -and $null -ne (& $get 'PendingRebootThresholdDays')) {
                $thresholds = [ordered]@{
                    PendingRebootDays = & $get 'PendingRebootThresholdDays'
                    NoRealRestartDays = & $get 'NoRealRestartThresholdDays'
                }
            }
            $hosts.Add([ordered]@{
                    ComputerName        = $name
                    Status              = [string](& $get 'Status')
                    Severity            = [string](& $get 'Severity')
                    Flags               = [string](& $get 'Flags')
                    EffectiveUptimeDays = & $get 'EffectiveUptimeDays'
                    CollectedAt         = & $iso (& $get 'CollectedAt')
                })
        }
    }

    end {
        $baseline = [ordered]@{
            SchemaVersion = 1
            CreatedAt     = & $iso ([datetime]::UtcNow)
            Thresholds    = $thresholds
            Hosts         = $hosts.ToArray()
        }
        $json = ConvertTo-Json -InputObject $baseline -Depth 5
        Set-Content -LiteralPath $Path -Value $json -Encoding UTF8
        Get-Item -LiteralPath $Path
    }
}

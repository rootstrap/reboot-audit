function Resolve-RebootAuditThreshold {
    <#
    .SYNOPSIS
        Returns the risk thresholds: explicit parameters win over the config file, which wins over the defaults.
    .DESCRIPTION
        Defaults: PendingRebootDays 7, NoRealRestartDays 14. The config file is JSON (.json) or a
        PowerShell data file (.psd1) with any of these keys; unknown keys and values that are not
        whole numbers from 1 to 3650 are rejected.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$ConfigPath,

        [hashtable]$Override = @{}
    )

    $thresholds = [ordered]@{ PendingRebootDays = 7; NoRealRestartDays = 14 }

    $config = @{}
    if ($ConfigPath) {
        if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { throw "Config file '$ConfigPath' was not found." }
        $extension = [System.IO.Path]::GetExtension($ConfigPath).ToLowerInvariant()
        if ($extension -eq '.json') {
            $json = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
            if ($null -ne $json) {
                foreach ($property in $json.PSObject.Properties) { $config[$property.Name] = $property.Value }
            }
        }
        elseif ($extension -eq '.psd1') {
            $config = Import-PowerShellDataFile -LiteralPath $ConfigPath
        }
        else {
            throw "Config file '$ConfigPath' must be a .json or .psd1 file."
        }
    }

    foreach ($source in @($config, $Override)) {
        foreach ($key in @($source.Keys)) {
            $name = @($thresholds.Keys) | Where-Object { $_ -eq $key } | Select-Object -First 1
            if (-not $name) { throw "Unknown threshold '$key'. Valid names: $(@($thresholds.Keys) -join ', ')." }
            $number = 0
            if (-not [int]::TryParse([string]$source[$key], [ref]$number) -or $number -lt 1 -or $number -gt 3650) {
                throw "Threshold '$key' must be a whole number of days from 1 to 3650, got '$($source[$key])'."
            }
            $thresholds[$name] = $number
        }
    }

    @{ PendingRebootDays = $thresholds.PendingRebootDays; NoRealRestartDays = $thresholds.NoRealRestartDays }
}

function Compare-RebootRiskBaseline {
    <#
    .SYNOPSIS
        Compares Measure-RebootRisk output with a baseline from Export-RebootRiskBaseline.
    .DESCRIPTION
        An offender is a host with severity Low, Medium or High. Returns one
        RebootAudit.BaselineChange per host found in either run, with Change:
        - NewOffender: an offender now, but OK, unknown or absent in the baseline.
        - Fixed: an offender in the baseline and OK now.
        - Worse / Improved: an offender in both runs, with a higher / lower severity now.
        - StillOffender: an offender in both runs with the same severity.
        - OK: OK now and not an offender in the baseline.
        - Unknown: the host could not be read now (never counted as fixed).
        - NotScanned: in the baseline but not in the current run (never counted as fixed).
        NewFlags and ClearedFlags list the risk flags that appeared or disappeared.
    .PARAMETER InputObject
        Current RebootAudit.Risk objects from Measure-RebootRisk. Accepts pipeline input.
    .PARAMETER BaselinePath
        Baseline JSON file written by Export-RebootRiskBaseline.
    .EXAMPLE
        $states | Measure-RebootRisk | Compare-RebootRiskBaseline -BaselinePath .\baseline.json |
            Where-Object Change -in 'NewOffender', 'Worse'
    #>
    [CmdletBinding()]
    [OutputType('RebootAudit.BaselineChange')]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [AllowNull()]
        [object[]]$InputObject,

        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
        [string]$BaselinePath
    )

    begin {
        $baseline = Get-Content -LiteralPath $BaselinePath -Raw | ConvertFrom-Json
        if ($null -eq $baseline -or $null -eq $baseline.PSObject.Properties['Hosts']) {
            throw "'$BaselinePath' is not a RebootAudit baseline file."
        }
        $comparer = [System.StringComparer]::OrdinalIgnoreCase
        $previous = New-Object -TypeName 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList $comparer
        foreach ($entry in @($baseline.Hosts)) {
            $name = [string](Get-RebootAuditPropertyValue -InputObject $entry -Name 'ComputerName')
            if ($name -and -not $previous.ContainsKey($name)) { $previous[$name] = $entry }
        }
        $current = New-Object -TypeName 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList $comparer
        $order = New-Object -TypeName System.Collections.Generic.List[string]
    }

    process {
        foreach ($risk in @($InputObject)) {
            if ($null -eq $risk) { continue }
            $name = [string](Get-RebootAuditPropertyValue -InputObject $risk -Name 'ComputerName')
            if ($name -and -not $current.ContainsKey($name)) {
                $current[$name] = $risk
                $order.Add($name)
            }
        }
    }

    end {
        $rank = @{ OK = 0; Low = 1; Medium = 2; High = 3 }
        $read = {
            param([object]$Item)
            $severity = [string](Get-RebootAuditPropertyValue -InputObject $Item -Name 'Severity')
            $flags = @(([string](Get-RebootAuditPropertyValue -InputObject $Item -Name 'Flags')).Split(',') |
                    ForEach-Object { $_.Trim() } | Where-Object { $_ })
            @{
                Severity = $severity
                Known    = $null -ne $Item -and $rank.ContainsKey($severity)
                Offender = $rank.ContainsKey($severity) -and $rank[$severity] -gt 0
                Flags    = $flags
                Uptime   = Get-RebootAuditPropertyValue -InputObject $Item -Name 'EffectiveUptimeDays'
            }
        }

        $names = @($order) + @($previous.Keys | Where-Object { -not $current.ContainsKey($_) } | Sort-Object)
        foreach ($name in $names) {
            $before = $null
            if ($previous.ContainsKey($name)) { $before = $previous[$name] }
            $after = $null
            if ($current.ContainsKey($name)) { $after = $current[$name] }
            $old = & $read $before
            $new = & $read $after

            if ($null -eq $after) { $change = 'NotScanned' }
            elseif (-not $new.Known) { $change = 'Unknown' }
            elseif ($new.Offender -and -not $old.Offender) { $change = 'NewOffender' }
            elseif ($new.Offender -and $rank[$new.Severity] -gt $rank[$old.Severity]) { $change = 'Worse' }
            elseif ($new.Offender -and $rank[$new.Severity] -lt $rank[$old.Severity]) { $change = 'Improved' }
            elseif ($new.Offender) { $change = 'StillOffender' }
            elseif ($old.Offender) { $change = 'Fixed' }
            else { $change = 'OK' }

            $newFlags = @()
            $clearedFlags = @()
            if ($null -ne $before -and $null -ne $after -and $new.Known) {
                $newFlags = @($new.Flags | Where-Object { $old.Flags -notcontains $_ })
                $clearedFlags = @($old.Flags | Where-Object { $new.Flags -notcontains $_ })
            }
            elseif ($null -eq $before -and $new.Known) {
                $newFlags = $new.Flags
            }

            $baselineSeverity = $null
            if ($null -ne $before) { $baselineSeverity = $old.Severity }
            $currentSeverity = $null
            if ($null -ne $after) { $currentSeverity = $new.Severity }

            [pscustomobject]@{
                PSTypeName                  = 'RebootAudit.BaselineChange'
                ComputerName                = $name
                Change                      = $change
                BaselineSeverity            = $baselineSeverity
                CurrentSeverity             = $currentSeverity
                NewFlags                    = $newFlags -join ', '
                ClearedFlags                = $clearedFlags -join ', '
                BaselineEffectiveUptimeDays = $old.Uptime
                CurrentEffectiveUptimeDays  = $new.Uptime
            }
        }
    }
}

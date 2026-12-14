function Invoke-RebootAudit {
    <#
    .SYNOPSIS
        Runs discovery, collection and analysis in one command and writes CSV, JSON and HTML reports.
    .DESCRIPTION
        Runs Get-RebootAuditTarget, Get-RebootState, Measure-RebootRisk and Get-RebootRiskSummary
        with the parameters given, then writes three files to -OutputPath:
        - reboot-audit.csv: one row per host (risk flags, Fast Startup, pending-reboot signals,
          patch context). Dates are ISO 8601 UTC, numbers use the invariant culture.
        - reboot-audit.json: everything: run metadata, thresholds, fleet summary and, per host,
          the full risk and state objects including boot and shutdown events.
        - reboot-audit.html: a self-contained report (no external assets) with summary cards
          (Fast Startup %, real cold-boot rate, pending reboots), a sortable host table and per-host details.
        Returns a RebootAudit.AuditResult object with the file paths, the summary and the risks.

        -FailOn makes the command usable as a check in scheduled tasks and CI: after the reports
        are written and the result is returned, it throws a terminating error (ErrorId
        RebootAudit.FailOn) when any host has that severity or a higher one (Low < Medium < High).
        An uncaught error makes 'pwsh -File' / 'powershell -File' exit with code 1. Hosts that
        could not be read (Unknown) never trip -FailOn; check Summary.HostsFailed for those.

        Read-only: hosts are only read, nothing is changed or restarted, and the credential is
        only passed to the CIM session and never written to the reports.
    .PARAMETER ComputerName
        Explicit computer names. Accepts pipeline input. Without any target parameter the local machine is audited.
    .PARAMETER Path
        Text or CSV file with computer names (see Get-RebootAuditTarget).
    .PARAMETER ActiveDirectory
        Discover computer accounts in Active Directory.
    .PARAMETER SearchBase
        OU to search in Active Directory. Implies -ActiveDirectory.
    .PARAMETER LdapFilter
        Extra LDAP filter for Active Directory discovery. Implies -ActiveDirectory.
    .PARAMETER StaleDays
        Skip AD computers that have not logged on within this many days (default 90, 0 disables).
    .PARAMETER IncludeServers
        Keep AD computers running a Windows Server OS.
    .PARAMETER WorkstationsOnly
        Keep only AD computers running a Windows client OS.
    .PARAMETER Credential
        Optional credential for remote hosts.
    .PARAMETER HistoryDays
        Days of boot and shutdown events to read (default 60).
    .PARAMETER ThrottleLimit
        Hosts collected at the same time (default 16).
    .PARAMETER TimeoutSeconds
        Maximum time per host (default 300).
    .PARAMETER PendingRebootDays
        Days a reboot may be pending before it is flagged (default 7).
    .PARAMETER NoRealRestartDays
        Days without a real restart before it is flagged (default 14).
    .PARAMETER ConfigPath
        JSON or .psd1 file with thresholds (see Measure-RebootRisk).
    .PARAMETER OutputPath
        Folder for the reports; created if missing, files in it are overwritten.
        Default: .\RebootAudit-<yyyyMMdd-HHmmss> in the current location.
    .PARAMETER Top
        Number of top offenders in the summary (default 10).
    .PARAMETER FailOn
        Throw a terminating error when any host has this severity or higher: Low, Medium or High.
    .EXAMPLE
        Invoke-RebootAudit
        Audits the local machine and writes the reports to a new folder in the current location.
    .EXAMPLE
        Invoke-RebootAudit -SearchBase 'OU=Workstations,DC=contoso,DC=com' -OutputPath C:\Reports\RebootAudit -FailOn High
    .EXAMPLE
        pwsh -NoProfile -File .\audit.ps1
        Where audit.ps1 calls Invoke-RebootAudit -Path .\pcs.txt -FailOn Medium; the exit code is 1 when a host is Medium or High.
    #>
    [CmdletBinding()]
    [OutputType('RebootAudit.AuditResult')]
    param(
        [Parameter(ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('Name', 'DnsHostName', 'CN')]
        [string[]]$ComputerName,

        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
        [string[]]$Path,

        [switch]$ActiveDirectory,

        [ValidateNotNullOrEmpty()]
        [string]$SearchBase,

        [ValidateNotNullOrEmpty()]
        [string]$LdapFilter,

        [ValidateRange(0, 36500)]
        [int]$StaleDays,

        [switch]$IncludeServers,

        [switch]$WorkstationsOnly,

        [System.Management.Automation.PSCredential]
        [System.Management.Automation.Credential()]
        $Credential = [System.Management.Automation.PSCredential]::Empty,

        [ValidateRange(1, 3650)]
        [int]$HistoryDays = 60,

        [ValidateRange(1, 256)]
        [int]$ThrottleLimit,

        [ValidateRange(5, 86400)]
        [int]$TimeoutSeconds,

        [ValidateRange(1, 3650)]
        [int]$PendingRebootDays,

        [ValidateRange(1, 3650)]
        [int]$NoRealRestartDays,

        [ValidateNotNullOrEmpty()]
        [string]$ConfigPath,

        [ValidateNotNullOrEmpty()]
        [string]$OutputPath,

        [ValidateRange(0, 100000)]
        [int]$Top = 10,

        [ValidateSet('Low', 'Medium', 'High')]
        [string]$FailOn
    )

    begin {
        $listed = New-Object -TypeName System.Collections.Generic.List[string]
        $bound = $PSBoundParameters
        $pass = {
            param([string[]]$Names)
            $selected = @{}
            foreach ($name in $Names) {
                if ($bound.ContainsKey($name)) { $selected[$name] = $bound[$name] }
            }
            $selected
        }
        # Validate the thresholds before the (possibly long) collection.
        $override = & $pass @('PendingRebootDays', 'NoRealRestartDays')
        $threshold = Resolve-RebootAuditThreshold -ConfigPath $ConfigPath -Override $override
    }

    process {
        foreach ($name in @($ComputerName)) {
            if ($null -ne $name) { $listed.Add($name) }
        }
    }

    end {
        $targetArgs = & $pass @('Path', 'ActiveDirectory', 'SearchBase', 'LdapFilter', 'StaleDays', 'IncludeServers', 'WorkstationsOnly')
        if ($listed.Count -gt 0) { $targetArgs.ComputerName = $listed.ToArray() }
        $stateArgs = & $pass @('Credential', 'ThrottleLimit', 'TimeoutSeconds')
        $stateArgs.HistoryDays = $HistoryDays
        $riskArgs = @{
            PendingRebootDays = $threshold.PendingRebootDays
            NoRealRestartDays = $threshold.NoRealRestartDays
        }

        $targets = @(Get-RebootAuditTarget @targetArgs)
        Write-Verbose "Auditing $($targets.Count) host(s)."
        $states = @()
        if ($targets.Count -gt 0) { $states = @($targets | Get-RebootState @stateArgs) }
        $risks = @($states | Measure-RebootRisk @riskArgs)
        $summary = $risks | Get-RebootRiskSummary -Top $Top

        $stateByName = @{}
        foreach ($state in $states) {
            $key = [string](Get-RebootAuditPropertyValue -InputObject $state -Name 'ComputerName')
            if ($key -and -not $stateByName.ContainsKey($key)) { $stateByName[$key] = $state }
        }

        if (-not $OutputPath) {
            $stamp = [datetime]::Now.ToString('yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture)
            $OutputPath = Join-Path -Path (Get-Location).Path -ChildPath "RebootAudit-$stamp"
        }
        $folder = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutputPath)
        if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
            $null = New-Item -Path $folder -ItemType Directory -Force
        }
        $csvPath = Join-Path -Path $folder -ChildPath 'reboot-audit.csv'
        $jsonPath = Join-Path -Path $folder -ChildPath 'reboot-audit.json'
        $htmlPath = Join-Path -Path $folder -ChildPath 'reboot-audit.html'

        $rows = @(foreach ($risk in $risks) { ConvertTo-RebootAuditReportRow -Risk $risk -State $stateByName[[string]$risk.ComputerName] })
        if ($rows.Count -gt 0) {
            $csvArgs = @{ LiteralPath = $csvPath; Encoding = 'UTF8' }
            # -NoTypeInformation is needed on 5.1 and obsolete (warns) on PowerShell 7.
            if ($PSVersionTable.PSVersion.Major -lt 6) { $csvArgs.NoTypeInformation = $true }
            $rows | Export-Csv @csvArgs
        }
        else {
            # Export-Csv writes nothing for no rows; keep the header so the file is still usable.
            $empty = ConvertTo-RebootAuditReportRow -Risk ([pscustomobject]@{}) -State $null
            $header = @($empty.PSObject.Properties | ForEach-Object { '"' + $_.Name + '"' }) -join ','
            Set-Content -LiteralPath $csvPath -Value $header -Encoding UTF8
        }

        $metadata = [ordered]@{
            GeneratedAt       = Format-RebootAuditValue -Value ([datetime]::UtcNow)
            ModuleVersion     = [string](Get-RebootAuditModuleVersion)
            PendingRebootDays = $threshold.PendingRebootDays
            NoRealRestartDays = $threshold.NoRealRestartDays
            HistoryDays       = $HistoryDays
            FailOn            = $null
        }
        if ($FailOn) { $metadata.FailOn = $FailOn }

        $report = [ordered]@{
            SchemaVersion = 1
            Tool          = 'RebootAudit'
            Run           = $metadata
            Summary       = ConvertTo-RebootAuditJsonValue -Value $summary
            Hosts         = @(foreach ($risk in $risks) {
                    [ordered]@{
                        ComputerName = [string]$risk.ComputerName
                        Risk         = ConvertTo-RebootAuditJsonValue -Value $risk
                        State        = ConvertTo-RebootAuditJsonValue -Value $stateByName[[string]$risk.ComputerName]
                    }
                })
        }
        Set-Content -LiteralPath $jsonPath -Value (ConvertTo-Json -InputObject $report -Depth 12) -Encoding UTF8
        Set-Content -LiteralPath $htmlPath -Value (ConvertTo-RebootAuditHtml -Row $rows -Summary $summary -Metadata $metadata) -Encoding UTF8

        $failing = @()
        if ($FailOn) {
            $rank = @{ Low = 1; Medium = 2; High = 3 }
            $failing = @($risks | Where-Object { $rank.ContainsKey([string]$_.Severity) -and $rank[[string]$_.Severity] -ge $rank[$FailOn] } |
                    ForEach-Object { [string]$_.ComputerName })
        }

        [pscustomobject]@{
            PSTypeName   = 'RebootAudit.AuditResult'
            OutputPath   = $folder
            CsvPath      = $csvPath
            JsonPath     = $jsonPath
            HtmlPath     = $htmlPath
            Summary      = $summary
            Risk         = $risks
            FailOn       = $metadata.FailOn
            FailingHosts = $failing
        }

        if ($failing.Count -gt 0) {
            $shown = @($failing | Select-Object -First 10) -join ', '
            if ($failing.Count -gt 10) { $shown += ', ...' }
            $message = "$($failing.Count) host(s) at severity $FailOn or higher: $shown. Report: $htmlPath"
            $record = New-Object -TypeName System.Management.Automation.ErrorRecord -ArgumentList @(
                (New-Object -TypeName System.Exception -ArgumentList $message),
                'RebootAudit.FailOn',
                [System.Management.Automation.ErrorCategory]::LimitsExceeded,
                $failing
            )
            # A script-terminating error (not ThrowTerminatingError) so that 'pwsh -File' exits with code 1.
            throw $record
        }
    }
}

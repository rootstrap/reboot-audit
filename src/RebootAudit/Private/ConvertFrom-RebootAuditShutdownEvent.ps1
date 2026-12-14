function ConvertFrom-RebootAuditShutdownEvent {
    <#
    .SYNOPSIS
        Parses a User32 event 1074 (a process or user initiated a restart or shutdown).
    .DESCRIPTION
        Insertion strings: 0 process, 1 computer, 2 reason, 3 reason code, 4 shutdown type
        ('restart', 'power off', localized), 5 comment, 6 user. Action is 'Restart', 'Shutdown' or
        'Unknown'; the raw (possibly localized) shutdown type is kept in ShutdownType.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [object]$InputObject
    )

    process {
        $strings = @(Get-RebootAuditPropertyValue -InputObject $InputObject -Name 'InsertionStrings')
        $item = {
            param([int]$Index)
            if ($strings.Count -gt $Index -and $null -ne $strings[$Index]) { ([string]$strings[$Index]).Trim() } else { $null }
        }
        $shutdownType = & $item 4
        $message = [string](Get-RebootAuditPropertyValue -InputObject $InputObject -Name 'Message')

        $action = 'Unknown'
        foreach ($text in @($shutdownType, $message)) {
            if (-not $text) { continue }
            if ($text -match 'restart|reboot|neustart|red.marr|reinici|riavvi|herstart') { $action = 'Restart'; break }
            if ($text -match 'power ?off|shut ?down|ausschalt|herunterfahr|arr.t|apag|spegn|uitschakel') { $action = 'Shutdown'; break }
        }

        [pscustomobject]@{
            TimeCreated  = ConvertTo-RebootAuditUtc -Value (Get-RebootAuditPropertyValue -InputObject $InputObject -Name 'TimeGenerated')
            Action       = $action
            ShutdownType = $shutdownType
            Process      = & $item 0
            Reason       = & $item 2
            ReasonCode   = & $item 3
            Comment      = & $item 5
            User         = & $item 6
        }
    }
}

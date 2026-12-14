function ConvertFrom-RebootAuditBootEvent {
    <#
    .SYNOPSIS
        Parses a Microsoft-Windows-Kernel-Boot event 27 ("The boot type was 0x1.").
    .DESCRIPTION
        BootType 0x0 = cold boot (full boot or restart), 0x1 = Fast Startup (hybrid boot),
        0x2 = resume from hibernate. The value is read from the first insertion string (decimal or
        hex) and, failing that, from the message text.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [object]$InputObject
    )

    process {
        $bootType = $null
        $raw = @(Get-RebootAuditPropertyValue -InputObject $InputObject -Name 'InsertionStrings')
        $candidates = @()
        if ($raw.Count -gt 0 -and $null -ne $raw[0]) { $candidates += [string]$raw[0] }
        $message = [string](Get-RebootAuditPropertyValue -InputObject $InputObject -Name 'Message')
        if ($message -match '0x[0-9A-Fa-f]+') { $candidates += $Matches[0] }

        foreach ($candidate in $candidates) {
            $text = $candidate.Trim()
            if ($text -match '^0x([0-9A-Fa-f]+)$') { $bootType = [Convert]::ToInt32($Matches[1], 16); break }
            if ($text -match '^\d+$') { $bootType = [int]$text; break }
        }

        $name = 'Unknown'
        if ($bootType -eq 0) { $name = 'ColdBoot' }
        elseif ($bootType -eq 1) { $name = 'FastStartup' }
        elseif ($bootType -eq 2) { $name = 'HibernateResume' }

        [pscustomobject]@{
            TimeCreated  = ConvertTo-RebootAuditUtc -Value (Get-RebootAuditPropertyValue -InputObject $InputObject -Name 'TimeGenerated')
            BootType     = $bootType
            BootTypeName = $name
        }
    }
}

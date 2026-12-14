function ConvertTo-RebootAuditUtc {
    <#
    .SYNOPSIS
        Converts a CIM/registry date value to a UTC [datetime], or $null when it cannot be parsed.
    .DESCRIPTION
        Accepts [datetime] values (CIM returns local time), Win32_QuickFixEngineering InstalledOn
        strings ('M/d/yyyy', 'yyyyMMdd' or a 16-digit hex FILETIME on old systems) and DMTF strings.
    #>
    [CmdletBinding()]
    [OutputType([Nullable[datetime]])]
    param(
        [AllowNull()]
        [object]$Value
    )

    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }

    $text = ([string]$Value).Trim()
    if ($text -eq '') { return $null }
    $invariant = [System.Globalization.CultureInfo]::InvariantCulture
    if ($text -match '^[0-9A-Fa-f]{15,16}$') {
        return [datetime]::FromFileTimeUtc([Convert]::ToInt64($text, 16))
    }
    if ($text -match '^(\d{14})\.\d{6}([+-])(\d{3})$') {
        $local = [datetime]::ParseExact($Matches[1], 'yyyyMMddHHmmss', $invariant)
        $offset = [int]$Matches[3]
        if ($Matches[2] -eq '-') { $offset = -$offset }
        return [datetime]::SpecifyKind($local.AddMinutes(-$offset), [System.DateTimeKind]::Utc)
    }
    $formats = [string[]]@('M/d/yyyy', 'M/d/yyyy H:mm:ss', 'M/d/yyyy h:mm:ss tt', 'yyyyMMdd', 'yyyy-MM-dd')
    $parsed = [datetime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if ([datetime]::TryParseExact($text, $formats, $invariant, $styles, [ref]$parsed)) {
        return $parsed
    }
    return $null
}

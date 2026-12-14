function Format-RebootAuditValue {
    <#
    .SYNOPSIS
        Formats one value as culture-independent report text.
    .DESCRIPTION
        $null becomes '', dates become ISO 8601 UTC ('yyyy-MM-ddTHH:mm:ssZ'), numbers use the
        invariant culture, booleans 'True' / 'False' and lists are joined with ', '.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [object]$Value
    )

    $invariant = [System.Globalization.CultureInfo]::InvariantCulture
    if ($null -eq $Value) { return '' }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', $invariant) }
    if ($Value -is [string]) { return $Value }
    if ($Value -is [System.IFormattable]) { return $Value.ToString($null, $invariant) }
    if ($Value -is [System.Collections.IEnumerable]) {
        return (@(foreach ($item in $Value) { Format-RebootAuditValue -Value $item }) -join ', ')
    }
    return [string]$Value
}

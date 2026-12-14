function ConvertTo-RebootAuditJsonValue {
    <#
    .SYNOPSIS
        Converts an object graph to plain dictionaries, lists and primitives for ConvertTo-Json.
    .DESCRIPTION
        Dates become ISO 8601 UTC strings, so the JSON is the same on Windows PowerShell 5.1 and
        PowerShell 7. Objects become ordered dictionaries of their properties. Lists are returned
        wrapped so that the caller receives one array.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [AllowNull()]
        [object]$Value,

        [ValidateRange(0, 32)]
        [int]$Depth = 10
    )

    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return Format-RebootAuditValue -Value $Value }
    if ($Value -is [string] -or $Value -is [bool] -or $Value -is [char]) { return $Value }
    if ($Value -is [enum]) { return [string]$Value }
    if ($Value.GetType().IsPrimitive -or $Value -is [decimal]) { return $Value }
    if ($Depth -le 0) { return [string]$Value }

    $next = $Depth - 1
    if ($Value -is [System.Collections.IDictionary]) {
        $result = [ordered]@{}
        foreach ($key in $Value.Keys) { $result[[string]$key] = ConvertTo-RebootAuditJsonValue -Value $Value[$key] -Depth $next }
        return $result
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $items = @(foreach ($item in $Value) { , (ConvertTo-RebootAuditJsonValue -Value $item -Depth $next) })
        return , $items
    }
    $result = [ordered]@{}
    foreach ($property in $Value.PSObject.Properties) {
        $result[$property.Name] = ConvertTo-RebootAuditJsonValue -Value $property.Value -Depth $next
    }
    return $result
}

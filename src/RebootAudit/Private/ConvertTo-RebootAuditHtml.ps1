function ConvertTo-RebootAuditHtml {
    <#
    .SYNOPSIS
        Renders the self-contained HTML report.
    .DESCRIPTION
        One HTML page with inline CSS and JavaScript only (no external assets, works offline):
        summary cards, a sortable host table and per-host details. Every value is HTML-encoded.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Row,

        [Parameter(Mandatory)]
        [object]$Summary,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Metadata
    )

    $enc = { param([object]$Value) [System.Net.WebUtility]::HtmlEncode((Format-RebootAuditValue -Value $Value)) }
    $percent = { param([object]$Value) if ($null -eq $Value) { 'n/a' } else { (Format-RebootAuditValue -Value $Value) + '%' } }
    $rank = @{ High = 4; Medium = 3; Low = 2; OK = 1; Unknown = 0 }
    $badge = {
        param([string]$Severity)
        $class = 'unknown'
        if ($rank.ContainsKey($Severity)) { $class = $Severity.ToLowerInvariant() }
        "<span class=`"sev sev-$class`">$(& $enc $Severity)</span>"
    }
    $card = {
        param([string]$Id, [string]$Label, [string]$Value, [string]$Note)
        "<div class=`"card`" id=`"card-$Id`"><div class=`"label`">$(& $enc $Label)</div><div class=`"value`">$(& $enc $Value)</div><div class=`"note`">$(& $enc $Note)</div></div>"
    }

    $s = $Summary
    $cards = @(
        (& $card 'hosts' 'Hosts scanned' ([string]$s.HostsScanned) "$($s.HostsOk) read, $($s.HostsFailed) failed")
        (& $card 'faststartup' 'Fast Startup on' (& $percent $s.FastStartupEnabledPercent) "$($s.FastStartupEnabledCount) host(s); shutdown does not restart the kernel")
        (& $card 'coldboot' 'Real cold-boot rate' (& $percent $s.ColdBootRatePercent) "$($s.ColdBootCount) of $($s.BootCount) boots (Kernel-Boot event 27)")
        (& $card 'pending' 'Pending reboots' ([string]$s.PendingRebootCount) "$($s.PendingRebootOverDaysCount) pending longer than $($Metadata.PendingRebootDays) days")
        (& $card 'norestart' 'No real restart' ([string]$s.NoRealRestartInDaysCount) "more than $($Metadata.NoRealRestartDays) days")
        (& $card 'severity' 'High / Medium / Low' "$($s.HighCount) / $($s.MediumCount) / $($s.LowCount)" "$($s.OkCount) OK")
    )

    $tableColumns = [ordered]@{
        ComputerName            = 'Computer'
        Severity                = 'Severity'
        EffectiveUptimeDays     = 'Effective uptime (d)'
        ReportedUptimeDays      = 'Reported uptime (d)'
        FastStartupEnabled      = 'Fast Startup'
        PendingReboot           = 'Pending reboot'
        PendingRebootDays       = 'Pending (d)'
        LastRealRestart         = 'Last real restart (UTC)'
        LatestHotFixInstalledOn = 'Latest hotfix'
        Status                  = 'Status'
        Flags                   = 'Flags'
    }
    $header = @(foreach ($name in $tableColumns.Keys) { "<th data-col=`"$name`" title=`"Click to sort`">$(& $enc $tableColumns[$name])</th>" }) -join ''

    $rows = New-Object -TypeName System.Collections.Generic.List[string]
    $details = New-Object -TypeName System.Collections.Generic.List[string]
    $index = 0
    foreach ($item in $Row) {
        $index++
        $cells = foreach ($name in $tableColumns.Keys) {
            $value = [string]$item.$name
            $sortKey = $value
            $text = & $enc $value
            if ($name -eq 'Severity') {
                $sortKey = [string]$rank[$value]
                $text = & $badge $value
            }
            elseif ($name -eq 'ComputerName') {
                $text = "<a href=`"#host-$index`">$text</a>"
            }
            elseif ($name -eq 'EffectiveUptimeDays' -and $item.EffectiveUptimeIsMinimum -eq 'True') {
                $text = "&ge; $text"
            }
            elseif ($name -eq 'LatestHotFixInstalledOn') {
                $date = $value
                if ($date.Length -ge 10) { $date = $date.Substring(0, 10) }
                $text = & $enc ("$($item.LatestHotFixId) $date".Trim())
            }
            elseif ($name -eq 'LastRealRestart') {
                # Display 'yyyy-MM-dd HH:mm'; the full ISO value stays the sort key.
                $text = & $enc ($value -replace 'T', ' ' -replace ':\d{2}Z$', '')
            }
            elseif ($value -eq 'True' -or $value -eq 'False') {
                $text = @{ 'True' = 'Yes'; 'False' = 'No' }[$value]
            }
            "<td data-v=`"$(& $enc $sortKey)`">$text</td>"
        }
        $rows.Add("<tr>$($cells -join '')</tr>")

        $pairs = foreach ($property in $item.PSObject.Properties) {
            "<tr><th>$(& $enc $property.Name)</th><td>$(& $enc $property.Value)</td></tr>"
        }
        $details.Add("<details id=`"host-$index`"><summary>$(& $enc $item.ComputerName) $(& $badge ([string]$item.Severity)) <span class=`"muted`">$(& $enc $item.Flags)</span></summary><table class=`"kv`">$($pairs -join '')</table></details>")
    }
    if ($rows.Count -eq 0) {
        $rows.Add("<tr><td colspan=`"$($tableColumns.Count)`">No hosts were scanned.</td></tr>")
    }

    $title = 'Reboot audit report'
    @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title</title>
<style>
:root { --surface: #fcfcfb; --card: #ffffff; --text: #0b0b0b; --muted: #52514e; --line: #e1e0d9; }
@media (prefers-color-scheme: dark) { :root { --surface: #1a1a19; --card: #232321; --text: #f0efec; --muted: #c3c2b7; --line: #383835; } }
body { margin: 0; padding: 24px; background: var(--surface); color: var(--text); font: 14px/1.45 "Segoe UI", system-ui, sans-serif; }
h1 { font-size: 22px; margin: 0 0 4px; } h2 { font-size: 17px; margin: 28px 0 10px; }
.muted, .note, .label { color: var(--muted); }
.cards { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 12px; }
.card { background: var(--card); border: 1px solid var(--line); border-radius: 8px; padding: 12px 14px; }
.card .label { font-size: 12px; text-transform: uppercase; letter-spacing: .04em; }
.card .value { font-size: 28px; font-weight: 600; margin: 2px 0; }
.card .note { font-size: 12px; }
.scroll { overflow-x: auto; }
table { border-collapse: collapse; width: 100%; background: var(--card); }
th, td { text-align: left; padding: 6px 8px; border-bottom: 1px solid var(--line); vertical-align: top; }
#hosts td { white-space: nowrap; } #hosts td:last-child { white-space: normal; min-width: 220px; }
#hosts th { cursor: pointer; user-select: none; white-space: nowrap; }
#hosts th.asc::after { content: " \25B2"; } #hosts th.desc::after { content: " \25BC"; }
.sev { display: inline-block; padding: 1px 8px; border-radius: 10px; font-size: 12px; font-weight: 600; }
.sev-high { background: #d03b3b; color: #ffffff; } .sev-medium { background: #ec835a; color: #0b0b0b; }
.sev-low { background: #fab219; color: #0b0b0b; } .sev-ok { background: #0ca30c; color: #ffffff; }
.sev-unknown { background: #8a8984; color: #ffffff; }
details { background: var(--card); border: 1px solid var(--line); border-radius: 6px; margin: 6px 0; padding: 6px 10px; }
summary { cursor: pointer; } .kv th { width: 260px; font-weight: 500; color: var(--muted); }
a { color: inherit; }
footer { margin-top: 28px; font-size: 12px; color: var(--muted); }
</style>
</head>
<body>
<header>
<h1>$title</h1>
<div class="muted">Generated $(& $enc $Metadata.GeneratedAt) by RebootAudit $(& $enc $Metadata.ModuleVersion). Thresholds: pending reboot $(& $enc $Metadata.PendingRebootDays) days, no real restart $(& $enc $Metadata.NoRealRestartDays) days, boot history $(& $enc $Metadata.HistoryDays) days.</div>
</header>
<section id="summary">
<h2>Summary</h2>
<div class="cards">
$($cards -join "`n")
</div>
</section>
<section id="host-table">
<h2>Hosts</h2>
<p class="muted">Effective uptime is the time since the last real (cold) boot or restart. &ge; means at least that long: no cold boot is left in the event log.</p>
<div class="scroll">
<table id="hosts">
<thead><tr>$header</tr></thead>
<tbody>
$($rows -join "`n")
</tbody>
</table>
</div>
</section>
<section id="host-details">
<h2>Host details</h2>
$($details -join "`n")
</section>
<footer>RebootAudit is read-only: it changed no settings and restarted nothing. For remediation guidance run Get-RebootRemediation.</footer>
<script>
(function () {
  var table = document.getElementById('hosts');
  var heads = table.tHead.rows[0].cells;
  for (var i = 0; i < heads.length; i++) {
    heads[i].addEventListener('click', (function (col) {
      return function () {
        var th = heads[col], asc = !th.classList.contains('asc');
        for (var j = 0; j < heads.length; j++) { heads[j].classList.remove('asc', 'desc'); }
        th.classList.add(asc ? 'asc' : 'desc');
        var body = table.tBodies[0], rows = Array.prototype.slice.call(body.rows);
        rows.sort(function (a, b) {
          if (!a.cells[col] || !b.cells[col]) { return 0; }
          var x = a.cells[col].getAttribute('data-v') || '', y = b.cells[col].getAttribute('data-v') || '';
          var nx = parseFloat(x), ny = parseFloat(y), r;
          if (x === '' || y === '') { r = x === y ? 0 : (x === '' ? 1 : -1); return r; }
          r = (!isNaN(nx) && !isNaN(ny) && isFinite(x) && isFinite(y)) ? nx - ny : x.localeCompare(y);
          return asc ? r : -r;
        });
        for (var k = 0; k < rows.length; k++) { body.appendChild(rows[k]); }
      };
    })(i));
  }
})();
</script>
</body>
</html>
"@
}

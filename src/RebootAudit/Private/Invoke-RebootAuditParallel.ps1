function Invoke-RebootAuditParallel {
    <#
    .SYNOPSIS
        Runs a script block once per input object in a runspace pool, with a per-item timeout.
    .DESCRIPTION
        At most -ThrottleLimit items run at once. Each item's clock starts when it starts running,
        not while it waits in the queue. An item that runs longer than -TimeoutSeconds is stopped
        (without blocking) and reported with TimedOut = $true.

        When -ModulePath is given, every runspace imports that module and the script block runs
        inside the module scope, so it can call private functions.

        Emits, in completion order, one object per input: InputObject, Output, ErrorMessage, TimedOut.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$InputObject,

        [Parameter(Mandatory)]
        [scriptblock]$ScriptBlock,

        [hashtable]$Parameters = @{},

        [ValidateRange(1, 1024)]
        [int]$ThrottleLimit = 16,

        [ValidateRange(1, 86400)]
        [int]$TimeoutSeconds = 300,

        [string]$ModulePath
    )

    if ($InputObject.Count -eq 0) { return }

    $runner = {
        param([string]$Code, [object]$Item, [hashtable]$Parameters, [string]$ModuleName)
        $block = [scriptblock]::Create($Code)
        $module = $null
        if ($ModuleName) { $module = Get-Module -Name $ModuleName }
        if ($module) { & $module $block -InputObject $Item @Parameters }
        else { & $block -InputObject $Item @Parameters }
    }.ToString()

    $sessionState = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $moduleName = $null
    if ($ModulePath) {
        [void]$sessionState.ImportPSModule([string[]]@($ModulePath))
        $moduleName = [System.IO.Path]::GetFileNameWithoutExtension($ModulePath)
    }
    $pool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1, $ThrottleLimit, $sessionState, $Host)
    $pool.Open()

    $queue = New-Object -TypeName System.Collections.Generic.Queue[object] -ArgumentList (, $InputObject)
    $running = New-Object -TypeName System.Collections.Generic.List[object]
    $abandoned = New-Object -TypeName System.Collections.Generic.List[object]
    $code = $ScriptBlock.ToString()

    try {
        while ($queue.Count -gt 0 -or $running.Count -gt 0) {
            while ($queue.Count -gt 0 -and $running.Count -lt $ThrottleLimit) {
                $item = $queue.Dequeue()
                $ps = [System.Management.Automation.PowerShell]::Create()
                $ps.RunspacePool = $pool
                [void]$ps.AddScript($runner).AddParameter('Code', $code).AddParameter('Item', $item).AddParameter('Parameters', $Parameters).AddParameter('ModuleName', $moduleName)
                $running.Add([pscustomobject]@{
                        Item       = $item
                        PowerShell = $ps
                        Handle     = $ps.BeginInvoke()
                        Started    = [datetime]::UtcNow
                    })
            }

            $progressed = $false
            foreach ($job in $running.ToArray()) {
                if ($job.Handle.IsCompleted) {
                    $output = @()
                    $errorMessage = $null
                    try {
                        $output = @($job.PowerShell.EndInvoke($job.Handle))
                    }
                    catch {
                        $exception = $_.Exception
                        while ($null -ne $exception.InnerException) { $exception = $exception.InnerException }
                        $errorMessage = $exception.Message
                    }
                    if (-not $errorMessage -and $output.Count -eq 0 -and $job.PowerShell.Streams.Error.Count -gt 0) {
                        $errorMessage = [string]$job.PowerShell.Streams.Error[0]
                    }
                    $job.PowerShell.Dispose()
                    [void]$running.Remove($job)
                    $progressed = $true
                    [pscustomobject]@{ InputObject = $job.Item; Output = $output; ErrorMessage = $errorMessage; TimedOut = $false }
                }
                elseif (([datetime]::UtcNow - $job.Started).TotalSeconds -ge $TimeoutSeconds) {
                    [void]$job.PowerShell.BeginStop($null, $null)
                    $abandoned.Add($job)
                    [void]$running.Remove($job)
                    $progressed = $true
                    [pscustomobject]@{ InputObject = $job.Item; Output = @(); ErrorMessage = "Timed out after $TimeoutSeconds seconds."; TimedOut = $true }
                }
            }
            if (-not $progressed) { Start-Sleep -Milliseconds 50 }
        }
    }
    finally {
        foreach ($job in $running) {
            [void]$job.PowerShell.BeginStop($null, $null)
            $abandoned.Add($job)
        }
        $stuck = $false
        foreach ($job in $abandoned) {
            if ($job.Handle.IsCompleted) { $job.PowerShell.Dispose() } else { $stuck = $true }
        }
        # Never block on a host that ignores the stop request; let the pool close in the background.
        if ($stuck) { [void]$pool.BeginClose($null, $null) } else { $pool.Dispose() }
    }
}

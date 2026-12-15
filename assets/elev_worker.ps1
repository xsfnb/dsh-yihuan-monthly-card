#requires -Version 5.1
<#
    elev_worker.ps1 - temporary High-integrity input worker for one queue.

    Start only with Start-Process -Verb RunAs after the user has been told why
    Windows will show UAC and has agreed to approve it. The worker has a hidden
    window, stays local, never reads/writes game files, and only executes job
    scripts placed in its own randomly named -BaseDir.

    Protocol (all files live directly in -BaseDir):
      elev_ready.txt      worker PID / elevation facts; absent until ready
      elev_job.ps1        Medium side writes a temp then atomically renames here
      elev_out.txt        captured stdout (UTF-8, no BOM)
      elev_done.txt       status=ok|error after the job has finished
      elev_stop.txt       create this file to ask the worker to exit
      elev_exited.txt     final marker written on graceful exit

    A job is a local .ps1 fragment executed after w32.ps1 is dot-sourced. It
    may call any w32.ps1 function. Emit strings (for example ConvertTo-Json
    -Compress) and do not call exit; managed exceptions are reported as a
    failed job and the worker keeps serving until stopped.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$BaseDir
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$queue = [IO.Path]::GetFullPath($BaseDir)
if (-not (Test-Path -LiteralPath $queue -PathType Container)) {
    throw "Queue directory does not exist: $queue"
}

$utf8 = New-Object System.Text.UTF8Encoding($false)
function Write-QueueText([string]$Name, [string]$Text) {
    [IO.File]::WriteAllText((Join-Path $queue $Name), $Text, $utf8)
}

$readyPath  = Join-Path $queue 'elev_ready.txt'
$jobPath    = Join-Path $queue 'elev_job.ps1'
$runPath    = Join-Path $queue 'elev_running.ps1'
$outPath    = Join-Path $queue 'elev_out.txt'
$donePath   = Join-Path $queue 'elev_done.txt'
$stopPath   = Join-Path $queue 'elev_stop.txt'
$exitedPath = Join-Path $queue 'elev_exited.txt'

try {
    . (Join-Path $PSScriptRoot 'w32.ps1')
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    $elevated = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $label = @($identity.Groups | Where-Object { $_.Value -like 'S-1-16-*' } | ForEach-Object { $_.Value }) -join ','
    $started = [DateTime]::UtcNow.ToString('o')
    Write-QueueText 'elev_ready.txt' ((
        'status=ready', "pid=$PID", "user=$($identity.Name)", "elevated=$elevated",
        "integrityLabels=$label", "startedUtc=$started"
    ) -join "`n")

    try {
        while (-not (Test-Path -LiteralPath $stopPath -PathType Leaf)) {
            if (Test-Path -LiteralPath $jobPath -PathType Leaf) {
                try {
                    [IO.File]::Move($jobPath, $runPath)
                } catch {
                    Start-Sleep -Milliseconds 80
                    continue
                }

                $ok = $true
                $chunks = New-Object System.Collections.Generic.List[string]
                try {
                    $ErrorActionPreference = 'Stop'
                    $returned = @(& $runPath 2>&1)
                    foreach ($item in $returned) {
                        if ($null -eq $item) { continue }
                        if ($item -is [string]) { $chunks.Add($item) }
                        elseif ($item -is [Management.Automation.ErrorRecord]) { $chunks.Add($item.ToString()) }
                        else { $chunks.Add(($item | Out-String -Width 4096).TrimEnd()) }
                    }
                } catch {
                    $ok = $false
                    $chunks.Add('EXCEPTION: ' + $_.Exception.Message)
                    if ($_.InvocationInfo -and $_.InvocationInfo.PositionMessage) {
                        $chunks.Add($_.InvocationInfo.PositionMessage)
                    }
                }
                $outputText = ($chunks.ToArray() -join [Environment]::NewLine)
                [IO.File]::WriteAllText($outPath, $outputText, $utf8)
                $status = if ($ok) { 'ok' } else { 'error' }
                $finished = [DateTime]::UtcNow.ToString('o')
                Write-QueueText 'elev_done.txt' ("status=$status`nfinishedUtc=$finished`n")
                Remove-Item -LiteralPath $runPath -Force -ErrorAction SilentlyContinue
            }
            Start-Sleep -Milliseconds 100
        }
    } finally {
        Write-QueueText 'elev_exited.txt' ("pid=$PID`nexitedUtc=$([DateTime]::UtcNow.ToString('o'))`n")
    }
} catch {
    try { Write-QueueText 'elev_error.txt' ("$($_.Exception.Message)`n$($_.InvocationInfo.PositionMessage)") } catch { }
    throw
}

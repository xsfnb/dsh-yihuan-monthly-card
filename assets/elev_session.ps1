#requires -Version 5.1
<#
    elev_session.ps1 - Medium-integrity side of the temporary input queue.

    Examples:
      # In a disposable PowerShell process; Windows shows UAC once. Tell the
      # user why first and continue only after they approve it.
      & .\elev_session.ps1 start -QueueDir $q -TimeoutSec 45

      # Execute a job with w32.ps1 functions already dot-sourced.
      & .\elev_session.ps1 send -QueueDir $q -JobText 'Get-YhForeground | ConvertTo-Json -Compress' -TimeoutSec 15
      & .\elev_session.ps1 send -QueueDir $q -JobFile .\capture-job.ps1 -TimeoutSec 15

      & .\elev_session.ps1 status -QueueDir $q
      & .\elev_session.ps1 stop -QueueDir $q -Cleanup

    QueueDir names must start with yihuan-elev- and live under the current
    user's temp directory. Stop deletes the queue only after the elevated
    process has written elev_exited.txt. Nothing here bypasses UAC.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('start', 'send', 'status', 'stop', 'cleanup')]
    [string]$Action,

    [Parameter(Mandatory = $true)]
    [string]$QueueDir,

    [string]$JobFile,
    [string]$JobText,
    [ValidateRange(1, 3600)]
    [int]$TimeoutSec = 30,
    [switch]$Cleanup
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$utf8Bom = New-Object System.Text.UTF8Encoding($true)

function Get-SafeQueuePath([string]$InputPath) {
    $full = [IO.Path]::GetFullPath($InputPath).TrimEnd('\', '/')
    $leaf = Split-Path -Leaf $full
    if ($leaf -notmatch '^yihuan-elev-[a-zA-Z0-9-]+$') {
        throw "Queue leaf must start with 'yihuan-elev-' followed only by letters, digits, or hyphens."
    }
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/')
    if (-not $full.StartsWith($tempRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "QueueDir must be inside the current user's temp directory ($tempRoot)."
    }
    if (Test-Path -LiteralPath $full -PathType Leaf) { throw "QueueDir is a file: $full" }
    return $full
}

function Read-KeyValues([string]$Path) {
    $map = @{}
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $map }
    foreach ($line in @([IO.File]::ReadAllLines($Path, [Text.Encoding]::UTF8))) {
        $at = $line.IndexOf('=')
        if ($at -gt 0) { $map[$line.Substring(0, $at)] = $line.Substring($at + 1) }
    }
    return $map
}

function Write-Json($Value) {
    $Value | ConvertTo-Json -Compress -Depth 5
}

try {
    $queue = Get-SafeQueuePath $QueueDir
    $readyPath = Join-Path $queue 'elev_ready.txt'
    $jobPath = Join-Path $queue 'elev_job.ps1'
    $runPath = Join-Path $queue 'elev_running.ps1'
    $outPath = Join-Path $queue 'elev_out.txt'
    $donePath = Join-Path $queue 'elev_done.txt'
    $stopPath = Join-Path $queue 'elev_stop.txt'
    $exitedPath = Join-Path $queue 'elev_exited.txt'
    $errorPath = Join-Path $queue 'elev_error.txt'

    switch ($Action) {
        'start' {
            if (-not (Test-Path -LiteralPath $queue -PathType Container)) {
                [void](New-Item -ItemType Directory -Path $queue -Force)
            }
            if (Test-Path -LiteralPath $readyPath -PathType Leaf) {
                throw "This queue already has a ready marker. Reuse it or stop and clean it first."
            }
            foreach ($stale in @($exitedPath, $errorPath, $donePath, $outPath, $runPath, $jobPath, $stopPath)) {
                if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force }
            }
            $worker = Join-Path $PSScriptRoot 'elev_worker.ps1'
            if (-not (Test-Path -LiteralPath $worker -PathType Leaf)) { throw "Missing worker: $worker" }
            $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $arguments = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' +
                $worker + '" -BaseDir "' + $queue + '"'
            try {
                $launched = Start-Process -FilePath $psExe -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru
            } catch {
                throw "The elevated launch was not approved or failed: $($_.Exception.Message)"
            }
            $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSec)
            while ([DateTime]::UtcNow -lt $deadline) {
                if (Test-Path -LiteralPath $errorPath -PathType Leaf) {
                    throw "Worker startup error: $([IO.File]::ReadAllText($errorPath, [Text.Encoding]::UTF8))"
                }
                if (Test-Path -LiteralPath $readyPath -PathType Leaf) {
                    $r = Read-KeyValues $readyPath
                    Write-Json ([ordered]@{ status = 'ready'; pid = [int]$r['pid']; elevated = $r['elevated']; integrity = $r['integrityLabels']; queueDir = $queue })
                    exit 0
                }
                Start-Sleep -Milliseconds 150
            }
            throw "No elev_ready.txt within $TimeoutSec seconds. Check UAC, then stop and clean this queue."
        }

        'send' {
            if (-not (Test-Path -LiteralPath $readyPath -PathType Leaf)) { throw 'Worker is not ready for this queue.' }
            if (Test-Path -LiteralPath $exitedPath -PathType Leaf) { throw 'Worker has exited; start a new session.' }
            if ((Test-Path -LiteralPath $runPath -PathType Leaf) -or (Test-Path -LiteralPath $jobPath -PathType Leaf)) {
                throw 'A job is already pending or running in this queue.'
            }
            if ($PSBoundParameters.ContainsKey('JobFile') -eq $PSBoundParameters.ContainsKey('JobText')) {
                throw 'Pass exactly one of -JobFile or -JobText.'
            }
            $text = if ($PSBoundParameters.ContainsKey('JobText')) {
                [string]$JobText
            } else {
                $source = (Resolve-Path -LiteralPath $JobFile -ErrorAction Stop).Path
                [IO.File]::ReadAllText($source, [Text.Encoding]::UTF8)
            }
            if ([string]::IsNullOrWhiteSpace($text)) { throw 'The job script is empty.' }
            foreach ($stale in @($donePath, $outPath, $errorPath, $runPath)) {
                if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force }
            }
            $stage = Join-Path $queue ('submit-' + [Guid]::NewGuid().ToString('N') + '.tmp')
            [IO.File]::WriteAllText($stage, $text, $utf8Bom)
            [IO.File]::Move($stage, $jobPath)
            $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSec)
            while ([DateTime]::UtcNow -lt $deadline) {
                if (Test-Path -LiteralPath $donePath -PathType Leaf) {
                    $done = Read-KeyValues $donePath
                    $output = if (Test-Path -LiteralPath $outPath -PathType Leaf) {
                        [IO.File]::ReadAllText($outPath, [Text.Encoding]::UTF8)
                    } else { '' }
                    if ($done['status'] -eq 'ok') {
                        if ($output.Length -gt 0) { Write-Output $output }
                        exit 0
                    }
                    throw "Elevated job failed: $output"
                }
                if (Test-Path -LiteralPath $exitedPath -PathType Leaf) { throw 'Worker exited while waiting for the job result.' }
                Start-Sleep -Milliseconds 90
            }
            throw "Job did not finish within $TimeoutSec seconds."
        }

        'status' {
            $r = Read-KeyValues $readyPath
            $d = Read-KeyValues $donePath
            $e = Read-KeyValues $exitedPath
            $alive = $false
            if ($r.ContainsKey('pid')) { $alive = $null -ne (Get-Process -Id ([int]$r['pid']) -ErrorAction SilentlyContinue) }
            Write-Json ([ordered]@{
                queueDir = $queue; exists = (Test-Path -LiteralPath $queue -PathType Container)
                ready = ($r['status'] -eq 'ready'); elevated = $r['elevated']; integrity = $r['integrityLabels']; pid = $r['pid']; alive = $alive
                jobPending = (Test-Path -LiteralPath $jobPath -PathType Leaf); jobRunning = (Test-Path -LiteralPath $runPath -PathType Leaf)
                doneStatus = $d['status']; exited = ($e.ContainsKey('pid')); stoppedUtc = $e['exitedUtc']
            })
            exit 0
        }

        'stop' {
            if (-not (Test-Path -LiteralPath $exitedPath -PathType Leaf)) {
                if (Test-Path -LiteralPath $readyPath -PathType Leaf) {
                    [IO.File]::WriteAllText($stopPath, "stop`n", $utf8NoBom)
                    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSec)
                    while ([DateTime]::UtcNow -lt $deadline) {
                        if (Test-Path -LiteralPath $exitedPath -PathType Leaf) { break }
                        Start-Sleep -Milliseconds 120
                    }
                    if (-not (Test-Path -LiteralPath $exitedPath -PathType Leaf)) {
                        throw "Worker did not acknowledge stop within $TimeoutSec seconds."
                    }
                }
            }
            if ($Cleanup -and (Test-Path -LiteralPath $queue -PathType Container)) {
                if ((Test-Path -LiteralPath $readyPath -PathType Leaf) -and -not (Test-Path -LiteralPath $exitedPath -PathType Leaf)) {
                    throw 'Refusing cleanup: worker has not exited.'
                }
                Remove-Item -LiteralPath $queue -Recurse -Force
                Write-Json ([ordered]@{ status = 'stopped-and-cleaned'; queueDir = $queue })
            } else {
                Write-Json ([ordered]@{ status = 'stopped'; queueDir = $queue; exited = (Test-Path -LiteralPath $exitedPath -PathType Leaf) })
            }
            exit 0
        }

        'cleanup' {
            if ((Test-Path -LiteralPath $readyPath -PathType Leaf) -and -not (Test-Path -LiteralPath $exitedPath -PathType Leaf)) {
                throw 'Refusing cleanup: the worker for this queue has not exited.'
            }
            if (Test-Path -LiteralPath $queue -PathType Container) {
                Remove-Item -LiteralPath $queue -Recurse -Force
            }
            Write-Json ([ordered]@{ status = 'cleaned'; queueDir = $queue })
            exit 0
        }
    }
} catch {
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
    exit 1
}

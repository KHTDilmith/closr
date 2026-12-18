<#
.SYNOPSIS
    Scenario S1: Cold start to interactive (time + RAM at +0s, +10s, +60s).
#>

param(
    [int]$Runs = 5,
    [switch]$Quick = $false
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"
Ensure-Binaries

$runDuration = if ($Quick) { 15 } else { 65 }
$runCount = if ($Quick) { 2 } else { $Runs }

Write-Host "================================================================"
Write-Host "SCENARIO S1: Cold Start to Interactive ($runCount runs)"
Write-Host "================================================================"

$results = @()

for ($r = 1; $r -le $runCount; $r++) {
    Write-Host "`n--- Run $r of $runCount ---"
    Stop-BesideProcessTree

    $swLaunch = [System.Diagnostics.Stopwatch]::StartNew()
    $proc = Start-BesideApp
    $targetPid = $proc.Id

    # Measure time to main window handle creation (interactive)
    $interactiveTimeMs = 0
    while ($swLaunch.ElapsedMilliseconds -lt 15000) {
        $p = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
        if ($p -and $p.MainWindowHandle -ne [IntPtr]::Zero) {
            $interactiveTimeMs = $swLaunch.ElapsedMilliseconds
            break
        }
        Start-Sleep -Milliseconds 20
    }
    if ($interactiveTimeMs -eq 0) { $interactiveTimeMs = $swLaunch.ElapsedMilliseconds }

    Write-Host "Interactive Window Visible in: ${interactiveTimeMs} ms"

    $csvOut = "$ResultsDir\s1_startup_run${r}_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    $summary = & $SamplerScript -ProcessId $targetPid -DurationSeconds $runDuration -IntervalMs 1000 -OutputFile $csvOut

    # Read specific snapshots at +0s, +10s, +60s
    $csvData = Import-Csv $csvOut
    $snap0  = $csvData | Where-Object { [double]$_.ElapsedSeconds -ge 0 } | Select-Object -First 1
    $snap10 = $csvData | Where-Object { [double]$_.ElapsedSeconds -ge 10 } | Select-Object -First 1
    $snap60 = $csvData | Where-Object { [double]$_.ElapsedSeconds -ge 59 } | Select-Object -First 1

    $results += [PSCustomObject]@{
        Run               = $r
        InteractiveTimeMs = $interactiveTimeMs
        PwsAt0sMB         = if ($snap0) { [double]$snap0.PrivateWorkingSetMB } else { 0.0 }
        PwsAt10sMB        = if ($snap10) { [double]$snap10.PrivateWorkingSetMB } else { 0.0 }
        PwsAt60sMB        = if ($snap60) { [double]$snap60.PrivateWorkingSetMB } else { 0.0 }
        PbAt60sMB         = if ($snap60) { [double]$snap60.PrivateBytesMB } else { 0.0 }
        CpuSettledPct     = $summary.CpuTotalMedianPct
        ThreadsAt60s      = if ($snap60) { [int]$snap60.ThreadCount } else { 0 }
        HandlesAt60s      = if ($snap60) { [int]$snap60.HandleCount } else { 0 }
    }

    Stop-BesideProcessTree -RootPid $targetPid
    Start-Sleep -Seconds 2
}

# Aggregate results
$launchTimes = [double[]]($results | ForEach-Object { [double]$_.InteractiveTimeMs })
$pws0Arr     = [double[]]($results | ForEach-Object { [double]$_.PwsAt0sMB })
$pws10Arr    = [double[]]($results | ForEach-Object { [double]$_.PwsAt10sMB })
$pws60Arr    = [double[]]($results | ForEach-Object { [double]$_.PwsAt60sMB })
$pb60Arr     = [double[]]($results | ForEach-Object { [double]$_.PbAt60sMB })

$finalSummary = [PSCustomObject]@{
    Scenario          = "S1_ColdStart"
    Runs              = $results.Count
    InteractiveMs_Med = Get-MedianVal $launchTimes
    InteractiveMs_Min = ($launchTimes | Measure-Object -Min).Minimum
    InteractiveMs_Max = ($launchTimes | Measure-Object -Max).Maximum
    Pws0sMB_Med       = Get-MedianVal $pws0Arr
    Pws10sMB_Med      = Get-MedianVal $pws10Arr
    Pws60sMB_Med      = Get-MedianVal $pws60Arr
    Pws60sMB_Min      = ($pws60Arr | Measure-Object -Min).Minimum
    Pws60sMB_Max      = ($pws60Arr | Measure-Object -Max).Maximum
    Pb60sMB_Med       = Get-MedianVal $pb60Arr
    Threads_Med       = Get-MedianVal ($results | ForEach-Object { $_.ThreadsAt60s })
    Handles_Med       = Get-MedianVal ($results | ForEach-Object { $_.HandlesAt60s })
}

Write-Host "`n=== S1 FINAL MEDIAN RESULTS ==="
$finalSummary | Format-List
return $finalSummary

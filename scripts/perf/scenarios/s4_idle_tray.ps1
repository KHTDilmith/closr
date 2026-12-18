<#
.SYNOPSIS
    Scenario S4: Idle, minimized in system tray (Windows), 10 min.
#>

param(
    [int]$DurationSeconds = 600,
    [int]$Runs = 5,
    [switch]$Quick = $false
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"
Ensure-Binaries

$duration = if ($Quick) { 30 } else { $DurationSeconds }
$runCount = if ($Quick) { 2 } else { $Runs }

Write-Host "================================================================"
Write-Host "SCENARIO S4: Idle Minimized in Tray (${duration}s, $runCount runs)"
Write-Host "================================================================"

$results = @()

for ($r = 1; $r -le $runCount; $r++) {
    Write-Host "`n--- Run $r of $runCount ---"
    Stop-BesideProcessTree

    $proc = Start-BesideApp -Minimized
    $targetPid = $proc.Id

    Write-Host "Waiting 10s for hidden initialization..."
    Start-Sleep -Seconds 10

    $csvOut = "$ResultsDir\s4_idle_tray_run${r}_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    $summary = & $SamplerScript -ProcessId $targetPid -DurationSeconds $duration -IntervalMs 1000 -OutputFile $csvOut

    $results += $summary

    Stop-BesideProcessTree -RootPid $targetPid
    Start-Sleep -Seconds 2
}

$pwsArr = [double[]]($results | ForEach-Object { [double]$_.PwsMedianMB })
$pbArr  = [double[]]($results | ForEach-Object { [double]$_.PbMedianMB })
$cpuArr = [double[]]($results | ForEach-Object { [double]$_.CpuTotalMedianPct })
$cpuAvg = [double[]]($results | ForEach-Object { [double]$_.CpuTotalAvgPct })
$thrArr = [double[]]($results | ForEach-Object { $_.ThreadCountMedian })
$hndArr = [double[]]($results | ForEach-Object { $_.HandleCountMedian })

$finalSummary = [PSCustomObject]@{
    Scenario       = "S4_IdleMinimizedTray"
    Runs           = $results.Count
    DurationSec    = $duration
    PwsMedianMB    = Get-MedianVal $pwsArr
    PwsMinMB       = ($pwsArr | Measure-Object -Min).Minimum
    PwsMaxMB       = ($pwsArr | Measure-Object -Max).Maximum
    PbMedianMB     = Get-MedianVal $pbArr
    PbMinMB        = ($pbArr | Measure-Object -Min).Minimum
    PbMaxMB        = ($pbArr | Measure-Object -Max).Maximum
    CpuMedianPct   = Get-MedianVal $cpuArr
    CpuAvgPct      = Get-MedianVal $cpuAvg
    CpuMinPct      = ($cpuArr | Measure-Object -Min).Minimum
    CpuMaxPct      = ($cpuArr | Measure-Object -Max).Maximum
    ThreadMedian   = Get-MedianVal $thrArr
    HandleMedian   = Get-MedianVal $hndArr
}

Write-Host "`n=== S4 FINAL MEDIAN RESULTS ==="
$finalSummary | Format-List
return $finalSummary

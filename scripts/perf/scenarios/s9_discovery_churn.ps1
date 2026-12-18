<#
.SYNOPSIS
    Scenario S9: Discovery churn: peers joining/leaving repeatedly for 10 min.
#>

param(
    [int]$DurationSeconds = 600,
    [int]$Runs = 3,
    [switch]$Quick = $false
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"
Ensure-Binaries

$duration = if ($Quick) { 30 } else { $DurationSeconds }
$runCount = if ($Quick) { 1 } else { $Runs }

Write-Host "================================================================"
Write-Host "SCENARIO S9: Discovery Churn (${duration}s, $runCount runs)"
Write-Host "================================================================"

$results = @()

for ($r = 1; $r -le $runCount; $r++) {
    Write-Host "`n--- Run $r of $runCount ---"
    Stop-BesideProcessTree

    $proc = Start-BesideApp
    $targetPid = $proc.Id

    # Background churn generator process
    $churnCmd = "param(`$Cli, `$DurationSec) `$sw = [System.Diagnostics.Stopwatch]::StartNew(); `$cycle = 0; while (`$sw.Elapsed.TotalSeconds -lt `$DurationSec) { `$cycle++; `$c = `"`$env:TEMP\beside_churn_`$cycle`"; New-Item -ItemType Directory -Path `$c -Force | Out-Null; `$port = 4550 + (`$cycle % 10); `$p = Start-Process -FilePath `$Cli -ArgumentList 'listen', '--config-dir', `$c, '--port', `"`$port`", '--pair', '--insecure-test-auto-confirm' -PassThru -WindowStyle Hidden; Start-Sleep -Seconds 5; if (`$p -and -not `$p.HasExited) { Stop-Process -Id `$p.Id -Force -ErrorAction SilentlyContinue }; Remove-Item -Path `$c -Recurse -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 3 }"
    $churnProc = Start-Process -FilePath "powershell.exe" -ArgumentList "-ExecutionPolicy", "Bypass", "-Command", $churnCmd, "-Cli", "`"$BesideCli`"", "-DurationSec", "$duration" -PassThru -WindowStyle Hidden

    $csvOut = "$ResultsDir\s9_churn_run${r}_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    $summary = & $SamplerScript -ProcessId $targetPid -DurationSeconds $duration -IntervalMs 1000 -OutputFile $csvOut

    if ($churnProc -and -not $churnProc.HasExited) {
        Stop-Process -Id $churnProc.Id -Force -ErrorAction SilentlyContinue
    }

    $results += $summary

    Stop-BesideProcessTree -RootPid $targetPid
    Start-Sleep -Seconds 2
}

$pwsArr = [double[]]($results | ForEach-Object { [double]$_.PwsMedianMB })
$pwsMax = [double[]]($results | ForEach-Object { [double]$_.PwsMaxMB })
$cpuArr = [double[]]($results | ForEach-Object { [double]$_.CpuTotalMedianPct })
$cpuAvg = [double[]]($results | ForEach-Object { [double]$_.CpuTotalAvgPct })

$finalSummary = [PSCustomObject]@{
    Scenario       = "S9_DiscoveryChurn"
    Runs           = $results.Count
    DurationSec    = $duration
    PwsMedianMB    = Get-MedianVal $pwsArr
    PwsMaxMB       = ($pwsMax | Measure-Object -Max).Maximum
    CpuMedianPct   = Get-MedianVal $cpuArr
    CpuAvgPct      = Get-MedianVal $cpuAvg
}

Write-Host "`n=== S9 FINAL MEDIAN RESULTS ==="
$finalSummary | Format-List
return $finalSummary

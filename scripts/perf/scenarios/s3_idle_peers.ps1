<#
.SYNOPSIS
    Scenario S3: Idle, window visible, peers discovered, no activity, 10 min.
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
Write-Host "SCENARIO S3: Idle Visible Window, Discovered Peer (${duration}s, $runCount runs)"
Write-Host "================================================================"

$results = @()

for ($r = 1; $r -le $runCount; $r++) {
    Write-Host "`n--- Run $r of $runCount ---"
    Stop-BesideProcessTree

    $peerConfig = New-IsolatedConfigDir "beside_peer"
    $peerPort = 4455

    # Start peer listener that advertises mDNS on LAN
    $peerOut = "$env:TEMP\beside_peer_${r}.log"
    $peerErr = "$env:TEMP\beside_peer_err_${r}.log"
    $peerProc = Start-Process -FilePath $BesideCli -ArgumentList "listen", "--config-dir", $peerConfig, "--port", "$peerPort", "--pair", "--insecure-test-auto-confirm" -PassThru -WindowStyle Hidden -RedirectStandardOutput $peerOut -RedirectStandardError $peerErr
    Start-Sleep -Seconds 2

    $proc = Start-BesideApp
    $targetPid = $proc.Id

    # Warm-up and let discovery resolve the peer
    Write-Host "Waiting 10s for peer discovery and warm-up..."
    Start-Sleep -Seconds 10

    $csvOut = "$ResultsDir\s3_idle_peers_run${r}_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    $summary = & $SamplerScript -ProcessId $targetPid -DurationSeconds $duration -IntervalMs 1000 -OutputFile $csvOut

    $results += $summary

    Stop-BesideProcessTree -RootPid $targetPid
    if ($peerProc -and -not $peerProc.HasExited) {
        Stop-Process -Id $peerProc.Id -Force -ErrorAction SilentlyContinue
    }
    Remove-ConfigDir $peerConfig
    Start-Sleep -Seconds 2
}

$pwsArr = [double[]]($results | ForEach-Object { [double]$_.PwsMedianMB })
$pbArr  = [double[]]($results | ForEach-Object { [double]$_.PbMedianMB })
$cpuArr = [double[]]($results | ForEach-Object { [double]$_.CpuTotalMedianPct })
$cpuAvg = [double[]]($results | ForEach-Object { [double]$_.CpuTotalAvgPct })
$thrArr = [double[]]($results | ForEach-Object { $_.ThreadCountMedian })
$hndArr = [double[]]($results | ForEach-Object { $_.HandleCountMedian })

$finalSummary = [PSCustomObject]@{
    Scenario       = "S3_IdlePeersDiscovered"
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

Write-Host "`n=== S3 FINAL MEDIAN RESULTS ==="
$finalSummary | Format-List
return $finalSummary

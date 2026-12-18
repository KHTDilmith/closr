<#
.SYNOPSIS
    Scenario S8: Concurrent transfers to multiple peers.
#>

param(
    [int]$PeerCount = 2,
    [int64]$FileSizeBytes = 52428800, # 50 MB per peer
    [int]$Runs = 5,
    [switch]$Quick = $false
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"
Ensure-Binaries

$size = if ($Quick) { 10485760 } else { $FileSizeBytes } # 10 MB in quick
$runCount = if ($Quick) { 2 } else { $Runs }

Write-Host "================================================================"
Write-Host "SCENARIO S8: Concurrent Transfers to $PeerCount Peers ($runCount runs)"
Write-Host "================================================================"

$workDir = New-IsolatedConfigDir "beside_s8_payload"
$payloadPath = "$workDir\payload_concurrent.dat"
New-DeterministicFile -FilePath $payloadPath -SizeBytes $size

$results = @()

for ($r = 1; $r -le $runCount; $r++) {
    Write-Host "`n--- Run $r of $runCount ---"
    Stop-BesideProcessTree

    $guiProc = Start-BesideApp
    $targetPid = $guiProc.Id
    Start-Sleep -Seconds 3

    $txConfigs = @()
    for ($p = 0; $p -lt $PeerCount; $p++) {
        $c = New-IsolatedConfigDir "beside_s8_tx_$p"
        $txConfigs += $c
        Setup-MutualTrustWithCli $c | Out-Null
    }

    $endpoint = Get-GuiAppEndpoint -TimeoutSec 3
    if (-not $endpoint) {
        Write-Warning "Failed to discover Beside GUI; defaulting to 127.0.0.1:4242"
        $endpoint = "127.0.0.1:4242"
    }

    $pBefore = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
    $pwsBaseline = if ($pBefore) { [math]::Round($pBefore.WorkingSet64 / 1MB, 2) } else { 0.0 }

    # Monitor sampler on real Beside GUI process tree
    $csvOut = "$ResultsDir\s8_concurrent_run${r}_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    $samplerProc = Start-Process -FilePath "powershell.exe" -ArgumentList "-ExecutionPolicy", "Bypass", "-File", "`"$SamplerScript`"", "-ProcessId", "$targetPid", "-DurationSeconds", "180", "-IntervalMs", "500", "-OutputFile", "`"$csvOut`"" -PassThru -WindowStyle Hidden

    # Launch concurrent sends to Beside GUI
    Write-Host "Launching concurrent send processes from $PeerCount peers to Beside GUI ($endpoint)..."
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    $sendProcs = @()
    for ($p = 0; $p -lt $PeerCount; $p++) {
        $c = $txConfigs[$p]
        $sp = Start-Process -FilePath $BesideCli -ArgumentList "send-file", $endpoint, "`"$payloadPath`"", "--config-dir", "`"$c`"" -PassThru -WindowStyle Hidden
        $sendProcs += $sp
    }

    $sendProcs | Wait-Process
    $sw.Stop()
    $durationSec = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    $totalMb = ($size * $PeerCount) / 1MB
    $throughputMBs = [math]::Round($totalMb / [math]::Max($durationSec, 0.01), 2)
    Write-Host "Concurrent transfer completed in ${durationSec}s (${throughputMBs} MB/s total)"

    # Stop sampler
    if ($samplerProc -and -not $samplerProc.HasExited) {
        Stop-Process -Id $samplerProc.Id -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 500

    $pAfter = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
    $pwsSettle = if ($pAfter) { [math]::Round($pAfter.WorkingSet64 / 1MB, 2) } else { 0.0 }

    # Cleanup received test files
    $rxDownloads = "$env:USERPROFILE\Downloads\Beside"
    Get-ChildItem -Path $rxDownloads -Filter "*payload_concurrent*" | Remove-Item -Force -ErrorAction SilentlyContinue

    $csvData = if (Test-Path $csvOut) { Import-Csv $csvOut -ErrorAction SilentlyContinue } else { @() }
    $pwsArr = [double[]]($csvData | ForEach-Object { [double]$_.PrivateWorkingSetMB })
    $cpuArr = [double[]]($csvData | ForEach-Object { [double]$_.CpuPercentTotal })

    $pwsPeak = if ($pwsArr.Count -gt 0) { ($pwsArr | Measure-Object -Max).Maximum } else { $pwsSettle }

    $results += [PSCustomObject]@{
        Run           = $r
        PeerCount     = $PeerCount
        DurationSec   = $durationSec
        ThroughputMBs = $throughputMBs
        PwsBaselineMB = $pwsBaseline
        PwsPeakMB     = $pwsPeak
        PwsSettleMB   = $pwsSettle
        PwsDeltaMB    = [math]::Round($pwsPeak - $pwsBaseline, 2)
        CpuPeakPct    = if ($cpuArr.Count -gt 0) { ($cpuArr | Measure-Object -Max).Maximum } else { 0.0 }
    }

    Stop-BesideProcessTree -RootPid $targetPid
    foreach ($c in $txConfigs) { Remove-ConfigDir $c }
    Start-Sleep -Seconds 2
}

Remove-ConfigDir $workDir

$tpArr  = [double[]]($results | ForEach-Object { [double]$_.ThroughputMBs })
$durArr = [double[]]($results | ForEach-Object { [double]$_.DurationSec })

$finalSummary = [PSCustomObject]@{
    Scenario          = "S8_ConcurrentTransfers"
    Runs              = $results.Count
    PeerCount         = $PeerCount
    ThroughputMBs_Med = Get-MedianVal $tpArr
    DurationSec_Med   = Get-MedianVal $durArr
}

Write-Host "`n=== S8 FINAL MEDIAN RESULTS ==="
$finalSummary | Format-List
return $finalSummary

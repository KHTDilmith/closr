<#
.SYNOPSIS
    Scenario S7: Many small files (5,000 files / 200 MB) send and receive.
#>

param(
    [int]$FileCount = 5000,
    [int64]$TotalSizeBytes = 209715200, # 200 MB
    [int]$Runs = 5,
    [switch]$Quick = $false
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"
Ensure-Binaries

$count = if ($Quick) { 500 } else { $FileCount }
$totalSize = if ($Quick) { 20971520 } else { $TotalSizeBytes } # 20 MB in quick mode
$runCount = if ($Quick) { 2 } else { $Runs }

Write-Host "================================================================"
Write-Host "SCENARIO S7: Many Small Files ($count files, $([math]::Round($totalSize/1MB, 2)) MB, $runCount runs)"
Write-Host "================================================================"

$workDir = New-IsolatedConfigDir "beside_s7_payload"
$batchDir = "$workDir\batch_payload"
New-SmallFilesBatch -TargetDir $batchDir -FileCount $count -TotalSizeBytes $totalSize

$results = @()

for ($r = 1; $r -le $runCount; $r++) {
    Write-Host "`n--- Run $r of $runCount ---"
    Stop-BesideProcessTree

    $txConfig = New-IsolatedConfigDir "beside_s7_tx"
    $rxDownloads = "$env:USERPROFILE\Downloads\Beside"
    if (-not (Test-Path $rxDownloads)) {
        New-Item -ItemType Directory -Path $rxDownloads -Force | Out-Null
    }

    # Start Beside GUI application
    $guiProc = Start-BesideApp
    $targetPid = $guiProc.Id
    Start-Sleep -Seconds 3

    # Configure mutual trust with CLI sender
    Setup-MutualTrustWithCli $txConfig | Out-Null

    # Discover Beside GUI endpoint
    $endpoint = Get-GuiAppEndpoint -TimeoutSec 3
    if (-not $endpoint) {
        Write-Warning "Failed to discover Beside GUI endpoint; defaulting to 127.0.0.1:4242"
        $endpoint = "127.0.0.1:4242"
    }

    $pBefore = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
    $pwsBaseline = if ($pBefore) { [math]::Round($pBefore.WorkingSet64 / 1MB, 2) } else { 0.0 }

    # Monitor sampler on real Beside GUI process tree
    $csvOut = "$ResultsDir\s7_many_files_run${r}_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    $samplerProc = Start-Process -FilePath "powershell.exe" -ArgumentList "-ExecutionPolicy", "Bypass", "-File", "`"$SamplerScript`"", "-ProcessId", "$targetPid", "-DurationSeconds", "300", "-IntervalMs", "500", "-OutputFile", "`"$csvOut`"" -PassThru -WindowStyle Hidden

    # Send directory to Beside GUI
    Write-Host "Transferring directory of $count files to Beside GUI ($endpoint)..."
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $txRes = & $BesideCli send-file $endpoint $batchDir --config-dir $txConfig 2>&1
    $sw.Stop()

    $durationSec = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    $throughputMBs = [math]::Round(($totalSize / 1MB) / [math]::Max($durationSec, 0.01), 2)
    $filesPerSec = [math]::Round($count / [math]::Max($durationSec, 0.01), 2)
    Write-Host "Batch transfer completed in ${durationSec}s (${throughputMBs} MB/s, $filesPerSec files/s)"

    Start-Sleep -Seconds 2

    # Stop sampler
    if ($samplerProc -and -not $samplerProc.HasExited) {
        Stop-Process -Id $samplerProc.Id -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 500

    $pAfter = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
    $pwsSettle = if ($pAfter) { [math]::Round($pAfter.WorkingSet64 / 1MB, 2) } else { 0.0 }

    # Count received files in download directory
    $receivedFiles = Get-ChildItem -Path $rxDownloads -Recurse -File | Where-Object { $_.DirectoryName -match "batch_payload" }
    $countMatches = ($receivedFiles.Count -ge $count)
    Write-Host "Verification: $($receivedFiles.Count) / $count files received ($(if ($countMatches) { 'PASS' } else { 'FAIL' }))"

    # Cleanup received test directory
    Get-ChildItem -Path $rxDownloads -Directory | Where-Object { $_.Name -match "batch_payload" } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

    $csvData = Import-Csv $csvOut -ErrorAction SilentlyContinue
    $pwsArr = [double[]]($csvData | ForEach-Object { [double]$_.PrivateWorkingSetMB })
    $cpuArr = [double[]]($csvData | ForEach-Object { [double]$_.CpuPercentTotal })

    $pwsPeak = if ($pwsArr.Count -gt 0) { ($pwsArr | Measure-Object -Max).Maximum } else { $pwsSettle }

    $results += [PSCustomObject]@{
        Run            = $r
        DurationSec    = $durationSec
        ThroughputMBs  = $throughputMBs
        FilesPerSec    = $filesPerSec
        PwsBaselineMB  = $pwsBaseline
        PwsPeakMB      = $pwsPeak
        PwsSettleMB    = $pwsSettle
        PwsDeltaMB     = [math]::Round($pwsPeak - $pwsBaseline, 2)
        CpuPeakPct     = if ($cpuArr.Count -gt 0) { ($cpuArr | Measure-Object -Max).Maximum } else { 0.0 }
        CountMatches   = $countMatches
    }

    Stop-BesideProcessTree -RootPid $targetPid
    Remove-ConfigDir $txConfig
    Start-Sleep -Seconds 2
}

Remove-ConfigDir $workDir

$tpArr    = [double[]]($results | ForEach-Object { [double]$_.ThroughputMBs })
$fpsArr   = [double[]]($results | ForEach-Object { [double]$_.FilesPerSec })
$durArr   = [double[]]($results | ForEach-Object { [double]$_.DurationSec })
$peakArr  = [double[]]($results | ForEach-Object { $_.PwsPeakMB })
$settleArr= [double[]]($results | ForEach-Object { $_.PwsSettleMB })

$finalSummary = [PSCustomObject]@{
    Scenario          = "S7_ManySmallFiles"
    Runs              = $results.Count
    FileCount         = $count
    TotalSizeBytes    = $totalSize
    ThroughputMBs_Med = Get-MedianVal $tpArr
    ThroughputMBs_Min = ($tpArr | Measure-Object -Min).Minimum
    ThroughputMBs_Max = ($tpArr | Measure-Object -Max).Maximum
    FilesPerSec_Med   = Get-MedianVal $fpsArr
    DurationSec_Med   = Get-MedianVal $durArr
    PwsPeakMB_Med     = Get-MedianVal $peakArr
    PwsSettleMB_Med   = Get-MedianVal $settleArr
    AllCountsMatched  = -not ($results | Where-Object { -not $_.CountMatches })
}

Write-Host "`n=== S7 FINAL MEDIAN RESULTS ==="
$finalSummary | Format-List
return $finalSummary

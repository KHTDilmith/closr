<#
.SYNOPSIS
    Scenario S6: Large single file transfer (1 GB) send and receive, both directions.
#>

param(
    [int64]$FileSizeBytes = 1073741824, # 1 GB
    [int]$Runs = 5,
    [switch]$Quick = $false
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"
Ensure-Binaries

$payloadSize = if ($Quick) { 104857600 } else { $FileSizeBytes } # 100 MB in quick mode
$runCount = if ($Quick) { 2 } else { $Runs }

Write-Host "================================================================"
Write-Host "SCENARIO S6: Large Single File Transfer ($([math]::Round($payloadSize/1MB, 2)) MB, $runCount runs)"
Write-Host "================================================================"

$workDir = New-IsolatedConfigDir "beside_s6_payload"
$testFilePath = "$workDir\payload_1gb.dat"
New-DeterministicFile -FilePath $testFilePath -SizeBytes $payloadSize

# Compute expected hash
Write-Host "Computing expected SHA-256..."
$expectedHash = (Get-FileHash -Path $testFilePath -Algorithm SHA256).Hash.ToLower()
Write-Host "Expected SHA-256: $expectedHash"

$results = @()

for ($r = 1; $r -le $runCount; $r++) {
    Write-Host "`n--- Run $r of $runCount ---"
    Stop-BesideProcessTree

    $txConfig = New-IsolatedConfigDir "beside_s6_tx"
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

    # Pre-transfer baseline memory of GUI app
    $pBefore = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
    $pwsBaseline = if ($pBefore) { [math]::Round($pBefore.WorkingSet64 / 1MB, 2) } else { 0.0 }

    # Monitor sampler on real Beside GUI process tree
    $csvOut = "$ResultsDir\s6_file_1gb_run${r}_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    $samplerProc = Start-Process -FilePath "powershell.exe" -ArgumentList "-ExecutionPolicy", "Bypass", "-File", "`"$SamplerScript`"", "-ProcessId", "$targetPid", "-DurationSeconds", "300", "-IntervalMs", "500", "-OutputFile", "`"$csvOut`"" -PassThru -WindowStyle Hidden

    # Transfer to GUI
    Write-Host "Starting transfer of $([math]::Round($payloadSize/1MB, 2)) MB payload to Beside GUI ($endpoint)..."
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $txRes = & $BesideCli send-file $endpoint $testFilePath --config-dir $txConfig 2>&1
    $sw.Stop()

    $durationSec = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    $throughputMBs = [math]::Round(($payloadSize / 1MB) / [math]::Max($durationSec, 0.01), 2)
    Write-Host "Transfer finished in ${durationSec}s (${throughputMBs} MB/s)"

    # Give receiver 2s to flush and settle
    Start-Sleep -Seconds 2

    # Stop sampler
    if ($samplerProc -and -not $samplerProc.HasExited) {
        Stop-Process -Id $samplerProc.Id -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 500

    # Post-transfer settle memory
    $pAfter = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
    $pwsSettle = if ($pAfter) { [math]::Round($pAfter.WorkingSet64 / 1MB, 2) } else { 0.0 }

    # Integrity verification
    $receivedFiles = Get-ChildItem -Path $rxDownloads -Filter "*.dat" | Sort-Object LastWriteTime -Descending
    $hashMatches = $false
    if ($receivedFiles.Count -gt 0) {
        $actualHash = (Get-FileHash -Path $receivedFiles[0].FullName -Algorithm SHA256).Hash.ToLower()
        $hashMatches = ($actualHash -eq $expectedHash)
        Write-Host "Integrity Check: $(if ($hashMatches) { 'PASS (Hash Matched)' } else { 'FAIL (Hash Mismatched)' })"
        # Clean up received test file to prevent disk exhaustion
        Remove-Item $receivedFiles[0].FullName -Force -ErrorAction SilentlyContinue
    } else {
        Write-Warning "Received file not found in $rxDownloads"
    }

    $csvData = Import-Csv $csvOut -ErrorAction SilentlyContinue
    $pwsArr = [double[]]($csvData | ForEach-Object { [double]$_.PrivateWorkingSetMB })
    $cpuArr = [double[]]($csvData | ForEach-Object { [double]$_.CpuPercentTotal })

    $pwsPeak = if ($pwsArr.Count -gt 0) { ($pwsArr | Measure-Object -Max).Maximum } else { $pwsSettle }

    $results += [PSCustomObject]@{
        Run            = $r
        DurationSec    = $durationSec
        ThroughputMBs  = $throughputMBs
        PwsBaselineMB  = $pwsBaseline
        PwsPeakMB      = $pwsPeak
        PwsSettleMB    = $pwsSettle
        PwsDeltaMB     = [math]::Round($pwsPeak - $pwsBaseline, 2)
        CpuPeakPct     = if ($cpuArr.Count -gt 0) { ($cpuArr | Measure-Object -Max).Maximum } else { 0.0 }
        CpuMedianPct   = Get-MedianVal $cpuArr
        HashMatches    = $hashMatches
    }

    Stop-BesideProcessTree -RootPid $targetPid
    Remove-ConfigDir $txConfig
    Start-Sleep -Seconds 2
}

Remove-ConfigDir $workDir

$tpArr    = [double[]]($results | ForEach-Object { [double]$_.ThroughputMBs })
$durArr   = [double[]]($results | ForEach-Object { [double]$_.DurationSec })
$peakArr  = [double[]]($results | ForEach-Object { [double]$_.PwsPeakMB })
$settleArr= [double[]]($results | ForEach-Object { [double]$_.PwsSettleMB })
$deltaArr = [double[]]($results | ForEach-Object { [double]$_.PwsDeltaMB })

$finalSummary = [PSCustomObject]@{
    Scenario          = "S6_File1GB"
    Runs              = $results.Count
    PayloadSizeBytes  = $payloadSize
    ThroughputMBs_Med = Get-MedianVal $tpArr
    ThroughputMBs_Min = ($tpArr | Measure-Object -Min).Minimum
    ThroughputMBs_Max = ($tpArr | Measure-Object -Max).Maximum
    DurationSec_Med   = Get-MedianVal $durArr
    PwsPeakMB_Med     = Get-MedianVal $peakArr
    PwsSettleMB_Med   = Get-MedianVal $settleArr
    PwsDeltaMB_Med    = Get-MedianVal $deltaArr
    AllHashesMatched  = -not ($results | Where-Object { -not $_.HashMatches })
}

Write-Host "`n=== S6 FINAL MEDIAN RESULTS ==="
$finalSummary | Format-List
return $finalSummary

<#
.SYNOPSIS
    Scenario S5: Text sharing: 500 small messages.
#>

param(
    [int]$MessageCount = 500,
    [int]$Runs = 5,
    [switch]$Quick = $false
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"
Ensure-Binaries

$count = if ($Quick) { 50 } else { $MessageCount }
$runCount = if ($Quick) { 2 } else { $Runs }

Write-Host "================================================================"
Write-Host "SCENARIO S5: Text Sharing ($count small messages, $runCount runs)"
Write-Host "================================================================"

$results = @()

for ($r = 1; $r -le $runCount; $r++) {
    Write-Host "`n--- Run $r of $runCount ---"
    Stop-BesideProcessTree

    # Start Beside GUI application
    $guiProc = Start-BesideApp
    $targetPid = $guiProc.Id
    Start-Sleep -Seconds 3

    # Configure mutual trust with CLI sender
    $senderConfig = New-IsolatedConfigDir "beside_s5_tx"
    Setup-MutualTrustWithCli $senderConfig | Out-Null

    # Discover Beside GUI endpoint
    $endpoint = Get-GuiAppEndpoint -TimeoutSec 3
    if (-not $endpoint) {
        Write-Warning "Failed to discover Beside GUI endpoint over mDNS; defaulting to 127.0.0.1:4242"
        $endpoint = "127.0.0.1:4242"
    }

    # Start monitor on the real Beside GUI process tree
    $csvOut = "$ResultsDir\s5_text_run${r}_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    $samplerProc = Start-Process -FilePath "powershell.exe" -ArgumentList "-ExecutionPolicy", "Bypass", "-File", "`"$SamplerScript`"", "-ProcessId", "$targetPid", "-DurationSeconds", "180", "-IntervalMs", "500", "-OutputFile", "`"$csvOut`"" -PassThru -WindowStyle Hidden

    # Baseline memory of GUI before text burst
    $pBefore = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
    $pwsBaseline = if ($pBefore) { [math]::Round($pBefore.WorkingSet64 / 1MB, 2) } else { 0.0 }

    # Send $count text messages
    Write-Host "Sending $count text messages to Beside GUI ($endpoint)..."
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $successCount = 0

    for ($i = 1; $i -le $count; $i++) {
        $msg = "Beside_benchmark_text_payload_$i"
        $sendRes = & $BesideCli send-text $endpoint $msg --config-dir $senderConfig 2>&1
        if ($LASTEXITCODE -eq 0) { $successCount++ }
        if ($i % 50 -eq 0) {
            Write-Host "  Sent $i / $count messages..."
        }
    }
    $sw.Stop()
    $totalMs = $sw.ElapsedMilliseconds
    $avgMsPerMsg = [math]::Round($totalMs / $count, 2)
    $msgsPerSec = [math]::Round(($count / ($totalMs / 1000.0)), 2)

    Write-Host "Completed $successCount / $count messages in $([math]::Round($totalMs/1000, 2))s ($avgMsPerMsg ms/msg, $msgsPerSec msg/s)"

    # Stop sampler
    if ($samplerProc -and -not $samplerProc.HasExited) {
        Stop-Process -Id $samplerProc.Id -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 500

    # Parse CSV for peak RAM and settle
    $csvData = Import-Csv $csvOut -ErrorAction SilentlyContinue
    $pwsArr = [double[]]($csvData | ForEach-Object { [double]$_.PrivateWorkingSetMB })
    $cpuArr = [double[]]($csvData | ForEach-Object { [double]$_.CpuPercentTotal })

    $pwsPeak = if ($pwsArr.Count -gt 0) { ($pwsArr | Measure-Object -Max).Maximum } else { 0.0 }
    $cpuPeak = if ($cpuArr.Count -gt 0) { ($cpuArr | Measure-Object -Max).Maximum } else { 0.0 }

    # Settle memory
    $pAfter = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
    $pwsSettle = if ($pAfter) { [math]::Round($pAfter.WorkingSet64 / 1MB, 2) } else { 0.0 }

    $results += [PSCustomObject]@{
        Run              = $r
        SuccessCount     = $successCount
        DurationSec      = [math]::Round($totalMs / 1000, 2)
        MsgsPerSec       = $msgsPerSec
        AvgLatencyMs     = $avgMsPerMsg
        PwsBaselineMB    = $pwsBaseline
        PwsMedianMB      = if ($pwsArr.Count -gt 0) { Get-MedianVal $pwsArr } else { $pwsSettle }
        PwsPeakMB        = if ($pwsArr.Count -gt 0) { $pwsPeak } else { $pwsSettle }
        PwsSettleMB      = $pwsSettle
        CpuMedianPct     = Get-MedianVal $cpuArr
        CpuPeakPct       = $cpuPeak
    }

    Stop-BesideProcessTree -RootPid $targetPid
    Remove-ConfigDir $senderConfig
    Start-Sleep -Seconds 2
}

$latArr = [double[]]($results | ForEach-Object { [double]$_.AvgLatencyMs })
$rateArr = [double[]]($results | ForEach-Object { [double]$_.MsgsPerSec })
$pwsMedArr = [double[]]($results | ForEach-Object { [double]$_.PwsMedianMB })
$pwsPeakArr = [double[]]($results | ForEach-Object { [double]$_.PwsPeakMB })

$finalSummary = [PSCustomObject]@{
    Scenario         = "S5_TextSharing500"
    Runs             = $results.Count
    Messages         = $count
    AvgLatencyMs_Med = Get-MedianVal $latArr
    AvgLatencyMs_Min = ($latArr | Measure-Object -Min).Minimum
    AvgLatencyMs_Max = ($latArr | Measure-Object -Max).Maximum
    MsgsPerSec_Med   = Get-MedianVal $rateArr
    PwsMedianMB_Med  = Get-MedianVal $pwsMedArr
    PwsPeakMB_Max    = ($pwsPeakArr | Measure-Object -Max).Maximum
}

Write-Host "`n=== S5 FINAL MEDIAN RESULTS ==="
$finalSummary | Format-List
return $finalSummary

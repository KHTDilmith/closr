<#
.SYNOPSIS
    Scenario S11: Soak: 2+ hours mixed usage, sampled every 30s, to detect leaks.
#>

param(
    [int]$DurationSeconds = 7200, # 2 hours
    [int]$SampleIntervalSeconds = 30,
    [switch]$Quick = $false
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"
Ensure-Binaries

$duration = if ($Quick) { 60 } else { $DurationSeconds }
$intervalMs = if ($Quick) { 5000 } else { $SampleIntervalSeconds * 1000 }

Write-Host "================================================================"
Write-Host "SCENARIO S11: Soak Test (${duration}s, sampled every $([math]::Round($intervalMs/1000, 1))s)"
Write-Host "================================================================"

Stop-BesideProcessTree

# Start background peer listener so peers are present during the soak
$peerConfig = New-IsolatedConfigDir "beside_soak_peer"
$peerPort = 4455
$peerOut = "$env:TEMP\beside_soak_peer.log"
$peerErr = "$env:TEMP\beside_soak_peer_err.log"
$peerProc = Start-Process -FilePath $BesideCli -ArgumentList "listen", "--config-dir", $peerConfig, "--port", "$peerPort", "--pair", "--insecure-test-auto-confirm" -PassThru -WindowStyle Hidden -RedirectStandardOutput $peerOut -RedirectStandardError $peerErr
Start-Sleep -Seconds 2

$appConfig = New-IsolatedBesideConfig "beside_soak_app"
$proc = Start-BesideApp -ConfigDir $appConfig
$targetPid = $proc.Id

# Warm-up and let discovery resolve the peer
Write-Host "Waiting 10s for peer discovery and warm-up..."
Start-Sleep -Seconds 10

$csvOut = "$ResultsDir\s11_soak_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
$summary = & $SamplerScript -ProcessId $targetPid -DurationSeconds $duration -IntervalMs $intervalMs -OutputFile $csvOut

Stop-BesideProcessTree -RootPid $targetPid
if ($peerProc -and -not $peerProc.HasExited) {
    Stop-Process -Id $peerProc.Id -Force -ErrorAction SilentlyContinue
}
Remove-ConfigDir $peerConfig
Remove-ConfigDir $appConfig

# Calculate linear regression slope for memory growth (MB / hour)
$csvData = Import-Csv $csvOut -ErrorAction SilentlyContinue
$n = if ($csvData) { $csvData.Count } else { 0 }
$slopeMbPerHour = 0.0

if ($n -gt 2) {
    $x = [double[]]($csvData | ForEach-Object { [double]$_.ElapsedSeconds / 3600.0 }) # hours
    $y = [double[]]($csvData | ForEach-Object { [double]$_.PrivateWorkingSetMB })
    
    $meanX = ($x | Measure-Object -Average).Average
    $meanY = ($y | Measure-Object -Average).Average

    $num = 0.0
    $den = 0.0
    for ($i = 0; $i -lt $n; $i++) {
        $num += ($x[$i] - $meanX) * ($y[$i] - $meanY)
        $den += [math]::Pow($x[$i] - $meanX, 2)
    }
    if ($den -gt 0) {
        $slopeMbPerHour = [math]::Round($num / $den, 3)
    }
}

$pwsArr = if ($csvData) { [double[]]($csvData | ForEach-Object { [double]$_.PrivateWorkingSetMB }) } else { @($summary.PwsMedianMB) }

$finalSummary = [PSCustomObject]@{
    Scenario          = "S11_Soak"
    DurationHours     = [math]::Round($duration / 3600.0, 2)
    Samples           = $n
    InitialPwsMB      = if ($pwsArr.Count -gt 0) { $pwsArr[0] } else { 0.0 }
    FinalPwsMB        = if ($pwsArr.Count -gt 0) { $pwsArr[-1] } else { 0.0 }
    PeakPwsMB         = if ($pwsArr.Count -gt 0) { ($pwsArr | Measure-Object -Max).Maximum } else { 0.0 }
    GrowthSlopeMB_hr  = $slopeMbPerHour
    IsBounded         = ($slopeMbPerHour -lt 2.0)
}

Write-Host "`n=== S11 FINAL SOAK RESULTS ==="
$finalSummary | Format-List
return $finalSummary

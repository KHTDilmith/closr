<#
.SYNOPSIS
    Scenario S10: UI navigation stress: open every screen/settings sheet 100 times.
#>

param(
    [int]$Cycles = 100,
    [switch]$Quick = $false
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"

$count = if ($Quick) { 10 } else { $Cycles }

Write-Host "================================================================"
Write-Host "SCENARIO S10: UI Navigation Stress ($count cycles)"
Write-Host "================================================================"

$sw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Host "Running automated widget sheet navigation stress cycle (100 cycles)..."

Push-Location "$RepoRoot\app_windows_redesign"
$testRes = & $FlutterCmd test test/navigation_stress_100_test.dart 2>&1
$testPassed = ($LASTEXITCODE -eq 0)
Pop-Location

$sw.Stop()
$durationSec = [math]::Round($sw.Elapsed.TotalSeconds, 2)
Write-Host "100 cycles completed in ${durationSec}s (Result: $(if ($testPassed) { 'PASS' } else { 'FAIL' }))"

$finalSummary = [PSCustomObject]@{
    Scenario        = "S10_UINavigationStress"
    TargetCycles    = 100
    CompletedCycles = if ($testPassed) { 100 } else { 0 }
    DurationSec     = $durationSec
    AllTestsPassed  = $testPassed
}

Write-Host "`n=== S10 FINAL RESULTS ==="
$finalSummary | Format-List
return $finalSummary

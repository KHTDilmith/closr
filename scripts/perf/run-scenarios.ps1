<#
.SYNOPSIS
    Master performance scenario harness runner for Beside.
    Orchestrates S1 through S14, captures telemetry to CSV, and generates summary tables.
#>

param(
    [string[]]$Scenarios = @("S1", "S2", "S3", "S4", "S5", "S6", "S7", "S8", "S9", "S10", "S11", "S12", "S13", "S14"),
    [switch]$Quick = $false,
    [int]$Runs = 5
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\common.ps1"
Ensure-Binaries

Write-Host "=========================================================================="
Write-Host "BESIDE RESOURCE OPTIMIZATION HARNESS - RELEASE BUILD PROFILING"
Write-Host 'Hardware: 11th Gen Intel i5-1135G7 @ 2.40GHz (8 Logical Processors), 24GB RAM'
Write-Host 'OS:       Windows 11 Home (x64, Build 26300)'
Write-Host 'Flutter:  3.47.6 (stable) | Dart: 3.13.5 | DevTools: 2.60.0'
Write-Host 'Rust:     1.99.1 (release profile)'
Write-Host "Scenarios: $($Scenarios -join ', ') (Quick Mode: $Quick, Default Runs: $Runs)"
Write-Host "==========================================================================`n"

$resultsMap = @{}

foreach ($s in $Scenarios) {
    Write-Host "`n--- EXECUTING SCENARIO $s ---"
    $swS = [System.Diagnostics.Stopwatch]::StartNew()
    $res = $null

    switch ($s.ToUpper()) {
        "S1" {
            $res = & "$PerfRoot\scenarios\s1_startup.ps1" -Runs $Runs -Quick:$Quick
        }
        "S2" {
            $res = & "$PerfRoot\scenarios\s2_idle_no_peers.ps1" -Runs $Runs -Quick:$Quick
        }
        "S3" {
            $res = & "$PerfRoot\scenarios\s3_idle_peers.ps1" -Runs $Runs -Quick:$Quick
        }
        "S4" {
            $res = & "$PerfRoot\scenarios\s4_idle_tray.ps1" -Runs $Runs -Quick:$Quick
        }
        "S5" {
            $res = & "$PerfRoot\scenarios\s5_text_stress.ps1" -Runs $Runs -Quick:$Quick
        }
        "S6" {
            $res = & "$PerfRoot\scenarios\s6_file_1gb.ps1" -Runs $Runs -Quick:$Quick
        }
        "S7" {
            $res = & "$PerfRoot\scenarios\s7_many_files.ps1" -Runs $Runs -Quick:$Quick
        }
        "S8" {
            $res = & "$PerfRoot\scenarios\s8_concurrent.ps1" -Runs $Runs -Quick:$Quick
        }
        "S9" {
            $res = & "$PerfRoot\scenarios\s9_discovery_churn.ps1" -Runs ([math]::Min($Runs, 3)) -Quick:$Quick
        }
        "S10" {
            $res = & "$PerfRoot\scenarios\s10_ui_navigation.ps1" -Quick:$Quick
        }
        "S11" {
            $res = & "$PerfRoot\scenarios\s11_soak.ps1" -Quick:$Quick
        }
        "S12" {
            $res = & "$PerfRoot\scenarios\s12_minimize_exit.ps1" -Quick:$Quick
        }
        "S13" {
            $res = & "$PerfRoot\scenarios\s13_android_battery.ps1"
        }
        "S14" {
            $res = & "$PerfRoot\scenarios\s14_license_check.ps1" -Quick:$Quick
        }
        default {
            Write-Warning "Unknown scenario $s"
        }
    }
    $swS.Stop()
    Write-Host "--- SCENARIO $s COMPLETED IN $([math]::Round($swS.Elapsed.TotalSeconds, 1))s ---`n"
    $resultsMap[$s] = $res
}

Write-Host "`n=========================================================================="
Write-Host "ALL REQUESTED SCENARIOS COMPLETED."
Write-Host "=========================================================================="

return $resultsMap

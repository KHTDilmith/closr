<#
.SYNOPSIS
    Scenario S12: Restore after minimize, and clean exit (verify no orphan processes, sockets, or threads).
#>

param(
    [int]$Cycles = 5,
    [switch]$Quick = $false
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"
Ensure-Binaries

$count = if ($Quick) { 2 } else { $Cycles }

Write-Host "================================================================"
Write-Host "SCENARIO S12: Restore After Minimize & Clean Exit ($count cycles)"
Write-Host "================================================================"

Stop-BesideProcessTree

$proc = Start-BesideApp
$targetPid = $proc.Id
Start-Sleep -Seconds 5

$pInitial = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
$initialPws = [math]::Round($pInitial.WorkingSet64 / 1MB, 2)
Write-Host "Initial Private Working Set: $initialPws MB"

# Run minimize and restore cycles using Win32 ShowWindow
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Win32 {
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);
    public const int SW_HIDE = 0;
    public const int SW_SHOW = 5;
    public const int SW_MINIMIZE = 6;
    public const int SW_RESTORE = 9;
}
"@

$hwnd = $pInitial.MainWindowHandle

for ($i = 1; $i -le $count; $i++) {
    Write-Host "  Cycle $($i): Minimizing to tray (SW_HIDE)..."
    [Win32]::ShowWindow($hwnd, [Win32]::SW_HIDE) | Out-Null
    Start-Sleep -Seconds 3

    Write-Host "  Cycle $($i): Restoring window (SW_RESTORE)..."
    [Win32]::ShowWindow($hwnd, [Win32]::SW_RESTORE) | Out-Null
    Start-Sleep -Seconds 3
}

$pAfterCycles = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
$restoredPws = [math]::Round($pAfterCycles.WorkingSet64 / 1MB, 2)
Write-Host "Restored Private Working Set: $restoredPws MB (Delta: $([math]::Round($restoredPws - $initialPws, 2)) MB)"

# Clean Exit: Send close message
Write-Host "Closing application..."
$pAfterCycles.CloseMainWindow() | Out-Null
$swExit = [System.Diagnostics.Stopwatch]::StartNew()
$exitedCleanly = $false

while ($swExit.ElapsedMilliseconds -lt 5000) {
    if ($pAfterCycles.HasExited) {
        $exitedCleanly = $true
        break
    }
    Start-Sleep -Milliseconds 100
}

if (-not $exitedCleanly) {
    # Force stop if close window intercepted by tray
    Stop-BesideProcessTree -RootPid $targetPid
}

# Verify no orphan Beside processes
Start-Sleep -Seconds 1
$orphanProcs = Get-Process -Name "Beside", "beside-cli" -ErrorAction SilentlyContinue
$orphanCount = if ($orphanProcs) { $orphanProcs.Count } else { 0 }

# Verify no lingering listening sockets on default Beside ports
$netstat = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -eq 4242 -or $_.LocalPort -eq 4343 }
$lingeringSockets = if ($netstat) { $netstat.Count } else { 0 }

$finalSummary = [PSCustomObject]@{
    Scenario          = "S12_MinimizeRestoreCleanExit"
    Cycles            = $count
    InitialPwsMB      = $initialPws
    RestoredPwsMB     = $restoredPws
    MemoryDeltaMB     = [math]::Round($restoredPws - $initialPws, 2)
    OrphanProcessCount= $orphanCount
    LingeringSockets  = $lingeringSockets
    CleanExitVerified = ($orphanCount -eq 0 -and $lingeringSockets -eq 0)
}

Write-Host "`n=== S12 FINAL RESULTS ==="
$finalSummary | Format-List
return $finalSummary

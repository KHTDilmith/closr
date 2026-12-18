<#
.SYNOPSIS
    Scenario S10: 100 navigation cycles in the REAL release GUI (Beside.exe).
    Measures Private Working Set, Private Bytes, and Handles before and after 100 open/close cycles.
#>

param(
    [int]$Cycles = 100,
    [int]$WarmupSec = 5
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\..\common.ps1"
Ensure-Binaries

$code = @"
using System;
using System.Runtime.InteropServices;

public class WinMsgHelper {
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    public const uint WM_COMMAND = 0x0111;
    public const uint WM_KEYDOWN = 0x0100;
    public const uint WM_KEYUP = 0x0101;
    public const int VK_ESCAPE = 0x1B;

    public static void OpenSettings(IntPtr hwnd) {
        SendMessage(hwnd, WM_COMMAND, (IntPtr)1005, IntPtr.Zero);
    }

    public static void SendEsc(IntPtr hwnd) {
        SetForegroundWindow(hwnd);
        PostMessage(hwnd, WM_KEYDOWN, (IntPtr)VK_ESCAPE, IntPtr.Zero);
        PostMessage(hwnd, WM_KEYUP, (IntPtr)VK_ESCAPE, IntPtr.Zero);
    }
}
"@

if (-not ([System.Management.Automation.PSTypeName]'WinMsgHelper').Type) {
    Add-Type -TypeDefinition $code
}

Write-Host "================================================================"
Write-Host "SCENARIO S10: 100 Navigation Cycles in Real Release GUI"
Write-Host "================================================================"

Stop-BesideProcessTree
$cleanConfig = New-IsolatedBesideConfig "beside_s10_real"
$proc = Start-BesideApp -ConfigDir $cleanConfig
$hwnd = $proc.MainWindowHandle

Write-Host "Warming up for ${WarmupSec}s..."
Start-Sleep -Seconds $WarmupSec

# Re-fetch handle if needed
$p = Get-Process -Id $proc.Id
$hwnd = $p.MainWindowHandle
$retry = 0
while ($hwnd -eq [IntPtr]::Zero -and $retry -lt 10) {
    Start-Sleep -Milliseconds 500
    $p = Get-Process -Id $proc.Id
    $hwnd = $p.MainWindowHandle
    $retry++
}

# Initial memory snapshot
$p.Refresh()
$pwsInitialMB = [math]::Round((Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter "IDProcess = $($p.Id)").WorkingSetPrivate / 1MB, 2)
$pbInitialMB = [math]::Round($p.PrivateMemorySize64 / 1MB, 2)
$handlesInitial = $p.HandleCount

Write-Host "`nInitial Memory Snapshot:"
Write-Host "  Private Working Set : $pwsInitialMB MB"
Write-Host "  Private Bytes       : $pbInitialMB MB"
Write-Host "  Handle Count        : $handlesInitial"

Write-Host "`nExecuting $Cycles open/close cycles in Beside.exe..."
$swTotal = [System.Diagnostics.Stopwatch]::StartNew()
$peakPws = $pwsInitialMB

for ($c = 1; $c -le $Cycles; $c++) {
    [WinMsgHelper]::OpenSettings($hwnd)
    Start-Sleep -Milliseconds 70
    [WinMsgHelper]::SendEsc($hwnd)
    Start-Sleep -Milliseconds 70

    if ($c % 10 -eq 0 -or $c -eq $Cycles) {
        $p.Refresh()
        $curPws = [math]::Round((Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter "IDProcess = $($p.Id)").WorkingSetPrivate / 1MB, 2)
        if ($curPws -gt $peakPws) { $peakPws = $curPws }
        Write-Host "  Cycle $c / $Cycles - PWS: $curPws MB (Elapsed: $([math]::Round($swTotal.Elapsed.TotalSeconds, 1))s)"
    }
}

$duration = [math]::Round($swTotal.Elapsed.TotalSeconds, 2)
$avgCycleMs = [math]::Round(($duration * 1000.0) / $Cycles, 1)

Write-Host "`nCycles complete in ${duration}s ($avgCycleMs ms/cycle). Settling for 5s..."
Start-Sleep -Seconds 5

$p.Refresh()
$pwsFinalMB = [math]::Round((Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter "IDProcess = $($p.Id)").WorkingSetPrivate / 1MB, 2)
$pbFinalMB = [math]::Round($p.PrivateMemorySize64 / 1MB, 2)
$handlesFinal = $p.HandleCount

Stop-BesideProcessTree -RootPid $proc.Id
Remove-ConfigDir $cleanConfig

$pwsDelta = [math]::Round($pwsFinalMB - $pwsInitialMB, 2)
$pbDelta = [math]::Round($pbFinalMB - $pbInitialMB, 2)
$handleDelta = $handlesFinal - $handlesInitial

$summary = [PSCustomObject]@{
    Scenario        = "S10_RealGuiNavigation100"
    Cycles          = $Cycles
    DurationSec     = $duration
    AvgCycleMs      = $avgCycleMs
    PwsInitialMB    = $pwsInitialMB
    PwsFinalMB      = $pwsFinalMB
    PwsDeltaMB      = $pwsDelta
    PwsPeakMB       = $peakPws
    PbInitialMB     = $pbInitialMB
    PbFinalMB       = $pbFinalMB
    PbDeltaMB       = $pbDelta
    HandlesInitial  = $handlesInitial
    HandlesFinal    = $handlesFinal
    HandleDelta     = $handleDelta
}

Write-Host "`n=== S10 REAL GUI FINAL RESULTS ==="
$summary | Format-List
return $summary

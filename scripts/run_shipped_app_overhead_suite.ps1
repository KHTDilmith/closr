# Beside - Shipped App Overhead Investigation Suite
# 10 alternating pairs: benchmark_receiver vs Beside.exe (5 foreground, 5 minimized)
# iperf3 brackets before and after each pair
# CPU and per-thread time sampling during transfers

$ErrorActionPreference = "Continue"

Add-Type @"
  using System;
  using System.Runtime.InteropServices;
  public class WinUtil {
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
  }
"@

$ADB = "C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
$IPERF3_WIN = "C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe"
$BENCH_RECV = "target\release\bench_recv_p2p.exe"
$BESIDE_EXE = "app-windows\build\windows\x64\runner\Release\Beside.exe"
$PC_IP = "192.168.1.20"
$PORT_BENCH = "61735"
$PORT_APP = "61734"
$PC_FP = "0b94162766a8b8b636c7e62a601da30464701f48cfa1ac73c3da7d91dee723bc"
$PHONE_FILE = "/sdcard/Download/BesideBench/bench_10MB.dat"
$PC_DEST = "$env:USERPROFILE\Downloads\Beside"

function Cleanup-All {
    taskkill /F /IM bench_recv_p2p.exe /IM benchmark_receiver.exe /IM benchmark_sender.exe /IM Beside.exe /IM iperf3.exe 2>$null
    & $ADB shell "killall -9 benchmark_receiver benchmark_sender iperf3 2>/dev/null; pkill -9 benchmark_sender 2>/dev/null; pkill -9 iperf3 2>/dev/null"
    Start-Sleep -Milliseconds 800
}

function Run-Iperf3 {
    param([int]$duration = 2)
    taskkill /F /IM iperf3.exe 2>$null
    $srv = Start-Process -FilePath $IPERF3_WIN -ArgumentList "-s", "-p", "61735", "-1" -PassThru
    Start-Sleep -Milliseconds 800
    $out = & $ADB shell "iperf3 -c $PC_IP -p 61735 -t $duration -J"
    Stop-Process -Id $srv.Id -Force -ErrorAction SilentlyContinue
    try {
        $j = $out | ConvertFrom-Json
        $bps = $j.end.sum_sent.bits_per_second
        return [math]::Round(($bps / 8.0 / 1048576.0), 3)
    } catch {
        return 0.0
    }
}

function Run-BenchmarkReceiver {
    Remove-Item "$PC_DEST\*" -Recurse -Force -ErrorAction SilentlyContinue
    $logFile = "bench_recv_tmp.log"
    if (Test-Path $logFile) { Remove-Item $logFile -Force }
    $rx = Start-Process -FilePath $BENCH_RECV -ArgumentList $PORT_BENCH -PassThru -RedirectStandardOutput $logFile
    Start-Sleep -Milliseconds 600

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $cmd = "/data/local/tmp/benchmark_sender $PC_IP`:$PORT_BENCH $PC_FP $PHONE_FILE /data/local/tmp/bench_config 'Phone Bench'"
    $res = & $ADB shell $cmd
    $sw.Stop()

    Start-Sleep -Milliseconds 400
    Stop-Process -Id $rx.Id -Force -ErrorAction SilentlyContinue

    $wallSec = [math]::Round(($sw.ElapsedMilliseconds / 1000.0), 3)
    $speed = 0.0
    $streamSec = 0.0
    if ($res -match "EndToEndThroughputMBs:\s*([\d\.]+)") { $speed = [double]$matches[1] }
    if ($res -match "StreamDurationSec:\s*([\d\.]+)") { $streamSec = [double]$matches[1] }
    $shaOk = (Test-Path "$PC_DEST\bench_10MB.dat")

    return [PSCustomObject]@{
        Type = "benchmark_receiver"
        WallSec = $wallSec
        StreamSec = $streamSec
        SpeedMBs = $speed
        Success = $shaOk
        RawOutput = $res
    }
}

function Run-BesideApp {
    param([bool]$minimized = $false)
    Remove-Item "$PC_DEST\*" -Recurse -Force -ErrorAction SilentlyContinue
    
    # Ensure autoAcceptTrusted = true
    $configPath = "$env:USERPROFILE\Documents\beside_config\settings.json"
    $cfg = Get-Content $configPath | ConvertFrom-Json
    $cfg.autoAcceptTrusted = $true
    $cfg | ConvertTo-Json -Compress | Set-Content $configPath

    $proc = Start-Process -FilePath $BESIDE_EXE -PassThru
    
    # Wait for listener on 61734 and window handle
    $h = [IntPtr]::Zero
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 500
        $l = netstat -ano | Select-String "$PC_IP`:$PORT_APP" | Select-String "LISTENING"
        $p = Get-Process -Id $proc.Id -ErrorAction SilentlyContinue
        if ($p -and $p.MainWindowHandle -ne [IntPtr]::Zero) { $h = $p.MainWindowHandle }
        if ($l -and $h -ne [IntPtr]::Zero) { break }
    }

    if ($minimized -and $h -ne [IntPtr]::Zero) {
        [WinUtil]::ShowWindow($h, 6) # SW_MINIMIZE
        Start-Sleep -Milliseconds 400
    }

    $p = [System.Diagnostics.Process]::GetProcessById($proc.Id)
    $p.Refresh()
    $t0_cpu = $p.TotalProcessorTime.TotalMilliseconds
    $threadsBefore = @{}
    foreach ($th in $p.Threads) { $threadsBefore[$th.Id] = $th.TotalProcessorTime.TotalMilliseconds }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $cmd = "/data/local/tmp/benchmark_sender $PC_IP`:$PORT_APP $PC_FP $PHONE_FILE /data/local/tmp/bench_config 'Phone Bench'"
    $res = & $ADB shell $cmd
    $sw.Stop()

    $p.Refresh()
    $t1_cpu = $p.TotalProcessorTime.TotalMilliseconds
    $threadsDelta = @{}
    foreach ($th in $p.Threads) {
        $before = if ($threadsBefore.ContainsKey($th.Id)) { $threadsBefore[$th.Id] } else { 0.0 }
        $delta = $th.TotalProcessorTime.TotalMilliseconds - $before
        if ($delta -gt 5.0) { $threadsDelta[$th.Id] = [math]::Round($delta, 1) }
    }

    Start-Sleep -Milliseconds 500
    Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue

    $wallSec = [math]::Round(($sw.ElapsedMilliseconds / 1000.0), 3)
    $deltaCpuMs = [math]::Round(($t1_cpu - $t0_cpu), 1)
    $cpuPct = [math]::Round(($deltaCpuMs / ($sw.ElapsedMilliseconds * [Environment]::ProcessorCount) * 100), 2)
    $speed = 0.0
    $streamSec = 0.0
    if ($res -match "EndToEndThroughputMBs:\s*([\d\.]+)") { $speed = [double]$matches[1] }
    if ($res -match "StreamDurationSec:\s*([\d\.]+)") { $streamSec = [double]$matches[1] }
    $shaOk = (Test-Path "$PC_DEST\bench_10MB.dat")

    return [PSCustomObject]@{
        Type = "Beside.exe"
        WindowState = if ($minimized) { "minimized" } else { "foreground" }
        WallSec = $wallSec
        StreamSec = $streamSec
        SpeedMBs = $speed
        Success = $shaOk
        DeltaCpuMs = $deltaCpuMs
        CpuPercent = $cpuPct
        TopThreadsDeltaMs = ($threadsDelta.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5 | ForEach-Object { "$($_.Key)=$($_.Value)ms" }) -join ", "
        RawOutput = $res
    }
}

Write-Host "=========================================================="
Write-Host "STARTING SHIPPED APP OVERHEAD SUITE (10 ALTERNATING PAIRS)"
Write-Host "=========================================================="

$results = @()

for ($pair = 1; $pair -le 10; $pair++) {
    Write-Host "`n--- Running Pair $pair / 10 ---"
    Cleanup-All
    $ib = Run-Iperf3 -duration 2
    Write-Host "  Pre-bracket iperf3: $ib MB/s"

    # Alternate: run benchmark_receiver
    Write-Host "  [1/2] Running benchmark_receiver..."
    Cleanup-All
    $resBench = Run-BenchmarkReceiver
    Write-Host "        Wall: $($resBench.WallSec) s, Speed: $($resBench.SpeedMBs) MB/s, Success: $($resBench.Success)"

    # Beside.exe: alternate window state (pairs 1-5 foreground, 6-10 minimized)
    $isMin = ($pair -gt 5)
    $stateStr = if ($isMin) { "minimized" } else { "foreground" }
    Write-Host "  [2/2] Running Beside.exe ($stateStr)..."
    Cleanup-All
    $resApp = Run-BesideApp -minimized $isMin
    Write-Host "        Wall: $($resApp.WallSec) s, Speed: $($resApp.SpeedMBs) MB/s, CPU: $($resApp.CpuPercent)% ($($resApp.DeltaCpuMs) ms)"
    Write-Host "        Active Threads: $($resApp.TopThreadsDeltaMs)"

    Cleanup-All
    $ia = Run-Iperf3 -duration 2
    Write-Host "  Post-bracket iperf3: $ia MB/s"

    $diff = [math]::Round(($resApp.WallSec - $resBench.WallSec), 3)
    Write-Host "  Pair $pair Diff (App - Shell): $diff s"

    $results += [PSCustomObject]@{
        Pair = $pair
        IperfBefore = $ib
        IperfAfter = $ia
        BenchWall = $resBench.WallSec
        BenchStream = $resBench.StreamSec
        BenchSpeed = $resBench.SpeedMBs
        AppWall = $resApp.WallSec
        AppStream = $resApp.StreamSec
        AppSpeed = $resApp.SpeedMBs
        AppWindow = $resApp.WindowState
        AppCpuPct = $resApp.CpuPercent
        AppCpuMs = $resApp.DeltaCpuMs
        AppTopThreads = $resApp.TopThreadsDeltaMs
        DiffSec = $diff
    }
}

$results | Export-Clixml -Path "shipped_app_overhead_results.xml"
$results | ConvertTo-Json -Depth 4 | Set-Content "shipped_app_overhead_results.json"
Write-Host "`nSuite completed! Saved to shipped_app_overhead_results.json"

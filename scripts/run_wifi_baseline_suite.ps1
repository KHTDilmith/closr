# Beside - 10 Interleaved Pairs on Home Wi-Fi (Slt wifi 192.168.1.x)
$ErrorActionPreference = "Continue"

$ADB = "C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
$IPERF3 = "C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe"
$SENDER = "target\release\benchmark_sender.exe"
$PHONE_IP = "192.168.1.21"
$PORT = "61735"
$PHONE_FP = "6b68309018e70d55cdc6cc5bb94816b1441a555803f6fd033cdc17b95cdd1028"

$FOLDER_SRC = "benchmark_assets\bench_small_folder"
$SINGLE_SRC = "benchmark_assets\bench_5MB.dat"

function Cleanup-All {
    taskkill /F /IM benchmark_sender.exe 2>$null | Out-Null
    taskkill /F /IM iperf3.exe 2>$null | Out-Null
    & $ADB shell "killall -9 benchmark_receiver benchmark_receiver_opt_c benchmark_receiver_nodelay benchmark_sender iperf3 2>/dev/null; pkill -9 benchmark_receiver 2>/dev/null; pkill -9 iperf3 2>/dev/null" | Out-Null
    Start-Sleep -Milliseconds 600
}

function Run-Iperf {
    Cleanup-All
    & $ADB shell "iperf3 -s -1 -B 192.168.1.21 -p 5201 > /dev/null 2>&1 &" | Out-Null
    Start-Sleep -Milliseconds 800
    $out = & $IPERF3 -c 192.168.1.21 -p 5201 -t 3 -J
    Cleanup-All
    try {
        $json = $out | ConvertFrom-Json
        $bps = $json.end.sum_sent.bits_per_second
        $mbs = [Math]::Round(($bps / 8.0 / (1024.0 * 1024.0)), 2)
        $retr = $json.end.sum_sent.retransmits
        return @{ MBs = $mbs; Retr = $retr }
    } catch {
        return @{ MBs = 0.0; Retr = 0 }
    }
}

function Run-Transfer($targetPath) {
    Cleanup-All
    # Wipe destination folder to prevent collision lookups
    & $ADB shell "rm -rf /sdcard/Download/BesideBench/Received; mkdir -p /sdcard/Download/BesideBench/Received" | Out-Null
    & $ADB shell "/data/local/tmp/benchmark_receiver $PORT > /data/local/tmp/bench_recv.log 2>&1 &" | Out-Null
    Start-Sleep -Milliseconds 1200

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $proc = Start-Process -FilePath $SENDER -ArgumentList "`"$($PHONE_IP):$($PORT)`" `"$PHONE_FP`" `"$targetPath`"" -NoNewWindow -PassThru -RedirectStandardOutput "sender_tmp.log"
    $proc.WaitForExit()
    $sw.Stop()
    $wallSec = [Math]::Round(($sw.ElapsedMilliseconds / 1000.0), 3)

    & $ADB shell "killall -9 benchmark_receiver 2>/dev/null" | Out-Null
    $recvLog = & $ADB shell "cat /data/local/tmp/bench_recv.log"
    $senderLog = Get-Content "sender_tmp.log" -Raw -ErrorAction SilentlyContinue

    # Parse receiver disk finalize times
    $diskTimes = @()
    foreach ($m in [regex]::Matches($recvLog, 'disk_finalize_ms:\s*([\d\.]+)')) {
        $diskTimes += [double]$m.Groups[1].Value
    }
    $diskP50 = 0.0
    if ($diskTimes.Count -gt 0) {
        $sortedDisk = $diskTimes | Sort-Object
        $diskP50 = [Math]::Round(($sortedDisk[[Math]::Floor($sortedDisk.Count / 2)]), 2)
    }

    # Parse sender turnaround (complete_to_ack) and prep (sender_prep)
    $rtts = @()
    foreach ($m in [regex]::Matches($senderLog, 'complete_to_ack_ms:\s*([\d\.]+)')) {
        $rtts += [double]$m.Groups[1].Value
    }
    $preps = @()
    foreach ($m in [regex]::Matches($senderLog, 'sender_prep_ms:\s*([\d\.]+)')) {
        $preps += [double]$m.Groups[1].Value
    }

    $rttP50 = 0.0
    $rttP90 = 0.0
    if ($rtts.Count -gt 0) {
        $sortedRtt = $rtts | Sort-Object
        $rttP50 = [Math]::Round(($sortedRtt[[Math]::Floor($sortedRtt.Count * 0.5)]), 2)
        $rttP90 = [Math]::Round(($sortedRtt[[Math]::Floor($sortedRtt.Count * 0.9)]), 2)
    }

    $prepP50 = 0.0
    $prepP90 = 0.0
    if ($preps.Count -gt 0) {
        $sortedPrep = $preps | Sort-Object
        $prepP50 = [Math]::Round(($sortedPrep[[Math]::Floor($sortedPrep.Count * 0.5)]), 3)
        $prepP90 = [Math]::Round(($sortedPrep[[Math]::Floor($sortedPrep.Count * 0.9)]), 3)
    }

    return @{
        WallSec = $wallSec
        DiskP50 = $diskP50
        RttP50 = $rttP50
        RttP90 = $rttP90
        PrepP50 = $prepP50
        PrepP90 = $prepP90
        Rtts = $rtts
        Preps = $preps
    }
}

Write-Host "=== Starting 10 Interleaved Pairs on Home Wi-Fi (Slt wifi 192.168.1.x) ==="

$allPairs = @()
$allFolderRtts = @()
$allFolderPreps = @()

1..10 | ForEach-Object {
    $pairIdx = $_
    Write-Host "`n--- Pair $pairIdx / 10 ---"
    
    $iperfPre = Run-Iperf
    Write-Host ("  Pre-iperf3: " + $iperfPre.MBs + " MB/s (retransmits: " + $iperfPre.Retr + ")")

    # 1. Folder 50x100 KB
    Write-Host "  Running Folder 50x100 KB..."
    $fRes = Run-Transfer $FOLDER_SRC
    Write-Host ("    Folder Wall: " + $fRes.WallSec + " s | Disk p50: " + $fRes.DiskP50 + " ms | RTT p50: " + $fRes.RttP50 + " ms | Prep p50: " + $fRes.PrepP50 + " ms")

    Start-Sleep -Seconds 1

    # 2. Single 5.12 MB
    Write-Host "  Running Single 5.12 MB..."
    $sRes = Run-Transfer $SINGLE_SRC
    Write-Host ("    Single Wall: " + $sRes.WallSec + " s | Disk p50: " + $sRes.DiskP50 + " ms")

    $iperfPost = Run-Iperf
    Write-Host ("  Post-iperf3: " + $iperfPost.MBs + " MB/s (retransmits: " + $iperfPost.Retr + ")")

    $ratio = [Math]::Round(($fRes.WallSec / $sRes.WallSec), 2)
    $diff = [Math]::Round(($fRes.WallSec - $sRes.WallSec), 3)

    $allFolderRtts += $fRes.Rtts
    $allFolderPreps += $fRes.Preps

    $pairObj = [PSCustomObject]@{
        Pair = $pairIdx
        IperfPreMBs = $iperfPre.MBs
        IperfPostMBs = $iperfPost.MBs
        FolderWallSec = $fRes.WallSec
        FolderDiskP50 = $fRes.DiskP50
        FolderRttP50 = $fRes.RttP50
        FolderRttP90 = $fRes.RttP90
        FolderPrepP50 = $fRes.PrepP50
        FolderPrepP90 = $fRes.PrepP90
        SingleWallSec = $sRes.WallSec
        SingleDiskP50 = $sRes.DiskP50
        Ratio = $ratio
        DiffSec = $diff
    }
    $allPairs += $pairObj

    # Append to runs.csv
    $ts = [DateTime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ")
    $lineFolder = "wifi_interleaved_pairs,wifi_slt_home,$pairIdx,PC->Phone,folder_50x100k,5120000,$($fRes.WallSec),$([Math]::Round((5.12/$fRes.WallSec),2)),$($iperfPre.MBs),$($iperfPost.MBs),$($iperfPre.Retr),Slt wifi,3,-56,$ts,NA"
    $lineSingle = "wifi_interleaved_pairs,wifi_slt_home,$pairIdx,PC->Phone,single_5.12m,5120000,$($sRes.WallSec),$([Math]::Round((5.12/$sRes.WallSec),2)),$($iperfPre.MBs),$($iperfPost.MBs),$($iperfPost.Retr),Slt wifi,3,-56,$ts,NA"
    Add-Content -Path "runs.csv" -Value $lineFolder
    Add-Content -Path "runs.csv" -Value $lineSingle

    Start-Sleep -Seconds 1
}

$allPairs | ConvertTo-Json -Depth 4 | Set-Content "wifi_interleaved_pairs_results.json"

Write-Host "`n=== All 10 Pairs Finished! Summary Statistics ==="
$folders = $allPairs | ForEach-Object { $_.FolderWallSec }
$singles = $allPairs | ForEach-Object { $_.SingleWallSec }
$ratios = $allPairs | ForEach-Object { $_.Ratio }
$diffs = $allPairs | ForEach-Object { $_.DiffSec }

function Get-SummaryStats($arr) {
    $n = $arr.Count
    $mean = ($arr | Measure-Object -Average).Average
    $sorted = $arr | Sort-Object
    $med = if ($n % 2 -eq 0) { ($sorted[$n/2 - 1] + $sorted[$n/2]) / 2.0 } else { $sorted[[Math]::Floor($n/2)] }
    $sumSq = 0
    foreach ($x in $arr) { $sumSq += [Math]::Pow($x - $mean, 2) }
    $sd = [Math]::Sqrt($sumSq / ($n - 1))
    $sem = $sd / [Math]::Sqrt($n)
    $ci_l = [Math]::Round(($mean - 2.262 * $sem), 3)
    $ci_h = [Math]::Round(($mean + 2.262 * $sem), 3)
    return [PSCustomObject]@{
        Mean = [Math]::Round($mean, 3)
        Median = [Math]::Round($med, 3)
        SD = [Math]::Round($sd, 3)
        CI95 = "[$ci_l, $ci_h]"
    }
}

Write-Host "Folder Wall:"
Get-SummaryStats $folders | Format-List
Write-Host "Single Wall:"
Get-SummaryStats $singles | Format-List
Write-Host "Paired Ratio (Folder / Single):"
Get-SummaryStats $ratios | Format-List
Write-Host "Paired Difference (Folder - Single):"
Get-SummaryStats $diffs | Format-List

# Overall Turnaround RTT and Prep
$sortedAllRtts = $allFolderRtts | Sort-Object
$overallRttP50 = [Math]::Round(($sortedAllRtts[[Math]::Floor($sortedAllRtts.Count * 0.5)]), 2)
$overallRttP90 = [Math]::Round(($sortedAllRtts[[Math]::Floor($sortedAllRtts.Count * 0.9)]), 2)

$sortedAllPreps = $allFolderPreps | Sort-Object
$overallPrepP50 = [Math]::Round(($sortedAllPreps[[Math]::Floor($sortedAllPreps.Count * 0.5)]), 3)
$overallPrepP90 = [Math]::Round(($sortedAllPreps[[Math]::Floor($sortedAllPreps.Count * 0.9)]), 3)

Write-Host "`n=== Sender-Side Turnaround Decomposition (N = $($allFolderRtts.Count) files) ==="
Write-Host ("Complete-to-ACK (RTT + Receiver Proc): p50 = " + $overallRttP50 + " ms, p90 = " + $overallRttP90 + " ms")
Write-Host ("Header-written minus ACK-received (Sender Prep): p50 = " + $overallPrepP50 + " ms, p90 = " + $overallPrepP90 + " ms")

<#
.SYNOPSIS
    Captures detailed virtual memory breakdown and diff for S2 (no peers) vs S3 (with peers).
#>

param(
    [int]$WarmupSec = 15
)

$PSScriptRootActual = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$PSScriptRootActual\common.ps1"
Ensure-Binaries

$code = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class VmAnalyzer {
    [StructLayout(LayoutKind.Sequential)]
    public struct MEMORY_BASIC_INFORMATION64 {
        public ulong BaseAddress;
        public ulong AllocationBase;
        public uint AllocationProtect;
        public uint __alignment1;
        public ulong RegionSize;
        public uint State;
        public uint Protect;
        public uint Type;
        public uint __alignment2;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern IntPtr OpenProcess(uint processAccess, bool bInheritHandle, int processId);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern int VirtualQueryEx(IntPtr hProcess, IntPtr lpAddress, out MEMORY_BASIC_INFORMATION64 lpBuffer, uint dwLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool CloseHandle(IntPtr hObject);

    public const uint MEM_COMMIT = 0x1000;
    public const uint MEM_RESERVE = 0x2000;
    public const uint MEM_PRIVATE = 0x20000;
    public const uint MEM_MAPPED = 0x40000;
    public const uint MEM_IMAGE = 0x1000000;

    public class RegionSummary {
        public ulong TotalCommittedPrivateBytes = 0;
        public ulong TotalReservedPrivateBytes = 0;
        public ulong TotalImageBytes = 0;
        public ulong TotalMappedBytes = 0;
        public int PrivateCommitRegionsCount = 0;
        public ulong LargePrivateAllocsBytes = 0; // >= 1MB
        public int LargePrivateAllocsCount = 0;
        public ulong SmallPrivateAllocsBytes = 0; // < 1MB
        public int SmallPrivateAllocsCount = 0;
        public List<string> LargeAllocations = new List<string>();
    }

    public static RegionSummary Analyze(int pid) {
        IntPtr hProc = OpenProcess(0x0410, false, pid);
        if (hProc == IntPtr.Zero) return null;

        var s = new RegionSummary();
        ulong address = 0;
        MEMORY_BASIC_INFORMATION64 mem;
        int size = Marshal.SizeOf(typeof(MEMORY_BASIC_INFORMATION64));

        while (VirtualQueryEx(hProc, (IntPtr)address, out mem, (uint)size) != 0) {
            if (mem.State == MEM_COMMIT) {
                if (mem.Type == MEM_PRIVATE) {
                    s.TotalCommittedPrivateBytes += mem.RegionSize;
                    s.PrivateCommitRegionsCount++;
                    if (mem.RegionSize >= 1024 * 1024) {
                        s.LargePrivateAllocsBytes += mem.RegionSize;
                        s.LargePrivateAllocsCount++;
                        s.LargeAllocations.Add(string.Format("0x{0:X} ({1:N2} MB, protect 0x{2:X})", mem.BaseAddress, mem.RegionSize / (1024.0 * 1024.0), mem.Protect));
                    } else {
                        s.SmallPrivateAllocsBytes += mem.RegionSize;
                        s.SmallPrivateAllocsCount++;
                    }
                } else if (mem.Type == MEM_IMAGE) {
                    s.TotalImageBytes += mem.RegionSize;
                } else if (mem.Type == MEM_MAPPED) {
                    s.TotalMappedBytes += mem.RegionSize;
                }
            } else if (mem.State == MEM_RESERVE) {
                if (mem.Type == MEM_PRIVATE) {
                    s.TotalReservedPrivateBytes += mem.RegionSize;
                }
            }

            if (address + mem.RegionSize <= address) break;
            address += mem.RegionSize;
        }

        CloseHandle(hProc);
        return s;
    }
}
"@

if (-not ([System.Management.Automation.PSTypeName]'VmAnalyzer').Type) {
    Add-Type -TypeDefinition $code
}

function Get-BesideMetrics {
    param([int]$TargetProcessId)
    $proc = Get-Process -Id $TargetProcessId -ErrorAction SilentlyContinue
    if (-not $proc) { return $null }
    
    $pwsMB = [math]::Round($proc.WorkingSet64 / 1MB, 2)
    $pbMB = [math]::Round($proc.PrivateMemorySize64 / 1MB, 2)
    $threads = $proc.Threads.Count
    $handles = $proc.HandleCount
    $vm = [VmAnalyzer]::Analyze($TargetProcessId)

    return [PSCustomObject]@{
        ProcessId = $TargetProcessId
        WorkingSetMB = $pwsMB
        PrivateBytesMB = $pbMB
        Threads = $threads
        Handles = $handles
        VmPrivateCommitMB = [math]::Round($vm.TotalCommittedPrivateBytes / 1MB, 2)
        VmPrivateReserveMB = [math]::Round($vm.TotalReservedPrivateBytes / 1MB, 2)
        VmImageCommitMB = [math]::Round($vm.TotalImageBytes / 1MB, 2)
        VmMappedCommitMB = [math]::Round($vm.TotalMappedBytes / 1MB, 2)
        LargePrivateMB = [math]::Round($vm.LargePrivateAllocsBytes / 1MB, 2)
        LargePrivateCount = $vm.LargePrivateAllocsCount
        SmallPrivateMB = [math]::Round($vm.SmallPrivateAllocsBytes / 1MB, 2)
        SmallPrivateCount = $vm.SmallPrivateAllocsCount
        LargeAllocDetails = $vm.LargeAllocations
    }
}

Write-Host "================================================================"
Write-Host "VM PROFILE & DIFF: S2 (No Peers) vs S3 (With Discovered Peer)"
Write-Host "================================================================"

# --- Phase 1: Measure S2 (No peers) ---
Write-Host "`n[1/2] Starting Beside in isolation (S2: No peers)..."
Stop-BesideProcessTree
$s2Config = New-IsolatedConfigDir "beside_s2_vm"
$s2Proc = Start-BesideApp -ConfigDir $s2Config
Write-Host "Waiting ${WarmupSec}s for app to stabilize..."
Start-Sleep -Seconds $WarmupSec
$s2Metrics = Get-BesideMetrics -TargetProcessId $s2Proc.Id
Stop-BesideProcessTree -RootPid $s2Proc.Id
Remove-ConfigDir $s2Config

# --- Phase 2: Measure S3 (With discovered peer) ---
Write-Host "`n[2/2] Starting Beside with peer daemon (S3: Peer discovered)..."
Stop-BesideProcessTree
$s3Config = New-IsolatedConfigDir "beside_s3_vm"
$peerConfig = New-IsolatedConfigDir "beside_s3_peer"

# Start peer daemon
$peerProc = Start-Process -FilePath $BesideCli -ArgumentList "listen", "--config-dir", "`"$peerConfig`"", "--port", "4569", "--pair", "--insecure-test-auto-confirm" -PassThru -WindowStyle Hidden
$s3Proc = Start-BesideApp -ConfigDir $s3Config
Write-Host "Waiting ${WarmupSec}s for discovery to discover peer and stabilize..."
Start-Sleep -Seconds $WarmupSec
$s3Metrics = Get-BesideMetrics -TargetProcessId $s3Proc.Id

# Cleanup S3
if ($peerProc -and -not $peerProc.HasExited) { Stop-Process -Id $peerProc.Id -Force }
Stop-BesideProcessTree -RootPid $s3Proc.Id
Remove-ConfigDir $s3Config
Remove-ConfigDir $peerConfig

# --- Phase 3: Diff Analysis ---
Write-Host "`n================================================================"
Write-Host "RESULTS & DIFF BREAKDOWN"
Write-Host "================================================================"

$diff = [PSCustomObject]@{
    "Metric" = "---"
    "S2 (No Peers)" = "---"
    "S3 (With Peer)" = "---"
    "Delta (S3 - S2)" = "---"
}

$rows = @(
    [PSCustomObject]@{ Metric = "Working Set (RAM)"; S2 = "$($s2Metrics.WorkingSetMB) MB"; S3 = "$($s3Metrics.WorkingSetMB) MB"; Delta = "$([math]::Round($s3Metrics.WorkingSetMB - $s2Metrics.WorkingSetMB, 2)) MB" },
    [PSCustomObject]@{ Metric = "Private Bytes"; S2 = "$($s2Metrics.PrivateBytesMB) MB"; S3 = "$($s3Metrics.PrivateBytesMB) MB"; Delta = "$([math]::Round($s3Metrics.PrivateBytesMB - $s2Metrics.PrivateBytesMB, 2)) MB" },
    [PSCustomObject]@{ Metric = "VM Private Commit"; S2 = "$($s2Metrics.VmPrivateCommitMB) MB"; S3 = "$($s3Metrics.VmPrivateCommitMB) MB"; Delta = "$([math]::Round($s3Metrics.VmPrivateCommitMB - $s2Metrics.VmPrivateCommitMB, 2)) MB" },
    [PSCustomObject]@{ Metric = "VM Private Reserve (Stacks/VMM)"; S2 = "$($s2Metrics.VmPrivateReserveMB) MB"; S3 = "$($s3Metrics.VmPrivateReserveMB) MB"; Delta = "$([math]::Round($s3Metrics.VmPrivateReserveMB - $s2Metrics.VmPrivateReserveMB, 2)) MB" },
    [PSCustomObject]@{ Metric = "VM Image Commit (DLLs/Code)"; S2 = "$($s2Metrics.VmImageCommitMB) MB"; S3 = "$($s3Metrics.VmImageCommitMB) MB"; Delta = "$([math]::Round($s3Metrics.VmImageCommitMB - $s2Metrics.VmImageCommitMB, 2)) MB" },
    [PSCustomObject]@{ Metric = "VM Mapped Commit (Files/Views)"; S2 = "$($s2Metrics.VmMappedCommitMB) MB"; S3 = "$($s3Metrics.VmMappedCommitMB) MB"; Delta = "$([math]::Round($s3Metrics.VmMappedCommitMB - $s2Metrics.VmMappedCommitMB, 2)) MB" },
    [PSCustomObject]@{ Metric = "Large Allocs (>=1MB) Bytes"; S2 = "$($s2Metrics.LargePrivateMB) MB"; S3 = "$($s3Metrics.LargePrivateMB) MB"; Delta = "$([math]::Round($s3Metrics.LargePrivateMB - $s2Metrics.LargePrivateMB, 2)) MB" },
    [PSCustomObject]@{ Metric = "Large Allocs Count"; S2 = "$($s2Metrics.LargePrivateCount)"; S3 = "$($s3Metrics.LargePrivateCount)"; Delta = "$($s3Metrics.LargePrivateCount - $s2Metrics.LargePrivateCount)" },
    [PSCustomObject]@{ Metric = "Small Allocs (<1MB) Bytes"; S2 = "$($s2Metrics.SmallPrivateMB) MB"; S3 = "$($s3Metrics.SmallPrivateMB) MB"; Delta = "$([math]::Round($s3Metrics.SmallPrivateMB - $s2Metrics.SmallPrivateMB, 2)) MB" },
    [PSCustomObject]@{ Metric = "Thread Count"; S2 = "$($s2Metrics.Threads)"; S3 = "$($s3Metrics.Threads)"; Delta = "$($s3Metrics.Threads - $s2Metrics.Threads)" },
    [PSCustomObject]@{ Metric = "Handle Count"; S2 = "$($s2Metrics.Handles)"; S3 = "$($s3Metrics.Handles)"; Delta = "$($s3Metrics.Handles - $s2Metrics.Handles)" }
)

$rows | Format-Table -AutoSize

Write-Host "`nLarge Private Allocations (S3):"
$s3Metrics.LargeAllocDetails | ForEach-Object { Write-Host "  - $_" }

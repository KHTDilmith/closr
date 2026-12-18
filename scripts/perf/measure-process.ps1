<#
.SYNOPSIS
    High-precision performance sampler for Beside process trees.
    Captures Private Working Set, Private Bytes, CPU %, Threads, Handles, and I/O.
#>

param(
    [Parameter(Mandatory=$false)]
    [int]$ProcessId = 0,

    [Parameter(Mandatory=$false)]
    [string]$ProcessName = "Beside",

    [Parameter(Mandatory=$false)]
    [int]$DurationSeconds = 10,

    [Parameter(Mandatory=$false)]
    [int]$IntervalMs = 1000,

    [Parameter(Mandatory=$false)]
    [string]$OutputFile = ""
)

$logicalCores = [System.Environment]::ProcessorCount
if ($logicalCores -lt 1) { $logicalCores = 1 }

function Get-TargetProcesses {
    param([int]$RootPid, [string]$Name)
    $procs = @()
    if ($RootPid -gt 0) {
        $p = Get-Process -Id $RootPid -ErrorAction SilentlyContinue
        if ($p) { $procs += $p }
        # Check child processes
        try {
            $children = Get-CimInstance Win32_Process -Filter "ParentProcessId = $RootPid" -ErrorAction SilentlyContinue
            if ($children) {
                foreach ($c in $children) {
                    $cp = Get-Process -Id $c.ProcessId -ErrorAction SilentlyContinue
                    if ($cp) { $procs += $cp }
                }
            }
        } catch {}
    } elseif ($Name) {
        $procs = Get-Process -Name $Name -ErrorAction SilentlyContinue
    }
    return $procs
}

# Wait for process if not started yet
$swWait = [System.Diagnostics.Stopwatch]::StartNew()
$procs = Get-TargetProcesses -RootPid $ProcessId -Name $ProcessName
while ($procs.Count -eq 0 -and $swWait.ElapsedMilliseconds -lt 15000) {
    Start-Sleep -Milliseconds 200
    $procs = Get-TargetProcesses -RootPid $ProcessId -Name $ProcessName
}

if ($procs.Count -eq 0) {
    Write-Error "Target process (PID: $ProcessId, Name: $ProcessName) not found after 15s."
    exit 1
}

$rootPid = $procs[0].Id
Write-Host "Monitoring Beside Process Tree (Root PID: $rootPid, Logical Cores: $logicalCores, Interval: ${IntervalMs}ms, Duration: ${DurationSeconds}s)..."

if ($OutputFile) {
    try {
        $outDir = Split-Path $OutputFile
        if ($outDir -and -not (Test-Path $outDir)) {
            New-Item -ItemType Directory -Path $outDir -Force -ErrorAction SilentlyContinue | Out-Null
        }
        if (Test-Path $OutputFile) { Remove-Item $OutputFile -Force -ErrorAction SilentlyContinue }
    } catch {}
}

$samples = @()
$prevCpuTimes = @{}
$prevIoRead = @{}
$prevIoWrite = @{}
$prevSampleTime = $null

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$sampleIndex = 0

while ($sw.Elapsed.TotalSeconds -lt $DurationSeconds) {
    $now = Get-Date
    $procs = Get-TargetProcesses -RootPid $rootPid -Name $ProcessName
    if ($procs.Count -eq 0) {
        Write-Warning "Target process exited during measurement."
        break
    }

    $totalWorkingSet = 0
    $totalPrivateBytes = 0
    $totalHandles = 0
    $totalThreads = 0
    $totalPrivateWorkingSet = 0
    $currentCpuTimes = @{}
    $currentIoRead = @{}
    $currentIoWrite = @{}

    foreach ($p in $procs) {
        $id = $p.Id
        try {
            $p.Refresh()
            $totalWorkingSet += $p.WorkingSet64
            $totalPrivateBytes += $p.PrivateMemorySize64
            $totalHandles += $p.HandleCount
            $totalThreads += $p.Threads.Count
            $currentCpuTimes[$id] = $p.TotalProcessorTime.TotalMilliseconds
            $currentIoRead[$id] = $p.NonpagedSystemMemorySize64 # fallback
        } catch {}

        # Fetch Private Working Set via CIM Perf counter
        try {
            $perf = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter "IDProcess = $id" -ErrorAction SilentlyContinue
            if ($perf) {
                $totalPrivateWorkingSet += [int64]$perf.WorkingSetPrivate
                $currentIoRead[$id] = [int64]$perf.IOReadBytesPersec
                $currentIoWrite[$id] = [int64]$perf.IOWriteBytesPersec
            } else {
                # Fallback to PrivateMemorySize64 if perf counter sample unavailable
                $totalPrivateWorkingSet += $p.PrivateMemorySize64
            }
        } catch {
            $totalPrivateWorkingSet += $p.PrivateMemorySize64
        }
    }

    # Calculate CPU % delta
    $cpuOneCore = 0.0
    $cpuTotal = 0.0
    $ioReadRate = 0.0
    $ioWriteRate = 0.0

    if ($prevSampleTime -ne $null) {
        $deltaMs = ($now - $prevSampleTime).TotalMilliseconds
        if ($deltaMs -gt 0) {
            $cpuDeltaMs = 0.0
            foreach ($id in $currentCpuTimes.Keys) {
                if ($prevCpuTimes.ContainsKey($id)) {
                    $d = $currentCpuTimes[$id] - $prevCpuTimes[$id]
                    if ($d -gt 0) { $cpuDeltaMs += $d }
                }
            }
            $cpuOneCore = [math]::Round(($cpuDeltaMs / $deltaMs) * 100.0, 2)
            $cpuTotal = [math]::Round($cpuOneCore / $logicalCores, 2)
        }
    }

    foreach ($id in $currentIoRead.Keys) {
        $ioReadRate += $currentIoRead[$id]
        if ($currentIoWrite.ContainsKey($id)) {
            $ioWriteRate += $currentIoWrite[$id]
        }
    }

    $prevCpuTimes = $currentCpuTimes
    $prevSampleTime = $now

    $wsMb = [math]::Round($totalWorkingSet / 1MB, 2)
    $pwsMb = [math]::Round($totalPrivateWorkingSet / 1MB, 2)
    $pbMb = [math]::Round($totalPrivateBytes / 1MB, 2)
    $elapsedSec = [math]::Round($sw.Elapsed.TotalSeconds, 2)

    $sampleRecord = [PSCustomObject]@{
        Timestamp           = $now.ToString("yyyy-MM-dd HH:mm:ss.fff")
        ElapsedSeconds      = $elapsedSec
        ProcessCount        = $procs.Count
        PrivateWorkingSetMB = $pwsMb
        WorkingSetTotalMB   = $wsMb
        PrivateBytesMB      = $pbMb
        CpuPercentOneCore   = $cpuOneCore
        CpuPercentTotal     = $cpuTotal
        ThreadCount         = $totalThreads
        HandleCount         = $totalHandles
        IOReadBytesPerSec   = $ioReadRate
        IOWriteBytesPerSec  = $ioWriteRate
    }

    $samples += $sampleRecord

    if ($OutputFile) {
        try {
            if ($sampleIndex -eq 0) {
                $sampleRecord | Export-Csv -Path $OutputFile -NoTypeInformation -Force -ErrorAction SilentlyContinue
            } else {
                $sampleRecord | Export-Csv -Path $OutputFile -Append -NoTypeInformation -ErrorAction SilentlyContinue
            }
        } catch {}
    }

    # Keep a gentle progress indicator on console
    if ($sampleIndex % 5 -eq 0 -or $DurationSeconds -le 10) {
        Write-Host "  [+${elapsedSec}s] Private WS: ${pwsMb} MB | Private Bytes: ${pbMb} MB | CPU: ${cpuTotal}% | Threads: $totalThreads | Handles: $totalHandles"
    }

    $sampleIndex++
    Start-Sleep -Milliseconds $IntervalMs
}

# Output to CSV if requested
if ($OutputFile) {
    try {
        $outDir = Split-Path $OutputFile
        if ($outDir -and -not (Test-Path $outDir)) {
            New-Item -ItemType Directory -Path $outDir -Force -ErrorAction SilentlyContinue | Out-Null
        }
        $samples | Export-Csv -Path $OutputFile -NoTypeInformation -Force -ErrorAction SilentlyContinue
        Write-Host "Raw performance trace saved to: $OutputFile"
    } catch {}
}

# Helper for median and statistics
function Get-Median {
    param([double[]]$Values)
    if ($Values.Count -eq 0) { return 0.0 }
    $sorted = $Values | Sort-Object
    $mid = [math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2 -eq 0) {
        return [math]::Round(($sorted[$mid - 1] + $sorted[$mid]) / 2.0, 2)
    }
    return [math]::Round($sorted[$mid], 2)
}

function Get-StdDev {
    param([double[]]$Values, [double]$Avg)
    if ($Values.Count -le 1) { return 0.0 }
    $sumSquares = 0.0
    foreach ($v in $Values) {
        $sumSquares += [math]::Pow($v - $Avg, 2)
    }
    return [math]::Round([math]::Sqrt($sumSquares / ($Values.Count - 1)), 2)
}

# Discard first sample for CPU calculations (stabilization)
$validSamples = if ($samples.Count -gt 1) { $samples[1..($samples.Count - 1)] } else { $samples }

$pwsArr = [double[]]($validSamples | ForEach-Object { [double]$_.PrivateWorkingSetMB })
$pbArr  = [double[]]($validSamples | ForEach-Object { [double]$_.PrivateBytesMB })
$cpuTotalArr = [double[]]($validSamples | ForEach-Object { [double]$_.CpuPercentTotal })
$cpuOneArr = [double[]]($validSamples | ForEach-Object { [double]$_.CpuPercentOneCore })
$threadsArr = [double[]]($validSamples | ForEach-Object { [double]$_.ThreadCount })
$handlesArr = [double[]]($validSamples | ForEach-Object { [double]$_.HandleCount })

$summary = [PSCustomObject]@{
    SamplesCount       = $validSamples.Count
    DurationSeconds    = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    PwsMedianMB        = Get-Median $pwsArr
    PwsMinMB           = ($pwsArr | Measure-Object -Minimum).Minimum
    PwsMaxMB           = ($pwsArr | Measure-Object -Maximum).Maximum
    PbMedianMB         = Get-Median $pbArr
    PbMinMB            = ($pbArr | Measure-Object -Minimum).Minimum
    PbMaxMB            = ($pbArr | Measure-Object -Maximum).Maximum
    CpuTotalMedianPct  = Get-Median $cpuTotalArr
    CpuTotalMinPct     = ($cpuTotalArr | Measure-Object -Minimum).Minimum
    CpuTotalMaxPct     = ($cpuTotalArr | Measure-Object -Maximum).Maximum
    CpuTotalAvgPct     = [math]::Round(($cpuTotalArr | Measure-Object -Average).Average, 2)
    CpuOneCoreAvgPct   = [math]::Round(($cpuOneArr | Measure-Object -Average).Average, 2)
    ThreadCountMedian  = Get-Median $threadsArr
    ThreadCountMax     = ($threadsArr | Measure-Object -Maximum).Maximum
    HandleCountMedian  = Get-Median $handlesArr
    HandleCountMax     = ($handlesArr | Measure-Object -Maximum).Maximum
}

Write-Host "`nMeasurement Summary (over $($summary.DurationSeconds)s):"
Write-Host "  Private Working Set: $($summary.PwsMedianMB) MB [Min: $($summary.PwsMinMB), Max: $($summary.PwsMaxMB)]"
Write-Host "  Private Bytes:       $($summary.PbMedianMB) MB [Min: $($summary.PbMinMB), Max: $($summary.PbMaxMB)]"
Write-Host "  CPU Total:           $($summary.CpuTotalMedianPct)% (Avg: $($summary.CpuTotalAvgPct)%, Max: $($summary.CpuTotalMaxPct)%)"
Write-Host "  Thread Count:        $($summary.ThreadCountMedian) (Max: $($summary.ThreadCountMax))"
Write-Host "  Handle Count:        $($summary.HandleCountMedian) (Max: $($summary.HandleCountMax))`n"

return $summary

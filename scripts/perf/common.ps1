<#
.SYNOPSIS
    Shared helper functions and paths for Beside performance scenarios.
#>

$PerfRoot = $PSScriptRoot
$RepoRoot = (Resolve-Path "$PerfRoot\..\..").Path

$BesideExe = "$RepoRoot\app_windows_redesign\build\windows\x64\runner\Release\Beside.exe"
$BesideCli = "$RepoRoot\target\release\beside-cli.exe"
$SamplerScript = "$PerfRoot\measure-process.ps1"
$ResultsDir = "$PerfRoot\results"

$FlutterCmd = if (Get-Command flutter -ErrorAction SilentlyContinue) { "flutter" } elseif (Test-Path "C:\Softwares\flutter\bin\flutter.bat") { "C:\Softwares\flutter\bin\flutter.bat" } else { "flutter" }
$CargoCmd = if (Get-Command cargo -ErrorAction SilentlyContinue) { "cargo" } elseif (Test-Path "$env:USERPROFILE\.cargo\bin\cargo.exe") { "$env:USERPROFILE\.cargo\bin\cargo.exe" } else { "cargo" }

function Ensure-Binaries {
    if (-not (Test-Path $BesideExe)) {
        Write-Error "Release build of Beside.exe not found at: $BesideExe`nRun 'cd app_windows_redesign; flutter build windows --release' first."
        exit 1
    }
    if (-not (Test-Path $BesideCli)) {
        Write-Error "Release build of beside-cli.exe not found at: $BesideCli`nRun 'cargo build --release --bin beside-cli' first."
        exit 1
    }
}

function Get-MedianVal {
    param($Values)
    if (-not $Values -or $Values.Count -eq 0) { return 0.0 }
    $s = $Values | Sort-Object
    $m = [math]::Floor($s.Count / 2)
    if ($s.Count % 2 -eq 0) {
        return [math]::Round(($s[$m-1] + $s[$m]) / 2.0, 2)
    } else {
        return [math]::Round($s[$m], 2)
    }
}

function New-IsolatedConfigDir {
    param([string]$Prefix = "beside_perf")
    $id = [Guid]::NewGuid().ToString("N").Substring(0, 8)
    $dir = "$env:TEMP\${Prefix}_$id"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    return $dir
}

function Remove-ConfigDir {
    param([string]$Dir)
    if ($Dir -and (Test-Path $Dir)) {
        Remove-Item -Path $Dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function New-IsolatedBesideConfig {
    param([string]$Prefix = "beside_isolated")
    $dir = New-IsolatedConfigDir $Prefix
    $settings = @{
        hasCompletedSetup = $true
        isReceivingPaused = $false
        deviceName = "Beside Benchmark PC"
        deviceType = "desktop"
        themeMode = "system"
    } | ConvertTo-Json
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText("$dir\settings.json", $settings, $utf8NoBom)
    return $dir
}

function Start-BesideApp {
    param(
        [string]$ConfigDir,
        [switch]$Minimized,
        [string[]]$ExtraArgs = @()
    )
    if ($ConfigDir) {
        $env:BESIDE_CONFIG_DIR = $ConfigDir
    } else {
        Remove-Item Env:\BESIDE_CONFIG_DIR -ErrorAction SilentlyContinue
    }

    $cmdArgs = @()
    if ($Minimized) {
        $cmdArgs += "--minimized"
    }
    if ($ExtraArgs) {
        $cmdArgs += $ExtraArgs
    }

    if ($cmdArgs.Count -gt 0) {
        $proc = Start-Process -FilePath $BesideExe -ArgumentList $cmdArgs -PassThru
    } else {
        $proc = Start-Process -FilePath $BesideExe -PassThru
    }
    Start-Sleep -Milliseconds 800
    return $proc
}

function Setup-MutualTrustWithCli {
    param([string]$CliConfigDir)
    $guiConfig = "$env:USERPROFILE\Documents\beside_config"
    if (-not (Test-Path "$guiConfig\trust_store.json")) {
        return $false
    }

    $cliIdOut = & $BesideCli show-identity --config-dir $CliConfigDir 2>&1
    $cliFpMatch = ($cliIdOut | Select-String -Pattern "Fingerprint:\s+([a-f0-9]{64})").Matches
    if (-not $cliFpMatch) { return $false }
    $cliFp = $cliFpMatch.Groups[1].Value

    $guiIdOut = & $BesideCli show-identity --config-dir $guiConfig 2>&1
    $guiFpMatch = ($guiIdOut | Select-String -Pattern "Fingerprint:\s+([a-f0-9]{64})").Matches
    if (-not $guiFpMatch) { return $false }
    $guiFp = $guiFpMatch.Groups[1].Value

    $guiTrustStorePath = "$guiConfig\trust_store.json"
    $guiTrustStore = Get-Content $guiTrustStorePath -Raw | ConvertFrom-Json
    $nowSecs = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

    $guiTrustStore.peers | Add-Member -MemberType NoteProperty -Name $cliFp -Value ([PSCustomObject]@{
        fingerprint    = $cliFp
        device_name    = "Perf Bench CLI"
        state          = "paired"
        paired_at_secs = $nowSecs
        last_seen_secs = $nowSecs
    }) -Force

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($guiTrustStorePath, ($guiTrustStore | ConvertTo-Json -Depth 5), $utf8NoBom)

    $cliTrustStore = [PSCustomObject]@{
        version = 1
        peers   = [PSCustomObject]@{
            $guiFp = [PSCustomObject]@{
                fingerprint    = $guiFp
                device_name    = "THISAL_LAP"
                state          = "paired"
                paired_at_secs = $nowSecs
                last_seen_secs = $nowSecs
            }
        }
    }
    [System.IO.File]::WriteAllText("$CliConfigDir\trust_store.json", ($cliTrustStore | ConvertTo-Json -Depth 5), $utf8NoBom)
    return $true
}

function Get-GuiAppEndpoint {
    param([int]$TimeoutSec = 3)
    $discOut = & $BesideCli discover --timeout $TimeoutSec 2>&1
    $match = ($discOut | Select-String -Pattern "THISAL_LAP.*at\s+([0-9\.]+):([0-9]+)").Matches
    if ($match) {
        return "$($match.Groups[1].Value):$($match.Groups[2].Value)"
    }
    return $null
}

function Stop-BesideProcessTree {
    param([int]$RootPid)
    if ($RootPid -gt 0) {
        $p = Get-Process -Id $RootPid -ErrorAction SilentlyContinue
        if ($p) {
            # Find children
            try {
                $children = Get-CimInstance Win32_Process -Filter "ParentProcessId = $RootPid" -ErrorAction SilentlyContinue
                if ($children) {
                    foreach ($c in $children) {
                        Stop-Process -Id $c.ProcessId -Force -ErrorAction SilentlyContinue
                    }
                }
            } catch {}
            Stop-Process -Id $RootPid -Force -ErrorAction SilentlyContinue
        }
    }
    # Also clean any stray Beside.exe
    Get-Process -Name "Beside" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

function New-DeterministicFile {
    param(
        [string]$FilePath,
        [int64]$SizeBytes
    )
    $parent = Split-Path $FilePath
    if ($parent -and -not (Test-Path $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    Write-Host "Generating deterministic test payload ($([math]::Round($SizeBytes / 1MB, 2)) MB) at: $FilePath..."
    $fs = [System.IO.File]::Create($FilePath)
    $bufSize = 65536 # 64 KB
    $buf = New-Object byte[] $bufSize
    for ($i = 0; $i -lt $bufSize; $i++) {
        $buf[$i] = [byte]($i % 251)
    }

    $written = 0
    while ($written -lt $SizeBytes) {
        $toWrite = [int64][math]::Min($bufSize, $SizeBytes - $written)
        $fs.Write($buf, 0, $toWrite)
        $written += $toWrite
    }
    $fs.Close()
    Write-Host "Payload generated."
}

function New-SmallFilesBatch {
    param(
        [string]$TargetDir,
        [int]$FileCount = 5000,
        [int64]$TotalSizeBytes = 209715200 # 200 MB
    )
    if (-not (Test-Path $TargetDir)) {
        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    }
    $sizePerFile = [int64][math]::Max(1024, [math]::Floor($TotalSizeBytes / $FileCount))
    Write-Host "Generating $FileCount small files (~$([math]::Round($sizePerFile / 1KB, 1)) KB each) in: $TargetDir..."

    $sampleData = New-Object byte[] $sizePerFile
    for ($i = 0; $i -lt $sizePerFile; $i++) {
        $sampleData[$i] = [byte]($i % 251)
    }

    for ($i = 0; $i -lt $FileCount; $i++) {
        $subFolder = "batch_$([math]::Floor($i / 500))"
        $subPath = Join-Path $TargetDir $subFolder
        if (-not (Test-Path $subPath)) {
            New-Item -ItemType Directory -Path $subPath -Force | Out-Null
        }
        $filePath = Join-Path $subPath "file_$($i.ToString('D5')).dat"
        [System.IO.File]::WriteAllBytes($filePath, $sampleData)
        if ($i % 1000 -eq 0 -and $i -gt 0) {
            Write-Host "  Generated $i / $FileCount files..."
        }
    }
    Write-Host "Batch generation complete."
}

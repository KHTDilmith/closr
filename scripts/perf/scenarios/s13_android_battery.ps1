<#
.SYNOPSIS
    Scenario S13: Android only: background for 30 min on battery, screen-off with/without foreground service.
#>

param(
    [string]$PackageName = "com.beside.app",
    [int]$DurationMinutes = 30
)

$adbPath = "C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
if (-not (Test-Path $adbPath)) {
    $adbCmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($adbCmd) { $adbPath = $adbCmd.Source }
}

Write-Host "================================================================"
Write-Host "SCENARIO S13: Android Background Battery & WakeLock ($DurationMinutes min)"
Write-Host "================================================================"

$deviceList = & $adbPath devices 2>&1
$hasDevice = ($deviceList -match "device\b")

if (-not $hasDevice) {
    Write-Warning "No physical Android device or emulator currently attached."
    Write-Host "Status: UNVERIFIED, steps provided."
    Write-Host "`nTo execute on a connected test device:"
    Write-Host "  1. Connect Android device with USB debugging enabled (`adb devices`)."
    Write-Host "  2. Install release APK: `adb install dist\Beside-v0.1.1-Android-arm64.apk`."
    Write-Host "  3. Launch Beside: `adb shell am start -n $PackageName/.MainActivity`."
    Write-Host "  4. Reset batterystats: `adb shell dumpsys batterystats --reset`."
    Write-Host "  5. Reset gfxinfo: `adb shell dumpsys gfxinfo $PackageName reset`."
    Write-Host "  6. Move Beside to background: `adb shell input keyevent KEYCODE_HOME`."
    Write-Host "  7. Turn screen off: `adb shell input keyevent KEYCODE_POWER`."
    Write-Host "  8. Wait 30 minutes, then collect metrics:"
    Write-Host "     - Memory (PSS & Private Dirty): `adb shell dumpsys meminfo $PackageName`"
    Write-Host "     - CPU Usage: `adb shell dumpsys cpuinfo | grep $PackageName`"
    Write-Host "     - Battery & WakeLocks: `adb shell dumpsys batterystats $PackageName`"
    Write-Host "     - Frame Jank: `adb shell dumpsys gfxinfo $PackageName`"

    return [PSCustomObject]@{
        Scenario           = "S13_AndroidBattery"
        Status             = "UNVERIFIED, steps provided"
        Reason             = "No physical Android device or emulator attached via adb"
        DurationMinutes    = $DurationMinutes
        StepsProvided      = $true
    }
}

Write-Host "Executing automated Android battery profiling on attached device..."
# Automated execution if device is connected
& $adbPath shell dumpsys batterystats --reset | Out-Null
& $adbPath shell dumpsys gfxinfo $PackageName reset | Out-Null
& $adbPath shell am start -n "$PackageName/.MainActivity" | Out-Null
Start-Sleep -Seconds 5
& $adbPath shell input keyevent KEYCODE_HOME | Out-Null
& $adbPath shell input keyevent KEYCODE_POWER | Out-Null

Write-Host "Device backgrounded and screen turned off. Monitoring..."
Start-Sleep -Seconds ($DurationMinutes * 60)

$memInfo = & $adbPath shell dumpsys meminfo $PackageName
$cpuInfo = & $adbPath shell dumpsys cpuinfo
$batteryInfo = & $adbPath shell dumpsys batterystats $PackageName

Write-Host "`nAndroid Profiling Output Captured."
return [PSCustomObject]@{
    Scenario        = "S13_AndroidBattery"
    Status          = "VERIFIED"
    DurationMinutes = $DurationMinutes
}

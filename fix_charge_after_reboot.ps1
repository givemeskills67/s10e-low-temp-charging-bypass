# Re-applies the temporary battery-temperature bypass after a reboot.
# Device: Samsung Galaxy S10e SM-G970F (beyond0lte), Android 12, G970FXXSGHWC2, kernel 4.14.113
# Requires: USB debugging enabled + authorized, screen unlocked.
# Usage: powershell -ExecutionPolicy Bypass -File .\fix_charge_after_reboot.ps1
$ErrorActionPreference = 'Stop'
$adb = Join-Path $PSScriptRoot 'platform-tools\adb.exe'
if (-not (Test-Path $adb)) {
    $cmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($cmd) { $adb = $cmd.Source } else { throw 'adb.exe not found. Put platform-tools next to this script or add adb to PATH.' }
}
$apkUrl = 'https://github.com/combeng6th/DirtyInit/releases/download/v1/DirtyInit.apk'
$apk = Join-Path $PSScriptRoot 'DirtyInit.apk'
$bin = Join-Path $PSScriptRoot 'dirtyinit'
$table = '/sys/class/power_supply/battery/batt_temp_table'
$value = "'500 480 -300 -250 500 480 -300 -250'"

if (-not (Test-Path $apk)) {
    Write-Host 'Downloading DirtyInit.apk from official GitHub release...'
    Invoke-WebRequest -Uri $apkUrl -OutFile $apk -UseBasicParsing
}
if (-not (Test-Path $bin)) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($apk)
    try {
        $entry = $zip.Entries | Where-Object { $_.FullName -eq 'assets/dirtyinit' } | Select-Object -First 1
        if (-not $entry) { throw 'assets/dirtyinit not found inside DirtyInit.apk' }
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $bin, $true)
    } finally { $zip.Dispose() }
}

& $adb wait-for-device | Out-Null
& $adb shell 'pm list packages | grep -q com.dirty.init' | Out-Null
if ($LASTEXITCODE -ne 0) { & $adb install -r $apk | Out-Null }

& $adb shell 'test -x /data/local/tmp/dirtyinit' | Out-Null
if ($LASTEXITCODE -ne 0) {
    & $adb push $bin /data/local/tmp/dirtyinit | Out-Null
    & $adb shell 'chmod 755 /data/local/tmp/dirtyinit' | Out-Null
}

$id = (& $adb shell 'cd /data/local/tmp; ./dirtyinit id 2>/dev/null' | Out-String)
if ($id -notmatch 'uid=0') {
    & $adb shell 'input keyevent 224; am start -n com.dirty.init/com.dirty.init.DirtyInitActivity' | Out-Null
    Start-Sleep -Seconds 2
    $xml = (& $adb shell 'uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; cat /sdcard/ui.xml' | Out-String)
    if ($xml -match 'text="EXECUTE EXPLOIT"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"') {
        $x = [int](([int]$Matches[1] + [int]$Matches[3]) / 2)
        $y = [int](([int]$Matches[2] + [int]$Matches[4]) / 2)
        & $adb shell "input tap $x $y" | Out-Null
    } else {
        throw 'Button EXECUTE EXPLOIT not found. Unlock the phone and keep DirtyInit on screen.'
    }
    $ok = $false
    for ($i = 0; $i -lt 15; $i++) {
        Start-Sleep -Seconds 2
        $log = (& $adb logcat -d -s DIRTY_FRAG:V | Out-String)
        if ($log -match 'PAGE CACHE MODIFIED') { $ok = $true; break }
        if ($log -match 'FATAL:') { break }
    }
    if (-not $ok) { throw 'Exploit did not report success. Check DirtyInit output/logcat.' }
    Start-Sleep -Seconds 1
}

& $adb shell 'dumpsys battery reset' | Out-Null
& $adb shell "cd /data/local/tmp; ./dirtyinit echo $value '>' $table" | Out-Null
& $adb shell "cd /data/local/tmp; ./dirtyinit echo 1 '>' /sys/class/power_supply/battery/batt_swelling_control" | Out-Null
Start-Sleep -Seconds 10
$status = (& $adb shell 'cat /sys/class/power_supply/battery/status; cat /sys/class/power_supply/battery/health; cat /sys/class/power_supply/battery/current_now; cat /sys/class/power_supply/battery/batt_current_event; cat /sys/class/power_supply/battery/batt_swelling_control' | Out-String).Trim()
Write-Host "Battery: $($status -replace '\s+', ' | ')"

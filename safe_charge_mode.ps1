# Switch the phone to safe slow charging while the battery thermistor is missing.
# Restores the kernel's ~300 mA low-temperature current cap (the low-temp warning returns).
# Requires the DirtyInit relay to be active (run fix_charge_after_reboot.ps1 first).
$ErrorActionPreference = 'Stop'
$adb = Join-Path $PSScriptRoot 'platform-tools\adb.exe'
if (-not (Test-Path $adb)) {
    $cmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($cmd) { $adb = $cmd.Source } else { throw 'adb.exe not found.' }
}
$id = (& $adb shell 'cd /data/local/tmp; ./dirtyinit id 2>/dev/null' | Out-String)
if ($id -notmatch 'uid=0') { throw 'DirtyInit relay is not active. Run fix_charge_after_reboot.ps1 first (needs unlocked screen + authorized ADB).' }
& $adb shell "cd /data/local/tmp; ./dirtyinit echo 0 '>' /sys/class/power_supply/battery/batt_swelling_control" | Out-Null
Start-Sleep -Seconds 10
$out = (& $adb shell 'cat /sys/class/power_supply/battery/status; cat /sys/class/power_supply/battery/current_now; cat /sys/class/power_supply/battery/batt_current_event; cat /sys/class/power_supply/battery/batt_swelling_control' | Out-String).Trim()
Write-Host "Battery: $($out -replace '\s+', ' | ')"

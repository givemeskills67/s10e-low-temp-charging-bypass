# Galaxy S10e (SM-G970F): bypass "temperature too low" charging lock without root or data wipe

Tested on:
- Samsung Galaxy S10e **SM-G970F** (`beyond0lte`, Exynos 9820)
- Android 12, One UI 4.1
- Build **G970FXXSGHWC2** (security patch 2023-03-01)
- Kernel **4.14.113-25257816** (non-GKI)
- Bootloader locked, no root, SELinux Enforcing

> Temporary, non-destructive workaround. It does not repair the hardware and disappears on reboot.

## Problem

The wireless charging coil / NFC flex was torn off. The battery NTC thermistor is part of that flex, so the battery temperature line became open-circuit.

Symptoms:
- `dumpsys battery`: `temperature: -200` (-20.0 °C), `health: 7` (Cold), `status: 4` (Not charging), `level: 1`
- `/sys/class/power_supply/battery/batt_temp` = `-200`
- Error: charging stopped / charging paused because temperature is too low
- Phone stays on only from USB power, battery does not charge

The Samsung battery driver (`drivers/battery_v2/sec_battery.c`) blocks charging when `battery->temperature <= temp_low_threshold`. Default thresholds from `battery_data_beyond0lte_common.dtsi`:
- `temp_low_threshold_normal = 0` (0.0 °C)
- `temp_low_recovery_normal = 20` (2.0 °C)

Open sensor = -20.0 °C → always below threshold → `COLD` / `Not charging`.

## What did NOT work (stock, no root)

- `adb shell dumpsys battery set temp 310` / `set -f ac 1`: changes only Android BatteryService values; kernel still reports `Cold` / `Not charging`, current stays ~0.
- Direct sysfs write as `shell`: `echo ... > /sys/class/power_supply/battery/batt_temp_table` → `Permission denied` (owner `system:radio`, 0664; shell UID 2000).
- `batt_tune_temp_low_normal` / `batt_tune_temp_low_rec_normal` nodes are absent in the production kernel (`CONFIG_ENG_BATTERY_CONCEPT` off).
- `su` absent; `adb root` fails (`adbd cannot run as root in production builds`).
- DirtyFrag/DFRoot prebuilt modules: GKI 5.10+ only, not supported on non-GKI 4.14.
- Root My Galaxy payload list: no SM-G970F payload.
- Download mode charging: anecdotally slow; not used in this fix.
- Unlocking bootloader + Magisk works but wipes data and trips Knox, so it was rejected.

## Working fix: DirtyInit (temporary, no unlock, no wipe)

Tool: [combeng6th/DirtyInit](https://github.com/combeng6th/DirtyInit) (GPL, official release v1)
It exploits DirtyFrag / CVE-2026-43284 (XFRM ESP page-cache write) via public `IpSecManager` APIs, dynamically patches `~LogMessage` in `libbase.so` in page cache, and hooks `init` to expose an init-namespace relay socket accessible over ADB. No KMI kernel module is needed, so non-GKI 4.14 is not blocked by the DirtyFrag loader's 5.10+ module list.

### Prerequisites

- USB debugging enabled and ADB authorized (or wireless debugging)
- Screen unlocked
- Phone connected and powered (it may sit at 1%; USB power keeps it alive)

### Steps

```powershell
$adb = "C:\path\to\platform-tools\adb.exe"
$apk = "DirtyInit.apk"   # https://github.com/combeng6th/DirtyInit/releases/download/v1/DirtyInit.apk
$bin = "dirtyinit"       # extracted from APK assets/dirtyinit

adb devices
adb install -r $apk
adb push $bin /data/local/tmp/dirtyinit
adb shell chmod 755 /data/local/tmp/dirtyinit

adb shell am start -n com.dirty.init/com.dirty.init.DirtyInitActivity
```

Tap **EXECUTE EXPLOIT** in the app. Wait for logcat:

```powershell
adb logcat -d -s DIRTY_FRAG:V | Select-String "PAGE CACHE MODIFIED"
```

Expected: `*** PAGE CACHE MODIFIED — PAYLOAD DEPLOYED ***`, `Total time: ...ms`.

Then verify init-namespace root and read current state:

```powershell
adb shell "cd /data/local/tmp; ./dirtyinit id"
adb shell "cd /data/local/tmp; ./dirtyinit getenforce"
adb shell "cd /data/local/tmp; ./dirtyinit cat /sys/class/power_supply/battery/batt_temp_table"
adb shell "cd /data/local/tmp; ./dirtyinit cat /sys/class/power_supply/battery/batt_temp"
```

Expected: `uid=0(root) ... context=u:r:init:s0`, `Enforcing`, `batt_temp_table` default `500 480 0 20 500 480 0 20`, `batt_temp` = `-200`.

Apply the bypass:

```powershell
# 1. Move low-temperature block/recovery thresholds to -30.0 C / -25.0 C
adb shell "cd /data/local/tmp; ./dirtyinit echo '500 480 -300 -250 500 480 -300 -250' '>' /sys/class/power_supply/battery/batt_temp_table"

# 2. Disable low-temperature "swelling" current limiting (otherwise capped ~300 mA and low-temp slow-charge notification stays)
adb shell "cd /data/local/tmp; ./dirtyinit echo 1 '>' /sys/class/power_supply/battery/batt_swelling_control"

# 3. Remove any framework dumpsys battery override and let BatteryService show real state
adb shell dumpsys battery reset
```

Wait ~10-20 s, then verify:

```powershell
adb shell "cat /sys/class/power_supply/battery/status; cat /sys/class/power_supply/battery/health; cat /sys/class/power_supply/battery/current_now; cat /sys/class/power_supply/battery/batt_current_event; cat /sys/class/power_supply/battery/batt_swelling_control"
adb shell dumpsys battery
```

Expected on USB port:
- kernel: `Charging`, `Good`, current roughly 400-450 mA (PC USB limit), `batt_current_event = 0`, `batt_swelling_control = 1`
- `dumpsys battery`: `status: 2`, `health: 2`, `batteryCurrentEvent: 0`, `current now` ~400-450 mA, charge counter increasing
- low-temperature slow-charge notification absent

Note: `dumpsys battery` temperature remains `-200` because the physical sensor is still missing. That is expected; charging works. Do NOT use `dumpsys battery set temp ...` as a "fix": it freezes the whole BatteryService state (level/charge counter/current event stop updating) and can leave a stale low-temperature notification. If used, always `dumpsys battery reset`.

### After reboot

Everything resets (page-cache patch, thresholds, swelling control). Re-run: install/launch DirtyInit -> EXECUTE EXPLOIT -> apply commands 1-3. A helper script is included: `fix_charge_after_reboot.ps1`.

### Undo

- `dumpsys battery reset`
- `echo 0 > /sys/class/power_supply/battery/batt_swelling_control` (via dirtyinit) and/or simply reboot (page cache + sysfs settings are reset)
- `adb uninstall com.dirty.init`
- `adb shell rm /data/local/tmp/dirtyinit`
- Reboot is the clean reset; no partition or persistent system change is made.

## Why it works (short)

1. DirtyInit uses CVE-2026-43284 page-cache write to overwrite `~LogMessage` in `/apex/com.android.base/lib64/libbase.so` in RAM.
2. Next init log call runs the payload and forks a relay socket `@dfi_init`; ADB shell connects via `dirtyinit` and executes built-in commands in `u:r:init:s0` / uid 0.
3. Writing `batt_temp_table` lowers the kernel's cold thresholds below -20 °C; kernel recovers from `Cold` to `Good` after a few monitor cycles.
4. Writing `batt_swelling_control=1` disables `SEC_BAT_CURRENT_EVENT_LOW_TEMP_SWELLING` current reduction (default caps charge current at 300 mA below 5 °C) and its SystemUI slow-charging notification.
5. `dumpsys battery reset` unfreezes framework BatteryService so the level/current update normally.

## Overheating after the bypass (important)

Because the battery thermistor is physically missing, the kernel always reads `batt_temp = -200`. Lowering `batt_temp_table` makes it charge, but it also means:
- the high-temperature battery cutoffs (`50 / 48 °C`) can never trigger - the phone cannot see real battery heat;
- `batt_swelling_control = 1` removes the low-temperature current cap, so a wall fast charger can push much more current than the 300 mA cap.

Likely causes of overheating: missing battery temp feedback + fast charger / high current, plus an aged battery (`mSavedBatteryAsoc: 74` in `dumpsys battery`), CPU/GPU load while charging, case/ambient heat.

Safe options:
1. **Slow charge only while the sensor is missing.** Write `0` instead of `1` to `batt_swelling_control` to restore the ~300 mA low-temperature current cap (safe, but the "slow charging because cold" notification comes back). Or use PC USB / a 5 V 0.5-1 A charger with the screen off, no gaming, case removed. Do not use fast charging unattended; stop if the back gets hot, swollen or smells.
2. **True permanent fix (no root, no wipe):** replace the wireless charging coil / NFC flex with its NTC thermistor, or solder a proper NTC thermistor back to the pads. This restores real battery temperature, gives high/low temperature protection back and makes charging work from boot. A fixed resistor keeps charging permanent but still leaves the phone blind to battery heat.
3. **Permanent software root (requires bootloader unlock -> full data wipe + Knox trip, backup/restore needed):** Magisk/KernelSU boot script writes `batt_temp_table` and `batt_swelling_control` at boot and can add a thermal guard using the charger/USB/CPU temperature sensors. This is not a no-wipe option.
4. There is no known no-root/no-wipe way to make this survive a reboot: DirtyInit modifies RAM page cache only. A PC-side startup script can re-apply it automatically while the phone stays connected to that PC, but it is not standalone.

## Safety / limitations

- The battery temperature sensor is physically missing. **High-temperature battery protection is effectively disabled too** because the driver always sees -20 °C. Charge slowly/monitored, do not leave unattended, do not game while charging, stop if the phone gets hot, swollen, or smells unusual.
- DirtyInit is a kernel page-cache exploit; a wrong run can crash/reboot (a reboot restores stock RAM state; no data wipe). It does not unlock the bootloader or disable verified boot.
- Works because Android 12 on this device still has the CVE-2026-43284 xfrm-ESP bug (SPL 2023-03-01 is older than the 2026-11-05 fix). It will stop working if the kernel/firmware is updated/patched.
- Only use on a device you own; do not use to bypass locks, FRP, or someone else's device.
- Backup important data first anyway.
- Replacing the wireless charging coil/NFC flex (with its NTC thermistor) or soldering the correct NTC back is the real repair; this is a temporary workaround.

## Credits / references

- DirtyInit by combeng6th: https://github.com/combeng6th/DirtyInit
- DirtyFrag / CVE-2026-43284: https://github.com/mitschud/DirtyFrag , https://github.com/diabl0w/DFRoot , https://github.com/V4bel/dirtyfrag
- Samsung Exynos 9820 kernel source mirror: https://github.com/devkingsteam/Galaxy-S10
- Related S10 low-temp case study: https://github.com/DNIMUZ/s10-low-temp-charging-fix
- XDA threads: Samsung temperature too low / thermistor on wireless coil
- Special thanks to the DirtyInit authors and the temporary-root community.

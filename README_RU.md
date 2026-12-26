# Galaxy S10e (SM-G970F): обход блокировки зарядки «температура слишком низкая» без root и стирания данных

Проверено на:
- Samsung Galaxy S10e **SM-G970F** (`beyond0lte`, Exynos 9820)
- Android 12, One UI 4.1
- Сборка **G970FXXSGHWC2** (патч безопасности 2023-03-01)
- Ядро **4.14.113-25257816** (non-GKI)
- Загрузчик заблокирован, root нет, SELinux Enforcing

> Временный обход без изменения разделов и без стирания данных. Он не ремонтирует железо и слетает после перезагрузки.

## Проблема

Оторвалась катушка беспроводной зарядки / шлейф NFC. На этом шлейфе расположен NTC-термистор батареи, поэтому линия температуры батареи стала разомкнутой.

Симптомы:
- `dumpsys battery`: `temperature: -200` (−20.0 °C), `health: 7` (Cold), `status: 4` (Not charging), `level: 1`
- `/sys/class/power_supply/battery/batt_temp` = `-200`
- Ошибка: зарядка остановлена/приостановлена из-за слишком низкой температуры
- Телефон работает только от USB, аккумулятор не заряжается

Драйвер Samsung (`drivers/battery_v2/sec_battery.c`) блокирует зарядку при `battery->temperature <= temp_low_threshold`. Значения по умолчанию из `battery_data_beyond0lte_common.dtsi`:
- `temp_low_threshold_normal = 0` (0.0 °C)
- `temp_low_recovery_normal = 20` (2.0 °C)

Оборванный датчик = −20 °C → всегда ниже порога → `COLD` / `Not charging`.

## Что НЕ сработало (сток, без root)

- `adb shell dumpsys battery set temp 310` / `set -f ac 1`: меняет только значения Android BatteryService; ядро всё равно `Cold` / `Not charging`, ток около 0.
- Прямая запись в sysfs от `shell`: `echo ... > /sys/class/power_supply/battery/batt_temp_table` → `Permission denied` (владелец `system:radio`, 0664; shell UID 2000).
- Узлы `batt_tune_temp_low_normal` / `batt_tune_temp_low_rec_normal` в production-ядре отсутствуют (`CONFIG_ENG_BATTERY_CONCEPT` выключен).
- `su` нет; `adb root` отвечает `adbd cannot run as root in production builds`.
- DirtyFrag/DFRoot: готовые модули только для GKI 5.10+, non-GKI 4.14 не поддерживается.
- Root My Galaxy: payload под SM-G970F отсутствует.
- Зарядка в Download mode: по отзывам очень медленная; в этом фиксе не использовалась.
- Разблокировка загрузчика + Magisk работает, но стирает данные и срабатывает Knox — отклонено.

## Рабочий фикс: DirtyInit (временно, без разблокировки и без стирания)

Инструмент: [combeng6th/DirtyInit](https://github.com/combeng6th/DirtyInit) (GPL, официальный release v1).
Использует DirtyFrag / CVE-2026-43284 (запись в page cache через XFRM ESP) через публичный `IpSecManager`, динамически патчит `~LogMessage` в `libbase.so` в page cache и перехватывает `init`, поднимая сокет-релей `@dfi_init`, доступный через ADB. KMI-модуль не требуется, поэтому ограничение DirtyFrag «только GKI 5.10+» здесь не мешает.

### Что нужно

- Включённая и разрешённая отладка по USB (или отладка по Wi-Fi)
- Разблокированный экран
- Подключённый телефон (может висеть на 1%; USB-питания хватает)

### Шаги

```powershell
$adb = "C:\path\to\platform-tools\adb.exe"
$apk = "DirtyInit.apk"   # https://github.com/combeng6th/DirtyInit/releases/download/v1/DirtyInit.apk
$bin = "dirtyinit"       # достаётся из APK: assets/dirtyinit

adb devices
adb install -r $apk
adb push $bin /data/local/tmp/dirtyinit
adb shell chmod 755 /data/local/tmp/dirtyinit
adb shell am start -n com.dirty.init/com.dirty.init.DirtyInitActivity
```

В приложении нажать **EXECUTE EXPLOIT**. Дождаться в logcat:

```powershell
adb logcat -d -s DIRTY_FRAG:V | Select-String "PAGE CACHE MODIFIED"
```

Должно появиться: `*** PAGE CACHE MODIFIED — PAYLOAD DEPLOYED ***`.

Проверить init-shell и исходное состояние:

```powershell
adb shell "cd /data/local/tmp; ./dirtyinit id"
adb shell "cd /data/local/tmp; ./dirtyinit getenforce"
adb shell "cd /data/local/tmp; ./dirtyinit cat /sys/class/power_supply/battery/batt_temp_table"
adb shell "cd /data/local/tmp; ./dirtyinit cat /sys/class/power_supply/battery/batt_temp"
```

Ожидается: `uid=0(root) ... context=u:r:init:s0`, `Enforcing`, таблица по умолчанию `500 480 0 20 500 480 0 20`, `batt_temp` = `-200`.

Применить обход:

```powershell
# 1. Сдвинуть пороги низкой температуры на -30.0 C / -25.0 C
adb shell "cd /data/local/tmp; ./dirtyinit echo '500 480 -300 -250 500 480 -300 -250' '>' /sys/class/power_supply/battery/batt_temp_table"

# 2. Отключить low-temp swelling ограничение тока (иначе ток режется до ~300 мА и висит уведомление о медленной зарядке из-за холода)
adb shell "cd /data/local/tmp; ./dirtyinit echo 1 '>' /sys/class/power_supply/battery/batt_swelling_control"

# 3. Снять override BatteryService, чтобы уровень/ток обновлялись
adb shell dumpsys battery reset
```

Подождать 10–20 с и проверить:

```powershell
adb shell "cat /sys/class/power_supply/battery/status; cat /sys/class/power_supply/battery/health; cat /sys/class/power_supply/battery/current_now; cat /sys/class/power_supply/battery/batt_current_event; cat /sys/class/power_supply/battery/batt_swelling_control"
adb shell dumpsys battery
```

Ожидается на USB-порту ПК:
- ядро: `Charging`, `Good`, ток ~400–450 мА (лимит порта ПК), `batt_current_event = 0`, `batt_swelling_control = 1`
- `dumpsys battery`: `status: 2`, `health: 2`, `batteryCurrentEvent: 0`, `current now` ~400–450 мА, charge counter растёт
- уведомления о медленной зарядке из-за низкой температуры нет

Важно: `dumpsys battery` по-прежнему показывает температуру `-200`, потому что датчик физически отсутствует — это нормально, зарядка идёт. НЕ используйте `dumpsys battery set temp ...` как «фикс»: он замораживает всё состояние BatteryService (уровень/счётчик/событие перестают обновляться) и может оставить старое уведомление. Если использовали — обязательно `dumpsys battery reset`.

### После перезагрузки

Всё сбрасывается (патч page cache, пороги, swelling control). Нужно повторить: DirtyInit → EXECUTE EXPLOIT → команды 1–3. В комплекте скрипт `fix_charge_after_reboot.ps1`.

### Откат

- `dumpsys battery reset`
- `echo 0 > /sys/class/power_supply/battery/batt_swelling_control` (через dirtyinit) и/или просто перезагрузка
- `adb uninstall com.dirty.init`
- `adb shell rm /data/local/tmp/dirtyinit`
- Перезагрузка — чистый сброс; разделы и системные файлы не меняются.

## Почему это работает

1. DirtyInit через CVE-2026-43284 патчит `~LogMessage` в `/apex/com.android.base/lib64/libbase.so` в оперативной памяти (page cache).
2. Следующий вызов лога в `init` запускает payload и создаёт relay-сокет `@dfi_init`; ADB-шелл через `dirtyinit` выполняет встроенные команды в `u:r:init:s0` / uid 0.
3. Запись `batt_temp_table` опускает холодные пороги ядра ниже −20 °C; через несколько циклов мониторинга `Cold` меняется на `Good`.
4. Запись `batt_swelling_control=1` отключает `SEC_BAT_CURRENT_EVENT_LOW_TEMP_SWELLING` (ограничение тока до 300 мА ниже 5 °C) и связанное уведомление SystemUI.
5. `dumpsys battery reset` размораживает BatteryService, и уровень/ток снова обновляются.

## Перегрев после обхода (важно)

Датчик температуры батареи физически отсутствует, ядро всегда видит `batt_temp = -200`. После снижения `batt_temp_table` зарядка идёт, но:
- верхние пороги защиты (50 / 48 °C) никогда не сработают — телефон не видит реальный нагрев батареи;
- `batt_swelling_control = 1` убирает ограничение тока по низкой температуре, поэтому быстрая зарядка от розетки может дать большой ток.

Вероятные причины перегрева: нет обратной связи по температуре батареи + быстрая зарядка/большой ток; изношенный аккумулятор (`mSavedBatteryAsoc: 74` в `dumpsys battery`); нагрузка CPU/GPU во время зарядки; чехол/жара в помещении.

Что делать:
1. **Пока датчика нет — только медленная зарядка.** Записать `0` вместо `1` в `batt_swelling_control` — вернётся ограничение тока ~300 мА (безопасно, но вернётся уведомление о медленной зарядке из-за холода). Либо порт ПК / 5 В 0.5–1 А, экран выключен, без игр, чехол снять. Не оставлять быструю зарядку без присмотра; прекращать при нагреве/вздутии/запахе.
2. **Настоящий постоянный ремонт без root и без стирания:** заменить катушку беспроводной зарядки / NFC-шлейф с NTC-термистором или впаять правильный NTC обратно. Вернётся реальная температура, защита от перегрева и зарядка с загрузки без эксплойта. Постоянный резистор сделает зарядку постоянной, но телефон всё равно не будет видеть нагрев батареи.
3. **Постоянный root (разблокировка загрузчика → полное стирание данных + Knox, нужен бэкап):** Magisk/KernelSU boot-скрипт пишет `batt_temp_table` и `batt_swelling_control` при загрузке и может добавить термозащиту по датчикам зарядника/USB/CPU. Это не вариант без потери данных.
4. Способа сделать это без root и без стирания данных так, чтобы выжило после перезагрузки, нет: DirtyInit меняет только page cache в RAM. Скрипт на ПК может автоматически применять фикс при включении, пока телефон подключён к этому ПК, но это не автономно.

## Безопасность и ограничения

- Датчик температуры батареи физически отсутствует. **Защита от перегрева тоже фактически не работает**, драйвер всегда видит −20 °C. Заряжать медленно и под присмотром, не оставлять без присмотра, не играть во время зарядки, прекращать при нагреве/вздутии/запахе.
- DirtyInit — эксплойт ядра (page cache); неудачный запуск может вызвать падение/перезагрузку (перезагрузка возвращает стоковое состояние RAM, данные не стираются). Загрузчик не разблокируется.
- Работает, потому что в Android 12 на этом устройстве ещё есть уязвимость CVE-2026-43284 (патч 2023-03-01 старее исправления 2026-11-05). После обновления прошивки/ядра может перестать работать.
- Только для собственного устройства; не для обхода блокировок/FRP/чужих телефонов.
- Важные данные всё равно сначала сохранить.
- Настоящий ремонт — замена шлейфа катушки/NFC с термистором или впайка правильного NTC обратно; это временный обход.

## Благодарности / ссылки

- DirtyInit (combeng6th): https://github.com/combeng6th/DirtyInit
- DirtyFrag / CVE-2026-43284: https://github.com/mitschud/DirtyFrag , https://github.com/diabl0w/DFRoot , https://github.com/V4bel/dirtyfrag
- Исходники ядра Exynos 9820: https://github.com/devkingsteam/Galaxy-S10
- Похожий разбор S10: https://github.com/DNIMUZ/s10-low-temp-charging-fix
- XDA: треды про «temperature too low» и термистор на катушке

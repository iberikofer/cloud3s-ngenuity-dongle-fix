# 🎧 cloud3s-ngenuity-dongle-fix

Automatic **HyperX Cloud III S Wireless** ([headset website](https://row.hyperx.com/products/hyperx-cloud-iii-s-wireless-gaming-headset)) headset link monitor for Windows that fixes high CPU usage, background crashes, ghost tray icons, and hanging helper services caused by **HyperX NGENUITY 3 BETA** when using the 2.4 GHz USB dongle.

> 🌐 **Language:** English below · [Українською нижче](#-cloud3s-ngenuity-dongle-fix-українська-версія)

---

## 🛠️ Problems This Script Solves

When using the **HyperX Cloud III S Wireless** with the 2.4 GHz USB dongle (`VID_03F0&PID_06BE`) and **NGENUITY 3 BETA**:

1. **📡 Dongle stays "connected" even when the headset is off:** Windows keeps the USB dongle and its audio endpoints in `OK` state at all times, so standard PnP/USB watchers cannot tell whether the headset itself is actually powered on.
2. **🔥 High CPU usage & power drain:** `ngenuity3-srv-audio-engine.exe` in NGENUITY 3 BETA (observed on v1.7.0.0) can spin continuously (~25-30% CPU / *Very high* power usage) even when the headset is off or Mic Monitoring is disabled.
3. **👻 Orphaned services & ghost tray icons:** When `NGENUITY3.exe` freezes (*not responding* / `Application Hang`) or gets force-closed, its 3 helper processes (`ngenuity3-srv-audio-engine`, `ngenuity3-srv-communication-hub`, `ngenuity3-srv-light-engine`) keep running indefinitely and leave duplicate ghost icons in the system tray.
4. **🙌 No manual launch/cleanup routine:** You no longer have to open NGENUITY manually every time you connect the headset or hunt down CPU- and power-hungry leftover processes when you turn it off.

> [!NOTE]
> This script is built specifically for **NGENUITY 3 BETA**. In my experience connecting via the dongle, you **must** click **"Switch to Cloud III S"** every time you power on the headset because without it the headset will not connect to the dongle — and I assume other users of the BETA version run into the same behavior.

## ⚙️ How It Works

The script uses the native Windows HID API (`kernel32.dll` + `hid.dll` + `setupapi.dll`) via an embedded C# helper (`Add-Type`) inside **a single `.ps1` file** — **no Python, drivers, `.exe` builds, or third-party packages required**.

1. **💤 Zero idle load when unplugged:** Uses `Win32_DeviceChangeEvent` to react immediately when the USB dongle is plugged in or removed.
2. **🔌 Dynamic USB port detection:** Finds the Cloud III S Wireless vendor-specific HID interface (`VID_03F0&PID_06BE`, `UsagePage = 0x01C0`, `Usage = 0x0001`, 64-byte reports) across any USB port.
3. **🔄 Shared HID polling (every 15 seconds):** Opens the interface in shared read/write mode (`FILE_SHARE_READ | FILE_SHARE_WRITE`) so it works safely alongside a running `NGENUITY3.exe`, and sends a **read-only GET** request (`0C 02 03 01 00 02`) to check the headset wireless link state:
   - `byte[6] == 0x02` → 🟢 Headset is **ON** and linked → launches `NGENUITY3.exe` after a short 3-second settle delay.
   - `byte[6] == 0x00` or `0xFF` → 🔴 Headset is **OFF** / asleep → after 2 consecutive checks, closes `NGENUITY3.exe` and kills all 3 `ngenuity3-srv-*` services.
   - Transient timeouts (`ReadError`) are ignored so temporary RF glitches do not accidentally close the app.
4. **🧹 Orphan & ghost tray icon cleanup:** If `NGENUITY3.exe` exits or crashes while the headset is on, any lingering `ngenuity3-srv-*` helpers are automatically terminated after 2 consecutive checks. After closing processes, the script sweeps the classic Windows notification tray (`ToolbarWindow32`) to remove dead ghost icons so you don't end up with duplicate icons on relaunch. *(On Windows 11 22H2+, the hidden overflow flyout uses XAML, so only the visible tray area can be swept via classic messages.)*

**⚡ Resource usage:** ~0.0-0.1% CPU and ~50-70 MB RAM (a single PowerShell host).

> 🔍 Protocol reference: [Tomlacko/cloud3s-web-control](https://github.com/Tomlacko/cloud3s-web-control) and [Sapd/HeadsetControl#486](https://github.com/Sapd/HeadsetControl/issues/486). Read-only `GET 0x02` behavior was verified directly on Windows with Cloud III S Wireless.

## ✨ Why This Script? (vs. Alternatives)

Most community tools for this headset aim to **replace** NGENUITY completely rather than tame it:

| Tool | What it does | When to pick it |
| :--- | :--- | :--- |
| **[cloud3s-web-control](https://github.com/Tomlacko/cloud3s-web-control)** | Browser (WebHID) / Python CLI configurator & raw log tester | You want to uninstall NGENUITY completely |
| **[hyperx-battery-logger](https://github.com/OZX-OG/hyperx-battery-logger)** | Python battery & charging history logger | You only want battery tracking |
| **[HyperHeadset](https://github.com/LennardKittner/HyperHeadset)** | Rust tray app for battery, mute key, and EQ (mainly Linux) | You want a cross-platform NGENUITY replacement |
| **HyperXAudioGuard** | Blocks NGENUITY virtual audio endpoints & fixes audio routing | You hit broken audio routing after sleep/disconnect |
| **Typical PnP scripts** | Check `Get-PnpDevice` / `Win32_SoundDevice` | Doesn't detect Cloud III S power state (dongle always stays `OK`) |
| **This script** | All-in-one `.ps1` fix: real headset ON/OFF detection via dongle, auto-launch/close of **NGENUITY 3 BETA**, killing orphaned `ngenuity3-srv-*` services, and tray icon cleanup | You want to **keep NGENUITY 3 BETA** running only when needed — with one script fixing its CPU drain, hangs, and leftover icons |

---

## 📋 Requirements

- 🪟 Windows 10 or Windows 11 (64-bit)
- 💻 **Windows PowerShell 5.1** (built into Windows) **or** **PowerShell 7+** — both are supported
- 🎧 HyperX Cloud III S Wireless (2.4 GHz USB dongle `VID_03F0&PID_06BE`)
- 🎛️ HyperX NGENUITY 3 BETA installed

> ℹ️ Note: Bluetooth connection is not supported by NGENUITY 3 BETA, so this script only monitors the 2.4 GHz USB dongle.

---

## 🚀 Installation & Configuration

### 1. Edit the path to `NGENUITY3.exe`

Open `hyperx-dongle.ps1` and set `$AppPath` to your local installation path:

```powershell
$AppPath = "C:\Path\To\NGENUITY3.exe"
```

### 2. Optional tuning

At the top of `hyperx-dongle.ps1`:

| Variable | Default | Description |
| :--- | :---: | :--- |
| `$PollIntervalSeconds` | `15` | ⏱️ Seconds between HID link checks when dongle is plugged in. |
| `$HeadsetConnectDelaySeconds` | `3` | ⏳ Wait time after headset powers ON before launching `NGENUITY3.exe`. |
| `$OffCheckThreshold` | `2` | 🔁 Consecutive `OFF` checks required before closing NGENUITY3. |
| `$OrphanCheckThreshold` | `2` | 🧹 Consecutive checks without `NGENUITY3.exe` before killing leftover `ngenuity3-srv-*` processes. |

### 3. Disable NGENUITY's own autostart

Turn off auto-launch inside NGENUITY settings (or Windows Startup Apps) so only this script controls when it runs.

### 4. Run manually (test)

```powershell
powershell.exe -WindowStyle Hidden -ExecutionPolicy Bypass -File ".\hyperx-dongle.ps1"
```

### 5. Autostart via Windows Task Scheduler

1. Press <kbd>Win</kbd> + <kbd>R</kbd>, type `taskschd.msc`, press **Enter**.
2. Click **Create Task...**
3. 📌 **General tab:**
   - Name: `Cloud3S NGENUITY Dongle Fix`
   - Optionally check **Run with highest privileges** 🛡️ *(I have this enabled)* if NGENUITY requires it.
4. ⏰ **Triggers tab:**
   - Click **New...** → **At log on**.
5. ⚡ **Actions tab:**
   - Action: `Start a program`
   - Program/script: `powershell.exe`
   - Add arguments: `-WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Path\To\hyperx-dongle.ps1"`
   - Start in: `C:\Path\To\`
6. 🔋 **Conditions tab:**
   - Uncheck **Start the task only if the computer is on AC power**.
7. ✅ Click **OK** to save.

---

## ⚠️ Disclaimer

This is an unofficial community workaround not affiliated with HP or HyperX. It sends only read-only HID `GET` commands (`0x01`) and never writes settings or firmware data to your headset or dongle.

---

## 🇺🇦 cloud3s-ngenuity-dongle-fix (Українська версія)

Автоматичний скрипт-монітор підключення навушників **HyperX Cloud III S Wireless** ([сторінка навушників](https://row.hyperx.com/products/hyperx-cloud-iii-s-wireless-gaming-headset)) для Windows, який вирішує проблему високого навантаження на процесор, зависань, «мертвих» значків у треї та «осиротілих» фонових сервісів **HyperX NGENUITY 3 BETA** під час роботи через 2.4 ГГц USB-донгл.

---

### 🛠️ Які проблеми вирішує скрипт

Під час використання **HyperX Cloud III S Wireless** через USB-донгл (`VID_03F0&PID_06BE`) з **NGENUITY 3 BETA**:

1. **📡 Донгл завжди «підключений», навіть коли навушники вимкнені:** Windows тримає USB-донгл та аудіопристрої у стані `OK`, тому звичайні скрипти через PnP/USB не можуть зрозуміти, чи увімкнені самі навушники.
2. **🔥 Високе навантаження на CPU та енергоспоживання:** сервіс `ngenuity3-srv-audio-engine.exe` у NGENUITY 3 BETA (помічено на версії `1.7.0.0`) здатен постійно забирати ~25-30% процесора (*Very high* power usage) навіть тоді, коли навушники вимкнені або `Mic Monitoring` вимкнений.
3. **👻 Завислі сервіси та дублікати значків у треї:** коли `NGENUITY3.exe` зависає (*not responding* / `Application Hang`) або примусово закривається, три його сервіси (`ngenuity3-srv-audio-engine`, `ngenuity3-srv-communication-hub`, `ngenuity3-srv-light-engine`) лишаються працювати годинами, а в треї лишаються «мертві» іконки (які плодяться при повторному запуску).
4. **🙌 Без ручного запуску й закриття:** більше не потрібно щоразу вручну відкривати програму при підключенні навушників або закривати саму програму й залишкові процеси, що навантажують CPU та батарею.

> [!NOTE]
> Скрипт зроблений саме під **NGENUITY 3 BETA**. З мого досвіду підключення через донгл, кнопку **"Switch to Cloud III S"** потрібно обов'язково натискати щоразу при увімкненні навушників, бо без цього кліка навушники не підключаться до донгла - думаю, у інших користувачів БЕТА-версії застосунку поведінка така сама.

### ⚙️ Як це працює

Скрипт звертається напряму до штатного Windows HID API (`kernel32.dll`, `hid.dll`, `setupapi.dll`) через вбудований C#-клас (`Add-Type`) у **одному `.ps1`-файлі** - **без Python, драйверів, `.exe`-білдів чи сторонніх пакетів**.

1. **💤 Нульове навантаження без донгла:** підписка на `Win32_DeviceChangeEvent` миттєво реагує на вставлення або виймання USB-донгла.
2. **🔌 Динамічний пошук USB-порту:** сам знаходить інтерфейс Cloud III S Wireless (`VID_03F0&PID_06BE`, `UsagePage = 0x01C0`, `Usage = 0x0001`, 64-байтні пакети) у будь-якому USB-порту.
3. **🔄 Спільне HID-опитування (раз на 15 секунд):** відкриває інтерфейс у спільному режимі (`FILE_SHARE_READ | FILE_SHARE_WRITE`), тому не заважає запущеному `NGENUITY3.exe`, і шле **read-only GET-запит** (`0C 02 03 01 00 02`):
   - `byte[6] == 0x02` → 🟢 навушники **увімкнені** й підключені → чекає 3 с і запускає `NGENUITY3.exe`.
   - `byte[6] == 0x00` або `0xFF` → 🔴 навушники **вимкнені** / сплять → після 2 послідовних перевірок закриває `NGENUITY3.exe` і завершує всі 3 `ngenuity3-srv-*`.
   - Тимчасові таймаути (`ReadError`) ігноруються, щоб випадковий збій сигналу не закрив програму.
4. **🧹 Очищення «сиріт» і значків трею:** якщо `NGENUITY3.exe` закрився чи впав, поки навушники увімкнені, скрипт після 2 перевірок автоматично прибиває залишки `ngenuity3-srv-*`. Після завершення процесів скрипт оновлює класичний трей Windows (`ToolbarWindow32`), щоб прибирати «мертві» значки й не плодити дублікати. *(На Windows 11 22H2+ приховане меню переповнення використовує XAML, тому класичне очищення працює для видимої частини трею.)*

**⚡ Витрати ресурсів:** ~0.0-0.1% CPU та ~50-70 МБ RAM.

> 🔍 Протокол взято з відкритих проєктів [Tomlacko/cloud3s-web-control](https://github.com/Tomlacko/cloud3s-web-control) та [Sapd/HeadsetControl#486](https://github.com/Sapd/HeadsetControl/issues/486) і перевірено на реальній гарнітурі Cloud III S Wireless.

### ✨ Чим відрізняється від альтернатив

Більшість утиліт для цієї гарнітури намагаються **замінити** NGENUITY, а не приборкати її:

| Інструмент | Що робить | Коли краще обрати |
| :--- | :--- | :--- |
| **[cloud3s-web-control](https://github.com/Tomlacko/cloud3s-web-control)** | Веб-інструмент (WebHID) / Python CLI для налаштувань і логів | Хочете повністю видалити NGENUITY |
| **[hyperx-battery-logger](https://github.com/OZX-OG/hyperx-battery-logger)** | Python-логер батареї та зарядки | Потрібна лише історія заряду |
| **[HyperHeadset](https://github.com/LennardKittner/HyperHeadset)** | Rust-клієнт у треї (батарея, mute, EQ; переважно Linux) | Потрібна кросплатформна заміна NGENUITY |
| **HyperXAudioGuard** | Блокує віртуальні аудіопристрої NGENUITY та лагодить маршрутизацію звуку | Зникає звук після сну або відключення |
| **Типові PnP-скрипти** | Перевіряють `Get-PnpDevice` / `Win32_SoundDevice` | Не бачать реальний стан Cloud III S (донгл завжди у стані `OK`) |
| **Цей скрипт** | Усе в одному `.ps1`: реальна перевірка ON/OFF навушників через донгл, автозапуск/закриття **NGENUITY 3 BETA**, прибирання завислих `ngenuity3-srv-*` і «мертвих» іконок трею | Хочете **лишити NGENUITY 3 BETA**, щоб вона працювала лише коли треба — і одним скриптом вирішити проблеми з CPU, зависаннями та дублікатами в треї |

---

### 📋 Вимоги

- 🪟 Windows 10 або Windows 11 (64-bit)
- 💻 **Windows PowerShell 5.1** (вбудований у Windows) **або** **PowerShell 7+** - підтримуються обидва
- 🎧 HyperX Cloud III S Wireless (2.4 ГГц USB-донгл `VID_03F0&PID_06BE`)
- 🎛️ Встановлений HyperX NGENUITY 3 BETA

> ℹ️ Примітка: NGENUITY 3 BETA не підтримує роботу через Bluetooth, тому скрипт відстежує лише 2.4 ГГц USB-донгл.

---

### 🚀 Встановлення та налаштування

#### 1. Вкажіть шлях до `NGENUITY3.exe`

Відкрийте `hyperx-dongle.ps1` і змініть рядок `$AppPath`:

```powershell
$AppPath = "C:\Path\To\NGENUITY3.exe"
```

#### 2. Додаткові параметри (за бажанням)

На початку `hyperx-dongle.ps1`:

| Змінна | За замовчуванням | Опис |
| :--- | :---: | :--- |
| `$PollIntervalSeconds` | `15` | ⏱️ Інтервал перевірки стану навушників по HID (у секундах). |
| `$HeadsetConnectDelaySeconds` | `3` | ⏳ Пауза після ввімкнення навушників перед запуском `NGENUITY3.exe`. |
| `$OffCheckThreshold` | `2` | 🔁 Кількість послідовних перевірок `OFF` перед закриттям NGENUITY3. |
| `$OrphanCheckThreshold` | `2` | 🧹 Кількість перевірок без `NGENUITY3.exe` перед примусовим завершенням `ngenuity3-srv-*`. |

#### 3. Вимкніть власний автозапуск NGENUITY

Відключіть автозапуск у налаштуваннях самої NGENUITY (або в автозавантаженні Windows), щоб програмою керував лише цей скрипт.

#### 4. Тестовий запуск

```powershell
powershell.exe -WindowStyle Hidden -ExecutionPolicy Bypass -File ".\hyperx-dongle.ps1"
```

#### 5. Автозапуск через Планувальник завдань (Task Scheduler)

1. Натисніть <kbd>Win</kbd> + <kbd>R</kbd>, введіть `taskschd.msc` і натисніть **Enter**.
2. Натисніть **Create Task...** (Створити завдання).
3. 📌 Вкладка **General (Загальні):**
   - Назва: `Cloud3S NGENUITY Dongle Fix`
   - За потреби позначте **Run with highest privileges** 🛡️ *(у мене ця галочка стоїть)*.
4. ⏰ Вкладка **Triggers (Тригери):**
   - **New...** → **At log on** (Під час входу в систему).
5. ⚡ Вкладка **Actions (Дії):**
   - Дія: `Start a program`
   - Програма: `powershell.exe`
   - Аргументи: `-WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Path\To\hyperx-dongle.ps1"`
   - Робоча папка (Start in): `C:\Path\To\`
6. 🔋 Вкладка **Conditions (Умови):**
   - Зніміть галочку **Start the task only if the computer is on AC power**.
7. ✅ Натисніть **OK**.

---

### ⚠️ Відмова від відповідальності

Неофіційний користувацький скрипт, не пов'язаний із HP чи HyperX. Він відправляє виключно read-only HID-запити типу `GET` (`0x01`) і не записує жодних налаштувань чи прошивки у навушники або донгл.

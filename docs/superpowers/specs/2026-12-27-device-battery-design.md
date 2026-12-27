# Battery of the iPhone and Bluetooth accessories

Approved 2026-12-27.

## Why

The user wants to know when the phone, headphones, mouse or keyboard is about to
run out without looking for it, and to check the levels by moving the pointer to
the notch. The header with the tabs is already cramped and stays as it is.

## Behaviour

**Normal.** The closed island shows nothing new. The opened panel has one row at
the bottom, on every tab:

```
iPhone 37% ⚡    WH-1000XM4 62%    Magic Keyboard 80%
```

- iPhone first, then accessories, lowest first. An icon by kind, the name, the
  level, a bolt while charging. Long names are cut; the row never wraps. From five
  devices on, only icons and levels.
- AirPods show the lower of the two buds. The case is not shown.
- No device with a known level: no row, and no space taken.
- A level older than 10 minutes is greyed and carries its age: "37% · 25 min".
- A device that reports no level is not listed.

**Low.** A device at 20 % or less stays in the closed island, on every display,
to the right of whatever is there (music, Claude, or nothing):

```
♫ Song   ███ notch ███   ▮▮▮ 2   [phone] 18%
```

- Orange from 20 %, red from 10 %.
- Several low devices: the lowest one. The panel shows all.
- It leaves when the device charges or is above 20 % again. Accessories do not
  report charging, so for them only the level counts. An accessory that
  disconnects leaves within a minute. A phone on the cable counts as charging, also
  when it is full or held at a charge limit.
- An iPhone reading older than 2 hours no longer counts as low, so a phone left
  elsewhere does not stay on the island all day.
- Volume and brightness, the power message and full screen hide it as they hide
  the rest of the closed island. A Claude request does not hide it.
- No sound, and the panel never opens for it. The Mac's own battery is not part
  of this: macOS already warns about it.

**Settings > Battery**, new section "Devices": "Show iPhone", "Show Bluetooth
accessories", "Keep low devices in the closed notch". All on. macOS asks for the
Bluetooth permission the first time Brow finds an iPhone over Wi-Fi or USB, not
before. Without it the level is read over Wi-Fi and USB only, and Settings says that
a phone that is not charging may then be missed.

## Reading the levels

| Device | Source | Seen in tests on 2026-12-27, macOS 26.5 |
|---|---|---|
| iPhone, Wi-Fi or USB | `MobileDevice.framework` (private), domain `com.apple.mobile.battery` | Level and charging. Charging: 12 of 12 reads in 9 minutes, about 1 s each. Unplugged and locked: 1 of 2, after 4.5 s. USB was not tried |
| iPhone, Bluetooth | CoreBluetooth, battery service `180F` | Same level as over Wi-Fi, no charging state. Unplugged and locked: 2 of 2, 1.4 s each |
| Accessories | `system_profiler SPBluetoothDataType -json` | 0.1 s per run. No accessory was connected, so no level was seen yet |

- **When:** accessories every minute, phones every 5 minutes. Both after wake, and
  when the panel opens if the last reading is more than a minute old. A phone also
  when it shows up on Wi-Fi or USB. The panel shows the last level at once and
  updates it. There is no permission-free signal for an accessory that connects or
  disconnects, hence the minute.
- **iPhone:** Wi-Fi or USB if the phone is there, which is known without waiting,
  else Bluetooth. Bluetooth is the dependable one for a phone that is not charging,
  which is the case the warning is for. One attempt lasts at most 10 s.
- **Only the user's phone.** Brow never pairs. It learns the name and model from a
  phone that already trusts this Mac, and connects over Bluetooth only to a device
  with that name, then checks the model before reading. In the test 1 of 16
  Apple devices nearby matched. The name, model and Bluetooth identifier stay in
  Brow's settings on this Mac.
- **Charging over Bluetooth alone is unknown.** A charging phone was always there
  on Wi-Fi, so one that answers only over Bluetooth counts as not charging, unless
  its level went up since the last reading.
- If `MobileDevice` or a function in it is missing, a phone that is already known is
  read over Bluetooth only, and Settings says that a new one cannot be added.

## Approaches

**Where the levels go**

1. Beside the Mac battery in the header. Visible at once, but room for about two
   devices and the header is already full. Rejected by the user.
2. **A row inside the panel, low devices in the closed island.** Chosen by the user.
3. Only in the popover of the Mac battery. Takes no room, but needs a click after
   the hover.

**How the iPhone is read** (my call)

1. **Bluetooth for the level, `MobileDevice` for charging and for recognising the
   phone.** No new dependency. `MobileDevice` is private and may break with a macOS
   update; a phone that is already known then still works over Bluetooth.
2. Bundled libimobiledevice, as AirBattery does. Six more libraries to sign and
   update, for the same Wi-Fi limits.
3. `BatteryCenter.framework`, a private macOS framework for device batteries. It
   returned no devices to a normal process.
4. A companion app or Shortcut on the phone. The user would have to set it up.

## Parts

- `DeviceBattery` (value type) and pure rules: order, low, stale, charging guess,
  text. Unit tests cover these.
- One reader each for `MobileDevice`, Bluetooth and `system_profiler`, behind one
  protocol. The parser for `system_profiler` is tested with saved output.
- `DeviceBatteryCenter`: schedule, last levels, what is low. Tested with fake
  readers and a fake clock.
- `DeviceBatteryRow` in the panel. The fixed height of Home and Shelf and the
  height cap of the AI tab grow and shrink by the row.
- `LowDeviceBadge` in `ContentView`, beside `V8ClosedPill` and `CapsulePill`. On a
  notch it widens both sides equally, so the gap stays on the cutout.
- `NSBluetoothAlwaysUsageDescription` in the build settings.

## Not included

Apple Watch and iPad, devices on a USB receiver, the AirPods case, battery
history, and choosing the thresholds.

## To check while building

- Levels of a real accessory: at least one headset and one mouse or keyboard.
- A signed build gets the Bluetooth permission with the hardened runtime.
- CPU at rest does not rise.

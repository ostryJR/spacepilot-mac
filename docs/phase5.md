# Phase 5: LCD (optional)

Started 2026-12-02 (first probe). Plan step 1: does the G19 LCD protocol work as-is on the LCD interface?

## Reference (open source, LGPL-3.0)

`MultiCoreNop/Logitech-G19-Linux-Daemon`, `logitech/g19.py`. The G19's LCD device (046d:c229) has **IF0 with EP 0x81
interrupt IN (display keys, 2-byte reads) and EP 0x02 bulk OUT (display)**. That's the same layout as the SpacePilot
Pro's IF0 "SpacePilot PRO LCM" (`docs/device/reports.md`), which supports the "same LCD module" claim in the original project plan.

Frame = 512-byte header `10 0F 00 58 02 00 00 00 00 00 00 3F 01 EF 00 0F` + bytes 0x10…0xFF + 0x00…0xFF, then
320×240 RGB565 **little-endian, column-major** (x outer, y inner) = 154,112 bytes. The G19 code also sets brightness
with a control transfer; we don't send that (we send no control or vendor requests).

## Probe: `tools/lcdtest.swift` (`make lcd-test [PATTERN=bars|text]`)

Opens IF0 with IOUSBHost (the daemon only uses the HID interface IF1, so it isn't affected), renders a test image with
CoreGraphics, converts it to the G19 frame, sends it on bulk OUT 0x02, then optionally listens on EP 0x81.

Results (2026-12-02, no user present):
- `bars`: **bulk OUT accepted all 154,112 bytes in 10 ms**, no stall or error.
- `text`: accepted, 154,112 bytes in 7 ms.
- EP 0x81: a synchronous request with a timeout gives kIOReturnBadArgument on this interrupt pipe. An async request without
  a timeout arms fine. No key data in 2 s (nobody pressing).

**Still open (needs the user's eyes and hands):**
1. Does the LCD show the image? `bars` = white, yellow, cyan, green, magenta, red, blue, black from left to right.
   `text` = "spacepilot-mac" with a red square top-left, green bottom-centre, blue bottom-right. A garbled or rotated image
   means the pixel order or byte order differs from the G19.
2. While `make lcd-test` listens (60 s), press each key around the LCD (arrows, OK, Home, Back, LCD light, LCD menu)
   and note the order, to see whether they report on EP 0x81 once the LCD is being driven.

## User check (2026-12-02 00:30) ✅ LCD output works

The user confirms the LCD showed the **bars and the text test correctly**, so the G19 frame format (512-byte header +
320×240 RGB565 LE, column-major) works unchanged on the SpacePilot Pro. `make lcd-test` with key presses showed nothing.

## LCD-key probe v2 (`make lcd-keys`)

`lcdtest --hid` now watches three paths while the user presses the keys around the LCD: EP 0x81 (with error printing and
a heartbeat; the old version dropped errors silently), HID input reports, and the vendor **feature reports**
5–11, 19, 20 polled with GET_REPORT every 100 ms (read-only). `make lcd-keys` stops the agent for the run and restarts it.
Bug fixed on the way: in a script-style `main.swift`, globals declared *below* the top-level code are still uninitialised
when that code calls functions using them (SIGSEGV at 0x10 in `pollFeatures`).

First feature readings (at rest): 5/6/7/11 → error 0xe0005000 (not readable); 8 = 00×7; 9 = `7e 7c 83 7f 86 7f 80`;
10 = `9f 9e a6 8f a7 a9 c0`; 19 = `14`; 20 = 14 × u16 (`01f8 01f0 020f 01ff 0218 01fe 0201 027c 0278 0298 023f 029c 02a7 0300`),
which looks like calibration or sensor data.

## LCD-key probe v2 result (2026-12-02 00:36–00:39, user pressed up, down, left, right, OK, Home, Back, LCD, LCD menu)

- EP 0x81: **0 completed reads, 0 errors** in 120 s+ (armed and healthy).
- HID input reports: none. Feature reports 5–11, 19: unchanged. Report 20 flickers in one u16 (`01fe` ↔ `01fc`, 6th value)
  at random times, which is sensor noise and unrelated to the key presses.
- **Conclusion: the LCD-side keys stay silent until the host enables them.** 3DxWare's helper does that (with it, the keys
  navigated the LCD menu). The G19 reference notes "display keys … via control data in". We don't guess vendor requests
  (they could change device state). Next for the keys: **black-box USB capture of the official driver** (Phase 5
  step 1): Wireshark + USBPcap on Windows with 3DxWare, or usbmon on Linux. Then replicate only what's observed.
- LCD **output** doesn't depend on this, so Gate 5 (our own screen content) can go ahead.

## Windows capture decoded (2026-12-02, `captures/windows-lcdkeys-20261202.pcapng`, 3DxWare on Windows)

- LCD keys report on **EP 0x81, 2 bytes** (press, then `00 00` on release). Presses in the order up, down, left, right, OK,
  Home, Back, LCD light, LCD menu: `80 00`, `40 00`, `20 00`, `10 00`, `08 00`, `04 00`, `02 00`, `00 02`, `01 00`.
- What the driver sends: **vendor OUT req 0x0a** to IF0 (bmRequestType 0x41) with `64 00 00 00 00 00 00 00 f4` (G19:
  brightness = 0x64 = 100 %); HID **feature 0x13 = 1a** once; HID **output 4 = 01 every 5 s** (keep-alive).
- `lcdtest --init` replays exactly that. Run with the agent stopped (`launchctl bootout`), then
  `build/lcdtest text --listen 120 --hid --init`, press the LCD keys, and restart the agent. **Not tested on the Mac yet.**

## LCD keys work on the Mac ✅ (2026-12-02 20:00, `captures/lcdkeys-mac-20261202.log`)

**Root cause of the silence: our listener, not the device.** EP 0x81 has wMaxPacketSize **2**, and each key report is
exactly 2 bytes, a *full* packet. An interrupt IN request completes only on a short packet or when the buffer is full,
so our 64-byte request waited for 32 packets. Fix: request exactly 2 bytes (`lcdtest` and `hidraw --lcm`).
With that, all nine keys report exactly as on Windows (press, then `00 00`):

| key | EP 0x81 | key | EP 0x81 |
|---|---|---|---|
| up | `80 00` | Home (screen toggle) | `04 00` |
| down | `40 00` | Back | `02 00` |
| left | `20 00` | LCD light | `00 02` |
| right | `10 00` | LCD menu | `01 00` |
| OK | `08 00` | | |

This run also sent the observed Windows init (vendor 0x0a brightness, feature 0x13 = 1a, output 4 = 01 every 5 s).
**Still to check: whether the init is needed at all** (one run without `--init`).
- **Without the Windows init** (20:04, `captures/lcdkeys-mac-noinit-20261202.log`): all nine keys report identically.
  **No init is needed**; the only requirement is reading exactly 2 bytes. The daemon sends no vendor/feature/output commands.

## LCD in the daemon (2026-12-02 20:07)

`daemon/LCD.swift`: `LCDController` (IOUSBHost on IF0; opened 0.8 s after the HID device attaches and closed on detach;
2-byte key reads on EP 0x81; frames on bulk OUT 0x02, latest-wins) and `LCDScreen` (CoreGraphics/AppKit, 320×240, G19 frame).
No initialisation is sent.
- Pages: **Status** (active app, speed bar, Rotation / Pan & Zoom / Dominant, paused banner), **Function keys** (1–5 press,
  6–10 hold, for the active app's mapping), **QuickView** (T/B, F/BK, R/L, ISO1/ISO2, 90°/↺). Previews: `docs/img/lcd-page*.png`,
  `spp-daemon lcd-preview DIR`.
- LCD keys: ◀ ▶ page, ▲ ▼ speed, Home → Status, Back → previous page, LCD menu → SpacePilot Settings, LCD light → screen dark
  (black frame; any other key wakes it), OK unused.
- Redraws only when what's shown changes (checked on focus/config changes and on the 2 s status heartbeat), so idle CPU stays ~0.
- Installed as the LaunchAgent: log shows `LCD open`. Accessibility must be re-granted (daemon re-signed).
- **Redesign after the original 3DxWare screens** (user photos, 2026-12-02): header with page icon, active app, and
  Rotation / Pan & Zoom / Dominant badges (green on, red off); body = the key cross as four quadrants + centre box (press
  action white, hold action blue); footer "long press" + page n/3. Pages: Function keys, QuickView, Status. **Follows macOS
  light/dark** (`AppleInterfaceStyle`, live via `AppleInterfaceThemeChangedNotification`). **Centre pop-up for 1.2 s** on every
  mapped button press (keystroke, speed with the new value, toggles with the new state, Settings) and on ▲/▼. Previews:
  `docs/img/lcd-{dark,light}-page*.png`, `lcd-popup.png`.
- 2026-12-02 20:17: **dark-mode fix** (`UserDefaults(suiteName: globalDomain)` returns nil, so the LCD was always light;
  now CFPreferences with a sync); **LCD menu key → on-device "Quick settings"** (▲▼ select, OK toggle, ◀▶ adjust, Back/Menu
  close): speed, **LCD brightness** (vendor 0x0a as observed, first byte = 0…100 %; also a slider in the settings app),
  **Puck light** (HID output report 4 bit, `04 00`/`04 01`; re-sent every ~6 s like 3DxWare; also a switch in the app),
  rotation, pan & zoom, dominant, pause, open settings on Mac. Home now toggles Status ↔ first page.
- Puck twist (Rz) scrolls the LCD quick-settings menu while it is open: clockwise = down, CCW = up; threshold 140 / release 70 raw counts, first step immediate, then every 0.32 s while held. Motion is withheld from apps while the menu is open (one zero frame).
- 2026-12-02: menu puck control tuned: twist threshold 110 (~22 %), first repeat 0.28 s then every 0.14 s (~7 rows/s); **slide left/right (Tx) changes the selected value** (speed/brightness −/+, on/off rows left = OFF / right = ON); only the stronger of twist/slide acts. Footer hint updated.

## Gate 5: PASSED (user, 2026-12-02)

User: "everything works". The LCD shows our UI cleanly (3DxWare-style layout, modernised) and updates on app switch.
It follows macOS light/dark; the LCD keys work (pages, Home, Back, LCD light, LCD menu → quick settings); the puck drives the
menu (twist scrolls, slide changes values); LCD brightness and puck light work; button pop-ups work.

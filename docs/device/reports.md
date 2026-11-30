# SpacePilot Pro: HID input reports

Written from our own black-box observation of the device (PLAN.md §3).
Status: **axes verified (all 6); 21 of 31 button bits mapped.** Still open: the buttons beside the LCD
and long-press behaviour. Evidence: `captures/capture-20261201-000413.jsonl`.

## USB facts (from `usb-descriptors.txt`, 2026-12-01)

- 046d:c629, "3Dconnexion" / "SpacePilot PRO", bcdDevice 4.11, USB 2.0 **high-speed**, no serial number.
- Bus-powered, maxPower **300 mA**. Plugged directly into the Mac's controller (**no internal hub**).
- Config string: "SpacePilot PRO Mar 5 2009 16:16:11" (firmware build date).
- **Interface 0, "SpacePilot PRO LCM"** (vendor-specific, class 0xff): the LCD module.
  - EP 0x81 interrupt IN, 2 bytes, interval 7 (8 ms at high speed)
  - EP 0x02 bulk OUT, 512 bytes (64 bytes at full speed)
- **Interface 1, "SpacePilot PRO 3Dmouse"** (HID 1.11): EP 0x83 interrupt IN, 7 bytes, every 8 ms (≈125 reports/s per report ID at most).
- It provides a device qualifier and an other-speed configuration, so the **same two interfaces exist at full speed**. That matters for Plan B, where PIO-USB is a full-speed-only host.
- On macOS 26 with 3DxWare 10.8 installed but 3DconnexionHelper not running, the HID interface is driven by Apple's `AppleUserHIDEventDriver` (that's why it moves the pointer). The 3Dconnexion DEXT does **not** attach to this device.
- `IOHIDManager` can open it, and can **seize** it, without extra permissions (tested from a CLI process).

## Report descriptor (from `report-descriptor-0.txt`, 226 bytes)

| dir | ID | payload | content |
|---|---|---|---|
| Input | 1 | 6 bytes | X, Y, Z: 3 × int16 LE, logical **−500…+500** |
| Input | 2 | 6 bytes | Rx, Ry, Rz: 3 × int16 LE, logical −500…+500 |
| Input | 3 | 4 bytes | Buttons 1–31: 1 bit each, bit 31 padding |
| Output | 4 | 1 byte | LED page "Generic Indicator" (1 bit), probably the backlight/LED |
| Feature | 5, 6, 7, 11, 19 | 1 byte each | vendor page 0xFF00, usages 0x20, 0x21, 0x22, 0x26, 0x2E (unknown) |
| Feature | 8, 9, 10 | 7 bytes each | vendor 0xFF00, usages 0x23, 0x24, 0x25 (unknown) |
| Feature | 20 | 28 bytes | vendor 0xFF00, usage 0x2F: 14 × 16 bit (unknown) |

This matches the prior-art layout (ID 1 = translation, ID 2 = rotation, ID 3 = button bitmask).
Still to verify live: axis directions and signs, the real value range, and which bit is which button.

## How to capture

1. Make sure 3DconnexionHelper isn't running (Activity Monitor).
2. In your own Terminal window, from the repo root: `make capture`
   (`build/hidraw guided --seize --out docs/device/captures/capture-<time>.jsonl`; while it runs, the
   puck won't move the cursor).
3. Follow the prompts: 13 puck steps (rest + 12 motions), then every button (press, then type its label).
4. `python3 tools/analyze_capture.py docs/device/captures/<file>.jsonl` gives the tables below.

## Axes (verified 2026-12-01)

Reports on the wire: `01 xx xx yy yy zz zz` and `02 xx xx yy yy zz zz` (report ID, then 3 × int16 LE).
"Toward" and "away" are relative to the user sitting in front of the device, with the LCD facing them.

| report | slot (payload bytes) | usage | positive when the cap is… | negative when… | peak seen |
|---|---|---|---|---|---|
| 1 | 0 (0–1) | X | slid **right** | slid left | +396 / −360 |
| 1 | 1 (2–3) | Y | slid **toward** the user | slid away | +484 / −453 |
| 1 | 2 (4–5) | Z | pushed **down** | pulled up | +456 / −393 |
| 2 | 0 (0–1) | Rx | tilted **toward** the user (near edge down) | tilted away | +463 / −348 |
| 2 | 1 (2–3) | Ry | tilted **left** (left edge down) | tilted right | +442 / −445 |
| 2 | 2 (4–5) | Rz | twisted **clockwise** seen from above | counter-clockwise | +404 / −425 |

- **The frame is right-handed:** X right, Y toward the user, Z down. Rotations follow the right-hand rule about the same axes; I checked all three signs against the right-hand rule. Apps usually expect Y up and Z toward the user, and the framework will do that conversion (Phase 3).
- **Range:** the descriptor says ±500. The largest |value| seen was 509, so clamp it.
- **Rate:** while the cap is off centre, the device sends ID 1 and then ID 2 eight milliseconds later, as a pair every **32 ms** (≈31 Hz, median; p10 24 ms). The 8 ms USB poll interval is just the transport.
- **At rest it sends nothing.** On release it **always sends an all-zero ID 1 + ID 2 pair** before going quiet (6 of 6 bursts), so the driver doesn't need a timeout to detect release.
- **Crosstalk:** real hand motions leak into other axes, up to about 270 counts (for example, pulling up also gave Y +270). That's for the daemon's deadzone and dominant-axis settings to handle.
- Pressing the buttons next to the cap nudges it, producing short motion bursts.

## Buttons (report ID 3, payload bit n = HID Button n+1)

Payload = 4 bytes, little-endian; bit n is pressed while set. 0 → 1 = press, 1 → 0 = release.

| bit | label on the key (user) | name used here | seen |
|---|---|---|---|
| 0 | Menu | MENU | ✓ |
| 1 | Fit | FIT | ✓ |
| 2 | T (top view) | TOP | ✓ |
| 3 | – | (LEFT?) | never |
| 4 | R (right view) | RIGHT | ✓ |
| 5 | F (front view) | FRONT | ✓ |
| 6 | – | (BOTTOM?) | never |
| 7 | – | (BACK?) | never |
| 8 | rotate view | ROLL (CW) | ✓ |
| 9 | – | (ROLL CCW?) | never |
| 10 | ISO1 view | ISO1 | ✓ |
| 11 | – | (ISO2?) | never |
| 12–16 | 1, 2, 3, 4, 5 | 1–5 | ✓ |
| 17–21 | – | (6–10?) | never |
| 22 | Esc | ESC | ✓ |
| 23 | Alt | ALT | ✓ |
| 24 | Shift | SHIFT | ✓ |
| 25 | Ctrl | CTRL | ✓ |
| 26 | puck with rotating arrow | ROTATION toggle | ✓ |
| 27 | puck with axes | PAN/ZOOM toggle (by position, verify) | ✓ |
| 28 | puck with outside arrows | DOMINANT (by position, verify) | ✓ |
| 29 | + | PLUS | ✓ (some presses were only 20 ms; recheck) |
| 30 | − | MINUS | ✓ |
| 31 | – | padding (constant in the descriptor) | – |

The names in brackets for unseen bits follow the 3Dconnexion button order that open-source drivers use
(Blender, spacenavd). Every bit we observed matches that order, which suggests the never-seen bits are
**opposite views and keys 6–10 that this device has no physical key for**. They might instead be sent
by the device on a long press. That's checked with `make buttons` (below).

## Still to capture

- the buttons beside the LCD (not pressed in the first capture; they may report on the LCD interface's
  interrupt IN endpoint 0x81 instead of HID)
- long press of every key that has a second function
- "+" again (the 20 ms presses look like contact bounce)

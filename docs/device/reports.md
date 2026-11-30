# SpacePilot Pro: HID input reports

Written from our own black-box observation of the device (PLAN.md §3).
Status: **descriptor-level layout known; live capture still to do.**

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

## Axes

_to be filled from the capture_

## Buttons

_to be filled from the capture_

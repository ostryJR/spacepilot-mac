# SpacePilot Pro USB protocol (as observed)

Written from black-box observation of our own device (USB descriptors, live reports, and a capture of the official
Windows driver talking to it). No 3Dconnexion software was disassembled. Evidence: `docs/device/` (captures, logs,
descriptor dumps), `docs/phase5.md`.

## Device

- **046d:c629**, "3Dconnexion" / "SpacePilot PRO", bcdDevice 4.11, USB 2.0 high-speed (it also declares a full-speed
  configuration with the same interfaces), bus-powered, 300 mA, no internal hub, no serial number.
- Configuration 1, two interfaces:

| IF | class | name | endpoints |
|---|---|---|---|
| 0 | vendor (0xff) | "SpacePilot PRO LCM" (LCD module) | 0x81 interrupt IN, 2 B (LCD keys) · 0x02 bulk OUT, 512 B (frames) |
| 1 | HID 1.11 | "SpacePilot PRO 3Dmouse" | 0x83 interrupt IN, 7 B, 8 ms |

## HID interface (IF1)

Input reports (byte 0 = report ID), little-endian:

| ID | payload | content |
|---|---|---|
| 1 | 6 B | translation X, Y, Z: 3 × int16, ≈ ±500 |
| 2 | 6 B | rotation Rx, Ry, Rz: 3 × int16, ≈ ±500 |
| 3 | 4 B | 31 button bits (bit 31 padding) |

- Axis frame: **X right, Y toward the user, Z down**, right-handed; rotations by the right-hand rule about the same axes.
- The device sends ID 1 and then ID 2 8 ms later, as a pair every ~32 ms while the cap is off centre (≈31 Hz).
  At rest it sends nothing; a motion burst always ends with an all-zero ID 1 + ID 2 pair.
- Output report **4**: 1 bit (LED page, Generic Indicator) = **blue LED ring under the puck** (`04 01` on, `04 00` off).
  The Windows driver re-sends `04 01` about every 5 s.
- Feature reports 5–11, 19, 20 are vendor-defined. 5/6/7/11 can't be read with GET_REPORT; 8 = zeros; 9, 10 and 20
  look like calibration or sensor data. The Windows driver sets feature 0x13 = 0x1a once. None of them are needed.

Button bits (report 3; payload bit *n* = HID button *n+1*). Dual-function keys are resolved **in the firmware**: a short
press sends the primary bit as a ~80 ms tap **on release**, while holding sends only the secondary bit.

| bit | key | bit | key | bit | key |
|---|---|---|---|---|---|
| 0 | Menu | 11 | ISO2 (hold ISO1) | 22 | Esc |
| 1 | Fit | 12–16 | 1–5 | 23 | Alt |
| 2 | T (top) | 17–21 | 6–10 (hold 1–5) | 24 | Shift |
| 3 | Left (hold R) | | | 25 | Ctrl |
| 4 | R (right) | | | 26 | Rotation (bottom nav key) |
| 5 | F (front) | | | 27 | Pan/Zoom (middle nav key) |
| 6 | Bottom (hold T) | | | 28 | Dominant (top nav key) |
| 7 | Back (hold F) | | | 29 | + |
| 8 | 90° roll CW | | | 30 | − |
| 9 | roll CCW (hold 90°) | | | | |
| 10 | ISO1 | | | | |

## LCD module (IF0)

- **Frames**: bulk OUT 0x02, the Logitech G19 format: a 512-byte header
  `10 0F 00 58 02 00 00 00 00 00 00 3F 01 EF 00 0F` followed by bytes 0x10…0xFF, then 0x00…0xFF, then 320 × 240 pixels as
  **RGB565 little-endian, column-major** (x outer, y inner): 154,112 bytes per frame. No initialisation is needed.
- **Keys around the LCD**: interrupt IN 0x81, 2-byte reports (press, then `00 00` on release). **Read exactly 2 bytes**:
  wMaxPacketSize is 2, so a larger request only completes after many full packets.

| key | bytes | key | bytes |
|---|---|---|---|
| up | `80 00` | Home (screen toggle) | `04 00` |
| down | `40 00` | Back | `02 00` |
| left | `20 00` | LCD light | `00 02` |
| right | `10 00` | LCD menu | `01 00` |
| OK | `08 00` | | |

- **Backlight brightness**: vendor control OUT, bmRequestType 0x41, bRequest **0x0a**, wIndex 0, 9 bytes
  `BB 00 00 00 00 00 00 00 f4`, where BB = 0…100 (%). Observed from the Windows driver with BB = 0x64; the G19 reference
  documents request 0x0a as brightness.

## Legacy client API (what apps call)

Apps load `/Library/Frameworks/3DconnexionClient.framework` (Fusion weak-links it by path). Autodesk Fusion in "Legacy"
mode calls `InstallConnexionHandlers` (message handler only) and `RegisterConnexionClient(0, "Autodesk Fusion", 1, 0x3f00)`,
i.e. axes only, and expects `'3dSR'` device-state messages: a 48-byte struct (pack 2) with `client`, `command` (3 = axis,
2 = buttons) and `axis[6]` in the device frame. Names and layout come from Blender's and FreeCAD's open-source client code.

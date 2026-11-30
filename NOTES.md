# NOTES: findings, open questions, decisions

Short running log. Newest entries at the top of each section.

## Status

- **Phase 0: in progress.** The inventory and the guided capture are done, and all 6 axes are verified. Still open for Gate 0: the buttons beside the LCD, long-press behaviour and a "+" recheck. The user runs these with `make buttons`.

## Findings

### 2026-12-01: guided capture (`docs/device/reports.md`, `captures/capture-20261201-000413.jsonl`)
- **All 6 axes work and have clean signs.** The frame is right-handed: X right, Y toward the user, Z down; rotations follow the right-hand rule. Peaks reach ±400–509 (the descriptor says ±500).
- **Motion rate is ≈31 Hz:** an ID 1 + ID 2 pair every 32 ms, with ID 2 eight milliseconds after ID 1. The device is silent at rest and **always ends a burst with an all-zero pair**.
- **21 of 31 button bits mapped.** The order matches the common 3Dconnexion button order (MENU, FIT, TOP, LEFT, RIGHT, FRONT, BOTTOM, BACK, ROLL CW, ROLL CCW, ISO1, ISO2, 1–10, ESC, ALT, SHIFT, CTRL, ROTATE, PAN/ZOOM, DOMINANT, +, −) at every observed position. The never-seen bits are 3, 6, 7, 9, 11 and 17–21.
- All presses in the capture were short (≤0.5 s), so there's no long-press evidence yet. Some "+" presses lasted 20 ms, which may be contact bounce.
- A hidraw bug in guided mode counted report-ID bits on the first ID 3 report. It's fixed, and the analyser filters it out of old logs.
- `IOUSBHostInterface` can open the LCD interface (IF0) from a normal user process. EP 0x81 is silent at idle.

### 2026-12-01: device inventory (`docs/device/inventory.md`, `reports.md`)
- **046d:c629 confirmed**: "3Dconnexion" / "SpacePilot PRO", bcdDevice 4.11, firmware string dated Mar 5 2009. It has no serial number.
- **USB 2.0 high-speed**, bus-powered at 300 mA, **no internal hub**: it sits directly on the root XHCI.
- It provides a device qualifier and an other-speed configuration, with **the same interfaces at full speed** (LCD bulk OUT 64 bytes, HID 7 bytes every 8 ms). So PIO-USB, being full-speed only, is not ruled out for Plan B. Only the LCD frame rate would suffer: 320×240×2 = 150 KB per frame, a few fps at full speed.
- Interface 0 **"SpacePilot PRO LCM"** (vendor 0xff): interrupt IN 0x81 (2 bytes) and bulk OUT 0x02 (512 bytes). This is the LCD path for Phase 5.
- Interface 1 **"SpacePilot PRO 3Dmouse"** (HID): interrupt IN 0x83, 7 bytes, interval 8 ms.
- The report descriptor matches prior art: ID1 X/Y/Z and ID2 Rx/Ry/Rz as 3 × int16, logical **±500**; ID3 has 31 button bits; Output ID4 is a 1-bit LED; Feature IDs 5–11, 19 and 20 are vendor-defined and unknown.
- **The 3Dconnexion DEXT does not attach to the SpacePilot Pro.** With the helper not running, Apple's `AppleUserHIDEventDriver` owns the HID interface (WindowServer turns it into pointer events) and nothing has the LCM interface open. The "driver takes it over" behaviour must come from the user-space 3DconnexionHelper.
- `IOHIDManagerOpen` works **with and without seize** from a CLI process, with no Input Monitoring prompt. This removes a Phase 2 risk, though it still needs rechecking from a LaunchAgent.
- Chrome and Spotify hold USB/HID user clients on the device (generic WebUSB/WebHID enumeration). That's harmless, but worth remembering if exclusive access ever fails.

### 2026-11-30: environment (Mac, before plugging the device in)
- macOS **26.5.2** (25F84), arm64; Xcode with Swift 6.3.3 and Apple clang 21. (PLAN.md says "macOS 14 or later"; the actual system is much newer.)
- 3DxWare is installed and active:
  - DEXT `com.3dconnexion.driver` 1.4.653 (team 9D93Y2RD6L), `[activated enabled]`
  - `/Library/Frameworks/3DconnexionClient.framework` and `/Library/Frameworks/3DconnexionNavlib.framework`
  - LaunchAgents `com.3dconnexion.helper.plist` and `com.3dconnexion.nlserverIPalias.plist`
  - running: the DEXT, 3DxVirtualNumpad, 3DxRadialMenu, 3DxNLServer. **3DconnexionHelper was *not* running** while the device was unplugged (it probably starts on demand).
  - the DEXT publishes a virtual HID device **"3Dconnexion Virtual Data" 256f:c672** (`AppleUserHIDDevice`) even with no device attached.
- The SpacePilot Pro was **not plugged in**: both XHCI buses were empty. VID/PID 046d:c629 is still unverified.
- `hidraw` sanity check on internal devices: macOS puts the report ID in byte 0 of the input report buffer (lid-angle sensor `01 79 00`), so our captures show the report ID as the first byte.

### 2026-12-01: HID went silent when the LCD interface was opened (to confirm)
- The first `hidraw buttons` build opened IF0 (the LCD module) with `IOUSBHostInterface` and armed EP 0x81. In both of the user's runs (`captures/buttons-20261201-0016*.jsonl`, `-0017*`; 37 s and 9 s) **no HID reports arrived at all**, not even motion. Guided capture 10 minutes earlier (HID only, same seize) gave about 5,800 reports. EP 0x81 stayed pending, with no data (kernel log: `abortGated … endpoint 0x81: aborting 1 requests` on exit).
- Two hypotheses: (a) the firmware stops HID input while the LCD interface is open; (b) opening IF0 (my dry runs at about 00:14–00:15) put the device into a state that lasts until it's replugged. Either one would fit the official driver getting buttons but no motion (PLAN.md §2), **if** the buttons then arrive somewhere else.
- Mitigation: `make buttons` is HID-only now. The IF0 test moved behind `--lcm` (`make buttons-lcm`) as a deliberate experiment with a replug before and after.

## Decisions

- **2026-11-30:** Phase 0 tools are written in **Swift with IOHIDManager** (plus C with IOUSBLib for raw descriptors), not Python with hidapi. This needs no extra dependencies and uses the same API the daemon will use. Python scripts are stdlib-only.
- **2026-11-30:** raw captures are logged as **JSONL** (every report as hex, with step markers) and committed under `docs/device/captures/` as evidence; interpretation lives in `analyze_capture.py` and `reports.md`.
- **2026-11-30:** USB serial numbers are never read (`usbdesc`) or are redacted (`inventory.py`), so device docs can be published.

## Open questions

- ~~Does the DEXT claim the USB interface?~~ No (2026-12-01).
- ~~Input Monitoring needed?~~ Not from a CLI process. Recheck for the LaunchAgent in Phase 2.
- ~~Internal hub? Full-speed?~~ No hub. High-speed, with a full-speed configuration declared. **Does the firmware actually work at full speed?** Only testable on a full-speed host (Plan B).
- What do vendor Feature reports 5–11, 19 and 20 do (sensitivity, LED, LCD backlight?) Read them black-box later. Never write them blindly.
- Does 3DconnexionHelper seize the HID device when it runs? (That's the likely cause of "pointer stops".)
- **Long press ("double function" keys, user report 2026-12-01):** does the firmware send different bits (for example 6 = BOTTOM when T is held), or is it purely a driver-side timer? If it's a timer, the daemon implements it in Phase 4: short press = primary, hold > threshold = secondary, with the threshold configurable.
- **The buttons beside the LCD:** do they report on HID ID 3 (bits 17–21?) or on LCD-interface EP 0x81?
- Licence: GPLv3 if we borrow from spacenavd or Blender. Not decided yet.
- The GitHub remote isn't created yet: the API call was blocked by the permission classifier (see CLAUDE.md).

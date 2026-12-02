# NOTES: findings, open questions, decisions

Short running log. Newest entries at the top of each section.

## Status

- **Phase 0: done. Gate 0 PASSED** (user approved 2026-12-01; shipped to `main`).
- **Phase 1: Gate 1 PASSED (2026-12-01).** Fusion (Legacy mode) loads our stub and calls InstallConnexionHandlers + RegisterConnexionClient(mode 1, mask 0x3f00 = axes only). See docs/phase1.md. Next: Phase 2 (daemon MVP), after the user OKs it.
- **Phase 2: done except the reboot + sleep/wake check.** The user explicitly deferred that check and said go for Phases 3–6 (2026-12-02); it is still to do. The LaunchAgent is installed and running. See `docs/phase2.md`.
- **Phase 3: Gate 3 PASSED** (user, 2026-12-01).
- **Phase 4: Gate 4 PASSED** (user, 2026-12-02): buttons → keystrokes and driver functions, held modifiers via an event tap, steady 60 Hz output, SpacePilot Settings menu bar app. See `docs/phase4.md`.
- **Phase 5 (LCD): Gate 5 PASSED** (user, 2026-12-02). See `docs/phase5.md`.
- **Phase 6 (packaging): done** on `feat/phase6-packaging` (2026-12-02): install.sh / uninstall.sh, README, docs/protocol.md, GPL-3.0 licence, About tab with credits. See `docs/phase6.md`.
- Still open: Gate 2 reboot + sleep/wake check (deferred by the user); a real install/uninstall cycle test.

## Findings

### 2026-12-01: Fusion (Phase 1 steps 1–2, `docs/phase1.md`)
- Fusion 2706.1.17 has the hardened runtime but **`disable-library-validation`**, so it can load our ad-hoc-signed framework. No dyld environment-variable entitlement.
- `NuBase10.dylib` **weak-links** `/Library/Frameworks/3DconnexionClient.framework/Versions/A/3DconnexionClient` and `…/3DconnexionNavlib…` by absolute path (compat 1.0.0).
- Legacy imports are only `InstallConnexionHandlers`, `RegisterConnexionClient`, `UnregisterConnexionClient` and `CleanupConnexionHandlers` (the old handler API). NavLib imports are `NlCreate`, `NlReadValue`, `NlWriteValue` and `NlClose`.
- So the framework is chosen by dyld at launch, by path. `sudo fs_usage` isn't needed.
- **Blender dropped as a target (user, 2026-12-01): the user does not use it.** Fusion is the only target app. Blender's source stays only as an API reference.
- API references used (names, signatures, struct layout only): Blender `GHOST_NDOFManagerCocoa.mm` (GPL-2.0+) and FreeCAD `GuiNativeEventMac.{h,cpp}` (LGPL-2.0+). spacenav-plus is **not** used: its framework ships 3Dconnexion's own SDK headers, and the repo has no licence.

### 2026-12-01: long press and screen-side keys (`captures/buttons-lcm-20261201-session2.jsonl`)
- **Long press is implemented in the firmware.** Holding a dual-function key sends *only* its secondary bit (T → 6 BOTTOM, R → 3 LEFT, F → 7 BACK, rotate → 9 ROLL CCW, ISO1 → 11 ISO2). A short press sends the primary bit as a synthetic ~80 ms tap **on release**.
- Keys 1–5 show the same synthetic-tap signature, so holding them almost certainly gives bits 17–21 (6–10). That's inferred, not observed.
- So the daemon needs **no long-press timer**: every function is already its own bit. The cost is that a short press on a dual key arrives only at release.
- "+" is clean (3 × bit 29, 0.28–0.32 s). The earlier 20 ms blips were partial presses or bounce.
- **The keys beside the LCD sent nothing**, neither on HID nor on LCD EP 0x81 (armed throughout). Most likely they need the LCD module to be initialised by a host, which is a Phase 5 topic. The user didn't give their labels (still to ask).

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

### 2026-12-01: `hidraw buttons` received nothing: a bug in our tool, not the device
- The user's 4 `make buttons` runs (`captures/buttons-20261201-00*.jsonl`) logged 0 reports. At first I blamed opening the LCD interface (IF0). **That was wrong.** The 4th run was HID-only, after a replug, and still got nothing.
- The real cause: `cmdButtons` did `_ = openForReading(o)`, so Swift released the `IOHIDManager` immediately, which closed the device. Evidence: the HID stack's `DebugState` showed 910 input reports and 705 WindowServer events during the runs (so there was no seize). It also reproduced with the lid-angle sensor: 0 reports in `buttons` mode versus 3 in `read` mode. The fix keeps the manager in a global (`activeManager`), and it's verified with the sensor.
- Lesson for the daemon: hold IOKit/CF objects in long-lived properties, never as temporaries; with `-O`, Swift may also end a local's lifetime after its last use.
- Opening IF0 with `IOUSBHostInterface` from a user process works, and EP 0x81 stays silent at idle. Whether it carries the screen-side keys is still open. Prior art: on the Logitech G19 (reportedly the same LCD module), the LCD menu keys arrive as 2-byte reports on the LCD interface's interrupt IN endpoint, which would fit this device's 2-byte EP 0x81.

## Decisions

- **2026-11-30:** Phase 0 tools are written in **Swift with IOHIDManager** (plus C with IOUSBLib for raw descriptors), not Python with hidapi. This needs no extra dependencies and uses the same API the daemon will use. Python scripts are stdlib-only.
- **2026-11-30:** raw captures are logged as **JSONL** (every report as hex, with step markers) and committed under `docs/device/captures/` as evidence; interpretation lives in `analyze_capture.py` and `reports.md`.
- **2026-12-01:** the Phase 1 stub reports `CFBundleVersion` 1.4.5.653 (the same as installed 3DxWare 10.8), so clients behave as they do with the real driver. It uses our own bundle ID (no impersonation). `make install-stub` refuses to overwrite an existing framework, so 3DxWare is only ever removed by its own uninstaller.
- **2026-11-30:** USB serial numbers are never read (`usbdesc`) or are redacted (`inventory.py`), so device docs can be published.

## Open questions

- ~~Does the DEXT claim the USB interface?~~ No (2026-12-01).
- ~~Input Monitoring needed?~~ Not from a CLI process. Recheck for the LaunchAgent in Phase 2.
- ~~Internal hub? Full-speed?~~ No hub. High-speed, with a full-speed configuration declared. **Does the firmware actually work at full speed?** Only testable on a full-speed host (Plan B).
- What do vendor Feature reports 5–11, 19 and 20 do (sensitivity, LED, LCD backlight?) Read them black-box later. Never write them blindly.
- Does 3DconnexionHelper seize the HID device when it runs? (That's the likely cause of "pointer stops".)
- ~~Long press: firmware or driver?~~ Firmware (see Findings). Still to observe: holding 1–5 → bits 17–21.
- **The keys beside the LCD:** silent without LCD init. What enables them? (Phase 5: G19 protocol test or a USB capture of the official driver on Windows or Linux.) Their labels are still to ask.
- Can the long-press threshold be changed (one of the vendor Feature reports)? It isn't needed.
- Licence: GPLv3 if we borrow from spacenavd or Blender. Not decided yet.
- The GitHub remote isn't created yet: the API call was blocked by the permission classifier (see CLAUDE.md).

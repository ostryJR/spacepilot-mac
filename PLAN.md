# Project plan: open-source macOS driver for the 3Dconnexion SpacePilot Pro (Apple Silicon)

> Hand this file to Claude Code at the start of the project (save it as `PLAN.md` in the repo root, or paste it into the first prompt).
> Claude Code runs on the user's Mac. It can run commands there, but anything physical (moving the puck, pressing buttons, plugging in or unplugging) has to be done by the user, so ask them when a step needs it.

---

## 1. Goal

Make a **SpacePilot Pro** (3Dconnexion, discontinued, USB) fully usable on an **Apple Silicon Mac (M3, macOS 14 or later)**:

1. **Must have:** 6-DoF puck motion works in **Autodesk Fusion**.
2. **Should have:** the buttons work (mapped to keystrokes or app functions) and there are adjustable settings: speed, axis invert/lock, dominant axis.
3. **Nice to have:** the colour LCD shows our own content (button labels and the active app).
4. **Optional:** publish the project as open source.

This is a personal project to keep working hardware out of landfill. It is not a commercial product.

---

## 2. What we already know (findings so far)

- **Official driver status:** the current 3Dconnexion driver is 3DxWare 10.8.14 (Oct 2026, macOS 14+). The SpacePilot Pro has not been on the official macOS supported list since **10.7.0**, which was also the first version that runs on Apple Silicon. The last official macOS driver for it (10.6.4) is Intel-only and needs a kernel extension, so it can't be used on an M3, and Rosetta doesn't help.
- **Behaviour with 3DxWare 10.8.14 installed on the M3:**
  - Without the driver running, the puck acts as a generic HID mouse and moves the pointer. **So the hardware and its motion sensor work.**
  - With the driver running, the pointer stops (the driver takes the device over). **The LCD works:** it draws the function-key screen, partly garbled. **The buttons work:** they navigate the LCD menu. **App detection works:** the LCD switches from "Any Application" to "Autodesk Fusion".
  - **Puck motion does nothing**, either in Fusion or in 3Dconnexion's own UI.
  - The 3DconnexionHelper log shows the driver extension (DEXT) connecting successfully. There are repeated harmless `SVGKParser "Document is empty"` errors, and there is no log line for the physical device's motion.
  - **Conclusion:** the official driver handles the SpacePilot Pro's buttons and LCD but not its motion reports. Settings can't fix this.
- **Fusion** has two SpaceMouse modes (Preferences → General → SpaceMouse driver): **"Latest"**, built on 3Dconnexion SDK 4 / NavLib, and **"Legacy"**, built on SDK 3, which on macOS is the `3DconnexionClient.framework` API. A home-made driver can only realistically target **Legacy**.
- **Prior art to learn from** (read these first; don't copy code without checking the licence):
  - `spacenavd` / `libspnav`: https://github.com/FreeSpacenav/spacenavd (GPLv3). A free user-space driver and SDK replacement. USB is only supported on Linux, but its device tables and report parsing are a useful reference.
  - `libspnavdev`: https://github.com/ruevs/libspnavdev. A low-level C library on HIDAPI that covers all USB SpaceMice.
  - `pyspacemouse`: https://github.com/JakubAndrysek/PySpaceMouse. Reads the SpacePilot Pro over raw HID and has a per-device report mapping. **Note from its README:** you have to stop 3DconnexionHelper before it can read the device.
  - `spacenav-plus` for macOS by xythobuz: https://github.com/xythobuz/spacenav-plus. A 2016 **reimplementation of `3DconnexionClient.framework`**, tested with Google Earth and Blender. This is the key precedent for our approach. Check its licence.
  - Blender's macOS NDOF code (`intern/ghost/intern/GHOST_NDOFManagerCocoa.mm`, GPL). Shows how a real app loads and calls `3DconnexionClient.framework` (function names, call order, callbacks).
  - `navlibswift`: https://github.com/tomasf/navlibswift. Notes that apps with the hardened runtime must disable library validation to load 3Dconnexion's frameworks. That's relevant to whether Fusion would load our replacement.
  - Logitech G19 LCD projects (`libg19`, `lg4l` hid-g19). The SpacePilot Pro reportedly uses the **same LCD module as the Logitech G19** (a 320×240 colour QVGA screen), which is relevant to Phase 5.

---

## 3. Ground rules (legal and clean-room). Follow these strictly.

1. **Do not decompile, disassemble or patch any 3Dconnexion binaries** (driver, DEXT, helper, frameworks, installers). Don't open them in Ghidra or IDA, don't run `otool -tv` or `class-dump` on them, and don't hex-edit them.
2. **Do not copy 3Dconnexion SDK headers, sample code or files** into this repo. Write our own declarations of the public API, using publicly documented behaviour and open-source client code such as Blender as the reference for names, signatures and struct layouts.
3. **Allowed sources of information:**
   - open-source projects (respect their licences)
   - public 3Dconnexion documentation
   - **black-box observation of the user's own device**: USB descriptors, the HID report descriptor, live HID reports, and USB traffic captures of the device talking to the official driver. (Under EU law, a lawful user may observe, study and test a program's behaviour.)
4. Choose a licence compatible with whatever we reuse. If we borrow from spacenavd or Blender, the project must be **GPLv3**.
5. Never ask the user to disable SIP or lower system security. If a step seems to need that, stop and report it.
6. Don't run `sudo` commands without telling the user what they do and getting a yes.

---

## 4. Architecture (target)

```
 SpacePilot Pro (USB HID, VID 0x046d / PID 0xc629 expected; verify)
        │  IOKit IOHIDManager (user space, no kernel/DriverKit code)
        ▼
 ┌──────────────────────────────┐
 │  spp-daemon (LaunchAgent)    │  - opens & seizes the device
 │  Swift or C                  │  - parses motion/button reports
 │                              │  - applies config (speed, deadzone, invert, dominant)
 │                              │  - tracks frontmost app
 │                              │  - (Phase 5) renders the LCD
 └──────────┬───────────────────┘
            │  local IPC (Unix domain socket; simple binary/JSON protocol)
            ▼
 ┌──────────────────────────────┐
 │  3DconnexionClient.framework │  our own clean-room replacement, installed at
 │  (replacement)               │  /Library/Frameworks/3DconnexionClient.framework
 │                              │  - implements the legacy client API apps call
 │                              │  - forwards daemon events to app callbacks
 └──────────┬───────────────────┘
            ▼
     Fusion (Legacy mode) (other legacy-API apps may work too, but are not targets)
```

Plus a small **menu bar app** (Phase 4) for settings and status.

**Important consequence:** the software route requires **uninstalling the official 3DxWare driver**. Its helper grabs the device, and its framework sits at the same path as ours. Keep the official `.dmg` so the user can reinstall it at any time. Use 3Dconnexion's own uninstaller; don't delete files by hand.

---

## 5. Phases

Each phase ends with a **gate**. Don't start the next phase until the gate passes, and report the results to the user.

### Phase 0: Device inventory and raw data (no code changes to the system)

1. Record the device details into `docs/device/`:
   - `system_profiler SPUSBDataType` (or `SPUSBHostDataType` on newer macOS), filtered to the SpacePilot Pro: **VID/PID, speed, current required, whether it sits behind an internal hub**
   - `ioreg -p IOUSB -l -w0` for the device subtree: interfaces and endpoints
   - the HID report descriptor: `ioreg -r -c IOHIDDevice -l -w0`, then find the `ReportDescriptor` for the device and decode it into readable form with a small script
2. Temporarily stop the official helper. Quit 3DconnexionHelper in Activity Monitor; if it respawns, use the documented launchctl approach, but ask the user first.
3. Write a tiny raw HID reader (Python + `hidapi`, or Swift + IOHIDManager) that prints every input report as hex with a timestamp.
4. With the user's help, capture and document in `docs/device/reports.md`:
   - each puck axis on its own (X, Y, Z, Rx, Ry, Rz), positive and negative
   - every button, one at a time (build a full button → bit table, including the LCD navigation keys)
   - the expected layout from prior art is **report ID 1 = translation (3 × int16 LE), ID 2 = rotation (3 × int16 LE), ID 3 = buttons bitmask**. **Verify this; don't assume it.**
5. Restart the official helper afterwards.

**Gate 0:** the report format is fully documented, and motion values change correctly on all 6 axes.

### Phase 1: Fusion compatibility spike (the critical go/no-go)

Before building the full driver, prove that Fusion will actually use a replacement framework.

1. Inspect Fusion's code signature and entitlements (`codesign -d --entitlements - <path to Fusion's main binary>`; find the real path, because Fusion installs under `~/Library/Application Support/Autodesk/webdeploy/...`). Check for `com.apple.security.cs.disable-library-validation`. Without it, Fusion can't load a framework that isn't signed by Autodesk or Apple.
2. Find out how Fusion locates the framework in **Legacy** mode:
   - which path it opens (use `sudo fs_usage -w -f filesys <pid>` filtered for "3Dconnexion" while Fusion starts with Legacy selected; ask before using sudo)
   - and, with "Latest", which NavLib framework or server it uses
3. Uninstall official 3DxWare (with the user's OK). Install a **stub** `3DconnexionClient.framework` that implements the API symbols and **only logs every call and its arguments** to a file. Sign it ad-hoc.
4. Start Fusion in Legacy mode and check whether the stub loads and gets called (which functions, in what order).

**Gate 1:**
- **Pass:** Fusion loads the stub and calls `RegisterConnexionClient` or equivalent. Continue.
- **Fail** (library validation, a hard-coded signature check, or Fusion only using NavLib): **stop the software route** and switch to Plan B (section 7). Report back to the user with the evidence.

### Phase 2: Daemon MVP

1. `spp-daemon`:
   - matches VID/PID and opens the device with **seize** (`kIOHIDOptionsTypeSeizeDevice`) so the pointer stops moving
   - handles hot-plug (connect, disconnect, reconnect) and sleep/wake
   - parses reports into a struct: `{tx, ty, tz, rx, ry, rz, buttons}`
   - applies a deadzone, per-axis scaling and invert, and a speed multiplier
   - has a CLI debug mode that prints values live
2. Run it as a LaunchAgent (`~/Library/LaunchAgents/...plist`) with logs in `~/Library/Logs/spp-daemon.log`.
3. Handle permissions: check whether **Input Monitoring** is needed and give the user clear instructions.

**Gate 2:** after reboot and re-plugging, the daemon reliably streams correct values, uses under 1–2 % CPU when idle, and the pointer no longer moves.

### Phase 3: Replacement `3DconnexionClient.framework`

1. Implement the legacy client API in our own code. Use the stub logs from Phase 1 and open-source client code (Blender and FreeCAD sources, used only as API references; not spacenav-plus, which ships 3Dconnexion SDK headers) to get names, signatures, constants, callback behaviour and the device-state struct layout exactly right. **Struct layout and event semantics are the main risk, so test them carefully.**
2. Connect over IPC to the daemon. Deliver motion events at roughly 60–120 Hz to registered clients, and only to the **frontmost** client app.
3. Write a minimal test client app (a few lines) that registers and prints events.
4. Test order: test client → **Fusion (Legacy)**.
5. Tune the axis directions and scaling so Fusion's orbit, pan and zoom feel right.

**Gate 3 (the must-have):** orbit, pan and zoom in Fusion Legacy work smoothly with the puck, survive app switching and reconnects, and don't crash Fusion.

### Phase 4: Buttons, settings, menu bar app

1. Button mapping per app (config file in `~/Library/Application Support/spp/`, JSON). Each button can send a keystroke or combination via `CGEvent` (needs the **Accessibility** permission) or a driver function (fit view, speed ±, lock rotation or translation, dominant axis).
2. Sensible defaults for Fusion: Fit = home or fit view, T/F/R = standard views, ESC/CTRL/ALT/SHIFT as modifiers, −/+ = speed.
3. Menu bar app (SwiftUI): device status, speed slider, axis invert and lock toggles, per-app profile picker, "pause driver".

**Gate 4:** the user can configure everything without editing files, and the settings persist.

### Phase 5 (optional): LCD

1. **Protocol discovery, black-box only:**
   - first check whether the G19 LCD protocol from `libg19` or `lg4l` works as-is on the LCD interface (the expected format is a 320×240 RGB565 frame plus a header over a bulk or interrupt OUT endpoint)
   - if not, capture USB traffic while the official driver draws on the LCD. Options: Wireshark/USBPcap on a Windows PC with 3DxWare, or usbmon on Linux. Don't use the official Mac driver's internals.
2. Implement LCD output in the daemon: render with CoreGraphics into an RGB565 buffer and send it.
3. Content: the active app's name plus labels for the current button mapping, with page navigation using the LCD keys.

**Gate 5:** the LCD shows our UI cleanly (no garbled text) and updates when the app switches.

### Phase 6: Packaging and release

- `install.sh` / `uninstall.sh`: install the framework, daemon and LaunchAgent; restore the official driver option
- signing: ad-hoc is fine for personal use; document the Developer ID path if the project is published
- README covering install, permissions, Fusion setting ("SpaceMouse driver = Legacy"), troubleshooting, "not affiliated with 3Dconnexion", and the licence
- a short `docs/protocol.md` describing the SpacePilot Pro's HID reports and LCD protocol, written from our own observations

### Phase 7: One-file download (.dmg) on GitHub Releases

- everything inside one app (daemon + LaunchAgent via `SMAppService`, framework payload installed by the app with one password dialog), first-run Setup panel, Uninstall… button, `make dmg`, releases on GitHub
- full plan, decisions D1–D5 and gates 7A–7E: `docs/phase7-dmg.md`

---

## 6. Risks and how to detect them early

| Risk | Detected in | Mitigation |
|---|---|---|
| Fusion refuses to load a non-Autodesk-signed framework (library validation) | Phase 1 | Plan B (hardware adapter) |
| Fusion only works properly in "Latest" (NavLib) mode on Mac | Phase 1 / 3 | Plan B; Legacy loses some Fusion-specific features anyway |
| Struct layout or event semantics wrong → crashes or odd motion | Phase 3 | test client first; compare with open-source client code (Blender, FreeCAD); defensive code |
| Seizing the device needs extra permissions | Phase 2 | document the permission; fall back to non-exclusive open plus ignoring pointer events |
| macOS or Fusion updates break things | ongoing | keep the framework API surface minimal; log everything |
| LCD protocol differs from the G19 | Phase 5 | USB capture on Windows; LCD is optional |

---

## 7. Plan B: hardware adapter (if Gate 1 fails, or as a more robust alternative)

A microcontroller between the SpacePilot Pro and the Mac. It acts as a **USB host** to the SpacePilot Pro and presents itself to the Mac as a supported **"SpaceMouse Pro Wireless (cabled)" (VID 0x256f / PID 0xc631)**, copying that model's descriptors and strings exactly. The **official** 3DxWare and Fusion "Latest" then work unchanged, and no Mac software is needed. Others have done this: an RP2040 emulating a SpaceMouse Pro was recognised on macOS once VID, PID, manufacturer and product strings matched, and open-source DIY spacemice (for example AndunHH/spacemouse and jfedor2/magellan-spacemouse) do the same.

- **Hardware:** Adafruit Feather RP2040 with USB Type A Host, or a Raspberry Pi Pico plus a USB-A socket on 2 GPIOs.
  - First check that the SpacePilot Pro is **full-speed (12 Mb/s)**, since Pico-PIO-USB only does FS/LS host mode.
  - Check whether it has an internal hub; PIO-USB supports hubs.
  - Feed the SpacePilot Pro's 5 V directly from the Mac's VBUS.
- **Firmware:** TinyUSB, starting from the Pico-PIO-USB `host_hid_to_device_cdc` example (host on PIO, device on native USB).
  - Translate the SpacePilot Pro reports (from Phase 0) into SpaceMouse Pro Wireless reports.
  - Map the most useful buttons; handle the extras (speed ±, axis locks) in firmware.
- **Trade-off:** you lose the official LCD labels. The adapter could drive the LCD itself later, reusing the Phase 5 findings.
- Phase 0 (device inventory) is needed for both plans, so it's never wasted work.

---

## 8. How to work with the user

- The user is an engineering student who is comfortable with electronics and code. Explain decisions briefly and keep the progress log short.
- At each gate, summarise what passed or failed, with evidence (log excerpts, screenshots the user takes).
- Ask the user before uninstalling the official driver, using `sudo`, changing LaunchAgents, or installing anything into `/Library`.
- Keep a `NOTES.md` with findings, open questions and decisions. make a new folder for it and git

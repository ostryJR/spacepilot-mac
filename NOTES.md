# NOTES: findings, open questions, decisions

Short running log. Newest entries at the top of each section.

## Status

- **Phase 0: in progress.** Tools built and tested. Waiting for the device to be plugged in to run the
  inventory and the guided capture.

## Findings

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

## Decisions

- **2026-11-30:** Phase 0 tools are written in **Swift with IOHIDManager** (plus C with IOUSBLib for raw descriptors), not Python with hidapi. This needs no extra dependencies and uses the same API the daemon will use. Python scripts are stdlib-only.
- **2026-11-30:** raw captures are logged as **JSONL** (every report as hex, with step markers) and committed under `docs/device/captures/` as evidence; interpretation lives in `analyze_capture.py` and `reports.md`.
- **2026-11-30:** USB serial numbers are never read (`usbdesc`) or are redacted (`inventory.py`), so device docs can be published.

## Open questions

- Does the 3Dconnexion DEXT claim the USB interface itself? If so, no `IOHIDDevice` for 046d:c629 will exist and raw reading needs the DEXT out of the way, which means uninstalling 3DxWare (ask first). We'll find out from `ioreg-service-subtree.txt` once the device is plugged in.
- Does reading the device need **Input Monitoring** permission for the terminal app?
- Does the SpacePilot Pro have an internal hub (LCD and HID behind it)? Is it full-speed? (This matters for Plan B with PIO-USB.)
- Licence: GPLv3 if we borrow from spacenavd or Blender. Not decided yet.
- The GitHub remote isn't created yet: the API call was blocked by the permission classifier (see CLAUDE.md).

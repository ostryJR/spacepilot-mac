# spacepilot-mac: project memory

Open-source user-space macOS driver for the 3Dconnexion SpacePilot Pro on Apple Silicon (the user's M3).
**PLAN.md is the source of truth** (phases, gates, ground rules). NOTES.md holds findings, decisions and open questions. Update both as work progresses.

## Hard rules (from PLAN.md §3, §8)
- Clean-room: never decompile, disassemble, `otool -tv`, `class-dump` or patch any 3Dconnexion binary, and never copy their SDK headers or samples. Use only open-source code (check licences), public docs and black-box observation of the user's own device.
- Never suggest disabling SIP. Ask before `sudo`, uninstalling 3DxWare, changing LaunchAgents or installing into `/Library`.
- Phases are gated: don't start phase N+1 until gate N passes and the user has seen the evidence.
- Physical actions (plugging in, moving the puck, pressing buttons) are the user's job: ask, then analyse the logs.

## Layout
- `tools/hidraw.swift` → `build/hidraw` (IOHIDManager: list / descriptor / read / guided capture to JSONL / buttons = live monitor + IOUSBHost listener on LCD IF0 EP 0x81)
- `tools/usbdesc.c` → `build/usbdesc` (IOUSBLib: descriptors, endpoints, hub chain; read-only, never reads the serial)
- `tools/hidparse.py` (HID report descriptor decoder, stdlib), `tools/inventory.py` (`make inventory` → `docs/device/`), `tools/analyze_capture.py`
- `docs/device/`: inventory output, `reports.md`, `captures/*.jsonl` (raw evidence, committed)

- `framework/stub/` (Phase 1 logging stub of 3DconnexionClient.framework + `stubtest` client). API names, signatures and struct layout come from Blender (GPL-2.0+) and FreeCAD (LGPL-2.0+) client code only.

## Build / environment
- `make` builds both tools with Xcode's `xcrun swiftc` / `clang`. Mac: macOS 26.5.2 arm64, Swift 6.3.3. `python3` = 3.14, stdlib only.
- Interactive capture (`make capture`) must be run by the user in their own Terminal, because it needs stdin.
- macOS includes the report ID as byte 0 of input report buffers.

## Git
- Branch per task (`feat/phase0-device-inventory` is the Phase 0 branch). Claude background jobs work in `.claude/worktrees/<name>` (git-ignored).
- Remote: private `github.com/ostryJR/spacepilot-mac` (default branch `main`). Shipping (user's `/ship`) = ff-merge into `main` in the main checkout, then push.

## Current status
- Phase 0: inventory done (2026-12-01, `docs/device/`). Device 046d:c629 is high-speed, with IF0 = LCD (bulk OUT 0x02) and IF1 = HID (ID1 trans, ID2 rot as int16 ±500; ID3 31 buttons). Apple's HID driver owns it, not the 3Dconnexion DEXT. Seize works without permissions.
- Guided capture done (2026-12-01): axes verified (X right, Y toward the user, Z down, right-handed; ≈31 Hz; zero pair on release); 21/31 button bits mapped. See `docs/device/reports.md`.
- Buttons done: all 31 bits mapped (26 seen, 6–10 inferred). Long press is in the firmware (the held key sends only its secondary bit; a short press is a synthetic ~80 ms tap on release). The keys beside the LCD send nothing without LCD init (Phase 5).
- **Gate 0 PASSED, shipped to main (2026-12-01).**
- **Phase 1 (branch `feat/phase1-fusion-spike`):** see `docs/phase1.md`. Fusion has `disable-library-validation`, and NuBase10.dylib weak-links the Client framework by path and imports 4 functions. The stub (`framework/stub/`, `make stub` / `stubtest` / `install-stub` / `uninstall-stub`) is built and tested. Next: the user uninstalls 3DxWare (keeping the dmg), runs `make install-stub`, starts Fusion in Legacy mode, and Claude reads `~/Library/Logs/spp-stub.log` → Gate 1.
- Fusion lives at `~/Library/Application Support/Autodesk/webdeploy/production/b43a07…/Autodesk Fusion.app` (2706.1.17); the other hash folders are empty shells.
- `make buttons` / `capture` need stdin and live feedback, so the user runs them in Terminal; Claude analyses the JSONL afterwards.

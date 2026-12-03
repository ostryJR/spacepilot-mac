# spacepilot-mac: project memory

Open-source user-space macOS driver for the 3Dconnexion SpacePilot Pro on Apple Silicon (the user's M3).
**PLAN.md is the source of truth** (phases, gates, ground rules). NOTES.md holds findings, decisions and open questions; `docs/device/reports.md` has the HID protocol; `docs/phase1.md` has the Fusion findings. Update them as work progresses.

## Hard rules (from PLAN.md §3, §8)
- Clean-room: never decompile, disassemble, `otool -tv`, `class-dump` or patch any 3Dconnexion binary, and never copy their SDK headers or samples (spacenav-plus ships them, so don't use it). API references are Blender `GHOST_NDOFManagerCocoa.mm` (GPL-2.0+) and FreeCAD `GuiNativeEventMac.*` (LGPL-2.0+) only. Metadata of Fusion's binaries (codesign, `otool -L`, `nm -m -u`) and its text resources is OK.
- Never suggest disabling SIP. Ask before `sudo`, uninstalling or reinstalling 3DxWare, changing LaunchAgents or installing into `/Library`.
- Phases are gated: don't start phase N+1 until gate N passes and the user has seen the evidence and said go.
- Physical actions (plugging in, moving the puck, pressing buttons, Fusion UI) are the user's job.

## Working with the user
- The user gets frustrated by repeated "run this and reply" rounds. Run loggers yourself in the background (`build/hidraw … --duration N --out …` with `run_in_background`) so the user only presses keys and replies. Before handing over any tool, smoke-test it against an always-reporting device: the lid-angle sensor `--vid 0x05ac --pid 0x8104` sends a report every second.
- Interactive modes (`make capture` / `make buttons` with live output) need the user's Terminal.

## Layout
- `tools/hidraw.swift` → `build/hidraw` (IOHIDManager: list / descriptor / read / guided / buttons [--lcm = IOUSBHost listener on LCD IF0 EP 0x81])
- `tools/usbdesc.c` → `build/usbdesc` (IOUSBLib descriptors, qualifier, hub chain; never reads the serial)
- `tools/hidparse.py`, `tools/inventory.py` (`make inventory`), `tools/analyze_capture.py`, `tools/3dxware-footprint.sh` (what's left of 3DxWare; compare with `docs/3dxware-footprint.md`)
- `docs/device/`: inventory, `reports.md`, `captures/*.jsonl` (raw evidence, committed)
- `framework/stub/`: Phase 1 logging stub of 3DconnexionClient.framework + `stubtest`. Targets: `make stub` / `stubtest` / `install-stub` (refuses to overwrite another framework) / `uninstall-stub` (only removes ours, checked by bundle ID). Log: `~/Library/Logs/spp-stub.log`.

## Build / environment
- `make` builds with Xcode's `xcrun swiftc` / `clang`. macOS 26.5.2 arm64, Swift 6.3.3, `python3` 3.14 (stdlib only). Fusion is the only target app (Blender dropped by the user; its source is only an API reference).
- macOS puts the report ID in byte 0 of input report buffers.
- Keep IOKit/CF objects (IOHIDManager, IOUSBHostInterface) in long-lived properties or globals. `_ = makeThing()` frees them at once, which caused the "buttons gets 0 reports" bug.
- IOUSBHost `ioData(withCapacity:)` buffers have a fixed length, so never set `.length`. Interface matching needs `configurationValue: 1`.
- Fusion: `~/Library/Application Support/Autodesk/webdeploy/production/b43a07…/Autodesk Fusion.app` (2706.1.17; the other hash folders are empty shells). Options are in `~/Library/Application Support/Autodesk/Neutron Platform/Options/4BBGQQ55EGXA/NGlobalOptions.xml` (UTF-16).

## Git
- Branch per task; Claude background jobs work in `.claude/worktrees/<name>` (git-ignored). The worktree guard rejects git aimed outside the current worktree (`-C`, `cd …; git`, and even long commands that merely mention "git" in URLs), so keep git commands plain and separate.
- Remote: private `github.com/ostryJR/spacepilot-mac` (default `main`). Shipping is the user's `/shp`: ff-merge into `main` in the main checkout (leave the worktree first), then push.

## Current status (2026-12-02)
- **Gate 0 passed, on `main`.** Device 046d:c629: high-speed with a full-speed config; IF0 = LCD (bulk OUT 0x02, int IN 0x81), IF1 = HID (ID1 trans / ID2 rot as int16 ±500 at ≈31 Hz, frame X right / Y toward the user / Z down, zero pair on release; ID3 = 31 buttons). Long press is in the firmware (separate bits). The keys beside the LCD are silent without LCD init (Phase 5). Seize works without permissions.
- **Gate 1 passed** on `feat/phase1-fusion-spike` (pushed, **not shipped**). Fusion has `disable-library-validation`, and NuBase10.dylib weak-links `/Library/Frameworks/3DconnexionClient.framework` by path. With Preferences → SpaceMouse driver = **Legacy** (needs a Fusion restart), Fusion calls `InstallConnexionHandlers` (message handler only, no added/removed) and `RegisterConnexionClient(sig 0, "Autodesk Fusion", mode 1 takeover, mask 0x3f00 = axes only)`, so the buttons must become keystrokes in the daemon.
- **System state:** 3DxWare is uninstalled (with its own uninstaller; the user has the dmg). Our real framework, the LaunchAgent and the settings app are installed (see "Installed state" below). To revert: `./uninstall.sh`, then reinstall 3DxWare.
- **Phase 2 (`feat/phase2-daemon`, branched from `docs/remove-blender`):** `daemon/` → `build/spp-daemon` (`make daemon`, `daemon-test`, `install-agent`). See `docs/phase2.md` for the status and Gate 2 checklist. Buttons are only logged until Phase 4 (Fusion wants axes only, so buttons become keystrokes in the daemon). Phase 3 sends `'3dSR'` frames to Fusion.
- **Phase 3 (same branch `feat/phase2-daemon`):** `daemon/IPC.swift` (socket `~/Library/Application Support/spp/daemon.sock`, frontmost-only) + `framework/client/client.c` (`make framework` / `fwtest` / `install-framework`). `make fwtest` = an end-to-end replay test, no device needed. See `docs/phase3.md`.
- **Phase 4: Gate 4 PASSED (2026-12-02)** on `feat/phase4-buttons` (on top of `feat/phase2-daemon`). `daemon/Buttons.swift` (keystrokes via CGEvent; modifiers held via a session event tap; driver functions; Menu → opens the settings app), `daemon/Keys.swift` (shared key table), config `buttons`/`apps`/`outputHz`/`paused`, `status.json` heartbeat. `app/SettingsApp.swift` → `make install-app` → `~/Applications/SpacePilot Settings.app` (menu bar; General/Axes/Buttons tabs; shortcut recorder; per-app profiles).
- **Signing / permission (2026-12-02):** `make install-agent` signs the daemon with the local self-signed identity **"spacepilot-mac local signing"** (login keychain; `SIGN_ID` in the Makefile) and `--identifier io.github.ostryjr.spp-daemon`. The designated requirement (identifier + certificate leaf) is stable, so **the Accessibility grant survives rebuilds**. Only if the identity is missing does it fall back to ad-hoc, and then every install needs a re-grant (remove/re-add spp-daemon, then `launchctl kickstart -k gui/$(id -u)/io.github.ostryjr.spp-daemon`).
- Installed state (2026-12-02): our framework in /Library/Frameworks, the LaunchAgent, SpacePilot Settings.app in ~/Applications; config speed 0.5. The user is happy with motion, buttons and the UI.
- **Phase 5 (LCD): Gate 5 PASSED (2026-12-02).** `daemon/LCD.swift`: G19 frame format on IF0 bulk OUT 0x02; LCD keys on EP 0x81 (read **exactly 2 bytes**; no init needed). Pages: Function keys / QuickView / Status; header badges; macOS light/dark (CFPreferences `AppleInterfaceStyle`); pop-ups; LCD menu → on-device quick settings (twist scrolls, slide changes values); LCD brightness = vendor req 0x0a byte 0; puck LED = HID output report 4. Preview with `build/spp-daemon lcd-preview DIR`.
- **Phase 6 done (2026-12-02)** on `feat/phase6-packaging` (from `feat/phase4-buttons`): `install.sh` / `uninstall.sh` (both with `--dry-run`), README rewritten, `docs/protocol.md`, `LICENSE` GPL-3.0-or-later, Settings → About tab (credits: Mikolaj Ostrowski, github.com/ostryJR, email, created with Claude; unofficial note). See `docs/phase6.md`.
- **Gestures (`feat/gestures`):** every button has press / hold / double-click (`daemon/Gestures.swift`). Hold = firmware long press where it exists, else driver-timed 0.5 s (`"<btn>:hold"`). Double-click (`"<btn>:double"`, 0.3 s) is **opt-in**: config `doubleClick` (default off; toggle in the Buttons tab); when off, `Config.mapping(for:)` drops `:double` entries, so the engine, LCD and Settings ignore them. A button stays with the handler (actions vs gestures) that got its press (`gestureBits`).
- Code review fixes (2026-12-02): deferred config save writes the live config and is cancelled by SIGHUP reloads; paused mode still delivers releases; LCD teardown runs on the LCD queue; the daemon releases held keys on SIGTERM/SIGINT; client.c only clears `g_fd` it owns; speed sliders 0.05–5.
- **Profiles / UI / LCD saver (`feat/ui-profiles-screensaver`, 2026-12-02):** several profiles per app: `AppProfile.app`/`appName`, extra profiles keyed `"<bundleID>#<n>"`, `Config.activeProfiles` (bundle → key), helpers `profileKeys/activeProfileKey/profileName/profileTitle/addProfile/cycleProfile`; driver function `nextProfile` (LCD pop-up + header "App · Profile"). Action menu = Nothing / Keystroke… / More ▸ (driver functions); the key editor has no key-cap drawing. Speed range `Config.minSpeed`–`maxSpeed` = 0.02–0.6, default and "speed reset" `defaultSpeed` 0.3 (the selftest motion checks set speed 1 explicitly). LCD off when idle: `lcdScreenSaver` minutes (default 5, 0 = never) → black frame + backlight 0 + puck light off; `puckLightWanted` = setting && !saver && !dark (LCD light key), re-applied in redrawLCD when it changes. Dominant indicator orange on / grey off (rotation, pan/zoom stay green/red).
- **Gate 2 reboot check PASSED (2026-12-02):** after the 22:46 reboot the LaunchAgent started the daemon by itself (~1 min after boot) with device, LCD and Accessibility OK. Sleep/wake: the daemon ran through many sleep cycles without errors, but a device re-attach after wake isn't logged, so that part is still unconfirmed.
- **About tab version line:** "version 1.1 (7) · built <date> from <commit>"; the Makefile stamps `SPPBuildDate`/`SPPGitCommit` into the built Info.plist ("+" = built from uncommitted changes).
- Still open: a real install/uninstall cycle; `make install-framework` for the client.c `g_fd` fix.


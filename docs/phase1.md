# Phase 1: Fusion compatibility spike (go/no-go)

Question: will Autodesk Fusion use a replacement `3DconnexionClient.framework` that isn't made by
3Dconnexion? All findings come from public metadata (code signature, entitlements, library load commands,
imported symbol names) and black-box observation. No disassembly.

## Step 1: code signature and entitlements (2026-12-01) ✅

Fusion 2706.1.17, `com.autodesk.fusion360`, universal (arm64 + x86_64), the only complete copy at
`~/Library/Application Support/Autodesk/webdeploy/production/b43a07003c01dd54425db484d23b1c5e6248a21d/`.

- Signed `Developer ID Application: Autodesk (XXKJ396S2Y)`, **hardened runtime** (`flags=0x10000(runtime)`).
- Entitlements:
  - **`com.apple.security.cs.disable-library-validation` = true**, so Fusion may load frameworks that aren't
    signed by Autodesk or Apple, which includes our ad-hoc-signed one. *This removes the main Gate 1 risk.*
  - `com.apple.security.cs.disable-executable-page-protection`, `com.apple.security.device.audio-input`,
    `com.apple.security.get-task-allow`.
  - No `allow-dyld-environment-variables`, so `DYLD_INSERT_LIBRARIES` and similar tricks won't work. Replacing
    the framework at its path is the only route, which matches the plan.

## Step 2: how Fusion finds the framework (2026-12-01) ✅ (static)

`otool -L` over all 1,759 Mach-O files in the bundle shows two libraries **weak-linking both 3Dconnexion
frameworks by absolute path**:

| Fusion library | links (weak) |
|---|---|
| `NuBase10.dylib` | `/Library/Frameworks/3DconnexionClient.framework/Versions/A/3DconnexionClient` (compat 1.0.0) and `/Library/Frameworks/3DconnexionNavlib.framework/Versions/A/3DconnexionNavlib` (compat 1.0.0) |
| `NaElectronUI10.dylib` | the same two, but imports no symbols from them |

Symbols `NuBase10.dylib` imports (`nm -m -u`):

- from **3DconnexionClient** (Legacy mode): `InstallConnexionHandlers`, `RegisterConnexionClient`,
  `UnregisterConnexionClient`, `CleanupConnexionHandlers`. These are the *old* handler API: no
  `SetConnexionHandlers`, no button mask or control calls.
- from **3DconnexionNavlib** ("Latest" mode): `NlCreate`, `NlReadValue`, `NlWriteValue`, `NlClose`.

Consequences:
- dyld loads whatever framework sits at that path when Fusion starts. There's no `dlopen` path logic to
  fool, and nothing to observe with `sudo fs_usage` (skipped, no sudo needed).
- Our stub must export those four functions (it exports all 11 known ones) and have compatibility
  version ≥ 1.0.0 (it has 1.0.0). With weak linking, a missing symbol would become NULL inside Fusion.
- Fallback idea (not planned): Fusion loads NavLib the same way, so a NavLib replacement would be
  technically possible too.

## Step 3: logging stub ✅ (built and tested, not installed)

`framework/stub/stub.c` → `make stub` → `build/stub/3DconnexionClient.framework`:
universal arm64 + x86_64, ad-hoc signed, install name = the path above, compat/current 1.0.0,
`CFBundleVersion` 1.4.5.653 (the value the installed 3DxWare 10.8 framework reports, so Fusion sees the same),
our own bundle ID `io.github.ostryjr.spacepilot-mac.client-stub`. It logs every call with decoded
arguments to `~/Library/Logs/spp-stub.log` and delivers no events.
`make stubtest` loads it like a client does and calls all 11 functions (all pass).

## Live test, first run (2026-12-01 21:49)

- 3DxWare uninstalled by the user with its own uninstaller. `tools/3dxware-footprint.sh` afterwards shows only
  user preference files, `~/Library/Logs/3Dconnexion` and the 14 pkg receipts (records only). Apps, DEXT,
  LaunchAgent/Daemon and **NavLib framework are gone**.
- Stub installed (`make install-stub`). **Fusion loads it at launch:** `LOADED spp stub … into …/Autodesk Fusion`,
  confirmed with `lsof`. No API calls yet after 5 min.
- The user can't find the "SpaceMouse driver" option. It still exists in Fusion 2706: the English string table
  has `SpaceMousedriver` = "SpaceMouse driver", options `Legacy` / `Latest`, tooltip "Discontinued devices
  should use Legacy", in an option group "Spacemouse" (`UISpaceMouseOptionGroup`). Its placement isn't in any
  text resource. No SpaceMouse option is saved in `NGlobalOptions.xml` (UTF-16), so the defaults are in use.

## Live test, Legacy mode: GATE 1 PASSED (2026-12-01 21:59)

The user found the option, set SpaceMouse driver = Legacy (Fusion: "driver needs to be restarted") and
restarted Fusion. `~/Library/Logs/spp-stub.log`:

```
21:59:28.908 Autodesk Fusion[3298] LOADED spp stub phase1-1.4.5.653 into …/Autodesk Fusion.app/Contents/MacOS/Autodesk Fusion
21:59:53.858 Autodesk Fusion[3298] InstallConnexionHandlers(message=0x10ada3c44, added=0x0, removed=0x0) -> 0
21:59:53.858 Autodesk Fusion[3298] RegisterConnexionClient(signature=0x00000000, name=pascal "Autodesk Fusion", mode=1, mask=0x00003f00) -> clientID 1
```

What this tells Phase 3:
- The handlers are installed about 25 s after launch (probably once the UI or viewport is up). Only a **message handler**
  is set: no device-added or device-removed callbacks.
- Fusion registers with signature 0, a Pascal-string name, **mode 1 (take over)** and **mask 0x3f00**, which means
  axes only. Fusion asks for no button events, so the buttons have to become keystrokes in the daemon (Phase 4).
- No control or prefs calls. The framework must deliver `'3dSR'` device-state messages with axis data to the
  message handler. Struct layout and threading come next (Phase 3 risk).
- The setting only takes effect after restarting Fusion. With "Latest" selected, Fusion doesn't call the Legacy API.
- The Blender step (old plan step 5) was dropped: the user does not use Blender, and Fusion is the only target.

## Steps 3–4 on the real system (need the user)

1. Keep a 3DxWare installer (`.dmg`) so it can be reinstalled at any time.
2. Uninstall 3DxWare with `/Applications/3DconnexionUninstaller.app` (admin password; a reboot may be
   needed for the DEXT). One uninstaller covers the whole suite the `.dmg` installed (14 packages plus
   script-created apps, the DEXT and the LaunchAgent: see [3dxware-footprint.md](3dxware-footprint.md)).
   Don't delete files by hand. Afterwards run `sh tools/3dxware-footprint.sh` and compare; report any leftovers
   before touching them.
3. `make install-stub` (asks for your password; refuses if any `3DconnexionClient.framework` still exists).
4. Start Fusion → Preferences → General → SpaceMouse driver = **Legacy** (if that option still exists) → restart Fusion.
5. `cat ~/Library/Logs/spp-stub.log`

**Gate 1 passes** if the log shows `LOADED … into …/Autodesk Fusion` and calls to `InstallConnexionHandlers` +
`RegisterConnexionClient`. Undo: `make uninstall-stub`, then reinstall 3DxWare from the `.dmg`.

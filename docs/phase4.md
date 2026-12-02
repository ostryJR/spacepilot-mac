# Phase 4: buttons, settings, menu bar app

Started 2026-12-01 after Gate 3 passed (user). Branch `feat/phase4-buttons` (from `feat/phase2-daemon`).

## Why the driver handles buttons itself

Fusion registers with mask `0x3f00` (axes only), so it never asks the driver for button events. In
Legacy mode the original 3DxWare also acted on buttons itself (keystrokes, driver functions). We do the same.

## Step 1: button actions in the daemon ✅ built

`daemon/Buttons.swift` + `Config.buttons` / `Config.apps` (in `config.json`):

```json
{
  "speed": 0.5,
  "buttons": { "Top": { "action": "key", "key": "t", "modifiers": ["cmd", "shift"] }, "Fit": { "action": "none" } },
  "apps": { "com.autodesk.fusion360": { "buttons": { "1": { "action": "key", "key": "e" } } } }
}
```

- Button names: Menu, Fit, Top, Left, Right, Front, Bottom, Back, Roll CW, Roll CCW, ISO1, ISO2, 1–10, Esc, Alt, Shift,
  Ctrl, Rotation, Pan/Zoom, Dominant, +, − (held T/R/F/rotate/ISO1/1–5 give Bottom/Left/Back/Roll CCW/ISO2/6–10).
- Actions: `key` (with optional `modifiers`: cmd/shift/option/control), `speedUp`/`speedDown` (×1.25, saved), `speedReset`,
  `toggleRotation`, `toggleTranslation`, `toggleDominant` (saved), `none`.
- Keys mirror the button: down on press, up on release, so the SpacePilot's Esc/Ctrl/Alt/Shift behave like held keys.
  All held keys are released if the device is unplugged.
- Defaults: Esc/Ctrl/Alt/Shift → keys, +/− → speed, Rotation/Pan-Zoom/Dominant → locks, Fit → F6 (Fusion's Fit; verify).
  Views and 1–10 have no default because Fusion has no fixed view shortcuts. Assign your own (Fusion lets you set custom shortcuts).
- Mapping = global `buttons` overlaid by `apps[<bundle id of the frontmost app>].buttons`; entries in the file overlay
  the built-in defaults.
- Permission: posting keystrokes needs **System Settings → Privacy & Security → Accessibility → spp-daemon**.
  The daemon is ad-hoc signed and there's no signing identity on this Mac, so **every daemon update needs the permission re-ticked**.
- Tests: `make daemon-test` 15/15 (mapping overlay, per-app override, key-name table).
- Installed as the LaunchAgent at 22:39. Fusion's framework reconnected to the restarted daemon by itself.

## Step 2: menu bar app (next)

SwiftUI menu bar app: device and daemon status, speed slider, invert/lock/dominant toggles, button mapping per app,
pause. It writes `config.json` and SIGHUPs the daemon. Gate 4: everything configurable without editing files,
settings persist.

## User test 1 (2026-12-01 23:16–23:23) → fixes

| report | finding (from logs and the manual) | fix |
|---|---|---|
| cursor stays as Fusion's orbit-centre mark | the daemon sent a frame for every device report, including a stream of zeros while the cap rested with noise | one zero frame after motion, then silence (`IPCServer.send`) |
| Shift doesn't work | a synthetic Shift key event doesn't add Shift to the user's real mouse clicks | while a modifier button is held, a session **event tap** ORs the flag into mouse/key events, plus a `flagsChanged` event |
| slight stutter | the device reports unevenly every 24–32 ms (~31 Hz) | the daemon re-sends the latest frame on a steady clock while moving, `outputHz` (default 60) |
| Fit (F6) does nothing in Fusion | synthetic F-keys lacked the fn flag that real Mac F-keys carry | F-keys and arrow keys get `.maskSecondaryFn`; still to verify |
| Menu: open driver settings? | manual: "Menu key opens the 3DxWare … control panel" | default Menu → `openSettings` (opens SpacePilot Settings.app) |
| lock buttons "mismatched" | the manual says **Dominant = top, Pan & Zoom = middle, Rotation = bottom**; the log shows top→bottom = bits 28/27/26 = exactly that. The session ended with all three on + speed 0.06, so the puck barely moved, and there was no feedback | mapping unchanged; state is now shown in the menu bar app; config reset to speed 0.5, no locks |
| wants a UI | — | **SpacePilot Settings.app** (below) |

Manual (user-provided `SpacePilotPro.pdf`, 3DX-500157 3-2009): the LCD control keys (arrows, OK, Home, Back, LCD, LCD Menu)
belong to the LCD module → Phase 5. QuickView: T/B, F/Bk, R/L, ISO1/ISO2 and 90° rotation (CW/CCW) as short/long press.

## Step 2: SpacePilot Settings.app ✅ built and installed (23:32)

`app/SettingsApp.swift` (SwiftUI, macOS 14+, LSUIElement) → `make settings-app` / `install-app` → `~/Applications/SpacePilot Settings.app`.
It shares `Config` and the key table with the daemon (`daemon/Model.swift`, `daemon/Keys.swift`).
- Menu bar: driver, device and permission status, connected apps; speed slider; Rotation, Pan/Zoom, Dominant and Pause toggles; Settings…
- Window: **General** (speed, deadzone, update rate, toggles, open at login), **Axes** (scale and invert per axis),
  **Buttons** (all 31 functions grouped as on the device; action picker; shortcut recorder; profiles "All apps" + per app).
- Saves `config.json` (debounced 0.3 s) and SIGHUPs the daemon. Reads `status.json`, which the daemon writes on change and every 2 s.
- The daemon picks up `paused` (no motion or actions) and writes `status.json`.

## User test 2 (2026-12-02 00:12)

- Fit works (it already did before; the fn flag doesn't hurt).
- The Menu key opened the settings only once. The first press launched the app, whose SwiftUI `Window` opened at launch.
  Later presses only "opened" the running menu bar app, which had no window left to show. Fix (app only, so the daemon
  keeps its Accessibility grant): an AppKit-owned settings window. `applicationShouldHandleReopen` shows it (macOS sends
  reopen when a running app is opened again), and it also opens at launch unless launched as a login item.
  Verified: launch → 1 window; a second `open` → same pid, window shown.
- Accessibility re-granted; the daemon restarted with "permission: granted".

## Gate 4: PASSED (user, 2026-12-02)

User after test 2: "everything works". That covers the Menu key (repeatedly), the cursor going back to normal after
motion, smoothness at 60 Hz, Shift + click, the lock indicators in the menu bar app, and settings that are editable
in SpacePilot Settings and persist in `config.json`.

## Graphical settings (2026-12-02, user request)

Based on the device layout in the user's feature guide (`SpacePilotPro.pdf`, rendered with PDFKit and viewed):
- **Buttons tab** (`app/DeviceViews.swift`): two columns mirroring the device. Left wing: ESC/CTRL/ALT + SHIFT,
  function-key cross 1 2 / 5 / 3 4 (hold = 6–10), MENU. Right wing: −/+, navigation keys (Dominant top,
  Pan & Zoom middle, Rotation bottom), QuickView cross (90° rotate, T/B, ISO1/ISO2, F/BK, R/L), FIT. Key caps are drawn like
  the device's (white primary label, blue long-press label). Each tile shows its press and hold actions with icons
  (⏱ = hold). Click → popover editor (action picker with icons + shortcut recorder) for press and hold. Profiles: All apps + per app.
- **Axes tab**: Pan & Zoom and Rotation cards (each with an enable switch), one row per axis with a motion icon,
  a slow/fast scale slider and an invert button; "Dominant axis only" and "Reset axes".
- **Icons** on every option in General, the menu bar popover (switches aligned) and the action pickers.
- Dev aid: `SpacePilotSettings --snapshot DIR` renders the tabs to PNG (used to check the layout); screenshots in `docs/img/`.
- Axis icons (user request): `CapIcon`, **our own vector drawing** in the style of the feature guide's 6DoF pictograms
  (a white controller cap with a waist and groove, blue 3D arrows): pan X ←→, pan Y into depth, zoom ↕, tilt
  forward/back curl over the front, tilt left/right arc over the top, twist curl around the base. The manual's artwork
  itself is not copied into the repo. The icon mirrors when the axis is inverted.
- Redesign 2 (user sketch, 2026-12-02): the Buttons page is a tight two-column layout. The 5-key crosses (function keys,
  QuickView) are drawn as one block (four quadrants + centre key) with **leader lines to a text column**, in the order
  top-left, top-right, centre, bottom-right, bottom-left, the outer two routed around the block as in the sketch. Each line
  shows the press action and ⏱ hold action; click to edit. Menu and Fit moved into the **Keys** card (ESC/CTRL/ALT/SHIFT/MENU/FIT);
  Navigation = Dominant, Pan & Zoom, Rotation, −, +. Axis cap icons are now small (36×27) and single-colour (`Color.primary`).
- Affordance + readability (2026-12-02): every action is a pill button with a ⌄ chevron ("Assign…" when empty); rows highlight on hover with a pointing-hand cursor and a tooltip. Axis icons: arrows ~1.7× thicker, cap drawn at 80 %, icon 44×33.
- Icon round 3 (2026-12-02): all rotation icons have two-way arrows; the 100×74 design sits in a 120×94 box (no
  clipping). Gemini (via the user's /gemini skill, with screenshots) found tilt forward/back read as screen-plane rotation
  and tilt left/right + twist as two halves of one yaw. Fix: the **cap itself shows the tilt**: pitched toward the viewer
  (taller top ellipse) for Rx, rocked −14° for Ry; twist keeps the ring at the base (yaw is correct for twist). Bolder cap
  outline; pan-Y and zoom arrows moved off the rim. Buttons: "Press" / "⏱ Hold" column headers above the callouts,
  origin dots at the key end of each leader line. The callout line order stays as the user sketched it.
- Window placement + popover (2026-12-02): the settings window opened partly off-screen right (centred before SwiftUI sized it). Now setContentSize first, then centred on the screen under the mouse inside visibleFrame (verified: 900×712 at x 306 on a 1512-wide screen). Settings… closes the MenuBarExtra popover (dismiss + orderOut of the MenuBarExtra window) before showing the window.

## Press / hold / double-click for every button (2026-12-02, branch `feat/gestures`)

`daemon/Gestures.swift`. Hold: firmware long press where it exists (1–5 → 6–10, T/F/R → B/BK/L, ISO1 → ISO2, 90° → ↺);
otherwise driver-timed (0.5 s, mapping key `"<button>:hold"`). Double-click: two taps within 0.3 s (`"<button>:double"`),
any key. **Opt-in:** keys without hold/double actions bypass the engine (instant; Ctrl/Alt/Shift stay real held modifiers).
A managed key fires its actions as taps; a double-click assignment delays that key's single press by ~0.3 s.
Settings → Buttons: Press / Hold / Double columns everywhere; the editor explains the modifier trade-off. LCD: a "2×" line
in orange when a key has a double-click action. Selftest 20/20 (5 gesture tests).

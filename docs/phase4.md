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

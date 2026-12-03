# Changelog

## Unreleased

- **Views in Fusion:** the QuickView keys (Top/Bottom, Front/Back, Right/Left, ISO1/ISO2, 90° roll) now change
  Fusion's view, through a small SpacePilot add-in for Fusion that the app's Setup installs (restart Fusion once).
  Any key can use them: "Fusion view" in its action menu.
- Setup offers to remove an old 1.1 app copy from `~/Applications` (quits it, moves it to the Bin).
- `./uninstall.sh` also takes the driver and the login item off macOS's Login Items list (new
  `SpacePilotSettings --unregister`), so no stale "spp-daemon" entry is left behind.

## 1.2 (2026-12-03)

First downloadable release: one `.dmg`, no Terminal needed.

**New**
- **One app does everything.** SpacePilot Settings now contains the driver and the Fusion framework. Drag it to
  Applications, open it, and follow the Setup steps on the General tab (start the driver, install Fusion support, allow
  keystrokes). **Uninstall the driver…** removes it all again.
- **Names on the LCD.** Every key action can have a name ("Extrude" instead of "E"), typed next to the action in the
  Buttons tab. Keys without an action can be named too; the name shows up once an action is assigned.
- **New Buttons tab layout:** one row per press / hold / double-click, each with its action and its LCD name.
- **Swap zoom direction** (Axes tab): swaps which push of the cap zooms, up/down or forward/back, like 3DxWare's switch.
- **About tab** shows the version, build number, build date and git commit.

**Fixed**
- Fusion could keep "moving" (its orbit cursor stayed) if the last motion report got lost: the driver now stops after
  0.2 s of silence from the device.
- Replacing the app with a newer version no longer leaves the driver stopped.
- Typing in the Buttons tab was laggy.

**Upgrading from a source install (`install.sh`, 1.1 or earlier):** in the old app, turn off "Open at login", quit
it and delete `~/Applications/SpacePilot Settings.app` (the new one lives in /Applications). Then open the new app:
its Setup replaces the old LaunchAgent. Your settings are kept.

## 1.1

Source install with `install.sh`: 6-DoF navigation in Fusion, all 31 buttons, the colour LCD (turns off when idle,
with the puck light), several profiles per app, and the settings app.

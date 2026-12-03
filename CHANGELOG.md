# Changelog

## 1.2 (2026-12-03)

First downloadable release: one `.dmg`, no Terminal needed.

**New**
- **One app does everything.** SpacePilot Settings now contains the driver and the Fusion framework. Drag it to
  Applications, open it, and follow the Setup steps on the General tab (start the driver, install Fusion support, allow
  keystrokes). **Uninstall…** removes it all again.
- **Names on the LCD.** Every key action can have a name ("Extrude" instead of "E"), typed next to the action in the
  Buttons tab. Keys without an action can be named too; the name shows up once an action is assigned.
- **New Buttons tab layout:** one row per press / hold / double-click, each with its action and its LCD name.
- **Swap zoom direction** (Axes tab): zoom by pushing the cap forward/back instead of pulling it up/down.
- **About tab** shows the version, build number, build date and git commit.
- The LCD turns fully off when idle (and the puck light with it).

**Fixed**
- Fusion could keep "moving" (its orbit cursor stayed) if the last motion report got lost: the driver now stops after
  0.2 s of silence from the device.
- Replacing the app with a newer version no longer leaves the driver stopped.
- Typing in the Buttons tab was laggy.

**Upgrading from a source install (`install.sh`, 1.1 or earlier):** open the new app; its Setup replaces the old
LaunchAgent. Your settings are kept.

## 1.1

Source install with `install.sh`: 6-DoF navigation in Fusion, all 31 buttons, the colour LCD and the settings app.

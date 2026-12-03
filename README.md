# spacepilot-mac

An open-source, user-space driver that brings the discontinued **3Dconnexion SpacePilot Pro** back to life on
**Apple Silicon Macs**. 3Dconnexion's current driver (3DxWare 10.8) still drives its buttons and LCD on Apple Silicon,
but ignores the puck's motion.

It is only a driver running on your Mac: nothing is flashed or changed on the device itself, and removing it leaves
the SpacePilot exactly as it was ([what it doesn't change](#what-it-doesnt-change)).

> **Unofficial.** Not affiliated with, endorsed by, or supported by 3Dconnexion or Logitech. 3Dconnexion, SpacePilot and
> 3DxWare are trademarks of their respective owners. This project contains no 3Dconnexion code, headers or binaries.
> Everything about the device was learned from open-source projects and black-box observation of our own hardware
> ([docs/protocol.md](docs/protocol.md)).

## What works

- **6-DoF navigation in Autodesk Fusion** (SpaceMouse driver = *Legacy*) through a drop-in replacement for
  `3DconnexionClient.framework`. Motion goes only to the app in front, at a steady 60 Hz.
- **All 31 button functions**, including the long-press variants (6–10, Bottom/Left/Back, ISO2, roll CCW). Each can send a
  keystroke (Esc/Ctrl/Alt/Shift are real held modifiers) or a driver function (speed ±, rotation / pan-zoom lock,
  dominant axis, open settings), globally or per app.
- **Views in Fusion** on the QuickView keys (Top/Bottom, Front/Back, Right/Left, ISO1/ISO2, Home, 90° roll), through
  a small add-in for Fusion (`fusion/SpacePilot`, installed by the app's Setup) that changes the view with Fusion's
  API: Fusion's Legacy mode has no view commands.
- **The colour LCD** with our own screens: function keys and QuickView labels for the active app, a status page,
  pop-ups on button presses, light/dark following macOS, and an on-device quick-settings menu (LCD menu key; twist the puck
  to scroll, slide it to change values). Plus LCD brightness and the blue puck light.
- **SpacePilot Settings**, a menu bar app to configure everything: speed, deadzone, update rate, per-axis scale and
  invert, button mapping with a shortcut recorder, per-app profiles, LCD brightness, puck light, pause.

<p align="center"><img src="docs/img/settings-buttons.png" width="49%"> <img src="docs/img/settings-axes.png" width="49%"></p>
<p align="center"><img src="docs/img/lcd-dark-page0.png" width="32%"> <img src="docs/img/lcd-dark-page1.png" width="32%"> <img src="docs/img/lcd-dark-menu.png" width="32%"></p>

## Compared with 3DxWare

What spacepilot-mac does, next to 3Dconnexion's own driver (3DxWare 10 for Mac, as we used it with this device).

| | Meaning |
|---|---|
| ✅ | like 3DxWare |
| 🆕 | new in spacepilot-mac |
| ➖ | only in 3DxWare, not here (yet) |

**Motion**

| Feature | |
|---|---|
| 6-DoF navigation in Autodesk Fusion | ✅ and fixed: 3DxWare 10.8 ignores the puck's motion on Apple Silicon |
| Speed, per-axis invert, dominant axis, rotation and pan/zoom locks | ✅ |
| Swap zoom direction (forward/back ↔ up/down) | ✅ |
| Deadzone, per-axis scale, output rate (Hz) | 🆕 |
| Safety stop when the device goes silent mid-move (no "still moving" cursor) | 🆕 |
| Support for many other apps (3DxWare's navigation library) | ➖ Fusion only, in its *Legacy* driver mode |

**Buttons**

| Feature | |
|---|---|
| All 31 functions, including the long-press keys (6–10, Bottom/Left/Back, ISO2, roll CCW) | ✅ |
| Keystrokes or driver functions per key, globally or per app | ✅ |
| QuickView keys switch Fusion's views (Top, Front, Right, Iso, 90° roll) | ✅ through our Fusion add-in |
| Esc / Ctrl / Alt / Shift work as real held modifiers | ✅ |
| Press-and-hold action on every key, double-click actions | 🆕 |
| Several profiles per app, switched from a key | 🆕 |
| Radial menus, macros, virtual numpad, the apps' command lists | ➖ |

**LCD and lights**

| Feature | |
|---|---|
| Function key labels for the app in front, pop-ups on button presses | ✅ |
| Your own names for keys on the LCD ("Extrude" instead of E) | ✅ |
| LCD brightness, puck light, display off when idle | ✅ |
| Status page, on-device quick-settings menu (twist and slide the puck), light/dark following macOS | 🆕 |

**Everything else**

| Feature | |
|---|---|
| Open source, no kernel extension, System Integrity Protection stays on | 🆕 |
| Menu bar settings app with a pause switch | 🆕 |
| Intel Macs, other 3Dconnexion devices | ➖ SpacePilot Pro on Apple Silicon only |

## What it doesn't change

- **Not the device's firmware.** spacepilot-mac never flashes or rewrites the SpacePilot Pro's firmware or settings.
  It only reads the device's reports and sends the same kind of runtime commands a driver normally sends: the LCD
  image, LCD brightness and the puck light.
- **Not other software.** Autodesk Fusion and 3Dconnexion's files are never patched. Fusion loads our separate
  replacement `3DconnexionClient.framework`; 3DxWare has to be removed with its own uninstaller first.
- **Not your Mac's security.** No kernel extension or DriverKit driver, and System Integrity Protection stays on. It is
  an ordinary app with a background agent, and the uninstaller removes everything it installed.

Uninstall it and reinstall 3DxWare at any time, and the SpacePilot works with the official driver as before.

## Requirements

- An Apple Silicon Mac with macOS 14 or later (developed on macOS 26)
- Only to build from source: Xcode or the Command Line Tools (`xcode-select --install`)
- A SpacePilot Pro (USB 046d:c629)
- **3DxWare must not be installed**: remove it with `/Applications/3DconnexionUninstaller.app` (keep its `.dmg` to go back).

## Install

**Download (recommended).** Get `SpacePilot-<version>.dmg` (1.2 or later) from the
[Releases page](https://github.com/ostryJR/spacepilot-mac/releases), open it and drag **SpacePilot Settings** to
Applications. Then:

1. Open the app from Applications. It isn't notarized by Apple, so macOS blocks it the first time: open
   **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
2. Follow the **Setup** steps at the top of the app's General tab:
   - **Start the driver**, then allow it in **System Settings → General → Login Items** ("spp-daemon") if macOS asks.
   - **Install Fusion support** (asks for your password once: it copies the framework to `/Library/Frameworks`).
   - **Allow keystrokes** in Privacy & Security → Accessibility (only needed for buttons that send keystrokes).
3. **Autodesk Fusion → Preferences → General → SpaceMouse driver = Legacy**, then restart Fusion.

Remove 3Dconnexion's 3DxWare first, with its own uninstaller: the app refuses to replace a framework that isn't ours.
To update, replace the app in Applications with the new one and open it; the driver restarts by itself.

**From source** (needs the Xcode command line tools):

```sh
git clone https://github.com/ostryJR/spacepilot-mac.git && cd spacepilot-mac
./install.sh            # builds the app, copies it to /Applications and opens it; then follow its Setup steps
```

Everything lives in the app (`/Applications/SpacePilot Settings.app`): the driver, its LaunchAgent and the framework
it installs. Settings stay in `~/Library/Application Support/spp/`, the log in `~/Library/Logs/spp-daemon.log`.

## Use

- Settings: click the cube in the menu bar, or press **Menu** on the SpacePilot.
- LCD keys: ◀ ▶ pages · ▲ ▼ speed · Home status page · Back previous · LCD light screen off · **LCD menu** quick settings.
- Speed: **+ / −** on the device, the slider, or ▲ ▼.
- Config file (written by the app): `~/Library/Application Support/spp/config.json`. Log: `~/Library/Logs/spp-daemon.log`.

## Troubleshooting

| symptom | fix |
|---|---|
| The puck moves the mouse pointer | the daemon isn't running: `launchctl print gui/$(id -u)/io.github.ostryjr.spp-daemon`, see the log |
| Nothing happens in Fusion | SpaceMouse driver must be **Legacy** and Fusion restarted; check `~/Library/Logs/spp-framework.log` for `RegisterConnexionClient` |
| Esc/Shift/Fit or shortcuts do nothing | allow keystrokes in the app's Setup (Privacy & Security → Accessibility) |
| Too fast / slow | +/− on the device, or Speed in the settings app |
| Want the official driver back | **General → Uninstall the driver…** in the app, then reinstall 3DxWare from its `.dmg` |

## Uninstall

In the app: **General → Uninstall the driver…** (stops the driver, removes the framework, optionally your settings),
then drag the app to the Bin. From a source checkout, `./uninstall.sh` does the same from Terminal and also cleans up
older source installs (`--all` also removes settings and logs).

## How it works

```
SpacePilot Pro ──HID (seized)──▶ spp-daemon (LaunchAgent) ──Unix socket──▶ 3DconnexionClient.framework (inside Fusion)
               ◀──LCD frames/keys──┘   │ buttons → keystrokes / driver functions        └▶ '3dSR' messages to Fusion
                                       └ config.json ◀── SpacePilot Settings.app
```

The development history (findings, gates, decisions) is in [NOTES.md](NOTES.md) and `docs/phase*.md`; the rules
the code was written under are in [docs/clean-room.md](docs/clean-room.md).

## Developer tools

| command | what it does |
|---|---|
| `make daemon` / `framework` / `settings-app` | build the parts into `build/` |
| `make daemon-test` | self-tests + replay of a recorded capture through the parser |
| `make fwtest` | end-to-end test without the device (recorded capture → daemon → framework → a Fusion-style client) |
| `build/spp-daemon lcd-preview DIR` | render the LCD screens to PNG |
| `build/hidraw list / read / guided / buttons` | raw HID inspection and guided capture (Phase 0) |
| `build/usbdesc`, `make inventory` | USB descriptors and the device inventory in `docs/device/` |
| `build/lcdtest`, `tools/usbpcap_dump.py` | LCD probe; analyse a Windows USBPcap capture |

## Credits

Made by **Mikolaj Ostrowski** · [github.com/ostryJR/spacepilot-mac](https://github.com/ostryJR/spacepilot-mac) · created with Claude (Anthropic).
API names and struct layout come from Blender's and FreeCAD's open-source 3Dconnexion client code; the LCD frame format
comes from the open-source Logitech G19 Linux daemon.

## Licence

GNU General Public License v3.0 or later. See [LICENSE](LICENSE).

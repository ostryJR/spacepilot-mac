# spacepilot-mac

An open-source, user-space driver that makes the discontinued **3Dconnexion SpacePilot Pro** usable on
Apple Silicon Macs. 3DxWare 10.8 on Apple Silicon handles the device's buttons and LCD but ignores
puck motion. The goal is to get 6-DoF motion working in Autodesk Fusion (Legacy SpaceMouse mode),
followed by button mapping, settings and, eventually, our own LCD content.

**Status:** Phase 0 (device protocol) and Phase 1 (Fusion loads our framework) done; Phase 2 (daemon) next. See [PLAN.md](PLAN.md) for the full plan
and [NOTES.md](NOTES.md) for findings and decisions.

> Not affiliated with or endorsed by 3Dconnexion or Logitech. This project contains no 3Dconnexion
> code, headers or binaries. Everything about the device is learned from open-source projects and
> black-box observation of our own hardware.

## Build

Requires Xcode (or the Command Line Tools) on macOS 14 or later, Apple Silicon.

```sh
make            # builds build/hidraw and build/usbdesc
```

## Phase 0 tools

| tool | what it does |
|---|---|
| `build/hidraw list` | every HID device macOS sees (VID:PID, usages, report sizes) |
| `build/hidraw read [--seize] [--duration S] [--out f.jsonl]` | prints each raw input report with a timestamp (default device 046d:c629) |
| `build/hidraw guided` | interactive capture: walks you through all 12 puck motions and every button, then logs to JSONL |
| `build/hidraw buttons` (`make buttons`) | live button monitor: names, press and release, hold time; also listens on the LCD interface's interrupt IN endpoint |
| `build/usbdesc [--hid-report]` | USB device and configuration descriptors: interfaces, endpoints, speed, power, hub position |
| `tools/hidparse.py --ioreg --vid 0x046d --pid 0xc629` | decodes the HID report descriptor into a report layout |
| `tools/inventory.py` (`make inventory`) | runs all of the above into `docs/device/` (serial numbers redacted) |
| `tools/analyze_capture.py <log>` | turns a guided capture into axis and button tables |

All Phase 0 tools are read-only: they never write to the device or change system settings.

## Phase 1: logging stub (go/no-go for Fusion)

| command | what it does |
|---|---|
| `make stub` | builds `build/stub/3DconnexionClient.framework`, a replacement that only logs API calls |
| `make stubtest` | loads the built stub like a client does and calls every function (nothing is installed) |
| `make install-stub` / `make uninstall-stub` | installs/removes it in `/Library/Frameworks` (asks for your password; won't overwrite 3DxWare's, and only removes ours) |

See [docs/phase1.md](docs/phase1.md) for findings and the test procedure.

## Licence

To be decided before the first public release (GPLv3 if we reuse code from spacenavd or Blender).

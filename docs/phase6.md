# Phase 6: packaging and release

Branch `feat/phase6-packaging` (from `feat/phase4-buttons`), 2026-12-02.

| PLAN.md §5 item | done |
|---|---|
| `install.sh` / `uninstall.sh`: install framework, daemon, LaunchAgent; restore the official-driver option | ✅ `install.sh [--dry-run]` checks requirements, refuses while 3DxWare's framework is present, builds, creates the signing identity if missing, installs framework (sudo) + agent + app, prints the remaining steps. `uninstall.sh [--all] [--dry-run]` removes only our files (framework only if its bundle ID is ours); `--all` also removes config, logs and the identity. |
| Signing: ad-hoc for personal use; document the Developer ID path | ✅ a local self-signed identity "spacepilot-mac local signing" (stable designated requirement, so Accessibility survives rebuilds). For a public release with a Developer ID: sign the daemon, framework and app with `Developer ID Application`, enable the hardened runtime (`--options runtime`), notarise with `xcrun notarytool submit … --wait`, then staple. |
| README: install, permissions, Fusion setting, troubleshooting, "not affiliated", licence | ✅ rewritten |
| `docs/protocol.md` (HID reports, LCD protocol) from our own observations | ✅ |
| Licence | ✅ GPL-3.0-or-later (`LICENSE`); can still be changed: no third-party code was copied |
| Settings app credits + unofficial note (user request) | ✅ About tab: version, "Unofficial" notice, credits (Mikolaj Ostrowski, github.com/ostryJR, email, created with Claude), licence. App version 1.0 (6). |

Checks: `bash -n` for both scripts; `--dry-run` runs of both; the installer's build step (`make all daemon framework
settings-app`) succeeds; every file the README references exists; the About tab was checked in a snapshot render and the app installed.
**Not run for real** (it would reinstall the working setup and needs sudo): a full `./install.sh` / `./uninstall.sh` cycle.

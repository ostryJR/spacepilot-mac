# Phase 7 plan: one-file download (.dmg) on GitHub Releases

Status: **plan only, nothing implemented yet** (2026-12-03, branch `feat/dmg-release`).

## Goal

Someone with a SpacePilot Pro downloads **one file**, `SpacePilot-<version>.dmg`, from the repo's GitHub Releases page,
drags the app to Applications, opens it, and the app sets everything else up. Uninstalling is a button in the app.
No Terminal and no Xcode needed. `install.sh` stays for building from source.

Not in scope now: Developer ID signing and notarization (paid), automatic updates (Sparkle), Intel Macs.

## What changes

| Piece | Today (`install.sh`) | In the .dmg version |
|---|---|---|
| Settings app | `~/Applications/SpacePilot Settings.app` (UI only) | `/Applications/SpacePilot Settings.app`, contains everything below |
| Daemon | `~/Library/Application Support/spp/bin/spp-daemon` | inside the app: `Contents/MacOS/spp-daemon` |
| LaunchAgent | plist written to `~/Library/LaunchAgents` by `make install-agent` | plist inside the app: `Contents/Library/LaunchAgents/io.github.ostryjr.spp-daemon.plist` (`BundleProgram`), registered by the app with `SMAppService.agent` |
| Framework | `sudo ditto` by `make install-framework` | payload in `Contents/Resources/3DconnexionClient.framework`; the app copies it to `/Library/Frameworks` after one admin-password dialog |
| Signing | daemon signed with the local identity "spacepilot-mac local signing"; app and framework ad-hoc | the whole app (daemon first, then the bundle) signed with one **release identity** (see D2) |
| Uninstall | `./uninstall.sh` | **Uninstall…** button in the app (plus `uninstall.sh` for source installs) |
| Config, status, logs | `~/Library/Application Support/spp/`, `~/Library/Logs/` | unchanged |

Bundle layout:

```
SpacePilot Settings.app/Contents/
  Info.plist                      version (by hand), build = commit count, SPPGitCommit, SPPBuildDate
  MacOS/SpacePilotSettings        settings UI + setup + uninstall
  MacOS/spp-daemon                the driver (identifier io.github.ostryjr.spp-daemon)
  Library/LaunchAgents/io.github.ostryjr.spp-daemon.plist
  Resources/3DconnexionClient.framework
  Resources/AppIcon.icns          new: the app has no icon yet
```

## Decisions for the user (recommendation first)

- **D1 App name.** Keep "SpacePilot Settings" (no re-grants, the About tab already says "Unofficial"). Renaming the
  bundle ID later costs everyone one Accessibility re-grant. "SpacePilot" is 3Dconnexion's trademark, so a fully neutral
  name is the safer choice if the project gets popular; this can wait.
- **D2 Signing.** Use a dedicated self-signed **release certificate** (free). Every release is signed with the same
  certificate, so on every Mac the Accessibility grant survives updates. Gatekeeper still treats it as an "unidentified
  developer": each user approves it once via System Settings → Privacy & Security → **Open Anyway** (on macOS 15 and
  later, right-click → Open no longer skips this). The certificate must be backed up (exported `.p12` in a password
  manager): if lost, every user has to re-grant Accessibility on the next update. The alternative is an Apple Developer
  ID ($99/year) + notarization: no warnings at all. That can be added later without changing anything else.
- **D3 Where releases are built.** First by hand: `make dmg` on your Mac, then upload on GitHub's "Draft a new release"
  page. Later, optionally, a GitHub Actions workflow that builds and attaches the .dmg when a `v*` tag is pushed
  (needs the release certificate as a repo secret; private repos pay 10× minutes for macOS runners).
- **D4 Repo visibility.** Releases of a private repo can only be downloaded by you and collaborators. To share it, the
  repo has to become public. Your call, not needed for steps 7A–7D.
- **D5 Architectures.** arm64 only (that is what is tested). Universal (arm64 + x86_64) is cheap to build but untested.

## First-run setup in the app

A **Setup** panel at the top of the General tab, shown until every step is ✓ and re-checked at each launch:

1. **Location.** The app must run from `/Applications` (or `~/Applications`). Run from the .dmg, macOS runs it from a
   random read-only path (App Translocation) and registering the agent would break. Shows "Drag the app to
   Applications first".
2. **3DxWare check.** If `/Library/Frameworks/3DconnexionClient.framework` exists and isn't ours (bundle ID check, as in
   `install.sh`), explain how to remove 3DxWare with 3Dconnexion's own uninstaller, and stop.
3. **Old source install.** If the `install.sh` LaunchAgent (`~/Library/LaunchAgents/io.github.ostryjr.spp-daemon.plist`)
   or `~/Library/Application Support/spp/bin/spp-daemon` exist, stop and remove them (only ours). Otherwise two daemons
   with the same label would fight over the device.
4. **Driver (agent).** `SMAppService.agent(plistName:).register()`. macOS may show "Background item added" and require
   approval in System Settings → General → Login Items; the panel shows that state and a button to open it.
5. **Framework.** Copy the bundled framework to `/Library/Frameworks` with one admin-password dialog
   (`do shell script … with administrator privileges`, running `ditto --noqtn`). Shows Installed / Update available /
   Not installed by comparing a new `SPPFrameworkBuild` key in its Info.plist.
6. **Accessibility.** Status from `status.json` (`permission`); button opens the Privacy pane at the right place.
7. **Fusion hint.** "Preferences → General → SpaceMouse driver = Legacy, then restart Fusion."

**Updates:** the user replaces the app in Applications. At launch the app compares its build with the daemon's (new
`build` field in `status.json`) and restarts the daemon if they differ (`launchctl kickstart -k`), and offers
"Update framework" if the bundled framework is newer.

**Uninstall…** (General tab): unregister the agent, remove the framework (password; only if ours), optionally delete
settings and logs, then show the app in Finder to drag to the Bin.

## Code changes

- **Daemon:**
  - log to `~/Library/Logs/spp-daemon.log` itself (a plist inside the bundle can't use `~`);
  - add `build` to `status.json`;
  - the Menu key opens the app by bundle ID (`NSWorkspace.urlForApplication(withBundleIdentifier:)`) instead of the two
    fixed paths in `Buttons.swift`.
- **App:** the Setup panel, the update checks and Uninstall…, written in a new `app/Setup.swift`.
- **Makefile:**
  - `make app` assembles the full bundle: daemon, agent plist, framework and icon. The version stamping stays *before*
    `codesign`. It signs the inner executables first, then the bundle, with no `--deep`.
  - `make dmg` stages the app, an `Applications` symlink and a `Read me first.txt` (Open Anyway, Accessibility, Fusion
    setting), then runs `hdiutil create -format UDZO` → `build/SpacePilot-<version>.dmg` + `.sha256`.
  - `make install-app` becomes "copy the bundle to `/Applications` and open it": one copy only, because two copies with
    the same bundle ID confuse the agent registration.
- **`install.sh` / `uninstall.sh`:** `install.sh` builds the app, copies it to `/Applications` and opens it, and the app
  does the rest. `uninstall.sh` also removes the new pieces.
- **Docs:** README "Install" section (download from Releases), `CHANGELOG.md` with one section per version, used as the
  release notes.

## Steps and gates

Each gate needs your OK before the system-changing parts (PLAN.md §8: sudo, LaunchAgents, `/Library`).

- **7A: daemon inside the app, on your Mac.**
  - Build the full bundle, migrate from today's install, and register the agent with SMAppService.
  - Re-grant Accessibility once: the daemon's path changes. Check whether macOS lists it as "spp-daemon" or under the
    app.
  - Gate: device, LCD, buttons and keystrokes work, the Menu key opens the app, and it starts by itself after a reboot.
- **7B: framework installed by the app.**
  - Password dialog, then Fusion works.
  - Test the refusal of a framework that isn't ours on a temporary path (never touch a real 3DxWare install).
  - Test the update path with a changed `SPPFrameworkBuild`.
- **7C: the .dmg as a stranger gets it.**
  - Run `make dmg`, then mark the download as from the internet (quarantine attribute) or download it from a draft
    release.
  - Install it in a second macOS user account: Open Anyway, setup end to end, Fusion.
  - Verify the installed framework has no quarantine attribute.
- **7D: uninstall.** The Uninstall… button leaves nothing behind (compare with a file list taken before), and installing
  again works.
- **7E: first release.**
  - Bump the version (e.g. 1.2) and write its `CHANGELOG.md` section.
  - `/shp v1.2.0`, then `make dmg` on that tag.
  - Make a draft GitHub release with the .dmg, its `.sha256` and the notes; you publish it.
  - Optional: the Actions workflow (D3) afterwards.

## Pitfalls found while planning

- **CI build number.** `actions/checkout` is shallow by default, so `git rev-list --count HEAD` would give 1. Use
  `fetch-depth: 0`.
- **Quarantine.** A framework copied out of a downloaded app keeps `com.apple.quarantine`, and Fusion may then refuse to
  load it. Use `ditto --noqtn` and verify with `xattr`.
- **App Translocation.** Never register the agent from a path under `/Volumes/` or `…/AppTranslocation/…`.
- **Same LaunchAgent label.** The old `~/Library/LaunchAgents` plist must be gone before registering.
- **Signing order.** Any edit to the bundle after `codesign` breaks the signature. Stamping happens before signing;
  check with `codesign --verify --strict`.
- **Release certificate.** It is a single point of failure for keeping the Accessibility grant across updates: back it
  up.
- **Login Items.** If the user switches the agent off in Login Items, the daemon never starts: the Setup panel must
  show that, not just "not running".

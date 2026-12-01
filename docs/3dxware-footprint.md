# 3DxWare 10.8 footprint on this Mac (snapshot before uninstalling, 2026-12-01)

Installed 2026-11-30 from a single 3DxWare `.dmg`. Used to check, after
`/Applications/3DconnexionUninstaller.app` has run, that the official suite is gone (PLAN.md §4: remove it with
3Dconnexion's own uninstaller, never by hand). Re-check with `sh tools/3dxware-footprint.sh`.

## Installer receipts (`pkgutil`): 14 packages, ≈675 files

Full file list: [`3dxware-install-receipts-20261130.txt`](3dxware-install-receipts-20261130.txt).

| package | installs to |
|---|---|
| com.3dconnexion.3dxmaccore.installer | core: `/Library/Frameworks/3DconnexionClient.framework`, `…/3DconnexionNavlib.framework`, `/Library/Application Support/3Dconnexion`, `/Applications/3Dconnexion/3Dconnexion Home.app`, Demos, and **zips** of Helper/Settings/Uninstaller that a script unpacks into `/Applications` |
| com.3dconnexion.nlserver | `/Applications/3Dconnexion/3DxNLServer`, `/Library/LaunchDaemons/com.3dconnexion.nlserverIPalias.plist` |
| com.3dconnexion.pairing | `/Applications/3Dconnexion/3Dconnexion Pairing.app` |
| com.3dconnexion.viewer / .Trainer / .puzzle | `/Applications/3Dconnexion/{Viewer,Trainer,Puzzle}.app` (demo apps) |
| com.3dconnexion.pluginpkg.installer | `/Applications/3Dconnexion/Install 3Dconnexion plug-ins.pkg` |
| com.3dconnexion.3dxsketchup / 3dxmaya / plugin.3dxcinema4d / 3dxphotoshop.installer | temporary payloads in `/Users/Shared/…` (already removed by their scripts) |
| com.3dconnexion.3dxunreal / 3dxwaremacinfo.installer | `/Library/Application Support/3Dconnexion` |
| com.3dconnexion.driver.installcheck | `/Users/Shared/3DxInstallCheck` (temporary, gone) |

## Created by install scripts (not in any receipt)

- `/Applications/3DconnexionHelper.app`, `/Applications/3DconnexionSettings.app`, `/Applications/3DconnexionUninstaller.app`
- `/Library/LaunchAgents/com.3dconnexion.helper.plist`
- System extension (DEXT) `com.3dconnexion.driver` 1.4.653, team 9D93Y2RD6L, `[activated enabled]`
- Per user: `~/Library/Preferences/3Dconnexion/`, `com.3dconnexion.{3DMouseHome,driver.helper,mappingsV2,Viewer}.plist`, `~/Library/Logs/3Dconnexion/`

## Running at snapshot time

`com.3dconnexion.helper` (launchd job loaded, not running), RadialMenu, VirtualNumPad, 3DxNLServer, and the DEXT process.

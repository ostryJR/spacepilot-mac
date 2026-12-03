#!/bin/bash
# spacepilot-mac uninstaller.
#
#   ./uninstall.sh                     remove the daemon, framework and settings app (keeps your settings)
#   ./uninstall.sh --all               also remove settings (~/Library/Application Support/spp) and logs
#                                      (the code-signing identity is always kept: releases are signed with it)
#   ./uninstall.sh --dry-run [--all]   show what would happen
#
# Only removes what spacepilot-mac installed; never touches 3Dconnexion files. To go back to the official driver, run
# this, then reinstall 3DxWare from its .dmg. Does the same as SpacePilot Settings → General → "Uninstall the driver…"
# (it asks the app to take the driver off macOS's Login Items list), and also cleans up older source installs.
set -euo pipefail
cd "$(dirname "$0")"

DRY=0; ALL=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --all) ALL=1 ;;
    *) echo "usage: ./uninstall.sh [--all] [--dry-run]"; exit 2 ;;
  esac
done
say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
run() { if [ $DRY = 1 ]; then echo "   [dry-run] $*"; else eval "$@" || true; fi; }

LABEL=io.github.ostryjr.spp-daemon
FW=/Library/Frameworks/3DconnexionClient.framework

APPS=()
for app in "/Applications/SpacePilot Settings.app" "$HOME/Applications/SpacePilot Settings.app"; do
  if [ -d "$app" ] && /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Contents/Info.plist" 2>/dev/null \
       | grep -q '^io.github.ostryjr.spacepilot-settings$'; then
    APPS+=("$app")
  fi
done

say "Stopping and removing the driver daemon"
# 1.2+: only the app can unregister its driver and login item (otherwise Login Items keeps a stale entry)
for app in "${APPS[@]+"${APPS[@]}"}"; do
  [ -x "$app/Contents/MacOS/SpacePilotSettings" ] && run "\"$app/Contents/MacOS/SpacePilotSettings\" --unregister"
done
run "launchctl bootout gui/$(id -u)/$LABEL 2>/dev/null"
# install.sh before Phase 7 (the app-based install has no files outside the app)
run "rm -f \"$HOME/Library/LaunchAgents/$LABEL.plist\" \"$HOME/Library/Application Support/spp/bin/spp-daemon\""

say "Removing SpacePilot Settings (the driver lives inside it)"
run "pkill -x SpacePilotSettings 2>/dev/null"
for app in "${APPS[@]+"${APPS[@]}"}"; do
  run "rm -rf \"$app\""
done

say "Removing the framework (needs your password; only if it is ours)"
if [ -e "$FW" ]; then
  if /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$FW/Resources/Info.plist" 2>/dev/null \
       | grep -q '^io.github.ostryjr.spacepilot-mac'; then
    run "sudo rm -rf \"$FW\""
  else
    echo "   $FW is not ours (3DxWare?), leaving it alone"
  fi
else
  echo "   not installed"
fi

if [ $ALL = 1 ]; then
  say "Removing settings and logs"
  run "rm -rf \"$HOME/Library/Application Support/spp\""
  run "rm -f \"$HOME/Library/Logs/spp-daemon.log\" \"$HOME/Library/Logs/spp-framework.log\" \"$HOME/Library/Logs/spp-stub.log\""
  echo "   also remove spp-daemon from System Settings → Privacy & Security → Accessibility"
  # Never deleted here: releases are signed with it, and a new identity would cost every user their Accessibility
  # grant. Back it up with 'make backup-signing-identity'.
  echo "   kept the code-signing identity 'spacepilot-mac local signing' (delete by hand only if you never build again:"
  echo "   security delete-identity -c 'spacepilot-mac local signing')"
fi

echo
echo "Done. To use the official driver again, reinstall 3DxWare from its .dmg."

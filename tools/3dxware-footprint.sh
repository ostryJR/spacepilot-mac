#!/bin/sh
# Read-only check: lists everything named like 3Dconnexion/3Dx in the usual install locations,
# plus the 3Dconnexion system extension and launchd jobs.
# Usage: sh tools/3dxware-footprint.sh   (compare with docs/3dxware-footprint.md after uninstalling 3DxWare)
for d in /Applications /Applications/3Dconnexion /Library/Frameworks /Library/LaunchAgents /Library/LaunchDaemons \
         "/Library/Application Support" /Library/PreferencePanes /Library/Extensions /Library/Preferences \
         /Library/PrivilegedHelperTools /Users/Shared "$HOME/Library/Preferences" "$HOME/Library/Application Support" \
         "$HOME/Library/LaunchAgents" "$HOME/Library/Logs" "$HOME/Library/Containers"; do
  [ -d "$d" ] || continue
  ls -1 "$d" 2>/dev/null | grep -i -E "3dconnexion|3dx|connexion" | sed "s|^|$d/|"
done | sed "s|$HOME|~|"
echo "installer receipts: $(pkgutil --pkgs | grep -c -i 3dconnexion)"
echo "system extensions:"
systemextensionsctl list 2>/dev/null | grep -i 3dconnexion | sed 's/^/  /'
echo "launchd jobs:"
launchctl list 2>/dev/null | grep -i 3dconnexion | sed 's/^/  /'

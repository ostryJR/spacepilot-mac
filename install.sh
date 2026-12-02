#!/bin/bash
# spacepilot-mac installer: builds and installs everything for the 3Dconnexion SpacePilot Pro on Apple Silicon.
#
#   ./install.sh            build + install (asks for your password once, for /Library/Frameworks)
#   ./install.sh --dry-run  show what would happen, change nothing
#
# Installs:
#   /Library/Frameworks/3DconnexionClient.framework            our replacement framework (apps like Fusion load it)
#   ~/Library/Application Support/spp/bin/spp-daemon + LaunchAgent io.github.ostryjr.spp-daemon (starts at login)
#   ~/Applications/SpacePilot Settings.app                     menu bar settings app
#   a local code-signing identity "spacepilot-mac local signing" in your login keychain (if missing), so macOS keeps the
#   daemon's Accessibility permission across updates
#
# Unofficial; not affiliated with 3Dconnexion or Logitech. Undo with ./uninstall.sh.
set -euo pipefail
cd "$(dirname "$0")"

DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1
SIGN_ID="spacepilot-mac local signing"
FW="/Library/Frameworks/3DconnexionClient.framework"

say()  { printf '\033[1m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!! %s\033[0m\n' "$*"; }
run()  { if [ $DRY = 1 ]; then echo "   [dry-run] $*"; else eval "$@"; fi; }

say "Checking requirements"
[ "$(uname -s)" = Darwin ] || { echo "macOS only"; exit 1; }
[ "$(uname -m)" = arm64 ] || warn "not an Apple Silicon Mac (built and tested on arm64)"
macos=$(sw_vers -productVersion); major=${macos%%.*}
[ "$major" -ge 14 ] || { echo "macOS 14 or later is needed (this is $macos)"; exit 1; }
xcrun --find swiftc >/dev/null 2>&1 || { echo "Xcode or the Command Line Tools are needed: xcode-select --install"; exit 1; }
echo "   macOS $macos, $(xcrun swiftc --version 2>&1 | head -1)"

# Never touch 3DxWare's framework: it must be removed with 3Dconnexion's own uninstaller first.
if [ -e "$FW" ] && ! /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$FW/Resources/Info.plist" 2>/dev/null \
     | grep -q '^io.github.ostryjr.spacepilot-mac'; then
  echo
  echo "3Dconnexion's 3DxWare is installed ($FW)."
  echo "Remove it first with /Applications/3DconnexionUninstaller.app (keep the .dmg to reinstall it later),"
  echo "then run ./install.sh again."
  exit 1
fi
if pgrep -xq 3DconnexionHelper; then warn "3DconnexionHelper is running; it would compete for the device. Quit it."; fi

say "Building"
run make all daemon framework settings-app

say "Code-signing identity"
if security find-identity -p codesigning 2>/dev/null | grep -q "$SIGN_ID"; then
  echo "   '$SIGN_ID' already in your keychain"
else
  echo "   creating '$SIGN_ID' (self-signed, 10 years, login keychain)"
  if [ $DRY = 0 ]; then
    tmp=$(mktemp -d); chmod 700 "$tmp"; trap 'rm -rf "$tmp"' EXIT
    cat > "$tmp/cert.cnf" <<'EOF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = spacepilot-mac local signing
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$tmp/cert.cnf" \
      -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
    pass=$(/usr/bin/openssl rand -hex 16)
    /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -name "$SIGN_ID" \
      -out "$tmp/id.p12" -passout "pass:$pass"
    security import "$tmp/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$pass" -T /usr/bin/codesign >/dev/null
    rm -rf "$tmp"
  else
    echo "   [dry-run] openssl req … && security import … -T /usr/bin/codesign"
  fi
fi

say "Installing the framework (needs your password)"
run make install-framework

say "Installing the driver daemon (LaunchAgent)"
run make install-agent

say "Installing SpacePilot Settings"
run make install-app

cat <<'EOF'

Done. Remaining one-time steps:
  1. System Settings → Privacy & Security → Accessibility → + → ~/Library/Application Support/spp/bin/spp-daemon
     (needed for buttons that send keystrokes: Esc, Ctrl, Alt, Shift, Fit, your shortcuts), then:
       launchctl kickstart -k gui/$(id -u)/io.github.ostryjr.spp-daemon
  2. Autodesk Fusion → Preferences → General → SpaceMouse driver = Legacy, then restart Fusion.
  3. Optional: SpacePilot Settings → General → "Open SpacePilot Settings at login".
Log: ~/Library/Logs/spp-daemon.log   ·   Uninstall: ./uninstall.sh
EOF

BUILD  := build
SWIFTC := xcrun swiftc
CC     := xcrun clang
STAMP  := $(shell date +%Y%m%d-%H%M%S)

.PHONY: all clean inventory capture buttons buttons-lcm read

all: $(BUILD)/hidraw $(BUILD)/usbdesc

$(BUILD)/hidraw: tools/hidraw.swift | $(BUILD)
	$(SWIFTC) -O -o $@ $<

$(BUILD)/usbdesc: tools/usbdesc.c | $(BUILD)
	$(CC) -O2 -Wall -Wextra -o $@ $< -framework IOKit -framework CoreFoundation

$(BUILD):
	mkdir -p $@

# Phase 0: read-only USB/HID inventory → docs/device/
inventory: all
	python3 tools/inventory.py

# Phase 0: interactive axis + button capture (run in your own Terminal window).
# --seize stops WindowServer from turning puck/buttons into pointer moves and clicks meanwhile.
capture: all
	mkdir -p docs/device/captures
	$(BUILD)/hidraw guided --seize --out docs/device/captures/capture-$(STAMP).jsonl

# Phase 0: live button monitor, HID only, seized (Ctrl-C to stop)
buttons: all
	mkdir -p docs/device/captures
	$(BUILD)/hidraw buttons --out docs/device/captures/buttons-$(STAMP).jsonl

# Same, but also open the LCD interface (IF0) and listen on its interrupt IN EP 0x81 (screen-side keys?)
buttons-lcm: all
	mkdir -p docs/device/captures
	$(BUILD)/hidraw buttons --lcm --out docs/device/captures/buttons-lcm-$(STAMP).jsonl

# Live raw report dump (Ctrl-C to stop)
read: all
	$(BUILD)/hidraw read

# ── Phase 2: spp-daemon ──────────────────────────────────────────────────────
DAEMON_SRC := daemon/Model.swift daemon/Keys.swift daemon/Device.swift daemon/IPC.swift daemon/Buttons.swift daemon/Gestures.swift daemon/LCD.swift daemon/FusionAddin.swift daemon/main.swift

daemon: $(BUILD)/spp-daemon

$(BUILD)/spp-daemon: $(DAEMON_SRC) | $(BUILD)
	$(SWIFTC) -O -target arm64-apple-macos14.0 -o $@ $(DAEMON_SRC)

daemon-test: $(BUILD)/spp-daemon
	$(BUILD)/spp-daemon selftest
	$(BUILD)/spp-daemon replay docs/device/captures/capture-20261201-000413.jsonl --config /dev/null

# LaunchAgent (per user, no sudo).
AGENT_LABEL := io.github.ostryjr.spp-daemon
AGENT_PLIST := $(HOME)/Library/LaunchAgents/$(AGENT_LABEL).plist
AGENT_DIR   := $(HOME)/Library/Application Support/spp/bin
AGENT_BIN   := $(AGENT_DIR)/spp-daemon
AGENT_LOG   := $(HOME)/Library/Logs/spp-daemon.log
# Local self-signed code-signing identity in the login keychain (created 2026-12-02). A stable identity keeps the
# daemon's Accessibility permission across rebuilds; ad-hoc signatures change with every build.
SIGN_ID     := spacepilot-mac local signing

# Phase 7: the daemon ships inside SpacePilot Settings.app and the app registers it (SMAppService). The old
# ~/Library/LaunchAgents install below is only removed now (the app's Setup does that too).
install-agent:
	@echo "The driver now ships inside SpacePilot Settings.app: run 'make install-app'; the app's Setup section starts it."; exit 1

uninstall-agent:
	-launchctl bootout gui/$$(id -u)/$(AGENT_LABEL)
	rm -f "$(AGENT_PLIST)" "$(AGENT_BIN)"

agent-log:
	tail -f "$(AGENT_LOG)"

# Backs up the release signing identity (certificate + private key) to a password-protected .p12, by default in
# ~/Documents/spacepilot-mac signing backup. The passphrase goes into the login keychain ("spacepilot-mac signing
# backup passphrase"). Copy both to a password manager: without this identity, later releases lose everyone's
# Accessibility grant.
backup-signing-identity: | $(BUILD)
	$(SWIFTC) -O -o $(BUILD)/backup-signing-identity tools/backup-signing-identity.swift
	$(BUILD)/backup-signing-identity

.PHONY: daemon daemon-test install-agent uninstall-agent agent-log backup-signing-identity

# ── Phase 5: LCD probe (G19 frame format on IF0 bulk OUT 0x02) ─────────────────
$(BUILD)/lcdtest: tools/lcdtest.swift | $(BUILD)
	$(SWIFTC) -O -o $@ $<

# Sends one test frame (bars | text | solid R G B) and listens 60 s for the keys around the LCD.
lcd-test: $(BUILD)/lcdtest
	$(BUILD)/lcdtest $(or $(PATTERN),text) --listen 60

# LCD-key probe: stops the driver's LaunchAgent for 60 s (it seizes the HID interface), watches EP 0x81 + HID
# input + vendor feature reports while you press the keys around the LCD, then restarts the agent.
lcd-keys: $(BUILD)/lcdtest
	-launchctl bootout gui/$$(id -u)/$(AGENT_LABEL)
	$(BUILD)/lcdtest text --listen 60 --hid; rc=$$?; "$(APP_DEST)/Contents/MacOS/SpacePilotSettings" --start-driver; exit $$rc

.PHONY: lcd-test lcd-keys

# ── Phase 4 + 7: SpacePilot Settings.app = settings UI + driver + its LaunchAgent + the framework payload ─────
APP        := $(BUILD)/SpacePilot Settings.app
APP_SRC    := app/SettingsApp.swift app/DeviceViews.swift app/Setup.swift daemon/Model.swift daemon/Keys.swift
APP_DEST   := /Applications/SpacePilot Settings.app
OLD_APP    := $(HOME)/Applications/SpacePilot Settings.app
ICON       := $(BUILD)/AppIcon.icns
AGENT_BUNDLE_PLIST := daemon/$(AGENT_LABEL).bundle.plist
VERSION    := $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" app/Info.plist)
# Signed with the release identity when it's in the keychain: the same certificate for every build keeps the
# daemon's Accessibility permission across updates, on every Mac. Without it: ad-hoc (permission lost on updates).
SIGN_AS     = $(shell security find-identity -p codesigning 2>/dev/null | grep -q "$(SIGN_ID)" && echo "$(SIGN_ID)" || echo -)

settings-app: $(BUILD)/.app-stamp

$(ICON): tools/make-icon.swift | $(BUILD)
	$(SWIFTC) -O -o $(BUILD)/make-icon tools/make-icon.swift
	rm -rf $(BUILD)/AppIcon.iconset && $(BUILD)/make-icon $(BUILD)/AppIcon.iconset
	iconutil -c icns -o $@ $(BUILD)/AppIcon.iconset

# Version stamping happens before signing (any change after codesign breaks the signature).
$(BUILD)/.app-stamp: $(APP_SRC) app/Info.plist $(BUILD)/spp-daemon $(FW) $(AGENT_BUNDLE_PLIST) $(ICON) $(wildcard fusion/SpacePilot/*) | $(BUILD)
	rm -rf "$(APP)" && mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources" "$(APP)/Contents/Library/LaunchAgents"
	cp app/Info.plist "$(APP)/Contents/Info.plist"
	@/usr/libexec/PlistBuddy -c "Add :SPPGitCommit string $$(git rev-parse --short HEAD 2>/dev/null || echo unknown)$$(git diff --quiet HEAD 2>/dev/null || echo +)" \
	  -c "Add :SPPBuildDate string $$(date '+%Y-%m-%d')" -c "Add :CFBundleIconFile string AppIcon" \
	  -c "Set :CFBundleVersion $$(git rev-list --count HEAD 2>/dev/null || echo 0)" "$(APP)/Contents/Info.plist"
	$(SWIFTC) -O -parse-as-library -target arm64-apple-macos14.0 -o "$(APP)/Contents/MacOS/SpacePilotSettings" $(APP_SRC)
	cp $(BUILD)/spp-daemon "$(APP)/Contents/MacOS/spp-daemon"
	cp $(AGENT_BUNDLE_PLIST) "$(APP)/Contents/Library/LaunchAgents/$(AGENT_LABEL).plist"
	ditto "$(FW)" "$(APP)/Contents/Resources/3DconnexionClient.framework"
	cp $(ICON) "$(APP)/Contents/Resources/AppIcon.icns"
	ditto fusion/SpacePilot "$(APP)/Contents/Resources/SpacePilot"
	@id="$(SIGN_AS)"; echo "signing with: $$id"; \
	  codesign --force --sign "$$id" --identifier $(AGENT_LABEL) "$(APP)/Contents/MacOS/spp-daemon" && \
	  codesign --force --sign "$$id" "$(APP)"
	codesign --verify --strict --deep "$(APP)"
	touch $@

# One copy only, in /Applications (two copies with the same bundle ID confuse the driver registration). Re-registers the
# driver if it ran from there before. The first time, the app's Setup section (General tab) starts it.
install-app: settings-app
	-pkill -x SpacePilotSettings
	@if [ -d "$(OLD_APP)" ]; then echo "removing the old copy in ~/Applications"; rm -rf "$(OLD_APP)"; fi
	rm -rf "$(APP_DEST)" && ditto "$(APP)" "$(APP_DEST)"
	@# A replaced app is a new copy: launchd keeps pointing at the old one until the driver is registered again.
	@if launchctl print gui/$$(id -u)/$(AGENT_LABEL) 2>/dev/null | grep -q "parent bundle identifier = io.github.ostryjr.spacepilot-settings"; then \
	  "$(APP_DEST)/Contents/MacOS/SpacePilotSettings" --start-driver; fi
	open "$(APP_DEST)"

# The download: build/SpacePilot-<version>.dmg (+ .sha256) with the app, an Applications link and a read-me.
# Rebuilds the app first so the build number and commit are current.
DMG := $(BUILD)/SpacePilot-$(VERSION).dmg
dmg:
	@git diff --quiet HEAD || echo "warning: uncommitted changes (the app will show its commit with a +)"
	rm -f $(BUILD)/.app-stamp && $(MAKE) settings-app
	rm -rf $(BUILD)/dmg "$(DMG)" "$(DMG).sha256" && mkdir -p $(BUILD)/dmg
	ditto "$(APP)" "$(BUILD)/dmg/SpacePilot Settings.app"
	ln -s /Applications $(BUILD)/dmg/Applications
	cp "packaging/Read me first.txt" $(BUILD)/dmg/
	hdiutil create -volname "SpacePilot $(VERSION)" -srcfolder $(BUILD)/dmg -fs HFS+ -format UDZO -o "$(DMG)"
	cd $(BUILD) && shasum -a 256 "$(notdir $(DMG))" > "$(notdir $(DMG)).sha256" && cat "$(notdir $(DMG)).sha256"

.PHONY: settings-app install-app dmg

# ── Phase 3: real 3DconnexionClient.framework ──────────────────────────────────
FW          := $(BUILD)/fw/3DconnexionClient.framework

framework: $(FW)

$(FW): framework/client/client.c framework/stub/Info.plist.in Makefile
	rm -rf $@ && mkdir -p $@/Versions/A/Resources
	$(CC) -O2 -Wall -Wextra -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -dynamiclib \
	  -fvisibility=hidden -install_name /Library/Frameworks/3DconnexionClient.framework/Versions/A/3DconnexionClient \
	  -compatibility_version 1.0.0 -current_version 1.0.0 \
	  -DSPP_FW_VERSION='"phase3-$(STUB_VERSION)"' -o $@/Versions/A/3DconnexionClient framework/client/client.c
	sed -e 's/@VERSION@/$(STUB_VERSION)/' -e 's/@SHORT_VERSION@/$(STUB_SHORT)/' \
	  -e 's/client-stub/client/' -e 's/Phase 1 logging stub/driver framework/' framework/stub/Info.plist.in \
	  > $@/Versions/A/Resources/Info.plist
	ln -s A $@/Versions/Current
	ln -s Versions/Current/3DconnexionClient $@/3DconnexionClient
	ln -s Versions/Current/Resources $@/Resources
	codesign --force --sign - --timestamp=none $@

$(BUILD)/fwtest: framework/client/fwtest.c | $(BUILD)
	$(CC) -O2 -Wall -Wextra -Wno-four-char-constants -o $@ $< -framework CoreFoundation

# End-to-end without the device or the installed agent: replay the Phase 0 capture over a test socket
# into fwtest (registered like Fusion), at 4× speed.
fwtest: framework daemon $(BUILD)/fwtest
	rm -f $(BUILD)/fwtest.sock $(BUILD)/fwtest-fw.log
	$(BUILD)/spp-daemon replay-serve docs/device/captures/capture-20261201-000413.jsonl \
	  --socket $(CURDIR)/$(BUILD)/fwtest.sock --all-clients --rate 4 --config /dev/null & \
	  sleep 0.5; SPP_SOCKET=$(CURDIR)/$(BUILD)/fwtest.sock SPP_FW_LOG=$(CURDIR)/$(BUILD)/fwtest-fw.log \
	  $(BUILD)/fwtest $(FW)/3DconnexionClient 35; rc=$$?; wait; echo "── framework log:"; cat $(BUILD)/fwtest-fw.log; exit $$rc

# Replaces our Phase 1 stub (or an empty slot) in /Library/Frameworks. Needs admin rights; never
# touches a framework that isn't ours.
install-framework: framework
	@if [ -e "$(FW_INSTALL)" ] && ! /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$(FW_INSTALL)/Resources/Info.plist" \
	  2>/dev/null | grep -q '^io.github.ostryjr.spacepilot-mac'; then \
	  echo "$(FW_INSTALL) is not ours (3DxWare?). Remove it with 3DconnexionUninstaller.app first."; exit 1; fi
	sudo rm -rf "$(FW_INSTALL)" && sudo ditto "$(FW)" "$(FW_INSTALL)"
	@echo "installed; restart Fusion. Log: ~/Library/Logs/spp-framework.log"

.PHONY: framework fwtest install-framework

# ── Phase 1: logging stub of 3DconnexionClient.framework ───────────────────────
FW_NAME      := 3DconnexionClient.framework
FW_INSTALL   := /Library/Frameworks/$(FW_NAME)
STUB_FW      := $(BUILD)/stub/$(FW_NAME)
# CFBundleVersion clients see; default = what the installed 3DxWare 10.8 framework reported (1.4.5.653)
STUB_VERSION ?= 1.4.5.653
STUB_SHORT   := $(shell echo $(STUB_VERSION) | cut -d. -f1-3)
STUB_LOG     := $(HOME)/Library/Logs/spp-stub.log

stub: $(STUB_FW)

$(STUB_FW): framework/stub/stub.c framework/stub/Info.plist.in Makefile
	rm -rf $@ && mkdir -p $@/Versions/A/Resources
	$(CC) -O2 -Wall -Wextra -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -dynamiclib \
	  -fvisibility=hidden -install_name $(FW_INSTALL)/Versions/A/3DconnexionClient \
	  -compatibility_version 1.0.0 -current_version 1.0.0 \
	  -DSPP_STUB_VERSION='"phase1-$(STUB_VERSION)"' -o $@/Versions/A/3DconnexionClient framework/stub/stub.c
	sed -e 's/@VERSION@/$(STUB_VERSION)/' -e 's/@SHORT_VERSION@/$(STUB_SHORT)/' framework/stub/Info.plist.in \
	  > $@/Versions/A/Resources/Info.plist
	ln -s A $@/Versions/Current
	ln -s Versions/Current/3DconnexionClient $@/3DconnexionClient
	ln -s Versions/Current/Resources $@/Resources
	codesign --force --sign - --timestamp=none $@

$(BUILD)/stubtest: framework/stub/stubtest.c | $(BUILD)
	$(CC) -O2 -Wall -Wextra -Wno-four-char-constants -o $@ $<

# Exercise the freshly built stub without installing it (logs to build/stubtest.log)
stubtest: stub $(BUILD)/stubtest
	rm -f $(BUILD)/stubtest.log
	SPP_STUB_LOG=$(CURDIR)/$(BUILD)/stubtest.log $(BUILD)/stubtest $(STUB_FW)/3DconnexionClient
	@echo "── stub log:" && cat $(BUILD)/stubtest.log

# Needs admin rights. Refuses to overwrite another framework: remove 3DxWare with
# /Applications/3DconnexionUninstaller.app first never by hand.
install-stub: stub
	@if [ -e "$(FW_INSTALL)" ]; then \
	  echo "$(FW_INSTALL) already exists. If it's 3DxWare's, uninstall 3DxWare with 3DconnexionUninstaller.app first."; \
	  echo "If it's an older stub of ours: make uninstall-stub"; exit 1; fi
	sudo ditto "$(STUB_FW)" "$(FW_INSTALL)"
	@rm -f "$(STUB_LOG)"; echo "installed; calls will be logged to $(STUB_LOG)"

# Removes the framework only if it is ours (checks the bundle identifier).
uninstall-stub:
	@/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$(FW_INSTALL)/Resources/Info.plist" 2>/dev/null \
	  | grep -q '^io.github.ostryjr.spacepilot-mac' || { echo "$(FW_INSTALL) is not ours (or missing); not touching it"; exit 1; }
	sudo rm -rf "$(FW_INSTALL)"

.PHONY: stub stubtest install-stub uninstall-stub

clean:
	rm -rf $(BUILD)

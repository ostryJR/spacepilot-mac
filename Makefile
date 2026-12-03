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
DAEMON_SRC := daemon/Model.swift daemon/Keys.swift daemon/Device.swift daemon/IPC.swift daemon/Buttons.swift daemon/Gestures.swift daemon/LCD.swift daemon/main.swift

daemon: $(BUILD)/spp-daemon

$(BUILD)/spp-daemon: $(DAEMON_SRC) | $(BUILD)
	$(SWIFTC) -O -o $@ $(DAEMON_SRC)

daemon-test: $(BUILD)/spp-daemon
	$(BUILD)/spp-daemon selftest
	$(BUILD)/spp-daemon replay docs/device/captures/capture-20261201-000413.jsonl --config /dev/null

# LaunchAgent (per user, no sudo). Ask the user before running install-agent (PLAN.md §8).
AGENT_LABEL := io.github.ostryjr.spp-daemon
AGENT_PLIST := $(HOME)/Library/LaunchAgents/$(AGENT_LABEL).plist
AGENT_DIR   := $(HOME)/Library/Application Support/spp/bin
AGENT_BIN   := $(AGENT_DIR)/spp-daemon
AGENT_LOG   := $(HOME)/Library/Logs/spp-daemon.log
# Local self-signed code-signing identity in the login keychain (created 2026-12-02). A stable identity keeps the
# daemon's Accessibility permission across rebuilds; ad-hoc signatures change with every build.
SIGN_ID     := spacepilot-mac local signing

install-agent: $(BUILD)/spp-daemon
	-launchctl bootout gui/$$(id -u)/$(AGENT_LABEL) 2>/dev/null
	mkdir -p "$(AGENT_DIR)" "$(HOME)/Library/LaunchAgents"
	cp $(BUILD)/spp-daemon "$(AGENT_BIN)"
	@if security find-identity -p codesigning 2>/dev/null | grep -q "$(SIGN_ID)"; then \
	  codesign --force --sign "$(SIGN_ID)" --identifier $(AGENT_LABEL) "$(AGENT_BIN)" && echo "signed with $(SIGN_ID) (Accessibility permission survives updates)"; \
	else codesign --force --sign - "$(AGENT_BIN)" && echo "signed ad-hoc (no '$(SIGN_ID)' identity: Accessibility must be re-granted after updates)"; fi
	sed -e 's|@BIN@|$(AGENT_BIN)|' -e 's|@LOG@|$(AGENT_LOG)|' daemon/$(AGENT_LABEL).plist.in > "$(AGENT_PLIST)"
	launchctl bootstrap gui/$$(id -u) "$(AGENT_PLIST)"
	@sleep 1; launchctl print gui/$$(id -u)/$(AGENT_LABEL) | grep -E "state|pid" | head -3; tail -3 "$(AGENT_LOG)"

uninstall-agent:
	-launchctl bootout gui/$$(id -u)/$(AGENT_LABEL)
	rm -f "$(AGENT_PLIST)" "$(AGENT_BIN)"

agent-log:
	tail -f "$(AGENT_LOG)"

.PHONY: daemon daemon-test install-agent uninstall-agent agent-log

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
	$(BUILD)/lcdtest text --listen 60 --hid; rc=$$?; launchctl bootstrap gui/$$(id -u) "$(AGENT_PLIST)"; \
	  echo "driver restarted"; exit $$rc

.PHONY: lcd-test lcd-keys

# ── Phase 4: menu bar settings app ─────────────────────────────────────────────
APP        := $(BUILD)/SpacePilot Settings.app
APP_SRC    := app/SettingsApp.swift app/DeviceViews.swift daemon/Model.swift daemon/Keys.swift
APP_DEST   := $(HOME)/Applications/SpacePilot Settings.app

settings-app: $(BUILD)/.app-stamp

$(BUILD)/.app-stamp: $(APP_SRC) app/Info.plist | $(BUILD)
	rm -rf "$(APP)" && mkdir -p "$(APP)/Contents/MacOS"
	cp app/Info.plist "$(APP)/Contents/Info.plist"
	@/usr/libexec/PlistBuddy -c "Add :SPPGitCommit string $$(git rev-parse --short HEAD 2>/dev/null || echo unknown)$$(git diff --quiet HEAD 2>/dev/null || echo +)" \
	  -c "Add :SPPBuildDate string $$(date '+%Y-%m-%d')" \
	  -c "Set :CFBundleVersion $$(git rev-list --count HEAD 2>/dev/null || echo 0)" "$(APP)/Contents/Info.plist"
	$(SWIFTC) -O -parse-as-library -target arm64-apple-macos14.0 -o "$(APP)/Contents/MacOS/SpacePilotSettings" $(APP_SRC)
	codesign --force --sign - "$(APP)"
	touch $@

# Per user, no sudo: copies the app to ~/Applications (where the Menu key looks for it) and starts it.
install-app: settings-app
	-pkill -f "SpacePilot Settings.app/Contents/MacOS"
	mkdir -p "$(HOME)/Applications" && rm -rf "$(APP_DEST)" && cp -R "$(APP)" "$(APP_DEST)"
	open "$(APP_DEST)"

.PHONY: settings-app install-app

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
# /Applications/3DconnexionUninstaller.app first (PLAN.md §4), never by hand.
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

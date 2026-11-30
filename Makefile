BUILD  := build
SWIFTC := xcrun swiftc
CC     := xcrun clang
STAMP  := $(shell date +%Y%m%d-%H%M%S)

.PHONY: all clean inventory capture buttons read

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

# Phase 0: live button monitor (seized) + LCD-interface EP 0x81 listener (Ctrl-C to stop)
buttons: all
	mkdir -p docs/device/captures
	$(BUILD)/hidraw buttons --out docs/device/captures/buttons-$(STAMP).jsonl

# Live raw report dump (Ctrl-C to stop)
read: all
	$(BUILD)/hidraw read

clean:
	rm -rf $(BUILD)

SWIFTC ?= swiftc
PREFIX ?= $(HOME)/.local/bin
MACOS_MIN ?= 13.0
SWIFT_TARGET = -target $(shell uname -m)-apple-macos$(MACOS_MIN)
APP_DIR ?= $(HOME)/Applications
BIN = .build/wifi-scan
APP = .build/Wi-Fi Scan.app
SHARED = Sources/Shared/WiFiCore.swift
CLI = Sources/WiFiScan/main.swift
GUI = Sources/WiFiScanApp/WiFiScanApp.swift

.PHONY: all gui install install-app test clean

all: $(BIN) gui

$(BIN): $(CLI) $(SHARED)
	mkdir -p .build
	$(SWIFTC) $(SWIFT_TARGET) -O -framework CoreWLAN -o $(BIN) $(SHARED) $(CLI)

gui: $(GUI) $(SHARED) Resources/Info.plist
	mkdir -p "$(APP)/Contents/MacOS"
	$(SWIFTC) $(SWIFT_TARGET) -O -framework CoreWLAN -framework SwiftUI -framework AppKit -framework CoreLocation -o "$(APP)/Contents/MacOS/WiFiScanApp" $(SHARED) $(GUI)
	cp Resources/Info.plist "$(APP)/Contents/Info.plist"
	codesign --force --sign - "$(APP)"

install: $(BIN)
	mkdir -p "$(PREFIX)"
	install -m 755 $(BIN) "$(PREFIX)/wifi-scan"

install-app: gui
	mkdir -p "$(APP_DIR)"
	ditto "$(APP)" "$(APP_DIR)/Wi-Fi Scan.app"

test: $(BIN)
	/bin/sh tests/config.sh "$(BIN)"
	$(SWIFTC) $(SWIFT_TARGET) -framework CoreWLAN -o .build/copy-format-test $(SHARED) tests/copy-format/main.swift
	.build/copy-format-test

clean:
	rm -f $(BIN)

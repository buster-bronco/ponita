# machine-specific settings (TEAM, optionally DEVICE) live here; it's gitignored
-include local.mk

SIM ?= iPad mini (A20 Pro)
APP := build/Build/Products/Debug-iphonesimulator/Ponita.app
DEVICE_APP := build/Build/Products/Debug-iphoneos/Ponita.app
BUNDLE_ID := com.ponita.Ponita
export DEVELOPER_DIR := /Applications/Xcode.app/Contents/Developer
SHELL := /bin/bash

# signing team ID for physical devices (set in local.mk)
TEAM ?=
# UDID of the physical iPad; defaults to the first paired physical device.
# Detected lazily (only by the ipad targets) and cached after the first lookup.
DEVICE ?= $(eval DEVICE := $(shell xcrun devicectl list devices --json-output - 2>/dev/null \
	| jq -r '[.result.devices[] | select(.hardwareProperties.reality=="physical" \
	and .connectionProperties.pairingState=="paired")][0].hardwareProperties.udid // empty'))$(DEVICE)

.PHONY: gen build install run seed test clean ipad ipad-build ipad-install ipad-seed

gen:
	xcodegen generate

build: gen
	@set -o pipefail; \
	xcodebuild -scheme Ponita -destination 'platform=iOS Simulator,name=$(SIM)' \
		-derivedDataPath build -quiet build 2>&1 \
		| { grep -v -e '^Failed frontend command' -e 'swift-frontend ' || true; }   # drop compiler invocation dumps; a silent build leaves grep nothing to print
	@echo "Build OK"

# boots the simulator and installs the app without launching it (VS Code's debugger launches it)
install: build
	xcrun simctl boot '$(SIM)' 2>/dev/null || true
	open $(DEVELOPER_DIR)/../Applications/DeviceHub.app   # Xcode's simulator window
	xcrun simctl install '$(SIM)' $(APP)

run: install
	xcrun simctl launch --console-pty --terminate-running-process '$(SIM)' $(BUNDLE_ID)

# copies examples/kra/*.kra into the installed app's Documents/ (run `make run` first)
seed:
	xcrun simctl boot '$(SIM)' 2>/dev/null || true
	@docs="$$(xcrun simctl get_app_container '$(SIM)' $(BUNDLE_ID) data)/Documents" && \
		mkdir -p "$$docs" && cp examples/kra/*.kra "$$docs/" && echo "Seeded $$docs"

# --- physical iPad ---

ipad-build: gen
	@[ -n "$(TEAM)" ] || { echo "error: set TEAM := <your team ID> in local.mk (Xcode > Settings > Accounts)"; exit 1; }
	@[ -n "$(DEVICE)" ] || { echo "error: no paired iPad found (check it's connected/unlocked, or set DEVICE in local.mk)"; exit 1; }
	@set -o pipefail; \
	xcodebuild -scheme Ponita -destination 'platform=iOS,id=$(DEVICE)' \
		-derivedDataPath build -allowProvisioningUpdates \
		DEVELOPMENT_TEAM=$(TEAM) CODE_SIGN_STYLE=Automatic -quiet build 2>&1 \
		| grep -v -e '^Failed frontend command' -e 'swift-frontend '
	@echo "Build OK"

ipad-install: ipad-build
	xcrun devicectl device install app --device $(DEVICE) $(DEVICE_APP)

# build, install, and launch on the iPad, streaming its console output
ipad: ipad-install
	xcrun devicectl device process launch --console --terminate-existing --device $(DEVICE) $(BUNDLE_ID)

# copies examples/kra/*.kra into the app's Documents/ on the iPad (run `make ipad` first)
ipad-seed:
	@[ -n "$(DEVICE)" ] || { echo "error: no paired iPad found"; exit 1; }
	@for f in examples/kra/*.kra; do \
		xcrun devicectl device copy to --device $(DEVICE) --domain-type appDataContainer \
			--domain-identifier $(BUNDLE_ID) --source "$$f" --destination "Documents/$$(basename "$$f")" \
			--quiet || exit 1; \
		echo "Seeded $$(basename "$$f")"; \
	done

test:
	cd Packages/KraKit && swift test
	cd Packages/FillKit && swift test
	cd Packages/BrushKit && swift test
	cd Packages/LibraryKit && swift test
	cd Packages/BlendKit && swift test

clean:
	rm -rf build

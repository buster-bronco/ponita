SIM ?= iPad mini (A20 Pro)
APP := build/Build/Products/Debug-iphonesimulator/Ponita.app
BUNDLE_ID := com.ponita.Ponita
export DEVELOPER_DIR := /Applications/Xcode.app/Contents/Developer
SHELL := /bin/bash

.PHONY: gen build install run seed test clean

gen:
	xcodegen generate

build: gen
	@set -o pipefail; \
	xcodebuild -scheme Ponita -destination 'platform=iOS Simulator,name=$(SIM)' \
		-derivedDataPath build -quiet build 2>&1 \
		| grep -v -e '^Failed frontend command' -e 'swift-frontend '   # drop compiler invocation dumps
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

test:
	cd Packages/KraKit && swift test

clean:
	rm -rf build

APP_NAME    := MTPLite
INSTALL_DIR := $(HOME)/Applications
BUNDLE_SRC  := $(APP_NAME).app
BUNDLE_DST  := $(INSTALL_DIR)/$(APP_NAME).app
BUILD_BIN   := .build/release/MTPLiteApp

.PHONY: build install run clean test

## Build release binary via Swift Package Manager
build:
	swift build -c release

## Build + copy the .app bundle to ~/Applications (creates dir if needed)
install: build
	pkill -f "Applications/$(APP_NAME).app" || true
	sleep 0.5
	mkdir -p $(INSTALL_DIR)
	mkdir -p $(BUNDLE_SRC)/Contents/MacOS
	cp $(BUILD_BIN) $(BUNDLE_SRC)/Contents/MacOS/MTPLiteApp
	rm -rf $(BUNDLE_DST)
	cp -R $(BUNDLE_SRC) $(BUNDLE_DST)
	codesign --force --sign - $(BUNDLE_DST)
	/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister -f $(BUNDLE_DST)
	@echo "✓ Installed to $(BUNDLE_DST)"

## Build, install and launch
run: install
	open $(BUNDLE_DST)

## Run the test suite
test:
	swift test

## Remove build artifacts and the installed app
clean:
	rm -rf .build
	rm -rf $(BUNDLE_DST)
	@echo "✓ Cleaned"

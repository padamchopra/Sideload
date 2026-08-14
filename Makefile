SWIFT_BUILD_DIR := .build
DEBUG_BIN := $(SWIFT_BUILD_DIR)/debug/Sideload
RELEASE_BIN := $(SWIFT_BUILD_DIR)/release/Sideload
APP := dist/Sideload.app
INSTALL_APP := /Applications/Sideload.app

.PHONY: build release app run install quit clean test

build:
	swift build --product Sideload

release:
	swift build -c release --product Sideload

$(APP)/Contents/MacOS/Sideload: $(DEBUG_BIN) Resources/Info.plist
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp $(DEBUG_BIN) $(APP)/Contents/MacOS/Sideload
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	printf 'APPL????' > $(APP)/Contents/PkgInfo
	codesign --force --sign - --identifier dev.padam.Sideload $(APP)

$(DEBUG_BIN):
	swift build --product Sideload

app: $(APP)/Contents/MacOS/Sideload

quit:
	-killall Sideload 2>/dev/null || true

run: quit build
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp $(DEBUG_BIN) $(APP)/Contents/MacOS/Sideload
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	printf 'APPL????' > $(APP)/Contents/PkgInfo
	codesign --force --sign - --identifier dev.padam.Sideload $(APP)
	open $(APP)

install: quit release
	rm -rf $(INSTALL_APP)
	mkdir -p $(INSTALL_APP)/Contents/MacOS $(INSTALL_APP)/Contents/Resources
	cp $(RELEASE_BIN) $(INSTALL_APP)/Contents/MacOS/Sideload
	cp Resources/Info.plist $(INSTALL_APP)/Contents/Info.plist
	printf 'APPL????' > $(INSTALL_APP)/Contents/PkgInfo
	codesign --force --sign - --identifier dev.padam.Sideload $(INSTALL_APP)
	open $(INSTALL_APP)

test:
	swift build --product Sideload
	$(DEBUG_BIN) --self-test

SWIFT_BUILD_DIR := .build
DEBUG_BIN := $(SWIFT_BUILD_DIR)/debug/Sideload
RELEASE_BIN := $(SWIFT_BUILD_DIR)/release/Sideload
APP := dist/Sideload.app
DMG := dist/Sideload.dmg
DMG_STAGE := dist/dmg
INSTALL_APP := /Applications/Sideload.app
BUNDLE := ./scripts/bundle-app.sh

.PHONY: build release package dmg app run install quit clean test screenshots

build:
	swift build --product Sideload

release:
	swift build -c release --product Sideload

package: release
	rm -rf $(APP)
	$(BUNDLE) $(APP) $(RELEASE_BIN)

dmg: package
	rm -rf $(DMG_STAGE) $(DMG)
	mkdir -p $(DMG_STAGE)
	ditto $(APP) $(DMG_STAGE)/Sideload.app
	ln -s /Applications $(DMG_STAGE)/Applications
	hdiutil create -volname Sideload -srcfolder $(DMG_STAGE) -ov -format UDZO $(DMG)

$(APP)/Contents/MacOS/Sideload: $(DEBUG_BIN) Resources/Info.plist
	$(BUNDLE) $(APP) $(DEBUG_BIN)

$(DEBUG_BIN):
	swift build --product Sideload

app: $(APP)/Contents/MacOS/Sideload

quit:
	-killall Sideload 2>/dev/null || true

run: quit build
	$(BUNDLE) $(APP) $(DEBUG_BIN)
	open $(APP)

install: quit package
	rm -rf $(INSTALL_APP)
	ditto $(APP) $(INSTALL_APP)
	open $(INSTALL_APP)

test:
	swift build --product Sideload
	$(DEBUG_BIN) --self-test

screenshots: quit package
	$(APP)/Contents/MacOS/Sideload --screenshots "$(CURDIR)/docs/screenshots"
	sips --resampleWidth 720 "$(CURDIR)/docs/screenshots/popover.png" "$(CURDIR)/docs/screenshots/worktrees.png" >/dev/null

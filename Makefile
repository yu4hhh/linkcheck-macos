HOST_ARCH := $(shell uname -m)
ARCHS ?= arm64 x86_64
MIN_MACOS ?= 14.0
HOST_TARGET = $(HOST_ARCH)-apple-macos$(MIN_MACOS)

APP = build/链路.app
BIN = $(APP)/Contents/MacOS/LinkCheck
OBJDIR = build/obj
SLICES = $(foreach arch,$(ARCHS),$(OBJDIR)/LinkCheck-$(arch))
ICON = Resources/AppIcon.icns
ICON_DIR = build/AppIcon.iconset

SWIFT_FLAGS = -swift-version 6 -warnings-as-errors -Osize -whole-module-optimization
SOURCES = $(wildcard Sources/*.swift)
TEST_SOURCES = $(filter-out Sources/main.swift,$(SOURCES))
ZIP = dist/LinkCheck-macOS-universal.zip

.PHONY: all app run zip test icon previews clean

all: test app

app: $(BIN)

$(OBJDIR)/LinkCheck-%: $(SOURCES) Makefile
	@mkdir -p $(OBJDIR)
	xcrun swiftc $(SWIFT_FLAGS) -target $*-apple-macos$(MIN_MACOS) -o $@ $(SOURCES)
	strip -x $@

$(BIN): $(SLICES) Resources/Info.plist Makefile
	@mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	$(MAKE) icon
	plutil -lint Resources/Info.plist
	cp Resources/Info.plist "$(APP)/Contents/Info.plist"
	cp "$(ICON)" "$(APP)/Contents/Resources/AppIcon.icns"
	lipo -create $(SLICES) -output "$@"
	codesign --force --sign - "$(APP)"

icon:
	xcrun swift Scripts/make_icon.swift "$(ICON_DIR)" docs/icon-1024.png
	iconutil -c icns "$(ICON_DIR)" -o "$(ICON)"
	rm -rf "$(ICON_DIR)"

run: app
	open "$(APP)"

zip: app
	@mkdir -p dist
	ditto -c -k --keepParent "$(APP)" "$(ZIP)"
	@echo "Built $(ZIP)"

build/LinkCheckTests: Tests/CoreTests.swift $(TEST_SOURCES) Makefile
	@mkdir -p build
	xcrun swiftc $(SWIFT_FLAGS) -target $(HOST_TARGET) -o $@ $(filter %.swift,$^)

test: build/LinkCheckTests
	./build/LinkCheckTests

previews: $(TEST_SOURCES) Scripts/PanelPreview.swift Scripts/SettingsPreview.swift
	@mkdir -p build docs/screenshots
	xcrun swiftc $(SWIFT_FLAGS) -target $(HOST_TARGET) -o build/PanelPreview Scripts/PanelPreview.swift $(TEST_SOURCES)
	xcrun swiftc $(SWIFT_FLAGS) -target $(HOST_TARGET) -o build/SettingsPreview Scripts/SettingsPreview.swift $(TEST_SOURCES)
	./build/PanelPreview
	./build/SettingsPreview

.PHONY: verify-app verify-release
verify-app: app
	codesign --verify --deep --strict "$(APP)"
	@for architecture in arm64 x86_64; do lipo -archs "$(BIN)" | tr ' ' '\n' | grep -qx "$$architecture" || exit 1; done
	plutil -lint "$(APP)/Contents/Info.plist"

verify-release: test zip previews
	/bin/sh Scripts/verify-archive.sh "$(ZIP)" "$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
	cd dist && shasum -a 256 LinkCheck-macOS-universal.zip > SHA256SUMS.txt

clean:
	rm -rf build dist

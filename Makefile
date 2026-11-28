.PHONY: generate release build test vendor run screenshots icon

LSREGISTER = /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# Debug builds share the release bundle ID; unregister them so they can't
# hijack launches of the installed copy
FORGET_DEBUG = @$(LSREGISTER) -u "$(CURDIR)/build/dd/Build/Products/Debug/Dr. Mac.app" 2>/dev/null || true

generate:
	@xcodegen generate >/dev/null

# Ship a release: bump version, commit, tag, push -> CI builds/notarizes/publishes.
#   make release VERSION=1.2.3
release:
	@test -n "$(VERSION)" || { echo "usage: make release VERSION=x.y.z"; exit 1; }
	@scripts/cut-release.sh $(VERSION)

# Build a local notarized test DMG (does not publish).
build:
	@scripts/release.sh

# Unit tests. The scanner tests run the bundled ClamAV for real when the
# definitions have been downloaded (Application Support/Dr. Mac/Definitions).
test: generate
	@xcodebuild test -project DrMac.xcodeproj -scheme DrMac -destination 'platform=macOS' \
		-derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO -quiet
	$(FORGET_DEBUG)

# Fetch and verify the pinned ClamAV release into Vendor/ (the build does this too).
vendor:
	@scripts/vendor-clamav.sh --force

# Build and open a development copy, signed with the Developer ID (an ad-hoc
# signature changes every build, so macOS would ask for permissions again).
run: generate
	@xcodebuild -project DrMac.xcodeproj -scheme DrMac -configuration Debug -destination 'platform=macOS' \
		-derivedDataPath build/dd CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
		DEVELOPMENT_TEAM=5HQ5V9NP82 -quiet build
	@pkill -x "Dr. Mac" || true
	@sleep 1
	@open "build/dd/Build/Products/Debug/Dr. Mac.app"

# Render the website screenshots (demo data, light and dark) into build/screenshots.
screenshots: generate
	@SCREENSHOTS="$(CURDIR)/build/screenshots" TEST_RUNNER_SCREENSHOTS="$(CURDIR)/build/screenshots" \
		xcodebuild test -project DrMac.xcodeproj -scheme DrMac -destination 'platform=macOS' \
		-derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO -only-testing:DrMacTests/ScreenshotTests -quiet
	$(FORGET_DEBUG)
	@echo "Screenshots in build/screenshots"

# Render the app icon into the asset catalog.
icon: generate
	@TEST_RUNNER_ICON_DIR="$(CURDIR)/DrMac/Assets.xcassets/AppIcon.appiconset" \
		xcodebuild test -project DrMac.xcodeproj -scheme DrMac -destination 'platform=macOS' \
		-derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO -only-testing:DrMacTests/ScreenshotTests/testAppIcon -quiet
	$(FORGET_DEBUG)
	@echo "Icon written to DrMac/Assets.xcassets/AppIcon.appiconset"

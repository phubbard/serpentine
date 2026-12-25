# Serpentine iOS — build, test and TestFlight from the dev Mac. No cloud CI.
# Adapted from phubbard/mapbook (apple-deployment-playbook.md): iPhone, iPad and Mac Catalyst, no .dmg
# (the Mac ships through the App Store, not Developer ID).
#
#   make project                xcodegen → Serpentine.xcodeproj (gitignored)
#   make build                  simulator debug build
#   make build-mac              Mac Catalyst debug build
#   make run-mac                build and launch the Mac app
#   make test                   unit tests on a simulator
#   make run                    build, install and launch on the simulator
#   make upload-testflight      archive → export .ipa → altool upload
#   make upload-testflight-mac  Catalyst archive → .pkg → altool upload (never in parallel with iOS)
#   make testflight-notes       CHANGELOG [VERSION] → TestFlight What-to-Test + beta-group distribution
#                               (MIN_BUILDS=2 when both an .ipa and a .pkg are coming)
#   make screenshots-jpeg       captured PNGs → the opaque JPEGs ASC accepts (6.5" derived from 6.9")
#   make screenshots-upload     push every size to App Store Connect, in filename order
#
# One-time: brew install xcodegen; cp Serpentine.local.xcconfig.sample Serpentine.local.xcconfig

SHELL         := /bin/bash
APP_NAME       = Serpentine
APP_BUNDLE_ID  = net.phfactor.serpentine
SCHEME         = Serpentine
TEAM_ID        = NSR65JVW9F
# Simulator names repeat across runtimes, so pin the OS too. `make test SIM_DEVICE="iPhone 16"
# SIM_OS=18.4` checks the deployment floor.
SIM_DEVICE    ?= iPhone 17
SIM_OS        ?= 27.0

BUILD_DIR      = build
DERIVED        = $(BUILD_DIR)/DerivedData
IOS_ARCHIVE    = $(BUILD_DIR)/$(APP_NAME)-iOS.xcarchive
MAC_ARCHIVE    = $(BUILD_DIR)/$(APP_NAME)-MacCatalyst.xcarchive
MAC_EXPORT_DIR = $(BUILD_DIR)/testflight-export-mac
IOS_EXPORT_DIR = $(BUILD_DIR)/testflight-export
TF_EXPORT_OPTS = tools/ExportOptions-TestFlight.plist
TF_MAC_OPTS    = tools/ExportOptions-TestFlight-Mac.plist

VERSION       := $(shell awk '/MARKETING_VERSION:/ {gsub(/[" ]/, "", $$2); print $$2; exit}' project.yml)
BUILD_NUMBER  := $(shell git rev-list --count HEAD 2>/dev/null || echo 0)
GIT_SHA       := $(shell git rev-parse --short HEAD 2>/dev/null || echo unknown)

LOCAL = $(APP_NAME).local.xcconfig
APP_STORE_KEY_ID    ?= $(shell awk -F'=' '/^APP_STORE_KEY_ID/ {gsub(/[ ;]/,"",$$2); print $$2; exit}' $(LOCAL) 2>/dev/null)
APP_STORE_ISSUER_ID ?= $(shell awk -F'=' '/^APP_STORE_ISSUER_ID/ {gsub(/[ ;]/,"",$$2); print $$2; exit}' $(LOCAL) 2>/dev/null)
# The App Store Connect app id, passed to altool so it does not look the app up by bundle id. That
# lookup returns nothing whenever an agreement is outstanding, and altool then reports it as "create
# this app in App Store Connect first" — a falsehood that cost an hour on build 128 (2026-11-18).
# Not a secret, and as permanent as the bundle id.
ASC_APP_ID ?= 6813768490
TESTFLIGHT_GROUPS   ?= $(shell awk -F'=' '/^TESTFLIGHT_GROUPS/ {sub(/^[^=]*=/,""); gsub(/^[ \t]+|[ \t;]+$$/,""); print; exit}' $(LOCAL) 2>/dev/null)

# Signing/provisioning for archive + export (ADR-036).
#
# Default since 2026-10-01: the Admin-role ASC key in SIGNING_KEY_ID, which provisions headlessly.
# The old default was Xcode's signed-in Apple ID, and that session expires silently and mid-session
# — build 74 signed, build 76 two hours later did not — which made every release depend on a human
# being free to retype a password. Both faces of that failure are in CLAUDE.md.
#
# Only an *Admin* key may use cloud-managed distribution certificates. The App Manager key gets
# "Cloud signing permission error", which is why signing and uploading use different keys here:
# uploads and release notes stay on the lower-privilege APP_STORE_KEY_ID, and the Admin key is
# touched only by the provisioning step below.
#
# SIGN_WITH_KEY=0 falls back to the Xcode session, for a machine with no key installed.
SIGNING_KEY_ID    ?= $(shell awk -F'=' '/^SIGNING_KEY_ID/ {gsub(/[ ;]/,"",$$2); print $$2; exit}' $(LOCAL) 2>/dev/null)
SIGN_WITH_KEY     ?= $(if $(SIGNING_KEY_ID),1,0)
ASC_KEY_PATH       = $(HOME)/.appstoreconnect/private_keys/AuthKey_$(SIGNING_KEY_ID).p8
ifeq ($(SIGN_WITH_KEY),1)
ASC_AUTH = -allowProvisioningUpdates -authenticationKeyPath $(ASC_KEY_PATH) \
           -authenticationKeyID $(SIGNING_KEY_ID) -authenticationKeyIssuerID $(APP_STORE_ISSUER_ID)
else
ASC_AUTH = -allowProvisioningUpdates
endif

SIM = -destination 'platform=iOS Simulator,name=$(SIM_DEVICE),OS=$(SIM_OS)'
SIM_UDID = $(shell xcrun simctl list devices available -j | ruby -rjson -e 'd=JSON.parse(STDIN.read)["devices"]; k=d.keys.find{|r| r.end_with?("iOS-"+ARGV[1].tr(".","-"))}; puts((d[k]||[]).find{|x| x["name"]==ARGV[0]}&.fetch("udid"))' "$(SIM_DEVICE)" "$(SIM_OS)")
XCB = xcodebuild -project $(APP_NAME).xcodeproj -scheme $(SCHEME) -derivedDataPath $(DERIVED)

.PHONY: help version project unindex build build-mac run-mac test run verify-testflight archive-testflight upload-testflight \
	archive-testflight-mac upload-testflight-mac \
        testflight-notes testflight-groups icon clean

help:
	@echo "Serpentine $(VERSION)+$(BUILD_NUMBER) ($(GIT_SHA))"
	@sed -n 's/^#   make /  make /p' Makefile

version:
	@echo "$(VERSION)+$(BUILD_NUMBER) ($(GIT_SHA))"

# Spotlight otherwise indexes every Serpentine.app under build/ and a search offers three or four
# identical-looking binaries with no way to tell which is real. The flag has to exist inside build/,
# so it is recreated whenever build/ is.
unindex:
	@mkdir -p $(BUILD_DIR) && touch $(BUILD_DIR)/.metadata_never_index

project: unindex
	@xcodegen generate --quiet

build: project
	@$(XCB) $(SIM) -configuration Debug build | grep -E "^(error|warning):|\*\* BUILD" || true
	@test -d "$(DERIVED)/Build/Products/Debug-iphonesimulator/$(APP_NAME).app" || { echo "error: build failed"; exit 1; }

test: project
	@mkdir -p $(BUILD_DIR)
	@set -o pipefail; $(XCB) $(SIM) test 2>&1 | tee $(BUILD_DIR)/test.log | grep -E "error:|✔|✘|Test run|\*\* TEST" \
	    || { echo "error: tests failed (full log: $(BUILD_DIR)/test.log)"; exit 1; }

run: build
	@test -n "$(SIM_UDID)" || { echo "error: no simulator '$(SIM_DEVICE)' on iOS $(SIM_OS)"; exit 1; }
	@xcrun simctl boot $(SIM_UDID) 2>/dev/null || true
	@open -a Simulator 2>/dev/null || true
	@xcrun simctl install $(SIM_UDID) "$(DERIVED)/Build/Products/Debug-iphonesimulator/$(APP_NAME).app"
	@xcrun simctl launch $(SIM_UDID) $(APP_BUNDLE_ID)

icon:
	@swift tools/make_icon.swift Serpentine/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png

# ─── TestFlight (playbook §4–6) ──────────────────────────────────────────────
verify-testflight:
	@test -n "$(APP_STORE_KEY_ID)" || { echo "error: APP_STORE_KEY_ID not set in $(LOCAL)"; exit 1; }
	@test -n "$(APP_STORE_ISSUER_ID)" || { echo "error: APP_STORE_ISSUER_ID not set in $(LOCAL)"; exit 1; }
	@test -f "$$HOME/.appstoreconnect/private_keys/AuthKey_$(APP_STORE_KEY_ID).p8" || \
	    { echo "error: ~/.appstoreconnect/private_keys/AuthKey_$(APP_STORE_KEY_ID).p8 missing"; exit 1; }
	@echo "✓ ASC key $(APP_STORE_KEY_ID) (upload, notes)"
ifeq ($(SIGN_WITH_KEY),1)
	@test -f "$(ASC_KEY_PATH)" || { echo "error: $(ASC_KEY_PATH) missing (SIGNING_KEY_ID=$(SIGNING_KEY_ID))"; exit 1; }
	@echo "✓ signing key $(SIGNING_KEY_ID) (provisioning, Admin role)"
else
	@echo "! signing falls back to Xcode's Apple ID session; set SIGNING_KEY_ID in $(LOCAL) to go headless"
endif

archive-testflight: verify-testflight project
	@rm -rf $(IOS_ARCHIVE) $(IOS_EXPORT_DIR)
	@xcodebuild -project $(APP_NAME).xcodeproj -scheme $(SCHEME) -configuration Release \
	    -destination 'generic/platform=iOS' -archivePath $(IOS_ARCHIVE) \
	    $(ASC_AUTH) archive | grep -E "^(error|warning):|\*\* ARCHIVE" || true
	@test -d $(IOS_ARCHIVE) || { echo "error: archive failed"; exit 1; }
	@echo "✓ archived $(VERSION)+$(BUILD_NUMBER)"

upload-testflight: archive-testflight
	@xcodebuild -exportArchive -archivePath $(IOS_ARCHIVE) -exportPath $(IOS_EXPORT_DIR) \
	    -exportOptionsPlist $(TF_EXPORT_OPTS) $(ASC_AUTH) | grep -E "^(error|warning):|EXPORT" || true
	@test -f $(IOS_EXPORT_DIR)/$(APP_NAME).ipa || { echo "error: no .ipa exported"; exit 1; }
	@xcrun altool --upload-app --type ios --file $(IOS_EXPORT_DIR)/$(APP_NAME).ipa \
	    --apiKey $(APP_STORE_KEY_ID) --apiIssuer $(APP_STORE_ISSUER_ID) --apple-id $(ASC_APP_ID)
	@echo "✓ uploaded; TestFlight processing takes 10-30 min. Then: make testflight-notes"

# Mac Catalyst: same App Store listing, a .pkg beside the .ipa, and TestFlight hands each device the
# right one. Native Catalyst rather than "Designed for iPad" because the compat layer breaks TCC
# permission requests, and location is the one permission this app can't do without.
#
# macOS must be enabled first under App Store Connect > App Information > platforms, or the upload is
# rejected. Never run this in parallel with the iOS upload: they share DerivedData and a parallel run
# has corrupted an export before.
build-mac: project
	@$(XCB) -configuration Debug -destination 'platform=macOS,variant=Mac Catalyst' build \
	    | grep -E "^(error|warning):|\*\* BUILD" || true

# One obvious way to launch the Mac build, so nobody has to pick between DerivedData paths.
run-mac: build-mac
	@open "$(DERIVED)/Build/Products/Debug-maccatalyst/$(APP_NAME).app"
	@echo "launched the Debug build; the TestFlight one installs into /Applications"

archive-testflight-mac: verify-testflight project
	@rm -rf $(MAC_ARCHIVE) $(MAC_EXPORT_DIR)
	@xcodebuild -project $(APP_NAME).xcodeproj -scheme $(SCHEME) -configuration Release \
	    -destination 'generic/platform=macOS,variant=Mac Catalyst' -archivePath $(MAC_ARCHIVE) \
	    $(ASC_AUTH) archive | grep -E "^(error|warning):|\*\* ARCHIVE" || true
	@test -d $(MAC_ARCHIVE) || { echo "error: Catalyst archive failed"; exit 1; }
	@echo "✓ archived $(VERSION)+$(BUILD_NUMBER) (Mac Catalyst)"

upload-testflight-mac: archive-testflight-mac
	@xcodebuild -exportArchive -archivePath $(MAC_ARCHIVE) -exportPath $(MAC_EXPORT_DIR) \
	    -exportOptionsPlist $(TF_MAC_OPTS) $(ASC_AUTH) | grep -E "^(error|warning):|EXPORT" || true
	@PKG=$$(find $(MAC_EXPORT_DIR) -name '*.pkg' -maxdepth 2 | head -n1); \
	test -n "$$PKG" || { echo "error: no .pkg exported"; exit 1; }; \
	xcrun altool --upload-app --type osx --file "$$PKG" \
	    --apiKey $(APP_STORE_KEY_ID) --apiIssuer $(APP_STORE_ISSUER_ID)
	@echo "✓ uploaded; then: make testflight-notes MIN_BUILDS=2"

# One build per version for iOS alone; pass MIN_BUILDS=2 when the Catalyst .pkg is coming too (it
# processes slower than the .ipa, so the notes step must wait for both).
MIN_BUILDS ?= 1
testflight-notes: verify-testflight
	@ruby tools/set-testflight-notes.rb --key-id "$(APP_STORE_KEY_ID)" --issuer "$(APP_STORE_ISSUER_ID)" \
	    --bundle-id "$(APP_BUNDLE_ID)" --version "$(VERSION)" --build "$(BUILD_NUMBER)" \
	    --min-builds "$(MIN_BUILDS)" $(if $(strip $(TESTFLIGHT_GROUPS)),--groups "$(TESTFLIGHT_GROUPS)",) \
	    --changelog CHANGELOG.md

# App Store (not TestFlight) release prep: the 1.0 listing fields that can be
# scripted. DRY RUN unless APPLY=1 — it edits a live store listing. App Privacy
# and the Submit button stay manual on purpose; the script says why.
#   make release-prep
#   make release-prep ARGS="--build 162 --version 1.0.0" APPLY=1
release-prep:
	@ruby tools/asc-release-prep.rb $(if $(APPLY),--apply,) $(ARGS)

testflight-groups:
	@ruby tools/set-testflight-notes.rb --key-id "$(APP_STORE_KEY_ID)" --issuer "$(APP_STORE_ISSUER_ID)" \
	    --bundle-id "$(APP_BUNDLE_ID)" --list-groups

# App Store screenshots. Capturing them was already scripted (Debug builds take -screenshotPlan);
# getting them to Apple was not, which is half of why the published set went eleven weeks and
# fourteen ADRs stale. "Ship a feature, update the shop window" needs both halves to be one command.
screenshots-jpeg:
	@tools/make-upload-jpegs.sh $(SIZE)

# Uploads replace what is there: without --replace the script refuses a non-empty set, because
# re-uploading the same images silently doubles them in the listing rather than overwriting.
screenshots-upload:
	@ruby tools/asc-screenshots.rb --platform IOS --set APP_IPHONE_67 \
	    --dir AppStore/screenshots/6.9/upload --replace
	@ruby tools/asc-screenshots.rb --platform IOS --set APP_IPHONE_65 \
	    --dir AppStore/screenshots/6.5/upload --replace
	@ruby tools/asc-screenshots.rb --platform IOS --set APP_IPAD_PRO_3GEN_129 \
	    --dir AppStore/screenshots/13/upload --replace
	@ruby tools/asc-screenshots.rb --platform MAC_OS --set APP_DESKTOP \
	    --dir AppStore/screenshots/mac/upload --replace

clean:
	@rm -rf $(BUILD_DIR)

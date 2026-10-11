# Magic Touch developer commands (docs/10 §4).
#
# Signing: Debug builds are signed ad hoc unless a team is configured, either through
# Config/Signing.xcconfig (see the template) or the MT_TEAM_ID environment variable.
# Force ad-hoc signing with `make build SIGN=adhoc`. Note that Xcode turns the hardened
# runtime off for ad-hoc ("Sign to Run Locally") Debug builds; team-signed and Release
# builds have it on.
#
# Package.resolved: the generated project is not committed, so the pinned versions of the
# app's remote packages live in Config/Package.resolved. `make generate` copies it into the
# project; `make resolve` re-resolves the packages and copies the result back.

PACKAGE      := Packages/MagicTouchKit
PROJECT      := MagicTouch.xcodeproj
SCHEME       := MagicTouch
CONFIG       ?= Debug
DERIVED_DATA := build/DerivedData
APP          := $(DERIVED_DATA)/Build/Products/$(CONFIG)/Magic Touch.app
DESTINATION  := platform=macOS,arch=arm64
RESOLVED     := Config/Package.resolved
PROJECT_RESOLVED := $(PROJECT)/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

# Team ID: environment first, then Config/Signing.xcconfig.
MT_TEAM_ID ?= $(shell sed -n 's/^[[:space:]]*MT_TEAM_ID[[:space:]]*=[[:space:]]*\([A-Za-z0-9]*\).*/\1/p' \
	Config/Signing.xcconfig 2>/dev/null)
ifeq ($(strip $(MT_TEAM_ID)),)
SIGN ?= adhoc
else
SIGN ?= team
endif

ifeq ($(SIGN),adhoc)
SIGN_FLAGS := CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual
else
SIGN_FLAGS := DEVELOPMENT_TEAM=$(MT_TEAM_ID) MT_SIGN_IDENTITY="Apple Development"
endif

# Extra xcodebuild arguments, e.g. `XCODEBUILD_FLAGS=-resultBundlePath build/Build.xcresult`.
XCODEBUILD_FLAGS ?=

XCODEBUILD := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIG) \
	-destination '$(DESTINATION)' -derivedDataPath $(DERIVED_DATA) \
	$(SIGN_FLAGS) $(XCODEBUILD_FLAGS)

.PHONY: bootstrap generate resolve build test test-package test-ui lint format run dump dmg clean

bootstrap: ## Install the developer tools from the Brewfile
	brew bundle --file=Brewfile

generate: ## Generate MagicTouch.xcodeproj from project.yml
	xcodegen generate
	mkdir -p "$(dir $(PROJECT_RESOLVED))"
	cp $(RESOLVED) "$(PROJECT_RESOLVED)"

$(PROJECT): project.yml
	$(MAKE) generate

resolve: $(PROJECT) ## Re-resolve the app's remote packages and save Config/Package.resolved
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED_DATA) -resolvePackageDependencies
	cp "$(PROJECT_RESOLVED)" $(RESOLVED)

build: $(PROJECT) ## Build the app (Debug)
	$(XCODEBUILD) build

test: test-package test-ui ## Run the package tests, then the UI smoke tests

test-package: ## Run the MagicTouchKit unit tests
	swift test --package-path $(PACKAGE) -Xswiftc -warnings-as-errors

test-ui: $(PROJECT) ## Run the XCUITest smoke tests
	$(XCODEBUILD) test

lint: ## Check formatting and lint rules
	swift-format lint --strict --recursive --parallel App Packages/MagicTouchKit/Sources \
		Packages/MagicTouchKit/Tests Packages/MagicTouchKit/Package.swift Tests
	swiftlint lint --strict --quiet

format: ## Reformat the Swift sources in place
	swift-format format --in-place --recursive --parallel App Packages/MagicTouchKit/Sources \
		Packages/MagicTouchKit/Tests Packages/MagicTouchKit/Package.swift Tests

run: build ## Build and open the app
	open "$(APP)"

dump: ## Stream raw touch frames from the trackpad
	swift run --package-path $(PACKAGE) mtdump

dmg: ## Release build and DMG (arrives in M8)
	@echo "make dmg: the release pipeline arrives in M8 (docs/10 §6)." >&2
	@exit 1

clean: ## Remove build output and the generated project
	rm -rf build $(PROJECT) $(PACKAGE)/.build

# Magic Touch developer commands (docs/10 §4).
#
# Signing: Debug builds use a team when one is configured (Config/Signing.xcconfig or the
# MT_TEAM_ID environment variable), else the local "Magic Touch Dev" identity from
# `make dev-cert` when it exists, else an ad-hoc signature. Force one with SIGN=adhoc|dev|team. Note that Xcode turns the hardened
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
MTCTL        := $(PACKAGE)/.build/debug/mtctl
PROJECT_RESOLVED := $(PROJECT)/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

# Team ID: environment first, then Config/Signing.xcconfig.
MT_TEAM_ID ?= $(shell sed -n 's/^[[:space:]]*MT_TEAM_ID[[:space:]]*=[[:space:]]*\([A-Za-z0-9]*\).*/\1/p' \
	Config/Signing.xcconfig 2>/dev/null)

# The local "Magic Touch Dev" identity from `make dev-cert` (docs/09 §1.2), if it exists.
DEV_KEYCHAIN := $(HOME)/Library/Keychains/magictouch-dev.keychain-db
DEV_KEYCHAIN_PASSWORD := magictouch-dev
DEV_CERT_SHA := $(shell security find-certificate -c "Magic Touch Dev" -Z "$(DEV_KEYCHAIN)" 2>/dev/null \
	| awk '/SHA-1/{print $$3}')

# Signing: a team if configured, else the dev certificate if present, else ad hoc.
ifneq ($(strip $(MT_TEAM_ID)),)
SIGN ?= team
else ifneq ($(strip $(DEV_CERT_SHA)),)
SIGN ?= dev
else
SIGN ?= adhoc
endif

ifeq ($(SIGN),adhoc)
SIGN_FLAGS := CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual
else ifeq ($(SIGN),dev)
SIGN_FLAGS := CODE_SIGN_IDENTITY=$(DEV_CERT_SHA) DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual ENABLE_HARDENED_RUNTIME=NO \
	OTHER_CODE_SIGN_FLAGS="--keychain $(DEV_KEYCHAIN)"
else
SIGN_FLAGS := DEVELOPMENT_TEAM=$(MT_TEAM_ID) MT_SIGN_IDENTITY="Apple Development"
endif

# `make install` builds Release unless INSTALL_CONFIG=Debug (Debug keeps the --via-app debug routes).
INSTALL_CONFIG ?= Release

# Extra xcodebuild arguments, e.g. `XCODEBUILD_FLAGS=-resultBundlePath build/Build.xcresult`.
XCODEBUILD_FLAGS ?=

XCODEBUILD := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIG) \
	-destination '$(DESTINATION)' -derivedDataPath $(DERIVED_DATA) \
	$(SIGN_FLAGS) $(XCODEBUILD_FLAGS)

.PHONY: bootstrap generate project resolve build unlock-dev-cert test test-package test-ui lint format run dump dmg \
	clean dev-cert grant e2e mtctl release install bench docs

bootstrap: ## Install the developer tools from the Brewfile
	brew bundle --file=Brewfile

generate: ## Generate MagicTouch.xcodeproj from project.yml
	xcodegen generate
	mkdir -p "$(dir $(PROJECT_RESOLVED))"
	cp $(RESOLVED) "$(PROJECT_RESOLVED)"

# Regenerate the project before every build. `--use-cache` makes this a no-op unless project.yml
# or the set of files under App/ and Tests/ changed, so a checkout whose generated project
# predates new source files (for example App/Windows/… from M3) still builds.
project:
	xcodegen generate --use-cache --quiet
	mkdir -p "$(dir $(PROJECT_RESOLVED))"
	@cmp -s $(RESOLVED) "$(PROJECT_RESOLVED)" || cp $(RESOLVED) "$(PROJECT_RESOLVED)"

resolve: project ## Re-resolve the app's remote packages and save Config/Package.resolved
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED_DATA) -resolvePackageDependencies
	cp "$(PROJECT_RESOLVED)" $(RESOLVED)

build: project unlock-dev-cert ## Build the app (Debug)
	@echo "Signing: $(SIGN)"
	$(XCODEBUILD) build

unlock-dev-cert:
ifeq ($(SIGN),dev)
	@security unlock-keychain -p "$(DEV_KEYCHAIN_PASSWORD)" "$(DEV_KEYCHAIN)"
endif

dev-cert: ## Create the local "Magic Touch Dev" signing identity (docs/09 §1.2)
	scripts/dev-cert.sh

grant: build mtctl ## Build, then walk through granting the app Accessibility
	"$(MTCTL)" doctor --fix --app "$(APP)"

mtctl: ## Build the mtctl CLI
	swift build --package-path $(PACKAGE) --product mtctl

e2e: build mtctl ## Run the end-to-end acceptance script (local only; docs/13 §6)
	MTCTL="$(MTCTL)" scripts/e2e.sh

test: test-package test-ui ## Run the package tests, then the UI smoke tests

test-package: ## Run the MagicTouchKit unit tests
	swift test --package-path $(PACKAGE) -Xswiftc -warnings-as-errors

test-ui: project unlock-dev-cert ## Run the XCUITest smoke tests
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
	swift run --package-path $(PACKAGE) mtctl dump

release: ## Release build: archive, export, verify (scripts/release.sh; RELEASE_SIGN=developer-id|dev|adhoc)
	scripts/release.sh $(if $(RELEASE_SIGN),--sign $(RELEASE_SIGN))

dmg: release ## Release build, then the DMG (unsigned and not for distribution without Developer ID)
	scripts/make-dmg.sh

install: ## Build Release, install to /Applications and mtctl to ~/.local/bin, relaunch, run doctor
	CONFIG=$(INSTALL_CONFIG) scripts/install.sh

bench: ## Time the hot paths against the performance budgets (release mtctl, docs/11 §6)
	swift build --package-path $(PACKAGE) -c release --product mtctl
	$(PACKAGE)/.build/release/mtctl bench

docs: ## Build the user docs site into build/site (scripts/build-docs.py)
	python3 scripts/build-docs.py --out build/site

clean: ## Remove build output and the generated project
	rm -rf build $(PROJECT) $(PACKAGE)/.build

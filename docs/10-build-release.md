# 10 — Build, Repo Layout & Release

## 1. Repository layout

```
magic-touch/
├── README.md
├── LICENSE                         # MIT
├── CONTRIBUTING.md                 # dev setup, signing tips, TCC reset, code style
├── CLAUDE.md / AGENTS.md           # coding-agent instructions
├── Makefile                        # make bootstrap | generate | build | test | lint | run | dmg
├── project.yml                     # XcodeGen spec
├── Mintfile / Brewfile             # xcodegen, swiftlint, swift-format, create-dmg
├── .swift-format / .swiftlint.yml
├── App/                            # app target (thin)
│   ├── MagicTouchApp.swift
│   ├── AppCoordinator.swift
│   ├── MenuBar/  Windows/  Onboarding/  HUD/  Commands/
│   ├── Resources/ (Assets.xcassets, AppIcon.icon, Localizable.xcstrings)
│   ├── Info.plist
│   └── MagicTouch.entitlements
├── Packages/MagicTouchKit/
│   ├── Package.swift
│   ├── Sources/
│   │   ├── CMultitouch/ (include/CMultitouch.h, module.modulemap, layout_checks.c)
│   │   ├── MTSBridge/  TouchCore/  GestureEngine/  ConfigModel/  ConfigStore/
│   │   ├── ActionKit/  SystemIntegration/  MagicTouchUI/
│   │   ├── TouchScript/  MagicTouchRuntime/  MTCtlCore/  EngineTestSupport/
│   │   └── mtctl/  (executable)
│   └── Tests/
│       ├── TouchCoreTests/  GestureEngineTests/  ConfigTests/  ActionKitTests/
│       └── Fixtures/ (*.mtrec + *.expected.json, configs/*.json)
├── Schema/magictouch-config.schema.json
├── Tests/MagicTouchUITests/        # XCUITest smoke tests (app target)
├── docs/                           # this spec + user docs site source
├── scripts/ (release.sh, notarize.sh, make-dmg.sh, update-cask.sh, bump-version.sh)
└── .github/
    ├── workflows/ci.yml  release.yml  pages.yml
    ├── ISSUE_TEMPLATE/ (bug_report.yml asks for diagnostics + .mtrec)
    └── PULL_REQUEST_TEMPLATE.md
```

## 2. `Package.swift` (outline)

```swift
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
  name: "MagicTouchKit",
  platforms: [.macOS("26.0")],
  products: [ .library(name: "MagicTouchKit", targets: ["MTSBridge","TouchCore","GestureEngine","ConfigModel","ConfigStore","ActionKit","SystemIntegration","MagicTouchUI"]),
              .executable(name: "mtctl", targets: ["mtctl"]) ],
  targets: [
    .target(name: "CMultitouch"),
    .target(name: "MTSBridge", dependencies: ["CMultitouch","TouchCore"]),
    .target(name: "TouchCore"),
    .target(name: "ConfigModel"),
    .target(name: "ConfigStore", dependencies: ["ConfigModel"]),
    .target(name: "GestureEngine", dependencies: ["TouchCore","ConfigModel"]),
    .target(name: "ActionKit", dependencies: ["ConfigModel"]),
    .target(name: "SystemIntegration", dependencies: ["TouchCore","ConfigModel"]),
    .target(name: "MagicTouchUI", dependencies: ["TouchCore","GestureEngine","ConfigModel","ConfigStore","ActionKit","SystemIntegration"]),
    .executableTarget(name: "mtctl", dependencies: ["MTCtlCore"]),   // commands live in MTCtlCore (testable)
    .testTarget(name: "GestureEngineTests", dependencies: ["GestureEngine"], resources: [.copy("../Fixtures")]),
    // … other test targets
  ],
  swiftLanguageModes: [.v6]
)
```

All targets enable `.enableUpcomingFeature("ExistentialAny")` and treat warnings as errors in CI (`-warnings-as-errors`).

## 3. `project.yml` (XcodeGen, outline)

```yaml
name: MagicTouch
options: { bundleIdPrefix: com.magictouch, deploymentTarget: { macOS: "26.0" }, createIntermediateGroups: true }
settings:
  base:
    SWIFT_VERSION: 6.0
    MARKETING_VERSION: 0.1.0
    CURRENT_PROJECT_VERSION: 1
    ENABLE_HARDENED_RUNTIME: YES
    DEAD_CODE_STRIPPING: YES
    ARCHS: arm64                               # Apple silicon only; no Intel slice
    EXCLUDED_ARCHS: x86_64
    CODE_SIGN_STYLE: Manual
    DEVELOPMENT_TEAM: $(MT_TEAM_ID)            # from xcconfig / env
packages:
  MagicTouchKit: { path: Packages/MagicTouchKit }
  Sparkle: { url: https://github.com/sparkle-project/Sparkle, from: 2.6.0 }
  KeyboardShortcuts: { url: https://github.com/sindresorhus/KeyboardShortcuts, from: 2.0.0 }
targets:
  MagicTouch:
    type: application
    platform: macOS
    sources: [App]
    info: { path: App/Info.plist }
    entitlements: { path: App/MagicTouch.entitlements }
    settings: { base: { PRODUCT_BUNDLE_IDENTIFIER: com.magictouch.app, CODE_SIGN_IDENTITY: "Developer ID Application" },
                configs: { Debug: { CODE_SIGN_IDENTITY: "Apple Development" } } }
    dependencies:
      - package: MagicTouchKit
      - package: Sparkle
      - package: KeyboardShortcuts
  MagicTouchUITests:
    type: bundle.ui-testing
    platform: macOS
    sources: [Tests/MagicTouchUITests]
    dependencies: [{ target: MagicTouch }]
schemes:
  MagicTouch: { build: { targets: { MagicTouch: all } }, test: { targets: [MagicTouchUITests] } }
```

- Use `Config/Signing.xcconfig`, which is git-ignored, with a committed template. It holds `MT_TEAM_ID` and `MT_SIGN_IDENTITY`. The committed `Config/Base.xcconfig` is the base configuration of both targets: it defaults to ad-hoc signing (`MT_SIGN_IDENTITY = -`) and then does `#include? "Signing.xcconfig"`. The Debug `CODE_SIGN_IDENTITY` is `$(MT_SIGN_IDENTITY)`, so **ad-hoc signing is the default** when no team is configured. `make build SIGN=adhoc` forces it, and `MT_TEAM_ID=… make build` signs with Apple Development. When no team is set and the `make dev-cert` identity exists, the Makefile signs with it (`SIGN=dev`, hardened runtime off for Debug), see [09 §1.2](09-system-integration.md#12-stable-signing-for-development-important).
- Xcode turns the hardened runtime off for ad-hoc ("Sign to Run Locally") Debug builds, because the Debug dylib would otherwise fail library validation. Team-signed and Release builds keep `ENABLE_HARDENED_RUNTIME = YES`. The UI test target sets it to `NO`, so the XCTest runner can load the test bundle.
- `Info.plist` is committed (`GENERATE_INFOPLIST_FILE = NO`). `PRODUCT_NAME` is `Magic Touch`, so the bundle is `Magic Touch.app`.
- Pin the minimum package versions that support macOS 26. Commit `Package.resolved`. Because the generated project is not committed, the app's pins live in `Config/Package.resolved`. `make generate` copies the file into the project, and `make resolve` re-resolves the packages and copies it back.
- **Apple silicon only.** Builds produce an arm64-only binary. CI runners are arm64, and the release workflow verifies the architecture with `lipo -archs` (it must print exactly `arm64`).

## 4. Makefile targets

| Target | Does |
|---|---|
| `bootstrap` | `brew bundle` (xcodegen, swiftlint, swift-format, create-dmg) |
| `generate` | `xcodegen generate`, then copy `Config/Package.resolved` into the project |
| `resolve` | Re-resolve the app's remote packages and save `Config/Package.resolved` |
| `build` | `xcodebuild -scheme MagicTouch -configuration Debug build`. App targets treat warnings as errors. Signed with the team (`MT_TEAM_ID`), else the `make dev-cert` identity, else ad hoc |
| `test` | `test-package` (`swift test --package-path Packages/MagicTouchKit`), then `test-ui` (`xcodebuild test`, UI smoke) |
| `lint` | `swift-format lint --strict -r` over the Swift sources, and `swiftlint --strict` |
| `format` | `swift-format format --in-place` over the Swift sources |
| `run` | build and open the app |
| `dump` | `swift run --package-path Packages/MagicTouchKit mtctl dump` |
| `mtctl` | `swift build --product mtctl` |
| `dev-cert` | `scripts/dev-cert.sh`: the local "Magic Touch Dev" signing identity ([09 §1.2](09-system-integration.md#12-stable-signing-for-development-important)) |
| `grant` | `build`, then `mtctl doctor --fix --app …` |
| `e2e` | `build`, `mtctl`, then `scripts/e2e.sh` (local only) |
| `dmg` | release build, then `scripts/make-dmg.sh` |

## 5. Versioning

- SemVer tags `vX.Y.Z`. `MARKETING_VERSION` is taken from the tag, and `CURRENT_PROJECT_VERSION` from the CI run number.
- `CHANGELOG.md` follows the Keep a Changelog format. The release workflow takes the release notes from it.

## 6. Signing and notarization (release)

1. **Archive:** `xcodebuild archive -scheme MagicTouch -configuration Release -archivePath build/MagicTouch.xcarchive`.
2. **Export:** `xcodebuild -exportArchive` with `ExportOptions.plist` (`method: developer-id`, `signingStyle: manual`).
3. **Verify:** `codesign --verify --deep --strict --verbose=2` and `spctl -a -t exec -vv`.
4. **DMG:** `create-dmg`, with a background image showing "Drag to Applications". Sign the DMG with Developer ID.
5. **Notarize:** `xcrun notarytool submit MagicTouch-X.Y.Z.dmg --keychain-profile MT_NOTARY --wait`. In CI, use an App Store Connect API key from secrets.
6. **Staple:** `xcrun stapler staple` on the DMG.
7. **Sparkle:**
   - `generate_appcast` with the EdDSA private key from secret `SPARKLE_ED_PRIVATE_KEY`, run over a `releases/` directory that holds the new DMG.
   - The output is `appcast.xml`, which includes release notes HTML generated from CHANGELOG.

## 7. GitHub Actions

### `ci.yml` (on push and PR)
- `runs-on: macos-26`. Use the newest image that has Xcode 26. Pin it with `sudo xcode-select -s /Applications/Xcode_26.x.app`.
- Steps:
  1. checkout
  2. cache SPM
  3. `brew install xcodegen swiftlint swift-format`
  4. `make lint`
  5. `swift test --package-path Packages/MagicTouchKit --parallel`
  6. `make generate`
  7. `xcodebuild build` with ad-hoc signing (`make build SIGN=adhoc`), then check `lipo -archs` prints exactly `arm64`
  8. UI smoke tests (`make test-ui SIGN=adhoc`)
  9. Upload test results (`xcresult`) as artifacts.
- Hardware touch input is unavailable in CI. Engine tests use fixtures. Bridge tests that need hardware are tagged `.requiresHardware` and skipped when `CI=true`.

### `release.yml` (on tag `v*`)
- The secrets are:
  - `DEVELOPER_ID_CERT_P12` and `DEVELOPER_ID_CERT_PASSWORD`
  - `KEYCHAIN_PASSWORD`
  - `APPSTORE_API_KEY_ID`, `APPSTORE_API_ISSUER_ID` and `APPSTORE_API_KEY_P8`
  - `SPARKLE_ED_PRIVATE_KEY`
  - `HOMEBREW_TAP_TOKEN`
- Steps:
  1. Create a temporary keychain and import the cert.
  2. Archive, export, verify, create the DMG, notarize, staple.
  3. Create a GitHub Release with the DMG and its SHA-256, using the notes from CHANGELOG.
  4. Generate the appcast and push it to the `gh-pages` branch.
  5. `scripts/update-cask.sh`: open a commit on `neriat/homebrew-tap` that updates `Casks/magic-touch.rb` (version and sha256).

### `pages.yml`
- Builds the docs site from `docs/` (user-facing pages only) to GitHub Pages, together with the appcast.

## 8. Homebrew cask (`Casks/magic-touch.rb` in the tap)

```ruby
cask "magic-touch" do
  version "0.1.0"
  sha256 "…"
  url "https://github.com/neriat/magic-touch/releases/download/v#{version}/MagicTouch-#{version}.dmg"
  name "Magic Touch"
  desc "Custom trackpad gestures with zones, finger counts and a live playground"
  homepage "https://github.com/neriat/magic-touch"
  depends_on macos: ">= :tahoe"
  depends_on arch: :arm64
  auto_updates true
  app "Magic Touch.app"
  zap trash: ["~/Library/Application Support/MagicTouch", "~/Library/Preferences/com.magictouch.app.plist"]
end
```

Install with `brew install --cask neriat/tap/magic-touch`.

## 9. Code style and conventions

- Format with `swift-format` (4-space indent, line width 120). Lint with SwiftLint, using a light rule set.
- No force unwraps or `try!` outside tests and static resources.
- All public types in `MagicTouchKit` have doc comments.
- Use `Logger` instead of `print`. The exception is `mtctl` (`MTCtlCore` and `mtctl`).
- Files are under 400 lines. Each recognizer lives in its own file under `GestureEngine/Recognizers/`.
- Previews: every SwiftUI view in `MagicTouchUI` has a `#Preview`, using fake data from `PreviewFixtures`. Example: a `FakeTouchSource` that plays back a bundled `.mtrec` file, so the canvas and Playground can be previewed without hardware.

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
│   │   ├── ActionKit/  SystemIntegration/
│   │   ├── TouchScript/  MagicTouchRuntime/  MTCtlCore/  EngineTestSupport/
│   │   └── mtctl/  (executable)
│   └── Tests/
│       ├── TouchCoreTests/  GestureEngineTests/  ConfigTests/  ActionKitTests/
│       └── Fixtures/ (*.mtrec + *.expected.json, configs/*.json)
├── Schema/magictouch-config.schema.json
├── Tests/MagicTouchUITests/        # XCUITest smoke tests (app target)
├── docs/                           # this spec
├── site/                           # user docs site source (scripts/build-docs.py → gh-pages)
├── Casks/magic-touch.rb            # Homebrew cask template (the tap holds the published copy)
├── Config/ (Base.xcconfig, Signing.xcconfig.template, ExportOptions.plist, Package.resolved)
├── brand/scripts/build_icons.py    # generates the menu-bar template images and the app icon layer (docs/07 §0.1)
├── scripts/ (release.sh, make-dmg.sh, notarize.sh, update-cask.sh, bump-version.sh, install.sh,
│             build-docs.py, dmg/background.tiff, dev-cert.sh, e2e.sh)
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
  products: [ .library(name: "MagicTouchKit", targets: ["MTSBridge","TouchCore","GestureEngine","ConfigModel","ConfigStore","ActionKit","SystemIntegration"]),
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
| `release` | `scripts/release.sh`: archive Release, export, verify (`RELEASE_SIGN=developer-id\|dev\|adhoc`; default Developer ID when available, else ad hoc) |
| `dmg` | `release`, then `scripts/make-dmg.sh`. Without a Developer ID identity it makes `MagicTouch-X.Y.Z-unsigned.dmg` (ad hoc, **not for distribution**) |
| `install` | `scripts/install.sh`: Release build signed with the `make dev-cert` identity (else ad hoc, with a warning that Accessibility resets), quits the running app, installs `/Applications/Magic Touch.app` and `~/.local/bin/mtctl` (release build), relaunches, `mtctl doctor --quick`. `INSTALL_CONFIG=Debug` installs a Debug build (keeps the `--via-app` debug routes) |
| `bench` | release `mtctl bench`: the hot paths against the budgets of [11 §6](11-testing-quality.md#6-performance-budgets-enforced-by-tests-where-possible) |
| `docs` | `scripts/build-docs.py --out build/site` |

## 5. Versioning

- SemVer tags `vX.Y.Z`. `MARKETING_VERSION` is taken from the tag, and `CURRENT_PROJECT_VERSION` from the CI run number. Locally, `MARKETING_VERSION` in `project.yml` and `MTCtl.version` hold the version; `scripts/bump-version.sh X.Y.Z [--changelog]` sets both (and turns `[Unreleased]` into `[X.Y.Z] - date`).
- `CHANGELOG.md` follows the Keep a Changelog format. The release workflow takes the release notes from it.

## 6. Signing and notarization (release)

1. **Archive** (`scripts/release.sh`): `xcodebuild archive -scheme MagicTouch -configuration Release -destination generic/platform=macOS -archivePath build/release/MagicTouch.xcarchive`, with `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` from `--version`/`--build` and the signing mode from `--sign`:
   - `developer-id`: "Developer ID Application", `MT_TEAM_ID`, hardened runtime, `--timestamp`. The only distributable mode.
   - `dev` (`make install`): the `make dev-cert` identity; `adhoc` (`make dmg` without Developer ID, the CI dry run): `-`. Both turn the hardened runtime **off**: without a team ID, library validation would reject the embedded `Sparkle.framework` (as for dev Debug builds, [09 §1.2](09-system-integration.md#12-stable-signing-for-development-important)).
2. **Export:** `xcodebuild -exportArchive` with `Config/ExportOptions.plist` (`method: developer-id`, `signingStyle: manual`, team filled in by the script). `dev`/`adhoc` copy the app out of the archive (already signed).
3. **Verify:** `codesign --verify --deep --strict --verbose=2`, `lipo -archs` = exactly `arm64`, the Info.plist version, and for Developer ID the hardened-runtime flag and `spctl -a -t exec -vv` (informational: before notarization it says "Unnotarized Developer ID"; `notarize.sh` assesses the stapled DMG).
4. **DMG** (`scripts/make-dmg.sh`): `create-dmg` with `scripts/dmg/background.tiff` ("Drag Magic Touch to Applications", 1×/2×, drawn by `scripts/dmg/make-background.swift`), the app at (170, 190) and the Applications link at (470, 190). Developer ID apps give `MagicTouch-X.Y.Z.dmg`, signed with the same identity; anything else gives `MagicTouch-X.Y.Z-unsigned.dmg`, labeled **not for distribution**. The Finder window layout needs AppleScript access to Finder, so it runs in CI and locally only with `MT_DMG_LAYOUT=1` (falls back to no layout if Finder times out). The script runs `hdiutil verify` and writes `<dmg>.sha256` in `shasum -c` format (`<hash>  <file>`).
5. **Notarize** (`scripts/notarize.sh <dmg> [--require]`): `xcrun notarytool submit --wait` with an App Store Connect API key (`APPSTORE_API_KEY_ID`, `APPSTORE_API_ISSUER_ID`, `APPSTORE_API_KEY_P8` or `APPSTORE_API_KEY_PATH`), or a keychain profile (`MT_NOTARY_PROFILE=MT_NOTARY`). Prints the notary log when rejected. Without credentials it prints a notice and exits 0 (`--require` makes that an error).
6. **Staple:** `xcrun stapler staple` and `stapler validate` on the DMG, then `spctl -a -t open --context context:primary-signature`.
7. **Sparkle:**
   - The app reads `SUFeedURL` (`https://neriat.github.io/magic-touch/appcast.xml`) and `SUPublicEDKey` from Info.plist, filled from the build settings `MT_SPARKLE_FEED_URL` and `MT_SPARKLE_PUBLIC_KEY` (`Config/Base.xcconfig`; `release.yml` passes the repository variable `SPARKLE_PUBLIC_KEY` when set). `SUEnableAutomaticChecks` is on (daily), `SUEnableSystemProfiling` off.
   - The updater (`SPUStandardUpdaterController`) starts only when the key is a valid base64 Ed25519 key. Builds without one (every local build until the key is committed) keep "Check for Updates…" enabled, but it explains that this copy doesn't update itself.
   - **Keys:** run Sparkle's `generate_keys` once (from the Sparkle release tarball, `bin/generate_keys`; it stores the private key in the login keychain and prints the public key). Put the public key in `MT_SPARKLE_PUBLIC_KEY` in `Config/Base.xcconfig` (or the `SPARKLE_PUBLIC_KEY` variable), and export the private key with `generate_keys -x private.key` into the secret `SPARKLE_ED_PRIVATE_KEY`, then delete the file.
   - `generate_appcast --ed-key-file -` (key on stdin) runs over a folder holding the new DMG, the previous `appcast.xml` from `gh-pages`, and `MagicTouch-X.Y.Z.html` (the CHANGELOG section as HTML, `scripts/build-docs.py --release-notes X.Y.Z --html`), with `--embed-release-notes` and download URLs on the GitHub Release.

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
  1. Create a temporary keychain and import the cert. The team ID is read from the certificate's "Developer ID Application: … (TEAMID)" name.
  2. Archive, export, verify, create the DMG, notarize, staple.
  3. Create a GitHub Release with the DMG and its SHA-256, using the notes from CHANGELOG.
  4. Generate the appcast and push it to the `gh-pages` branch, then start `pages.yml`.
  5. `scripts/update-cask.sh`: open a commit on `neriat/homebrew-tap` that updates `Casks/magic-touch.rb` (version and sha256).
- **Missing secrets never fail the run.** Each secret-dependent step is skipped with a `::notice::`/`::warning::`: without the certificate the app and DMG are ad hoc and the GitHub Release is a **draft** marked "not notarized"; notarization needs the certificate and the three API key secrets; the appcast and the cask need a notarized DMG plus `SPARKLE_ED_PRIVATE_KEY` / `HOMEBREW_TAP_TOKEN`. `update-cask.sh` also no-ops with a notice when the tap repo can't be cloned.
- **Dry run.** The `dry-run` job runs on `workflow_dispatch` and on pull requests that touch the pipeline (the workflow, the release scripts, `ExportOptions.plist`, `project.yml`). It needs no secrets: `release.sh --sign adhoc`, `make-dmg.sh` (with the Finder layout), `hdiutil verify`, mounts the DMG, checks `lipo -archs`, and uploads `MagicTouch-X.Y.Z-unsigned.dmg` as an artifact. This is how M6 is accepted until the Apple Developer secrets exist (deviation: the pull-request trigger was added because `workflow_dispatch` only works once the workflow is on `main`).

### `pages.yml`
- Builds the user docs site and publishes it on the `gh-pages` branch, which GitHub Pages serves (deviation: the source is `site/`, not `docs/`, which stays the spec). `scripts/build-docs.py` renders `site/*.md` (getting started, the `mtctl` reference, the FAQ on permissions and conflicts) and a **config reference generated from `Schema/magictouch-config.schema.json`**, copies the schema to `schema/v1.json` (the `$schema` URL configs use, `https://neriat.github.io/magic-touch/schema/v1.json`) and keeps the `appcast.xml` that `release.yml` committed.
- Runs on pushes to `main` that touch the site, the schema or the builder, on `workflow_dispatch`, and from `release.yml` after the appcast changed. Pull requests only build the site and upload it as an artifact.
- Publishing uses the `gh-pages` branch rather than the Pages artifact deployment, so the appcast can live on the same branch (docs/10 §7 step 4). The last step asks the API whether Pages is enabled and warns otherwise; **on a private repository Pages needs a paid plan** (GitHub Pro, Team or Enterprise), and without Pages the appcast and schema URLs return 404.

## 8. Homebrew cask (`Casks/magic-touch.rb`)

The template lives in this repository at `Casks/magic-touch.rb` (with `sha256 :no_check`); `scripts/update-cask.sh X.Y.Z SHA256` fills in `version` and `sha256` and pushes it to the tap repository `neriat/homebrew-tap` as `Casks/magic-touch.rb` (`--print` only prints it). Without `HOMEBREW_TAP_TOKEN`, or when the tap can't be cloned, it prints a notice and exits 0.

```ruby
cask "magic-touch" do
  version "1.0.0"
  sha256 "…"
  url "https://github.com/neriat/magic-touch/releases/download/v#{version}/MagicTouch-#{version}.dmg"
  name "Magic Touch"
  desc "Custom trackpad gestures with zones, finger counts and per-app profiles"
  homepage "https://github.com/neriat/magic-touch"
  livecheck do
    url "https://neriat.github.io/magic-touch/appcast.xml"
    strategy :sparkle
  end
  auto_updates true
  depends_on arch: :arm64
  depends_on macos: ">= :tahoe"
  app "Magic Touch.app"
  uninstall quit: "com.magictouch.app"
  zap trash: ["~/Library/Application Support/MagicTouch", "~/Library/Logs/MagicTouch",
              "~/Library/Preferences/com.magictouch.app.plist", …]
end
```

Install with `brew install --cask neriat/tap/magic-touch`.

## 9. Code style and conventions

- Format with `swift-format` (4-space indent, line width 120). Lint with SwiftLint, using a light rule set.
- No force unwraps or `try!` outside tests and static resources.
- All public types in `MagicTouchKit` have doc comments.
- Use `Logger` instead of `print`. The exception is `mtctl` (`MTCtlCore` and `mtctl`).
- Files are under 400 lines. Each recognizer lives in its own file under `GestureEngine/Recognizers/`.
- SwiftUI stays in the app target. The package has no SwiftUI views, and the app's menu and HUD need no previews. Tests that need touch input without hardware use `FakeTouchSource` with a bundled `.mtrec` fixture.

## 10. One-time setup for real releases

> **Current distribution (decided 2026-10-12): unsigned GitHub releases.** There is no Apple Developer account and none is planned, so notarization, Sparkle updates and the Homebrew cask stay off. Releasing works like this:
> 1. `scripts/bump-version.sh X.Y.Z --changelog`, commit through a PR, merge.
> 2. Push the tag `vX.Y.Z`. `release.yml` builds an ad-hoc signed `MagicTouch-X.Y.Z-unsigned.dmg` and `mtctl-X.Y.Z-arm64.tar.gz` (each with a `shasum -c` style `.sha256`) and creates a **draft** GitHub Release with them. Its notes start with the first-launch steps from `scripts/release-install-notes.md` (Open Anyway / `xattr -dr com.apple.quarantine`, Accessibility re-grant after updates), followed by the CHANGELOG section.
> 3. Check the draft and publish it: `gh release edit vX.Y.Z --draft=false --latest`.
>
> The release step is safe to re-run: it creates the release only if the tag has none, uploads with `--clobber` (three attempts), and then checks that all four assets are attached.
>
> The steps below only matter if a Developer ID is ever added.

Until these exist, `v*` tags produce a draft release with an ad-hoc DMG, and the dry run is the acceptance check.

1. **Developer ID certificate** (Apple Developer Program): create a "Developer ID Application" certificate, export it with its private key as a `.p12`, and add the secrets `DEVELOPER_ID_CERT_P12` (`base64 -i cert.p12`), `DEVELOPER_ID_CERT_PASSWORD` and `KEYCHAIN_PASSWORD` (any random string).
2. **Notary API key** (App Store Connect ▸ Users and Access ▸ Integrations ▸ App Store Connect API, role Developer): `APPSTORE_API_KEY_ID`, `APPSTORE_API_ISSUER_ID`, and `APPSTORE_API_KEY_P8` (the `.p8` file's contents). Locally, `xcrun notarytool store-credentials MT_NOTARY` and `MT_NOTARY_PROFILE=MT_NOTARY`.
3. **Sparkle keys**: `generate_keys` (see §6 step 7); commit the public key as `MT_SPARKLE_PUBLIC_KEY` in `Config/Base.xcconfig` (or set the repository variable `SPARKLE_PUBLIC_KEY`), store the private key as `SPARKLE_ED_PRIVATE_KEY`. Without the public key in a build, that build never updates itself, so ship it from 1.0.0 on.
4. **Homebrew tap**: create the public repository `neriat/homebrew-tap` (with a `Casks/` folder), and a fine-grained token with Contents: read and write on it only, as `HOMEBREW_TAP_TOKEN`.
5. **GitHub Pages**: Settings ▸ Pages ▸ Deploy from a branch ▸ `gh-pages` / root (after the first `pages.yml` run created the branch). On a private repository this needs a paid plan.
6. **Public downloads**: Sparkle, the cask and users download the DMG from the GitHub Release. Release assets of a **private** repository are not downloadable anonymously, so the repository must be public (or the DMG hosted elsewhere and `--download-url-prefix` and the cask `url` changed) before the first real release.
7. Then `scripts/bump-version.sh X.Y.Z --changelog`, commit, and push the tag `vX.Y.Z`.

# Contributing to Magic Touch

Thanks for your interest! The specification in [`docs/`](docs/SPEC.md) is the source of truth.
If a change needs to deviate from it, update the relevant spec document in the same pull request.

## Requirements

- An Apple silicon Mac running macOS 26 or later
- Xcode 26 (Swift 6.2 or later)
- [Homebrew](https://brew.sh)

## Setup

```sh
make bootstrap   # brew bundle: xcodegen, swiftlint, swift-format, create-dmg
make generate    # creates MagicTouch.xcodeproj from project.yml (not committed)
make build       # Debug build
make test        # package unit tests, then the XCUITest smoke tests
make lint        # swift-format lint + swiftlint
make run         # build and open the app
make dump        # stream raw touch frames (mtctl dump)
make dev-cert    # create the local "Magic Touch Dev" signing identity (once)
make grant       # build, then walk through granting the app Accessibility
make mtctl       # build the mtctl CLI (Packages/MagicTouchKit/.build/debug/mtctl)
make e2e         # run scripts/e2e.sh: real gestures → real actions, with effect probes
```

Open `MagicTouch.xcodeproj` in Xcode after `make generate`. Re-run `make generate` whenever
`project.yml` changes or files are added to the app target.

## Signing

macOS ties the Accessibility permission to the code signature. Ad-hoc signatures change on
every build, so the permission is forgotten after each rebuild. The easiest fix needs no Apple
Developer account:

```sh
make dev-cert    # once: a self-signed "Magic Touch Dev" identity in its own keychain
make grant       # build with it, then grant Accessibility (System Settings opens for you)
```

From then on `make build` signs with "Magic Touch Dev" automatically and the grant survives
rebuilds (docs/09 §1.2). `scripts/dev-cert.sh --remove` deletes the identity. Force a signing
mode with `make build SIGN=adhoc|dev|team`.

Alternatively, sign with an Apple Development identity:

```sh
cp Config/Signing.xcconfig.template Config/Signing.xcconfig
# edit Config/Signing.xcconfig and set MT_TEAM_ID to your team ID
```

`Config/Signing.xcconfig` is git-ignored. You can also pass `MT_TEAM_ID=ABCDE12345` to `make`.

To reset a stale Accessibility grant:

```sh
tccutil reset Accessibility com.magictouch.app
```

## Packages

The app's remote packages (Sparkle, KeyboardShortcuts) are pinned in `Config/Package.resolved`,
because the generated Xcode project is not committed. `make generate` copies the file into the
project. After changing a package requirement in `project.yml`, run `make resolve` and commit
the updated `Config/Package.resolved`.

## Code style

- Swift 6 language mode with complete strict concurrency, and **zero warnings**.
- Format with `swift-format` (`make format`); `make lint` must pass.
- Use `os.Logger` (subsystem `com.magictouch.app`), never `print` (except in `mtctl`).
- No force unwraps or `try!` outside tests.
- Public types in `MagicTouchKit` have doc comments.
- User-facing strings go in `App/Resources/Localizable.xcstrings`.
- Keep the module boundaries from [`docs/02-architecture.md`](docs/02-architecture.md):
  only `MTSBridge` touches private API, and `GestureEngine` stays free of AppKit.

## Tests

- Unit tests use Swift Testing (`@Test`, `#expect`). UI smoke tests use XCUITest.
- Every engine behavior needs a `TouchScript` test (see [`docs/11-testing-quality.md`](docs/11-testing-quality.md)).
- Tests that need real trackpad hardware are tagged `.requiresHardware` and skipped in CI.

## Commits and pull requests

- Use [Conventional Commits](https://www.conventionalcommits.org/) (`feat:`, `fix:`, `docs:`, `chore:`…).
- Add a line to `CHANGELOG.md` under **Unreleased** for user-visible changes.
- CI must be green before merging.

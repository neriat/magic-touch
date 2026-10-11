# Instructions for coding agents

You are implementing **Magic Touch**, a macOS 26+ menu-bar app for custom trackpad gestures.

## Source of truth
- The specification lives in `docs/`. Start with `docs/SPEC.md`, then read 01 → 12 in order.
- If you must deviate from the spec, **update the relevant spec doc in the same change** and explain why in the PR.

## How to work
- Build **milestone by milestone** as defined in `docs/12-roadmap.md` (M0 → M8). Do not start a milestone before the previous one meets its acceptance criteria.
- Keep the module boundaries from `docs/02-architecture.md`:
  - Only `MTSBridge` touches private API.
  - `GestureEngine` stays free of AppKit and deterministic.
- Every engine behavior needs a `TouchScript` test (`docs/11-testing-quality.md`).

## Commands
- `make bootstrap` installs the tools.
- `make generate` creates the Xcode project from `project.yml`.
- `make build`, `make test`, `make lint` and `make run` do what their names say.
- `make dump` streams raw touch frames (`mtdump`).

## Conventions
- Swift 6 language mode with strict concurrency, and zero warnings.
- Use Swift Testing (`@Test`) for unit tests and XCUITest for UI smoke tests.
- Use `os.Logger` (subsystem `com.magictouch.app`), never `print`. The exception is `mtdump`.
- Put user-facing strings in `Localizable.xcstrings`.
- Use no force unwraps outside tests.
- Do not add third-party dependencies beyond Sparkle and KeyboardShortcuts without updating `docs/SPEC.md §4`.

## Gotchas
- Accessibility permission is tied to the code signature. Sign debug builds with a stable Apple Development identity. Reset with `tccutil reset Accessibility com.magictouch.app`.
- The event tap callback must stay O(1). No logging or actor hops inside it.
- Real touch input is unavailable in CI. Use fixtures (`.mtrec`) and `TouchScript`.

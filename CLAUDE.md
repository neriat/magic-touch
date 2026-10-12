# Instructions for coding agents

You are implementing **Magic Touch**, a macOS 26+ menu-bar app for custom trackpad gestures.

**Product direction: headless core first.** v1.0 is a menu-bar agent driven by `config.json` and verified with the `mtctl` CLI. The GUI (rule editor, zone tool, onboarding wizard) is Phase 2 and must not be built unless a milestone explicitly asks for it. What matters is that gestures actually run their actions.

## Source of truth
- The specification lives in `docs/`. Start with `docs/SPEC.md`, then read 01 → 13 in order. Doc 07 is mostly Phase 2; read its scope note.
- If you must deviate from the spec, **update the relevant spec doc in the same change** and explain why in the PR.

## How to work
- Build **milestone by milestone** as defined in `docs/12-roadmap.md` (M0 → M6, then optional Phase 2). Do not start a milestone before the previous one meets its acceptance criteria.
- **Core first.** No GUI work unless the milestone says so. If something can only be checked by looking at a window, add a log line or an `mtctl` output for it instead.
- **Prove it works.** From M3 on, every milestone ends with agent-run verification: `mtctl simulate --execute` plus effect probes, collected in `scripts/e2e.sh` (`docs/13-cli-and-verification.md`). Paste its output in the PR. Tests alone are not enough for anything with a real-world effect.
- **Do not use screen-automation or computer-use tools.** They trigger macOS screen-recording permission prompts. Verify through tests, `mtctl`, logs and effect probes.
- Keep the module boundaries from `docs/02-architecture.md`:
  - Only `MTSBridge` touches private API.
  - `GestureEngine` stays free of AppKit and deterministic.
- Every engine behavior needs a `TouchScript` test (`docs/11-testing-quality.md`).

## Commands
- `make bootstrap` installs the tools.
- `make generate` creates the Xcode project from `project.yml`.
- `make build`, `make test`, `make lint` and `make run` do what their names say.
- `make dump` streams raw touch frames (`mtctl dump`).
- `make dev-cert` creates the local signing identity once; `make grant` walks through the app's Accessibility grant.
- `make e2e` runs `scripts/e2e.sh` (local only; needs Accessibility for the terminal).
- From M3: `mtctl validate | simulate | replay | run-action | listen | doctor | watch-events` and `scripts/e2e.sh`.
- From M6: `make install` (Release build into `/Applications`, `mtctl` into `~/.local/bin`; `INSTALL_CONFIG=Debug` for the `--via-app` e2e cases), `make dmg` (unsigned without Developer ID), `make bench` (performance budgets), `make docs` (user docs site). Release setup: `docs/10-build-release.md` §10.

## Conventions
- Swift 6 language mode with strict concurrency, and zero warnings.
- Use Swift Testing (`@Test`) for unit tests and XCUITest for UI smoke tests.
- Use `os.Logger` (subsystem `com.magictouch.app`), never `print`. The exception is the CLI (`mtctl`), which print to stdout.
- Put user-facing strings in `Localizable.xcstrings`.
- Use no force unwraps outside tests.
- Do not add third-party dependencies beyond Sparkle (and KeyboardShortcuts in Phase 2) without updating `docs/SPEC.md §5`.

## Gotchas
- Accessibility permission is tied to the code signature. Ad-hoc builds lose the grant on every rebuild, so sign debug builds with a stable identity (Apple Development, or the local `make dev-cert` certificate; see `docs/09-system-integration.md` §1.2). Reset with `tccutil reset Accessibility com.magictouch.app`.
- Events posted by `mtctl` are attributed to the terminal app that runs it, which needs its own Accessibility grant. `mtctl doctor` checks this.
- The event tap callback must stay O(1). No logging or actor hops inside it.
- Real touch input is unavailable in CI. Use fixtures (`.mtrec`) and `TouchScript`.

# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- **M0 — Scaffold & CI.** XcodeGen project (`project.yml`), the `MagicTouchKit` Swift package
  with placeholder targets for every module, a placeholder `mtdump` CLI, Swift Testing smoke
  tests, an XCUITest smoke test, Makefile, lint configs, and the GitHub Actions CI workflow.
- App shell: a menu-bar extra with "Open Magic Touch…" and "Quit Magic Touch", and a main
  window whose sidebar lists Rules, Zones, Profiles, Playground, Trainer, Settings,
  Permissions and About as placeholders.
- Demo: `make run`, click the hand icon in the menu bar, choose "Open Magic Touch…".

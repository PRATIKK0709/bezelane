# Contributing to Bezelane

Thanks for helping improve Bezelane!

## Development Setup

1. Fork the repository and create a branch from `main`:
   ```bash
   git checkout -b feat/my-change
   ```
2. Open `Bezelane.xcodeproj` in Xcode or build via CLI:
   ```bash
   xcodebuild -project Bezelane.xcodeproj -scheme Bezelane -configuration Debug build
   ```
3. Before opening a pull request, verify a clean Release build succeeds with no compiler warnings:
   ```bash
   xcodebuild -project Bezelane.xcodeproj -scheme Bezelane -configuration Release clean build
   ```

## Code Organization

Keep responsibilities cleanly separated across the module folders inside `Bezelane/`:

- `App/` — App lifecycle, windowing (`NSPanel`), status bar menu, and `AppModel` state.
- `Antigravity/` — Antigravity CLI (`agy`) discovery, usage/login parser, and models.
- `Codex/` — Codex CLI discovery, `app-server` JSON-RPC client, and data/formatting models.
- `System/` — Hardware APIs (`IOKit`, `CoreAudio`, `DisplayServices`, `MediaRemote`) and `NowPlaying` Apple Events.
- `Views/` — SwiftUI views, shared notch geometry/components, and theme tokens.

## Pull Request Guidelines

- Keep PRs focused and well-scoped.
- Use clear, descriptive commit messages (e.g., Conventional Commits: `feat:`, `fix:`, `refactor:`, `docs:`).
- Preserve user privacy and local-only behavior: do not launch external media players automatically, and keep all account homes isolated under `~/.notchcodex`.
- Update `README.md` if you add user-facing options, shortcuts, or permissions.

# Security Policy

## Privacy & Local Storage

- **No telemetry or external servers:** Bezelane communicates only with your locally installed `codex` CLI (`codex app-server`), active local media players via Apple Events, and optional YouTube thumbnail URLs (`https://i.ytimg.com/...`) or account avatar URLs when enabled.
- **Isolated account storage:** Additional Codex accounts added inside Bezelane are stored locally under `~/.notchcodex/accounts/` with `0700` directory permissions. Your existing `~/.codex` login is never signed out or deleted by Bezelane.
- **Optional browser tab checks:** Reading active browser tabs for YouTube metadata is opt-in per browser (`Safari` / `Chrome`) from the menu bar menu and off by default.

## Reporting a Vulnerability

If you discover a security or privacy issue, please do **not** open a public issue with exploit details. Instead, open a private security advisory on GitHub (`Security → Advisories → Report a vulnerability`) or contact the maintainer directly.

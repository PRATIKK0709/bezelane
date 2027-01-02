<p align="center">
  <img src="Packaging/Bezelane.png" width="112" height="112" alt="Bezelane icon" />
</p>

<h1 align="center">Bezelane</h1>

<p align="center">
  Mac controls, OpenAI Codex, and Google Antigravity rate limits, right inside your MacBook notch.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-08090C?style=flat-square&logo=apple" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?style=flat-square&logo=swift" alt="SwiftUI + AppKit" />
  <img src="https://img.shields.io/badge/Arch-Universal%20(arm64%20%2B%20x86__64)-1F3FFF?style=flat-square" alt="Universal binary" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-47C6FF?style=flat-square" alt="MIT License" /></a>
</p>

---

Bezelane is a lightweight native macOS utility (`LSUIElement`, no Dock icon) that turns the area around your MacBook notch into a hover-activated control drawer for media, hardware controls, and multi-provider AI rate limits ([OpenAI Codex CLI](https://github.com/openai/codex) & [Google Antigravity CLI](https://antigravity.google)).

## Features

### Mac Controls
- **Now Playing & Transport** — Play/pause, next/previous track, and live cover artwork for **Spotify** and **Apple Music** (plus optional active **YouTube** tabs in **Safari** or **Google Chrome** enabled from the menu bar icon), with system MediaRemote fallback. The playback row collapses dynamically when nothing is playing.
- **Brightness & Audio** — Direct display brightness slider (`DisplayServices`) and default output volume + mute toggle (`CoreAudio`).
- **Power Status** — Internal battery percentage and charging/adapter status (`IOKit`).

### Codex & Antigravity Rate Limits
- **Notch Wings** — Optional compact mark and tightest remaining rate-limit ring beside the notch (switches with your selected Codex or Antigravity tab, toggleable from the menu bar).
- **Codex Multi-Account Tracking** — Sign in with a browser or device code via `codex app-server`, or import your Mac's existing `~/.codex` session.
- **Antigravity Multi-Account Tracking** — Sign in with your Google account in a browser via `agy login` (stored in isolated `HOME` folders under `~/.notchcodex/agy-accounts`), or import your Mac's existing `agy` session, and inspect live `agy usage --json` limit groups and windows (5-hour & weekly).
- **Limit Rings & Countdown** — Inspect remaining percentages across active rate windows with live reset countdowns and account/group badges.
- **Quick Terminal Commands** — One-click copy of `CODEX_HOME='...' codex` or `HOME='...' AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 agy` for Terminal.

### Notch-Native Windowing
- **Exact Geometry** — Reads `NSScreen.auxiliaryTopLeftArea` and `auxiliaryTopRightArea` so the drawer aligns cleanly around the physical camera notch at any display scaling, and renders a compact menu-bar notch on external displays.
- **Hover & Pin** — Hover the notch to open, move away to close, or pin it open from the drawer or menu bar icon.

---

## Installation

### Download DMG (Recommended)

1. Download **`Bezelane.dmg`** from [GitHub Releases](https://github.com/PRATIKK0709/bezelane/releases).
2. Open the disk image and drag **Bezelane.app** into **Applications**.
3. Launch **Bezelane** from Applications or Spotlight.

> **Note on macOS Gatekeeper:**
> Open-source release binaries are currently not notarized with an Apple Developer ID certificate. If macOS displays an unverified developer notice on first launch:
> 1. Click **Done** / **OK**, open **System Settings → Privacy & Security**, and click **Open Anyway** next to Bezelane; **or**
> 2. Remove the download quarantine attribute in Terminal:
>    ```bash
>    xattr -dr com.apple.quarantine /Applications/Bezelane.app
>    ```

### Permissions

- **Automation (Apple Events):** Requested only when Bezelane reads track metadata or controls running media players (Music, Spotify, and—if toggled on in the menu bar—YouTube tabs in Safari or Chrome). Bezelane never launches players in the background.

### Build from Source

**Requirements:** macOS 14.0+ and Xcode 26+ (`xcodebuild`).

```bash
git clone https://github.com/PRATIKK0709/bezelane.git
cd bezelane
open Bezelane.xcodeproj
```

Or build from the command line:

```bash
xcodebuild -project Bezelane.xcodeproj -scheme Bezelane -configuration Release build
```

To package a DMG locally using the assets in [`Packaging/`](Packaging):

```bash
./Packaging/build-dmg.sh
```

---

## Requirements

- **macOS 14.0 (Sonoma)** or later (`arm64` and `x86_64` Universal binary).
- **Codex CLI** (`npm i -g @openai/codex`) and/or **Antigravity CLI** (`agy`) installed on your Mac if you want to monitor AI rate limits.

---

## Project Structure

```text
Bezelane/
├── App/
│   ├── BezelaneApp.swift        # @main entry point, AppDelegate, NotchPanel, status bar menu
│   └── AppModel.swift           # Observable state, ~/.notchcodex storage, login & refresh logic
├── Antigravity/
│   ├── AntigravityModels.swift  # Antigravity account, group, bucket, and stats models
│   └── AntigravityService.swift # agy CLI locator, isolated browser login, and usage parser
├── Codex/
│   ├── CodexModels.swift        # Account, rate window, profile, and formatting models
│   └── CodexServer.swift        # Codex binary locator, JSON-RPC client, and usage fetcher
├── System/
│   ├── MacControls.swift        # Battery, DisplayServices brightness, CoreAudio, MediaRemote
│   └── NowPlaying.swift         # Spotify, Apple Music, and Safari/Chrome YouTube via Apple Events
├── Views/
│   ├── NotchComponents.swift    # Shared palette, metrics, NotchShape, cached halftone, LimitRing
│   ├── NotchView.swift          # Main notch shell, closed wings, and top switcher bar
│   ├── AntigravityLimitsView.swift # Antigravity quota rings, account/group switchers, and sign-in panel
│   ├── CodexLimitsView.swift    # Account detail, limit rings, switcher, and sign-in panel
│   └── ControlPanel.swift       # Dynamic media artwork/transport, sliders, and battery row
├── Assets.xcassets/
└── Bezelane.entitlements
Packaging/
├── Background.png & @2x.png     # Retina DMG installer backdrop
├── Bezelane.icns & .png         # Volume and app icon assets
├── dmg.py                       # dmgbuild configuration
└── build-dmg.sh                 # Reproducible DMG packaging script
```

---

## Contributing

Contributions are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.

## License

Bezelane is released under the [MIT License](LICENSE).

<div align="center">

<img src="assets/icon_source.png" width="96" alt="BarPilot icon" />

# BarPilot

**A Terminal-styled macOS Touch Bar cockpit with 6 pixel companions, BYOK streaming AI actions, and unified coding-agent status hooks.**

**English** | [简体中文](README.zh-CN.md)

<p>
  <img src="https://img.shields.io/badge/macOS-12%2B-0D1117?style=flat-square&logo=apple&logoColor=white" alt="macOS 12+" />
  <img src="https://img.shields.io/badge/arch-arm64%20%7C%20x86__64-3FB950?style=flat-square" alt="Universal arm64 | x86_64" />
  <img src="https://img.shields.io/badge/Swift-AppKit%20%7C%20SwiftUI-D29922?style=flat-square&logo=swift&logoColor=white" alt="Swift AppKit SwiftUI" />
  <img src="https://img.shields.io/github/v/release/Coldwave96/BarPilot?style=flat-square&color=58A6FF&label=release" alt="GitHub Release" />
  <img src="https://img.shields.io/badge/license-MIT-30363D?style=flat-square" alt="MIT License" />
</p>

<img src="docs/images/hero-touchbar-pets.png" width="100%" alt="BarPilot Touch Bar layout and 6 original pixel pets" />

</div>

---

BarPilot is a personal macOS Touch Bar utility built on top of [Toxblh/MTMR](https://github.com/Toxblh/MTMR) (MIT License) and redesigned around a **Terminal / CLI aesthetic** (`#0D1117` canvas, `#161B22` bordered panels, `#3FB950` phosphor green, `#D29922` amber accents, and crisp monospace typography).

## Features

### 1. Redesigned Touch Bar Layout

- **Left**: Exit Touch Bar (`×`), roaming pixel pet (`pilotPet`), and keyless **Open-Meteo** weather (`weather` — set a city or use automatic 6-hour-cached coarse IP location; **no macOS Location permission required**).
- **Center**: General AI actions (`Translate`, `Polish`, `Explain Code`, `Summarize`) plus per-app `matchAppId` actions (VS Code, iTerm2, Terminal), automatically separated by a thin `1pt × 16pt` hairline divider whenever both groups are visible.
- **Right**: Dynamic **brightness slider** (bulb icon reacts to level), reactive **mute toggle** (`speaker.slash` ↔ `speaker.wave.1~3`), dynamic **volume slider** (1–3 waves), and immediate **lock screen** button (`lock.fill`).

### 2. Six Original 16×16 Pixel Companions (`pilotPet`)

Every companion is drawn procedurally with CoreGraphics using crisp nearest-neighbor scaling (`interpolationQuality = .none`), capped at `≤ 12 FPS`, and drops strictly to **0 FPS** when hidden, locked, or asleep.

| Species | ID | Locomotion | Highlights |
| --- | --- | --- | --- |
| **Aviator Cat** | `aviatorCat` | Upright walk | Classic goggles & leather helmet |
| **Pixel Shiba** | `shiba` | Quadruped trot | 4-legged shiba with red bandana |
| **Little Penguin** | `penguin` | Waddle | Ice-blue scarf & golden beak |
| **Mini Bot** | `miniBot` | Hover / walk | Glowing visor & chest LED |
| **Koi Fish** | `koi` | **Continuous swim** | Kohaku red-white koi with undulating `±1.5pt` wave |
| **Eagle** | `eagle` | **Continuous fly** | Bald eagle with flapping wings & soaring arc |

- **Interactive**: While idle, tap the pet for hearts and haptics, or tap a spot beside it to call it over.
- **Task switcher**: When several tasks are active, the pet shows a count. Swipe left or right over the pet to switch tasks, and tap to open the selected task's app.
- **Celebrations**: Each species has a distinct `done` animation. Finishing a task behind another one briefly lights the border, without hiding the task you're viewing. Cancelling a command doesn't count as a success.
- **Pixel habitat**: The idle backdrop uses recent data from the weather widget, including rain and snow. With no recent forecast, it follows local day and night without making another network request.
- **Accessories**: Petting for the first time unlocks the Heart Pin; completing a reported task unlocks the Flight Star. Choose what to wear under **Pet → Accessories**. No feeding, streaks, or missed-day penalties.
- **Bluetooth audio output**: Enable **Pet → Show Bluetooth Audio Output** to see a headphone icon beside the idle pet when the Mac's default output is a Bluetooth device. No extra permissions or plugins. The icon doesn't indicate playback, battery level, or whether headphones are being worn.

<div align="center">
  <img src="docs/images/preferences-pets.png" width="88%" alt="BarPilot Electronic Pets Preferences" />
</div>

### 3. BYOK AI Actions & Selection-Anchored Terminal Panel (`aiAction`)

- **Multi-provider profiles**: Built-in templates for **OpenAI**, **DeepSeek**, **Ollama (Local)**, and **Custom** OpenAI-compatible endpoints.
- **Keychain-only secrets**: Per-profile API keys are stored exclusively in macOS Keychain (`com.coldwave96.BarPilot.ai`). Opening Preferences performs a metadata-only check (**zero password prompts**). Local endpoints (`localhost` / `127.0.0.1`) work without an API key.
- **Privacy-first input**: Blocks password managers via `SensitiveAppGuard`, reads selected text **read-only via Accessibility** (never simulates `⌘C`), and falls back cleanly to plain-text clipboard content.
- **Smart placement & streaming Markdown**: Defaults to **Below Selected Text** with automatic edge flipping and near-cursor fallback; 6 configurable positions via a 3×2 visual grid. Parses reasoning-model `Thinking…` streams, renders Terminal-styled Markdown, supports **Stop / Retry / `Enter` copy raw Markdown / `Esc` close**, and restores focus to the previous app.

<p align="center">
  <img src="docs/images/preferences-ai.png" width="59%" alt="BarPilot AI Configuration Preferences" />
  <img src="docs/images/ai-floating-panel.png" width="38%" alt="BarPilot AI Terminal Floating Panel" />
</p>

### 4. Multi-Source Status Bus & Unified AI Agent Hooks

BarPilot listens on a local Unix domain socket (`~/Library/Application Support/BarPilot/barpilot.sock`, mode `0600`) for newline-delimited JSON messages. Nothing leaves your Mac. Concurrent tasks are arbitrated cleanly by priority:

`waiting > error > working > done > idle`

- **Built-in `zsh` hook** (`barpilot-zsh.zsh`): Watches terminal commands running longer than 5 seconds and notifies `working` / `done` / `error`.
- **Unified `agent-hook.sh` adapter**: One bundled script handles **Claude Code** (`~/.claude/settings.json`), **OpenAI Codex CLI** (`~/.codex/hooks.json` and `~/.codex/config.toml` `notify`), and **Antigravity** (`~/.gemini/config/hooks.json` or `.agents/hooks.json`) using isolated `source` names — including strict protojson stdout responses for Antigravity even when BarPilot isn't running.
- **One-click sync**: Copying any hook from Preferences or the Menu Bar automatically installs & `chmod +x` the script into `~/Library/Application Support/BarPilot/hooks/`.

<div align="center">
  <img src="docs/images/preferences-hooks.png" width="88%" alt="BarPilot Status Bus and Unified Agent Hooks Preferences" />
</div>

### 5. Streamlined Menu Bar & Live Touch Bar Customizer

Click the goggles icon in the menu bar for fast daily controls:
- **Core actions**: `Preferences…` (`⌘,`), `Customize Touch Bar…` (`⌘K`), `Reload Configuration` (`⌘R`).
- **Quick submenus**: **Pet ▸** (switch all 6 companions with pixel previews + Reset Pet to Idle), **AI Profile ▸** (switch active provider profile live), and **Copy Hook ▸** (`zsh`, Claude Code, Codex, Antigravity, socket test command).
- **Toggles & language**: Launch at login, haptic feedback, hide Control Strip, per-app blacklist, and English / Simplified Chinese switching.

---

## Installation

### Option A: GitHub Releases (Universal)

Download `BarPilot-<version>-universal.dmg` (supports both **Apple Silicon `arm64`** and **Intel `x86_64`**) from the [Releases](https://github.com/Coldwave96/BarPilot/releases) page, drag `BarPilot.app` into `/Applications`, and clear Gatekeeper quarantine once for ad-hoc signed builds:

```bash
xattr -dr com.apple.quarantine /Applications/BarPilot.app
```

### Option B: Build & Install Locally

Prerequisites: **macOS 12+**, **Xcode**, and optionally a self-signed code-signing identity named `LocalDevCert` in your Keychain (keeps Accessibility & Keychain ACLs stable across rebuilds).

```bash
# Release build signed with LocalDevCert, verified, and installed to /Applications/BarPilot.app
./scripts/install.sh

# Debug build & launch for local development
./scripts/dev.sh
```

---

## Quick Start

1. **Grant Accessibility permission** on first launch so BarPilot can read selected text read-only for AI actions.
2. **Configure AI** in **Preferences → `$ ai`**: pick a template profile (OpenAI / DeepSeek / Ollama / Custom), save your API key to Keychain, and click **Test Connection**.
3. **Connect your shell & agents** via **Menu Bar → Copy Hook ▸** or **Preferences → `$ hooks`**:
   - Paste the `zsh` line into `~/.zshrc` and restart your shell.
   - Merge the copied JSON block into `~/.claude/settings.json`, `~/.codex/hooks.json`, or `~/.gemini/config/hooks.json` (`.agents/hooks.json`).
4. **Pick a companion** via **Menu Bar → Pet ▸** (try **Koi Fish** or **Eagle** for continuous swimming/flying!).

---

## Status Bus Protocol

Send one-line JSON objects to `~/Library/Application Support/BarPilot/barpilot.sock`:

```json
{"state":"working","label":"Building","app":"com.microsoft.VSCode","ttl":120,"source":"ci-build"}
```

| Field | Required | Description |
| --- | --- | --- |
| `state` | Yes | `idle`, `working`, `waiting`, `done`, or `error` |
| `label` | No | Short status text displayed next to the pet |
| `app` | No | Bundle identifier activated when tapping the pet |
| `ttl` | No | Expiration in seconds (`done` defaults to `4s`) |
| `source` | No | Independent task key for priority arbitration |

Helper scripts included in `scripts/`:

```bash
# Send a manual status update
./scripts/bp-notify.sh working "Compiling" "com.googlecode.iterm2" 120 my-build

# Wrap any command: reports working while running, then done/error with exit code
./scripts/bp-wrap.sh xcodebuild test
```

---

## Development, Testing & Release

```bash
# Run unit tests (96 tests: pets, AI client, Keychain, StatusBus, layout, localization)
xcodebuild test -project BarPilot.xcodeproj -scheme BarPilot -configuration Debug -arch x86_64 -derivedDataPath .build

# Verify bundled SVG & SF Symbol assets
python3 -I assets/icons/build-assets.py --check
```

Pushing a version tag (e.g. `git tag v0.2.0 && git push origin v0.2.0`) or manually triggering the **Release** workflow runs unit tests and publishes **Universal (`arm64` + `x86_64`)** `BarPilot-<version>-universal.dmg`, `BarPilot-<version>-universal.zip`, and `SHA256SUMS.txt` to GitHub Releases.

---

## Credits & License

MIT License — based on [Toxblh/MTMR](https://github.com/Toxblh/MTMR). See [LICENSE](LICENSE) for full original copyright and license text.

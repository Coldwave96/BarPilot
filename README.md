# BarPilot

Personal macOS Touch Bar customization utility based on [Toxblh/MTMR](https://github.com/Toxblh/MTMR) (MIT License).

## Features

- **Touch Bar Customization**: Visual live-preview editor (**Customize Touch Bar…**, `⌘,`) and JSON preset editing (`~/Library/Application Support/BarPilot/items.json`), including per-app visibility rules via `matchAppId`.
- **Native System Controls & Widgets**: Escape, brightness, keyboard backlight, volume, mute, media controls, Do Not Disturb, Night Shift, Dark Mode, Sidecar, Eject, Battery, Clock, CPU, Network, Dock, Calendar, Bluetooth/AirPods battery, and SF Symbols default icons.
- **Local Status Bus (`StatusBusServer`)**: Listens on `~/Library/Application Support/BarPilot/barpilot.sock` (mode `0600`) for newline-delimited JSON messages (`idle`, `working`, `waiting`, `done`, `error`) with optional `label`, `app`, and `ttl` fields (`done` auto-resets after 4s).
- **Pixel Pilot Cat (`pilotPet`)**: Original 16×16 CoreGraphics pixel aviator cat with per-state animations (capped at ≤ 12 FPS, drops to 0 FPS when hidden, occluded, locked, or asleep), app activation on tap, and a built-in 25-minute Pomodoro timer.

## Local Development

### Prerequisites

- macOS 12+ with Xcode (Intel `x86_64` Touch Bar Mac)
- Local codesigning certificate named `LocalDevCert` in your Keychain

### Build & Run

```bash
./scripts/dev.sh
```

Builds the Debug configuration for `x86_64` into `.build/`, restarts any running `BarPilot` process, and launches `.build/Build/Products/Debug/BarPilot.app`.

### Unit Tests

```bash
xcodebuild test -project BarPilot.xcodeproj -scheme BarPilot -configuration Debug -arch x86_64 -derivedDataPath .build
```

### Status Bus CLI (`scripts/bp-notify.sh`)

```bash
./scripts/bp-notify.sh working "正在处理任务" com.microsoft.VSCode 300
./scripts/bp-notify.sh waiting "等待确认"
./scripts/bp-notify.sh done "构建完成"
./scripts/bp-notify.sh error "编译失败"
./scripts/bp-notify.sh idle

# Or raw JSON:
./scripts/bp-notify.sh '{"state":"working","label":"Building","app":"com.apple.dt.Xcode","ttl":60}'
```

### Icon Assets

Bundled outline SVG icons live in `assets/icons/`. After adding or modifying SVGs or `assets/icons/manifest.json`, regenerate the asset catalog:

```bash
python3 -I assets/icons/build-assets.py
python3 -I assets/icons/build-assets.py --check
```

## License

MIT License. Based on [MTMR](https://github.com/Toxblh/MTMR) — see [LICENSE](LICENSE) for full original copyright and license text.

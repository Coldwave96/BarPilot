#!/bin/bash
# Run the native window regressions from a disposable build with its own entry point.
set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/barpilot-customizer-tests.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

for entry in BarPilot BarPilot.xcodeproj BarPilotTests assets; do
    ditto "$repo_dir/$entry" "$test_dir/$entry"
done
# Each fixture owns its @main and runs in a fresh process.
for fixture in "$repo_dir"/BarPilotTests/*Integration.swift; do
    sed '/^@NSApplicationMain$/d' "$repo_dir/BarPilot/AppDelegate.swift" > "$test_dir/BarPilot/AppDelegate.swift"
    cat "$fixture" >> "$test_dir/BarPilot/AppDelegate.swift"

    cd "$test_dir"
    xcodebuild build -project BarPilot.xcodeproj -scheme BarPilot -configuration Debug -quiet \
        -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath Build \
        DEVELOPMENT_TEAM="" CODE_SIGN_IDENTITY="" PRODUCT_BUNDLE_IDENTIFIER="local.BarPilot.CustomizerTests"
    mkdir -p Presets
    Build/Build/Products/Debug/BarPilot.app/Contents/MacOS/BarPilot "$test_dir/Presets"
done

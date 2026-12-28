#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="$root/.build"
app="$build_dir/Build/Products/Debug/BarPilot.app"

xcodebuild -project "$root/BarPilot.xcodeproj" -scheme BarPilot -configuration Debug -arch x86_64 -derivedDataPath "$build_dir" build
touch "$app" "$app/Contents/Info.plist"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted "$app" >/dev/null 2>&1 || true
pkill -x BarPilot || true
open "$app"

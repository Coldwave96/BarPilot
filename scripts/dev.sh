#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="$root/.build"
app="$build_dir/Build/Products/Debug/BarPilot.app"
arch="${ARCH:-$(uname -m)}"

xcodebuild -project "$root/BarPilot.xcodeproj" -scheme BarPilot -configuration Debug -arch "$arch" -derivedDataPath "$build_dir" build
touch "$app" "$app/Contents/Info.plist"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted "$app" >/dev/null 2>&1 || true
if pkill -x BarPilot 2>/dev/null; then
    for _ in {1..20}; do
        pgrep -x BarPilot >/dev/null 2>&1 || break
        sleep 0.1
    done
fi
open "$app"

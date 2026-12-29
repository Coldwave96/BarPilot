#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="$root/.build"
arch="${ARCH:-$(uname -m)}"
built_app="$build_dir/Build/Products/Release/BarPilot.app"
dest_app="/Applications/BarPilot.app"
staging_app="/Applications/.BarPilot.app.staging.$$"
backup_app="/Applications/.BarPilot.app.backup.$$"

cleanup() {
    rm -rf "$staging_app" 2>/dev/null || true
    if [[ ! -d "$dest_app" && -d "$backup_app" ]]; then
        mv "$backup_app" "$dest_app" 2>/dev/null || true
    fi
}
trap cleanup EXIT

echo "==> Building BarPilot (Release, arch=$arch)..."
xcodebuild \
    -project "$root/BarPilot.xcodeproj" \
    -scheme BarPilot \
    -configuration Release \
    -arch "$arch" \
    -derivedDataPath "$build_dir" \
    build

echo "==> Verifying LocalDevCert signature..."
codesign --verify --deep --strict "$built_app"
sign_info="$(codesign -dvvv "$built_app" 2>&1)"
if ! grep -qx "Authority=LocalDevCert" <<<"$sign_info"; then
    echo "Error: expected Authority=LocalDevCert on $built_app" >&2
    echo "$sign_info" >&2
    exit 1
fi

echo "==> Staging bundle..."
rm -rf "$staging_app" "$backup_app"
ditto "$built_app" "$staging_app"

echo "==> Stopping running BarPilot..."
if pkill -x BarPilot 2>/dev/null; then
    for _ in {1..30}; do
        pgrep -x BarPilot >/dev/null 2>&1 || break
        sleep 0.1
    done
    if pgrep -x BarPilot >/dev/null 2>&1; then
        echo "Error: BarPilot did not stop cleanly" >&2
        exit 1
    fi
fi

echo "==> Installing to $dest_app..."
if [[ -d "$dest_app" ]]; then
    mv "$dest_app" "$backup_app"
fi
mv "$staging_app" "$dest_app"
rm -rf "$backup_app"

touch "$dest_app" "$dest_app/Contents/Info.plist"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted "$dest_app" >/dev/null 2>&1 || true

echo "==> Launching $dest_app..."
open "$dest_app"
echo "Installed BarPilot successfully to $dest_app"

#!/bin/bash
# Build kof98-rust.app for macOS.
#
#   app/macos/build.sh [--install-roms DIR]
#
# Steps: cargo staticlib -> Metal shaders -> metallib -> presenter -> .app bundle (dist/macos).
# The app never contains game data; point it at your own ROM set with KOF98_ROMS, as its first
# argument, or drop the files in ~/Library/Application Support/kof98-rust/roms.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)          # portable-kof98/app/macos
root=$(cd "$here/../.." && pwd)              # portable-kof98
dist="$root/dist/macos"
app="$dist/kof98-rust.app"
name="kof98-rust"

echo "== cargo (release staticlib)"
(cd "$root" && cargo build --release --offline)
lib="$root/target/release/libportable_kof98.a"
[ -f "$lib" ] || { echo "missing $lib"; exit 1; }

echo "== metal shaders"
tmp=$(mktemp -d)
xcrun -sdk macosx metal -c "$root/gpu/filters.metal" -o "$tmp/filters.air"
xcrun -sdk macosx metallib "$tmp/filters.air" -o "$tmp/filters.metallib"

echo "== app bundle"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$here/Info.plist" "$app/Contents/Info.plist"
cp "$tmp/filters.metallib" "$app/Contents/Resources/filters.metallib"

xcrun clang -fobjc-arc -O2 -Wall \
    -framework Cocoa -framework Metal -framework QuartzCore -framework Carbon -framework AVFAudio \
    -framework GameController \
    -I"$root/src" \
    "$here/presenter.m" "$lib" \
    -o "$app/Contents/MacOS/$name"

# Ad-hoc signature so the app launches from anywhere without a developer certificate.
codesign --force --sign - "$app" 2>/dev/null || echo "note: ad-hoc signing skipped"

rm -rf "$tmp"

if [ "${1:-}" = "--install-roms" ] && [ -n "${2:-}" ]; then
    mkdir -p "$HOME/Library/Application Support/kof98-rust/roms"
    cp "$2"/* "$HOME/Library/Application Support/kof98-rust/roms/" 2>/dev/null || true
    echo "copied ROMs from $2"
fi

echo
echo "built: $app"
echo "run:   open \"$app\"   (or: \"$app/Contents/MacOS/$name\" /path/to/roms)"

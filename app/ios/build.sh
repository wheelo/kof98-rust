#!/bin/bash
# Build kof98-rust.app for iOS/iPadOS, without an Xcode project: cargo staticlib + Metal shaders +
# clang for the UIKit shell, then a signature with your team.
#
#   TEAM=<DEVELOPMENT_TEAM> [BUNDLE_ID=org.example.kof98rust] [IDENTITY="Apple Development"] \
#       app/ios/build.sh
#
# The app contains no game data; put your own ROM set in its Documents/roms folder (the app has
# File Sharing enabled) or install it with `xcrun devicectl device copy to`.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
dist="$root/dist/ios"; app="$dist/kof98-rust.app"
team=${TEAM:?set TEAM to your Apple developer team id}
bundle=${BUNDLE_ID:-org.portablekof98.rust}
identity=${IDENTITY:-"Apple Development"}

echo "== cargo (staticlib for iOS)"
(cd "$root" && cargo build --release --offline --target aarch64-apple-ios)
lib="$root/target/aarch64-apple-ios/release/libportable_kof98.a"
[ -f "$lib" ] || { echo "missing $lib — run: rustup target add aarch64-apple-ios"; exit 1; }

echo "== metal shaders"
tmp=$(mktemp -d)
xcrun -sdk iphoneos metal -c "$root/gpu/filters.metal" -o "$tmp/filters.air"
xcrun -sdk iphoneos metallib "$tmp/filters.air" -o "$tmp/filters.metallib"

echo "== app bundle"
rm -rf "$app"; mkdir -p "$app"
cp "$here/Info.plist" "$app/Info.plist"
cp "$tmp/filters.metallib" "$app/filters.metallib"
xcrun plutil -replace CFBundleIdentifier -string "$bundle" "$app/Info.plist"

echo "== compile + link (arm64, iPhoneOS SDK)"
xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=16.0 -fobjc-arc -O2 \
    -framework UIKit -framework Metal -framework QuartzCore -framework Foundation \
    -isysroot "$(xcrun -sdk iphoneos --show-sdk-path)" \
    "$here/main.m" "$lib" -o "$app/kof98-rust"

echo "== sign"
cat > "$tmp/ent.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>application-identifier</key><string>$team.$bundle</string>
  <key>com.apple.developer.team-identifier</key><string>$team</string>
  <key>get-task-allow</key><true/>
</dict></plist>
PLIST
codesign --force --sign "$identity" --entitlements "$tmp/ent.plist" --timestamp=none "$app" 2>/dev/null \
    || echo "note: signing skipped — set IDENTITY to a valid identity, then install on a device"
rm -rf "$tmp"
echo; echo "built: $app"
echo "install: xcrun devicectl device install app --device <UDID> \"$app\""

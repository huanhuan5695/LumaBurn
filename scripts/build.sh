#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
app="$PWD/dist/LumaBurn.app"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res/Samples" .build/AppIcon.iconset
swift build -c release --cache-path "$PWD/.build/swiftcache" --disable-sandbox
cp scripts/Info.plist "$app/Contents/Info.plist"
# Strip the SwiftPM debug map, which contains absolute build-machine paths.
xcrun strip -S -o "$app/Contents/MacOS/LumaBurn" .build/release/LumaBurn
if [[ ! -f "$res/AppIcon.icns" || scripts/Assets.swift -nt "$res/AppIcon.icns" ]]; then
  swiftc -O scripts/Assets.swift -o .build/assets
  .build/assets "$res" .build/AppIcon.iconset
fi
if [[ -n "${LUMABURN_SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$LUMABURN_SIGN_IDENTITY" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"
echo "$app"

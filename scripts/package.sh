#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build.sh
version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" scripts/Info.plist)"
dest="$PWD/dist/release/$version"
base="LumaBurn-$version-macOS-$(uname -m)"
mkdir -p "$dest"
stage="$(mktemp -d "$PWD/.build/package.XXXXXX")"
ditto dist/LumaBurn.app "$stage/LumaBurn.app"
cp docs/V2.md "$stage/使用说明.md"
cp LICENSE "$stage/LICENSE.txt"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -volname "LumaBurn $version" -srcfolder "$stage" -format UDZO "$dest/$base.dmg"
hdiutil verify "$dest/$base.dmg"
ditto -c -k --keepParent --sequesterRsrc dist/LumaBurn.app "$dest/$base.zip"
cd "$dest"
shasum -a 256 "$base.dmg" "$base.zip" > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt

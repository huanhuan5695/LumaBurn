#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
if [[ "$(xcode-select -p)" == "/Library/Developer/CommandLineTools" ]]; then
    developer="$(xcode-select -p)/Library/Developer"
    swift test --disable-sandbox --cache-path "$PWD/.build/swiftcache" \
      -Xswiftc -F -Xswiftc "$developer/Frameworks" -Xlinker -F -Xlinker "$developer/Frameworks" \
      -Xlinker -rpath -Xlinker "$developer/Frameworks" -Xlinker -rpath -Xlinker "$developer/usr/lib"
else
    swift test
fi

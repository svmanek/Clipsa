#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dst="${1:-$PWD/build/ClipShelf.app}"
mkdir -p "$dst/Contents/MacOS" "$dst/Contents/Resources"
cp Info.plist "$dst/Contents/Info.plist"
xcrun swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o "$dst/Contents/MacOS/ClipShelf"
if [ -f Icon.icns ]; then cp Icon.icns "$dst/Contents/Resources/ClipShelf.icns"; fi
codesign --force --sign - --identifier local.clipshelf.mac "$dst"
codesign --verify --strict "$dst"
echo "$dst"

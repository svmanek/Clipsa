#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dst="${1:-$PWD/build/Clipsa.app}"
identity="${CLIPSA_SIGN_IDENTITY:-}"
if [[ -z "$identity" && -e .git ]]; then
  identity="$(git config --local --get clipsa.signingIdentity || true)"
fi
if [[ -z "$identity" ]]; then
  identity="$(security find-identity -v -p codesigning | awk '/"Apple Development: / {print $2}')"
  if [[ -z "$identity" ]]; then
    echo "Нет сертификата Apple Development. В Xcode откройте Settings → Apple Accounts → Manage Certificates." >&2
    exit 1
  elif [[ "$identity" == *$'\n'* ]]; then
    echo "Найдено несколько сертификатов Apple Development. Укажите SHA-1 нужного в CLIPSA_SIGN_IDENTITY." >&2
    exit 1
  fi
fi
# Finish and verify the signature before updating any existing build.
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
bundle="$scratch/Clipsa.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp Info.plist "$bundle/Contents/Info.plist"
xcrun swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o "$bundle/Contents/MacOS/Clipsa"
if [ -f Icon.icns ]; then cp Icon.icns "$bundle/Contents/Resources/Clipsa.icns"; fi
codesign --force --sign "$identity" --identifier local.clipshelf.mac "$bundle"
codesign --verify --strict "$bundle"
ditto "$bundle" "$dst"
codesign --verify --strict "$dst"
echo "$dst"

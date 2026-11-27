#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Library/Developer/CommandLineTools ]; then export DEVELOPER_DIR=/Library/Developer/CommandLineTools; fi
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT
xcrun swift Tools/fixtures.swift "$d/fixtures"
xcrun swiftc -swift-version 5 Sources/History.swift Sources/Transfer.swift Tools/Checks/main.swift -o "$d/check"
"$d/check" "$d/fixtures/01.png"

app="$d/RegressionChecks.app/Contents"
mkdir -p "$app/MacOS"
bundle="local.clipsa.check.$(uuidgen)"
/usr/bin/plutil -create xml1 "$app/Info.plist"
/usr/bin/plutil -insert CFBundleIdentifier -string "$bundle" "$app/Info.plist"
/usr/bin/plutil -insert CFBundleExecutable -string checks "$app/Info.plist"
xcrun swiftc -swift-version 5 Sources/{History,Transfer,Settings,Panel,ClearHistory,HotEdge,Recognition}.swift Tools/RegressionChecks/*.swift -o "$app/MacOS/checks"
for mode in --seed --test-profile --verify; do "$app/MacOS/checks" "$d" "$mode"; done

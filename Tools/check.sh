#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Library/Developer/CommandLineTools ]; then export DEVELOPER_DIR=/Library/Developer/CommandLineTools; fi
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT
xcrun swift Tools/fixtures.swift "$d/fixtures"
xcrun swiftc -swift-version 5 Sources/History.swift Sources/Transfer.swift Tools/Checks/main.swift -o "$d/check"
"$d/check" "$d/fixtures/01.png"

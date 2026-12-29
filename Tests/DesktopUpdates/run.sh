#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 \
    apps/desktop/Sources/Updates/UpdateSession.swift \
    Tests/DesktopUpdates/main.swift \
    -o .build/desktop-updates
.build/desktop-updates

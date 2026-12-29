#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 \
    apps/desktop/Sources/Workspace/Presence/{DocumentViews,PresenceBadge,PresenceAvatarLayout}.swift \
    Tests/DesktopPresence/main.swift -o .build/desktop-presence
.build/desktop-presence

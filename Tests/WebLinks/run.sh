#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 \
    packages/outline-swift/Sources/{InlineRun,OutlineTypes}.swift \
    apps/desktop/Sources/Editor/Formatting/{RecentRowStyles,SelectionFormatBarPlacement}.swift \
    apps/desktop/Sources/Editor/Formatting/WebLinks/{WebLinkDetection,WebLinkTarget}.swift \
    apps/desktop/Tests/Editor/{SelectionFormatPlacementChecks,WebLinkDetectionChecks,WebLinkTargetChecks}.swift \
    Tests/WebLinks/main.swift -o .build/web-links
.build/web-links

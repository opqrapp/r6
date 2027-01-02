#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PATH:$HOME/.blood/bin"
stage=$(mktemp -d "${TMPDIR:-/tmp}/r6-updates.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
for name in UpdateSchedule DevUpdatePreview DevUpdateRestart; do
    xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation -Iapps/desktop/BloodUI/Native \
        "Tests/DesktopUpdates/$name.m" -o "$stage/$name"
    "$stage/$name"
done
for file in packages/outline/*.blood; do
    [[ $file == *_tests.blood ]] || cp "$file" "$stage/"
done
cp apps/desktop/BloodUI/{Core/package,Services/update_*}.blood "$stage/"
ui="$PWD/apps/desktop/BloodUI"
source "$ui/sources.sh"
stage_command_codes "$ui" "$stage"
(cd "$stage"; blood test --release)
(cd "$stage"; blood build outline --release --target macos-arm64 --emit staticlib \
    --emit-header outline.h -o liboutline.a)
xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation -I"$ui/Native" -I"$stage" \
    -DR6_DEV_UPDATE_PREVIEW Tests/DesktopUpdates/DevUpdateSignature.m "$ui/Native/DevUpdateSignature.m" \
    "$stage/liboutline.a" -o "$stage/signature"
"$stage/signature" Tests/DesktopUpdates/Fixtures/desktop-v0.1.2-beta.9.xml "$stage/payload"

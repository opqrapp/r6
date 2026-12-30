#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
./apps/desktop/BloodUI/build.sh --audit
exec ./script/ui-native audit "$@"

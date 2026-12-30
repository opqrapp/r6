#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
# The discontiguous branch case also runs in Editor/branch_tests.blood.
./apps/desktop/BloodUI/build.sh --test
apps/desktop/Tests/EditingAudit/run.sh --replay
./script/ui-native audit --no-motion --replay

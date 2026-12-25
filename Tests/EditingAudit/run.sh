#!/usr/bin/env bash
# Preserve the command used in older regression reports.
exec "$(dirname "$0")/../../apps/desktop/Tests/EditingAudit/run.sh" "$@"

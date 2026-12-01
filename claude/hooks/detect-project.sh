#!/bin/bash
# Claude adapter: same detector, Claude-specific route text.
set -eu
hook_dir="$(cd "$(dirname "$0")" && pwd -P)"
root="$(cd "$hook_dir/../.." && pwd -P)"
export WORKBENCH_ROUTES="${CLAUDE_ROUTES:-$root/claude/CLAUDE.md}"
export WORKBENCH_ROUTE_LABEL=CLAUDE.md
exec "$root/shared/scripts/detect-project.sh" "$@"

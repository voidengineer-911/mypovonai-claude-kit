#!/usr/bin/env bash
# claude-hook: PreCompact
# handoff-precompact.sh - PreCompact hook: `kit handoff precompact --hook`. Never blocks (always exits 0); see bin/kit-handoff.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "$HERE/../bin/kit-handoff" precompact --hook 2>/dev/null || true
exit 0

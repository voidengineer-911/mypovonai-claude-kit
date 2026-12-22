#!/usr/bin/env bash
# neon-audit.py: how a suspend timeout is read (0 = plan default, -1 = never suspends) and the default price. No network.
. "$(dirname "$0")/lib.sh"
out="$(env -u NEON_CU_HOUR_USD -u NEON_INCLUDED_CU_H python3 -B -I - "$ROOT/skills/neon-audit/scripts/neon-audit.py" <<'PY'
import importlib.util
import sys
spec = importlib.util.spec_from_file_location("neon", sys.argv[1])
neon = importlib.util.module_from_spec(spec)
spec.loader.exec_module(neon)
base = dict(elapsed_h=100, cu_h=100, active_h=99, avg_cu=1, min_cu=.25, max_cu=1, branches=["main"], history_h=6, suspend_s=300)
for raw in (-1, 0, 300):
    print(raw, "|", " / ".join(f[2] for f in neon.findings({**base, "suspend_raw": raw})[0]))
print("price", neon.CU_HOUR_USD, "included", neon.INCLUDED_CU_H)
PY
)"
line() { printf '%s\n' "$out" | grep -F -- "$1 |"; }
assert_contains "$(line -1)" "scale to zero is OFF" "-1 is reported as never suspending"
case "$(line -1)" in *pinner*) bad "-1: nothing to look for, the timer is off" ;; *) ok "-1 does not send you looking for a pinner" ;; esac
assert_contains "$(printf '%s\n' "$out" | grep '^0 |')" "DEFAULT 300s" "0 is the plan default, not never"
assert_contains "$(line 300)" "Find the pinner" "a compute that never sleeps in spite of its timer has a pinner"
assert_contains "$out" "price 0.106 included 0.0" "Launch price, no included hours"
finish

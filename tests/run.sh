#!/usr/bin/env bash
# Run every tests/*.test.sh; exit non-zero if any file fails.
set -u
cd "$(dirname "$0")" || exit 1
rc=0
for t in *.test.sh; do
  echo "== $t"
  bash "./$t" || rc=1
done
[ "$rc" -eq 0 ] && echo "ALL TESTS PASSED" || echo "TESTS FAILED"
exit "$rc"

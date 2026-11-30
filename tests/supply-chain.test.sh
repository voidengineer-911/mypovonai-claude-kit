#!/usr/bin/env bash
# Phase 5: fleet-dep-audit, scan-lockfile, check-provenance. Package managers are stubs; OSV is a fixture directory.
. "$(dirname "$0")/lib.sh"
B="$ROOT/bin"
printf '#!/bin/sh\ncat audit.out\n' > "$T/pm"; chmod +x "$T/pm"
export KIT_AUDIT_NPM="$T/pm" KIT_AUDIT_PNPM="$T/pm" KIT_AUDIT_YARN="$T/pm" KIT_AUDIT_BUN="$T/pm"
FD="$B/kit-fleet-dep-audit"
mk() { mkdir -p "$T/fleet/$1"; : > "$T/fleet/$1/$2"; printf '%s' "$3" > "$T/fleet/$1/audit.out"; }
npm_hi='{"vulnerabilities":{"leftpad":{"severity":"high","isDirect":false,"fixAvailable":true,"via":[{"url":"https://github.com/advisories/GHSA-aaaa-bbbb-cccc","source":1}]}}}'
echo "fleet-dep-audit"
rm -rf "$T/fleet"
mk p1 package-lock.json "$npm_hi"
mk p2 pnpm-lock.yaml '{"advisories":{}}'
mk p3 yarn.lock '{"type":"auditAdvisory","data":{"advisory":{"module_name":"leftpad","severity":"high","url":"https://github.com/advisories/GHSA-aaaa-bbbb-cccc"}}}
{"type":"auditSummary","data":{}}'
mk p4 bun.lock '{"lodash":[{"id":1,"url":"https://github.com/advisories/GHSA-dddd-eeee-ffff","severity":"critical"}]}'
out="$(bash "$FD" --dirs "$T/fleet" 2>&1)"; rc=$?
assert_eq 1 "$rc" "findings -> exit 1"
assert_contains "$out" "p1/package-lock.json (npm)" "npm lockfile reported"
assert_contains "$out" "p3/yarn.lock (yarn)" "yarn (ndjson) lockfile reported"
assert_contains "$out" "p4/bun.lock (bun)" "bun lockfile reported"
case "$out" in *"p2/pnpm-lock.yaml"*) bad "a clean pnpm lockfile was reported" ;; *) ok "a clean pnpm lockfile is silent" ;; esac
assert_contains "$out" "FLEET-WIDE" "the same advisory in two lockfiles is flagged fleet-wide"
assert_contains "$out" "GHSA-aaaa-bbbb-cccc affects 2" "and counted"
assert_contains "$(bash "$FD" --dirs "$T/fleet" --level critical 2>&1)" "p4/bun.lock" "--level critical keeps the critical one"
case "$(bash "$FD" --dirs "$T/fleet" --level critical 2>&1)" in *"p1/package-lock.json"*) bad "--level critical still shows a high" ;; *) ok "--level critical drops the high ones" ;; esac
mk p1 package-lock.json '{"vulnerabilities":{"x":{"severity":"weird","via":[]}}}'
assert_contains "$(bash "$FD" --dirs "$T/fleet/p1" 2>&1)" "unknown:1" "an unrecognised severity counts as a hit (unknown is never zero)"
mk p1 package-lock.json '{"vulnerabilities":{}}'
assert_eq 0 "$(bash "$FD" --dirs "$T/fleet/p1" >/dev/null 2>&1; echo $?)" "a clean project -> exit 0"
mk p1 package-lock.json 'npm ERR! network'
assert_eq 2 "$(bash "$FD" --dirs "$T/fleet/p1" >/dev/null 2>&1; echo $?)" "every audit failing is a failed sweep (exit 2), not clean"
mkdir -p "$T/nolock"
assert_eq 2 "$(bash "$FD" --dirs "$T/nolock" >/dev/null 2>&1; echo $?)" "no lockfiles found is exit 2, not clean"
assert_eq 64 "$(bash "$FD" >/dev/null 2>&1; echo $?)" "--dirs is required"
assert_eq 64 "$(bash "$FD" --dirs "$T/fleet" --level bogus >/dev/null 2>&1; echo $?)" "a bad --level is a usage error"
mk p1 package-lock.json "$npm_hi"; rm -f "$T/ran"; printf '#!/bin/sh\ntouch "%s/ran"\ncat audit.out\n' "$T" > "$T/pm2"; chmod +x "$T/pm2"
out="$(KIT_AUDIT_NPM="$T/pm2" bash "$FD" --dirs "$T/fleet/p1" --dry-run)"
assert_contains "$out" "would audit 1 lockfile" "--dry-run lists the lockfiles"
assert_no_file "$T/ran" "--dry-run runs no audit command"
echo "  fix paths via OSV (fixtures)"
mkdir -p "$T/osv"
printf '{"affected":[{"package":{"name":"leftpad"},"ranges":[{"events":[{"introduced":"0"},{"fixed":"1.3.1"},{"fixed":"1.2.5"}]}]}]}' > "$T/osv/GHSA-aaaa-bbbb-cccc.json"
out="$(KIT_OSV_FIXTURE_DIR="$T/osv" bash "$FD" --dirs "$T/fleet/p1" --fix-paths 2>&1)"
assert_contains "$out" '"kind": "override"' "a transitive dependency gets an overrides patch"
assert_contains "$out" '">=1.2.5"' "the lowest patched version is chosen"
mk p1 package-lock.json '{"vulnerabilities":{"leftpad":{"severity":"high","isDirect":true,"via":[{"url":"https://github.com/advisories/GHSA-aaaa-bbbb-cccc"}]}}}'
assert_contains "$(KIT_OSV_FIXTURE_DIR="$T/osv" bash "$FD" --dirs "$T/fleet/p1" --fix-paths 2>&1)" '"kind": "direct-bump"' "a direct dependency gets a version bump"
mk p1 package-lock.json '{"vulnerabilities":{"leftpad":{"severity":"high","isDirect":true,"fixAvailable":{"name":"leftpad","isSemVerMajor":true},"via":[{"url":"https://github.com/advisories/GHSA-aaaa-bbbb-cccc"}]}}}'
assert_contains "$(KIT_OSV_FIXTURE_DIR="$T/osv" bash "$FD" --dirs "$T/fleet/p1" --fix-paths 2>&1)" '"kind": "needs-human"' "a semver-major fix needs a human"
mk p1 package-lock.json "$npm_hi"; mkdir -p "$T/osv-empty"
out="$(KIT_OSV_FIXTURE_DIR="$T/osv-empty" bash "$FD" --dirs "$T/fleet/p1" --fix-paths 2>&1)"
assert_contains "$out" '"kind": "needs-human"' "an OSV lookup that fails degrades to needs-human, never a guess or a crash"
assert_contains "$out" "osv lookup failed" "and says why"

echo "hostile lockfile path (no script injection through sed/awk)"
HP="$T/fleet2/x#e touch $T/pwned#"; mkdir -p "$HP"; : > "$HP/package-lock.json"; printf '%s' "$npm_hi" > "$HP/audit.out"
out="$(KIT_OSV_FIXTURE_DIR="$T/osv" bash "$FD" --dirs "$T/fleet2" --fix-paths 2>&1)"
assert_no_file "$T/pwned" "a path with #e and a command in it executed nothing"
assert_contains "$out" 'x#e touch' "the hostile path is printed as plain text"
assert_contains "$out" '"kind": "override"' "and the audit still worked"
HP2="$T/fleet3/a'b"'\$(touch '"$T"'/pwned2)'; mkdir -p "$HP2"; : > "$HP2/package-lock.json"; printf '%s' "$npm_hi" > "$HP2/audit.out"
bash "$FD" --dirs "$T/fleet3" --fix-paths >/dev/null 2>&1
assert_no_file "$T/pwned2" "quotes, backslashes and \$(...) in a path executed nothing"

echo "scan-lockfile"
SL="$B/kit-scan-lockfile"
R="$(make_repo lockrepo)"
echo '{"v":1}' > "$R/package-lock.json"; git -C "$R" add package-lock.json; git -C "$R" commit -q -m lock; git -C "$R" push -q origin main
git clone -q "$T/origin/lockrepo.git" "$T/stale" 2>/dev/null
echo '{"v":2}' > "$R/package-lock.json"; git -C "$R" commit -q -am lock2; git -C "$R" push -q origin main
out="$(bash "$SL" "$T/stale" "$T/out.lock")"
assert_contains "$out" "ref=origin/main behind=1" "a stale checkout is detected (1 behind)"
assert_eq '{"v":2}' "$(cat "$T/out.lock")" "the lockfile of origin's default branch is written, not the stale local one"
echo '{"v":9}' > "$T/stale/package-lock.json"
assert_contains "$(bash "$SL" "$T/stale" "$T/out.lock")" "dirty=1" "an uncommitted lockfile edit is reported"
assert_eq '{"v":2}' "$(cat "$T/out.lock")" "and is not what gets scanned"
mkdir -p "$T/plain"; echo '{"v":5}' > "$T/plain/package-lock.json"
assert_contains "$(bash "$SL" "$T/plain" "$T/out2.lock")" "ref=worktree" "not a git repo: degrades to the worktree file and says so"
assert_exit 1 "no lockfile anywhere is exit 1" bash "$SL" "$T/nolock" "$T/out3.lock"
assert_exit 64 "a path in --file is refused" bash "$SL" "$T/plain" "$T/o" --file ../x
echo 'lockfile' > "$T/plain/yarn.lock"
assert_eq lockfile "$(bash "$SL" "$T/plain" "$T/o4" --file yarn.lock >/dev/null; cat "$T/o4")" "--file selects another lockfile"

echo "check-provenance"
CP="$B/kit-check-provenance"
V="$(make_repo vend)"
assert_exit 2 "a missing provenance file is exit 2" bash "$CP" --repo "$V"
assert_exit 0 "--init writes the template" bash "$CP" --init --repo "$V"
assert_exit 64 "--init never overwrites" bash "$CP" --init --repo "$V"
assert_exit 1 "the untouched template fails (all-zero placeholder commit)" bash "$CP" --repo "$V"
good='| vendor/lib | github.com/example/lib | src/ | MIT | none | 0123456789abcdef0123456789abcdef01234567 |'
write_prov() { printf '# P\n\n## Manifest\n\n| Directory | Upstream repo | Upstream path | License | Local changes | Upstream commit |\n|---|---|---|---|---|---|\n%s\n\n## Scrub list\n\n| Class | Patterns |\n|---|---|\n%s\n' "$1" "$2" > "$V/VENDOR-PROVENANCE.md"; }
write_prov "$good" '| id | `internal-codename` |'
assert_exit 0 "a real commit and a clean tree pass" bash "$CP" --repo "$V"
mkdir -p "$V/vendor"; echo "see internal-codename for details" > "$V/vendor/a.txt"; git -C "$V" add vendor/a.txt
assert_exit 1 "a scrub-list pattern in a tracked file fails" bash "$CP" --repo "$V"
assert_exit 0 "--scope limits the scan to the other side of the boundary" bash "$CP" --repo "$V" --scope other
git -C "$V" rm -q -f vendor/a.txt
write_prov '| vendor/lib | github.com/example/lib | src/ | MIT | none | v1.2.3 |' '| id | `internal-codename` |'
assert_exit 1 "a tag is not provenance" bash "$CP" --repo "$V"
write_prov "$good" '| id | |'
assert_exit 1 "an empty scrub list is a finding, never a pass" bash "$CP" --repo "$V"
write_prov '' '| id | `x-y-z` |'
assert_exit 1 "an empty manifest is a finding, never a pass" bash "$CP" --repo "$V"
finish

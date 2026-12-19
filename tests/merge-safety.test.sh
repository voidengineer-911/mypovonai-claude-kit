#!/usr/bin/env bash
# Phase 2: merge-gate, pin-actions, dead-gate-detect, host-lock. gh is a stub on PATH; nothing touches a network.
. "$(dirname "$0")/lib.sh"
GH="$T/gh"; make_gh_stub "$GH"; export PATH="$GH/bin:$PATH"
KG="$ROOT/bin/kit-merge-gate"
SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
WF="$T/wf"; mkdir -p "$WF"
printf 'name: ci\non:\n  pull_request:\njobs:\n  test:\n    name: test\n    runs-on: ubuntu-latest\n    steps: []\n  maybe:\n    name: maybe\n    if: github.event.label.name == %s\n    runs-on: ubuntu-latest\n    steps: []\n' "'x'" > "$WF/ci.yml"
prjson() { # <head> <mergeable> <checks-json>
  printf '{"headRefOid":"%s","mergeable":"%s","statusCheckRollup":%s}' "$1" "$2" "$3"; }
ok_check='{"name":"test","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-01-01T00:00:00Z"}'
gh_handler "$GH" repo-view 'echo o/r'
set_pr() { printf '%s' "$1" > "$GH/pr.json"; }
gh_handler "$GH" pr-view 'cat "'"$GH"'/pr.json"'
gh_handler "$GH" pr-merge 'echo "$@" >> "'"$GH"'/merge.log"'
gate() { MERGE_GATE_MAX_TICKS=3 bash "$KG" 7 "$SHA" --repo o/r --workflows "$WF" --polls 2 --interval 0 "$@"; }

echo "merge-gate: required checks are derived from the workflows"
assert_eq '["test"]' "$(python3 -I "$ROOT/lib/merge_gate.py" required "$WF")" "an always-run PR job is required, a conditional one is not"

echo "merge-gate: green merges, pinned to the reviewed commit"
set_pr "$(prjson $SHA MERGEABLE "[$ok_check]")"
assert_exit 0 "green on 2 polls merges" gate
assert_contains "$(cat "$GH/merge.log")" "--match-head-commit $SHA" "the merge is pinned to the head sha"
rm -f "$GH/merge.log"

echo "merge-gate: zero checks is never green"
set_pr "$(prjson $SHA MERGEABLE '[]')"
assert_exit 2 "no checks -> gave up, exit 2" gate
assert_no_file "$GH/merge.log" "nothing was merged"

echo "merge-gate: refusals"
set_pr "$(prjson bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb MERGEABLE "[$ok_check]")"
assert_exit 1 "head moved -> refused" gate
set_pr "$(prjson $SHA MERGEABLE '[{"name":"test","status":"COMPLETED","conclusion":"FAILURE","startedAt":"2026-01-01T00:00:00Z"}]')"
assert_exit 1 "a failing check -> refused" gate
set_pr "$(prjson $SHA CONFLICTING "[$ok_check]")"
assert_exit 1 "a conflict -> refused at once" gate
set_pr "$(prjson $SHA MERGEABLE '[{"name":"test","status":"COMPLETED","conclusion":"CANCELLED","startedAt":"2026-01-01T00:00:00Z"}]')"
assert_exit 1 "a cancelled check -> refused" gate
set_pr "$(prjson $SHA MERGEABLE '[{"name":"other","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-01-01T00:00:00Z"}]')"
assert_exit 2 "required check missing (only another check is green) -> waits, never merges" gate
set_pr "$(prjson $SHA MERGEABLE '[{"name":"test","status":"IN_PROGRESS","startedAt":"2026-01-01T00:00:00Z"}]')"
assert_exit 2 "a pending check -> waits, never merges" gate
assert_no_file "$GH/merge.log" "none of the refusals merged"

echo "merge-gate: the latest run of a check name decides"
set_pr "$(prjson $SHA MERGEABLE '[{"name":"test","status":"COMPLETED","conclusion":"CANCELLED","startedAt":"2026-01-01T00:00:00Z"},{"name":"test","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-01-01T00:05:00Z"}]')"
assert_exit 0 "a cancelled run superseded by a green re-run passes" gate

echo "merge-gate: dry run, usage, fail-closed workflows"
rm -f "$GH/merge.log"; set_pr "$(prjson $SHA MERGEABLE "[$ok_check]")"
assert_exit 0 "--dry-run exits 0" gate --dry-run
assert_no_file "$GH/merge.log" "--dry-run merges nothing"
assert_exit 64 "a short sha is a usage error" bash "$KG" 7 abc --repo o/r --workflows "$WF"
assert_exit 64 "a non-numeric PR is a usage error" bash "$KG" x "$SHA" --repo o/r --workflows "$WF"
assert_exit 64 "an unknown option is a usage error" bash "$KG" 7 "$SHA" --bogus
assert_exit 2 "a missing workflows dir refuses" bash "$KG" 7 "$SHA" --repo o/r --workflows "$T/nope"
mkdir -p "$T/wf2"; printf 'name: push-only\non:\n  push:\njobs:\n  a:\n    name: a\n    runs-on: x\n    steps: []\n' > "$T/wf2/p.yml"
assert_exit 2 "a repo with no PR workflow has no required list -> refuses" bash "$KG" 7 "$SHA" --repo o/r --workflows "$T/wf2"
mkdir -p "$T/wf3"; printf 'name: f\non:\n  pull_request:\n    paths:\n      - "src/**"\njobs:\n  a:\n    name: a\n    runs-on: x\n    steps: []\n' > "$T/wf3/p.yml"
assert_eq '[]' "$(python3 -I "$ROOT/lib/merge_gate.py" required "$T/wf3")" "a path-filtered PR workflow is never required"

echo "pin-actions"
PA="$ROOT/bin/kit-pin-actions"
R="$T/pinrepo"; mkdir -p "$R/.github/workflows"
printf 'name: x\njobs:\n  a:\n    steps:\n      - uses: actions/checkout@v4\n      - uses: ./local-action\n      - uses: docker://alpine:3\n' > "$R/.github/workflows/x.yml"
before="$(cat "$R/.github/workflows/x.yml")"
assert_exit 1 "--check flags a mutable tag" bash "$PA" --check --repo "$R"
assert_eq "$before" "$(cat "$R/.github/workflows/x.yml")" "--check rewrites nothing"
assert_exit 1 "--check is the default" bash "$PA" --repo "$R"
assert_exit 2 "--fix with an unresolvable ref exits 2 (never 'ok')" bash "$PA" --fix --repo "$R"
assert_eq "$before" "$(cat "$R/.github/workflows/x.yml")" "an unresolved ref leaves the file unchanged"
FULL=0123456789abcdef0123456789abcdef01234567
gh_handler "$GH" api "echo $FULL"
assert_exit 0 "--fix pins with the resolved sha" bash "$PA" --fix --repo "$R"
assert_contains "$(cat "$R/.github/workflows/x.yml")" "actions/checkout@$FULL # v4" "the tag is kept as a trailing comment"
assert_contains "$(cat "$R/.github/workflows/x.yml")" "uses: ./local-action" "local actions are untouched"
assert_exit 0 "--check passes once pinned" bash "$PA" --check --repo "$R"
mkdir -p "$T/pin2/.github/workflows" "$T/pin2/tpl/.github/workflows"
printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@v4\n' > "$T/pin2/tpl/.github/workflows/t.yml"
printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@%s\n' "$FULL" > "$T/pin2/.github/workflows/ok.yml"
assert_exit 0 "a nested template is not scanned by default" bash "$PA" --repo "$T/pin2"
assert_exit 1 "--include-nested reaches it" bash "$PA" --include-nested --repo "$T/pin2"
echo "tpl/*" > "$T/pin2/.pin-actions-ignore"
assert_exit 0 ".pin-actions-ignore skips a listed fixture" bash "$PA" --include-nested --repo "$T/pin2"
assert_exit 0 "no workflows dir is not an error (it says so)" bash "$PA" --repo "$T"

echo "dead-gate-detect"
DG="$ROOT/bin/kit-dead-gate-detect"
D="$T/dg"; mkdir -p "$D/hooks" "$D/.github/workflows"
printf '#!/usr/bin/env bash\n# claude-hook: PreToolUse\ncommand -v no-such-tool-xyz >/dev/null || exit 0\nexit 0\n' > "$D/hooks/bad.sh"
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash x/other.sh"}]}]}}' > "$D/settings.json"
printf 'jobs:\n  t:\n    steps:\n      - name: unit tests\n        run: npm test || true\n      - name: lint\n        continue-on-error: true\n        run: npm run lint\n' > "$D/.github/workflows/ci.yml"
out="$(bash "$DG" --dir "$D" --settings "$D/settings.json" 2>&1)"; rc=$?
assert_eq 1 "$rc" "findings -> exit 1"
assert_contains "$out" "guard-missing-tool" "a guard on a missing tool is found"
assert_contains "$out" "unwired-hook" "a declared but unregistered hook is found"
assert_contains "$out" "never-blocks" "a PreToolUse hook without exit 2 is found"
assert_contains "$out" "never-fails-ci" "a swallowed CI gate is found"
mkdir -p "$T/dg3"; printf '#!/usr/bin/env bash\ncommand -v no-such-tool-xyz >/dev/null || exit 0\n' > "$T/dg3/g.sh"
assert_exit 1 "a lone missing-tool guard is a finding" bash "$DG" --dir "$T/dg3" --settings "$D/settings.json"
assert_exit 0 "--ignore silences a tool that may be absent" bash "$DG" --dir "$T/dg3" --settings "$D/settings.json" --ignore "no-such-tool-xyz"
D2="$T/dg2"; mkdir -p "$D2/hooks"
printf '#!/usr/bin/env bash\n# claude-hook: PreToolUse\n[ -n "$X" ] && exit 2\nexit 0\n' > "$D2/hooks/good.sh"
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash \\"${P}/hooks/good.sh\\""}]}]}}' > "$D2/h.json"
assert_exit 0 "a wired hook that can deny is clean" bash "$DG" --dir "$D2" --settings "$D2/h.json"
mkdir -p "$T/empty"
assert_exit 2 "scanning nothing is exit 2, never a pass" bash "$DG" --dir "$T/empty"

echo "host-lock"
HL="$ROOT/bin/kit-host-lock"; export KIT_HOST_LOCK_DIR="$T/lk/heavy.lock"
assert_eq 0 "$(bash "$HL" true >/dev/null 2>&1; echo $?)" "runs a command"
assert_eq 5 "$(bash "$HL" sh -c 'exit 5' >/dev/null 2>&1; echo $?)" "returns the command's exit status"
assert_no_file "$KIT_HOST_LOCK_DIR" "the lock is released afterwards"
assert_eq 64 "$(bash "$HL" >/dev/null 2>&1; echo $?)" "no command is a usage error"
assert_eq nested-ok "$(bash "$HL" bash "$HL" echo nested-ok 2>&1)" "a nested host-lock does not wait on its parent"
# a live holder blocks a second runner (which times out with 75 instead of skipping or running unlocked)
bash "$HL" sleep 4 >/dev/null 2>&1 & holder=$!
sleep 1
rc=0; KIT_HOST_LOCK_MAX_WAIT_S=1 bash "$HL" echo ran >"$T/second.out" 2>&1 || rc=$?
assert_eq 75 "$rc" "a second runner times out with 75 while the lock is held"
case "$(cat "$T/second.out")" in *"ran"*) case "$(cat "$T/second.out")" in *"queues"*) ok "it announced that it queues, and never ran unlocked" ;; *) bad "ran unlocked" ;; esac ;; *) ok "it never ran unlocked" ;; esac
wait "$holder" 2>/dev/null
# a dead owner never wedges the queue
mkdir -p "$KIT_HOST_LOCK_DIR"; echo 999999 > "$KIT_HOST_LOCK_DIR/pid"
assert_eq reclaimed "$(bash "$HL" echo reclaimed 2>&1)" "a lock whose owner is dead is reclaimed"
finish

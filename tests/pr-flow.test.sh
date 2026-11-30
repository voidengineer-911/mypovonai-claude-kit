#!/usr/bin/env bash
# Phase 3: changelog-assemble, relabel-after-review, safe-to-admin-merge, gate-guard, merge-train, drain. gh is a stub.
. "$(dirname "$0")/lib.sh"
GH="$T/gh"; make_gh_stub "$GH"; export PATH="$GH/bin:$PATH"
B="$ROOT/bin"
ncalls() { grep -c -- "$1" "$GH/calls.log" 2>/dev/null || true; }
reset_calls() { : > "$GH/calls.log"; }

echo "changelog-assemble"
CA="$B/kit-changelog-assemble"; CR="$T/cl"; mkdir -p "$CR/changelog.d"
printf '# Changelog\n\n## Unreleased\n\n## v0.1.0\n- first\n' > "$CR/CHANGELOG.md"
printf -- '- added a thing\n' > "$CR/changelog.d/a-thing.md"; printf -- '- fixed a bug\n' > "$CR/changelog.d/fix.md"; echo "ignored" > "$CR/changelog.d/README.md"
export KIT_CHANGELOG_ROOT="$CR"
assert_eq "$(printf -- '- added a thing\n- fixed a bug')" "$(bash "$CA")" "assembles the fragments (README ignored)"
assert_exit 0 "--check passes with an empty Unreleased" bash "$CA" --check
printf '# Changelog\n\n## Unreleased\n- hand written\n\n## v0.1.0\n- first\n' > "$CR/CHANGELOG.md.hand"
cp "$CR/CHANGELOG.md" "$CR/CHANGELOG.md.good"; cp "$CR/CHANGELOG.md.hand" "$CR/CHANGELOG.md"
assert_exit 1 "--check fails on a hand-written bullet in Unreleased" bash "$CA" --check
cp "$CR/CHANGELOG.md.good" "$CR/CHANGELOG.md"
printf -- '- one\n- two\n' > "$CR/changelog.d/bad.md"
assert_exit 1 "a two-line fragment is invalid" bash "$CA" --check
printf 'no dash\n' > "$CR/changelog.d/bad.md"
assert_exit 1 "a fragment not starting with '- ' is invalid" bash "$CA" --check
rm "$CR/changelog.d/bad.md"
assert_exit 64 "a malformed version is a usage error" bash "$CA" --release 1.2
assert_exit 0 "--release folds the fragments" bash "$CA" --release v0.2.0
assert_contains "$(cat "$CR/CHANGELOG.md")" "## v0.2.0" "a version section was written"
assert_contains "$(cat "$CR/CHANGELOG.md")" "- fixed a bug" "the fragment text is in it"
assert_no_file "$CR/changelog.d/fix.md" "released fragments are deleted"
assert_exit 1 "releasing with no fragments fails" bash "$CA" --release v0.3.0
printf -- '- again\n' > "$CR/changelog.d/x.md"
assert_exit 1 "releasing an existing version fails" bash "$CA" --release v0.2.0
unset KIT_CHANGELOG_ROOT

echo "relabel-after-review"
RR="$B/kit-relabel-after-review"; export RELABEL_GAP=0
H1=1111111111111111111111111111111111111111
gh_handler "$GH" pr-view "echo $H1"
gh_handler "$GH" pr-edit 'exit 0'
setruns() { printf '%s' "$1" > "$GH/runs.json"; }
gh_handler "$GH" run-list 'cat "'"$GH"'/runs.json"'
rl() { bash "$RR" --repo o/r --interval 0 --max-polls 2 "$@"; }
setruns "[{\"status\":\"completed\",\"conclusion\":\"success\",\"headSha\":\"$H1\"}]"; reset_calls
assert_exit 0 "a clean review relabels" rl 5
assert_eq 1 "$(ncalls 'pr edit 5 -R o/r --remove-label')" "the label is removed first"
assert_eq 1 "$(ncalls 'pr edit 5 -R o/r --add-label ai-review-passed')" "then added (re-fires the labeled event)"
setruns "[{\"status\":\"completed\",\"conclusion\":\"failure\",\"headSha\":\"$H1\"}]"; reset_calls
assert_exit 1 "a COMPLETED but FAILED review is not a pass" rl 5
assert_eq 0 "$(ncalls 'add-label')" "nothing was relabelled"
setruns "[{\"status\":\"completed\",\"conclusion\":\"success\",\"headSha\":\"$H1\"},{\"status\":\"completed\",\"conclusion\":\"cancelled\",\"headSha\":\"$H1\"}]"
assert_exit 1 "any cancelled run on the head blocks it" rl 5
setruns "[{\"status\":\"in_progress\",\"conclusion\":\"\",\"headSha\":\"$H1\"}]"
assert_exit 1 "a review that never finishes in time is not relabelled" rl 5
setruns "[{\"status\":\"completed\",\"conclusion\":\"success\",\"headSha\":\"2222222222222222222222222222222222222222\"}]"
assert_exit 1 "a green review of ANOTHER head is not evidence" rl 5
setruns "[{\"status\":\"completed\",\"conclusion\":\"success\",\"headSha\":\"$H1\"}]"; reset_calls
assert_exit 0 "--dry-run exits 0" rl --dry-run 5
assert_eq 0 "$(ncalls 'pr edit')" "--dry-run edits nothing"
assert_exit 2 "no --repo is a usage error" bash "$RR" 5
assert_exit 2 "a non-numeric PR is a usage error" rl abc
assert_exit 2 "two PR numbers are a usage error" rl 5 6
# head moves while waiting: first view H1, later views H2
printf '#!/usr/bin/env bash\nn=$(cat "%s/n" 2>/dev/null || echo 0); echo $((n+1)) > "%s/n"\nif [ "$n" -lt 1 ]; then echo %s; else echo 3333333333333333333333333333333333333333; fi\n' "$GH" "$GH" "$H1" > "$GH/handlers/pr-view"
rm -f "$GH/n"; reset_calls
assert_exit 1 "a head that moved while waiting is not relabelled" rl 5
gh_handler "$GH" pr-view "echo $H1"

echo "safe-to-admin-merge"
SM="$B/kit-safe-to-admin-merge"
printf '#!/usr/bin/env bash\ncase "$*" in *headRefName*) echo feat ;; *baseRefName*) echo main ;; *statusCheckRollup*) cat "%s/passed.txt" ;; esac\n' "$GH" > "$GH/handlers/pr-view"; chmod +x "$GH/handlers/pr-view"
gh_handler "$GH" run-list 'cat "'"$GH"'/fails.txt"'
gh_handler "$GH" api 'if [ -f "'"$GH"'/required.txt" ]; then cat "'"$GH"'/required.txt"; else echo "{\"message\":\"Not Found\"}"; exit 1; fi'
: > "$GH/passed.txt"; : > "$GH/fails.txt"; rm -f "$GH/required.txt"
assert_exit 0 "no failures on an unprotected branch -> 0" bash "$SM" o/r 4
printf 'lint\n' > "$GH/fails.txt"
assert_exit 2 "only a non-security check failing -> 2 (human OK needed)" bash "$SM" o/r 4
printf 'lint\nGitleaks scan\n' > "$GH/fails.txt"
assert_exit 1 "a failing security check -> 1 (refuse)" bash "$SM" o/r 4
: > "$GH/fails.txt"; printf 'build\nCodeQL\n' > "$GH/required.txt"; printf 'build\n' > "$GH/passed.txt"
assert_exit 1 "a required security check that NEVER RAN -> 1 (empty history is not green)" bash "$SM" o/r 4
printf 'build\nCodeQL\n' > "$GH/passed.txt"
assert_exit 0 "all required checks passed -> 0" bash "$SM" o/r 4
printf 'build\nCodeQL\nlint\n' > "$GH/required.txt"
assert_exit 2 "a required non-security check never ran -> 2" bash "$SM" o/r 4
assert_exit 64 "bad arguments are a usage error" bash "$SM" nope x
assert_contains "$(KIT_SECURITY_CHECK_REGEX='lint' bash "$SM" o/r 4 2>&1; true)" "lint" "the security pattern is overridable"
rm -f "$GH/required.txt"; : > "$GH/passed.txt"

echo "gate-guard"
GG="$B/kit-gate-guard"
cat > "$GH/wf.json" <<'JSON'
[{"id":1,"name":"CI","state":"disabled_manually","path":".github/workflows/ci.yml"},
 {"id":2,"name":"ZAP scan","state":"disabled_manually","path":".github/workflows/zap.yml"},
 {"id":3,"name":"Release notes","state":"disabled_manually","path":".github/workflows/rel.yml"},
 {"id":4,"name":"Reusable CI","state":"disabled_manually","path":".github/workflows/reuse.yml"}]
JSON
gh_handler "$GH" workflow-list 'cat "'"$GH"'/wf.json"'
gh_handler "$GH" workflow-enable 'exit 0'
reset_calls
out="$(bash "$GG" --repo o/r 2>&1)"
assert_eq 1 "$(ncalls 'workflow enable')" "exactly one gate re-enabled (CI); the allowlisted ZAP, the non-gate and the reusable library are left"
assert_contains "$out" '"CI" was disabled_manually' "the digest names the gate"
reset_calls; out="$(bash "$GG" --repo o/r --dry-run 2>&1)"
assert_eq 0 "$(ncalls 'workflow enable')" "--dry-run enables nothing"
assert_contains "$out" "would re-enable" "--dry-run says what it would do"
cat > "$GH/wf.json" <<'JSON'
[{"id":10,"name":"CI","state":"active","path":".github/workflows/ci.yml"},
 {"id":11,"name":"Gitleaks","state":"active","path":".github/workflows/gl.yml"},
 {"id":12,"name":"Lint","state":"active","path":".github/workflows/lint.yml"},
 {"id":13,"name":"Audit","state":"active","path":".github/workflows/audit.yml"}]
JSON
# CI: never ran; Gitleaks: stale + file deleted; Lint: stale + manual-only trigger; Audit: stale, has a trigger, repo pushed since
printf '#!/usr/bin/env bash\ncase "$*" in *"--workflow CI"*) ;; *"--workflow Gitleaks"*|*"--workflow Lint"*|*"--workflow Audit"*) echo 2020-01-01T00:00:00Z ;; esac\n' > "$GH/handlers/run-list"; chmod +x "$GH/handlers/run-list"
MANUAL="$(printf 'on:\n  workflow_dispatch:\njobs:\n  a: {}\n' | base64 | tr -d '\n')"; PUSHY="$(printf 'on:\n  push:\njobs:\n  a: {}\n' | base64 | tr -d '\n')"
cat > "$GH/handlers/api" <<API
#!/usr/bin/env bash
case "\$*" in
  *gl.yml*) exit 1 ;;
  *lint.yml*"--jq .content"*) echo "$MANUAL" ;;
  *audit.yml*"--jq .content"*) echo "$PUSHY" ;;
  *commits/HEAD*) echo 2026-01-01T00:00:00Z ;;
  *"--jq .content"*) echo "$PUSHY" ;;
  *) exit 0 ;;
esac
API
chmod +x "$GH/handlers/api"
out="$(bash "$GG" --repo o/r 2>&1)"
assert_contains "$out" '"CI" is enabled but has NEVER RUN' "a gate that never ran is reported"
assert_contains "$out" 'FILE IS DELETED' "a gate whose file is gone is reported as deleted, not stale"
assert_contains "$out" '"Audit" is enabled but has not run in' "a stale gate that could have run is reported"
case "$out" in *'"Lint"'*) bad "a manual-only workflow was reported as stale" ;; *) ok "a manual-only workflow is not a stale gate" ;; esac
out2="$(bash "$GG" --repo o/r 2>&1)"
case "$out2" in *'FILE IS DELETED'*) bad "the deleted-file finding repeated" ;; *) ok "a deleted-file finding is reported once (ledger)" ;; esac
assert_exit 3 "no repos is exit 3" bash "$GG"
assert_exit 2 "an unknown flag is exit 2" bash "$GG" --nope

echo "merge-train"
MT="$B/kit-merge-train"
mt() { bash "$MT" --repo o/r "$@"; }
assert_exit 0 "add" mt add 1
mt add 2 >/dev/null; mt add 3 >/dev/null; mt prio 3 5 >/dev/null; mt after 1 2 >/dev/null
assert_eq "$(printf '3 1 5 -\n1 1 0 2\n2 1 0 -')" "$(mt show)" "order: priority first, then PR number; a dependent PR shows what blocks it"
assert_exit 2 "after on a PR that is not queued" mt after 9 1
assert_exit 2 "after on an unknown dependency" mt after 1 9
assert_exit 2 "a dependency cycle is refused" mt after 2 1
assert_exit 2 "add needs a number" mt add x
assert_exit 2 "unknown command" mt bogus
mt remove 3 >/dev/null; mt remove 2 >/dev/null
assert_eq "1 1 0 -" "$(mt show)" "removing the dependency unblocks the dependent"
echo '{broken' > "$KIT_STATE_DIR/merge-train/r.json"
assert_exit 3 "an unreadable state file is refused, never treated as empty" mt show
rm -f "$KIT_STATE_DIR/merge-train/r.json"
# run: PR 11 = head, 12 = mergeable (cancelled), 13 = conflicting (labelled), 14 = draft
S11=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1; S12=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2
for n in 11 12 13 14; do mt add "$n" >/dev/null; done
printf '#!/usr/bin/env bash\nn="$1"\ncase "$n" in\n 11) echo "{\\"state\\":\\"OPEN\\",\\"mergeable\\":\\"MERGEABLE\\",\\"isDraft\\":false,\\"headRefOid\\":\\"%s\\"}" ;;\n 12) echo "{\\"state\\":\\"OPEN\\",\\"mergeable\\":\\"MERGEABLE\\",\\"isDraft\\":false,\\"headRefOid\\":\\"%s\\"}" ;;\n 13) echo "{\\"state\\":\\"OPEN\\",\\"mergeable\\":\\"CONFLICTING\\",\\"isDraft\\":false,\\"headRefOid\\":\\"x\\"}" ;;\n 14) echo "{\\"state\\":\\"OPEN\\",\\"mergeable\\":\\"MERGEABLE\\",\\"isDraft\\":true,\\"headRefOid\\":\\"y\\"}" ;;\nesac\n' "$S11" "$S12" > "$GH/handlers/pr-view"; chmod +x "$GH/handlers/pr-view"
cat > "$GH/handlers/api" <<API
#!/usr/bin/env bash
case "\$*" in
  *"head_sha=$S12&status=queued"*) echo '{"workflow_runs":[{"id":501}]}' ;;
  *"head_sha=$S11&status=cancelled"*) echo '{"workflow_runs":[{"id":601}]}' ;;
  *"/files"*) ;;
  *) echo '{"workflow_runs":[]}' ;;
esac
API
chmod +x "$GH/handlers/api"; gh_handler "$GH" run-cancel 'exit 0'; gh_handler "$GH" run-rerun 'exit 0'; gh_handler "$GH" pr-edit 'exit 0'
reset_calls; out="$(mt run --dry-run)"
assert_contains "$out" "HEAD 11 $S11" "the first unblocked mergeable PR is the head"
assert_contains "$out" "REBASE-NEEDED 13" "a conflicting PR is flagged"
assert_contains "$out" "WAIT 14 draft" "a draft waits"
assert_contains "$out" "CANCELLED 12 run 501" "the dry run reports the cancel"
assert_eq 0 "$(( $(ncalls 'run cancel') + $(ncalls 'pr edit') ))" "--dry-run cancels and labels nothing"
rm -f "$KIT_STATE_DIR/merge-train/r.notified"
reset_calls; out="$(mt run)"
assert_eq 1 "$(ncalls 'run cancel 501')" "a non-head PR's queued run is cancelled"
assert_eq 1 "$(ncalls 'pr edit 13 --repo o/r --add-label rebase-needed')" "the conflicting PR is labelled"
assert_contains "$(cat "$KIT_STATE_DIR/merge-train/r.cancelled")" "train-cancelled 501" "the cancel is recorded as train-cancelled"
# the head's own run that the train cancelled earlier is re-run exactly once
echo "train-cancelled 601" >> "$KIT_STATE_DIR/merge-train/r.cancelled"
reset_calls; mt run >/dev/null; mt run >/dev/null
assert_eq 1 "$(ncalls 'run rerun 601')" "a train-cancelled head run is re-run once, not every pass"
# migration collision: two PRs add migration 0007
cat > "$GH/handlers/api" <<API
#!/usr/bin/env bash
case "\$*" in
  *"pulls/11/files"*) echo db/migrations/0007_a.sql ;;
  *"pulls/12/files"*) echo db/migrations/0007_b.sql ;;
  *) echo '{"workflow_runs":[]}' ;;
esac
API
reset_calls; out="$(mt run)"
assert_eq 1 "$(printf '%s' "$out" | grep -c 'COLLISION migration 7')" "a duplicate migration number is reported"
assert_exit 1 "a collision refuses the whole pass" mt run
# --merge calls the gate with the head pinned
printf '#!/usr/bin/env bash\necho "$@" > "%s/gate.args"\n' "$T" > "$T/fakegate"
cat > "$GH/handlers/api" <<API
#!/usr/bin/env bash
echo '{"workflow_runs":[]}'
API
reset_calls; mt run --merge --gate "$T/fakegate" >/dev/null
assert_contains "$(cat "$T/gate.args")" "11 $S11 --repo o/r" "--merge hands the head and its sha to the gate"
rm -f "$T/gate.args"; mt run --merge --dry-run --gate "$T/fakegate" >/dev/null
assert_no_file "$T/gate.args" "--dry-run never calls the gate"

echo "drain"
DR="$B/kit-drain"; export KIT_DRAIN_GATE="$T/dgate"
printf '#!/usr/bin/env bash\necho "$@" >> "%s/dgate.log"\nexit "${DGATE_RC:-0}"\n' "$T" > "$T/dgate"
SHA_A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; SHA_B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
okc='[{"name":"test","status":"COMPLETED","conclusion":"SUCCESS"}]'
cat > "$GH/prs.json" <<JSON
[{"number":21,"mergeable":"MERGEABLE","isDraft":false,"labels":[],"headRefOid":"$SHA_A","statusCheckRollup":$okc},
 {"number":22,"mergeable":"MERGEABLE","isDraft":true,"labels":[],"headRefOid":"$SHA_B","statusCheckRollup":$okc},
 {"number":23,"mergeable":"MERGEABLE","isDraft":false,"labels":[{"name":"risky-path"}],"headRefOid":"$SHA_B","statusCheckRollup":$okc},
 {"number":24,"mergeable":"MERGEABLE","isDraft":false,"labels":[],"headRefOid":"$SHA_B","statusCheckRollup":[]},
 {"number":25,"mergeable":"MERGEABLE","isDraft":false,"labels":[],"headRefOid":"$SHA_B","statusCheckRollup":[{"name":"test","status":"COMPLETED","conclusion":"FAILURE"}]}]
JSON
gh_handler "$GH" pr-list 'cat "'"$GH"'/prs.json"'
mainrun() { printf '[{"databaseId":9,"status":"%s","conclusion":"%s","headSha":"%s"}]' "$1" "$2" "$SHA_A" > "$GH/main.json"; }
gh_handler "$GH" run-list 'cat "'"$GH"'/main.json"'
mainrun completed success; rm -f "$T/dgate.log"
out="$(bash "$DR" --repo o/r --once 2>&1)"
assert_contains "$out" "PR #21 ${SHA_A:0:9} ready" "a green PR is ready"
assert_contains "$out" "PR #22 ${SHA_B:0:9} draft" "a draft is logged, not merged"
assert_contains "$out" "PR #24 ${SHA_B:0:9} nochecks" "zero checks is logged as nochecks, never ready"
assert_contains "$out" "PR #25 ${SHA_B:0:9} red" "a red PR is logged red"
assert_contains "$(cat "$T/dgate.log")" "21 $SHA_A --repo o/r" "the ready PR goes through the gate with its head sha"
assert_eq 2 "$(wc -l < "$T/dgate.log" | tr -d ' ')" "only ready PRs reach the gate (21 and 23; not the draft, nochecks or red ones)" 

echo "drain: hold-risky, main gate, safety"
rm -f "$T/dgate.log"; out="$(bash "$DR" --repo o/r --once --hold-risky 2>&1)"
assert_contains "$out" "PR #23 ${SHA_B:0:9} held" "a risky-path PR without the review label is held"
assert_eq 1 "$(wc -l < "$T/dgate.log" | tr -d ' ')" "the held PR never reaches the gate"
sed -i.bak 's/"risky-path"}/"risky-path"},{"name":"ai-review-passed"}/' "$GH/prs.json"; rm -f "$T/dgate.log" "$KIT_STATE_DIR"/drain/*
bash "$DR" --repo o/r --once --hold-risky >/dev/null 2>&1
assert_eq 2 "$(wc -l < "$T/dgate.log" | tr -d ' ')" "with the review label the risky PR is merged too"
rm -f "$T/dgate.log"; mainrun completed failure
out="$(bash "$DR" --repo o/r --once 2>&1)"
assert_contains "$out" "main is red" "a red main stops the cycle"
assert_no_file "$T/dgate.log" "nothing merges while main is red"
mainrun in_progress ""; out="$(bash "$DR" --repo o/r --once 2>&1)"
assert_contains "$out" "main is pending" "a running main CI blocks merges"
printf 'not json' > "$GH/main.json"; out="$(bash "$DR" --repo o/r --once 2>&1)"
assert_contains "$out" "main is unknown" "an unreadable main is not green (fail closed)"
assert_no_file "$T/dgate.log" "still nothing merged"
rm -f "$T/dgate.log" "$KIT_STATE_DIR"/drain/*; bash "$DR" --repo o/r --once --main-workflow none >/dev/null 2>&1
assert_eq 2 "$(wc -l < "$T/dgate.log" | tr -d ' ')" "--main-workflow none turns the main gate off"
rm -f "$T/dgate.log" "$KIT_STATE_DIR"/drain/*; mainrun completed success; DRY_RUN=1 bash "$DR" --repo o/r --once >/dev/null 2>&1
assert_contains "$(cat "$T/dgate.log")" "--dry-run" "DRY_RUN=1 runs the gate with --dry-run"
unset DRY_RUN
# a failing gate is not retried on the same head for 10 minutes
rm -f "$T/dgate.log" "$KIT_STATE_DIR"/drain/*.gatefail; DGATE_RC=1 bash "$DR" --repo o/r --once >/dev/null 2>&1
n1="$(wc -l < "$T/dgate.log" | tr -d ' ')"; DGATE_RC=1 bash "$DR" --repo o/r --once >/dev/null 2>&1
assert_eq "$n1" "$(wc -l < "$T/dgate.log" | tr -d ' ')" "a PR whose gate failed is not retried on the same head right away"
# max-ahead: after N merges on top of the last green main, wait for main CI
rm -f "$T/dgate.log" "$KIT_STATE_DIR"/drain/*; mainrun completed success
bash "$DR" --repo o/r --once --max-ahead 1 >/dev/null 2>&1
assert_eq 1 "$(wc -l < "$T/dgate.log" | tr -d ' ')" "--max-ahead 1 lets exactly one merge land before main CI must cover it"
# stop file and usage
touch "$KIT_STATE_DIR/drain/r.stop"; rm -f "$T/dgate.log"
assert_exit 0 "a stop file ends it with 0" bash "$DR" --repo o/r --once
assert_no_file "$T/dgate.log" "and merges nothing"
rm -f "$KIT_STATE_DIR/drain/r.stop"
assert_exit 2 "no --repo is a usage error" bash "$DR" --once
assert_exit 2 "a whitespace-joined PR list is refused (it once skipped everything and exited 0)" bash "$DR" --repo o/r --once "21 23"
assert_exit 2 "a non-numeric PR is refused" bash "$DR" --repo o/r --once abc
assert_exit 4 "an explicit PR list with none open is exit 4, never a quiet 0" bash "$DR" --repo o/r --once 99
rm -f "$T/dgate.log" "$KIT_STATE_DIR"/drain/*; bash "$DR" --repo o/r --once 21 >/dev/null 2>&1
assert_eq 1 "$(wc -l < "$T/dgate.log" | tr -d ' ')" "an explicit PR list restricts the drain"
finish

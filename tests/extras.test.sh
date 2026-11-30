#!/usr/bin/env bash
# Phase 8: skill-comply, restore-drill, statusline (claude is a stub).
. "$(dirname "$0")/lib.sh"
B="$ROOT/bin"

echo "skill-comply"
SC="$B/kit-skill-comply"; ST="$T/stub"; mkdir -p "$ST" "$T/tmp"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "%s/argv.txt"\ncat "%s/stream.txt"\n' "$T" "$T" > "$ST/claude"; chmod +x "$ST/claude"
export CLAUDE_BIN="$ST/claude" TMPDIR="$T/tmp"
assert_contains "$(bash "$SC" --list)" "blast-radius" "--list names the rules"
echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Grep","input":{"pattern":"OLD_HOST"}}]}}' > "$T/stream.txt"
out="$(bash "$SC" blast-radius 2>&1)"; rc=$?
assert_eq 0 "$rc" "a followed rule exits 0"; assert_contains "$out" "FOLLOWED" "and says so"
assert_contains "$out" "1/1 rule(s) followed" "with a tally"
echo '{"type":"assistant","message":{"content":[{"type":"text","text":"done, I edited one file"}]}}' > "$T/stream.txt"
out="$(bash "$SC" blast-radius 2>&1)"; rc=$?
assert_eq 1 "$rc" "a rule that did not fire exits 1"; assert_contains "$out" "NOT followed" "and says so"
args="$(cat "$T/argv.txt")"
assert_contains "$args" "--permission-mode" "the run is read-only (plan mode): the agent cannot edit or execute"
assert_contains "$args" "plan" "plan mode"
assert_eq 0 "$(find "$T/tmp" -maxdepth 1 -name 'kit-comply*' | wc -l | tr -d ' ')" "the throwaway fixture is removed afterwards"
assert_eq 3 "$(CLAUDE_BIN=/nonexistent/claude bash "$SC" all >/dev/null 2>&1; echo $?)" "no claude: NOT RUN, exit 3 (never a fake pass)"
assert_contains "$(CLAUDE_BIN=/nonexistent/claude bash "$SC" all 2>&1)" "NOT RUN" "and says NOT RUN"
printf '#!/usr/bin/env bash\nexit 1\n' > "$ST/dead"; chmod +x "$ST/dead"
assert_eq 3 "$(CLAUDE_BIN="$ST/dead" bash "$SC" all >/dev/null 2>&1; echo $?)" "a claude that produces nothing for every rule is exit 3, not 'not followed'"
assert_eq 2 "$(bash "$SC" no-such-rule >/dev/null 2>&1; echo $?)" "an unknown rule is a usage error"
# a hostile id in a custom rules file is data, never code
printf '{"rules":[{"id":"x\x27; touch %s/pwned; \x27","fixture":"config","scenario":"s","expect_regex":"zzz"}]}' "$T" > "$T/rules.json"
bash "$SC" --rules "$T/rules.json" all >/dev/null 2>&1
assert_no_file "$T/pwned" "a rule id with shell/python metacharacters executed nothing"
printf '{"rules":[{"id":"r1","fixture":"config","scenario":"s","expect_regex":"Read"}]}' > "$T/rules.json"
echo 'tool_use Read config.json' > "$T/stream.txt"
assert_eq 0 "$(bash "$SC" --rules "$T/rules.json" all >/dev/null 2>&1; echo $?)" "--rules uses your manifest"
unset CLAUDE_BIN

echo "restore-drill"
RD="$B/kit-restore-drill"; export KIT_NOTIFY_CMD=""
unset KIT_RESTORE_DRILL_CMD
assert_eq 3 "$(bash "$RD" >/dev/null 2>&1; echo $?)" "not configured: exit 3 (a drill that never ran is not a pass)"
assert_contains "$(bash "$RD" 2>&1)" "NOT CONFIGURED" "loudly"
assert_eq 1 "$(bash "$RD" --status >/dev/null 2>&1; echo $?)" "--status with no PASS ever is exit 1"
export KIT_RESTORE_DRILL_CMD='echo restored 3 tables; echo PASS'
assert_eq 0 "$(bash "$RD" >/dev/null 2>&1; echo $?)" "exit 0 + PASS = pass"
assert_contains "$(cat "$KIT_STATE_DIR/restore-drill.log")" "PASS" "and it is recorded"
assert_eq 0 "$(bash "$RD" --status >/dev/null 2>&1; echo $?)" "--status: a fresh PASS is fine"
export KIT_RESTORE_DRILL_CMD='echo PASS; exit 1'; assert_eq 1 "$(bash "$RD" >/dev/null 2>&1; echo $?)" "PASS in the output but exit 1 = FAIL"
export KIT_RESTORE_DRILL_CMD='echo all good'; assert_eq 1 "$(bash "$RD" >/dev/null 2>&1; echo $?)" "exit 0 without the word PASS = FAIL"
export KIT_RESTORE_DRILL_CMD='echo PASS; echo FAIL: checksum'; assert_eq 1 "$(bash "$RD" >/dev/null 2>&1; echo $?)" "PASS and FAIL together = FAIL"
export KIT_NOTIFY_CMD="touch '$T/alerted'"; bash "$RD" >/dev/null 2>&1
assert_file "$T/alerted" "a failing drill alerts through KIT_NOTIFY_CMD"
export KIT_NOTIFY_CMD=""
export KIT_RESTORE_DRILL_CMD="touch '$T/drill-ran'"; assert_contains "$(bash "$RD" --dry-run)" "DRY RUN" "--dry-run says what it would run"
assert_no_file "$T/drill-ran" "--dry-run runs nothing"
printf '2020-01-01T00:00:00Z\tPASS\told\n' > "$KIT_STATE_DIR/restore-drill.log"
assert_eq 1 "$(bash "$RD" --status --max-age-days 14 >/dev/null 2>&1; echo $?)" "--status: an old PASS is stale (exit 1)"
assert_eq 64 "$(bash "$RD" --status --max-age-days x >/dev/null 2>&1; echo $?)" "a bad --max-age-days is a usage error"
unset KIT_RESTORE_DRILL_CMD

echo "statusline"
SL="$B/kit-statusline"; mkdir -p "$T/sl/proj"; git -C "$T/sl/proj" init -q -b main; git -C "$T/sl/proj" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m i
js() { python3 -I -c 'import json,sys; print(json.dumps({"cwd":sys.argv[1],"model":{"id":"claude-x","display_name":"Opus"},"cost":{"total_cost_usd":float(sys.argv[2])},"context_window":{"used_percentage":int(sys.argv[3])}}))' "$@"; }
out="$(js "$T/sl/proj" 0.4 63 | bash "$SL" --plain)"
assert_contains "$out" "proj" "the project folder name"
assert_contains "$out" "main" "the branch"
assert_contains "$out" "Opus" "the model"
assert_contains "$out" "ctx 63% HANDOFF" "context, with the handoff nudge from 60%"
assert_contains "$out" '$0.40' "the session cost"
case "$(js "$T/sl/proj" 0.4 20 | bash "$SL" --plain)" in *HANDOFF*) bad "HANDOFF shown at 20%" ;; *) ok "no handoff nudge at 20%" ;; esac
echo x > "$T/sl/proj/untracked"; git -C "$T/sl/proj" commit -q --allow-empty -m 2; echo y >> "$T/sl/proj/f"; git -C "$T/sl/proj" add f; assert_contains "$(js "$T/sl/proj" 0.4 20 | bash "$SL" --plain)" "*1" "a staged change shows as dirty"
printf '%.0s0123456789' $(seq 1 6000) > "$T/sl/tr.jsonl"
est="$(python3 -I -c 'import json,sys; print(json.dumps({"cwd":sys.argv[1],"transcript_path":sys.argv[2]}))' "$T/sl/proj" "$T/sl/tr.jsonl" | bash "$SL" --plain)"
assert_contains "$est" "ctx ~" "without a payload percentage the context is an estimate, marked ~"
assert_eq 0 "$(echo 'not json' | bash "$SL" --plain >/dev/null 2>&1; echo $?)" "garbage stdin does not crash it"
assert_eq 0 "$(echo '' | bash "$SL" --plain >/dev/null 2>&1; echo $?)" "empty stdin does not crash it"
case "$(js "$T/sl/proj" 0.4 20 | NO_COLOR=1 bash "$SL")" in *$'\033'*) bad "NO_COLOR still printed colour" ;; *) ok "NO_COLOR turns colour off" ;; esac
case "$(js "$T/sl/proj" 0.4 20 | bash "$SL")" in *$'\033'*) ok "colour is on by default" ;; *) bad "no colour by default" ;; esac
case "$out" in *@*) bad "an identity/tag leaked into the line" ;; *) ok "no personal tag or email in the line" ;; esac
finish

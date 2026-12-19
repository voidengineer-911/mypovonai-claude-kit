#!/usr/bin/env bash
# Phase 6: handoff (+ its two hooks), loop-watchdog, hung-job-guard.
. "$(dirname "$0")/lib.sh"
B="$ROOT/bin"
R="$(make_repo hrepo)"; HO="$B/kit-handoff"
payload() { python3 -I -c 'import json,sys; print(json.dumps({"session_id":sys.argv[1],"cwd":sys.argv[2]}))' "$1" "$2"; }
hp() { CLAUDE_CODE_SESSION_ID="${1:-sess-a}" CLAUDE_PROJECT_DIR="$R" bash "$HO" "${@:2}"; }

echo "handoff paths and ensure"
np() { cygpath -m "$1" 2>/dev/null || printf %s "$1"; }   # Git Bash mixes /c/... and C:/... spellings of one path
assert_eq "$(np "$R/.handoff/sess-a.md")" "$(np "$(hp sess-a path)")" "the handoff is per session, inside the repo"
hp sess-a ensure; assert_file "$R/.handoff/sess-a.md" "ensure creates the template"
for sec in "## Goal" "## Current state" "## Done" "## In progress" "## Left to do"; do assert_contains "$(cat "$R/.handoff/sess-a.md")" "$sec" "template has $sec"; done
echo "MY STATE" >> "$R/.handoff/sess-a.md"; hp sess-a ensure
assert_contains "$(cat "$R/.handoff/sess-a.md")" "MY STATE" "ensure never clobbers an existing handoff"
assert_eq "$HOME/.claude/handoff/sess-a.md" "$(CLAUDE_CODE_SESSION_ID=sess-a CLAUDE_PROJECT_DIR="$T" bash "$HO" path)" "outside a repo it lives in ~/.claude/handoff"
hp_evil="$(np "$(hp '../../evil' path)")"; hp_root="$(np "$R/.handoff")/"
case "$hp_evil" in "$hp_root"*/*) bad "a hostile session id escaped the directory" ;; "$hp_root"*.md) ok "a hostile session id is sanitised to a plain file name" ;; *) bad "unexpected path $hp_evil" ;; esac

echo "handoff menu"
printf '# H\n\n## Goal\nship the billing page\n\n## Done\n' > "$R/.handoff/sess-b.md"
printf '# H\n\n## Goal\n<!-- empty -->\n\n## Done\n' > "$R/.handoff/sess-blank.md"
m="$(hp sess-a menu)"
assert_contains "$m" "sess-b.md" "another session's filled handoff is listed"
assert_contains "$m" "ship the billing page" "with its goal"
case "$m" in *sess-blank*|*sess-a.md*) bad "the menu listed a blank template or the session's own file" ;; *) ok "blank templates and the own file are not listed" ;; esac

echo "handoff hooks"
out="$(payload sess-a "$R" | bash "$HO" session-start --hook)"
assert_contains "$out" '"hookEventName": "SessionStart"' "session-start emits SessionStart hook JSON"
assert_contains "$out" "Do NOT read any of them on your own" "it offers a menu and forbids auto-loading"
assert_contains "$out" "ship the billing page" "the menu carries the goal, not the content"
case "$out" in *"## Done"*) bad "the menu leaked a handoff's content" ;; *) ok "no handoff content is injected" ;; esac
rm -f "$R/.handoff/sess-b.md"
assert_eq "" "$(payload sess-a "$R" | bash "$HO" session-start --hook)" "no other handoffs = no output"
assert_no_file "$R/.handoff/sess-c.md" "nothing is created before the hook runs"
payload sess-c "$R" | bash "$HO" session-start --hook >/dev/null
assert_no_file "$R/.handoff/sess-c.md" "the SessionStart hook creates no file by default"
payload sess-c "$R" | KIT_HANDOFF_AUTOCREATE=1 bash "$HO" session-start --hook >/dev/null
assert_file "$R/.handoff/sess-c.md" "KIT_HANDOFF_AUTOCREATE=1 makes it create the template"
assert_contains "$(payload sess-a "$R" | bash "$HO" precompact --hook)" "flush" "precompact reminds to flush"
assert_exit 2 "session-start without --hook is a usage error" bash "$HO" session-start
assert_exit 0 "the hook script exits 0" bash -c "printf '%s' '$(payload sess-a "$R")' | bash '$ROOT/hooks/handoff-session-start.sh'"
assert_exit 0 "hook exits 0 on garbage" bash -c "echo garbage | bash '$ROOT/hooks/handoff-precompact.sh'"
assert_eq "" "$(payload sess-a "$R" | KIT_DISABLED_HOOKS=handoff-precompact bash "$ROOT/hooks/handoff-precompact.sh")" "KIT_DISABLED_HOOKS switches the hook off"

echo "handoff prune is explicit"
touch -t 202001010000 "$R/.handoff/old.md"
out="$(hp sess-a prune --days 14 --dry-run)"; assert_contains "$out" "old.md" "--dry-run names what it would delete"; assert_file "$R/.handoff/old.md" "and deletes nothing"
hp sess-a prune --days 14 >/dev/null; assert_no_file "$R/.handoff/old.md" "prune deletes an old handoff of another session"
assert_file "$R/.handoff/sess-a.md" "but never its own"

echo "install wires the two hooks without a matcher"
HOME="$T/ih" bash "$ROOT/install.sh" >/dev/null 2>&1
assert_eq 1 "$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sum(1 for g in d["hooks"]["SessionStart"] for h in g["hooks"] if "handoff-session-start" in h["command"] and "matcher" not in g))' "$T/ih/.claude/settings.json")" "SessionStart is wired (no matcher key)"
HOME="$T/ih" bash "$ROOT/uninstall.sh" >/dev/null 2>&1
assert_eq "{}" "$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(json.dumps(d.get("hooks",{})))' "$T/ih/.claude/settings.json")" "uninstall removes them and the groups it emptied"

echo "loop-watchdog"
LW="$B/kit-loop-watchdog"; export KIT_NOTIFY_CMD=""
lw() { local n="$1"; shift; bash "$LW" --name "$n" --restart-delay 0 "$@" 2>&1; }
assert_eq 0 "$(lw ok1 -- true >/dev/null; echo $?)" "a command that exits 0 finishes the loop"
assert_eq 4 "$(lw cap --max-restarts-per-hour 2 -- false >/dev/null; echo $?)" "a failing command is restarted, then the per-hour cap stops it"
assert_eq 3 "$(printf x > "$T/prog"; lw np --progress-file "$T/prog" --max-no-progress 2 -- false >/dev/null; echo $?)" "no progress between runs stops it"
printf '#!/bin/sh\necho x >> "%s/grow"\nexit 1\n' "$T" > "$T/grower"; chmod +x "$T/grower"
assert_eq 4 "$(lw gr --progress-file "$T/grow" --max-no-progress 2 --max-restarts-per-hour 3 -- "$T/grower" >/dev/null; echo $?)" "a run that makes progress is restarted until the cap, never stopped as stuck"
assert_eq 3 "$(lw pc --progress-cmd 'echo same' --max-no-progress 1 -- false >/dev/null; echo $?)" "--progress-cmd: an unchanged output is no progress"
mkdir -p "$KIT_STATE_DIR/loops/st"; touch "$KIT_STATE_DIR/loops/st/stop"; rm -f "$T/ran"
assert_eq 5 "$(lw st -- touch "$T/ran" >/dev/null; echo $?)" "a stop file ends it before the command runs"
assert_no_file "$T/ran" "and the command did not run"
rm -f "$KIT_STATE_DIR/loops/st/stop"; touch "$KIT_STATE_DIR/loop.stop"
assert_eq 5 "$(lw st2 -- true >/dev/null; echo $?)" "the global stop file works too"; rm -f "$KIT_STATE_DIR/loop.stop"
assert_eq 0 "$(lw dn -- sh -c "touch '$KIT_STATE_DIR/loops/dn/done'; exit 1" >/dev/null; echo $?)" "a done marker finishes the loop even after a failing exit"
assert_eq 4 "$(lw al --always --max-restarts-per-hour 1 -- true >/dev/null; echo $?)" "--always restarts after exit 0 (until the cap)"
assert_contains "$(lw cap --status)" "start(s) logged" "--status prints the counters"
assert_eq 64 "$(bash "$LW" -- true >/dev/null 2>&1; echo $?)" "no name is a usage error"
assert_eq 64 "$(bash "$LW" --name zz >/dev/null 2>&1; echo $?)" "no command is a usage error"
assert_contains "$(lw cap2 --max-restarts-per-hour 0 -- false)" "not restarting" "a stop says why"

echo "hung-job-guard"
HG="$B/kit-hung-job-guard"
assert_eq 7 "$(bash "$HG" run --name j1 --ceiling 60 -- sh -c 'exit 7'; echo $?)" "run returns the command's exit status"
assert_no_file "$KIT_STATE_DIR/jobs/j1.job" "and removes its record"
assert_eq 64 "$(bash "$HG" run --name j1 -- true >/dev/null 2>&1; echo $?)" "run needs a ceiling"
if is_windows; then skip "kill-tree behaviour is not asserted on native Windows"; else
bash "$HG" run --name slow --ceiling 1 -- sleep 30 >/dev/null 2>&1 & W=$!
sleep 0.5; assert_file "$KIT_STATE_DIR/jobs/slow.job" "a running job is registered"
read -r JP _ < "$KIT_STATE_DIR/jobs/slow.job"
assert_contains "$(bash "$HG" sweep)" "none over their ceiling" "a job under its ceiling is left alone"
sleep 1.5
assert_contains "$(bash "$HG" sweep --dry-run)" "DRY RUN, not killed" "--dry-run reports an overdue job"
kill -0 "$JP" 2>/dev/null && ok "and kills nothing" || bad "dry-run killed the job"
assert_contains "$(bash "$HG" sweep)" "killed so the schedule can resume" "an overdue job is killed"
sleep 0.5; kill -0 "$JP" 2>/dev/null && bad "the overdue job is still alive" || ok "its process is gone"
assert_no_file "$KIT_STATE_DIR/jobs/slow.job" "its record is removed"
wait "$W" 2>/dev/null
echo "999999 $(date +%s) 5" > "$KIT_STATE_DIR/jobs/dead.job"; bash "$HG" sweep >/dev/null
assert_no_file "$KIT_STATE_DIR/jobs/dead.job" "a record whose process is gone is dropped"
echo "garbage" > "$KIT_STATE_DIR/jobs/bad.job"; assert_exit 0 "an unreadable record is skipped, not acted on" bash "$HG" sweep
sleep 20 & SP=$!
echo "$SP 1 5" > "$KIT_STATE_DIR/jobs/ancient.job"; bash "$HG" sweep >/dev/null
kill -0 "$SP" 2>/dev/null && ok "a record older than a week is dropped without signalling its (possibly recycled) pid" || bad "an ancient record's pid was killed"
assert_no_file "$KIT_STATE_DIR/jobs/ancient.job" "the ancient record is gone"
kill "$SP" 2>/dev/null; wait "$SP" 2>/dev/null
fi
assert_exit 0 "list runs" bash "$HG" list
finish

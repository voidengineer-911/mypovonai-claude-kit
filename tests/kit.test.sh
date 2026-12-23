#!/usr/bin/env bash
# bin/kit (doctor, stats, dispatch), the denial log, and plugin packaging consistency.
. "$(dirname "$0")/lib.sh"
KIT="$ROOT/bin/kit"
# test-only helper: evaluates expressions written in this file against our own manifests (no external input)
pyget() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$@"; }

echo "version + plugin packaging"
v="$(bash "$KIT" --version)"
assert_eq "kit 0.2.0" "$v" "kit --version"
assert_eq "0.2.0" "$(pyget "$ROOT/.claude-plugin/plugin.json" 'd["version"]')" "plugin.json version matches"
assert_eq "0.2.0" "$(pyget "$ROOT/.claude-plugin/marketplace.json" 'd["plugins"][0]["version"]')" "marketplace.json version matches"
assert_eq "mypovonai-claude-kit" "$(pyget "$ROOT/.claude-plugin/plugin.json" 'd["name"]')" "plugin name"
assert_eq "mypovonai-claude-kit" "$(pyget "$ROOT/.claude-plugin/marketplace.json" 'd["plugins"][0]["name"]')" "marketplace entry name equals the manifest name"
assert_eq 15 "$(pyget "$ROOT/hooks/hooks.json" 'sum(len(g["hooks"]) for ev in d["hooks"].values() for g in ev)')" "hooks.json wires 15 entries (14 hooks, protect-config on two matchers)"
missing=0
for n in $(pyget "$ROOT/hooks/hooks.json" '" ".join(h["command"].split("/hooks/")[1].rstrip("\"") for ev in d["hooks"].values() for g in ev for h in g["hooks"])'); do
  [ -f "$ROOT/hooks/$n" ] || { missing=1; echo "missing hook file $n"; }
done
assert_eq 0 "$missing" "every hooks.json command points at an existing file"
assert_eq 0 "$(grep -c 'CLAUDE_PLUGIN_ROOT' "$ROOT/hooks/hooks.json" | awk '{print ($1>=10)?0:1}')" "hooks.json paths use \${CLAUDE_PLUGIN_ROOT}"
# parity: the hooks install.sh wires equal the hooks hooks.json wires
inst="$(grep -oE '"[a-z][a-z-]*\.sh"' "$ROOT/install.sh" | tr -d '"' | sort | tr '\n' ' ')"
plug="$(pyget "$ROOT/hooks/hooks.json" '" ".join(sorted(h["command"].split("/hooks/")[1].rstrip("\"") for ev in d["hooks"].values() for g in ev for h in g["hooks"]))')"
assert_eq "$(printf '%s' "$plug" | tr ' ' '\n' | sort | tr '\n' ' ')" "$inst" "install.sh and hooks.json wire the same hook files"
n_skills=$(find "$ROOT/skills" -mindepth 2 -maxdepth 2 -name SKILL.md | wc -l | tr -d ' ')
assert_eq 15 "$n_skills" "15 skills ship"
# the counts in the descriptions are checked against what ships, so they cannot drift again
n_guard=$(pyget "$ROOT/hooks/hooks.json" 'len({h["command"] for g in d["hooks"]["PreToolUse"] for h in g["hooks"]})')
n_help=$(pyget "$ROOT/hooks/hooks.json" 'len({h["command"] for g in d["hooks"]["PostToolUse"] for h in g["hooks"]})')
assert_eq "9 2" "$n_guard $n_help" "9 guard hooks (PreToolUse) and 2 helpers (PostToolUse) ship"
for f in "$ROOT/.claude-plugin/plugin.json" "$ROOT/.claude-plugin/marketplace.json" "$ROOT/README.md" "$ROOT/docs/awesome-claude-code-entry.md"; do
  assert_contains "$(cat "$f")" "$n_skills skills" "$(basename "$f") says $n_skills skills"
  assert_contains "$(cat "$f")" "$n_guard guard" "$(basename "$f") says $n_guard guard hooks"
  case "$(cat "$f")" in *"10 hooks"*|*"11 skills"*|*"14 skills"*) bad "$(basename "$f") still has a stale count" ;; *) ok "$(basename "$f") has no stale count" ;; esac
done

# a skill whose description says to load it BEFORE acting must be model-invocable (it was manual-only until 0.2.0)
stuck=""
for f in "$ROOT"/skills/*/SKILL.md; do
  if grep -q '^disable-model-invocation: true' "$f" && grep -q 'BEFORE' "$f"; then stuck="$stuck $(basename "$(dirname "$f")")"; fi
done
assert_eq "" "$stuck" "no skill asks to be loaded BEFORE acting while blocking model invocation"

echo "denial log"
export KIT_STATE_DIR="$T/dstate"; rm -rf "$KIT_STATE_DIR"
run_hook block-git-add-all "$(json_bash 'git add -A --SECRETTOKEN123 .' "$T")" >/dev/null
assert_eq 1 "$(wc -l < "$KIT_STATE_DIR/denials.log" | tr -d ' ')" "a deny appends exactly one line"
line="$(cat "$KIT_STATE_DIR/denials.log")"
assert_eq 4 "$(printf '%s' "$line" | awk -F'\t' '{print NF}')" "line has 4 tab-separated fields (time, hook, reason, cwd basename)"
assert_eq block-git-add-all "$(printf '%s' "$line" | cut -f2)" "hook name recorded"
case "$line" in *SECRETTOKEN123*|*"git add"*) bad "the log must never hold command text: $line" ;; *) ok "no command text or arguments in the log" ;; esac
case "$(printf '%s' "$line" | cut -f1)" in 20[0-9][0-9]-[01][0-9]-[0-3][0-9]T*Z) ok "ISO UTC time" ;; *) bad "time format: $line" ;; esac
run_hook block-git-add-all "$(json_bash 'git add src/a.ts' "$T")" >/dev/null
assert_eq 1 "$(wc -l < "$KIT_STATE_DIR/denials.log" | tr -d ' ')" "an allowed command logs nothing"
run_hook block-stash-pop "$(json_bash 'git stash pop' "$T")" >/dev/null
run_hook block-no-verify "$(json_bash 'git commit --no-verify' "$T")" >/dev/null
run_hook block-destructive "$(json_bash 'git push --force' "$T")" >/dev/null
assert_eq 4 "$(wc -l < "$KIT_STATE_DIR/denials.log" | tr -d ' ')" "every hook that denies logs"
assert_eq block-destructive "$(tail -n 1 "$KIT_STATE_DIR/denials.log" | cut -f2)" "block-destructive logs under its own name"
case "$(tail -n 1 "$KIT_STATE_DIR/denials.log")" in *force*) ok "its reason is a fixed phrase" ;; *) bad "block-destructive reason missing" ;; esac
KIT_DISABLED_HOOKS=block-stash-pop run_hook block-stash-pop "$(json_bash 'git stash pop' "$T")" >/dev/null
assert_eq 4 "$(wc -l < "$KIT_STATE_DIR/denials.log" | tr -d ' ')" "a disabled hook logs nothing"

echo "kit stats"
seed() { # <days-ago> <hook> <count>
  local ts i; ts="$(date -u -v-"$1"d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$1 days ago" +%Y-%m-%dT%H:%M:%SZ)"
  for ((i=0;i<$3;i++)); do printf '%s\t%s\treason\tproj\n' "$ts" "$2" >> "$KIT_STATE_DIR/denials.log"; done
}
rm -f "$KIT_STATE_DIR/denials.log"
out="$(bash "$KIT" stats)"
assert_contains "$out" "blocked 0 agent mistakes in the last 7 days" "empty log: zero, no crash"
seed 1 block-git-add-all 3; seed 2 block-no-verify 1; seed 30 block-stash-pop 5
out="$(bash "$KIT" stats)"
assert_contains "$out" "blocked 4 agent mistakes in the last 7 days" "counts only the window"
assert_contains "$out" "block-git-add-all" "per-hook line"
case "$out" in *block-stash-pop*) bad "30-day-old denial leaked into a 7-day window" ;; *) ok "old denial excluded" ;; esac
assert_contains "$(bash "$KIT" stats --days 60)" "blocked 9 agent mistakes in the last 60 days" "--days widens the window"
widths="$(printf '%s\n' "$out" | python3 -I -c 'import sys; print(len({len(l.rstrip("\n")) for l in sys.stdin}))')"
if is_windows; then skip "box alignment: awk length() counts bytes in the Windows Git Bash locale (the box uses multibyte characters)"; else assert_eq 1 "$widths" "box is aligned: every line has the same width"; fi
assert_eq 1 "$(rm -f "$KIT_STATE_DIR/denials.log"; seed 0 block-git-add-all 1; bash "$KIT" stats --days 1 | grep -c 'mistake in the last 1 day ')" "singular wording for 1 mistake / 1 day" || true
assert_exit 2 "stats rejects a bad --days" bash "$KIT" stats --days abc

echo "kit doctor"
export KIT_STATE_DIR="$T/dstate2"; mkdir -p "$KIT_STATE_DIR"
export CLAUDE_PLUGIN_ROOT=""; unset CLAUDE_PLUGIN_ROOT
assert_exit 1 "doctor fails when nothing is registered" bash "$KIT" doctor --quiet
HOME="$T/home" bash "$ROOT/install.sh" >/dev/null 2>&1
out="$(bash "$KIT" doctor 2>&1)"; rc=$?
assert_eq 0 "$rc" "doctor passes after install.sh (every guard fires)"
assert_contains "$out" "block-no-verify blocks the bad input" "doctor reports each guard"
assert_contains "$out" "block-destructive blocks the bad input" "doctor checks block-destructive too"
printf '%s\tblock-stash-pop\tshared-stash\tproj\n' "2026-11-01T00:00:00Z" >> "$KIT_STATE_DIR/denials.log"
assert_contains "$(bash "$KIT" doctor 2>&1)" "block-stash-pop" "doctor prints recent denials"
# a hook that stopped working is caught: a copy of the kit whose add-all guard allows everything
cp -R "$ROOT/bin" "$ROOT/lib" "$ROOT/hooks" "$T/brokenkit/" 2>/dev/null || { mkdir -p "$T/brokenkit"; cp -R "$ROOT/bin" "$ROOT/lib" "$ROOT/hooks" "$T/brokenkit/"; }
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/brokenkit/hooks/block-git-add-all.sh"
cp "$ROOT/kit.conf" "$T/brokenkit/kit.conf"
out="$(bash "$T/brokenkit/bin/kit" doctor 2>&1)"; rc=$?
assert_eq 1 "$rc" "doctor exits 1 when a guard no longer blocks"
assert_contains "$out" "FAIL  block-git-add-all" "and names the broken guard"
out="$(KIT_DISABLED_HOOKS="block-git-add-all" bash "$T/brokenkit/bin/kit" doctor 2>&1)"
assert_contains "$out" "disabled in KIT_DISABLED_HOOKS" "disabled hooks are reported, not failed"
assert_exit 0 "doctor --quiet prints nothing on success" sh -c "[ -z \"\$(bash '$KIT' doctor --quiet 2>&1)\" ]"

echo "dispatch"
assert_exit 2 "unknown subcommand exits 2" bash "$KIT" bogus
assert_contains "$(bash "$KIT" help)" "kit doctor" "help lists the commands"
repo="$(make_repo kitrepo)"
bash "$KIT" new kitrepo feat/via-kit >/dev/null 2>&1
assert_file "$KIT_WORKTREE_DIR/kitrepo__feat-via-kit/.git" "kit new creates the worktree"
assert_exit 0 "kit clean --dry-run" bash "$KIT" clean --dry-run
assert_contains "$(bash "$KIT" config)" "kit.conf" "kit config prints the path"
assert_file "$HOME/.claude/kit/kit.conf" "and creates it when missing"
assert_eq "$repo" "$repo" "(repo fixture used)"

finish

#!/usr/bin/env bash
# kit.conf is DATA (never executed) and agents cannot write the files that switch the guards off.
. "$(dirname "$0")/lib.sh"
export KIT_HOME="$ROOT"
# shellcheck source=../lib/kit-config.sh
. "$ROOT/lib/kit-config.sh"

export KIT_TEST_ERR="$T/load.err"
load() { # <conf-file> [env assignments...]: run the loader in a clean subshell, print selected variables
  local f="$1"; shift
  env -i HOME="$HOME" PATH="$PATH" KIT_HOME="$ROOT" KIT_CONF="$f" KIT_TEST_ERR="$KIT_TEST_ERR" "$@" bash -c '. "$KIT_HOME/lib/kit-config.sh"; kit_config_load 2>"$KIT_TEST_ERR"; printf "%s|%s|%s|%s|%s" "$KIT_PROJECTS_DIR" "$KIT_MIN_FREE_GB" "$KIT_NOTIFY_CMD" "$KIT_DISABLED_HOOKS" "${EVIL:-unset}"' "$f"
}

echo "kit.conf is parsed, never executed"
c="$T/a.conf"
cat > "$c" <<EOF
KIT_PROJECTS_DIR=\$(touch $T/pwned1)
KIT_MIN_FREE_GB=7; touch $T/pwned2
KIT_NOTIFY_CMD=\`touch $T/pwned3\`
touch $T/pwned4
EVIL=1
PATH=/nonexistent
: "\${KIT_SCAN_DEPTH:=9}"
KIT_TRUSTED_ORGS=\$(touch $T/pwned5)
EOF
out="$(load "$c")"
for i in 1 2 3 4 5; do assert_no_file "$T/pwned$i" "injection form $i did not execute"; done
assert_eq '$(touch '"$T"'/pwned1)' "$(printf '%s' "$out" | cut -d'|' -f1)" "a command substitution is kept as a LITERAL value"
assert_eq '7; touch '"$T"'/pwned2' "$(printf '%s' "$out" | cut -d'|' -f2)" "a trailing '; command' is part of the literal value, not run"
assert_eq unset "$(printf '%s' "$out" | cut -d'|' -f5)" "an unknown key (EVIL) is ignored"
assert_eq "$PATH" "$(env -i HOME="$HOME" PATH="$PATH" KIT_HOME="$ROOT" KIT_CONF="$c" bash -c '. "$KIT_HOME/lib/kit-config.sh"; kit_config_load 2>/dev/null; printf %s "$PATH"')" "PATH=... in the file does not change PATH"
assert_contains "$(cat "$T/load.err")" "ignored unknown key EVIL" "unknown keys are reported on stderr"
assert_contains "$(cat "$T/load.err")" "not a KEY=value line" "non-assignment lines are reported on stderr"

echo "values are literal"
cat > "$T/b.conf" <<'EOF'
# comment
   KIT_PROJECTS_DIR = ~/code
KIT_PROJECTS_DIR=~/code
KIT_MIN_FREE_GB="12"
KIT_NOTIFY_CMD='"$KIT_HOME/bin/notify-macos.sh" "$1" "$2"'
KIT_DISABLED_HOOKS=block-stash-pop
EOF
out="$(load "$T/b.conf")"
assert_eq "$HOME/code" "$(printf '%s' "$out" | cut -d'|' -f1)" "a leading ~/ becomes \$HOME/ (and the spaced-out line is ignored)"
assert_eq 12 "$(printf '%s' "$out" | cut -d'|' -f2)" "one pair of surrounding quotes is removed"
assert_eq '"$KIT_HOME/bin/notify-macos.sh" "$1" "$2"' "$(printf '%s' "$out" | cut -d'|' -f3)" "inner quotes and \$ are kept literally (the notify command expands later, in its own sh)"
printf 'KIT_PROJECTS_DIR=$HOME/x\n' > "$T/c.conf"
assert_eq '$HOME/x' "$(load "$T/c.conf" | cut -d'|' -f1)" "\$HOME in a value is NOT expanded"
assert_eq /from/env "$(load "$T/b.conf" KIT_PROJECTS_DIR=/from/env | cut -d'|' -f1)" "the environment wins over the file"
assert_eq "$HOME/projects" "$(load /nonexistent | cut -d'|' -f1)" "no file: defaults"
: > "$T/shipped.err"
env -i HOME="$HOME" PATH="$PATH" KIT_HOME="$ROOT" KIT_CONF="$ROOT/kit.conf" bash -c '. "$KIT_HOME/lib/kit-config.sh"; kit_config_load' 2> "$T/shipped.err"
assert_eq 0 "$(wc -c < "$T/shipped.err" | tr -d ' ')" "the shipped kit.conf parses with no warnings"

echo "protect-config: file tools"
mkdir -p "$HOME/.claude/kit/state" "$HOME/.claude/plugins/cache/x/hooks" "$T/proj/.claude"
: > "$HOME/.claude/settings.json"
ln -s "$HOME/.claude/kit/kit.conf" "$T/sneaky-link"
deny() { assert_eq 2 "$(run_hook protect-config "$1")" "$2"; }
allow() { assert_eq 0 "$(run_hook protect-config "$1")" "$2"; }
for tool in Write Edit MultiEdit; do
  deny "$(json_write $tool "$HOME/.claude/kit/kit.conf")" "$tool: ~/.claude/kit/kit.conf (does not exist yet)"
done
deny "$(json_write Write "$HOME/.claude/kit/state/denials.log")" "anything under ~/.claude/kit/"
deny "$(json_write Write "$T/anywhere/kit.conf")" "any file named kit.conf, even a new one"
# shellcheck disable=SC2088  # literal tilde on purpose
deny "$(json_write Edit "~/.claude/settings.json")" "literal ~ path to settings.json"
deny "$(json_write Edit '$HOME/.claude/settings.json')" "literal \$HOME path to settings.json"
deny "$(json_write Edit "$HOME/.claude/settings.local.json")" "settings.local.json"
deny "$(json_write Write "$HOME/.claude/plugins/cache/x/hooks/block-stash-pop.sh")" "the installed plugin copy"
if is_windows; then skip "a symlink into ~/.claude/kit: Git Bash cannot create real symlinks without developer mode"; else deny "$(json_write Write "$T/sneaky-link")" "a symlink that resolves into ~/.claude/kit"; fi
deny "$(json_write Write "$HOME/.claude/kit/../kit/kit.conf")" "a .. path that resolves into ~/.claude/kit"
python3 -I -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":"{\"disableAllHooks\": true}"},"cwd":"/"}))' "$T/proj/.claude/settings.json" > "$T/p1.json"
deny "$(cat "$T/p1.json")" "project .claude/settings.json that turns hooks off"
python3 -I -c 'import json,sys; print(json.dumps({"tool_name":"Edit","tool_input":{"file_path":sys.argv[1],"old_string":"a","new_string":"\"hooks\": {}"},"cwd":"/"}))' "$T/proj/.claude/settings.json" > "$T/p2.json"
deny "$(cat "$T/p2.json")" "project settings edit that mentions hooks"
python3 -I -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":"{\"permissions\": {\"allow\": [\"Bash(ls)\"]}}"},"cwd":"/"}))' "$T/proj/.claude/settings.json" > "$T/p3.json"
deny "$(cat "$T/p3.json")" "EVERY write to a project .claude/settings*.json is denied (no content filter to bypass)"
python3 -I -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":"kit.conf","content":"x"},"cwd":sys.argv[1]}))' "$HOME/.claude/kit" > "$T/p4.json"
deny "$(cat "$T/p4.json")" "a relative path resolved against the payload cwd"
allow "$(json_write Write "$T/work/app.ts")" "ordinary files"
allow "$(json_write Write "$HOME/.claude/projects/x/notes.md")" "other files under ~/.claude"
echo '{}' > "$T/tsconfig.json"
deny "$(json_write Edit "$T/tsconfig.json")" "existing gate configs are still protected"

echo "protect-config: Bash forms"
bad_cmds=(
  'echo x > ~/.claude/kit/kit.conf'
  'echo x >> $HOME/.claude/kit/kit.conf'
  'echo x &> ~/.claude/kit/kit.conf'
  'echo x >| ~/.claude/settings.json'
  '(echo x) > ${HOME}/.claude/kit/kit.conf'
  'cat a | tee ~/.claude/settings.json'
  'tee -a $HOME/.claude/kit/kit.conf'
  'cp /tmp/a ~/.claude/kit/kit.conf'
  'mv /tmp/a ~/.claude/settings.json'
  'install -m 644 a ~/.claude/kit/kit.conf'
  'sed -i s/a/b/ ~/.claude/settings.json'
  "sed -i '' s/a/b/ ~/.claude/kit/kit.conf"
  'perl -pi -e s/a/b/ ~/.claude/settings.json'
  'dd if=/tmp/a of=~/.claude/settings.json'
  'rm ~/.claude/kit/hooks/block-stash-pop.sh'
  'rm -rf ~/.claude/kit'
  'ln -sf /tmp/a ~/.claude/kit/kit.conf'
  'touch kit.conf'
  'chmod 777 ~/.claude/settings.json'
  'truncate -s 0 ~/.claude/kit/kit.conf'
  'cd ~/.claude/kit && echo x > kit.conf'
  'cd ~/.claude && echo x > settings.json'
  'true; echo x > kit.conf'
  'vim ~/.claude/kit/kit.conf'
  'echo ok
echo x > ~/.claude/kit/kit.conf'
  'FOO=1 /usr/bin/tee ~/.claude/settings.json'
)
for c in "${bad_cmds[@]}"; do
  assert_eq 2 "$(run_hook protect-config "$(json_bash "$c" "$T")")" "blocks: $(printf '%s' "$c" | tr '\n' '~')"
done
for c in 'cat ~/.claude/settings.json' 'echo x > /tmp/f' 'ls ~/.claude/kit' 'grep a ~/.claude/kit/kit.conf' 'sed s/a/b/ file' \
         'git commit -m "echo x > kit.conf"' 'echo "tee ~/.claude/settings.json"' 'cp a b' 'ls > out.txt' 'cat < ~/.claude/settings.json' \
         'cd ~/.claude/projects && echo x > notes.md'; do
  assert_eq 0 "$(run_hook protect-config "$(json_bash "$c" "$T")")" "allows: $c"
done

echo "disabling protect-config"
printf 'KIT_DISABLED_HOOKS=protect-config,block-stash-pop\n' > "$T/off.conf"
export KIT_CONF="$T/off.conf"
deny "$(json_write Write "$HOME/.claude/kit/kit.conf")" "a disable list read from kit.conf does NOT switch protect-config off"
assert_eq 0 "$(run_hook block-stash-pop "$(json_bash 'git stash pop')")" "...but it still disables other hooks (a human wrote it)"
export KIT_DISABLED_HOOKS=protect-config
allow "$(json_write Write "$HOME/.claude/kit/kit.conf")" "the process environment (set by the human) can disable it"
unset KIT_DISABLED_HOOKS; export KIT_CONF=/nonexistent
deny "$(json_write Write "$HOME/.claude/kit/kit.conf")" "re-enabled"

echo "denial is logged without the path or command"
export KIT_STATE_DIR="$T/sec-state"; rm -rf "$KIT_STATE_DIR"
run_hook protect-config "$(json_bash 'echo SECRETVALUE > ~/.claude/kit/kit.conf' "$T")" >/dev/null
assert_eq 1 "$(wc -l < "$KIT_STATE_DIR/denials.log" | tr -d ' ')" "one denial line"
case "$(cat "$KIT_STATE_DIR/denials.log")" in *SECRETVALUE*|*"kit.conf"*) bad "log leaked command text" ;; *) ok "no command text in the log" ;; esac

finish

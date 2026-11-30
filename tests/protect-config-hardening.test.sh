#!/usr/bin/env bash
# protect-config hardening: fail closed, case-insensitive, directory targets, extra redirection forms, comments.
. "$(dirname "$0")/lib.sh"
mkdir -p "$HOME/.claude/kit/state" "$HOME/.claude/plugins" "$T/proj/.claude" "$T/work"
: > "$HOME/.claude/settings.json"; : > "$T/work/evil.conf"; echo x > "$T/work/notes.txt"
deny_cmd()  { assert_eq 2 "$(run_hook protect-config "$(json_bash "$1" "${2:-$T/work}")")" "blocks: $(printf '%s' "$1" | tr '\n' '~')"; }
allow_cmd() { assert_eq 0 "$(run_hook protect-config "$(json_bash "$1" "${2:-$T/work}")")" "allows: $(printf '%s' "$1" | tr '\n' '~')"; }
deny_path() { assert_eq 2 "$(run_hook protect-config "$(json_write Write "$1")")" "Write blocks: $1"; }

echo "1. fail closed on an unparseable command"
deny_cmd "echo 'unterminated > ~/.claude/kit/kit.conf"
deny_cmd 'echo "oops >> ~/.claude/settings.json'
deny_cmd "cat <<< 'x > \$HOME/.CLAUDE/Kit/kit.conf"
deny_cmd "printf '%s' 'a > b.CONF; echo ' > KIT.CONF '"
deny_cmd "echo 'x > ~/.claude/plugins/p/hooks/a.sh"
allow_cmd "echo 'unterminated and harmless"
allow_cmd 'echo "also unterminated > /tmp/out'

echo "1b. comments are understood"
allow_cmd "ls # it's a comment with a quote and > ~/.claude/kit/kit.conf"
deny_cmd "ls # fine
echo x > ~/.claude/kit/kit.conf"
deny_cmd "echo x > ~/.claude/kit/kit.conf # trailing comment"
allow_cmd 'echo a#b > /tmp/f'

echo "2. case-insensitive names"
deny_path "$HOME/.claude/Kit.conf"
deny_path "$HOME/.claude/kit/KIT.CONF"
deny_path "$HOME/.CLAUDE/settings.json"
deny_path "$HOME/.claude/Settings.JSON"
deny_path "$HOME/.Claude/KIT/state/x"
deny_path "$HOME/.claude/PLUGINS/c/hooks/a.sh"
deny_path "$T/anywhere/KIT.CONF"
deny_cmd 'echo x > ~/.claude/Kit.conf'
deny_cmd 'echo x > KIT.CONF'
deny_cmd 'tee ~/.CLAUDE/settings.json'

echo "3. every .claude/settings*.json write is denied, project and user"
deny_path "$T/proj/.claude/settings.json"
deny_path "$T/proj/.claude/settings.local.json"
deny_path "$HOME/.claude/settings.json"
python3 -I -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":"{\"permissions\":{}}"},"cwd":"/"}))' "$T/proj/.claude/settings.json" > "$T/pj.json"
assert_eq 2 "$(run_hook protect-config "$(cat "$T/pj.json")")" "no content filter: a harmless-looking project settings write is denied too"
deny_cmd 'echo {} > .claude/settings.json' "$T/proj"
deny_cmd 'env X=1 tee .claude/settings.local.json' "$T/proj"
allow_path() { assert_eq 0 "$(run_hook protect-config "$(json_write Write "$1")")" "Write allows: $1"; }
allow_path "$T/proj/settings.json"
allow_path "$T/proj/.claude/commands/x.md"
allow_path "$T/proj/.claude/notes.json"

echo "4. directory targets"
deny_cmd 'rm -rf ~/.claude'
deny_cmd 'rm -rf $HOME/.claude/'
deny_cmd 'rm -rf ~'
if is_windows; then skip "rm -rf /: the root is the drive of the current directory (the runner keeps its workspace and temp on different drives), so the kit home may not be under it"; else deny_cmd 'rm -rf /'; fi
deny_cmd 'chmod -R 777 ~/.claude'
deny_cmd 'cp evil.conf ~/.claude/kit/'
deny_cmd 'cp evil.conf ~/.claude/kit'
deny_cmd 'mv notes.txt ~/.claude/kit'
deny_cmd 'cp -r work ~/.claude/'
deny_cmd 'mv x ~/.claude/plugins'
deny_cmd 'cp kit.conf /tmp/elsewhere/'
deny_cmd 'tar xf a.tar -C ~/.claude/kit'
deny_cmd 'mkdir -p ~/.claude/kit/hooks'
mkdir -p "$T/dest"
deny_cmd 'cp /dev/null ~/.claude/kit/state'
mkdir -p "$T/p2/.claude"; : > "$T/work/settings.json"
deny_cmd 'cp settings.json ../p2/.claude/'
deny_cmd 'cp settings.json ../p2/.claude' "$T/work"
allow_cmd 'cp notes.txt ../dest/'
allow_cmd 'mv notes.txt ../dest'
allow_cmd 'rm -rf ../dest'
allow_cmd 'rm -rf ~/projects/old'
allow_cmd 'mkdir -p ~/.claude/skills/new'
allow_cmd 'cp notes.txt ~/.claude/projects/'
allow_cmd 'ls -la ~/.claude'

echo "5. more write redirections"
deny_cmd 'echo x >| ~/.claude/kit/kit.conf'
deny_cmd 'cat <> ~/.claude/kit/kit.conf'
deny_cmd 'exec 3> ~/.claude/kit/kit.conf'
deny_cmd 'exec 3>~/.claude/settings.json'
deny_cmd 'exec 3<> ~/.claude/kit/kit.conf'
deny_cmd 'exec > ~/.claude/kit/kit.conf'
deny_cmd 'echo x >& ~/.claude/kit/kit.conf'
deny_cmd 'echo x &>> ~/.claude/settings.json'
deny_cmd 'echo x 2> ~/.claude/kit/kit.conf'
deny_cmd '{ echo x; } > ~/.claude/kit/kit.conf'
deny_cmd 'echo x >> ~/.claude'
allow_cmd 'exec 3> /tmp/lockfile'
allow_cmd 'echo x >| /tmp/f'
allow_cmd 'ls 2>&1 | head'
allow_cmd 'cat < ~/.claude/settings.json'
allow_cmd 'echo x > /dev/null 2>&1'

finish

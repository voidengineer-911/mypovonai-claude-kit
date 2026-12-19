#!/usr/bin/env bash
# install.sh / uninstall.sh against a throwaway HOME (never the real ~/.claude).
. "$(dirname "$0")/lib.sh"
# lib.sh already points HOME at a temp dir; double-check before touching anything
case "$HOME" in "$T"/*) ;; *) echo "refusing: HOME is not the sandbox"; exit 1 ;; esac
S="$HOME/.claude/settings.json"; K="$HOME/.claude/kit"
count_hooks() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sum(1 for ev in d.get("hooks",{}).values() for g in ev for h in g["hooks"] if "/kit/hooks/" in h["command"]))' "$S"; }
count_other() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sum(1 for ev in d.get("hooks",{}).values() for g in ev for h in g["hooks"] if "/kit/hooks/" not in h["command"]))' "$S"; }

echo "fresh install (no settings.json yet)"
assert_exit 0 "install.sh succeeds" bash "$ROOT/install.sh"
assert_eq 15 "$(count_hooks)" "15 hook entries wired (14 hooks; protect-config on two matchers)"
assert_eq 1 "$(grep -c "/kit/hooks/block-destructive.sh" "$S")" "block-destructive is wired"
assert_file "$K/bin/new-task-worktree.sh" "bin copied"
assert_file "$K/lib/kit-config.sh" "lib copied"
assert_file "$K/hooks/block-no-verify.sh" "hooks copied"
assert_file "$K/kit.conf" "kit.conf created"
if is_windows; then assert_eq 14 "$(find "$HOME/.claude/skills" -maxdepth 2 -name .kit-copy | wc -l | tr -d ' ')" "14 skills installed (copied, marked with .kit-copy)"; else assert_eq 14 "$(find "$HOME/.claude/skills" -maxdepth 1 -type l | wc -l | tr -d ' ')" "14 skills linked"; fi
assert_file "$HOME/.claude/skills/blast-radius/SKILL.md" "a linked skill resolves"
assert_exit 0 "settings.json is valid JSON" python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$S"
echo "# my edit" >> "$K/kit.conf"

echo "idempotent re-install"
assert_exit 0 "second install succeeds" bash "$ROOT/install.sh"
assert_eq 15 "$(count_hooks)" "still exactly 15 entries (no duplicates)"
assert_contains "$(cat "$K/kit.conf")" "# my edit" "a user-edited kit.conf is not overwritten"

echo "the installed tools run from the installed location"
assert_exit 0 "installed workspace-hygiene --help" bash "$K/bin/workspace-hygiene.sh" --help
assert_eq 2 "$(printf '%s' "$(json_bash 'git add -A')" | bash "$K/hooks/block-git-add-all.sh" >/dev/null 2>&1; echo $?)" "installed hook blocks git add -A"

echo "uninstall preserves everything that is not ours"
python3 -I - "$S" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["theme"] = "dark"
d["hooks"].setdefault("PreToolUse", []).append({"matcher": "Bash", "hooks": [{"type": "command", "command": "echo mine"}]})
json.dump(d, open(sys.argv[1], "w"))
PY
mkdir -p "$HOME/.claude/skills/own-skill"
assert_exit 0 "uninstall.sh succeeds" bash "$ROOT/uninstall.sh"
assert_eq 0 "$(count_hooks)" "all kit hook entries removed"
assert_eq 1 "$(count_other)" "the user's own hook entry is kept"
assert_eq dark "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["theme"])' "$S")" "unrelated settings are kept"
assert_eq 0 "$(find "$HOME/.claude/skills" -maxdepth 1 -type l | wc -l | tr -d ' ')" "skill links removed"
assert_file "$HOME/.claude/skills/own-skill" "the user's own skill is untouched"
assert_no_file "$K/bin" "bin removed"
assert_file "$K/kit.conf" "kit.conf kept without --purge"
assert_exit 0 "settings.json backups were written" sh -c "ls \"$HOME\"/.claude/settings.json.kit-backup-* >/dev/null"

echo "install into an existing settings.json keeps its content; refuses bad JSON"
echo '{"model":"opus","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"echo theirs"}]}]}}' > "$S"
assert_exit 0 "install over existing settings" bash "$ROOT/install.sh"
assert_eq 1 "$(count_other)" "their hook survives next to ours"
assert_eq opus "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["model"])' "$S")" "their other settings survive"
bash "$ROOT/uninstall.sh" --purge >/dev/null 2>&1
assert_no_file "$K" "--purge removes the kit directory"
echo '{ not json' > "$S"; cp "$S" "$T/bad.json"
assert_exit 1 "install refuses invalid JSON" bash "$ROOT/install.sh"
assert_eq "$(cat "$T/bad.json")" "$(cat "$S")" "invalid settings.json left byte-for-byte untouched"

echo "dry run writes nothing"
rm -rf "$HOME/.claude"
assert_exit 0 "install --dry-run" bash "$ROOT/install.sh" --dry-run
assert_no_file "$HOME/.claude/kit/bin" "dry run copied nothing"
assert_no_file "$S" "dry run wrote no settings"


echo "symlinked settings.json stays a symlink; mode preserved"
if is_windows; then skip "a symlinked settings.json and file modes: Git Bash cannot make real symlinks without developer mode and has no POSIX modes (the installer copies skills there instead)"; else
rm -rf "$HOME/.claude"; mkdir -p "$HOME/.claude" "$T/dotfiles"
echo '{"model":"opus"}' > "$T/dotfiles/settings.json"; chmod 640 "$T/dotfiles/settings.json"
ln -s "$T/dotfiles/settings.json" "$S"
assert_exit 0 "install with a symlinked settings.json" bash "$ROOT/install.sh"
assert_eq link "$([ -L "$S" ] && echo link || echo file)" "settings.json is still a symlink"
assert_eq "$T/dotfiles/settings.json" "$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$S")" "it still points at the dotfiles copy"
assert_eq 15 "$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sum(1 for ev in d["hooks"].values() for g in ev for h in g["hooks"]))' "$T/dotfiles/settings.json")" "hooks were written to the TARGET"
assert_eq 640 "$(stat -c %a "$T/dotfiles/settings.json" 2>/dev/null || stat -f %Lp "$T/dotfiles/settings.json")" "file mode 640 preserved"
assert_exit 0 "uninstall with a symlinked settings.json" bash "$ROOT/uninstall.sh"
assert_eq link "$([ -L "$S" ] && echo link || echo file)" "still a symlink after uninstall"
assert_eq 640 "$(stat -c %a "$T/dotfiles/settings.json" 2>/dev/null || stat -f %Lp "$T/dotfiles/settings.json")" "mode still 640"
assert_eq opus "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["model"])' "$T/dotfiles/settings.json")" "their settings intact"
fi

echo "KIT_DISABLED_HOOKS in install"
rm -rf "$HOME/.claude"; mkdir -p "$HOME/.claude"
KIT_DISABLED_HOOKS="block-stash-pop,protect-config" bash "$ROOT/install.sh" >/dev/null 2>&1
assert_eq 12 "$(count_hooks)" "two disabled hooks are left out (15 entries - 3)"
assert_eq 0 "$(grep -c 'block-stash-pop' "$S")" "block-stash-pop not wired"
bash "$ROOT/install.sh" >/dev/null 2>&1
assert_eq 15 "$(count_hooks)" "re-install without the variable wires them again"
KIT_DISABLED_HOOKS="block-no-verify" bash "$ROOT/install.sh" >/dev/null 2>&1
assert_eq 14 "$(count_hooks)" "re-install with a hook disabled removes its entry"
KIT_DISABLED_HOOKS="block-destructive" bash "$ROOT/install.sh" >/dev/null 2>&1
assert_eq 0 "$(grep -c "block-destructive" "$S")" "block-destructive can be disabled like any guard"

echo "preflight leaves a working installation untouched"
printf 'keep me\n' > "$K/bin/preflight-marker"
cp "$S" "$T/settings.valid"
printf '{ invalid JSON' > "$S"
assert_exit 1 "invalid settings stop installation" bash "$ROOT/install.sh"
assert_file "$K/bin/preflight-marker" "failed validation preserved the prior installed files"
assert_eq '{ invalid JSON' "$(cat "$S")" "failed validation preserved settings"
cp "$T/settings.valid" "$S"
cp "$ROOT/install.sh" "$K/install.sh"
assert_exit 1 "installer refuses to use the installed kit as its own source" bash "$K/install.sh"
assert_file "$K/bin/preflight-marker" "self-install left the existing kit intact"

finish

#!/usr/bin/env bash
# claude-hook: PreToolUse
# block-git-add-all.sh - PreToolUse guard. Deny `git add` forms that stage the whole tree.
#
# WHY: "git add specific paths" protects nested repos and untracked sensitive files.
# A rule only in CLAUDE.md is a preference, not a gate. Commands are split like the shell does (newlines, ; && || |,
# subshells, VAR=1 prefixes, wrappers such as sudo/xargs, /usr/bin/git, and the inner commands of bash -c / eval /
# $(...)) and tokens are compared for EQUALITY, so `git commit -m "no git add -A"` and `git add ./src/file.ts` stay legal.
#
# Denied: -A / --all and its abbreviations (--a, --al), --no-ignore-removal (git's other name for --all), and any
# pathspec that names the whole tree or a parent of it: `.`, `./`, `*`, `./*`, `:/`, `:/*`, `:(top)`, `..`, `../*`,
# `src/..`, and a pathspec list made only of exclusions (`git add ':!secret.env'` stages everything else).
# Not denied: `git add -u` and `git commit -a` / `-am`. They stage only files git already tracks, so they cannot pick
# up an untracked secret or a nested repo, which is what this guard is for.
#
# stdin: Claude Code PreToolUse payload. exit 0 = allow, exit 2 = deny (stderr shown).
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
payload="$(cat 2>/dev/null || true)"
printf '%s' "$payload" | python3 -I -c '
import json, os, sys
sys.path.insert(0, os.environ["KIT_LIB"])
import kitcmd
try:
    d = json.load(sys.stdin)
    if d.get("tool_name") != "Bash":
        sys.exit(0)
    cmd = (d.get("tool_input") or {}).get("command") or ""
    segs = kitcmd.segments(cmd)
except Exception:
    sys.exit(0)

def deny(what):
    print("[block-git-add-all] Denied: `" + cmd.strip()[:160] + "`\n"
          "  " + what + " stages the whole tree. git add specific paths, never -A / . / * / :/\n"
          "  (nested repos + untracked sensitive files). `git add -u` stages tracked files only.", file=sys.stderr)
    sys.exit(2)

for seg in segs:
    g = kitcmd.git(seg)
    if not g or g[1] != "add":
        continue
    specs, excludes, opts_done, skip = [], 0, False, False
    for a in g[2]:
        if skip:
            skip = False; continue
        if not opts_done and a == "--":
            opts_done = True; continue
        if not opts_done and a.startswith("--"):
            if kitcmd.long_opt(a, "--all", 3):
                deny(a)
            if kitcmd.long_opt(a, "--no-ignore-removal", 13):
                deny(a + " (= --all)")
            if a in ("--chmod", "--pathspec-from-file"):
                skip = True
            continue
        if not opts_done and a.startswith("-") and a != "-":
            if "A" in kitcmd.short_flags(a):
                deny("-A")
            continue
        w = kitcmd.whole_tree_pathspec(a)
        if w == "exclude":
            excludes += 1
        elif w:
            deny("`" + a + "`")
        else:
            specs.append(a)
    if excludes and not specs:
        deny("a pathspec of exclusions only")
sys.exit(0)
'

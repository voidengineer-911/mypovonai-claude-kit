#!/usr/bin/env bash
# claude-hook: PreToolUse
# block-destructive.sh - PreToolUse guard. Deny the commands that destroy work with no undo.
#
# WHY: an agent that "cleans up" with a force-push, a hard reset or an rm -rf of the wrong directory deletes work
# that exists nowhere else (another session's commits, uncommitted edits, ignored .env files). Each of these has a
# safe form that does the same job; the deny message names it.
#
# Denied                                                     Safer form the message suggests
#   git push --force / -f / --forc... / +refspec / --mirror   git push --force-with-lease (allowed, as is
#                                                             --force-if-includes)
#   git reset --hard (and --har, --h: git accepts both)       commit or `git stash push -u -m <tag>` first;
#                                                             git reset --keep <ref> / --soft / --mixed
#   git checkout -f / --force, git switch -f /                commit or stash first, then switch
#     --discard-changes
#   git checkout [<ref>] [--] . and git restore . (any        git restore <path> for the files you mean;
#     whole-tree pathspec: . ./ * :/ :/* ..)                  git restore --staged . (index only) is allowed
#   git clean -f together with -d, -x or -X                   git clean -n -d to preview, then remove named paths
#                                                             (a dry run -n and plain `git clean -f` are allowed)
#   rm -r / -R / --recursive (any flag order) whose target    rm -rf ./node_modules: name the subdirectory
#     is /, a top-level directory (/tmp, /usr, /etc...),
#     your home or a parent of it, the current or starting
#     directory or a parent of it (., .., *, ./*, .*), the
#     repository root or a parent of it, or a .git directory
#
# Targets are resolved against `cwd` (following `cd X &&`), with $HOME/~ and variables assigned earlier in the same
# command expanded. A variable the hook cannot see is ALSO tried as empty, because that is what the shell does with
# an unset one: `rm -rf "$BUILD_DIR/"` is `rm -rf /` when BUILD_DIR is unset.
# Commands inside `bash -c`, `sh -c`, `eval`, `sudo`, `xargs`, heredocs fed to a shell and $(...) are checked too.
#
# Not covered: `find ... -delete`, `find -exec rm`, a script file, `python -c`. These hooks are guard rails against
# common agent mistakes, not a sandbox.
#
# Switch it off like any guard: KIT_DISABLED_HOOKS=block-destructive (kit.conf or the environment).
# stdin: Claude Code PreToolUse payload. exit 0 = allow, exit 2 = deny (stderr shown).
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
payload="$(cat 2>/dev/null || true)"
printf '%s' "$payload" | python3 -I -c '
import json, os, subprocess, sys
sys.path.insert(0, os.environ["KIT_LIB"])
import kitcmd
try:
    d = json.load(sys.stdin)
    if d.get("tool_name") != "Bash":
        sys.exit(0)
    cmd = (d.get("tool_input") or {}).get("command") or ""
    cmds = kitcmd.parse(cmd)
except Exception:
    sys.exit(0)
cwd = d.get("cwd") or os.getcwd()
START = os.path.realpath(cwd)                          # where the session works; a later `cd` does not unprotect it
HOME = os.path.realpath(os.path.expanduser("~"))

def deny(what, instead):
    print("[block-destructive] Denied: `" + cmd.strip()[:160] + "`\n"
          "  " + what + "\n"
          "  Safer: " + instead + "\n"
          "  If this really is what is wanted, ask the human to run it themselves.", file=sys.stderr)
    sys.exit(2)

def resolve(base, p):
    p = os.path.expanduser(p)
    return os.path.normpath(p if os.path.isabs(p) else os.path.join(base, p))

def contains(outer, inner):
    """True when inner is outer or lies below it."""
    return inner == outer or inner.startswith(outer.rstrip("/") + "/")

_top = {}
def repo_top(where):
    if where not in _top:
        try:
            r = subprocess.run(["git", "-C", where, "rev-parse", "--show-toplevel"], capture_output=True, text=True, timeout=5)
            _top[where] = os.path.realpath(r.stdout.strip()) if r.returncode == 0 and r.stdout.strip() else ""
        except Exception:
            _top[where] = ""
    return _top[where]

def top_level(p):
    """True for a directory directly under / (/tmp, /usr, /etc, /home, /Users...). macOS keeps /tmp, /var and /etc
    as links into /private, so /private/<x> counts too."""
    return os.path.dirname(p) == "/" or os.path.dirname(p) == "/private"

def rm_danger(target, variables):
    env = dict(os.environ); env.update(variables)
    forms = [kitcmd.expand(target, env)]
    empty = kitcmd.expand(target, env, unknown="")
    if empty != forms[0]:
        forms.append(empty)                            # an unset variable expands to nothing
    for v in forms:
        if v == "":
            continue
        base = v
        while True:                                    # X/* and X/.* delete everything in X: judge X
            if base in ("*", ".*"):
                base = "."; break
            if base.endswith("/*") or base.endswith("/.*"):
                base = base.rsplit("/", 1)[0] or "/"; continue
            break
        p = resolve(cwd, base)
        r = os.path.realpath(p)
        here = os.path.realpath(cwd)
        if r == "/" or p == "/":
            return "the filesystem root"
        if (top_level(p) or top_level(r)) and os.path.lexists(p):   # a missing /build is nothing to delete
            return "a top-level system directory"
        if contains(r, HOME):
            return "your home directory" + ("" if r == HOME else " (a parent of it)")
        for w in dict.fromkeys((here, START)):
            if contains(r, w):
                return "the current directory" + ("" if r == w else " (a parent of it)")
        for w in dict.fromkeys((here, START)):
            top = repo_top(w)
            if top and contains(r, top):
                return "the repository root" + ("" if r == top else " (a parent of it)")
        if os.path.basename(r) == ".git":
            return "a .git directory (the repository history)"
    return None

def check_rm(args, variables):
    recursive, targets, done = False, [], False
    for a in args:
        if not done and a == "--":
            done = True; continue
        if not done and a.startswith("--"):
            if kitcmd.long_opt(a, "--recursive", 3):
                recursive = True
            continue
        if not done and a.startswith("-") and a != "-":
            if kitcmd.short_flags(a) & {"r", "R"}:
                recursive = True
            continue
        targets.append(a)
    if not recursive:
        return
    for t in targets:
        why = rm_danger(t, variables)
        if why:
            deny("rm -r on " + why + " (`" + t + "`). There is no undo.",
                 "delete the specific subdirectory you mean, for example `rm -rf ./node_modules`.")

def check_git(sub, rest):
    if sub == "push":
        skip = False
        for a in rest:
            if skip:
                skip = False; continue
            if a in ("-o", "--push-option", "--repo", "--receive-pack", "--exec"):
                skip = True; continue
            if a.startswith("--"):
                if kitcmd.long_opt(a, "--force", 3):
                    deny("`git push " + a + "` overwrites the remote branch and can delete other people\x27s commits.",
                         "`git push --force-with-lease` (refuses if the remote moved since you fetched).")
                if a == "--mirror":
                    deny("`git push --mirror` force-updates and deletes every ref on the remote.",
                         "push the branches you mean by name; use --force-with-lease if one must be rewritten.")
            elif a.startswith("-") and a != "-":
                if "f" in kitcmd.short_flags(a, "o"):
                    deny("`git push -f` overwrites the remote branch and can delete other people\x27s commits.",
                         "`git push --force-with-lease` (refuses if the remote moved since you fetched).")
            elif a.startswith("+"):
                deny("a `+` refspec (`" + a + "`) is a force-push of that ref.",
                     "`git push --force-with-lease <remote> <ref>` instead of `+<ref>`.")
    elif sub == "reset":
        for a in rest:
            if a == "--":
                break
            if kitcmd.long_opt(a, "--hard", 3):
                deny("`git reset --hard` throws away uncommitted changes (and, with a ref, commits) with no undo.",
                     "commit or `git stash push -u -m <tag>` first; `git reset --keep <ref>` refuses to drop local "
                     "changes; `--soft` / `--mixed` keep the files.")
    elif sub in ("checkout", "switch"):
        valued = "bBc" if sub == "switch" else "bB"
        force, pos, done, skip = False, [], False, False
        for a in rest:
            if skip:
                skip = False; continue
            if not done and a == "--":
                done = True; continue
            if not done and a.startswith("--"):
                if kitcmd.long_opt(a, "--force", 3) or kitcmd.long_opt(a, "--discard-changes", 4):
                    force = True
                if a in ("--orphan", "--conflict", "--pathspec-from-file", "--create", "--force-create"):
                    skip = True
                continue
            if not done and a.startswith("-") and a != "-":
                fl = kitcmd.short_flags(a, valued)
                if "f" in fl:
                    force = True
                if fl & set(valued) and a[-1] in valued:
                    skip = True                        # -b <name>: the next token is the name, not a pathspec
                continue
            pos.append(a)
        if force:
            deny("`git " + sub + " --force` discards every uncommitted change in the working tree.",
                 "commit or `git stash push -u -m <tag>` first, then " + sub + " normally.")
        if sub == "checkout" and any(kitcmd.whole_tree_pathspec(p) is True for p in pos):
            deny("`git checkout ... .` overwrites every uncommitted change in the tree with no undo.",
                 "`git restore <path>` for the files you mean, or `git stash push -u -m <tag>` to keep them.")
    elif sub == "restore":
        staged = worktree = False
        pos, done, skip = [], False, False
        for a in rest:
            if skip:
                skip = False; continue
            if not done and a == "--":
                done = True; continue
            if not done and a.startswith("--"):
                staged |= kitcmd.long_opt(a, "--staged", 4)
                worktree |= kitcmd.long_opt(a, "--worktree", 3)
                if a in ("--source", "--pathspec-from-file"):
                    skip = True
                continue
            if not done and a.startswith("-") and a != "-":
                fl = kitcmd.short_flags(a, "s")
                staged |= "S" in fl
                worktree |= "W" in fl
                if a.endswith("s") and "s" in fl:
                    skip = True
                continue
            pos.append(a)
        if staged and not worktree:
            return                                     # index only: the files on disk are untouched
        if any(kitcmd.whole_tree_pathspec(p) is True for p in pos):
            deny("`git restore .` overwrites every uncommitted change in the tree with no undo.",
                 "`git restore <path>` for the files you mean (`git restore --staged .` only unstages and is allowed).")
    elif sub == "clean":
        flags, dry = set(), False
        for a in rest:
            if a == "--":
                break
            if a.startswith("--"):
                if kitcmd.long_opt(a, "--force", 3):
                    flags.add("f")
                if kitcmd.long_opt(a, "--dry-run", 3):
                    dry = True
                continue
            flags |= kitcmd.short_flags(a, "e")
        if dry or "n" in flags:
            return
        if "f" in flags and flags & {"d", "x", "X"}:
            deny("`git clean -f` with -d/-x/-X deletes untracked directories and ignored files (.env, local config, "
                 "build caches) with no undo.",
                 "`git clean -n -d` to preview, then remove the specific paths.")

variables = {}
for c in cmds:
    kitcmd.set_vars(c, variables)
    seg = c.tokens
    if not seg:
        continue
    if seg[0] == "cd" and len(seg) > 1:
        cwd = resolve(cwd, kitcmd.expand(seg[1], variables))
        continue
    if kitcmd.prog(seg) == "rm":
        check_rm(seg[1:], variables)
        continue
    g = kitcmd.git(seg)
    if g:
        check_git(g[1], g[2])
sys.exit(0)
'

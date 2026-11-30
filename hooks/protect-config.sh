#!/usr/bin/env bash
# claude-hook: PreToolUse
# protect-config.sh - PreToolUse guard with two jobs. Deny:
#
#  1. Edits to an EXISTING gate config (lint, format, tsconfig, test runner, secret scanner, git hooks, .gitignore).
#     WHY: the cheapest way for an agent to turn a red run green is to widen the rule that made it red. Creating a
#     config that does not yet exist stays allowed; only WEAKENING something already in place is denied.
#
#  2. Any attempt, by tool or by shell, to touch the files that switch the guards off or change what they run:
#       - any file named kit.conf, $KIT_CONF, and anything under ~/.claude/kit/
#       - every settings*.json inside a .claude directory (user ~/.claude and any project): hook registrations,
#         disableAllHooks, enabledPlugins. No content filter: EVERY agent write is denied.
#       - ~/.claude/plugins/ (the installed plugin copy of these very scripts)
#     Names are compared case-insensitively (macOS volumes are), after resolving symlinks and `..`.
#     Denied whether the file exists or not. Covers Edit/Write/MultiEdit/NotebookEdit and Bash: redirections
#     (> >> >| &> >& <> and `exec 3>file`), tee, cp, mv, install, ln, rm, mkdir, touch, chmod, truncate, dd of=, rsync,
#     tar, unzip, curl, wget, sed -i, perl -i, editors. Also denied: a writer aimed at ~/.claude itself, at a parent of
#     it, or at any directory that contains a protected path (`rm -rf ~/.claude`, `cp x ~/.claude/kit/`), and a
#     copy/move into a directory whose resulting name would be protected.
#     A human changes these files by hand, outside Claude Code.
#
#  FAIL CLOSED: when the command cannot be parsed (for example an unbalanced quote), the hook denies if the raw text
#  mentions a protected name (.claude/settings, .claude/kit, kit.conf, .claude/plugins; case-insensitive), else allows.
#
#  These hooks are guard rails against common agent mistakes, not a sandbox against a deliberately malicious agent:
#  a script, `python -c`, or a command built at run time is not inspected.
#
# stdin: Claude Code PreToolUse payload. exit 0 = allow, exit 2 = deny.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
payload="$(cat 2>/dev/null || true)"
printf '%s' "$payload" | python3 -I -c '
import fnmatch, json, os, re, sys
sys.path.insert(0, os.environ["KIT_LIB"])
import kitcmd

try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
tool = d.get("tool_name")
ti = d.get("tool_input") or {}
cwd = d.get("cwd") or os.getcwd()
HOME = kitcmd.native(os.environ.get("HOME") or os.path.expanduser("~"))   # Windows Python ignores $HOME in expanduser
CLAUDE = os.path.realpath(os.path.join(HOME, ".claude"))
KITDIR = os.path.realpath(os.path.join(HOME, ".claude", "kit"))
PLUGINS = os.path.realpath(os.path.join(HOME, ".claude", "plugins"))
KIT_CONF = os.environ.get("KIT_CONF") or ""
SETTINGS = re.compile(r"settings(\.[a-z0-9_-]+)?\.json", re.I)

def lc(p):
    return p.lower()          # always case-insensitive: a superset of what a case-sensitive volume would deny

def norm(p, base):
    if p == "~" or p.startswith("~/"):
        p = HOME + p[1:]
    p = kitcmd.native(os.path.expandvars(os.path.expanduser(p)))
    if not os.path.isabs(p):
        p = os.path.join(base, p)
    return os.path.realpath(p)

def under(p, root):
    p, root = lc(p), lc(root)
    return p == root or p.startswith(root + os.sep)

# the exact things whose loss disables the guards (used to catch writers aimed at a directory that CONTAINS them)
ROOTS = [KITDIR, PLUGINS, os.path.join(CLAUDE, "settings.json"), os.path.join(CLAUDE, "settings.local.json")]
if KIT_CONF:
    ROOTS.append(norm(KIT_CONF, cwd))

def contains_protected(r):
    """True when r is a directory (or ancestor) that contains a protected path: ~/.claude, its parents, /."""
    rl = lc(r)
    return any(lc(x) == rl or lc(x).startswith(rl.rstrip(os.sep) + os.sep) for x in ROOTS)

def kit_protected(path, base, dirs_too=False):
    """Reason string when `path` is something agents must never write, else None."""
    if not path:
        return None
    r = norm(path, base)
    name = os.path.basename(r)
    if lc(name) == "kit.conf" or (KIT_CONF and lc(r) == lc(norm(KIT_CONF, base))):
        return "kit.conf"
    if under(r, KITDIR):
        return "~/.claude/kit"
    if under(r, PLUGINS):
        return "~/.claude/plugins"
    if SETTINGS.fullmatch(name) and lc(os.path.basename(os.path.dirname(r))) == ".claude":
        return ".claude/" + lc(name)
    if dirs_too and contains_protected(r):
        return "a directory that holds protected files"
    return None

def deny(msg):
    print("[protect-config] Denied: " + msg + "\n"
          "  Agents must not change the files that switch the guards off or change what they run.\n"
          "  A human edits kit.conf, ~/.claude/kit/ and the .claude/settings*.json files by hand, outside Claude Code.", file=sys.stderr)
    sys.exit(2)

# ---- file tools --------------------------------------------------------------------------------------------------
if tool in ("Edit", "Write", "NotebookEdit", "MultiEdit"):
    path = ti.get("file_path") or ti.get("notebook_path") or ""
    if not path:
        sys.exit(0)
    why = kit_protected(path, cwd)
    if why:
        deny("writing " + why)
    PROTECTED = [
        ".eslintrc", ".eslintrc.*", "eslint.config.*", ".prettierrc", ".prettierrc.*", "prettier.config.*",
        "biome.json", "biome.jsonc", ".ruff.toml", "ruff.toml", ".stylelintrc", ".stylelintrc.*",
        ".markdownlint.*", ".markdownlintrc", "tsconfig.json", "tsconfig.*.json", "vitest.config.*", "jest.config.*",
        ".gitleaks.toml", ".gitleaksignore", "lefthook.yml", ".pre-commit-config.yaml", ".gitignore",
    ]
    base = os.path.basename(path)
    if not any(fnmatch.fnmatch(base, p) for p in PROTECTED):
        sys.exit(0)
    try:
        os.stat(path)
        exists = True
    except FileNotFoundError:
        exists = False
    except OSError as e:
        print("[protect-config] Denied: cannot stat " + path + " (" + str(e.strerror) + "). "
              "Failing closed rather than assuming the file is absent.", file=sys.stderr)
        sys.exit(2)
    if not exists:
        sys.exit(0)  # creating a config is fine; weakening one is not
    print("[protect-config] Denied: editing an existing gate config - " + path + "\n"
          "  Weakening a gate to make a run pass is the failure this blocks. Fix the code the gate is objecting to.\n"
          "  If the config itself is genuinely wrong, change it in a separate commit that says so and is reviewed on its own merits.",
          file=sys.stderr)
    sys.exit(2)

# ---- Bash --------------------------------------------------------------------------------------------------------
if tool != "Bash":
    sys.exit(0)
cmd = ti.get("command") or ""
try:
    cmds = kitcmd.commands(cmd)
except Exception:
    # FAIL CLOSED: we cannot read the command, so judge the raw text
    # (broad on purpose: any unparseable command that mentions .claude or kit is denied)
    low = cmd.lower()
    for needle in (".claude", "kit"):
        if needle in low:
            deny("unparseable command that mentions " + needle)
    sys.exit(0)

WRITERS = {"tee", "cp", "mv", "install", "ln", "rm", "rmdir", "mkdir", "touch", "chmod", "chown", "truncate", "dd",
           "rsync", "sponge", "ex", "vi", "vim", "nvim", "nano", "emacs", "pico", "ed", "unlink", "shred",
           "tar", "unzip", "curl", "wget"}
COPIERS = {"cp", "mv", "install", "ln", "rsync"}      # last argument may be a DIRECTORY the sources land in
INPLACE = {"sed", "perl", "ruby", "awk", "gawk"}

for seg, redirs in cmds:
    if seg and seg[0] == "cd" and len(seg) > 1:
        cwd = norm(seg[1], cwd)
        continue
    for t in redirs:
        why = kit_protected(t, cwd, dirs_too=True)
        if why:
            deny("redirect into " + why)
    if not seg:
        continue
    prog = kitcmd.prog(seg)
    args = seg[1:]
    writer = prog in WRITERS
    if prog in INPLACE and any(a == "--in-place" or a.startswith("--in-place=") or (a.startswith("-") and not a.startswith("--") and "i" in a[1:]) for a in args):
        writer = True
    if not writer:
        continue
    cands = []
    for a in args:
        cand = a.split("=", 1)[1] if (prog == "dd" and a.startswith("of=")) else a
        if cand.startswith("-") and prog != "dd":
            continue
        cands.append(cand)
    for cand in cands:
        why = kit_protected(cand, cwd, dirs_too=True)
        if why:
            deny(prog + " on " + why)
    if prog in COPIERS and len(cands) >= 2:
        last = cands[-1]
        lr = norm(last, cwd)
        if last.endswith("/") or os.path.isdir(lr):
            for src in cands[:-1]:
                why = kit_protected(os.path.join(lr, os.path.basename(src.rstrip("/"))), cwd)
                if why:
                    deny(prog + " into a directory would create " + why)
sys.exit(0)
'

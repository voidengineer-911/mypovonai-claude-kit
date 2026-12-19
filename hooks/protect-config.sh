#!/usr/bin/env bash
# claude-hook: PreToolUse
# protect-config.sh - PreToolUse guard with two jobs. Deny:
#
#  1. Writes to an EXISTING gate config (lint, format, tsconfig, test runner, secret scanner, commit lint, git-hook
#     managers, .gitignore; the list is GATE_PATTERNS below) or to an existing git hook under .husky/ or .git/hooks/,
#     by file tool AND by shell: redirections, tee, sed -i / perl -i, cp/mv/ln/install/rsync onto it, mv/rm of it,
#     chmod (chmod -x .husky/pre-commit switches the hook off), truncate, dd of=, editors, `git rm` / `git mv`, and
#     `find ... -delete` whose start path is protected or whose -name/-path matches one.
#     WHY: the cheapest way for an agent to turn a red run green is to widen the rule that made it red. Creating a
#     config (or a new hook) that does not yet exist stays allowed; only WEAKENING something already in place is denied.
#     Copying a config somewhere else (`cp tsconfig.json /tmp/`) reads it and stays allowed.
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
#  Simple variables are followed: `D=~/.claude; echo x > $D/settings.json` and `export D=...` earlier in the same
#  command are expanded before a path is judged. Commands inside bash -c / sh -c / eval / heredocs fed to a shell /
#  $(...) are checked too (lib/kitcmd.py).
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

# ---- gate configs: one list for the file tools and the shell --------------------------------------------------------
GATE_PATTERNS = [
    ".eslintrc", ".eslintrc.*", "eslint.config.*", ".eslintignore", ".prettierrc", ".prettierrc.*", "prettier.config.*",
    ".prettierignore", "biome.json", "biome.jsonc", ".ruff.toml", "ruff.toml", ".stylelintrc", ".stylelintrc.*",
    "stylelint.config.*", ".markdownlint.*", ".markdownlintrc", ".flake8", ".pylintrc", "mypy.ini", ".golangci.yml",
    ".golangci.yaml", "tsconfig.json", "tsconfig.*.json", "jsconfig.json", "vitest.config.*", "vitest.workspace.*",
    "jest.config.*", "playwright.config.*", ".gitleaks.toml", ".gitleaksignore", "lefthook.yml", "lefthook.yaml",
    ".lefthook.yml", ".lefthook.yaml", ".pre-commit-config.yaml", ".lintstagedrc", ".lintstagedrc.*",
    "lint-staged.config.*", ".commitlintrc", ".commitlintrc.*", "commitlint.config.*", ".gitignore",
]
HOOK_DIRS_MSG = "Weakening a gate to make a run pass is the failure this blocks. Fix the code the gate is objecting to."

def lexical(p, base):
    p = os.path.expandvars(os.path.expanduser(p))
    return os.path.normpath(p if os.path.isabs(p) else os.path.join(base, p))

def gate_kind(p):
    """Why path p (lexical or resolved) is a gate, by name alone; None when it is not one."""
    name = os.path.basename(p)
    if any(fnmatch.fnmatch(name, g) for g in GATE_PATTERNS):
        return "gate config " + name
    parts = p.split(os.sep)
    for i, x in enumerate(parts):
        if x == ".husky":
            return "git hooks in .husky/"
        if x == ".git" and i + 1 < len(parts) and parts[i + 1] == "hooks":
            return "git hooks in .git/hooks/"
    return None

def gate_protected(path, base):
    """Reason when `path` is an EXISTING gate config, git hook or hook directory, else None. Both the path as
    written and its symlink-resolved target are judged by name. Raises OSError when existence cannot be told."""
    if not path:
        return None
    lex = lexical(path, base)
    kind = gate_kind(lex) or gate_kind(os.path.realpath(lex))
    if not kind:
        return None
    try:
        os.lstat(lex)
    except FileNotFoundError:
        return None                                    # creating a gate is fine; weakening one is not
    return "the existing " + kind

def deny_gate(what):
    print("[protect-config] Denied: " + what + "\n  " + HOOK_DIRS_MSG + "\n"
          "  If the config itself is genuinely wrong, change it in a separate commit that says so and is reviewed on its own merits.",
          file=sys.stderr)
    sys.exit(2)

# ---- file tools --------------------------------------------------------------------------------------------------
if tool in ("Edit", "Write", "NotebookEdit", "MultiEdit"):
    path = ti.get("file_path") or ti.get("notebook_path") or ""
    if not path:
        sys.exit(0)
    why = kit_protected(path, cwd)
    if why:
        deny("writing " + why)
    try:
        why = gate_protected(path, cwd)
    except OSError as e:
        print("[protect-config] Denied: cannot stat " + path + " (" + str(e.strerror) + "). "
              "Failing closed rather than assuming the file is absent.", file=sys.stderr)
        sys.exit(2)
    if why:
        deny_gate("editing " + why + " - " + path)
    sys.exit(0)

# ---- Bash --------------------------------------------------------------------------------------------------------
if tool != "Bash":
    sys.exit(0)
cmd = ti.get("command") or ""
try:
    parsed = kitcmd.parse(cmd)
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
NOT_GATE_WRITERS = {"mkdir", "touch"}                  # cannot weaken an existing gate config
FIND_NAME_TESTS = {"-name", "-iname", "-path", "-ipath", "-wholename", "-iwholename"}
FIND_EXEC = {"-exec", "-execdir", "-ok", "-okdir"}
KIT_SAMPLES = ["kit.conf", "settings.json", "settings.local.json"]

def gate(cand, what):
    try:
        why = gate_protected(cand, cwd)
    except OSError:
        why = "a gate config whose existence cannot be checked (" + cand + ")"
    if why:
        deny_gate(what + " " + why)

def chmod_weakens(mode):
    """True when a chmod mode can take a permission away (`-x`, `a=r`, `644`): chmod -x on a hook switches it off.
    Adding one (`+x`, `u+x`, `755`) cannot weaken a gate."""
    if mode.isdigit():
        return len(mode) < 3 or int(mode[-3]) & 1 == 0      # owner execute bit cleared
    return "-" in mode or "=" in mode

def find_writes(args):
    """True when a find command deletes or rewrites what it finds: -delete, or -exec/-ok of a writing program."""
    if "-delete" in args:
        return True
    for i, a in enumerate(args[:-1]):
        if a in FIND_EXEC:
            p = os.path.basename(args[i + 1])
            rest = args[i + 2:]
            if p in WRITERS - NOT_GATE_WRITERS or (p in INPLACE and any(x.startswith("-") and "i" in x for x in rest[:3])):
                return True
    return False

def name_matches(test, pat, name, printed):
    subject = printed if "path" in test else name
    if test.startswith("-i"):
        return fnmatch.fnmatch(subject.lower(), pat.lower())
    return fnmatch.fnmatchcase(subject, pat)

def check_find(args):
    """find ... -delete / -exec rm|sed -i|...: deny when a start path is protected, when it holds protected files and
    no name test narrows it, or when a name test picks a protected file."""
    if not find_writes(args):
        return
    starts = []
    for a in args:
        if a.startswith("-") or a in ("!", "(", ")"):
            break
        starts.append(a)
    starts = starts or ["."]
    tests = [(a, args[i + 1]) for i, a in enumerate(args[:-1]) if a in FIND_NAME_TESTS]
    for st in starts:
        stx = kitcmd.expand(st, variables)
        why = kit_protected(stx, cwd)
        if why:
            deny("find -delete/-exec inside " + why)
        gate(stx, "find -delete/-exec on")
        top = norm(stx, cwd)
        if contains_protected(top):                    # e.g. find ~ ...: does a name test reach the kit files?
            reach = not tests
            for r in ROOTS:
                if not under(r, top):
                    continue
                printed = st.rstrip("/") + r[len(top.rstrip(os.sep)):]
                for t, pat in tests:
                    for nm in [os.path.basename(r)] + KIT_SAMPLES:
                        if name_matches(t, pat, nm, printed if nm == os.path.basename(r) else os.path.join(printed, nm)):
                            reach = True
            if reach:
                deny("find -delete/-exec over a directory that holds protected files (" + st + ")")
        lex = lexical(stx, cwd)
        try:
            entries = os.listdir(lex)
        except OSError:
            entries = []
        for t, pat in tests:
            if not any(ch in pat for ch in "*?[") and "path" not in t and gate_kind(pat):
                deny_gate("find " + t + " " + pat + " with -delete/-exec would reach the gate config " + pat + " anywhere below")
            for e in entries:
                full = os.path.join(lex, e)
                if name_matches(t, pat, e, os.path.join(st.rstrip("/"), e)):
                    gate(full, "find " + t + " " + pat + " would reach")

variables = {}
for c in parsed:
    kitcmd.set_vars(c, variables)
    seg = [kitcmd.expand(t, variables) for t in c.tokens]
    redirs = [kitcmd.expand(t, variables) for t in c.redirs]
    if seg and seg[0] == "cd" and len(seg) > 1:
        cwd = norm(seg[1], cwd)
        continue
    for t in redirs:
        why = kit_protected(t, cwd, dirs_too=True)
        if why:
            deny("redirect into " + why)
        gate(t, "redirect into")
    if not seg:
        continue
    prog = kitcmd.prog(seg)
    args = seg[1:]
    if prog == "find":
        check_find(args)
        continue
    g = kitcmd.git(seg)
    if g and g[1] in ("rm", "mv"):                     # git rm / git mv remove the file from disk too
        if "--cached" in g[2]:
            continue                                   # index only: the file stays on disk
        for a in g[2]:
            if not a.startswith("-"):
                why = kit_protected(a, cwd, dirs_too=True)
                if why:
                    deny("git " + g[1] + " of " + why)
                gate(a, "git " + g[1] + " of")
        continue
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
    # gate configs: a copier writes only its destination (its sources are read), mv also removes its sources
    if prog in NOT_GATE_WRITERS:
        pass
    elif prog == "chmod":
        rest = [a for a in args if not (a.startswith("--") or a in ("-R", "-v", "-c", "-f", "-h"))]
        mode = rest[0] if rest else ""                 # `-x` is a MODE here, not an option
        if chmod_weakens(mode):
            for cand in rest[1:]:
                gate(cand, "chmod " + mode + " on")
    elif prog in COPIERS and len(cands) >= 2:
        for i, cand in enumerate(cands):
            if i == len(cands) - 1:
                gate(cand, prog + " onto")
            elif prog == "mv":
                gate(cand, "mv of")
    else:
        for cand in cands:
            gate(cand, prog + " on")
    if prog in COPIERS and len(cands) >= 2:
        last = cands[-1]
        lr = norm(last, cwd)
        if last.endswith("/") or os.path.isdir(lr):
            for src in cands[:-1]:
                landed = os.path.join(lr, os.path.basename(src.rstrip("/")))
                why = kit_protected(landed, cwd)
                if why:
                    deny(prog + " into a directory would create " + why)
                gate(landed, prog + " into a directory would overwrite")
sys.exit(0)
'

#!/usr/bin/env python3
"""dead_gate.py - logic behind bin/kit-dead-gate-detect. argv: <ndirs> <dir>... <settings-file>...  env: IGNORE."""
import json
import os
import re
import shutil
import sys

n = int(sys.argv[1])
dirs = sys.argv[2:2 + n]
settings = sys.argv[2 + n:]
ignore = set(os.environ.get("IGNORE", "").split())
SKIP = {".git", "node_modules", "_worktrees", "dist", "build", ".next", "__pycache__"}
BUILTINS = set("cd echo printf test read eval exec set unset export source type command builtin trap wait kill".split())

scripts, workflows = [], []
for d in dirs:
    for dp, dn, fn in os.walk(d):
        dn[:] = [x for x in dn if x not in SKIP]
        for f in fn:
            p = os.path.join(dp, f)
            norm = p.replace(os.sep, "/")
            if f.endswith(".sh"):
                scripts.append(p)
            elif f.endswith((".yml", ".yaml")) and "/.github/workflows/" in norm:
                workflows.append(p)
            elif os.path.dirname(norm).endswith("/bin") and f.startswith("kit"):
                scripts.append(p)


def read(p):
    try:
        with open(p, encoding="utf-8", errors="replace") as fh:
            return fh.read().split("\n")
    except OSError:
        return []


def code_part(line):
    """the line without a trailing shell comment (a # after whitespace/operator, outside quotes)"""
    out, q = [], None
    for i, c in enumerate(line):
        if q:
            out.append(c)
            if c == q:
                q = None
        elif c in "\"'":
            q = c
            out.append(c)
        elif c == "#" and (i == 0 or line[i - 1] in " \t;&|()"):
            break
        else:
            out.append(c)
    return "".join(out)


if not scripts and not workflows:
    print("kit dead-gate-detect: nothing to scan under %s. This is not a clean result." % ", ".join(dirs), file=sys.stderr)
    sys.exit(2)

findings = []
texts = {p: read(p) for p in scripts}

# functions defined anywhere in the scanned scripts are not external tools
funcs = set()
FDEF = re.compile(r"^\s*(?:function\s+)?([A-Za-z_][A-Za-z0-9_-]*)\s*\(\)")
for lines in texts.values():
    for ln in lines:
        m = FDEF.match(ln)
        if m:
            funcs.add(m.group(1))

# 1. guards on a tool that is not installed: the check fails OPEN (skips)
GUARD = re.compile(r"command\s+-v\s+([A-Za-z0-9_.+-]+)")
seen = set()
for p, lines in texts.items():
    if "/tests/" in p.replace(os.sep, "/"):
        continue
    for i, ln in enumerate(lines, 1):
        for m in GUARD.finditer(code_part(ln)):
            b = m.group(1)
            if b in ignore or b in funcs or b in BUILTINS or shutil.which(b):
                continue
            if (b, p) in seen:
                continue
            seen.add((b, p))
            findings.append("guard-missing-tool %s:%d `command -v %s` guards a tool that is not installed: the check is silently skipped" % (p, i, b))

# 2. declared hooks that nothing registers; 3. PreToolUse hooks that can never deny
registered = {}  # event -> set(basenames)


def walk_hooks(obj, event=None):
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k == "hooks" and isinstance(v, dict):
                for ev, groups in v.items():
                    walk_hooks(groups, ev)
            else:
                walk_hooks(v, event)
        cmd = obj.get("command")
        if isinstance(cmd, str) and event:
            for tok in re.findall(r"[^\s\"']+", cmd):
                registered.setdefault(event, set()).add(os.path.basename(tok))
    elif isinstance(obj, list):
        for x in obj:
            walk_hooks(x, event)


unreadable = []
for s in settings:
    try:
        with open(s, encoding="utf-8") as fh:
            walk_hooks(json.load(fh))
    except (OSError, ValueError) as e:
        unreadable.append("%s (%s)" % (s, e))
for u in unreadable:
    print("kit dead-gate-detect: cannot read settings file %s" % u, file=sys.stderr)

MARK = re.compile(r"^#\s*claude-hook:\s*([A-Za-z]+)\s*$")
for p, lines in texts.items():
    events = [m.group(1) for m in (MARK.match(ln) for ln in lines) if m]
    for ev in events:
        if os.path.basename(p) not in registered.get(ev, set()):
            findings.append("unwired-hook %s declares `claude-hook: %s` but no settings file registers it under %s" % (p, ev, ev))
        if ev == "PreToolUse" and not any(re.search(r"\bexit\s*\(?\s*2\b|\breturn\s+2\b", code_part(ln)) for ln in lines):
            findings.append("never-blocks %s is a PreToolUse hook with no `exit 2`: it can never deny anything" % p)

# 4. CI steps that look like gates but cannot fail
GATEWORD = re.compile(r"\b(test|tests|lint|eslint|audit|gitleaks|scan|typecheck|tsc|shellcheck|semgrep|codeql|check|verify)\b", re.I)
for p in workflows:
    lines = read(p)
    for i, ln in enumerate(lines, 1):
        c = code_part(ln)
        if re.search(r"continue-on-error:\s*true\b", c):
            # the step's name/run sits in the 6 lines around the key
            ctx = " ".join(lines[max(0, i - 7):i + 6])
            if GATEWORD.search(ctx):
                findings.append("never-fails-ci %s:%d continue-on-error: true on what looks like a gate" % (p, i))
        unquoted = re.sub(r"\"[^\"]*\"|'[^']*'", '""', c)  # a gate word inside a quoted string (a label description) is not a gate
        if re.search(r"(\|\||;)\s*(true|exit\s+0|:)\s*$", c.rstrip()) and GATEWORD.search(unquoted):
            findings.append("never-fails-ci %s:%d the gate command ends `|| true`/`|| exit 0`: its failure is swallowed" % (p, i))

if findings:
    for f in findings:
        print("FINDING " + f)
    print("kit dead-gate-detect: %d finding(s) across %d script(s), %d workflow(s)" % (len(findings), len(scripts), len(workflows)))
    sys.exit(1)
print("kit dead-gate-detect: ok (%d script(s), %d workflow(s), %d hook registration(s) read)" % (len(scripts), len(workflows), sum(len(v) for v in registered.values())))

#!/usr/bin/env python3
"""rules_report.py - logic behind bin/kit-rules-report. argv: <project-dir> <claude-dir>. Read-only."""
import fnmatch
import glob
import hashlib
import json
import os
import re
import sys

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
real = os.path.realpath
project, claude, home = real(sys.argv[1]), real(sys.argv[2]), real(os.path.expanduser("~"))
MAX = 1024 * 1024
SHOUT = re.compile(r"\b(?:NON-NEGOTIABLE|NEVER|ALWAYS|MUST|CRITICAL|IMPORTANT|MANDATORY|ABSOLUTELY)\b")


def show(p):
    p = p.replace(os.sep, "/")
    h = home.replace(os.sep, "/")
    return "~" + p[len(h):] if p.startswith(h + "/") else p


def read(p):
    try:
        with open(p, "rb") as f:
            return f.read(MAX).decode("utf-8", "replace")
    except OSError:
        return None


def under(p, d):
    return p == d or p.startswith(d + os.sep)


def frontmatter(text):
    m = re.match(r"---\r?\n(.*?)\r?\n---", text, re.S)
    return m.group(1) if m else ""


def prose(text):
    """The text without code: fences and inline spans are examples, not instructions."""
    return re.sub(r"`[^`\n]*`", " ", re.sub(r"^(```|~~~).*?^\1", " ", text, flags=re.S | re.M))


# ---- settings: claudeMdExcludes, and whether AGENTS.md is read beside CLAUDE.md
excludes, both = [], False
for s in (os.path.join(claude, "settings.json"), os.path.join(project, ".claude", "settings.json"),
          os.path.join(project, ".claude", "settings.local.json")):
    raw = read(s)
    if not raw:
        continue
    try:
        got = json.loads(raw)
        excludes += [x for x in got.get("claudeMdExcludes") or [] if isinstance(x, str)]
        both = both or "claude-md-and-agents-md" in [v for v in got.values() if isinstance(v, str)]
    except (ValueError, AttributeError, TypeError):
        print(f"note: {show(s)} is not valid JSON, so its excludes were not read")


def excluded(p):
    names = {p.replace(os.sep, "/"), real(p).replace(os.sep, "/")}
    return any(fnmatch.fnmatch(n, os.path.expanduser(x)) for n in names for x in excludes)


# ---- what loads at session start
loaded, seen = [], set()   # (path, bytes, kind)


def load(p, kind, hops=0, limit=None):
    if not os.path.isfile(p) or real(p) in seen or excluded(p):
        return
    text = read(p)
    if text is None:
        return
    seen.add(real(p))
    if limit:
        text = "".join(text.splitlines(True)[:200]).encode()[:limit].decode("utf-8", "ignore")
    loaded.append((p, len(text.encode()), kind))
    if hops < 4 and not limit:
        for ref in re.findall(r"(?:^|\s)@((?:~/|\.{0,2}/)?[\w./-]+)", prose(text)):
            q = os.path.expanduser(ref)
            load(q if os.path.isabs(q) else os.path.join(os.path.dirname(p), q), "import", hops + 1)


def rules(d):
    for p in sorted(glob.glob(os.path.join(glob.escape(d), "**", "*.md"), recursive=True)):
        if not re.search(r"^paths\s*:", frontmatter(read(p) or ""), re.M):
            load(p, "rule")


load(os.path.join(claude, "CLAUDE.md"), "user")
rules(os.path.join(claude, "rules"))
chain, d = [], project
while os.path.dirname(d) != d:
    chain.insert(0, d)
    d = os.path.dirname(d)
main = [os.path.join(d, n) for d in chain for n in ("CLAUDE.md", os.path.join(".claude", "CLAUDE.md"), "CLAUDE.local.md")]
main = [p for p in main if os.path.isfile(p) and real(p) != real(os.path.join(claude, "CLAUDE.md"))]
for p in main:
    load(p, "project")
if both or not main:   # ~/.claude/CLAUDE.md does not count, so an AGENTS.md copy of it still loads
    for d in chain:
        for n in ("AGENTS.md", os.path.join(".claude", "AGENTS.md")):
            load(os.path.join(d, n), "project")
if real(os.path.join(project, ".claude")) != claude:
    rules(os.path.join(project, ".claude", "rules"))
root = next((d for d in reversed(chain) if os.path.exists(os.path.join(d, ".git"))), project)
load(os.path.join(claude, "projects", re.sub(r"[^A-Za-z0-9]", "-", root), "memory", "MEMORY.md"), "memory", limit=25 * 1024)

scopes = [claude] + ([os.path.join(project, ".claude")] if real(os.path.join(project, ".claude")) != claude else [])
skills, extra = [], []
for d in scopes:
    e = glob.escape(d)
    skills += sorted(glob.glob(os.path.join(e, "skills", "*", "SKILL.md")))
    for sub in ("commands", "agents"):
        extra += sorted(glob.glob(os.path.join(e, sub, "**", "*.md"), recursive=True))
desc = 0
for p in skills:
    fm = frontmatter(read(p) or "")
    if not re.search(r"^disable-model-invocation\s*:\s*true", fm, re.M):
        m = re.search(r"^description\s*:(.*(?:\r?\n[ \t]+.*)*)", fm, re.M)
        desc += len(m.group(1).strip().encode()) if m else 0

print("loaded in every session")
for p, n, kind in loaded:
    print(f"  {n:>8} bytes  {kind:<8} {show(p)}")
if skills:
    print(f"  {desc:>8} bytes  skills   descriptions of {len(skills)} skills (the bodies load on use)")
total = sum(n for _, n, _ in loaded) + desc
print(f"  {total:>8} bytes  total, about {total // 4} tokens. Plugins and managed settings are not counted.")

print("\nthe same text loaded twice")
groups = {}
for p, n, _ in loaded:
    if n:
        groups.setdefault(hashlib.sha256(" ".join((read(p) or "").split()).encode()).hexdigest(), []).append(p)
twice = [g for g in groups.values() if len(g) > 1]
for g in twice:
    print("  " + "  =  ".join(show(p) for p in g))
print("  Keep one: exclude the copy with `claudeMdExcludes` in settings.json, or import it." if twice else "  none")

# ---- lints over everything the agent is told
files, done = [], set()
for p in [x[0] for x in loaded] + skills + extra:
    if real(p) not in done:
        done.add(real(p))
        files.append(p)
missing, skipped = [], 0


def cut_at_space(p):
    """`~/Library/Application Support/x` was split at the space: the folder has a longer name that starts the same way."""
    try:
        return any(n.startswith((os.path.basename(p) + " ", os.path.basename(p) + "'")) for n in os.listdir(os.path.dirname(p)))
    except OSError:
        return False


SYSTEM = ("Users", "home", "opt", "etc", "usr", "var", "Volumes", "mnt", "srv")
for p in files:
    text = read(p) or ""
    base, told = os.path.dirname(p), set()
    code = [m.group(1) for m in re.finditer(r"`([^`\n]+)`", text)]
    code += [ln for m in re.finditer(r"^(```|~~~)[^\n]*\n(.*?)^\1", text, re.S | re.M) for ln in m.group(2).splitlines()]
    for span in code:
        for t in re.split(r"[\s\"'=,;()\[\]]+", span):
            t = re.sub(r"(?::\d+(?:-\d+)?)?[.:]*$", "", t.split("#")[0])
            if "/" not in t or t in told or re.search(r"[<>{}*$|?@\\\u2026]|\.\.\.|://|%|YYYY|[Xx]{3}", t):
                continue
            told.add(t)
            if t.startswith("~/"):
                tries = [os.path.join(home, t[2:])]
            elif t.startswith("/"):
                if t.split("/")[1] not in SYSTEM:
                    continue   # a route or a slash command
                tries = [t]
            elif re.search(r"\.[A-Za-z][A-Za-z0-9]{0,4}$", t):
                in_skill = os.path.basename(p) == "SKILL.md" and re.match(r"(?:\./)?(?:scripts|references|assets)/", t)
                if not (in_skill or (under(real(p), project) and not under(real(p), claude))):
                    skipped += 1   # a user-level file may mean any repo
                    continue
                tries = [os.path.join(b, t) for b in {base, project, root}]
            else:
                continue
            if not any(os.path.exists(x) or cut_at_space(x) for x in tries):
                missing.append((p, t))
print("\npaths named in rules that were not found (some may be created later)")
for p, t in missing[:40]:
    print(f"  {show(p)}: {t}")
if len(missing) > 40:
    print(f"  and {len(missing) - 40} more")
if not missing:
    print("  none")
if skipped:
    print(f"  not checked: {skipped} relative paths in user-level files, which may belong to any repo")

print("\nshouting (capital NEVER, ALWAYS, MUST, CRITICAL... outside code)")
loud = sorted(((len(SHOUT.findall(prose(read(p) or ""))), p) for p in files), key=lambda x: (-x[0], x[1]))
for n, p in [x for x in loud if x[0]][:15]:
    print(f"  {n:>4}  {show(p)}")
if not loud or not loud[0][0]:
    print("  none")
print("\nNothing was changed. To judge and fix: the `rules-check` skill, or `/doctor prompt-audit` in Claude Code.")

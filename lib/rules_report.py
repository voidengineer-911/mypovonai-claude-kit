#!/usr/bin/env python3
"""rules_report.py - logic behind bin/kit-rules-report. argv: <project-dir> <claude-dir>. Read-only."""
import fnmatch
import glob
import hashlib
import json
import os
import re
import stat
import sys
import time

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
real = os.path.realpath
if os.name == "nt" and os.environ.get("HOME"):
    os.environ["USERPROFILE"] = os.environ["HOME"]   # Git Bash uses HOME; expanduser on Windows reads only USERPROFILE
project, claude, home = real(sys.argv[1]), real(sys.argv[2]), real(os.path.expanduser("~"))
MAX = 4 * 1024 * 1024   # Claude Code skips an instruction file over 4 MiB
END = time.monotonic() + 20
notes, texts = [], {}
SHOUT = re.compile(r"\b(?:NON-NEGOTIABLE|NEVER|ALWAYS|MUST|CRITICAL|IMPORTANT|MANDATORY|ABSOLUTELY)\b")


def clean(t):
    """No control character of a file name reaches the terminal or an agent that reads this report."""
    return "".join(c if c.isprintable() else f"\\x{ord(c):02x}" for c in t)


def show(p):
    p = p.replace(os.sep, "/")
    h = home.replace(os.sep, "/")
    return clean("~" + p[len(h):] if p.startswith(h + "/") else p)


def late():
    if time.monotonic() < END:
        return False
    if "stopped" not in texts:
        texts["stopped"] = None
        notes.append("note: stopped after 20 seconds, so the lists below are incomplete")
    return True


def read(p):
    """The text of a regular file (never a pipe or a device), or None. Each file is read once."""
    key = real(p)
    if key not in texts:
        texts[key] = None
        try:
            st = os.stat(key)
            if stat.S_ISREG(st.st_mode) and st.st_size > MAX:
                notes.append(f"note: {show(p)} is over 4 MiB, so it was not read (Claude Code skips such a file)")
            elif stat.S_ISREG(st.st_mode) and not late():
                with open(key, "rb") as f:
                    texts[key] = f.read(MAX).decode("utf-8", "replace")
        except OSError:
            pass
    return texts[key]


def md_files(d):
    """Every *.md below d. Links are followed, but each real folder is visited once."""
    out, todo, been = [], [d], set()
    while todo and len(been) < 5000 and not late():
        d = todo.pop()
        if real(d) in been:
            continue
        been.add(real(d))
        try:
            names = sorted(os.listdir(d))
        except OSError:
            continue
        for n in names:
            p = os.path.join(d, n)
            if os.path.isdir(p):
                todo.append(p)
            elif n.endswith(".md"):
                out.append(p)
    return sorted(out)


def under(p, d):
    return p == d or p.startswith(d + os.sep)


def frontmatter(text):
    m = re.match(r"---\r?\n(.*?)\r?\n---", text, re.S)
    return m.group(1) if m else ""


def prose(text):
    """The text without code: fences and inline spans are examples, not instructions."""
    return re.sub(r"`[^`\n]*`", " ", re.sub(r"^(```|~~~).*?^\1", " ", text, flags=re.S | re.M))


# ---- settings: claudeMdExcludes, and which instruction files load (Claude Code reads that one only from the user's settings)
excludes, mode = [], "claude-md-or-agents-md"
for s in (os.path.join(claude, "settings.json"), os.path.join(project, ".claude", "settings.json"),
          os.path.join(project, ".claude", "settings.local.json")):
    raw = read(s)
    if not raw:
        continue
    try:
        got = json.loads(raw)
        ex = got.get("claudeMdExcludes") or []
        if isinstance(ex, list):
            use = [x for x in ex[:200] if isinstance(x, str) and len(x) < 500 and x.count("*") < 20]
            excludes += use
            if len(use) < len(ex):
                notes.append(f"note: {show(s)} has unusual claudeMdExcludes; only the first 200 plain patterns were used")
        else:
            notes.append(f"note: claudeMdExcludes in {show(s)} is not a list, so it was ignored")
        if s == os.path.join(claude, "settings.json"):
            for plugin in ("agents-md@builtin", "cc-plugin-agents-md@builtin"):
                entry = (got.get("pluginConfigs") or {}).get(plugin) or {}
                mode = (entry.get("options") or {}).get("instructionFiles") or mode
    except (ValueError, AttributeError, TypeError, RecursionError):
        notes.append(f"note: {show(s)} is not valid JSON or has an unexpected shape, so it was not fully read")


def excluded(p):
    names = {p.replace(os.sep, "/"), real(p).replace(os.sep, "/")}
    return any(fnmatch.fnmatch(n, os.path.expanduser(x)) for n in names for x in excludes)


# ---- what loads at session start
loaded, seen = [], set()   # (path, bytes, kind)


def load(p, kind, hops=0, limit=None):
    if real(p) in seen or late() or excluded(p):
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
    for p in md_files(d):
        if not re.search(r"^paths\s*:", frontmatter(read(p) or ""), re.M):
            load(p, "rule")


if mode != "managed-only":
    load(os.path.join(claude, "CLAUDE.md"), "user")
    rules(os.path.join(claude, "rules"))
chain, d = [], project
while os.path.dirname(d) != d:
    chain.insert(0, d)
    d = os.path.dirname(d)
main = [os.path.join(d, n) for d in chain for n in ("CLAUDE.md", os.path.join(".claude", "CLAUDE.md"), "CLAUDE.local.md")]
main = [p for p in main if os.path.isfile(p) and real(p) != real(os.path.join(claude, "CLAUDE.md"))]
for p in main if mode != "managed-only" else []:
    load(p, "project")
if mode == "claude-md-and-agents-md" or (mode == "claude-md-or-agents-md" and not main):   # ~/.claude/CLAUDE.md does not count, so an AGENTS.md copy of it still loads
    for d in chain:
        for n in ("AGENTS.md", os.path.join(".claude", "AGENTS.md")):
            load(os.path.join(d, n), "project")
if mode != "managed-only" and real(os.path.join(project, ".claude")) != claude:
    rules(os.path.join(project, ".claude", "rules"))
root = next((d for d in reversed(chain) if os.path.exists(os.path.join(d, ".git"))), project)
load(os.path.join(claude, "projects", re.sub(r"[^A-Za-z0-9]", "-", root), "memory", "MEMORY.md"), "memory", limit=25 * 1024)

scopes = [claude] + ([os.path.join(project, ".claude")] if real(os.path.join(project, ".claude")) != claude else [])
skills, extra = [], []
for d in scopes:
    e = glob.escape(d)
    skills += sorted(glob.glob(os.path.join(e, "skills", "*", "SKILL.md")))
    for sub in ("commands", "agents"):
        extra += md_files(os.path.join(d, sub))
desc = 0
for p in skills:
    fm = frontmatter(read(p) or "")
    if not re.search(r"^disable-model-invocation\s*:\s*true", fm, re.M):
        m = re.search(r"^description\s*:(.*(?:\r?\n[ \t]+.*)*)", fm, re.M)
        desc += len(m.group(1).strip().encode()) if m else 0

for n in notes:
    print(n)
shown = len(notes)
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
missing, skipped, foreign = [], 0, 0


def cut_at_space(p):
    """`~/Library/Application Support/x` was split at the space: the folder has a longer name that starts the same way."""
    try:
        return any(n.startswith((os.path.basename(p) + " ", os.path.basename(p) + "'")) for n in os.listdir(os.path.dirname(p)))
    except OSError:
        return False


SECRET = re.compile(r"\b(?:sk-|gh[pousr]_|github_pat_|glpat-|xox[a-z]-|AKIA|eyJ)|[0-9a-fA-F]{24,}")


def hidden(t):
    """Does a part of this path look like a key? Then only its place is printed, never its name."""
    words = re.findall(r"[A-Za-z0-9+_-]{16,}", t)
    return bool(SECRET.search(t)) or any(re.search(r"\d", w) and re.search(r"[a-z]", w) and re.search(r"[A-Z]", w) for w in words)


SYSTEM = ("Users", "home", "opt", "etc", "usr", "var", "Volumes", "mnt", "srv")
for p in files:
    text = read(p) or ""
    base, told = os.path.dirname(p), set()
    code = [m.group(1) for m in re.finditer(r"`([^`\n]+)`", text)]
    code += [ln for m in re.finditer(r"^(```|~~~)[^\n]*\n(.*?)^\1", text, re.S | re.M) for ln in m.group(2).splitlines()]
    for span in code:
        for t in re.split(r"[\s\"'=,;()\[\]]+", span):
            t = t.split("#")[0].rstrip(".:")
            if len(t) > 300 or "/" not in t:
                continue
            t = re.sub(r":\d+(?:-\d+)?$", "", t)
            if t in told or late() or re.search(r"[<>{}*$|?@\\\u2026]|\.\.\.|://|%|YYYY|[Xx]{3}", t):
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
                if not in_skill and not t.startswith("./") and not any(os.path.exists(os.path.join(b, t.split("/")[0])) for b in {base, project, root}):
                    foreign += 1   # a package, a branch, a media type, a web address, or a folder that was removed
                    continue
                tries = [os.path.join(b, t) for b in {base, project, root} | ({os.path.dirname(x) for x in skills} if in_skill else set())]
            else:
                continue
            if not any(os.path.exists(x) or cut_at_space(x) for x in tries):
                missing.append((p, f"line {text.count(chr(10), 0, max(text.find(t), 0)) + 1}, a path that looks like a secret (name hidden)" if hidden(t) else clean(t)))
print("\npaths named in rules that were not found (some may be created later)")
for p, t in missing[:40]:
    print(f"  {show(p)} {t}" if t.endswith("(name hidden)") else f"  {show(p)}: {t}")
if len(missing) > 40:
    print(f"  and {len(missing) - 40} more")
if not missing:
    print("  none")
if skipped:
    print(f"  not checked: {skipped} relative paths in user-level files, which may belong to any repo")

if foreign:
    print(f"  not checked: {foreign} names whose first folder is not here (a package, a web address, or a folder that was removed)")

print("\nshouting (capital NEVER, ALWAYS, MUST, CRITICAL... outside code)")
loud = sorted(((len(SHOUT.findall(prose(read(p) or ""))), p) for p in files), key=lambda x: (-x[0], x[1]))
for n, p in [x for x in loud if x[0]][:15]:
    print(f"  {n:>4}  {show(p)}")
if not loud or not loud[0][0]:
    print("  none")
for n in notes[shown:]:
    print("\n" + n)
print("\nNothing was changed. To judge and fix: the `rules-check` skill, or `/doctor prompt-audit` in Claude Code.")

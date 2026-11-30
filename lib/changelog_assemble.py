#!/usr/bin/env python3
"""changelog_assemble.py - logic behind bin/kit-changelog-assemble. argv: <root> <write|check|release> <version>"""
import os
import re
import sys

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(newline="\n")   # Windows: no CRLF in what bash reads
root, mode, rel = sys.argv[1:4]
fdir = os.path.join(root, "changelog.d")
cl = os.path.join(root, "CHANGELOG.md")
bullets, bad = [], []
for f in sorted(os.listdir(fdir)) if os.path.isdir(fdir) else []:
    if f == "README.md" or f.startswith("."):
        continue
    if not re.fullmatch(r"[A-Za-z0-9._-]+\.md", f):
        bad.append("%s: file name must be <slug>.md with [A-Za-z0-9._-]" % f)
        continue
    with open(os.path.join(fdir, f), encoding="utf-8") as fh:
        body = [l for l in fh.read().split("\n") if l.strip()]
    if len(body) != 1 or not body[0].startswith("- "):
        bad.append("%s: a fragment is exactly ONE line starting with '- '" % f)
        continue
    bullets.append((f, body[0].rstrip()))
if bad:
    print("kit changelog-assemble: bad fragments:\n  " + "\n  ".join(bad), file=sys.stderr)
    sys.exit(1)
if not os.path.isfile(cl):
    print("kit changelog-assemble: no CHANGELOG.md at %s" % root, file=sys.stderr)
    sys.exit(1)
with open(cl, encoding="utf-8", newline="") as fh:
    text = fh.read()
m = re.search(r"^## Unreleased[ \t]*\r?\n(.*?)(?=^## |\Z)", text, re.S | re.M)
if not m:
    print("kit changelog-assemble: CHANGELOG.md has no '## Unreleased' section", file=sys.stderr)
    sys.exit(1)
block = "".join(b + "\n" for _, b in bullets)
hand = [l for l in m.group(1).split("\n") if l.lstrip().startswith("- ")]
if mode == "check":
    if hand:
        print("kit changelog-assemble: CHANGELOG.md's Unreleased section must stay empty: it has %d hand-written bullet(s).\n"
              "  Add changelog.d/<slug>.md instead (one line '- what changed'); the release folds the fragments in." % len(hand),
              file=sys.stderr)
        sys.exit(1)
    print("kit changelog-assemble: ok (%d fragment(s))" % len(bullets))
    sys.exit(0)
if mode == "write":
    sys.stdout.write(block)
    sys.exit(0)
if not bullets:
    print("kit changelog-assemble: no fragments to release", file=sys.stderr)
    sys.exit(1)
if hand:
    print("kit changelog-assemble: Unreleased has hand-written bullets; move them to changelog.d/ first (the release would drop them)", file=sys.stderr)
    sys.exit(1)
if re.search(r"^## %s[ \t]*$" % re.escape(rel), text, re.M):
    print("kit changelog-assemble: %s already exists in CHANGELOG.md" % rel, file=sys.stderr)
    sys.exit(1)
new = text[:m.start(1)] + "\n" + "## %s\n" % rel + block + "\n" + text[m.end(1):]
tmp = cl + ".tmp"
with open(tmp, "w", encoding="utf-8", newline="") as fh:
    fh.write(new)
os.replace(tmp, cl)
for f, _ in bullets:
    os.remove(os.path.join(fdir, f))
print("kit changelog-assemble: released %d fragment(s) as %s" % (len(bullets), rel))

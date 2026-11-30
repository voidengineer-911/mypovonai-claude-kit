#!/usr/bin/env python3
"""check_provenance.py - logic behind bin/kit-check-provenance. argv: <repo> <provenance-file> <scope>"""
import os
import re
import subprocess
import sys

repo, p, scope = sys.argv[1], sys.argv[2], sys.argv[3]
with open(p, encoding="utf-8") as fh:
    text = fh.read()
problems = []

SHA = re.compile(r"\b[0-9a-f]{40}\b")
PLACEHOLDER = "0" * 40
rows, bad_rows, in_manifest = 0, [], False
for line in text.split("\n"):
    if line.strip().lower().startswith("## manifest"):
        in_manifest = True
        continue
    if in_manifest and line.startswith("## "):
        in_manifest = False
    if not in_manifest or not line.strip().startswith("|"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) < 6 or cells[0].lower().startswith("directory") or set(cells[0]) <= set("-: "):
        continue
    rows += 1
    m = SHA.search(cells[-1])
    if not m:
        bad_rows.append("%s: upstream commit is not a 40-hex SHA (%r)" % (cells[0], cells[-1]))
    elif m.group(0) == PLACEHOLDER:
        bad_rows.append("%s: upstream commit is still the all-zero template placeholder" % cells[0])
if rows == 0:
    problems.append("the manifest has no rows: either nothing is vendored (delete the file) or the manifest was never filled in")
problems += bad_rows

patterns, in_scrub = [], False
for line in text.split("\n"):
    if line.strip().lower().startswith("## scrub list"):
        in_scrub = True
        continue
    if in_scrub and line.startswith("## "):
        in_scrub = False
    if in_scrub and line.strip().startswith("|"):
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) >= 2 and not cells[0].lower().startswith("class") and not set(cells[0]) <= set("-: "):
            for tok in re.findall(r"`([^`]+)`", cells[1]):
                tok = tok.strip()
                if tok and tok != "...":
                    patterns.append(tok)

try:
    tracked = subprocess.run(["git", "-C", repo, "ls-files"], capture_output=True, text=True).stdout.split("\n")
except OSError:
    tracked = []
tracked = [f for f in tracked if f and os.path.basename(f) != os.path.basename(p)]
if scope:
    tracked = [f for f in tracked if f.startswith(scope.rstrip("/") + "/")]

hits = []
for f in tracked:
    full = os.path.join(repo, f)
    try:
        if os.path.getsize(full) > 2_000_000:
            continue
        with open(full, encoding="utf-8", errors="replace") as fh:
            low = fh.read().lower()
    except OSError:
        continue
    for pat in patterns:
        core = pat.replace("*", "")
        if core and core.lower() in low:
            hits.append((f, pat))

if not patterns:
    problems.append("the scrub list is empty: the boundary is ungated. Fill in the 'Scrub list' table before relying on this gate.")

print("check-provenance: %d manifest row(s), %d scrub pattern(s), %d tracked file(s) scanned%s"
      % (rows, len(patterns), len(tracked), " (scope: %s)" % scope if scope else ""))
for f, pat in hits[:25]:
    print("  FAIL  scrub violation: '%s' appears in %s" % (pat, f))
if len(hits) > 25:
    print("  FAIL  ...and %d more" % (len(hits) - 25))
for b in bad_rows:
    print("  FAIL  %s" % b)
if hits:
    problems.append("%d scrub violation(s)" % len(hits))
if problems:
    print("check-provenance: " + "; ".join(problems))
    sys.exit(1)
print("check-provenance: OK")

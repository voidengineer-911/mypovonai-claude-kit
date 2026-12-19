#!/usr/bin/env python3
"""check_originality.py - logic behind bin/kit-check-originality. env: DIR FAIL_AT WARN_AT TOP EXCLUDES ENTITIES"""
import fnmatch
import glob
import itertools
import os
import re
import sys

d = os.environ["DIR"]
fail_at, warn_at, top = float(os.environ["FAIL_AT"]), float(os.environ["WARN_AT"]), int(os.environ["TOP"])
excludes = [e for e in (os.environ.get("EXCLUDES") or "").split(":") if e]
ents = [re.escape(e) for e in (os.environ.get("ENTITIES") or "").split() if e]
ENTITY = re.compile(r"\b(" + "|".join(ents) + r")\b", re.I) if ents else None


def strip_frontmatter(t):
    if t.startswith("---"):
        parts = t.split("---", 2)
        if len(parts) >= 3:
            return parts[2]
    return t


def tokens(text):
    text = strip_frontmatter(text).lower()
    if ENTITY:
        text = ENTITY.sub(" ", text)
    return re.sub(r"[^a-z0-9 ]", " ", text).split()


def shingles(words, k=8):
    return set(" ".join(words[i:i + k]) for i in range(max(0, len(words) - k + 1)))


def jaccard(a, b):
    return len(a & b) / len(a | b) if a and b else 0.0


files = sorted(glob.glob(os.path.join(d, "**", "*.md"), recursive=True))
skipped = 0
corpus = {}
for f in files:
    r = os.path.relpath(f, d).replace(os.sep, "/")
    if any(fnmatch.fnmatch(r, g) for g in excludes):
        skipped += 1
        continue
    try:
        with open(f, encoding="utf-8", errors="replace") as fh:
            sh = shingles(tokens(fh.read()))
    except OSError:
        continue
    if sh:  # a file too short to shingle cannot be compared
        corpus[f] = sh

if len(corpus) < 2:
    print("check-originality: only %d comparable file(s) under %s: NOTHING was compared. This is not a clean result." % (len(corpus), d), file=sys.stderr)
    sys.exit(2)

pairs = []
for a, b in itertools.combinations(sorted(corpus), 2):
    s = jaccard(corpus[a], corpus[b]) * 100
    if s > 0.0:
        pairs.append((s, a, b))
pairs.sort(reverse=True)
rel = lambda p: os.path.relpath(p, d)  # noqa: E731
print("check-originality: %d files (%d excluded), %d overlapping pair(s) (fail>=%s%%, warn>=%s%%)" % (len(corpus), skipped, len(pairs), fail_at, warn_at))
if pairs:
    print("  worst pair: %.2f%%   median overlap of overlapping pairs: %.2f%%" % (pairs[0][0], pairs[len(pairs) // 2][0]))
for s, a, b in pairs[:top]:
    mark = "FAIL" if s >= fail_at else ("warn" if s >= warn_at else "    ")
    print("  %s %6.2f%%  %s  <->  %s" % (mark, s, rel(a), rel(b)))
failed = [p for p in pairs if p[0] >= fail_at]
if failed:
    print("\ncheck-originality: %d pair(s) at/above %s%%: merge them into one file per theme." % (len(failed), fail_at))
    sys.exit(1)
print("check-originality: no pair at or above the fail threshold.")

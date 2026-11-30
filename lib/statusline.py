#!/usr/bin/env python3
"""statusline.py - one line for Claude Code's statusLine: project, branch, model, context, cost. No personal tags.

stdin: the statusLine JSON Claude Code passes. Fields used (all optional): workspace.current_dir / cwd, model.id,
model.display_name, context_window.used_percentage, transcript_path, cost.total_cost_usd.
Flags: --plain (no colour). NO_COLOR in the environment also turns colour off.
Context: the payload's own percentage when present; otherwise an ESTIMATE from the transcript size (about 3 bytes per
token, 200K window, 1M when the model id says 1m) and shown with a leading ~. From 60% used it adds HANDOFF: flush
your handoff file and /clear (see `kit handoff`).
"""
import json
import os
import subprocess
import sys

plain = "--plain" in sys.argv or bool(os.environ.get("NO_COLOR"))
C = {"r": "\033[0m", "dim": "\033[2m", "g": "\033[32m", "y": "\033[33m", "red": "\033[31m", "c": "\033[36m", "b": "\033[34m"}


def col(k, s):
    return s if plain else C[k] + s + C["r"]


try:
    d = json.load(sys.stdin)
    if not isinstance(d, dict):
        d = {}
except Exception:
    d = {}
get = lambda *ks: next((v for v in (_dig(d, k) for k in ks) if v not in (None, "")), None)  # noqa: E731


def _dig(o, path):
    for p in path.split("."):
        if not isinstance(o, dict):
            return None
        o = o.get(p)
    return o


cwd = get("workspace.current_dir", "cwd") or os.getcwd()
parts = [col("c", os.path.basename(cwd.rstrip("/\\")) or cwd)]


def git(*a):
    try:
        return subprocess.run(["git", "-C", cwd] + list(a), capture_output=True, text=True, timeout=2).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


branch = git("symbolic-ref", "--quiet", "--short", "HEAD") or git("rev-parse", "--short", "HEAD")
if branch:
    dirty = len([l for l in git("status", "--porcelain", "-uno").split("\n") if l])
    ab = git("rev-list", "--left-right", "--count", "@{u}...HEAD").split()
    s = branch
    if len(ab) == 2:
        behind, ahead = int(ab[0]), int(ab[1])
        s += (" +%d" % ahead if ahead else "") + (" -%d" % behind if behind else "")
    if dirty:
        s += " *%d" % dirty
    parts.append(col("y" if dirty else "g", s))

mid = str(get("model.id") or "")
name = str(get("model.display_name") or "")
if mid or name:
    label = name or mid
    parts.append(col("b", label))

pct, est = None, False
up = get("context_window.used_percentage")
if isinstance(up, (int, float)):
    pct = int(round(up))
else:
    tp = get("transcript_path")
    if isinstance(tp, str) and os.path.isfile(tp):
        try:
            window = 1_000_000 if "1m" in mid.lower() else 200_000
            pct, est = min(100, (os.path.getsize(tp) // 3) * 100 // window), True
        except OSError:
            pass
if pct is not None:
    k = "red" if pct >= 80 else "y" if pct >= 50 else "g"
    s = "ctx %s%d%%" % ("~" if est else "", pct)
    if pct >= 60:
        s += " HANDOFF"
    parts.append(col(k, s))

cost = get("cost.total_cost_usd")
if isinstance(cost, (int, float)):
    k = "red" if cost > 5 else "y" if cost > 1 else "g"
    parts.append(col(k, ("$%.3f" if cost < 0.01 else "$%.2f") % cost))

sys.stdout.write((col("dim", " | ") if not plain else " | ").join(parts))

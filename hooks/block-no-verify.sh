#!/usr/bin/env bash
# claude-hook: PreToolUse
# block-no-verify.sh - PreToolUse guard. Deny git invocations that route around the commit/push hooks.
#
# WHY: a stated rule ("never --no-verify") with no enforcing code is a preference, not a gate, and the session most
# likely to bypass a hook is an unattended one, where there is nobody to notice.
#
# FALSE POSITIVES kill a guard, so: commands are split like the shell does, tokens compared for equality, and
# `-n` counts as --no-verify ONLY for `commit` and `am` (`git push -n` is a dry run; `cherry-pick -n` / `revert -n`
# mean --no-commit; `git log -n 5` is a count). Combined short flags are read (`git commit -nm x`), and git global
# options (`-C dir`, `-c k=v`) are skipped when finding the subcommand.
#
# stdin: Claude Code PreToolUse payload. exit 0 = allow, exit 2 = deny (stderr shown).
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
payload="$(cat 2>/dev/null || true)"
printf '%s' "$payload" | python3 -I -c '
import json, os, sys
sys.path.insert(0, os.environ["KIT_LIB"])
import kitcmd
try:
    d = json.load(sys.stdin)
    if d.get("tool_name") != "Bash":
        sys.exit(0)
    cmd = (d.get("tool_input") or {}).get("command") or ""
    segs = kitcmd.segments(cmd)
except Exception:
    sys.exit(0)

def deny(msg):
    print("[block-no-verify] Denied: `" + cmd.strip()[:160] + "`\n  " + msg, file=sys.stderr)
    sys.exit(2)

for seg in segs:
    if kitcmd.prog(seg) != "git":
        continue
    args = seg[1:]
    # -c core.hooksPath=... anywhere in the global options
    for j, a in enumerate(args):
        if a.startswith("core.hooksPath=") and j > 0 and args[j - 1] == "-c":
            deny("Repointing core.hooksPath disables every git hook for this invocation: the same bypass as --no-verify.")
    g = kitcmd.git(seg)
    if not g:
        continue
    sub, rest = g[1], g[2]
    for a in rest:
        if a == "--":
            break
        if a == "--no-verify" or a.startswith("--no-verify="):
            deny("--no-verify skips the pre-commit/pre-push hooks. Those hooks are the gate; fix what the hook reports.\n"
                 "  If the bypass is genuinely necessary, ask the human; do not route around it silently.")
        if sub in ("commit", "am") and a.startswith("-") and not a.startswith("--") and "n" in a[1:]:
            deny("-n is --no-verify for `git " + sub + "`. Same rule as above.")
sys.exit(0)
'

#!/usr/bin/env bash
# claude-hook: PreToolUse
# block-no-verify.sh - PreToolUse guard. Deny git invocations that route around the commit/push hooks.
#
# WHY: a stated rule ("never --no-verify") with no enforcing code is a preference, not a gate, and the session most
# likely to bypass a hook is an unattended one, where there is nobody to notice.
#
# Denied (any git subcommand unless noted):
#   --no-verify and every abbreviation git accepts. git takes any unambiguous prefix of a long option, so
#     `git commit --no-veri` skips the hooks. Every prefix from `--no-v` up is treated as --no-verify: for commit,
#     push, merge and rebase `--no-v` .. `--no-ver` are ambiguous with --no-verbose (and `--no-veri`/`--no-verif` with
#     merge's --no-verify-signatures), which git rejects with "ambiguous option", so blocking them loses nothing; for
#     `git am`, which has no --verbose, `--no-v` IS --no-verify (checked against git 2.43). `--no-` and shorter are
#     ambiguous everywhere and stay legal.
#   -n, ONLY for `commit` and `am` (`git push -n` is a dry run; `cherry-pick -n` / `revert -n` mean --no-commit;
#     `git log -n 5` is a count). Combined short flags are read up to the first flag that takes a value, so
#     `git commit -nm x` is denied but `git commit -uno` (untracked mode "no") and `-mfix-n` are not.
#   core.hooksPath set for the invocation: `-c core.hooksPath=...` (also with no `=`: a bare key means "true", a
#     relative directory with no hooks), `--config-env[=]core.hooksPath=VAR`, GIT_CONFIG_KEY_<n>=core.hooksPath,
#     GIT_CONFIG_PARAMETERS. Config keys are case-insensitive, so `Core.HooksPath` too.
#   `git config [--local|--global|-f f|set|unset] core.hooksPath ...` writes (reads such as `--get` are fine), and
#     removing/renaming the `core` section. Husky works by setting core.hooksPath; unsetting it is a bypass too.
#   hook-manager skip switches on a hook-running git command (commit, push, merge, am, rebase, cherry-pick, revert,
#     pull, checkout, switch), as a prefix (`HUSKY=0 git commit`), through env, or set earlier in the same command
#     line (`export SKIP=eslint; git commit`): HUSKY=0, HUSKY_SKIP_HOOKS, SKIP (pre-commit), LEFTHOOK=0,
#     LEFTHOOK_EXCLUDE. `HUSKY=0 npm ci` (its documented use: skip husky install) stays legal.
# Commands inside `bash -c`, `eval`, heredocs fed to a shell and $(...) are checked too (lib/kitcmd.py).
#
# stdin: Claude Code PreToolUse payload. exit 0 = allow, exit 2 = deny (stderr shown).
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
payload="$(cat 2>/dev/null || true)"
printf '%s' "$payload" | python3 -I -c '
import json, os, re, sys
sys.path.insert(0, os.environ["KIT_LIB"])
import kitcmd
try:
    d = json.load(sys.stdin)
    if d.get("tool_name") != "Bash":
        sys.exit(0)
    cmd = (d.get("tool_input") or {}).get("command") or ""
    cmds = kitcmd.parse(cmd)
except Exception:
    sys.exit(0)

def deny(msg):
    print("[block-no-verify] Denied: `" + cmd.strip()[:160] + "`\n  " + msg + "\n"
          "  The hooks are the gate; fix what the hook reports. If the bypass is genuinely necessary, ask the human;\n"
          "  do not route around it silently.", file=sys.stderr)
    sys.exit(2)

HOOKS_PATH = "core.hookspath"
HOOK_SUBS = {"commit", "push", "merge", "am", "rebase", "cherry-pick", "revert", "pull", "checkout", "switch"}
SHORT_VALUED = {"commit": "mFcCtuS", "am": "CpS"}    # short flags whose value may be attached to the cluster

def skip_switch(k, v):
    v = v.strip().lower()
    if k in ("HUSKY", "LEFTHOOK"):
        return v in ("0", "false")
    if k == "HUSKY_SKIP_HOOKS":
        return v not in ("", "0", "false")
    if k in ("SKIP", "LEFTHOOK_EXCLUDE"):
        return v != ""
    return False

def sets_hooks_path(k, v):
    return (re.fullmatch(r"GIT_CONFIG_KEY_[0-9]+", k) and v.strip().lower() == HOOKS_PATH) or \
           (k == "GIT_CONFIG_PARAMETERS" and HOOKS_PATH in v.lower())

def config_write(rest):
    """True when a `git config` call writes, unsets or removes core.hooksPath (or the whole core section)."""
    opts, pos, i = [], [], 0
    while i < len(rest):
        a = rest[i]
        if a in ("-f", "--file", "--blob", "--type", "--default", "--comment", "--value", "-t"):
            i += 2; continue
        (opts if a.startswith("-") else pos).append(a)
        i += 1
    low = [p.lower() for p in pos]
    if pos and low[0] in ("get", "list"):
        return False
    if pos and low[0] in ("set", "unset"):
        return len(low) > 1 and low[1] == HOOKS_PATH
    if pos and low[0] in ("remove-section", "rename-section"):
        return len(low) > 1 and low[1] == "core"
    if any(o in ("--remove-section", "--rename-section") for o in opts):
        return bool(low) and low[0] == "core"
    if not low or low[0] != HOOKS_PATH:
        return False
    if any(o in ("--get", "--get-all", "--get-regexp", "--get-urlmatch", "-l", "--list") for o in opts):
        return False
    if any(o in ("--unset", "--unset-all", "--add", "--replace-all") for o in opts):
        return True
    return len(pos) >= 2                               # `git config core.hooksPath <value>`

variables = {}
for c in cmds:
    kitcmd.set_vars(c, variables)
    seg = c.tokens
    if kitcmd.prog(seg) != "git":
        continue
    env = dict(variables); env.update(c.assigns)
    for kv in kitcmd.git_config_args(seg):
        if kv.split("=", 1)[0].strip().lower() == HOOKS_PATH:
            deny("Repointing core.hooksPath disables every git hook for this invocation: the same bypass as --no-verify.")
    if any(sets_hooks_path(k, v) for k, v in env.items()):
        deny("GIT_CONFIG_KEY_<n> / GIT_CONFIG_PARAMETERS setting core.hooksPath disables every git hook: the same bypass as --no-verify.")
    g = kitcmd.git(seg)
    if not g:
        continue
    sub, rest = g[1], g[2]
    if sub == "config" and config_write(rest):
        deny("Changing core.hooksPath (or the core section) swaps out the hook directory; husky relies on it. "
             "Same bypass as --no-verify.")
    if sub in HOOK_SUBS:
        hits = sorted(k for k, v in env.items() if skip_switch(k, v))
        if hits:
            deny(", ".join(hits) + " switches the hook manager (husky / pre-commit / lefthook) off for `git " + sub + "`: "
                 "the same bypass as --no-verify.")
    for a in rest:
        if a == "--":
            break
        if kitcmd.long_opt(a, "--no-verify", 6):
            deny(a.split("=", 1)[0] + " is --no-verify (git accepts abbreviations): it skips the pre-commit/pre-push hooks.")
        if sub in SHORT_VALUED and "n" in kitcmd.short_flags(a, SHORT_VALUED[sub]):
            deny("-n is --no-verify for `git " + sub + "`: it skips the hooks.")
sys.exit(0)
'

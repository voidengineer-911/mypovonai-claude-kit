#!/usr/bin/env bash
# install.sh - install mypovonai-claude-kit into ~/.claude/kit and wire it into Claude Code.
#
#   ./install.sh [--dry-run]
#
# What it does (idempotent: safe to run again to upgrade):
#   1. copies bin/ lib/ hooks/ skills/ to  $HOME/.claude/kit/   (your kit.conf is created once, never overwritten)
#   2. backs up $HOME/.claude/settings.json, then merges the hook entries into it (existing entries are kept; a
#      symlinked settings.json stays a symlink and its target is edited; the file mode is preserved).
#      Hooks named in KIT_DISABLED_HOOKS (env, else kit.conf) are not wired, and are removed if wired earlier.
#   3. links each skill into $HOME/.claude/skills/<name> (an existing skill with that name that is not ours is left alone)
# Honours $HOME, so you can try it safely:  HOME="$(mktemp -d)" ./install.sh
# Reverse it with ./uninstall.sh.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="$HOME/.claude"
DEST="$CLAUDE_DIR/kit"
SETTINGS="$CLAUDE_DIR/settings.json"
DRY=0
case "${1:-}" in
  --dry-run) DRY=1 ;;
  -h|--help) sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
  "") ;;
  *) echo "install.sh: unknown argument '$1' (try --help)" >&2; exit 2 ;;
esac
say() { printf '%s\n' "$*"; }
run() { if [ "$DRY" = 1 ]; then say "  (dry-run) $*"; else "$@"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "install.sh: python3 is required (the hooks and the settings merge use it)" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "install.sh: git is required" >&2; exit 1; }
for d in bin lib hooks skills; do [ -d "$SRC/$d" ] || { echo "install.sh: $SRC/$d missing; run from a full checkout" >&2; exit 1; }; done
case "$(uname -s)" in Darwin) ;; *) say "note: dependency clones are copy-on-write on macOS (APFS) and on btrfs/xfs/zfs; elsewhere (and on Windows NTFS) wt-deps.sh copies. On Windows use a Dev Drive (ReFS). See docs/windows.md." ;; esac

# Validate the destination before changing any installed scripts or settings.
python3 -I - "$SRC" "$DEST" "$SETTINGS" <<'PY_CHECK'
import json, os, sys

src, dest, settings = map(os.path.realpath, sys.argv[1:])
if (os.path.normcase(src) == os.path.normcase(dest) or
        (os.path.exists(dest) and os.path.samefile(src, dest))):
    sys.exit("install.sh: the source is already the installed kit; run from a separate checkout")
if os.path.exists(settings):
    try:
        with open(settings, encoding="utf-8") as f:
            data = json.load(f)
        if not isinstance(data, dict) or not isinstance(data.get("hooks", {}), dict):
            raise ValueError("expected a JSON object and an optional hooks object")
    except (OSError, ValueError) as e:
        sys.exit(f"install.sh: invalid settings {settings}: {e}; nothing was changed")
PY_CHECK

# 1. copy ----------------------------------------------------------------------------------------------------------
say "installing to $DEST"
run mkdir -p "$DEST"
for d in bin lib hooks skills; do
  run rm -rf "${DEST:?}/$d"
  run cp -R "$SRC/$d" "$DEST/$d"
done
if [ -f "$DEST/kit.conf" ]; then say "  kept your existing $DEST/kit.conf"; else run cp "$SRC/kit.conf" "$DEST/kit.conf"; fi
if [ "$DRY" != 1 ]; then
  find "$DEST/bin" "$DEST/hooks" -type f \( -name '*.sh' -o -name kit -o -name 'kit-*' \) -exec chmod +x {} +
  mkdir -p "$DEST/state"
fi

# 2. settings.json ---------------------------------------------------------------------------------------------------
say "wiring hooks into $SETTINGS"
if [ "$DRY" = 1 ]; then
  say "  (dry-run) would back up and merge hook entries"
else
  mkdir -p "$CLAUDE_DIR"
  if [ -f "$SETTINGS" ]; then
    bak="$(mktemp "$SETTINGS.kit-backup-$(date +%Y%m%d-%H%M%S).XXXXXX")"
    cp -p "$SETTINGS" "$bak"
    say "  backup: $bak"
  fi
  DISABLED="${KIT_DISABLED_HOOKS:-}"
  if [ -z "$DISABLED" ] && [ -f "$DEST/kit.conf" ]; then
    # strict, non-executing parse of the installed kit.conf (it is never sourced)
    DISABLED="$(KIT_CONF="$DEST/kit.conf" KIT_HOME="$SRC" bash -c '. "$1/lib/kit-config.sh" && kit_config_load 2>/dev/null; printf %s "$KIT_DISABLED_HOOKS"' _ "$SRC" 2>/dev/null || true)"
  fi
  [ -z "$DISABLED" ] || say "  disabled hooks (KIT_DISABLED_HOOKS): $DISABLED"
  KIT_DISABLED="$DISABLED" python3 -I - "$SETTINGS" "$DEST" <<'PY'
import json, os, shlex, sys

settings, dest = sys.argv[1], sys.argv[2]
settings = os.path.realpath(settings)   # a symlinked settings.json stays a symlink: we edit its target
dest = dest.replace("\\", "/")           # Windows: forward slashes work in Git Bash and match the paths bash prints
disabled = {x[:-3] if x.endswith(".sh") else x for x in os.environ.get("KIT_DISABLED", "").replace(",", " ").split()}
data = {}
if os.path.exists(settings):
    try:
        with open(settings, encoding="utf-8") as f:
            data = json.load(f)
    except Exception as e:
        sys.exit("install.sh: %s is not valid JSON (%s); nothing was changed" % (settings, e))
    if not isinstance(data, dict):
        sys.exit("install.sh: %s is not a JSON object; nothing was changed" % settings)

# (event, matcher, hook file)
WIRING = [
    ("PreToolUse", "Bash", "block-git-add-all.sh"),
    ("PreToolUse", "Bash", "block-no-verify.sh"),
    ("PreToolUse", "Bash", "block-destructive.sh"),
    ("PreToolUse", "Bash", "block-pkill-pattern.sh"),
    ("PreToolUse", "Bash", "block-root-checkout-commit.sh"),
    ("PreToolUse", "Bash", "block-stash-pop.sh"),
    ("PreToolUse", "Bash", "block-worktree-install.sh"),
    ("PreToolUse", "Write|Edit|MultiEdit|NotebookEdit", "block-handoff-clobber.sh"),
    ("PreToolUse", "Write|Edit|MultiEdit|NotebookEdit", "protect-config.sh"),
    ("PreToolUse", "Bash", "protect-config.sh"),
    ("PostToolUse", "Bash|EnterWorktree", "post-worktree-deps.sh"),
    ("PostToolUse", "Bash", "post-merge-auto-cleanup.sh"),
    ("SessionStart", "", "handoff-session-start.sh"),
    ("SessionStart", "", "memory-index.sh"),
    ("PreCompact", "", "handoff-precompact.sh"),
]
hooks = data.setdefault("hooks", {})
if not isinstance(hooks, dict):
    sys.exit("install.sh: settings 'hooks' is not an object; nothing was changed")
marker = os.path.join(dest, "hooks") + os.sep
added = removed = skipped = 0
for event, matcher, name in WIRING:
    cmd = "bash " + shlex.quote(dest + "/hooks/" + name)
    if name[:-3] in disabled:
        for g in hooks.get(event, []):
            if isinstance(g, dict) and isinstance(g.get("hooks"), list):
                before = len(g["hooks"])
                g["hooks"] = [h for h in g["hooks"] if not (isinstance(h, dict) and h.get("command") == cmd)]
                removed += before - len(g["hooks"])
        skipped += 1
        continue
    groups = hooks.setdefault(event, [])
    group = next((g for g in groups if isinstance(g, dict) and (g.get("matcher") or "") == matcher), None)
    if group is None:
        group = {"matcher": matcher, "hooks": []} if matcher else {"hooks": []}
        groups.append(group)
    entries = group.setdefault("hooks", [])
    if any(isinstance(h, dict) and h.get("command") == cmd for h in entries):
        continue
    entries.append({"type": "command", "command": cmd})
    added += 1
mode = os.stat(settings).st_mode & 0o7777 if os.path.exists(settings) else 0o600
tmp = settings + ".kit-tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
os.chmod(tmp, mode)
os.replace(tmp, settings)
print("  hook entries added: %d, removed (disabled): %d, left out (disabled): %d" % (added, removed, skipped))
PY
fi

# 3. skills ----------------------------------------------------------------------------------------------------------
say "linking skills into $CLAUDE_DIR/skills"
run mkdir -p "$CLAUDE_DIR/skills"
for s in "$SRC"/skills/*/; do
  name="$(basename "$s")"
  link="$CLAUDE_DIR/skills/$name"
  # Git Bash cannot make real symlinks without developer mode (`ln -s` makes a copy or a shortcut): copy the skill and
  # leave a marker, so a re-install refreshes it and uninstall removes only what is ours. KIT_COPY_SKILLS=1 turns this on anywhere.
  if [ "${KIT_COPY_SKILLS:-0}" = 1 ] || case "${OSTYPE:-}" in msys*|cygwin*|win32*) true ;; *) false ;; esac; then
    if [ -d "$link" ] && [ -f "$link/.kit-copy" ]; then run rm -rf "$link"; elif [ -e "$link" ] || [ -L "$link" ]; then say "  $name: SKIPPED, $link already exists and is not this kit's"; continue; fi
    run cp -R "$DEST/skills/$name" "$link"; [ "$DRY" = 1 ] || : > "$link/.kit-copy"
    say "  $name: copied"; continue
  fi
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$DEST/skills/$name" ]; then say "  $name: already linked"; continue; fi
  if [ -e "$link" ] || [ -L "$link" ]; then say "  $name: SKIPPED, $link already exists and is not this kit's"; continue; fi
  run ln -s "$DEST/skills/$name" "$link"
  say "  $name: linked"
done

say ""
say "done. Next:"
say "  1. edit $DEST/kit.conf (projects dir, trusted orgs, alert command)"
say "  2. add the tools to your PATH:  export PATH=\"$DEST/bin:\$PATH\""
say "  3. restart Claude Code so it reloads settings.json"
